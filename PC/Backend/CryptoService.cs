using System;
using System.Buffers.Binary;
using System.Security.Cryptography;
using System.Text;

namespace ProPcRemote
{
    /// <summary>
    /// Protocol v2 cryptography: X25519 key exchange + HKDF-SHA256 directional session keys +
    /// AES-256-GCM with hybrid monotonic nonces and AAD binding + HMAC-SHA256 handshake confirmation.
    /// Wire packet layout: [nonce 12B (4B salt + 8B big-endian seq)][tag 16B][ciphertext NB]
    /// </summary>
    public sealed class CryptoService : IDisposable
    {
        private static readonly byte[] HkdfInfo = Encoding.UTF8.GetBytes("ProPcRemote-v2");

        private readonly byte[] _privateKey = new byte[32];
        private readonly byte[] _publicKey = new byte[32];
        private readonly byte[] _txSalt = new byte[4];
        private AesGcm? _txGcm;
        private AesGcm? _rxGcm;
        private byte[]? _authMacKey;
        private bool _isServer;
        private long _txSeq;
        private long _rxSeq = -1;

        public byte[] PublicKey => (byte[])_publicKey.Clone();
        public bool IsReady => _txGcm != null && _rxGcm != null;

        public CryptoService()
        {
            RandomNumberGenerator.Fill(_privateKey);
            Clamp(_privateKey);
            _publicKey = X25519ScalarMultBase(_privateKey);
        }

        private CryptoService(byte[] existingPrivateKey)
        {
            if (existingPrivateKey == null || existingPrivateKey.Length != 32)
                throw new ArgumentException("Expected 32-byte X25519 private key.", nameof(existingPrivateKey));
            Buffer.BlockCopy(existingPrivateKey, 0, _privateKey, 0, 32);
            Clamp(_privateKey);
            _publicKey = X25519ScalarMultBase(_privateKey);
        }

        public static CryptoService CreateFromPrivateKey(byte[] privateKey) => new(privateKey);

        public byte[] ExportPrivateKey() => (byte[])_privateKey.Clone();

        /// <summary>
        /// Derives directional AES-256-GCM keys and an HMAC-SHA256 handshake confirmation key via HKDF-SHA256.
        /// </summary>
        public void DeriveSessionKeys(byte[] peerEphemeralPublicKey, byte[] salt, bool isServer)
        {
            if (peerEphemeralPublicKey == null || peerEphemeralPublicKey.Length != 32)
                throw new ArgumentException("Expected 32-byte X25519 public key.", nameof(peerEphemeralPublicKey));
            if (salt == null || salt.Length == 0)
                throw new ArgumentException("HKDF salt must be non-empty.", nameof(salt));

            byte[] rawSecret = X25519ScalarMult(_privateKey, peerEphemeralPublicKey);
            if (CryptographicOperations.FixedTimeEquals(rawSecret, stackalloc byte[32]))
            {
                CryptographicOperations.ZeroMemory(rawSecret);
                throw new CryptographicException("Rejected low-order X25519 peer public key.");
            }
            byte[] okm = HKDF.DeriveKey(HashAlgorithmName.SHA256, rawSecret, 96, salt, HkdfInfo);
            CryptographicOperations.ZeroMemory(rawSecret);

            try
            {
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
                _rxSeq = -1;
            }
            finally
            {
                CryptographicOperations.ZeroMemory(okm);
            }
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
            if (seq <= _rxSeq) return false;
            _rxSeq = seq;
            return true;
        }

        public void Dispose()
        {
            _txGcm?.Dispose();
            _rxGcm?.Dispose();
            if (_authMacKey != null) CryptographicOperations.ZeroMemory(_authMacKey);
            CryptographicOperations.ZeroMemory(_txSalt);
            CryptographicOperations.ZeroMemory(_privateKey);
        }

        // ─────────────────────────────────────────────────────────────────────
        // RFC 7748 X25519 (Curve25519 Montgomery ladder)
        // ─────────────────────────────────────────────────────────────────────

        private static void Clamp(byte[] k)
        {
            k[0] &= 248;
            k[31] &= 127;
            k[31] |= 64;
        }

        private static byte[] X25519ScalarMultBase(byte[] scalar)
        {
            byte[] basePoint = new byte[32];
            basePoint[0] = 9;
            return X25519ScalarMult(scalar, basePoint);
        }

        private static byte[] X25519ScalarMult(byte[] scalar, byte[] uBytes)
        {
            byte[] k = (byte[])scalar.Clone();
            Clamp(k);

            long[] x1 = Unpack(uBytes);
            long[] x2 = new long[16]; x2[0] = 1;
            long[] z2 = new long[16];
            long[] x3 = (long[])x1.Clone();
            long[] z3 = new long[16]; z3[0] = 1;

            long[] a = new long[16], b = new long[16], c = new long[16], d = new long[16];
            long[] e = new long[16], f = new long[16];

            int swap = 0;
            for (int t = 254; t >= 0; t--)
            {
                int kt = (k[t >> 3] >> (t & 7)) & 1;
                swap ^= kt;
                CSwap(x2, x3, swap);
                CSwap(z2, z3, swap);
                swap = kt;

                Add(a, x2, z2);
                Sub(b, x2, z2);
                Add(c, x3, z3);
                Sub(d, x3, z3);
                Mul(e, a, d);
                Mul(f, c, b);
                Add(a, e, f);
                Sub(b, e, f);
                Mul(x3, a, a);
                Mul(z3, b, b);
                Mul(z3, z3, x1);

                Add(a, x2, z2);
                Mul(a, a, a);
                Sub(b, x2, z2);
                Mul(b, b, b);
                Sub(c, a, b);
                Mul(x2, a, b);
                Mul121665(d, c);
                Add(d, d, a);
                Mul(z2, c, d);
            }

            CSwap(x2, x3, swap);
            CSwap(z2, z3, swap);

            Invert(z2, z2);
            Mul(x2, x2, z2);
            return Pack(x2);
        }

        private static long[] Unpack(byte[] n)
        {
            long[] o = new long[16];
            for (int i = 0; i < 16; i++)
                o[i] = n[2 * i] + ((long)n[2 * i + 1] << 8);
            o[15] &= 0x7fff;
            return o;
        }

        private static byte[] Pack(long[] o)
        {
            long[] t = (long[])o.Clone();
            Carry(t);
            Carry(t);
            Carry(t);

            long[] m = new long[16];
            for (int j = 0; j < 2; j++)
            {
                m[0] = t[0] - 0xffed;
                for (int i = 1; i < 15; i++)
                {
                    m[i] = t[i] - 0xffff - ((m[i - 1] >> 16) & 1);
                    m[i - 1] &= 0xffff;
                }
                m[15] = t[15] - 0x7fff - ((m[14] >> 16) & 1);
                long b = (m[15] >> 16) & 1;
                m[14] &= 0xffff;
                CSwap(t, m, (int)(1 - b));
            }

            byte[] outBytes = new byte[32];
            for (int i = 0; i < 16; i++)
            {
                outBytes[2 * i] = (byte)(t[i] & 0xff);
                outBytes[2 * i + 1] = (byte)(t[i] >> 8);
            }
            return outBytes;
        }

        private static void CSwap(long[] p, long[] q, int b)
        {
            long c = ~(b - 1);
            for (int i = 0; i < 16; i++)
            {
                long t = c & (p[i] ^ q[i]);
                p[i] ^= t;
                q[i] ^= t;
            }
        }

        private static void Add(long[] o, long[] a, long[] b)
        {
            for (int i = 0; i < 16; i++) o[i] = a[i] + b[i];
        }

        private static void Sub(long[] o, long[] a, long[] b)
        {
            for (int i = 0; i < 16; i++) o[i] = a[i] - b[i];
        }

        private static void Mul121665(long[] o, long[] a)
        {
            long[] t = new long[31];
            for (int i = 0; i < 16; i++) t[i] = a[i] * 121665;
            Carry(t);
            for (int i = 0; i < 16; i++) o[i] = t[i];
        }

        private static void Mul(long[] o, long[] a, long[] b)
        {
            long[] t = new long[31];
            for (int i = 0; i < 16; i++)
                for (int j = 0; j < 16; j++)
                    t[i + j] += a[i] * b[j];
            for (int i = 0; i < 15; i++) t[i] += 38 * t[i + 16];
            for (int i = 0; i < 16; i++) o[i] = t[i];
            Carry(o);
            Carry(o);
        }

        private static void Carry(long[] o)
        {
            for (int i = 0; i < 16; i++)
            {
                o[i] += 1L << 16;
                long c = o[i] >> 16;
                o[(i + 1) * ((i < 15) ? 1 : 0)] += c - 1 + 37 * (c - 1) * ((i == 15) ? 1 : 0);
                o[i] -= c << 16;
            }
        }

        private static void Invert(long[] o, long[] i)
        {
            long[] c = (long[])i.Clone();
            for (int a = 253; a >= 0; a--)
            {
                Mul(c, c, c);
                if (a != 2 && a != 4) Mul(c, c, i);
            }
            Array.Copy(c, o, 16);
        }
    }
}
