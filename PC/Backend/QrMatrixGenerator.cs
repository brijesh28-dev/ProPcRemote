using System;
using System.Collections.Generic;
using System.Text;

namespace ProPcRemote
{
    /// <summary>
    /// Dependency-free ISO 18004 QR Code matrix generator (Byte mode, ECC-L, Versions 1-10).
    /// Supports terminal UTF-8 half-block rendering for the CLI and raw bool[,] matrix for WPF.
    /// </summary>
    public static class QrMatrixGenerator
    {
        // Capacity in bytes (Byte mode, ECC-L) for versions 1..10
        private static readonly int[] ByteCapacityL = { 0, 17, 32, 53, 78, 106, 134, 154, 192, 230, 271 };
        // Total data codewords (ECC-L) for versions 1..10
        private static readonly int[] DataCodewordsL = { 0, 19, 34, 55, 80, 108, 136, 156, 194, 232, 274 };
        // ECC codewords per block (ECC-L) for versions 1..10
        private static readonly int[] EccPerBlockL = { 0, 7, 10, 15, 20, 26, 18, 20, 24, 30, 18 };
        // Number of blocks in group 1 / group 2 (ECC-L) for versions 1..10
        private static readonly int[] BlocksG1L = { 0, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2 };
        private static readonly int[] BlocksG2L = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2 };

        private static readonly int[][] AlignmentPositions =
        {
            Array.Empty<int>(),
            Array.Empty<int>(),
            new[] { 6, 18 },
            new[] { 6, 22 },
            new[] { 6, 26 },
            new[] { 6, 30 },
            new[] { 6, 34 },
            new[] { 6, 22, 38 },
            new[] { 6, 24, 42 },
            new[] { 6, 26, 46 },
            new[] { 6, 28, 50 },
        };

        private static readonly byte[] GfExp = new byte[512];
        private static readonly byte[] GfLog = new byte[256];

        static QrMatrixGenerator()
        {
            int x = 1;
            for (int i = 0; i < 255; i++)
            {
                GfExp[i] = (byte)x;
                GfLog[x] = (byte)i;
                x <<= 1;
                if ((x & 0x100) != 0) x ^= 0x11d;
            }
            for (int i = 255; i < 512; i++)
                GfExp[i] = GfExp[i - 255];
        }

        public static bool[,] Generate(string text)
        {
            byte[] data = Encoding.UTF8.GetBytes(text);
            int version = 1;
            while (version <= 10 && data.Length > ByteCapacityL[version])
                version++;
            if (version > 10)
                throw new ArgumentException($"QR payload too long ({data.Length} bytes, max 271).");

            int size = version * 4 + 17;
            byte[] codewords = EncodeData(data, version);
            byte[] finalMsg = InterleaveAndAddEcc(codewords, version);

            var modules = new bool[size, size];
            var isFunction = new bool[size, size];

            DrawFunctionPatterns(modules, isFunction, version, size);
            DrawCodewords(modules, isFunction, finalMsg, size);

            int bestMask = 0;
            int minPenalty = int.MaxValue;
            for (int mask = 0; mask < 8; mask++)
            {
                var candidate = (bool[,])modules.Clone();
                ApplyMask(candidate, isFunction, mask, size);
                DrawFormatBits(candidate, mask, size);
                int penalty = CalculatePenalty(candidate, size);
                if (penalty < minPenalty)
                {
                    minPenalty = penalty;
                    bestMask = mask;
                }
            }

            ApplyMask(modules, isFunction, bestMask, size);
            DrawFormatBits(modules, bestMask, size);
            return modules;
        }

        public static string RenderTerminal(string text, int quietZone = 2)
        {
            bool[,] m = Generate(text);
            int size = m.GetLength(0);
            int total = size + quietZone * 2;
            var sb = new StringBuilder();

            for (int y = 0; y < total; y += 2)
            {
                for (int x = 0; x < total; x++)
                {
                    bool top = IsDark(m, x - quietZone, y - quietZone, size);
                    bool bot = (y + 1 < total) && IsDark(m, x - quietZone, y + 1 - quietZone, size);
                    // Terminal typically has dark background, so invert: white modules = light blocks
                    sb.Append((top, bot) switch
                    {
                        (false, false) => '█',
                        (false, true) => '▀',
                        (true, false) => '▄',
                        (true, true) => ' ',
                    });
                }
                sb.AppendLine();
            }
            return sb.ToString();
        }

        private static bool IsDark(bool[,] m, int x, int y, int size)
        {
            if (x < 0 || y < 0 || x >= size || y >= size) return false;
            return m[y, x];
        }

        private static byte[] EncodeData(byte[] data, int version)
        {
            int totalDataCodewords = DataCodewordsL[version];
            var bits = new List<int>(totalDataCodewords * 8);

            void AppendBits(int val, int len)
            {
                for (int i = len - 1; i >= 0; i--)
                    bits.Add((val >> i) & 1);
            }

            AppendBits(0b0100, 4); // Byte mode
            AppendBits(data.Length, version >= 10 ? 16 : 8);
            foreach (byte b in data) AppendBits(b, 8);

            int terminator = Math.Min(4, totalDataCodewords * 8 - bits.Count);
            AppendBits(0, terminator);
            while (bits.Count % 8 != 0) bits.Add(0);

            var outBytes = new List<byte>(totalDataCodewords);
            for (int i = 0; i < bits.Count; i += 8)
            {
                byte b = 0;
                for (int j = 0; j < 8; j++) b = (byte)((b << 1) | bits[i + j]);
                outBytes.Add(b);
            }

            byte[] pad = { 0xEC, 0x11 };
            int p = 0;
            while (outBytes.Count < totalDataCodewords)
            {
                outBytes.Add(pad[p]);
                p ^= 1;
            }
            return outBytes.ToArray();
        }

        private static byte[] InterleaveAndAddEcc(byte[] data, int version)
        {
            int g1 = BlocksG1L[version];
            int g2 = BlocksG2L[version];
            int totalBlocks = g1 + g2;
            int eccLen = EccPerBlockL[version];
            int shortBlockLen = data.Length / totalBlocks;
            int longBlockLen = shortBlockLen + (g2 > 0 ? 1 : 0);

            var dataBlocks = new byte[totalBlocks][];
            var eccBlocks = new byte[totalBlocks][];
            int offset = 0;
            for (int i = 0; i < totalBlocks; i++)
            {
                int len = i < g1 ? shortBlockLen : longBlockLen;
                dataBlocks[i] = new byte[len];
                Array.Copy(data, offset, dataBlocks[i], 0, len);
                offset += len;
                eccBlocks[i] = ComputeEcc(dataBlocks[i], eccLen);
            }

            var result = new List<byte>(data.Length + totalBlocks * eccLen);
            int maxDataLen = Math.Max(shortBlockLen, longBlockLen);
            for (int i = 0; i < maxDataLen; i++)
                for (int b = 0; b < totalBlocks; b++)
                    if (i < dataBlocks[b].Length) result.Add(dataBlocks[b][i]);

            for (int i = 0; i < eccLen; i++)
                for (int b = 0; b < totalBlocks; b++)
                    result.Add(eccBlocks[b][i]);

            return result.ToArray();
        }

        private static byte[] ComputeEcc(byte[] data, int eccLen)
        {
            byte[] gen = new byte[eccLen + 1];
            gen[0] = 1;
            for (int i = 0; i < eccLen; i++)
            {
                byte root = GfExp[i];
                for (int j = i + 1; j >= 1; j--)
                    gen[j] ^= GfMul(gen[j - 1], root);
            }

            byte[] rem = new byte[eccLen];
            foreach (byte b in data)
            {
                byte factor = (byte)(b ^ rem[0]);
                Array.Copy(rem, 1, rem, 0, eccLen - 1);
                rem[eccLen - 1] = 0;
                for (int j = 0; j < eccLen; j++)
                    rem[j] ^= GfMul(gen[j + 1], factor);
            }
            return rem;
        }

        private static byte GfMul(byte a, byte b) =>
            (a == 0 || b == 0) ? (byte)0 : GfExp[GfLog[a] + GfLog[b]];

        private static void DrawFunctionPatterns(bool[,] m, bool[,] f, int version, int size)
        {
            void SetFn(int x, int y, bool dark)
            {
                if (x >= 0 && y >= 0 && x < size && y < size)
                {
                    m[y, x] = dark;
                    f[y, x] = true;
                }
            }

            void DrawFinder(int cx, int cy)
            {
                for (int dy = -4; dy <= 4; dy++)
                {
                    for (int dx = -4; dx <= 4; dx++)
                    {
                        int dist = Math.Max(Math.Abs(dx), Math.Abs(dy));
                        SetFn(cx + dx, cy + dy, dist != 2 && dist != 4);
                    }
                }
            }

            DrawFinder(3, 3);
            DrawFinder(size - 4, 3);
            DrawFinder(3, size - 4);

            for (int i = 8; i < size - 8; i++)
            {
                SetFn(i, 6, i % 2 == 0);
                SetFn(6, i, i % 2 == 0);
            }

            int[] align = AlignmentPositions[version];
            foreach (int ay in align)
            {
                foreach (int ax in align)
                {
                    if ((ax == 6 && ay == 6) ||
                        (ax == 6 && ay == size - 7) ||
                        (ax == size - 7 && ay == 6))
                        continue;

                    for (int dy = -2; dy <= 2; dy++)
                        for (int dx = -2; dx <= 2; dx++)
                            SetFn(ax + dx, ay + dy, Math.Max(Math.Abs(dx), Math.Abs(dy)) != 1);
                }
            }

            // Format info reservations + dark module
            for (int i = 0; i <= 8; i++)
            {
                if (i != 6) { f[8, i] = true; f[i, 8] = true; }
            }
            for (int i = size - 8; i < size; i++)
            {
                f[8, i] = true;
                f[i, 8] = true;
            }
            SetFn(8, size - 8, true);

            // Version info for >= 7
            if (version >= 7)
            {
                int vBits = version;
                for (int i = 0; i < 12; i++)
                    vBits = (vBits << 1) ^ (((vBits >> 11) & 1) * 0x1F25);
                int bits = (version << 12) | vBits;
                for (int i = 0; i < 18; i++)
                {
                    bool bit = ((bits >> i) & 1) != 0;
                    int a = size - 11 + (i % 3);
                    int b = i / 3;
                    SetFn(a, b, bit);
                    SetFn(b, a, bit);
                }
            }
        }

        private static void DrawCodewords(bool[,] m, bool[,] f, byte[] data, int size)
        {
            int bitIdx = 0;
            int totalBits = data.Length * 8;
            for (int right = size - 1; right >= 1; right -= 2)
            {
                if (right == 6) right = 5;
                for (int vert = 0; vert < size; vert++)
                {
                    for (int j = 0; j < 2; j++)
                    {
                        int x = right - j;
                        bool upward = ((right + 1) & 2) == 0;
                        int y = upward ? size - 1 - vert : vert;
                        if (!f[y, x] && bitIdx < totalBits)
                        {
                            m[y, x] = ((data[bitIdx >> 3] >> (7 - (bitIdx & 7))) & 1) != 0;
                            bitIdx++;
                        }
                    }
                }
            }
        }

        private static void ApplyMask(bool[,] m, bool[,] f, int mask, int size)
        {
            for (int y = 0; y < size; y++)
            {
                for (int x = 0; x < size; x++)
                {
                    if (f[y, x]) continue;
                    bool inv = mask switch
                    {
                        0 => (x + y) % 2 == 0,
                        1 => y % 2 == 0,
                        2 => x % 3 == 0,
                        3 => (x + y) % 3 == 0,
                        4 => (x / 3 + y / 2) % 2 == 0,
                        5 => x * y % 2 + x * y % 3 == 0,
                        6 => (x * y % 2 + x * y % 3) % 2 == 0,
                        7 => ((x + y) % 2 + x * y % 3) % 2 == 0,
                        _ => false
                    };
                    if (inv) m[y, x] = !m[y, x];
                }
            }
        }

        private static void DrawFormatBits(bool[,] m, int mask, int size)
        {
            int data = (0b01 << 3) | mask; // ECC-L (01) + mask
            int rem = data;
            for (int i = 0; i < 10; i++)
                rem = (rem << 1) ^ (((rem >> 9) & 1) * 0x537);
            int bits = ((data << 10) | rem) ^ 0x5412;

            // ISO 18004 format info is placed MSB (bit 14) to LSB (bit 0)
            for (int i = 0; i <= 5; i++) m[8, i] = ((bits >> (14 - i)) & 1) != 0;
            m[8, 7] = ((bits >> 8) & 1) != 0;
            m[8, 8] = ((bits >> 7) & 1) != 0;
            m[7, 8] = ((bits >> 6) & 1) != 0;
            for (int i = 0; i <= 5; i++) m[5 - i, 8] = ((bits >> (5 - i)) & 1) != 0;

            // Bottom-left 7 bits (14..8), preserving fixed dark module at (8, size - 8)
            for (int i = 0; i < 7; i++) m[size - 1 - i, 8] = ((bits >> (14 - i)) & 1) != 0;
            // Top-right 8 bits (7..0)
            for (int i = 0; i < 8; i++) m[8, size - 8 + i] = ((bits >> (7 - i)) & 1) != 0;
        }

        private static int CalculatePenalty(bool[,] m, int size)
        {
            int penalty = 0;
            for (int y = 0; y < size; y++)
            {
                int runX = 1, runY = 1;
                for (int x = 1; x < size; x++)
                {
                    if (m[y, x] == m[y, x - 1]) { runX++; if (runX == 5) penalty += 3; else if (runX > 5) penalty++; }
                    else runX = 1;

                    if (m[x, y] == m[x - 1, y]) { runY++; if (runY == 5) penalty += 3; else if (runY > 5) penalty++; }
                    else runY = 1;
                }
            }
            for (int y = 0; y < size - 1; y++)
                for (int x = 0; x < size - 1; x++)
                    if (m[y, x] == m[y, x + 1] && m[y, x] == m[y + 1, x] && m[y, x] == m[y + 1, x + 1])
                        penalty += 3;
            return penalty;
        }
    }
}
