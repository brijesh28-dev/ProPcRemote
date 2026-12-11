using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace ProPcRemote
{
    public sealed record PendingPairRequest(string DeviceId, string DeviceName, string RemoteIp);

    public class NetworkServer
    {
        private readonly int _discoveryPort;
        private readonly int _tcpPort;
        private static readonly TimeSpan PreAuthTimeout = TimeSpan.FromSeconds(10);
        private static readonly TimeSpan ReadIdleTimeout = TimeSpan.FromSeconds(25);
        internal const int MaxPreAuthLineBytes = 64 * 1024;
        internal const int MaxPostAuthLineBytes = 16 * 1024 * 1024;
        private const int MaxConcurrentPreAuth = 16;

        public NetworkServer(int tcpPort = 45556, int discoveryPort = 45555, PairingService? pairingService = null)
        {
            _tcpPort = tcpPort;
            _discoveryPort = discoveryPort;
            _pairing = pairingService ?? new PairingService();
        }

        private CancellationTokenSource? _cts;
        private UdpClient? _udpServer;
        private TcpListener? _tcpListener;
        private readonly SemaphoreSlim _preAuthGate = new(MaxConcurrentPreAuth, MaxConcurrentPreAuth);

        // connId -> TcpClient, auth state, crypto, send lock, paired deviceId
        private readonly ConcurrentDictionary<string, TcpClient> _clients = new();
        private readonly ConcurrentDictionary<string, bool> _authenticated = new();
        private readonly ConcurrentDictionary<string, CryptoService> _cryptos = new();
        private readonly ConcurrentDictionary<string, object> _sendLocks = new();
        private readonly ConcurrentDictionary<string, string> _sessionDeviceIds = new();

        private CommandDispatcher? _dispatcher;
        private readonly PairingService _pairing;
        private System.Threading.Timer? _broadcastTimer;

        public TransferManager Transfers { get; } = new();

        public event Action<string>? OnLogMessage;
        public event Action<string>? OnClientConnected;
        public event Action<string>? OnClientDisconnected;
        public event Action<string, string>? OnCommandReceived; // actionName, detail (for UI log)
        public event Action<string>? OnTelemetryReceived;       // raw JSON string
        public event Action<string>? OnPinChanged;              // new PIN string for UI display

        public bool RequirePinApproval { get; set; }
        public Func<PendingPairRequest, Task<bool>>? OnPairApprovalRequested { get; set; }
        public bool EnableFirewallRules { get; set; } = true;
        public bool EnableUdpDiscovery { get; set; } = true;
        public bool IsPaused { get; private set; }
        public int ActiveTcpPort => (_tcpListener?.LocalEndpoint as IPEndPoint)?.Port ?? _tcpPort;

        public string CurrentPin => _pairing.CurrentPin;
        public int SecondsUntilPinExpiry => _pairing.SecondsUntilPinExpiry;
        public PairedDeviceRecord? PairedDevice => _pairing.PairedDevice;
        public IReadOnlyList<PairedDeviceRecord> PairedDevices => _pairing.PairedDevices;
        public IReadOnlyList<string> LocalIps => GetLocalIps();

        public string GetQrPayload()
        {
            var ips = GetLocalIps();
            if (ips.Count == 0) ips.Add("127.0.0.1");
            if (_pairing.EnsureValidPin())
                OnPinChanged?.Invoke(_pairing.CurrentPin);
            return _pairing.BuildQrPayload(ips, ActiveTcpPort);
        }

        public bool CheckPinExpiry()
        {
            if (!_pairing.EnsureValidPin()) return false;
            OnPinChanged?.Invoke(_pairing.CurrentPin);
            Log("Pairing PIN auto-rotated (TTL expired).");
            return true;
        }

        public void SetPaused(bool paused)
        {
            IsPaused = paused;
            if (paused)
            {
                DisconnectAllClients();
                Log("Server paused — incoming connections rejected.");
            }
            else
            {
                Log("Server resumed — accepting connections.");
            }
        }

        public void DisconnectActiveClients() => DisconnectAllClients();

        public bool RevokeDevice(string deviceId)
        {
            bool removed = _pairing.RevokeDevice(deviceId);
            if (!removed) return false;
            foreach (var kv in _sessionDeviceIds.ToArray())
            {
                if (string.Equals(kv.Value, deviceId, StringComparison.Ordinal))
                {
                    if (_clients.TryGetValue(kv.Key, out var c))
                        try { c.Close(); } catch { }
                }
            }
            Log($"Revoked device {deviceId}.");
            return true;
        }

        public void RevokePairedDevice()
        {
            _pairing.RevokePairedDevice();
            DisconnectAllClients();
            Log("All paired devices revoked.");
        }

        private void DisconnectAllClients(string? exceptClientId = null)
        {
            foreach (var kv in _clients.ToArray())
            {
                if (kv.Key == exceptClientId) continue;
                try { kv.Value.Close(); } catch { }
            }
        }

        public async Task<IReadOnlyList<TransferItemSnapshot>> PushFileOffersAsync(IEnumerable<string> paths)
        {
            var results = new List<TransferItemSnapshot>();
            if (!CommandDispatcher.AllowFileAccess)
            {
                Log("File transfer policy disabled — cannot push files.");
                return results;
            }

            var activeClients = _authenticated.Where(kv => kv.Value).Select(kv => kv.Key).ToList();

            foreach (var rawPath in paths)
            {
                if (!SystemController.IsPathSafeForRead(rawPath, out string safePath))
                {
                    Log($"Blocked outbound file offer: {rawPath}");
                    continue;
                }
                var info = new FileInfo(safePath);
                if (!info.Exists) continue;

                string sha = await Task.Run(() => SystemController.ComputeFileSha256Hex(safePath));
                string transferId = $"pc_{Guid.NewGuid():N}"[..16];
                var snap = Transfers.QueueOutboundOffer(transferId, safePath, info.Length, sha);
                results.Add(snap);

                string pathB64 = Convert.ToBase64String(Encoding.UTF8.GetBytes(safePath));
                string nameB64 = Convert.ToBase64String(Encoding.UTF8.GetBytes(info.Name));
                string wire = $"FILE_OFFER:{transferId}|{info.Length}|{sha}|{pathB64}|{nameB64}";
                foreach (var cid in activeClients)
                    SendToClient(cid, wire);
            }

            if (results.Count > 0)
                Log($"Queued {results.Count} outbound file offer(s) to Phone.");
            return results;
        }

        public void CancelTransfer(string transferId)
        {
            Transfers.CancelById(transferId);
            foreach (var cid in _authenticated.Where(kv => kv.Value).Select(kv => kv.Key))
                SendToClient(cid, $"FILE_OFFER_CANCEL:{transferId}");
        }

        public void Start()
        {
            _cts = new CancellationTokenSource();
            if (EnableFirewallRules)
                TryAddFirewallRules();

            _dispatcher = new CommandDispatcher(SendToClient, msg => Log(msg), Transfers);

            if (EnableUdpDiscovery)
            {
                Task.Run(() => StartUdpDiscovery(_cts.Token), _cts.Token);
                _broadcastTimer = new System.Threading.Timer(_ => BroadcastPresence(), null,
                    TimeSpan.FromSeconds(1), TimeSpan.FromSeconds(3));
            }

            Task.Run(() => StartTcpServer(_cts.Token), _cts.Token);

            Log($"Server started (Protocol v2) · TCP :{_tcpPort} · UDP :{_discoveryPort}");
            OnPinChanged?.Invoke(_pairing.CurrentPin);
        }

        public void Stop()
        {
            _broadcastTimer?.Dispose();
            _cts?.Cancel();
            _udpServer?.Close();
            _tcpListener?.Stop();
            foreach (var kv in _clients) { try { kv.Value.Close(); } catch { } }
            _clients.Clear();
            _authenticated.Clear();
            _sendLocks.Clear();
            _sessionDeviceIds.Clear();
            _dispatcher?.Dispose();
            Log("Server stopped.");
        }

        /// <summary>Generates a fresh PIN and notifies the UI.</summary>
        public void RefreshPin()
        {
            string newPin = _pairing.RegeneratePin();
            Log("Pairing PIN refreshed.");
            OnPinChanged?.Invoke(newPin);
        }

        // ─────────────────────────────────────────────────────────────────────
        // Discovery — both directions
        // ─────────────────────────────────────────────────────────────────────

        private void BroadcastPresence()
        {
            if (IsPaused) return;
            var ips = GetLocalIps();
            string host = Dns.GetHostName();
            byte[] msg = Encoding.UTF8.GetBytes($"PROPC_HERE:{host}:{ActiveTcpPort}");

            foreach (var ip in ips)
            {
                try
                {
                    string broadcast = GetSubnetBroadcast(ip);
                    using var sock = new UdpClient();
                    sock.EnableBroadcast = true;
                    sock.Send(msg, msg.Length, broadcast, _discoveryPort);
                }
                catch { }
            }

            try
            {
                using var sock2 = new UdpClient();
                sock2.EnableBroadcast = true;
                sock2.Send(msg, msg.Length, "255.255.255.255", _discoveryPort);
            }
            catch { }
        }

        private string GetSubnetBroadcast(string ipStr)
        {
            var iface = NetworkInterface.GetAllNetworkInterfaces()
                .Where(n => n.OperationalStatus == OperationalStatus.Up)
                .SelectMany(n => n.GetIPProperties().UnicastAddresses)
                .FirstOrDefault(a =>
                    a.Address.AddressFamily == AddressFamily.InterNetwork &&
                    a.Address.ToString() == ipStr);

            if (iface == null) return "255.255.255.255";

            var ipBytes = iface.Address.GetAddressBytes();
            var maskBytes = iface.IPv4Mask.GetAddressBytes();
            var broadBytes = new byte[4];
            for (int i = 0; i < 4; i++)
                broadBytes[i] = (byte)(ipBytes[i] | ~maskBytes[i]);

            return string.Join(".", broadBytes);
        }

        private async Task StartUdpDiscovery(CancellationToken token)
        {
            try
            {
                _udpServer = new UdpClient(new IPEndPoint(IPAddress.Any, _discoveryPort));
                Log($"UDP discovery on port {_discoveryPort}");

                while (!token.IsCancellationRequested)
                {
                    var result = await _udpServer.ReceiveAsync();
                    if (IsPaused) continue;
                    string text = Encoding.UTF8.GetString(result.Buffer);

                    if (text == "PROPC_DISCOVER")
                    {
                        string host = Dns.GetHostName();
                        byte[] ack = Encoding.UTF8.GetBytes($"PROPC_ACK:{host}:{ActiveTcpPort}");
                        await _udpServer.SendAsync(ack, ack.Length, result.RemoteEndPoint);
                    }
                }
            }
            catch (Exception ex)
            {
                if (!token.IsCancellationRequested)
                    Log($"UDP error: {ex.Message}");
            }
        }

        // ─────────────────────────────────────────────────────────────────────
        // TCP Server (Protocol v2)
        // ─────────────────────────────────────────────────────────────────────

        private async Task StartTcpServer(CancellationToken token)
        {
            try
            {
                _tcpListener = new TcpListener(IPAddress.Any, _tcpPort);
                _tcpListener.Start();
                Log($"TCP listening on port {ActiveTcpPort}");

                while (!token.IsCancellationRequested)
                {
                    var client = await _tcpListener.AcceptTcpClientAsync();
                    if (IsPaused || !_preAuthGate.Wait(0))
                    {
                        try { client.Close(); } catch { }
                        continue;
                    }
                    client.NoDelay = true;
                    client.SendBufferSize = 262144;
                    client.ReceiveBufferSize = 262144;
                    try
                    {
                        client.Client.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.KeepAlive, true);
                    }
                    catch { }
                    _ = HandleClientAsync(client, token);
                }
            }
            catch (Exception ex)
            {
                if (!token.IsCancellationRequested)
                    Log($"TCP server error: {ex.Message}");
            }
        }

        private async Task HandleClientAsync(TcpClient client, CancellationToken token)
        {
            var remoteEp = (IPEndPoint)client.Client.RemoteEndPoint!;
            string remoteIp = remoteEp.Address.ToString();
            string connId = remoteEp.ToString();

            _clients[connId] = client;
            _authenticated[connId] = false;
            _sendLocks[connId] = new object();

            bool holdsPreAuthSlot = true;
            System.Threading.Timer? telemetryTimer = null;
            CryptoService? sessionCrypto = new CryptoService();
            byte[] serverNonce = RandomNumberGenerator.GetBytes(16);
            string serverNonceB64 = Convert.ToBase64String(serverNonce);
            string pcEphPubB64 = Convert.ToBase64String(sessionCrypto.PublicKey);

            Log($"Device connecting: {remoteIp} — Protocol v2 challenge sent");
            SendRawToClient(connId,
                $"WELCOME2:{_pairing.PcIdentityPublicKeyBase64}:{pcEphPubB64}:{serverNonceB64}\n");

            try
            {
                var stream = client.GetStream();
                using var lineStream = new MemoryStream(1024);
                byte[] buf = new byte[8192];

                while (!token.IsCancellationRequested && client.Connected)
                {
                    bool currentlyAuthed = _authenticated.TryGetValue(connId, out bool authedNow) && authedNow;
                    int maxLineBytes = currentlyAuthed ? MaxPostAuthLineBytes : MaxPreAuthLineBytes;
                    TimeSpan timeout = currentlyAuthed ? ReadIdleTimeout : PreAuthTimeout;

                    int n;
                    using (var readCts = CancellationTokenSource.CreateLinkedTokenSource(token))
                    {
                        readCts.CancelAfter(timeout);
                        n = await stream.ReadAsync(buf, 0, buf.Length, readCts.Token);
                    }
                    if (n == 0) break;

                    int offset = 0;
                    while (offset < n)
                    {
                        int nlIndex = Array.IndexOf(buf, (byte)'\n', offset, n - offset);
                        int chunkLen = nlIndex >= 0 ? (nlIndex - offset) : (n - offset);

                        if (lineStream.Length + chunkLen > maxLineBytes)
                        {
                            Log($"Oversized frame (>{maxLineBytes}B) from {remoteIp} — dropping.");
                            return;
                        }

                        if (chunkLen > 0)
                            lineStream.Write(buf, offset, chunkLen);

                        if (nlIndex < 0)
                            break;

                        string line = Encoding.UTF8.GetString(lineStream.GetBuffer(), 0, (int)lineStream.Length).Trim();
                        lineStream.SetLength(0);
                        offset = nlIndex + 1;

                        if (string.IsNullOrEmpty(line)) continue;

                        bool isAuth = _authenticated.TryGetValue(connId, out bool authed) && authed;
                        if (!isAuth)
                        {
                            if (sessionCrypto == null ||
                                !await HandlePreAuthLineAsync(line, connId, remoteIp, pcEphPubB64, serverNonce, serverNonceB64, sessionCrypto))
                                return;

                            if (_authenticated.TryGetValue(connId, out bool nowAuthed) && nowAuthed)
                            {
                                sessionCrypto = null;
                                if (holdsPreAuthSlot)
                                {
                                    _preAuthGate.Release();
                                    holdsPreAuthSlot = false;
                                }
                                telemetryTimer?.Dispose();
                                telemetryTimer = new System.Threading.Timer(_ => PushTelemetry(connId), null,
                                    TimeSpan.FromSeconds(1), TimeSpan.FromSeconds(2));
                            }
                            continue;
                        }

                        if (!await HandleAuthenticatedLineAsync(line, connId, remoteIp))
                            return;
                    }
                }
            }
            catch (OperationCanceledException)
            {
                if (!token.IsCancellationRequested)
                    Log($"Client {remoteIp} timeout — closing.");
            }
            catch (Exception ex)
            {
                if (!token.IsCancellationRequested)
                    Log($"Client {remoteIp} error: {ex.Message}");
            }
            finally
            {
                if (holdsPreAuthSlot)
                    _preAuthGate.Release();
                telemetryTimer?.Dispose();
                sessionCrypto?.Dispose();
                bool wasAuthed = _authenticated.TryRemove(connId, out bool a) && a;
                _clients.TryRemove(connId, out _);
                _sendLocks.TryRemove(connId, out _);
                _sessionDeviceIds.TryRemove(connId, out _);
                if (_cryptos.TryRemove(connId, out var c)) c.Dispose();
                try { client.Close(); } catch { }

                if (wasAuthed && !_authenticated.Values.Any(v => v))
                {
                    OnClientDisconnected?.Invoke(remoteIp);
                    Log($"Mobile disconnected: {remoteIp}");
                }
            }
        }

        private async Task<bool> HandlePreAuthLineAsync(
            string line,
            string connId,
            string remoteIp,
            string pcEphPubB64,
            byte[] serverNonce,
            string serverNonceB64,
            CryptoService sessionCrypto)
        {
            if (_pairing.IsRateLimited(remoteIp, out int cooldownSec))
            {
                SendRawToClient(connId, $"RATE_LIMIT:{cooldownSec}\n");
                Log($"RATE_LIMIT active for {remoteIp} ({cooldownSec}s)");
                return false;
            }

            if (_pairing.EnsureValidPin())
                OnPinChanged?.Invoke(_pairing.CurrentPin);

            if (line.StartsWith("AUTH2:", StringComparison.Ordinal))
            {
                // Format: AUTH2:<devId>:<devName>:<mobileIdPub>:<mobileEphPub>:<clientNonce>:<authMode>:<proof>
                // authMode: 0 = pair token reconnect, 1 = 6-digit PIN, 2 = 128-bit QR secret
                var parts = line.Substring(6).Split(':', 7);
                if (parts.Length == 7)
                {
                    string deviceId = parts[0];
                    string deviceName = PairingService.SanitizeDeviceName(parts[1]);
                    string mobileIdPubB64 = parts[2];
                    string mobileEphPubB64 = parts[3];
                    string clientNonceB64 = parts[4];
                    string authMode = parts[5];
                    string proofB64 = parts[6];

                    try
                    {
                        if (!PairingService.IsValidDeviceId(deviceId))
                            throw new ArgumentException("Invalid device ID.");

                        byte[] mobileIdPub = Convert.FromBase64String(mobileIdPubB64);
                        byte[] mobileEphPub = Convert.FromBase64String(mobileEphPubB64);
                        byte[] clientNonce = Convert.FromBase64String(clientNonceB64);
                        byte[] clientProof = Convert.FromBase64String(proofB64);

                        if (mobileIdPub.Length != 32 || mobileEphPub.Length != 32 ||
                            clientNonce.Length != 16 || clientProof.Length != 32)
                            throw new ArgumentException("Invalid AUTH2 field length.");

                        byte[] salt = new byte[serverNonce.Length + clientNonce.Length];
                        Buffer.BlockCopy(serverNonce, 0, salt, 0, serverNonce.Length);
                        Buffer.BlockCopy(clientNonce, 0, salt, serverNonce.Length, clientNonce.Length);

                        sessionCrypto.DeriveSessionKeys(mobileEphPub, salt, isServer: true);
                        string transcript = PairingService.BuildAuthTranscript(
                            deviceId,
                            mobileIdPubB64,
                            _pairing.PcIdentityPublicKeyBase64,
                            pcEphPubB64,
                            mobileEphPubB64,
                            serverNonceB64,
                            clientNonceB64);

                        byte[]? authSecret = null;
                        string newPairTokenB64 = string.Empty;
                        bool pairUsed = false;

                        if (authMode == "2" && !_pairing.IsPinExpired)
                        {
                            byte[] qrBytes = _pairing.CurrentQrSecretBytes;
                            if (sessionCrypto.VerifyProof("C2S", transcript, qrBytes, clientProof))
                            {
                                authSecret = qrBytes;
                                pairUsed = true;
                            }
                        }
                        else if (authMode == "1" && !_pairing.IsPinExpired)
                        {
                            byte[] pinBytes = _pairing.CurrentPinBytes;
                            if (sessionCrypto.VerifyProof("C2S", transcript, pinBytes, clientProof))
                            {
                                bool approved = true;
                                if (RequirePinApproval && OnPairApprovalRequested != null)
                                {
                                    approved = await OnPairApprovalRequested(
                                        new PendingPairRequest(deviceId, deviceName, remoteIp));
                                }

                                if (approved)
                                {
                                    authSecret = pinBytes;
                                    pairUsed = true;
                                }
                                else
                                {
                                    SendRawToClient(connId, "AUTH_DENIED\n");
                                    Log($"PIN pairing denied by PC user for {deviceName} ({remoteIp}).");
                                    return false;
                                }
                            }
                        }

                        if (authSecret == null && authMode == "0")
                        {
                            byte[]? storedToken = _pairing.GetAuthorizedPairToken(deviceId, mobileIdPubB64);
                            if (storedToken != null &&
                                sessionCrypto.VerifyProof("C2S", transcript, storedToken, clientProof))
                            {
                                authSecret = storedToken;
                            }
                        }

                        if (authSecret != null)
                        {
                            _pairing.RecordSuccess(remoteIp);

                            if (pairUsed)
                            {
                                var rec = _pairing.PairDevice(deviceId, deviceName, mobileIdPubB64);
                                newPairTokenB64 = rec.PairTokenBase64;
                                OnPinChanged?.Invoke(_pairing.CurrentPin);
                            }

                            byte[] serverProof = sessionCrypto.ComputeProof("S2C", transcript, authSecret);

                            bool hadOtherAuthed = _authenticated.Any(kv => kv.Key != connId && kv.Value);

                            _sessionDeviceIds[connId] = deviceId;
                            _cryptos[connId] = sessionCrypto;
                            _authenticated[connId] = true;

                            SendToClient(connId, $"READY2:{Convert.ToBase64String(serverProof)}:{newPairTokenB64}");

                            DisconnectAllClients(exceptClientId: connId);

                            if (!hadOtherAuthed)
                                OnClientConnected?.Invoke(remoteIp);

                            string modeLabel = authMode == "2" ? "QR pair" : (pairUsed ? "PIN pair" : "token reconnect");
                            Log($"Mobile authenticated (Protocol v2, {modeLabel}): {deviceName} @ {remoteIp}");
                            return true;
                        }
                    }
                    catch (Exception ex)
                    {
                        Log($"AUTH2 error from {remoteIp}: {ex.Message}");
                    }
                }
            }

            bool rotated = _pairing.RecordFailure(remoteIp, out int retryAfter);
            if (rotated)
            {
                OnPinChanged?.Invoke(_pairing.CurrentPin);
                Log($"PIN auto-rotated after repeated failures from {remoteIp}.");
            }

            SendRawToClient(connId, retryAfter > 0 ? $"RATE_LIMIT:{retryAfter}\n" : "AUTH_FAIL\n");
            Log($"AUTH2 FAILED from {remoteIp} — dropping connection.");
            return false;
        }

        private Task<bool> HandleAuthenticatedLineAsync(string line, string connId, string remoteIp)
        {
            if (!line.StartsWith("ENC2:", StringComparison.Ordinal))
            {
                Log($"Unencrypted/invalid frame from {remoteIp} — dropping.");
                return Task.FromResult(false);
            }

            if (!_cryptos.TryGetValue(connId, out var crypto))
                return Task.FromResult(false);

            int secondColon = line.IndexOf(':', 5);
            if (secondColon <= 5 || !long.TryParse(line.AsSpan(5, secondColon - 5), out long seq))
            {
                Log($"Malformed ENC2 header from {remoteIp} — dropping.");
                return Task.FromResult(false);
            }

            if (!crypto.ValidateRxSeq(seq))
            {
                Log($"Replay/out-of-order seq ({seq}) from {remoteIp} — dropping.");
                return Task.FromResult(false);
            }

            byte[] cipher = Convert.FromBase64String(line.Substring(secondColon + 1));
            string plaintext = Encoding.UTF8.GetString(crypto.DecryptPacket(seq, cipher));

            if (plaintext == "BYE")
            {
                Log($"Mobile closed session cleanly: {remoteIp}");
                return Task.FromResult(false);
            }

            if (plaintext == "PING")
            {
                SendToClient(connId, "PONG");
                return Task.FromResult(true);
            }

            LogRedactedCommand(plaintext);
            _dispatcher?.Dispatch(connId, plaintext);
            return Task.FromResult(true);
        }

        private void LogRedactedCommand(string plaintext)
        {
            string cmdPart = plaintext.StartsWith("REQ:", StringComparison.Ordinal)
                ? plaintext[(plaintext.IndexOf(':', 4) + 1)..]
                : plaintext;

            if (cmdPart.StartsWith("CMD:", StringComparison.Ordinal))
            {
                var payload = cmdPart[4..];
                int pipe = payload.LastIndexOf('|');
                string action = pipe > 0 ? payload[..pipe] : payload;
                OnCommandReceived?.Invoke(action, pipe > 0 ? "arg" : "-");
            }
            else if (cmdPart.StartsWith("KEY:TYPE:", StringComparison.Ordinal))
            {
                OnCommandReceived?.Invoke("KEY:TYPE", $"{cmdPart.Length - 9} chars");
            }
            else if (cmdPart.StartsWith("SET:CLIPBOARD:", StringComparison.Ordinal))
            {
                OnCommandReceived?.Invoke("SET:CLIPBOARD", $"{cmdPart.Length - 14} chars");
            }
            else if (cmdPart.StartsWith("FILE:", StringComparison.Ordinal))
            {
                var parts = cmdPart.Split(':', 3);
                OnCommandReceived?.Invoke($"FILE:{(parts.Length > 1 ? parts[1] : "?")}", "fs");
            }
            else if (cmdPart.StartsWith("APP:", StringComparison.Ordinal))
            {
                var parts = cmdPart.Split(':', 3);
                OnCommandReceived?.Invoke($"APP:{(parts.Length > 1 ? parts[1] : "?")}", parts.Length > 2 ? parts[2] : "-");
            }
        }

        // ─────────────────────────────────────────────────────────────────────
        // Telemetry Push & Thread-safe Encrypted Frame Sending
        // ─────────────────────────────────────────────────────────────────────

        private void PushTelemetry(string connId)
        {
            try
            {
                if (!_authenticated.TryGetValue(connId, out bool authed) || !authed) return;
                string json = SystemInfoProvider.GetInfoJson();
                SendToClient(connId, $"TELEMETRY:{json}");
                OnTelemetryReceived?.Invoke(json);
            }
            catch { }
        }

        private void SendToClient(string connId, string message)
        {
            if (!_clients.TryGetValue(connId, out var client) || !client.Connected) return;
            var sendLock = _sendLocks.GetOrAdd(connId, _ => new object());
            lock (sendLock)
            {
                if (_cryptos.TryGetValue(connId, out var crypto) && crypto.IsReady)
                {
                    long seq = crypto.NextTxSeq();
                    byte[] encrypted = crypto.EncryptPacket(seq, Encoding.UTF8.GetBytes(message.TrimEnd('\n')));
                    WriteRaw(client, $"ENC2:{seq}:{Convert.ToBase64String(encrypted)}\n");
                    return;
                }
                WriteRaw(client, message.EndsWith('\n') ? message : message + "\n");
            }
        }

        private void SendRawToClient(string connId, string message)
        {
            if (!_clients.TryGetValue(connId, out var client) || !client.Connected) return;
            var sendLock = _sendLocks.GetOrAdd(connId, _ => new object());
            lock (sendLock)
            {
                WriteRaw(client, message);
            }
        }

        private static void WriteRaw(TcpClient client, string message)
        {
            try
            {
                var bytes = Encoding.UTF8.GetBytes(message);
                client.GetStream().Write(bytes, 0, bytes.Length);
            }
            catch { }
        }

        // ─────────────────────────────────────────────────────────────────────
        // Helpers
        // ─────────────────────────────────────────────────────────────────────

        internal static List<string> GetLocalIps()
        {
            return NetworkInterface.GetAllNetworkInterfaces()
                .Where(n => n.OperationalStatus == OperationalStatus.Up &&
                            n.NetworkInterfaceType != NetworkInterfaceType.Loopback &&
                            n.NetworkInterfaceType != NetworkInterfaceType.Tunnel)
                .OrderBy(n => GetInterfacePriority(n))
                .SelectMany(n => n.GetIPProperties().UnicastAddresses)
                .Where(a => a.Address.AddressFamily == AddressFamily.InterNetwork)
                .Select(a => a.Address.GetAddressBytes())
                .Where(b => !(b[0] == 169 && b[1] == 254))
                .Select(b => string.Join(".", b))
                .Distinct()
                .Take(4)
                .ToList();
        }

        internal static string GetPrimaryIp() =>
            GetLocalIps().FirstOrDefault() ?? "unknown";

        private static int GetInterfacePriority(NetworkInterface iface)
        {
            string desc = $"{iface.Name} {iface.Description}".ToLowerInvariant();
            if (desc.Contains("vethernet") || desc.Contains("wsl") || desc.Contains("hyper-v") ||
                desc.Contains("virtualbox") || desc.Contains("vmware") || desc.Contains("bluetooth") ||
                desc.Contains("tailscale") || desc.Contains("zerotier"))
                return 3;
            if (iface.NetworkInterfaceType == NetworkInterfaceType.Wireless80211)
                return 0;
            if (iface.NetworkInterfaceType == NetworkInterfaceType.Ethernet)
                return 1;
            return 2;
        }

        internal static void TryAddFirewallRules()
        {
            try
            {
                System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo
                {
                    FileName = "netsh",
                    Arguments = "advfirewall firewall add rule name=\"ProPcRemote-UDP\" dir=in action=allow protocol=UDP localport=45555",
                    CreateNoWindow = true, UseShellExecute = false
                })?.WaitForExit(2000);

                System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo
                {
                    FileName = "netsh",
                    Arguments = "advfirewall firewall add rule name=\"ProPcRemote-TCP\" dir=in action=allow protocol=TCP localport=45556",
                    CreateNoWindow = true, UseShellExecute = false
                })?.WaitForExit(2000);
            }
            catch { }
        }

        private void Log(string msg) => OnLogMessage?.Invoke(msg);
    }
}
