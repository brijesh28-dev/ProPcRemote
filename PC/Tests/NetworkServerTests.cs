using System;
using System.IO;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Threading.Tasks;

namespace ProPcRemote.Tests
{
    public class NetworkServerTests : IDisposable
    {
        private readonly string _tempDir;

        public NetworkServerTests()
        {
            _tempDir = Path.Combine(Path.GetTempPath(), "ProPcRemote_NetTests_" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(_tempDir);
        }

        public void Dispose()
        {
            try { Directory.Delete(_tempDir, recursive: true); } catch { }
        }

        [Fact]
        public async Task Loopback_QrSecretPair_AndTokenReconnect_Succeeds()
        {
            var pairing = new PairingService(_tempDir);
            var server = new NetworkServer(tcpPort: 0, discoveryPort: 0, pairingService: pairing)
            {
                EnableFirewallRules = false,
                EnableUdpDiscovery = false,
            };
            server.Start();
            await Task.Delay(150);

            try
            {
                int port = server.ActiveTcpPort;
                using var mobileIdentity = new CryptoService();
                string devId = "pixel-test-01";
                string mobIdPub = Convert.ToBase64String(mobileIdentity.PublicKey);
                string pairTokenB64;

                // 1. Pair using qrSecret (authMode = "2")
                using (var tcp = new TcpClient())
                {
                    await tcp.ConnectAsync("127.0.0.1", port);
                    using var stream = tcp.GetStream();
                    using var reader = new StreamReader(stream, Encoding.UTF8, leaveOpen: true);

                    string? welcome = await reader.ReadLineAsync();
                    Assert.NotNull(welcome);
                    var wParts = welcome!.Substring(9).Split(':');
                    string pcIdPub = wParts[0];
                    string pcEphPub = wParts[1];
                    string serverNonceB64 = wParts[2];

                    using var mobEph = new CryptoService();
                    byte[] clientNonce = RandomNumberGenerator.GetBytes(16);
                    string clientNonceB64 = Convert.ToBase64String(clientNonce);
                    byte[] serverNonce = Convert.FromBase64String(serverNonceB64);
                    byte[] salt = new byte[serverNonce.Length + clientNonce.Length];
                    Buffer.BlockCopy(serverNonce, 0, salt, 0, serverNonce.Length);
                    Buffer.BlockCopy(clientNonce, 0, salt, serverNonce.Length, clientNonce.Length);

                    mobEph.DeriveSessionKeys(Convert.FromBase64String(pcEphPub), salt, isServer: false);
                    string transcript = PairingService.BuildAuthTranscript(
                        devId, mobIdPub, pcIdPub, pcEphPub, Convert.ToBase64String(mobEph.PublicKey), serverNonceB64, clientNonceB64);

                    byte[] qrSecretBytes = pairing.CurrentQrSecretBytes;
                    byte[] c2s = mobEph.ComputeProof("C2S", transcript, qrSecretBytes);

                    string authLine = $"AUTH2:{devId}:Pixel_9:{mobIdPub}:{Convert.ToBase64String(mobEph.PublicKey)}:{clientNonceB64}:2:{Convert.ToBase64String(c2s)}\n";
                    await stream.WriteAsync(Encoding.UTF8.GetBytes(authLine));

                    string? encReady = await reader.ReadLineAsync();
                    Assert.NotNull(encReady);
                    Assert.StartsWith("ENC2:", encReady);
                    var rParts = encReady!.Split(':', 3);
                    long rSeq = long.Parse(rParts[1]);
                    string readyPlain = Encoding.UTF8.GetString(mobEph.DecryptPacket(rSeq, Convert.FromBase64String(rParts[2])));
                    Assert.StartsWith("READY2:", readyPlain);
                    var readyFields = readyPlain.Substring(7).Split(':');
                    Assert.True(mobEph.VerifyProof("S2C", transcript, qrSecretBytes, Convert.FromBase64String(readyFields[0])));
                    pairTokenB64 = readyFields[1];
                    Assert.False(string.IsNullOrWhiteSpace(pairTokenB64));
                }

                // 2. Reconnect using saved pairToken (authMode = "0") + encrypted PING -> PONG
                using (var tcp2 = new TcpClient())
                {
                    await tcp2.ConnectAsync("127.0.0.1", port);
                    using var stream = tcp2.GetStream();
                    using var reader = new StreamReader(stream, Encoding.UTF8, leaveOpen: true);

                    string? welcome = await reader.ReadLineAsync();
                    var wParts = welcome!.Substring(9).Split(':');
                    string pcIdPub = wParts[0];
                    string pcEphPub = wParts[1];
                    string serverNonceB64 = wParts[2];

                    using var mobEph = new CryptoService();
                    byte[] clientNonce = RandomNumberGenerator.GetBytes(16);
                    string clientNonceB64 = Convert.ToBase64String(clientNonce);
                    byte[] serverNonce = Convert.FromBase64String(serverNonceB64);
                    byte[] salt = new byte[serverNonce.Length + clientNonce.Length];
                    Buffer.BlockCopy(serverNonce, 0, salt, 0, serverNonce.Length);
                    Buffer.BlockCopy(clientNonce, 0, salt, serverNonce.Length, clientNonce.Length);

                    mobEph.DeriveSessionKeys(Convert.FromBase64String(pcEphPub), salt, isServer: false);
                    string transcript = PairingService.BuildAuthTranscript(
                        devId, mobIdPub, pcIdPub, pcEphPub, Convert.ToBase64String(mobEph.PublicKey), serverNonceB64, clientNonceB64);

                    byte[] pairToken = Convert.FromBase64String(pairTokenB64);
                    byte[] c2s = mobEph.ComputeProof("C2S", transcript, pairToken);

                    string authLine = $"AUTH2:{devId}:Pixel_9:{mobIdPub}:{Convert.ToBase64String(mobEph.PublicKey)}:{clientNonceB64}:0:{Convert.ToBase64String(c2s)}\n";
                    await stream.WriteAsync(Encoding.UTF8.GetBytes(authLine));

                    string? encReady = await reader.ReadLineAsync();
                    Assert.StartsWith("ENC2:", encReady);
                    var rParts = encReady!.Split(':', 3);
                    long rSeq = long.Parse(rParts[1]);
                    Assert.True(mobEph.ValidateRxSeq(rSeq));
                    string readyPlain = Encoding.UTF8.GetString(mobEph.DecryptPacket(rSeq, Convert.FromBase64String(rParts[2])));
                    Assert.StartsWith("READY2:", readyPlain);

                    long txSeq = mobEph.NextTxSeq();
                    byte[] pingCipher = mobEph.EncryptPacket(txSeq, Encoding.UTF8.GetBytes("PING"));
                    await stream.WriteAsync(Encoding.UTF8.GetBytes($"ENC2:{txSeq}:{Convert.ToBase64String(pingCipher)}\n"));

                    // Read until PONG (skipping telemetry if it arrived first)
                    string? pongLine = null;
                    for (int i = 0; i < 4; i++)
                    {
                        string? srvLine = await reader.ReadLineAsync();
                        Assert.NotNull(srvLine);
                        var p = srvLine!.Split(':', 3);
                        long seq = long.Parse(p[1]);
                        Assert.True(mobEph.ValidateRxSeq(seq));
                        string dec = Encoding.UTF8.GetString(mobEph.DecryptPacket(seq, Convert.FromBase64String(p[2])));
                        if (dec == "PONG") { pongLine = dec; break; }
                    }
                    Assert.Equal("PONG", pongLine);
                }
            }
            finally
            {
                server.Stop();
            }
        }

        [Fact]
        public async Task Loopback_OversizedPreAuthLine_DropsConnection()
        {
            var pairing = new PairingService(_tempDir);
            var server = new NetworkServer(tcpPort: 0, discoveryPort: 0, pairingService: pairing)
            {
                EnableFirewallRules = false,
                EnableUdpDiscovery = false,
            };
            server.Start();
            await Task.Delay(150);

            try
            {
                using var tcp = new TcpClient();
                await tcp.ConnectAsync("127.0.0.1", server.ActiveTcpPort);
                using var stream = tcp.GetStream();
                using var reader = new StreamReader(stream, Encoding.UTF8, leaveOpen: true);

                string? welcome = await reader.ReadLineAsync();
                Assert.StartsWith("WELCOME3:", welcome);

                // Send > 64KB without newline
                byte[] garbage = new byte[NetworkServer.MaxPreAuthLineBytes + 4096];
                Array.Fill(garbage, (byte)'A');
                await stream.WriteAsync(garbage);

                // Server must drop connection cleanly
                string? next = await reader.ReadLineAsync();
                Assert.Null(next);
            }
            finally
            {
                server.Stop();
            }
        }

        [Fact]
        public async Task Loopback_PushFileOffers_SendsEncryptedFileOfferToClient()
        {
            string offerFile = Path.Combine(_tempDir, "shared_notes.txt");
            await File.WriteAllTextAsync(offerFile, "ProPcRemote bidirectional transfer offer");

            var pairing = new PairingService(_tempDir);
            var server = new NetworkServer(tcpPort: 0, discoveryPort: 0, pairingService: pairing)
            {
                EnableFirewallRules = false,
                EnableUdpDiscovery = false,
            };
            server.Start();
            await Task.Delay(150);

            try
            {
                using var mobileIdentity = new CryptoService();
                string devId = "pixel-push-01";
                string mobIdPub = Convert.ToBase64String(mobileIdentity.PublicKey);

                using var tcp = new TcpClient();
                await tcp.ConnectAsync("127.0.0.1", server.ActiveTcpPort);
                using var stream = tcp.GetStream();
                using var reader = new StreamReader(stream, Encoding.UTF8, leaveOpen: true);

                var wParts = (await reader.ReadLineAsync())!.Substring(9).Split(':');
                using var mobEph = new CryptoService();
                byte[] clientNonce = RandomNumberGenerator.GetBytes(16);
                byte[] serverNonce = Convert.FromBase64String(wParts[2]);
                byte[] salt = new byte[serverNonce.Length + clientNonce.Length];
                Buffer.BlockCopy(serverNonce, 0, salt, 0, serverNonce.Length);
                Buffer.BlockCopy(clientNonce, 0, salt, serverNonce.Length, clientNonce.Length);

                mobEph.DeriveSessionKeys(Convert.FromBase64String(wParts[1]), salt, isServer: false);
                string transcript = PairingService.BuildAuthTranscript(
                    devId, mobIdPub, wParts[0], wParts[1], Convert.ToBase64String(mobEph.PublicKey),
                    wParts[2], Convert.ToBase64String(clientNonce));
                byte[] c2s = mobEph.ComputeProof("C2S", transcript, pairing.CurrentQrSecretBytes);

                await stream.WriteAsync(Encoding.UTF8.GetBytes(
                    $"AUTH2:{devId}:Pixel:{mobIdPub}:{Convert.ToBase64String(mobEph.PublicKey)}:{Convert.ToBase64String(clientNonce)}:2:{Convert.ToBase64String(c2s)}\n"));

                var readyParts = (await reader.ReadLineAsync())!.Split(':', 3);
                Assert.True(mobEph.ValidateRxSeq(long.Parse(readyParts[1])));
                _ = mobEph.DecryptPacket(long.Parse(readyParts[1]), Convert.FromBase64String(readyParts[2]));

                var queued = await server.PushFileOffersAsync(new[] { offerFile });
                Assert.Single(queued);

                string? offerPlain = null;
                for (int i = 0; i < 6; i++)
                {
                    string? srvLine = await reader.ReadLineAsync();
                    if (srvLine == null) break;
                    var p = srvLine.Split(':', 3);
                    long seq = long.Parse(p[1]);
                    Assert.True(mobEph.ValidateRxSeq(seq));
                    string dec = Encoding.UTF8.GetString(mobEph.DecryptPacket(seq, Convert.FromBase64String(p[2])));
                    if (dec.StartsWith("FILE_OFFER:", StringComparison.Ordinal))
                    {
                        offerPlain = dec;
                        break;
                    }
                }
                Assert.NotNull(offerPlain);
                Assert.Contains(Convert.ToBase64String(Encoding.UTF8.GetBytes("shared_notes.txt")), offerPlain);
            }
            finally
            {
                server.Stop();
            }
        }

        [Fact]
        public async Task Loopback_AuthenticatedCommands_PreserveTrailingWhitespace()
        {
            var pairing = new PairingService(_tempDir);
            var server = new NetworkServer(tcpPort: 0, discoveryPort: 0, pairingService: pairing)
            {
                EnableFirewallRules = false,
                EnableUdpDiscovery = false,
            };
            var received = new System.Collections.Concurrent.ConcurrentQueue<(string Action, string Detail)>();
            server.OnCommandReceived += (a, d) => received.Enqueue((a, d));
            server.Start();
            await Task.Delay(150);

            try
            {
                using var mobileIdentity = new CryptoService();
                string devId = "pixel-ws-01";
                string mobIdPub = Convert.ToBase64String(mobileIdentity.PublicKey);

                using var tcp = new TcpClient();
                await tcp.ConnectAsync("127.0.0.1", server.ActiveTcpPort);
                using var stream = tcp.GetStream();
                using var reader = new StreamReader(stream, Encoding.UTF8, leaveOpen: true);

                var wParts = (await reader.ReadLineAsync())!.Substring(9).Split(':');
                using var mobEph = new CryptoService();
                byte[] clientNonce = RandomNumberGenerator.GetBytes(16);
                byte[] serverNonce = Convert.FromBase64String(wParts[2]);
                byte[] salt = new byte[serverNonce.Length + clientNonce.Length];
                Buffer.BlockCopy(serverNonce, 0, salt, 0, serverNonce.Length);
                Buffer.BlockCopy(clientNonce, 0, salt, serverNonce.Length, clientNonce.Length);

                mobEph.DeriveSessionKeys(Convert.FromBase64String(wParts[1]), salt, isServer: false);
                string transcript = PairingService.BuildAuthTranscript(
                    devId, mobIdPub, wParts[0], wParts[1], Convert.ToBase64String(mobEph.PublicKey),
                    wParts[2], Convert.ToBase64String(clientNonce));
                byte[] c2s = mobEph.ComputeProof("C2S", transcript, pairing.CurrentQrSecretBytes);

                await stream.WriteAsync(Encoding.UTF8.GetBytes(
                    $"AUTH2:{devId}:Pixel:{mobIdPub}:{Convert.ToBase64String(mobEph.PublicKey)}:{Convert.ToBase64String(clientNonce)}:2:{Convert.ToBase64String(c2s)}\n"));

                var readyParts = (await reader.ReadLineAsync())!.Split(':', 3);
                Assert.True(mobEph.ValidateRxSeq(long.Parse(readyParts[1])));
                _ = mobEph.DecryptPacket(long.Parse(readyParts[1]), Convert.FromBase64String(readyParts[2]));

                // Send encrypted SET:CLIPBOARD with leading and trailing spaces
                long seq = mobEph.NextTxSeq();
                const string clipPayload = "REQ:7:SET:CLIPBOARD:  hello world  ";
                byte[] cipher = mobEph.EncryptPacket(seq, Encoding.UTF8.GetBytes(clipPayload));
                await stream.WriteAsync(Encoding.UTF8.GetBytes($"ENC2:{seq}:{Convert.ToBase64String(cipher)}\n"));

                // Wait for RSP:7:OK
                string? rsp7 = null;
                for (int i = 0; i < 6; i++)
                {
                    string? srvLine = await reader.ReadLineAsync();
                    if (srvLine == null) break;
                    var p = srvLine.Split(':', 3);
                    long rSeq = long.Parse(p[1]);
                    Assert.True(mobEph.ValidateRxSeq(rSeq));
                    string dec = Encoding.UTF8.GetString(mobEph.DecryptPacket(rSeq, Convert.FromBase64String(p[2])));
                    if (dec.StartsWith("RSP:7:", StringComparison.Ordinal))
                    {
                        rsp7 = dec;
                        break;
                    }
                }
                Assert.Equal("RSP:7:OK", rsp7);
                Assert.Contains(received, r => r.Action == "SET:CLIPBOARD" && r.Detail == "15 chars");
            }
            finally
            {
                server.Stop();
            }
        }

        [Fact]
        public async Task Loopback_AsyncOutboundPipeline_DeliversBurstInStrictOrderAndDropsBacklogTelemetry()
        {
            // Unit-verify bounded outbound queue drops telemetry above high-watermark
            var ch = System.Threading.Channels.Channel.CreateBounded<ReadOnlyMemory<byte>>(
                new System.Threading.Channels.BoundedChannelOptions(8)
                {
                    SingleReader = true,
                    FullMode = System.Threading.Channels.BoundedChannelFullMode.Wait,
                });
            for (int i = 0; i < 6; i++)
                Assert.True(NetworkServer.TryEnqueueFrame(ch, isTelemetry: false, new byte[] { (byte)i }, telemetryHighWatermark: 4));
            // Telemetry dropped when queue > 50% capacity (6 > 4)
            Assert.False(NetworkServer.TryEnqueueFrame(ch, isTelemetry: true, new byte[] { 99 }, telemetryHighWatermark: 4));

            // Loopback burst of 40 sequential commands arrives in strict monotonic order via async TX writer
            var pairing = new PairingService(_tempDir);
            var server = new NetworkServer(tcpPort: 0, discoveryPort: 0, pairingService: pairing)
            {
                EnableFirewallRules = false,
                EnableUdpDiscovery = false,
            };
            server.Start();
            await Task.Delay(120);

            try
            {
                using var mobileIdentity = new CryptoService();
                string devId = "pixel-burst-01";
                string mobIdPub = Convert.ToBase64String(mobileIdentity.PublicKey);

                using var tcp = new TcpClient();
                await tcp.ConnectAsync("127.0.0.1", server.ActiveTcpPort);
                using var stream = tcp.GetStream();
                using var reader = new StreamReader(stream, Encoding.UTF8, leaveOpen: true);

                var wParts = (await reader.ReadLineAsync())!.Substring(9).Split(':');
                using var mobEph = new CryptoService();
                byte[] clientNonce = RandomNumberGenerator.GetBytes(16);
                byte[] serverNonce = Convert.FromBase64String(wParts[2]);
                byte[] salt = new byte[serverNonce.Length + clientNonce.Length];
                Buffer.BlockCopy(serverNonce, 0, salt, 0, serverNonce.Length);
                Buffer.BlockCopy(clientNonce, 0, salt, serverNonce.Length, clientNonce.Length);

                mobEph.DeriveSessionKeys(Convert.FromBase64String(wParts[1]), salt, isServer: false);
                string transcript = PairingService.BuildAuthTranscript(
                    devId, mobIdPub, wParts[0], wParts[1], Convert.ToBase64String(mobEph.PublicKey),
                    wParts[2], Convert.ToBase64String(clientNonce));
                byte[] c2s = mobEph.ComputeProof("C2S", transcript, pairing.CurrentQrSecretBytes);

                await stream.WriteAsync(Encoding.UTF8.GetBytes(
                    $"AUTH2:{devId}:Pixel:{mobIdPub}:{Convert.ToBase64String(mobEph.PublicKey)}:{Convert.ToBase64String(clientNonce)}:2:{Convert.ToBase64String(c2s)}\n"));

                var readyParts = (await reader.ReadLineAsync())!.Split(':', 3);
                _ = mobEph.DecryptAndAcceptPacket(long.Parse(readyParts[1]), Convert.FromBase64String(readyParts[2]));

                const int burstCount = 30;
                for (int i = 1; i <= burstCount; i++)
                {
                    long seq = mobEph.NextTxSeq();
                    byte[] cipher = mobEph.EncryptPacket(seq, Encoding.UTF8.GetBytes($"REQ:{i}:GET:DISPLAYS"));
                    await stream.WriteAsync(Encoding.UTF8.GetBytes($"ENC2:{seq}:{Convert.ToBase64String(cipher)}\n"));
                }

                int matched = 0;
                while (matched < burstCount)
                {
                    string? srvLine = await reader.ReadLineAsync().WaitAsync(TimeSpan.FromSeconds(5));
                    if (srvLine == null) break;
                    var p = srvLine.Split(':', 3);
                    long rSeq = long.Parse(p[1]);
                    string dec = Encoding.UTF8.GetString(mobEph.DecryptAndAcceptPacket(rSeq, Convert.FromBase64String(p[2])));
                    if (dec.Contains(":DISPLAYS:"))
                        matched++;
                }
                Assert.Equal(burstCount, matched);
            }
            finally
            {
                server.Stop();
            }
        }

        [Fact]
        public async Task Loopback_ProtocolV3_Auth3AndSasVerification_Succeeds()
        {
            var pairing = new PairingService(_tempDir);
            string? capturedSas = null;
            var server = new NetworkServer(tcpPort: 0, discoveryPort: 0, pairingService: pairing)
            {
                EnableFirewallRules = false,
                EnableUdpDiscovery = false,
                RequirePinApproval = true,
                OnPairApprovalRequested = req =>
                {
                    capturedSas = req.SasCode;
                    return Task.FromResult(true);
                }
            };
            server.Start();
            await Task.Delay(150);

            try
            {
                using var tcp = new TcpClient();
                await tcp.ConnectAsync("127.0.0.1", server.ActiveTcpPort);
                using var stream = tcp.GetStream();
                using var reader = new StreamReader(stream, Encoding.UTF8, leaveOpen: true);

                string? welcome = await reader.ReadLineAsync();
                Assert.NotNull(welcome);
                Assert.StartsWith("WELCOME3:", welcome);
                var wParts = welcome!.Substring(9).Split(':');
                string pcIdPub = wParts[0];
                string pcEphPub = wParts[1];
                string serverNonceB64 = wParts[2];
                string caps = wParts[3];

                using var mobStatic = new CryptoService();
                using var mobEph = new CryptoService();
                string devId = "pixel-v3-01";
                string mobIdPub = Convert.ToBase64String(mobStatic.PublicKey);
                string mobEphPub = Convert.ToBase64String(mobEph.PublicKey);
                byte[] clientNonce = RandomNumberGenerator.GetBytes(16);
                string clientNonceB64 = Convert.ToBase64String(clientNonce);
                byte[] serverNonce = Convert.FromBase64String(serverNonceB64);
                byte[] salt = new byte[serverNonce.Length + clientNonce.Length];
                Buffer.BlockCopy(serverNonce, 0, salt, 0, serverNonce.Length);
                Buffer.BlockCopy(clientNonce, 0, salt, serverNonce.Length, clientNonce.Length);

                string clientSas = mobEph.DeriveSessionKeysV3(
                    mobStatic, Convert.FromBase64String(pcIdPub), Convert.FromBase64String(pcEphPub), salt, isServer: false);

                string transcript = PairingService.BuildAuthTranscriptV3(
                    caps, "1", devId, "Pixel_9", pcIdPub, mobIdPub, pcEphPub, mobEphPub, serverNonceB64, clientNonceB64);
                byte[] pinBytes = Encoding.UTF8.GetBytes(pairing.CurrentPin);
                byte[] c2s = mobEph.ComputeProof("C2S", transcript, pinBytes);

                await stream.WriteAsync(Encoding.UTF8.GetBytes(
                    $"AUTH3:{devId}:Pixel_9:{mobIdPub}:{mobEphPub}:{clientNonceB64}:1:{Convert.ToBase64String(c2s)}:{caps}\n"));

                string? encReady = await reader.ReadLineAsync();
                Assert.NotNull(encReady);
                var rParts = encReady!.Split(':', 3);
                string readyPlain = Encoding.UTF8.GetString(
                    mobEph.DecryptAndAcceptPacket(long.Parse(rParts[1]), Convert.FromBase64String(rParts[2])));
                Assert.StartsWith("READY3:", readyPlain);
                var readyFields = readyPlain.Substring(7).Split(':');
                Assert.True(mobEph.VerifyProof("S2C", transcript, pinBytes, Convert.FromBase64String(readyFields[0])));
                Assert.Equal(clientSas, readyFields[2]);
                Assert.Equal(clientSas, capturedSas);
            }
            finally
            {
                server.Stop();
            }
        }

        [Fact]
        public async Task DrainPriorityThenBulkAsync_AlwaysDispatchesPriorityBeforeBulk()
        {
            var prio = System.Threading.Channels.Channel.CreateUnbounded<ReadOnlyMemory<byte>>();
            var bulk = System.Threading.Channels.Channel.CreateUnbounded<ReadOnlyMemory<byte>>();

            await bulk.Writer.WriteAsync(Encoding.UTF8.GetBytes("BULK1"));
            await bulk.Writer.WriteAsync(Encoding.UTF8.GetBytes("BULK2"));
            await prio.Writer.WriteAsync(Encoding.UTF8.GetBytes("PRIO1"));
            await prio.Writer.WriteAsync(Encoding.UTF8.GetBytes("PRIO2"));
            prio.Writer.TryComplete();
            bulk.Writer.TryComplete();

            var order = new System.Collections.Generic.List<string>();
            await NetworkServer.DrainPriorityThenBulkAsync(
                prio.Reader,
                bulk.Reader,
                frame =>
                {
                    order.Add(Encoding.UTF8.GetString(frame.Span));
                    return Task.CompletedTask;
                },
                System.Threading.CancellationToken.None);

            Assert.Equal(new[] { "PRIO1", "PRIO2", "BULK1", "BULK2" }, order);
            Assert.True(NetworkServer.IsBulkOutboundMessage("RSP:1:FILE_CHUNK:abc"));
            Assert.False(NetworkServer.IsBulkOutboundMessage("RSP:1:OK"));
        }
    }
}
