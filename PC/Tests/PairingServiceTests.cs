using System;
using System.IO;
using System.Text.Json;

namespace ProPcRemote.Tests
{
    public class PairingServiceTests : IDisposable
    {
        private readonly string _tempDir;
        private DateTime _now = new(2026, 12, 11, 10, 0, 0, DateTimeKind.Utc);

        public PairingServiceTests()
        {
            _tempDir = Path.Combine(Path.GetTempPath(), "ProPcRemote_Tests_" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(_tempDir);
        }

        public void Dispose()
        {
            try { Directory.Delete(_tempDir, recursive: true); } catch { }
        }

        [Fact]
        public void PinExpiresAfterLifetime_AndEnsureValidPinRotatesIt()
        {
            var svc = new PairingService(_tempDir, () => _now);
            string initialPin = svc.CurrentPin;
            string initialQr = svc.CurrentQrSecret;

            Assert.Equal(6, initialPin.Length);
            Assert.False(string.IsNullOrWhiteSpace(initialQr));
            Assert.True(svc.ValidatePin(initialPin));
            Assert.False(svc.IsPinExpired);

            _now = _now.Add(PairingService.DefaultPinLifetime).AddSeconds(1);

            Assert.True(svc.IsPinExpired);
            Assert.False(svc.ValidatePin(initialPin));
            Assert.True(svc.EnsureValidPin());
            Assert.False(svc.IsPinExpired);
            Assert.NotEqual(initialQr, svc.CurrentQrSecret);
        }

        [Fact]
        public void MultiDeviceAllowlist_CapsAtMaxDevices_AndRevokesIndividually()
        {
            var svc = new PairingService(_tempDir, () => _now);
            for (int i = 1; i <= PairingService.MaxPairedDevices + 2; i++)
            {
                _now = _now.AddMinutes(1);
                string pub = Convert.ToBase64String(new byte[32] { (byte)i, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 });
                svc.PairDevice($"dev_{i}", $"Phone {i}", pub);
            }

            Assert.Equal(PairingService.MaxPairedDevices, svc.PairedDevices.Count);
            // Reload from disk DPAPI store
            var reloaded = new PairingService(_tempDir, () => _now);
            Assert.Equal(PairingService.MaxPairedDevices, reloaded.PairedDevices.Count);

            var target = reloaded.PairedDevices[0];
            Assert.True(reloaded.RevokeDevice(target.DeviceId));
            Assert.Equal(PairingService.MaxPairedDevices - 1, reloaded.PairedDevices.Count);
            Assert.Null(reloaded.GetAuthorizedPairToken(target.DeviceId, target.PublicKeyBase64));
        }

        [Fact]
        public void BuildQrPayload_IncludesVersion3AndQrSecretWithoutPin()
        {
            var svc = new PairingService(_tempDir, () => _now);
            string json = svc.BuildQrPayload(new[] { "192.168.1.50" }, 45556, "AA:BB:CC:DD:EE:FF", "TestPC");
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;

            Assert.Equal(3, root.GetProperty("v").GetInt32());
            Assert.Equal("192.168.1.50", root.GetProperty("host").GetString());
            Assert.Equal(45556, root.GetProperty("port").GetInt32());
            Assert.False(root.TryGetProperty("pin", out _));
            Assert.Equal(svc.CurrentQrSecret, root.GetProperty("qrSecret").GetString());
            Assert.Equal(svc.PcIdentityPublicKeyBase64, root.GetProperty("pub").GetString());
            Assert.Equal("AA:BB:CC:DD:EE:FF", root.GetProperty("mac").GetString());
        }

        [Fact]
        public void BuildAuthTranscriptV3_IncludesVersionCapsAndAuthMode()
        {
            string t = PairingService.BuildAuthTranscriptV3(
                "v3,bin3", "2", "d1", "Pixel", "pId", "mId", "pEph", "mEph", "sn", "cn");
            Assert.StartsWith("ProPcRemote-v3|3|v3,bin3|2|d1|Pixel|", t);
        }

        [Fact]
        public void UpdateDevicePermissions_PersistsAcrossReload()
        {
            var svc = new PairingService(_tempDir, () => _now);
            var rec = svc.PairDevice("dev-guest", "GuestPhone", "pub1");
            Assert.True(rec.EffectivePermissions.AllowInput);

            var mediaOnly = DevicePermissions.GuestMediaOnly;
            Assert.True(svc.UpdateDevicePermissions("dev-guest", mediaOnly));

            var reloaded = new PairingService(_tempDir, () => _now);
            var loaded = Assert.Single(reloaded.PairedDevices);
            Assert.False(loaded.EffectivePermissions.AllowInput);
            Assert.False(loaded.EffectivePermissions.AllowFiles);
            Assert.False(loaded.EffectivePermissions.AllowPower);
            Assert.False(loaded.EffectivePermissions.AllowApps);
        }

        [Fact]
        public void BuildAuthTranscript_BindsEphemeralKeys()
        {
            string t1 = PairingService.BuildAuthTranscript("d1", "mId", "pId", "pEph1", "mEph", "sn", "cn");
            string t2 = PairingService.BuildAuthTranscript("d1", "mId", "pId", "pEph2", "mEph", "sn", "cn");
            Assert.NotEqual(t1, t2);
            Assert.Contains("pEph1", t1);
            Assert.Contains("mEph", t1);
        }

        [Fact]
        public void SanitizeDeviceName_StripsControlCharsAndColons()
        {
            Assert.Equal("Pixel_9_Pro", PairingService.SanitizeDeviceName("Pixel:9\r\n_Pro"));
            Assert.Equal("Mobile Device", PairingService.SanitizeDeviceName("   \n\t  "));
            Assert.True(PairingService.IsValidDeviceId("abc-123_XYZ"));
            Assert.False(PairingService.IsValidDeviceId("bad:id\n"));
        }

        [Fact]
        public void RateLimiter_ManyOtherIpsDoNotWipeActiveBlockedIp()
        {
            var svc = new PairingService(_tempDir, () => _now);
            const string attackerIp = "192.168.1.99";

            for (int i = 0; i < 5; i++)
                svc.RecordFailure(attackerIp, out _);
            Assert.True(svc.IsRateLimited(attackerIp, out _));

            // Flood > 256 distinct peer IPs
            for (int i = 0; i < 300; i++)
                svc.RecordFailure($"10.0.{i / 256}.{i % 256}", out _);

            Assert.True(svc.IsRateLimited(attackerIp, out int remaining));
            Assert.True(remaining > 0);
        }

        [Fact]
        public void GetAuthorizedPairToken_PersistsLastSeenAcrossReloadForLruEviction()
        {
            var svc = new PairingService(_tempDir, () => _now);
            string? oldestId = null;
            string? oldestPub = null;

            for (int i = 1; i <= PairingService.MaxPairedDevices; i++)
            {
                _now = _now.AddMinutes(2);
                string pub = Convert.ToBase64String(new byte[32] { (byte)i, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 });
                svc.PairDevice($"dev_{i}", $"Phone {i}", pub);
                if (i == 1) { oldestId = "dev_1"; oldestPub = pub; }
            }

            // Reconnect dev_1 much later so it becomes the most recently seen device
            _now = _now.AddMinutes(30);
            Assert.NotNull(svc.GetAuthorizedPairToken(oldestId!, oldestPub!));

            // Reload from disk and pair one extra device -> dev_2 should be evicted, dev_1 kept
            var reloaded = new PairingService(_tempDir, () => _now);
            _now = _now.AddMinutes(1);
            string newPub = Convert.ToBase64String(new byte[32] { 99, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 });
            reloaded.PairDevice("dev_extra", "Phone Extra", newPub);

            Assert.Contains(reloaded.PairedDevices, d => d.DeviceId == "dev_1");
            Assert.DoesNotContain(reloaded.PairedDevices, d => d.DeviceId == "dev_2");
        }

        [Fact]
        public void CorruptedIdentityFile_ReportsExplicitErrorViaCallback()
        {
            string idPath = Path.Combine(_tempDir, "pc_identity.dat");
            File.WriteAllBytes(idPath, new byte[] { 1, 2, 3, 4, 5 });
            string? reported = null;

            var svc = new PairingService(_tempDir, () => _now, err => reported = err);
            Assert.NotNull(reported);
            Assert.Contains("identity", reported, StringComparison.OrdinalIgnoreCase);
            Assert.Equal(32, svc.PcIdentityPublicKey.Length);
        }
    }
}
