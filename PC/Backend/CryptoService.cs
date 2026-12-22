using System;
using System.Buffers.Binary;
using System.Security.Cryptography;
using System.Text;
using NSec.Cryptography;

namespace ProPcRemote
{
    /// <summary>
    /// Protocol v2 cryptography: native libsodium X25519 key exchange (NSec) + HKDF-SHA256
    /// directional session keys + AES-256-GCM with hybrid monotonic nonces and AAD binding +
    /// HMAC-SHA256 handshake confirmation.
    /// Wire packet layout: [nonce 12B (4B salt + 8B big-endian seq)][tag 16B][ciphertext NB]
    /// </summary>
    public sealed class CryptoService : IDisposable
    {
        private static readonly byte[] HkdfInfo = Encoding.UTF8.GetBytes("ProPcRemote-v2");
        private static readonly byte[] HkdfInfoV3 = Encoding.UTF8.GetBytes("ProPcRemote-v3");

        private readonly Key _key;
        private readonly byte[] _publicKey;
        private readonly byte[] _txSalt = new byte[4];
        private readonly object _rxLock = new();
        private AesGcm? _txGcm;
        private AesGcm? _rxGcm;
        private byte[]? _authMacKey;
        private bool _isServer;
        private long _txSeq;
        private long _rxSeq = -1;
        private bool _disposed;

        public byte[] PublicKey => (byte[])_publicKey.Clone();
        public bool IsReady => _txGcm != null && _rxGcm != null;

        public CryptoService(bool allowPrivateKeyExport = false)
        {
            var creation = new KeyCreationParameters
            {
                ExportPolicy = allowPrivateKeyExport
                    ? KeyExportPolicies.AllowPlaintextArchiving
                    : KeyExportPolicies.None
            };
            _key = Key.Create(KeyAgreementAlgorithm.X25519, creation);
            _publicKey = _key.PublicKey.Export(KeyBlobFormat.RawPublicKey);
        }

        private CryptoService(byte[] existingPrivateKey)
        {
            if (existingPrivateKey == null || existingPrivateKey.Length != 32)
                throw new ArgumentException("Expected 32-byte X25519 private key.", nameof(existingPrivateKey));

            _key = Key.Import(
                KeyAgreementAlgorithm.X25519,
                existingPrivateKey,
                KeyBlobFormat.RawPrivateKey,
                new KeyCreationParameters { ExportPolicy = KeyExportPolicies.None });
            _publicKey = _key.PublicKey.Export(KeyBlobFormat.RawPublicKey);
        }

        public static CryptoService CreateFromPrivateKey(byte[] privateKey) => new(privateKey);

        public byte[] ExportPrivateKey()
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            return _key.Export(KeyBlobFormat.RawPrivateKey);
        }

        /// <summary>
        /// Derives directional AES-256-GCM keys and an HMAC-SHA256 handshake confirmation key via HKDF-SHA256.
        /// </summary>
        public void DeriveSessionKeys(byte[] peerEphemeralPublicKey, byte[] salt, bool isServer)
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (peerEphemeralPublicKey == null || peerEphemeralPublicKey.Length != 32)
                throw new ArgumentException("Expected 32-byte X25519 public key.", nameof(peerEphemeralPublicKey));
            if (salt == null || salt.Length == 0)
                throw new ArgumentException("HKDF salt must be non-empty.", nameof(salt));

            PublicKey peerPub;
            try
            {
                peerPub = NSec.Cryptography.PublicKey.Import(
                    KeyAgreementAlgorithm.X25519,
                    peerEphemeralPublicKey,
                    KeyBlobFormat.RawPublicKey);
            }
            catch (FormatException ex)
            {
                throw new CryptographicException("Invalid X25519 peer public key.", ex);
            }

            using SharedSecret? sharedSecret = KeyAgreementAlgorithm.X25519.Agree(_key, peerPub);
            if (sharedSecret == null)
                throw new CryptographicException("Rejected low-order X25519 peer public key.");

            byte[] okm = new byte[96];
            try
            {
                KeyDerivationAlgorithm.HkdfSha256.DeriveBytes(sharedSecret, salt, HkdfInfo, okm);

                var kM2P = okm.AsSpan(0, 32);
                var kP2M = okm.AsSpan(32, 32);
                var macKey = okm.AsSpan(64, 32);

                _txGcm?.Dispose();
                _rxGcm?.Dispose();
                if (_authMacKey != null) CryptographicOperations.ZeroMemory(_authMacKey);

                _isServer = isServer;
                _txGcm = new AesGcm(isServer ? kP2M : kM2P, 16);
                _rxGcm = new AesGcm(isServer ? kM2P : kP2M, 16);
                _authMacKey = macKey.ToArray();

                RandomNumberGenerator.Fill(_txSalt);
                _txSeq = 0;
                lock (_rxLock)
                    _rxSeq = -1;
            }
            finally
            {
                CryptographicOperations.ZeroMemory(okm);
            }
        }

        /// <summary>
        /// Protocol v3 mutually authenticated key schedule (Noise-style ee || es || se):
        /// mixes ephemeral-ephemeral, clientEphemeral-serverStatic, and clientStatic-serverEphemeral DH
        /// into HKDF-SHA256(info="ProPcRemote-v3") and returns a 6-digit SAS verification code.
        /// </summary>
        public string DeriveSessionKeysV3(
            CryptoService staticIdentity,
            byte[] peerStaticPublicKey,
            byte[] peerEphemeralPublicKey,
            byte[] salt,
            bool isServer)
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (staticIdentity == null)
                throw new ArgumentNullException(nameof(staticIdentity));
            if (peerStaticPublicKey == null || peerStaticPublicKey.Length != 32)
                throw new ArgumentException("Expected 32-byte X25519 static public key.", nameof(peerStaticPublicKey));
            if (peerEphemeralPublicKey == null || peerEphemeralPublicKey.Length != 32)
                throw new ArgumentException("Expected 32-byte X25519 ephemeral public key.", nameof(peerEphemeralPublicKey));
            if (salt == null || salt.Length == 0)
                throw new ArgumentException("HKDF salt must be non-empty.", nameof(salt));

            byte[] ee = AgreeRawBytes(_key, peerEphemeralPublicKey);
            byte[] es = isServer
                ? AgreeRawBytes(staticIdentity._key, peerEphemeralPublicKey)
                : AgreeRawBytes(_key, peerStaticPublicKey);
            byte[] se = isServer
                ? AgreeRawBytes(_key, peerStaticPublicKey)
                : AgreeRawBytes(staticIdentity._key, peerEphemeralPublicKey);

            byte[] ikm = new byte[96];
            byte[] okm = new byte[100];
            try
            {
                Buffer.BlockCopy(ee, 0, ikm, 0, 32);
                Buffer.BlockCopy(es, 0, ikm, 32, 32);
                Buffer.BlockCopy(se, 0, ikm, 64, 32);

                HKDF.DeriveKey(HashAlgorithmName.SHA256, ikm, okm, salt, HkdfInfoV3);

                var kM2P = okm.AsSpan(0, 32);
                var kP2M = okm.AsSpan(32, 32);
                var macKey = okm.AsSpan(64, 32);
                uint sasNum = BinaryPrimitives.ReadUInt32BigEndian(okm.AsSpan(96, 4)) % 1_000_000u;

                _txGcm?.Dispose();
                _rxGcm?.Dispose();
                if (_authMacKey != null) CryptographicOperations.ZeroMemory(_authMacKey);

                _isServer = isServer;
                _txGcm = new AesGcm(isServer ? kP2M : kM2P, 16);
                _rxGcm = new AesGcm(isServer ? kM2P : kP2M, 16);
                _authMacKey = macKey.ToArray();

                RandomNumberGenerator.Fill(_txSalt);
                _txSeq = 0;
                lock (_rxLock)
                    _rxSeq = -1;

                return sasNum.ToString("D6");
            }
            finally
            {
                CryptographicOperations.ZeroMemory(ee);
                CryptographicOperations.ZeroMemory(es);
                CryptographicOperations.ZeroMemory(se);
                CryptographicOperations.ZeroMemory(ikm);
                CryptographicOperations.ZeroMemory(okm);
            }
        }

        private static byte[] AgreeRawBytes(Key localKey, byte[] peerPublicKeyBytes)
        {
            PublicKey peerPub;
            try
            {
                peerPub = NSec.Cryptography.PublicKey.Import(
                    KeyAgreementAlgorithm.X25519,
                    peerPublicKeyBytes,
                    KeyBlobFormat.RawPublicKey);
            }
            catch (FormatException ex)
            {
                throw new CryptographicException("Invalid X25519 peer public key.", ex);
            }

            var secretParams = new SharedSecretCreationParameters
            {
                ExportPolicy = KeyExportPolicies.AllowPlaintextArchiving
            };
            using SharedSecret? shared = KeyAgreementAlgorithm.X25519.Agree(localKey, peerPub, secretParams);
            if (shared == null)
                throw new CryptographicException("Rejected low-order X25519 peer public key.");

            byte[] raw = shared.Export(SharedSecretBlobFormat.RawSharedSecret);
            int nonZero = 0;
            foreach (byte b in raw) nonZero |= b;
            if (nonZero == 0)
                throw new CryptographicException("Rejected all-zero X25519 shared secret.");
            return raw;
        }

        public byte[] ComputeProof(string label, string transcript, byte[] secretBytes)
        {
            if (_authMacKey == null)
                throw new InvalidOperationException("Session keys not derived.");

            byte[] prefix = Encoding.UTF8.GetBytes($"{label}|{transcript}|");
            byte[] input = new byte[prefix.Length + secretBytes.Length];
            Buffer.BlockCopy(prefix, 0, input, 0, prefix.Length);
            Buffer.BlockCopy(secretBytes, 0, input, prefix.Length, secretBytes.Length);
            try
            {
                return HMACSHA256.HashData(_authMacKey, input);
            }
            finally
            {
                CryptographicOperations.ZeroMemory(input);
            }
        }

        public bool VerifyProof(string label, string transcript, byte[] secretBytes, byte[] candidateProof)
        {
            if (candidateProof == null || candidateProof.Length != 32) return false;
            byte[] expected = ComputeProof(label, transcript, secretBytes);
            return CryptographicOperations.FixedTimeEquals(expected, candidateProof);
        }

        public byte[] EncryptPacket(long seq, byte[] plaintext)
        {
            if (_txGcm == null)
                throw new InvalidOperationException("Session keys not derived.");
            if (seq <= 0)
                throw new ArgumentOutOfRangeException(nameof(seq), "Sequence number must be positive.");

            byte[] nonce = new byte[12];
            Buffer.BlockCopy(_txSalt, 0, nonce, 0, 4);
            BinaryPrimitives.WriteInt64BigEndian(nonce.AsSpan(4, 8), seq);

            string dir = _isServer ? "P2M" : "M2P";
            byte[] aad = Encoding.UTF8.GetBytes($"v2|{dir}|{seq}");

            byte[] ciphertext = new byte[plaintext.Length];
            byte[] tag = new byte[16];
            _txGcm.Encrypt(nonce, plaintext, ciphertext, tag, aad);

            byte[] output = new byte[12 + 16 + ciphertext.Length];
            Buffer.BlockCopy(nonce, 0, output, 0, 12);
            Buffer.BlockCopy(tag, 0, output, 12, 16);
            Buffer.BlockCopy(ciphertext, 0, output, 28, ciphertext.Length);
            return output;
        }

        /// <summary>
        /// Authenticates and decrypts an incoming encrypted packet FIRST, then validates and advances
        /// the monotonic receive sequence counter. Forged frames never mutate _rxSeq.
        /// </summary>
        public byte[] DecryptAndAcceptPacket(long seq, byte[] payload)
        {
            if (seq <= 0)
                throw new CryptographicException("Sequence number must be positive.");

            lock (_rxLock)
            {
                if (seq <= _rxSeq)
                    throw new CryptographicException($"Replay or out-of-order sequence {seq} (last={_rxSeq}).");
            }

            byte[] plaintext = DecryptPacket(seq, payload);

            lock (_rxLock)
            {
                if (seq <= _rxSeq)
                    throw new CryptographicException($"Replay or out-of-order sequence {seq} (last={_rxSeq}).");
                _rxSeq = seq;
            }

            return plaintext;
        }

        public byte[] DecryptPacket(long seq, byte[] payload)
        {
            if (_rxGcm == null)
                throw new InvalidOperationException("Session keys not derived.");
            if (payload == null || payload.Length < 28)
                throw new ArgumentException("Payload too short.", nameof(payload));

            var nonce = payload.AsSpan(0, 12);
            long nonceSeq = BinaryPrimitives.ReadInt64BigEndian(nonce.Slice(4, 8));
            if (nonceSeq != seq)
                throw new CryptographicException("Nonce sequence mismatch.");

            string dir = _isServer ? "M2P" : "P2M";
            byte[] aad = Encoding.UTF8.GetBytes($"v2|{dir}|{seq}");

            var tag = payload.AsSpan(12, 16);
            var ciphertext = payload.AsSpan(28);
            byte[] plaintext = new byte[ciphertext.Length];

            _rxGcm.Decrypt(nonce, ciphertext, tag, plaintext, aad);
            return plaintext;
        }

        public long NextTxSeq() => System.Threading.Interlocked.Increment(ref _txSeq);

        public bool ValidateRxSeq(long seq)
        {
            lock (_rxLock)
            {
                if (seq <= _rxSeq) return false;
                _rxSeq = seq;
                return true;
            }
        }

        public void Dispose()
        {
            if (_disposed) return;
            _disposed = true;
            _txGcm?.Dispose();
            _rxGcm?.Dispose();
            _key.Dispose();
            if (_authMacKey != null) CryptographicOperations.ZeroMemory(_authMacKey);
            CryptographicOperations.ZeroMemory(_txSalt);
        }
    }
}
