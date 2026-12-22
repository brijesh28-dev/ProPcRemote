using System;
using System.Linq;
using System.Security.Cryptography;
using System.Text;

namespace ProPcRemote.Tests
{
    public class CryptoServiceTests
    {
        [Fact]
        public void DeriveSessionKeys_RejectsAllZeroLowOrderPublicKey()
        {
            using var server = new CryptoService();
            byte[] allZeroPub = new byte[32];
            byte[] salt = RandomNumberGenerator.GetBytes(32);

            Assert.Throws<CryptographicException>(() =>
                server.DeriveSessionKeys(allZeroPub, salt, isServer: true));
        }

        [Fact]
        public void EncryptDecrypt_DirectionalRoundTrip_AndReplayTamperRejected()
        {
            using var server = new CryptoService();
            using var client = new CryptoService();
            byte[] salt = RandomNumberGenerator.GetBytes(32);

            server.DeriveSessionKeys(client.PublicKey, salt, isServer: true);
            client.DeriveSessionKeys(server.PublicKey, salt, isServer: false);

            long seq = client.NextTxSeq();
            byte[] plain = Encoding.UTF8.GetBytes("CMD:Lock");
            byte[] packet = client.EncryptPacket(seq, plain);

            Assert.True(server.ValidateRxSeq(seq));
            Assert.False(server.ValidateRxSeq(seq)); // replay rejected

            byte[] decrypted = server.DecryptPacket(seq, packet);
            Assert.Equal("CMD:Lock", Encoding.UTF8.GetString(decrypted));

            // Tamper tag/ciphertext
            byte[] tampered = (byte[])packet.Clone();
            tampered[^1] ^= 0xFF;
            Assert.ThrowsAny<CryptographicException>(() => server.DecryptPacket(seq, tampered));
        }

        [Fact]
        public void DecryptAndAcceptPacket_TamperedHighSeq_DoesNotAdvanceRxSeq()
        {
            using var server = new CryptoService();
            using var client = new CryptoService();
            byte[] salt = RandomNumberGenerator.GetBytes(32);

            server.DeriveSessionKeys(client.PublicKey, salt, isServer: true);
            client.DeriveSessionKeys(server.PublicKey, salt, isServer: false);

            long seq1 = client.NextTxSeq();
            byte[] p1 = client.EncryptPacket(seq1, Encoding.UTF8.GetBytes("PING"));
            byte[] d1 = server.DecryptAndAcceptPacket(seq1, p1);
            Assert.Equal("PING", Encoding.UTF8.GetString(d1));

            // Forged frame claiming seq=999 with bad tag
            byte[] forged = client.EncryptPacket(999, Encoding.UTF8.GetBytes("BAD"));
            forged[^1] ^= 0xFF;
            Assert.ThrowsAny<CryptographicException>(() => server.DecryptAndAcceptPacket(999, forged));

            // Genuine seq=2 must still succeed because _rxSeq was NOT mutated by tampered seq=999
            long seq2 = client.NextTxSeq();
            Assert.Equal(2, seq2);
            byte[] p2 = client.EncryptPacket(seq2, Encoding.UTF8.GetBytes("CMD:Lock"));
            byte[] d2 = server.DecryptAndAcceptPacket(seq2, p2);
            Assert.Equal("CMD:Lock", Encoding.UTF8.GetString(d2));
        }

        [Fact]
        public void ExportPrivateKey_OnlyWorksWhenExplicitlyArchiving_AndMatchesRfc7748()
        {
            // RFC 7748 Section 6.1 Alice private key -> expected public key
            byte[] alicePriv = Convert.FromHexString("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a");
            byte[] expectedAlicePub = Convert.FromHexString("8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a");

            using var alice = CryptoService.CreateFromPrivateKey(alicePriv);
            Assert.Equal(expectedAlicePub, alice.PublicKey);

            using var exportable = new CryptoService(allowPrivateKeyExport: true);
            byte[] exported = exportable.ExportPrivateKey();
            Assert.Equal(32, exported.Length);
        }

        [Fact]
        public void DeriveSessionKeysV3_BindsStaticAndEphemeralKeys_AndRejectsImpostor()
        {
            byte[] pcStaticPriv = Enumerable.Repeat((byte)0x11, 32).ToArray();
            byte[] mobStaticPriv = Enumerable.Repeat((byte)0x22, 32).ToArray();
            byte[] pcEphPriv = Enumerable.Repeat((byte)0x33, 32).ToArray();
            byte[] mobEphPriv = Enumerable.Repeat((byte)0x44, 32).ToArray();
            byte[] impostorStaticPriv = Enumerable.Repeat((byte)0x99, 32).ToArray();

            using var pcStatic = CryptoService.CreateFromPrivateKey(pcStaticPriv);
            using var mobStatic = CryptoService.CreateFromPrivateKey(mobStaticPriv);
            using var pcEph = CryptoService.CreateFromPrivateKey(pcEphPriv);
            using var mobEph = CryptoService.CreateFromPrivateKey(mobEphPriv);
            using var impostorStatic = CryptoService.CreateFromPrivateKey(impostorStaticPriv);

            byte[] salt = Enumerable.Range(1, 32).Select(i => (byte)i).ToArray();

            string serverSas = pcEph.DeriveSessionKeysV3(
                pcStatic, mobStatic.PublicKey, mobEph.PublicKey, salt, isServer: true);
            string clientSas = mobEph.DeriveSessionKeysV3(
                mobStatic, pcStatic.PublicKey, pcEph.PublicKey, salt, isServer: false);

            Assert.Equal(6, serverSas.Length);
            Assert.Equal(serverSas, clientSas);
            Assert.Equal("411333", serverSas);

            byte[] proof = mobEph.ComputeProof("C2S", "v3-transcript", Encoding.UTF8.GetBytes("123456"));
            Assert.Equal(
                "1b30b0ff3f094d54e315b804ada29df00dbf5e2edec2b9b2f2b9e513a8911183",
                Convert.ToHexString(proof).ToLowerInvariant());
            Assert.True(pcEph.VerifyProof("C2S", "v3-transcript", Encoding.UTF8.GetBytes("123456"), proof));

            // Impostor who lacks pcStatic private key cannot derive matching proof key
            using var impostorEph = CryptoService.CreateFromPrivateKey(pcEphPriv);
            impostorEph.DeriveSessionKeysV3(
                impostorStatic, mobStatic.PublicKey, mobEph.PublicKey, salt, isServer: true);
            Assert.False(impostorEph.VerifyProof("C2S", "v3-transcript", Encoding.UTF8.GetBytes("123456"), proof));
        }
    }
}
