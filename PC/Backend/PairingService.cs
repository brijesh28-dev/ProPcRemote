using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace ProPcRemote
{
    public sealed class PairedDeviceRecord
    {
        public string DeviceId { get; set; } = string.Empty;
        public string DeviceName { get; set; } = string.Empty;
        public string PublicKeyBase64 { get; set; } = string.Empty;
        public string PairTokenBase64 { get; set; } = string.Empty;
        public DateTime PairedAtUtc { get; set; }
        public DateTime LastSeenUtc { get; set; }
    }

    internal sealed class AuthAttemptState
    {
        public int FailCount { get; set; }
        public int LockoutTier { get; set; }
        public DateTime WindowStartUtc { get; set; }
        public DateTime BlockedUntilUtc { get; set; }
    }

    /// <summary>
    /// Manages PC persistent identity keypair, ephemeral 6-digit pairing PINs with TTL expiry,
    /// 128-bit QR pairing secrets, Protocol v2 transcript construction, brute-force rate limiting,
    /// and a DPAPI-encrypted multi-device allowlist (up to 5 trusted devices) on disk.
    /// </summary>
    public class PairingService
    {
        public const int MaxPairedDevices = 5;
        public static readonly TimeSpan DefaultPinLifetime = TimeSpan.FromMinutes(10);
        private static readonly TimeSpan RateWindow = TimeSpan.FromMinutes(1);
        private static readonly TimeSpan RateEntryTtl = TimeSpan.FromMinutes(15);

        private readonly string _baseDir;
        private readonly string _storePath;
        private readonly string _legacyStorePath;
        private readonly string _identityPath;
        private readonly Func<DateTime> _utcNow;
        private readonly object _storeLock = new();

        private string _currentPin = string.Empty;
        private string _currentQrSecret = string.Empty;
        private DateTime _pinExpiresAtUtc;
        private int _globalRecentFailures;
        private List<PairedDeviceRecord> _pairedDevices;
        private readonly byte[] _pcIdentityPublicKey;
        private readonly ConcurrentDictionary<string, AuthAttemptState> _attempts = new();

        public string CurrentPin => _currentPin;
        public string CurrentQrSecret => _currentQrSecret;
        public DateTime PinExpiresAtUtc => _pinExpiresAtUtc;
        public bool IsPinExpired => _utcNow() >= _pinExpiresAtUtc;
        public int SecondsUntilPinExpiry => Math.Max(0, (int)Math.Ceiling((_pinExpiresAtUtc - _utcNow()).TotalSeconds));

        public IReadOnlyList<PairedDeviceRecord> PairedDevices
        {
            get
            {
                lock (_storeLock)
                    return _pairedDevices.ToList();
            }
        }

        public PairedDeviceRecord? PairedDevice
        {
            get
            {
                lock (_storeLock)
                    return _pairedDevices.FirstOrDefault();
            }
        }

        public byte[] PcIdentityPublicKey => (byte[])_pcIdentityPublicKey.Clone();
        public string PcIdentityPublicKeyBase64 => Convert.ToBase64String(_pcIdentityPublicKey);
        public byte[] CurrentPinBytes => Encoding.UTF8.GetBytes(_currentPin);
        public byte[] CurrentQrSecretBytes => Encoding.UTF8.GetBytes(_currentQrSecret);

        public PairingService()
            : this(null, null)
        {
        }

        public PairingService(string? baseDirectory, Func<DateTime>? utcNow = null)
        {
            _baseDir = string.IsNullOrWhiteSpace(baseDirectory)
                ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ProPcRemote")
                : baseDirectory;
            _storePath = Path.Combine(_baseDir, "paired_devices.dat");
            _legacyStorePath = Path.Combine(_baseDir, "paired_device.dat");
            _identityPath = Path.Combine(_baseDir, "pc_identity.dat");
            _utcNow = utcNow ?? (() => DateTime.UtcNow);

            RotateCredentials();
            _pairedDevices = LoadPairedDevices();
            _pcIdentityPublicKey = LoadOrCreatePcIdentityPublicKey();
        }

        public bool ValidatePin(string submittedPin)
        {
            if (IsPinExpired || string.IsNullOrWhiteSpace(submittedPin)) return false;
            return CryptographicEquals(submittedPin.Trim(), _currentPin);
        }

        public bool ValidateQrSecret(string submittedSecret)
        {
            if (IsPinExpired || string.IsNullOrWhiteSpace(submittedSecret)) return false;
            return CryptographicEquals(submittedSecret.Trim(), _currentQrSecret);
        }

        /// <summary>
        /// Ensures the active PIN and QR secret have not expired. Returns true if rotated.
        /// </summary>
        public bool EnsureValidPin()
        {
            if (!IsPinExpired) return false;
            RotateCredentials();
            return true;
        }

        public string RegeneratePin()
        {
            RotateCredentials();
            return _currentPin;
        }

        private void RotateCredentials()
        {
            _currentPin = GeneratePin();
            _currentQrSecret = GenerateQrSecret();
            _pinExpiresAtUtc = _utcNow().Add(DefaultPinLifetime);
            _globalRecentFailures = 0;
        }

        public string BuildQrPayload(IReadOnlyList<string> hosts, int port)
        {
            EnsureValidPin();
            var cleanHosts = (hosts ?? Array.Empty<string>())
                .Where(h => !string.IsNullOrWhiteSpace(h))
                .Distinct(StringComparer.Ordinal)
                .Take(3)
                .ToList();

            var payload = new
            {
                v = 2,
                host = cleanHosts.Count > 0 ? cleanHosts[0] : "127.0.0.1",
                hosts = cleanHosts,
                port,
                pin = _currentPin,
                qrSecret = _currentQrSecret,
                pub = PcIdentityPublicKeyBase64
            };
            return JsonSerializer.Serialize(payload);
        }

        public static string BuildAuthTranscript(
            string deviceId,
            string mobileIdPubB64,
            string pcIdPubB64,
            string pcEphPubB64,
            string mobileEphPubB64,
            string serverNonceB64,
            string clientNonceB64)
        {
            return $"{deviceId}|{mobileIdPubB64}|{pcIdPubB64}|{pcEphPubB64}|{mobileEphPubB64}|{serverNonceB64}|{clientNonceB64}";
        }

        public static string SanitizeDeviceName(string? raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return "Mobile Device";
            var sb = new StringBuilder(Math.Min(raw.Length, 48));
            foreach (char ch in raw.Trim())
            {
                if (sb.Length >= 48) break;
                if (char.IsControl(ch) || ch == ':')
                {
                    if (sb.Length > 0 && sb[^1] != '_') sb.Append('_');
                    continue;
                }
                if (ch == '_' && sb.Length > 0 && sb[^1] == '_') continue;
                sb.Append(ch);
            }
            string cleaned = sb.ToString().Trim('_', ' ');
            return string.IsNullOrWhiteSpace(cleaned) ? "Mobile Device" : cleaned;
        }

        public static bool IsValidDeviceId(string? id)
        {
            if (string.IsNullOrWhiteSpace(id) || id.Length > 64) return false;
            foreach (char ch in id)
            {
                if (!(char.IsLetterOrDigit(ch) || ch == '-' || ch == '_'))
                    return false;
            }
            return true;
        }

        public PairedDeviceRecord PairDevice(string deviceId, string deviceName, string publicKeyBase64)
        {
            byte[] tokenBytes = RandomNumberGenerator.GetBytes(32);
            DateTime now = _utcNow();

            var record = new PairedDeviceRecord
            {
                DeviceId = deviceId,
                DeviceName = SanitizeDeviceName(deviceName),
                PublicKeyBase64 = publicKeyBase64,
                PairTokenBase64 = Convert.ToBase64String(tokenBytes),
                PairedAtUtc = now,
                LastSeenUtc = now
            };

            lock (_storeLock)
            {
                _pairedDevices.RemoveAll(d => CryptographicEquals(d.DeviceId, deviceId));
                _pairedDevices.Insert(0, record);
                if (_pairedDevices.Count > MaxPairedDevices)
                {
                    _pairedDevices = _pairedDevices
                        .OrderByDescending(d => d.LastSeenUtc)
                        .Take(MaxPairedDevices)
                        .ToList();
                }
                SavePairedDevices(_pairedDevices);
            }

            RotateCredentials();
            return record;
        }

        public bool IsDeviceAuthorized(string deviceId, string publicKeyBase64)
        {
            return GetAuthorizedPairToken(deviceId, publicKeyBase64) != null;
        }

        public byte[]? GetAuthorizedPairToken(string deviceId, string publicKeyBase64)
        {
            lock (_storeLock)
            {
                var dev = _pairedDevices.FirstOrDefault(d =>
                    CryptographicEquals(d.DeviceId, deviceId) &&
                    CryptographicEquals(d.PublicKeyBase64, publicKeyBase64));

                if (dev == null || string.IsNullOrWhiteSpace(dev.PairTokenBase64)) return null;

                try
                {
                    byte[] token = Convert.FromBase64String(dev.PairTokenBase64);
                    if (token.Length != 32) return null;
                    dev.LastSeenUtc = _utcNow();
                    return token;
                }
                catch
                {
                    return null;
                }
            }
        }

        public bool RevokeDevice(string deviceId)
        {
            if (string.IsNullOrWhiteSpace(deviceId)) return false;
            lock (_storeLock)
            {
                int removed = _pairedDevices.RemoveAll(d => CryptographicEquals(d.DeviceId, deviceId));
                if (removed == 0) return false;
                SavePairedDevices(_pairedDevices);
                return true;
            }
        }

        public void RevokePairedDevice()
        {
            lock (_storeLock)
            {
                _pairedDevices.Clear();
                TryDeleteFile(_storePath);
                TryDeleteFile(_legacyStorePath);
            }
        }

        // ─────────────────────────────────────────────────────────────────────
        // Per-IP & global authentication rate limiter
        // ─────────────────────────────────────────────────────────────────────

        public bool IsRateLimited(string ip, out int retryAfterSeconds)
        {
            retryAfterSeconds = 0;
            PruneStaleAttempts();
            if (!_attempts.TryGetValue(ip, out var st)) return false;

            DateTime now = _utcNow();
            if (st.BlockedUntilUtc > now)
            {
                retryAfterSeconds = Math.Max(1, (int)Math.Ceiling((st.BlockedUntilUtc - now).TotalSeconds));
                return true;
            }
            return false;
        }

        /// <summary>
        /// Records a failed handshake attempt; returns true if the PIN was auto-rotated due to excessive failures.
        /// </summary>
        public bool RecordFailure(string ip, out int retryAfterSeconds)
        {
            retryAfterSeconds = 0;
            DateTime now = _utcNow();
            PruneStaleAttempts();

            if (_attempts.Count >= 256 && !_attempts.ContainsKey(ip))
                _attempts.Clear();

            var st = _attempts.AddOrUpdate(
                ip,
                _ => new AuthAttemptState { FailCount = 1, WindowStartUtc = now },
                (_, existing) =>
                {
                    if ((now - existing.WindowStartUtc) > RateWindow)
                    {
                        existing.FailCount = 1;
                        existing.WindowStartUtc = now;
                        existing.BlockedUntilUtc = DateTime.MinValue;
                    }
                    else
                    {
                        existing.FailCount++;
                    }
                    return existing;
                });

            if (st.FailCount >= 5)
            {
                st.LockoutTier = Math.Min(3, st.LockoutTier + 1);
                int cooldown = st.LockoutTier switch
                {
                    1 => 15,
                    2 => 30,
                    3 => 300,
                    _ => 60
                };
                st.BlockedUntilUtc = now.AddSeconds(cooldown);
                retryAfterSeconds = cooldown;
            }

            _globalRecentFailures++;
            if (st.FailCount >= 10 || _globalRecentFailures >= 15)
            {
                RotateCredentials();
                st.FailCount = 0;
                return true;
            }
            return false;
        }

        public void RecordSuccess(string ip)
        {
            _attempts.TryRemove(ip, out _);
            _globalRecentFailures = 0;
        }

        private void PruneStaleAttempts()
        {
            DateTime cutoff = _utcNow() - RateEntryTtl;
            foreach (var kv in _attempts)
            {
                if (kv.Value.WindowStartUtc < cutoff && kv.Value.BlockedUntilUtc < _utcNow())
                    _attempts.TryRemove(kv.Key, out _);
            }
        }

        // ─────────────────────────────────────────────────────────────────────
        // DPAPI persistence
        // ─────────────────────────────────────────────────────────────────────

        private byte[] LoadOrCreatePcIdentityPublicKey()
        {
            try
            {
                if (File.Exists(_identityPath))
                {
                    byte[] enc = File.ReadAllBytes(_identityPath);
                    byte[] priv = ProtectedData.Unprotect(enc, null, DataProtectionScope.CurrentUser);
                    try
                    {
                        if (priv.Length == 32)
                        {
                            using var c = CryptoService.CreateFromPrivateKey(priv);
                            return c.PublicKey;
                        }
                    }
                    finally
                    {
                        CryptographicOperations.ZeroMemory(priv);
                    }
                }
            }
            catch { }

            using var fresh = new CryptoService();
            byte[] newPriv = fresh.ExportPrivateKey();
            try
            {
                Directory.CreateDirectory(_baseDir);
                byte[] enc = ProtectedData.Protect(newPriv, null, DataProtectionScope.CurrentUser);
                File.WriteAllBytes(_identityPath, enc);
            }
            catch { }
            finally
            {
                CryptographicOperations.ZeroMemory(newPriv);
            }
            return fresh.PublicKey;
        }

        private List<PairedDeviceRecord> LoadPairedDevices()
        {
            try
            {
                if (File.Exists(_storePath))
                {
                    byte[] encrypted = File.ReadAllBytes(_storePath);
                    byte[] plain = ProtectedData.Unprotect(encrypted, null, DataProtectionScope.CurrentUser);
                    try
                    {
                        var list = JsonSerializer.Deserialize<List<PairedDeviceRecord>>(Encoding.UTF8.GetString(plain));
                        if (list != null) return list;
                    }
                    finally
                    {
                        CryptographicOperations.ZeroMemory(plain);
                    }
                }
                else if (File.Exists(_legacyStorePath))
                {
                    byte[] encrypted = File.ReadAllBytes(_legacyStorePath);
                    byte[] plain = ProtectedData.Unprotect(encrypted, null, DataProtectionScope.CurrentUser);
                    try
                    {
                        var single = JsonSerializer.Deserialize<PairedDeviceRecord>(Encoding.UTF8.GetString(plain));
                        if (single != null)
                        {
                            if (single.LastSeenUtc == default) single.LastSeenUtc = single.PairedAtUtc;
                            var migrated = new List<PairedDeviceRecord> { single };
                            SavePairedDevices(migrated);
                            return migrated;
                        }
                    }
                    finally
                    {
                        CryptographicOperations.ZeroMemory(plain);
                    }
                }
            }
            catch { }
            return new List<PairedDeviceRecord>();
        }

        private void SavePairedDevices(List<PairedDeviceRecord> records)
        {
            try
            {
                Directory.CreateDirectory(_baseDir);
                byte[] plain = Encoding.UTF8.GetBytes(JsonSerializer.Serialize(records));
                try
                {
                    byte[] encrypted = ProtectedData.Protect(plain, null, DataProtectionScope.CurrentUser);
                    File.WriteAllBytes(_storePath, encrypted);
                }
                finally
                {
                    CryptographicOperations.ZeroMemory(plain);
                }
            }
            catch { }
        }

        private static void TryDeleteFile(string path)
        {
            try
            {
                if (File.Exists(path)) File.Delete(path);
            }
            catch { }
        }

        private static string GeneratePin() =>
            RandomNumberGenerator.GetInt32(0, 1_000_000).ToString("D6");

        private static string GenerateQrSecret()
        {
            byte[] bytes = RandomNumberGenerator.GetBytes(16);
            return Convert.ToBase64String(bytes)
                .Replace('+', '-')
                .Replace('/', '_')
                .TrimEnd('=');
        }

        private static bool CryptographicEquals(string a, string b)
        {
            byte[] ab = Encoding.UTF8.GetBytes(a);
            byte[] bb = Encoding.UTF8.GetBytes(b);
            return CryptographicOperations.FixedTimeEquals(ab, bb);
        }
    }
}
