using System;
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
    }
}
