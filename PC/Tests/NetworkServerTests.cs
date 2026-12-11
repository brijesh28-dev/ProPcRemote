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
                Assert.StartsWith("WELCOME2:", welcome);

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
    }
}
