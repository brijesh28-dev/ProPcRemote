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
using System.Threading.Channels;
using System.Threading.Tasks;
using ProPcRemote.Backend;
using ProPcRemote.Backend.Protocol;

namespace ProPcRemote
{
    public sealed record PendingPairRequest(string DeviceId, string DeviceName, string RemoteIp, string SasCode = "");

    public class NetworkServer
    {
        private readonly int _discoveryPort;
        private readonly int _tcpPort;
        private static readonly TimeSpan PreAuthTimeout = TimeSpan.FromSeconds(10);
        private static readonly TimeSpan ReadIdleTimeout = TimeSpan.FromSeconds(25);
        internal const int MaxPreAuthLineBytes = 64 * 1024;
        internal const int MaxPostAuthLineBytes = 16 * 1024 * 1024;
        private const int MaxConcurrentPreAuth = 16;
        private const int MaxOutboundQueueFrames = 512;

        private CancellationTokenSource? _cts;
        private UdpClient? _udpServer;
        private UdpClient? _udpBroadcastClient;
        private readonly object _udpSendLock = new();
        private TcpListener? _tcpListener;
        private readonly SemaphoreSlim _preAuthGate = new(MaxConcurrentPreAuth, MaxConcurrentPreAuth);

        private readonly ConcurrentDictionary<string, TcpClient> _clients = new();
        private readonly ConcurrentDictionary<string, bool> _authenticated = new();
        private readonly ConcurrentDictionary<string, CryptoService> _cryptos = new();
        private readonly ConcurrentDictionary<string, object> _sendLocks = new();
        private readonly ConcurrentDictionary<string, Channel<ReadOnlyMemory<byte>>> _txChannels = new();
        private readonly ConcurrentDictionary<string, Channel<ReadOnlyMemory<byte>>> _bulkTxChannels = new();
        private readonly ConcurrentDictionary<string, string> _sessionDeviceIds = new();

        private CommandDispatcher? _dispatcher;
        private readonly PairingService _pairing;
        private readonly IRemotePolicyStore _policy;
        private readonly BackendServices _services;
        private System.Threading.Timer? _broadcastTimer;

        public NetworkServer(
            int tcpPort = 45556,
            int discoveryPort = 45555,
            PairingService? pairingService = null,
            IRemotePolicyStore? policyStore = null,
            BackendServices? services = null)
        {
            _tcpPort = tcpPort;
            _discoveryPort = discoveryPort;
            _policy = policyStore ?? new InMemoryRemotePolicyStore();
            _services = services ?? BackendServices.CreateDefault(_policy);
            _pairing = pairingService ?? new PairingService(null, null, err => Log($"Security store warning: {err}"));
        }

        public TransferManager Transfers { get; } = new();

        public event Action<string>? OnLogMessage;
        public event Action<string>? OnClientConnected;
        public event Action<string, string>? OnDeviceSessionConnected; // deviceName, remoteIp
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
            return _pairing.BuildQrPayload(ips, ActiveTcpPort, GetPrimaryMacAddress(), Dns.GetHostName());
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
                        try { c.Close(); } catch (Exception ex) { Log($"Close revoked client failed: {ex.Message}"); }
                }
            }
            Log($"Revoked device {deviceId}.");
            return true;
        }

        public bool UpdateDevicePermissions(string deviceId, DevicePermissions permissions)
        {
            if (!_pairing.UpdateDevicePermissions(deviceId, permissions)) return false;
            foreach (var kv in _sessionDeviceIds.ToArray())
            {
                if (string.Equals(kv.Value, deviceId, StringComparison.Ordinal))
                    _dispatcher?.SetClientPermissions(kv.Key, permissions);
            }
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
            if (!_policy.Current.AllowFileAccess)
            {
                Log("File transfer policy disabled — cannot push files.");
                return results;
            }

            var activeClients = _authenticated.Where(kv => kv.Value).Select(kv => kv.Key).ToList();

            foreach (var rawPath in paths)
            {
                if (!_services.FileSandbox.IsPathSafeForRead(rawPath, out string safePath))
                {
                    Log($"Blocked outbound file offer: {rawPath}");
                    continue;
                }
                var info = new FileInfo(safePath);
                if (!info.Exists) continue;

                string sha = await Task.Run(() => _services.FileSandbox.ComputeFileSha256Hex(safePath));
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

            _dispatcher = new CommandDispatcher(SendToClient, _policy, _services, msg => Log(msg), Transfers);
            _ = Task.Run(() => SystemController.CleanupStalePartFiles(_services.FileSandbox.ResolveReceiveInboxPath(), TimeSpan.FromHours(24)));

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
            lock (_udpSendLock)
            {
                try { _udpBroadcastClient?.Dispose(); } catch { }
                _udpBroadcastClient = null;
            }
            _tcpListener?.Stop();
            foreach (var kv in _txChannels) { kv.Value.Writer.TryComplete(); }
            _txChannels.Clear();
            foreach (var kv in _bulkTxChannels) { kv.Value.Writer.TryComplete(); }
            _bulkTxChannels.Clear();
            foreach (var kv in _clients) { try { kv.Value.Close(); } catch { } }
            _clients.Clear();
            _authenticated.Clear();
            _sendLocks.Clear();
            _sessionDeviceIds.Clear();
            foreach (var kv in _cryptos) { try { kv.Value.Dispose(); } catch { } }
            _cryptos.Clear();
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

            lock (_udpSendLock)
            {
                _udpBroadcastClient ??= new UdpClient { EnableBroadcast = true };
                foreach (var ip in ips)
                {
                    try
                    {
                        string broadcast = GetSubnetBroadcast(ip);
                        _udpBroadcastClient.Send(msg, msg.Length, broadcast, _discoveryPort);
                    }
                    catch { }
                }

                try
                {
                    _udpBroadcastClient.Send(msg, msg.Length, "255.255.255.255", _discoveryPort);
                }
                catch { }
            }
        }

        private string GetSubnetBroadcast(string ipStr)
        {
            var iface = NetworkInterface.GetAllNetworkInterfaces()
                .Where(n => n.OperationalStatus == OperationalStatus.Up)
                .SelectMany(n => n.GetIPProperties().UnicastAddresses)
                .FirstOrDefault(a =>
                    a.Address.AddressFamily == AddressFamily.InterNetwork &&
                    a.Address.ToString() == ipStr);

            if (iface == null || iface.IPv4Mask == null) return "255.255.255.255";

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
                    client.SendBufferSize = 1024 * 1024;
                    client.ReceiveBufferSize = 1024 * 1024;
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

            var txChannel = Channel.CreateBounded<ReadOnlyMemory<byte>>(
                new BoundedChannelOptions(MaxOutboundQueueFrames)
                {
                    SingleReader = true,
                    FullMode = BoundedChannelFullMode.Wait,
                });
            var bulkTxChannel = Channel.CreateBounded<ReadOnlyMemory<byte>>(
                new BoundedChannelOptions(MaxOutboundQueueFrames)
                {
                    SingleReader = true,
                    FullMode = BoundedChannelFullMode.Wait,
                });
            _txChannels[connId] = txChannel;
            _bulkTxChannels[connId] = bulkTxChannel;

            bool holdsPreAuthSlot = true;
            System.Threading.Timer? telemetryTimer = null;
            using var clientCts = CancellationTokenSource.CreateLinkedTokenSource(token);
            CryptoService? sessionCrypto = new CryptoService();
            byte[] serverNonce = RandomNumberGenerator.GetBytes(16);
            string serverNonceB64 = Convert.ToBase64String(serverNonce);
            string pcEphPubB64 = Convert.ToBase64String(sessionCrypto.PublicKey);

            var stream = client.GetStream();
            var outboundTask = ProcessOutboundAsync(
                connId, client, stream, txChannel.Reader, bulkTxChannel.Reader, clientCts.Token);

            Log($"Device connecting: {remoteIp} — Protocol v3 challenge sent");
            SendRawToClient(connId,
                $"WELCOME3:{_pairing.PcIdentityPublicKeyBase64}:{pcEphPubB64}:{serverNonceB64}:v3,bin3,wol,clip\n");

            try
            {
                var demux = new MuxFrameDecoder(MaxPreAuthLineBytes, MaxPostAuthLineBytes);
                var frames = new List<MuxFrame>(16);
                byte[] buf = new byte[256 * 1024];

                while (!clientCts.Token.IsCancellationRequested && client.Connected)
                {
                    bool currentlyAuthed = _authenticated.TryGetValue(connId, out bool authedNow) && authedNow;
                    int maxLineBytes = currentlyAuthed ? MaxPostAuthLineBytes : MaxPreAuthLineBytes;
                    demux.MaxTextLineBytes = maxLineBytes;
                    TimeSpan timeout = currentlyAuthed ? ReadIdleTimeout : PreAuthTimeout;

                    int n;
                    using (var readCts = CancellationTokenSource.CreateLinkedTokenSource(clientCts.Token))
                    {
                        readCts.CancelAfter(timeout);
                        n = await stream.ReadAsync(buf, 0, buf.Length, readCts.Token);
                    }
                    if (n == 0) break;

                    frames.Clear();
                    demux.Feed(buf.AsSpan(0, n), frames);

                    foreach (var frame in frames)
                    {
                        bool isAuth = _authenticated.TryGetValue(connId, out bool authed) && authed;
                        if (frame.IsBinary)
                        {
                            if (!isAuth)
                            {
                                Log($"Pre-auth binary frame rejected from {remoteIp}");
                                return;
                            }
                            if (!await HandleAuthenticatedBinaryFrameAsync(frame.Sequence, frame.BinaryAeadPayload!, connId, remoteIp))
                                return;
                            continue;
                        }

                        string line = frame.TextLine!;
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
                clientCts.Cancel();
                txChannel.Writer.TryComplete();
                bulkTxChannel.Writer.TryComplete();
                sessionCrypto?.Dispose();
                bool wasAuthed = _authenticated.TryRemove(connId, out bool a) && a;
                _clients.TryRemove(connId, out _);
                _txChannels.TryRemove(connId, out _);
                _bulkTxChannels.TryRemove(connId, out _);
                _sendLocks.TryRemove(connId, out _);
                _sessionDeviceIds.TryRemove(connId, out _);
                _dispatcher?.ClearClientPermissions(connId);
                if (_cryptos.TryRemove(connId, out var c)) c.Dispose();
                try { client.Close(); } catch { }
                try { await outboundTask; } catch { }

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

            bool isAuth3 = line.StartsWith("AUTH3:", StringComparison.Ordinal);
            bool isAuth2 = !isAuth3 && line.StartsWith("AUTH2:", StringComparison.Ordinal);
            if (isAuth3 || isAuth2)
            {
                // AUTH2: AUTH2:<devId>:<devName>:<mobileIdPub>:<mobileEphPub>:<clientNonce>:<authMode>:<proof>
                // AUTH3: AUTH3:<devId>:<devName>:<mobileIdPub>:<mobileEphPub>:<clientNonce>:<authMode>:<proof>:<caps>
                var parts = isAuth3
                    ? line.Substring(6).Split(':', 8)
                    : line.Substring(6).Split(':', 7);
                int expectedParts = isAuth3 ? 8 : 7;
                if (parts.Length == expectedParts)
                {
                    string deviceId = parts[0];
                    string deviceName = PairingService.SanitizeDeviceName(parts[1]);
                    string mobileIdPubB64 = parts[2];
                    string mobileEphPubB64 = parts[3];
                    string clientNonceB64 = parts[4];
                    string authMode = parts[5];
                    string proofB64 = parts[6];
                    string caps = isAuth3 ? parts[7].Trim() : "bin3";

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
                            throw new ArgumentException("Invalid AUTH field length.");

                        byte[] salt = new byte[serverNonce.Length + clientNonce.Length];
                        Buffer.BlockCopy(serverNonce, 0, salt, 0, serverNonce.Length);
                        Buffer.BlockCopy(clientNonce, 0, salt, serverNonce.Length, clientNonce.Length);

                        string sasCode = string.Empty;
                        string transcript;
                        if (isAuth3)
                        {
                            sasCode = sessionCrypto.DeriveSessionKeysV3(
                                _pairing.IdentityCrypto, mobileIdPub, mobileEphPub, salt, isServer: true);
                            transcript = PairingService.BuildAuthTranscriptV3(
                                caps,
                                authMode,
                                deviceId,
                                deviceName,
                                _pairing.PcIdentityPublicKeyBase64,
                                mobileIdPubB64,
                                pcEphPubB64,
                                mobileEphPubB64,
                                serverNonceB64,
                                clientNonceB64);
                        }
                        else
                        {
                            sessionCrypto.DeriveSessionKeys(mobileEphPub, salt, isServer: true);
                            transcript = PairingService.BuildAuthTranscript(
                                deviceId,
                                mobileIdPubB64,
                                _pairing.PcIdentityPublicKeyBase64,
                                pcEphPubB64,
                                mobileEphPubB64,
                                serverNonceB64,
                                clientNonceB64);
                        }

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
                                        new PendingPairRequest(deviceId, deviceName, remoteIp, sasCode));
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

                            PairedDeviceRecord? activeRec = pairUsed
                                ? _pairing.PairDevice(deviceId, deviceName, mobileIdPubB64)
                                : _pairing.FindDevice(deviceId);
                            if (pairUsed && activeRec != null)
                            {
                                newPairTokenB64 = activeRec.PairTokenBase64;
                                OnPinChanged?.Invoke(_pairing.CurrentPin);
                            }

                            byte[] serverProof = sessionCrypto.ComputeProof("S2C", transcript, authSecret);

                            bool hadOtherAuthed = _authenticated.Any(kv => kv.Key != connId && kv.Value);

                            _sessionDeviceIds[connId] = deviceId;
                            _cryptos[connId] = sessionCrypto;
                            _authenticated[connId] = true;
                            _dispatcher?.SetClientPermissions(
                                connId, activeRec?.EffectivePermissions ?? DevicePermissions.Full);

                            string readyMsg = isAuth3
                                ? $"READY3:{Convert.ToBase64String(serverProof)}:{newPairTokenB64}:{sasCode}:v3,bin3,wol,clip:{GetPrimaryMacAddress()}"
                                : $"READY2:{Convert.ToBase64String(serverProof)}:{newPairTokenB64}";
                            SendToClient(connId, readyMsg);

                            OnDeviceSessionConnected?.Invoke(deviceName, remoteIp);
                            if (!hadOtherAuthed)
                                OnClientConnected?.Invoke(remoteIp);

                            string protoLabel = isAuth3 ? "Protocol v3" : "Protocol v2";
                            string modeLabel = authMode == "2" ? "QR pair" : (pairUsed ? "PIN pair" : "token reconnect");
                            Log($"Mobile authenticated ({protoLabel}, {modeLabel}): {deviceName} @ {remoteIp}");
                            return true;
                        }
                    }
                    catch (Exception ex)
                    {
                        Log($"{(isAuth3 ? "AUTH3" : "AUTH2")} error from {remoteIp}: {ex.Message}");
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

            string plaintext;
            try
            {
                byte[] cipher = Convert.FromBase64String(line.Substring(secondColon + 1));
                plaintext = Encoding.UTF8.GetString(crypto.DecryptAndAcceptPacket(seq, cipher));
            }
            catch (Exception ex)
            {
                Log($"Frame authentication/replay rejection (seq={seq}) from {remoteIp}: {ex.Message}");
                return Task.FromResult(false);
            }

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

            if (plaintext == "CAPS:BIN3")
            {
                SendToClient(connId, "RSP:CAPS:BIN3,GET3");
                return Task.FromResult(true);
            }

            if (plaintext.StartsWith("REQ:", StringComparison.Ordinal))
            {
                int secondColonIdx = plaintext.IndexOf(':', 4);
                if (secondColonIdx > 4 &&
                    string.Equals(plaintext.Substring(secondColonIdx + 1), "CAPS:BIN3", StringComparison.Ordinal))
                {
                    string reqId = plaintext.Substring(4, secondColonIdx - 4);
                    SendToClient(connId, $"RSP:{reqId}:BIN3,GET3");
                    return Task.FromResult(true);
                }
            }

            LogRedactedCommand(plaintext);
            _dispatcher?.Dispatch(connId, plaintext);
            return Task.FromResult(true);
        }

        private Task<bool> HandleAuthenticatedBinaryFrameAsync(long seq, byte[] aeadPayload, string connId, string remoteIp)
        {
            if (!_cryptos.TryGetValue(connId, out var crypto))
                return Task.FromResult(false);

            DecodedInnerFrame decoded;
            try
            {
                byte[] plain = crypto.DecryptAndAcceptPacket(seq, aeadPayload);
                decoded = BinaryFrameCodec.DecodeInnerPayload(plain);
            }
            catch (Exception ex)
            {
                Log($"Binary frame auth/decode error (seq={seq}) from {remoteIp}: {ex.Message}");
                return Task.FromResult(false);
            }

            switch (decoded.Opcode)
            {
                case BinaryOpcode.TextCommand:
                {
                    string cmd = Encoding.UTF8.GetString(decoded.Body.Span).TrimEnd('\r', '\n');
                    if (cmd == "BYE") return Task.FromResult(false);
                    if (cmd == "PING") { SendToClient(connId, "PONG"); return Task.FromResult(true); }
                    LogRedactedCommand(cmd);
                    _dispatcher?.Dispatch(connId, cmd);
                    return Task.FromResult(true);
                }
                case BinaryOpcode.PutChunk:
                {
                    var snap = _policy.Current;
                    if (_dispatcher != null && !_dispatcher.ClientAllowsFiles(connId))
                    {
                        SendBinaryToClient(connId, BinaryFrameCodec.EncodeSimpleBinaryResponse(
                            BinaryOpcode.ErrorResponse, decoded.RequestId, Encoding.UTF8.GetBytes("BLOCKED:PERMISSION_DENIED")));
                        return Task.FromResult(true);
                    }
                    if (!snap.AllowFileAccess)
                    {
                        SendBinaryToClient(connId, BinaryFrameCodec.EncodeSimpleBinaryResponse(
                            BinaryOpcode.ErrorResponse, decoded.RequestId, Encoding.UTF8.GetBytes("BLOCKED:FILES_DISABLED")));
                        return Task.FromResult(true);
                    }
                    if (snap.SafeModeEnabled)
                    {
                        SendBinaryToClient(connId, BinaryFrameCodec.EncodeSimpleBinaryResponse(
                            BinaryOpcode.ErrorResponse, decoded.RequestId, Encoding.UTF8.GetBytes("BLOCKED:SAFE_MODE")));
                        return Task.FromResult(true);
                    }
                    var chunk = BinaryFrameCodec.DecodePutChunkBody(decoded.Body.Span);
                    bool ok = _services.FileSandbox.WriteFileChunkBytes(chunk.Path, chunk.Offset, chunk.Data.Span, chunk.IsFinal);
                    if (ok)
                    {
                        Transfers.RecordInboundChunk(chunk.Path, chunk.Offset, chunk.Data.Length, chunk.IsFinal);
                        SendBinaryToClient(connId, BinaryFrameCodec.EncodeSimpleBinaryResponse(
                            BinaryOpcode.OkResponse, decoded.RequestId, ReadOnlySpan<byte>.Empty));
                    }
                    else
                    {
                        SendBinaryToClient(connId, BinaryFrameCodec.EncodeSimpleBinaryResponse(
                            BinaryOpcode.ErrorResponse, decoded.RequestId, Encoding.UTF8.GetBytes("ERROR:PUTCHUNK_FAILED")));
                    }
                    return Task.FromResult(true);
                }
                case BinaryOpcode.GetChunk:
                {
                    var snap = _policy.Current;
                    if (_dispatcher != null && !_dispatcher.ClientAllowsFiles(connId))
                    {
                        SendBinaryToClient(connId, BinaryFrameCodec.EncodeSimpleBinaryResponse(
                            BinaryOpcode.ErrorResponse, decoded.RequestId, Encoding.UTF8.GetBytes("BLOCKED:PERMISSION_DENIED")));
                        return Task.FromResult(true);
                    }
                    if (!snap.AllowFileAccess)
                    {
                        SendBinaryToClient(connId, BinaryFrameCodec.EncodeSimpleBinaryResponse(
                            BinaryOpcode.ErrorResponse, decoded.RequestId, Encoding.UTF8.GetBytes("BLOCKED:FILES_DISABLED")));
                        return Task.FromResult(true);
                    }
                    var req = BinaryFrameCodec.DecodeGetChunkBody(decoded.Body.Span);
                    byte[] data = _services.FileSandbox.ReadFileChunkBytes(req.Path, req.Offset, req.Length);
                    if (data.Length > 0)
                    {
                        try
                        {
                            var fi = new FileInfo(req.Path);
                            Transfers.RecordOutboundChunk(req.Path, fi.Exists ? fi.Length : req.Offset + data.Length, req.Offset, data.Length);
                        }
                        catch { }
                        SendBinaryToClient(connId, BinaryFrameCodec.EncodeSimpleBinaryResponse(
                            BinaryOpcode.GetChunkResponse, decoded.RequestId, data), isBulk: true);
                    }
                    else
                    {
                        SendBinaryToClient(connId, BinaryFrameCodec.EncodeSimpleBinaryResponse(
                            BinaryOpcode.ErrorResponse, decoded.RequestId, Encoding.UTF8.GetBytes("ERROR:GETCHUNK_FAILED")));
                    }
                    return Task.FromResult(true);
                }
                default:
                    SendBinaryToClient(connId, BinaryFrameCodec.EncodeSimpleBinaryResponse(
                        BinaryOpcode.ErrorResponse, decoded.RequestId, Encoding.UTF8.GetBytes("ERROR:UNSUPPORTED_OPCODE")));
                    return Task.FromResult(true);
            }
        }

        private void SendBinaryToClient(string connId, byte[] innerPlaintext, bool isBulk = false)
        {
            if (!_clients.TryGetValue(connId, out var client) || !client.Connected) return;
            var targetDict = isBulk ? _bulkTxChannels : _txChannels;
            if (!targetDict.TryGetValue(connId, out var txChannel)) return;
            if (!_cryptos.TryGetValue(connId, out var crypto) || !crypto.IsReady) return;

            var sendLock = _sendLocks.GetOrAdd(connId, _ => new object());
            bool enqueued;
            lock (sendLock)
            {
                long seq = crypto.NextTxSeq();
                byte[] wireBytes = BinaryFrameCodec.EncodeEncryptedBinaryFrame(crypto, seq, innerPlaintext);
                enqueued = TryEnqueueFrame(txChannel, isTelemetry: false, wireBytes);
            }

            if (!enqueued)
            {
                Log($"Outbound binary TX queue full for {connId}; closing stalled session.");
                try { client.Close(); } catch { }
            }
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
                string json = _services.SystemInfo.GetInfoJson();
                SendToClient(connId, $"TELEMETRY:{json}");
                OnTelemetryReceived?.Invoke(json);
            }
            catch (Exception ex)
            {
                Log($"Telemetry error for {connId}: {ex.Message}");
            }
        }

        internal static bool IsBulkOutboundMessage(string message) =>
            message.Contains(":FILE_CHUNK:", StringComparison.Ordinal) ||
            message.Contains(":FILE_DATA:", StringComparison.Ordinal);

        internal static bool TryEnqueueFrame(
            Channel<ReadOnlyMemory<byte>> channel,
            bool isTelemetry,
            ReadOnlyMemory<byte> frame,
            int telemetryHighWatermark = MaxOutboundQueueFrames / 2)
        {
            if (isTelemetry && channel.Reader.Count > telemetryHighWatermark)
                return false;
            return channel.Writer.TryWrite(frame);
        }

        private void SendToClient(string connId, string message)
        {
            if (!_clients.TryGetValue(connId, out var client) || !client.Connected) return;
            bool isBulk = IsBulkOutboundMessage(message);
            var targetDict = isBulk ? _bulkTxChannels : _txChannels;
            if (!targetDict.TryGetValue(connId, out var txChannel)) return;
            bool isTelemetry = message.StartsWith("TELEMETRY:", StringComparison.Ordinal);

            var sendLock = _sendLocks.GetOrAdd(connId, _ => new object());
            bool enqueued;
            lock (sendLock)
            {
                if (isTelemetry && txChannel.Reader.Count > (MaxOutboundQueueFrames / 2))
                    return;

                byte[] wireBytes;
                if (_cryptos.TryGetValue(connId, out var crypto) && crypto.IsReady)
                {
                    long seq = crypto.NextTxSeq();
                    byte[] encrypted = crypto.EncryptPacket(seq, Encoding.UTF8.GetBytes(message.TrimEnd('\n')));
                    wireBytes = Encoding.UTF8.GetBytes($"ENC2:{seq}:{Convert.ToBase64String(encrypted)}\n");
                }
                else
                {
                    string raw = message.EndsWith('\n') ? message : message + "\n";
                    wireBytes = Encoding.UTF8.GetBytes(raw);
                }
                enqueued = TryEnqueueFrame(txChannel, isTelemetry, wireBytes);
            }

            if (!enqueued && !isTelemetry)
            {
                Log($"Outbound TX queue full for {connId}; closing stalled session.");
                try { client.Close(); } catch { }
            }
        }

        private void SendRawToClient(string connId, string message)
        {
            if (!_clients.TryGetValue(connId, out var client) || !client.Connected) return;
            if (!_txChannels.TryGetValue(connId, out var txChannel)) return;
            var sendLock = _sendLocks.GetOrAdd(connId, _ => new object());
            lock (sendLock)
            {
                byte[] wireBytes = Encoding.UTF8.GetBytes(message);
                txChannel.Writer.TryWrite(wireBytes);
            }
        }

        internal static async Task DrainPriorityThenBulkAsync(
            ChannelReader<ReadOnlyMemory<byte>> priorityReader,
            ChannelReader<ReadOnlyMemory<byte>> bulkReader,
            Func<ReadOnlyMemory<byte>, Task> writeFrameAsync,
            CancellationToken token)
        {
            while (!token.IsCancellationRequested)
            {
                if (priorityReader.TryRead(out var prioFrame))
                {
                    await writeFrameAsync(prioFrame).ConfigureAwait(false);
                    continue;
                }
                if (bulkReader.TryRead(out var bulkFrame))
                {
                    await writeFrameAsync(bulkFrame).ConfigureAwait(false);
                    continue;
                }

                var pWait = priorityReader.WaitToReadAsync(token).AsTask();
                var bWait = bulkReader.WaitToReadAsync(token).AsTask();
                await Task.WhenAny(pWait, bWait).ConfigureAwait(false);
                if (priorityReader.Completion.IsCompleted && bulkReader.Completion.IsCompleted)
                    break;
            }
        }

        private async Task ProcessOutboundAsync(
            string connId,
            TcpClient client,
            NetworkStream stream,
            ChannelReader<ReadOnlyMemory<byte>> priorityReader,
            ChannelReader<ReadOnlyMemory<byte>> bulkReader,
            CancellationToken token)
        {
            try
            {
                await DrainPriorityThenBulkAsync(priorityReader, bulkReader, async frame =>
                {
                    using var writeCts = CancellationTokenSource.CreateLinkedTokenSource(token);
                    writeCts.CancelAfter(TimeSpan.FromSeconds(30));
                    await stream.WriteAsync(frame, writeCts.Token).ConfigureAwait(false);
                }, token).ConfigureAwait(false);
            }
            catch (OperationCanceledException) { }
            catch (Exception ex)
            {
                if (!token.IsCancellationRequested)
                    Log($"Async write error for {connId}: {ex.Message}");
                try { client.Close(); } catch { }
            }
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

        internal static string GetPrimaryMacAddress()
        {
            var nic = NetworkInterface.GetAllNetworkInterfaces()
                .Where(n => n.OperationalStatus == OperationalStatus.Up &&
                            n.NetworkInterfaceType != NetworkInterfaceType.Loopback &&
                            n.NetworkInterfaceType != NetworkInterfaceType.Tunnel)
                .OrderBy(GetInterfacePriority)
                .FirstOrDefault(n => n.GetPhysicalAddress().GetAddressBytes().Length == 6);
            if (nic == null) return string.Empty;
            byte[] bytes = nic.GetPhysicalAddress().GetAddressBytes();
            return string.Join(":", bytes.Select(b => b.ToString("X2")));
        }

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
            EnsurePrivateFirewallRule("ProPcRemote-UDP", "UDP", 45555);
            EnsurePrivateFirewallRule("ProPcRemote-TCP", "TCP", 45556);
        }

        private static void EnsurePrivateFirewallRule(string ruleName, string protocol, int port)
        {
            try
            {
                using var check = System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo
                {
                    FileName = "netsh",
                    Arguments = $"advfirewall firewall show rule name=\"{ruleName}\"",
                    RedirectStandardOutput = true,
                    RedirectStandardError = true,
                    CreateNoWindow = true,
                    UseShellExecute = false
                });
                if (check != null)
                {
                    check.WaitForExit(1500);
                    if (check.ExitCode == 0) return;
                }

                System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo
                {
                    FileName = "netsh",
                    Arguments = $"advfirewall firewall add rule name=\"{ruleName}\" dir=in action=allow protocol={protocol} localport={port} profile=private",
                    CreateNoWindow = true,
                    UseShellExecute = false
                })?.WaitForExit(2000);
            }
            catch (Exception ex)
            {
                System.Diagnostics.Debug.WriteLine($"Firewall rule setup skipped ({ruleName}): {ex.Message}");
            }
        }

        private void Log(string msg) => OnLogMessage?.Invoke(msg);
    }
}
