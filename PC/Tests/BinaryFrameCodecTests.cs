using System;
using System.IO;
using System.Text;
using ProPcRemote.Backend;
using ProPcRemote.Backend.Protocol;
using Xunit;

namespace ProPcRemote.Tests
{
    public class BinaryFrameCodecTests : IDisposable
    {
        private readonly string _tempDir;

        public BinaryFrameCodecTests()
        {
            _tempDir = Path.Combine(Path.GetTempPath(), "ProPcRemote_Bin3_" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(_tempDir);
        }

        public void Dispose()
        {
            try { if (Directory.Exists(_tempDir)) Directory.Delete(_tempDir, recursive: true); } catch { }
        }

        [Fact]
        public void BinaryFrameCodec_RoundTripsPutChunkAndMuxInterleavedWithTextLines_EvenSplitAcrossSmallReads()
        {
            using var server = new CryptoService();
            using var client = new CryptoService();
            byte[] salt = new byte[32];
            new Random(7).NextBytes(salt);
            server.DeriveSessionKeys(client.PublicKey, salt, isServer: true);
            client.DeriveSessionKeys(server.PublicKey, salt, isServer: false);

            byte[] payload = new byte[64 * 1024 + 13];
            new Random(42).NextBytes(payload);

            byte[] inner = BinaryFrameCodec.EncodePutChunk(reqId: 17, @"C:\Docs\big.bin", offset: 1024, isFinal: false, payload);
            long seq = client.NextTxSeq();
            byte[] wireBin = BinaryFrameCodec.EncodeEncryptedBinaryFrame(client, seq, inner);

            byte[] textLine1 = Encoding.UTF8.GetBytes("ENC2:0:HELLO\n");
            byte[] textLine2 = Encoding.UTF8.GetBytes("PING\n");

            // Interleave text + split binary + text
            byte[] combined = new byte[textLine1.Length + wireBin.Length + textLine2.Length];
            Buffer.BlockCopy(textLine1, 0, combined, 0, textLine1.Length);
            Buffer.BlockCopy(wireBin, 0, combined, textLine1.Length, wireBin.Length);
            Buffer.BlockCopy(textLine2, 0, combined, textLine1.Length + wireBin.Length, textLine2.Length);

            var demux = new MuxFrameDecoder(maxTextLineBytes: 64 * 1024, maxBinaryFrameBytes: 16 * 1024 * 1024);
            // Feed in uneven 7-byte slices
            var frames = new System.Collections.Generic.List<MuxFrame>();
            for (int off = 0; off < combined.Length; off += 7)
            {
                int len = Math.Min(7, combined.Length - off);
                demux.Feed(combined.AsSpan(off, len), frames);
            }

            Assert.Equal(3, frames.Count);
            Assert.False(frames[0].IsBinary);
            Assert.Equal("ENC2:0:HELLO", frames[0].TextLine);

            Assert.True(frames[1].IsBinary);
            byte[] decrypted = server.DecryptAndAcceptPacket(frames[1].Sequence, frames[1].BinaryAeadPayload!);
            var decoded = BinaryFrameCodec.DecodeInnerPayload(decrypted);
            Assert.Equal(BinaryOpcode.PutChunk, decoded.Opcode);
            Assert.Equal(17u, decoded.RequestId);

            var chunk = BinaryFrameCodec.DecodePutChunkBody(decoded.Body.Span);
            Assert.Equal(@"C:\Docs\big.bin", chunk.Path);
            Assert.Equal(1024L, chunk.Offset);
            Assert.False(chunk.IsFinal);
            Assert.Equal(payload, chunk.Data.ToArray());

            Assert.False(frames[2].IsBinary);
            Assert.Equal("PING", frames[2].TextLine);
        }

        [Fact]
        public void MuxFrameDecoder_RejectsOversizedBinaryHeaderAndMalformedShortLength()
        {
            var demux = new MuxFrameDecoder(64 * 1024, maxBinaryFrameBytes: 1024 * 1024);
            byte[] oversizedHeader = { BinaryFrameCodec.MagicByte, 0x05, 0x00, 0x00, 0x00 }; // > 80MB
            var list = new System.Collections.Generic.List<MuxFrame>();
            Assert.Throws<InvalidDataException>(() => demux.Feed(oversizedHeader, list));

            var demux2 = new MuxFrameDecoder(64 * 1024, maxBinaryFrameBytes: 1024 * 1024);
            byte[] tooShortHeader = { BinaryFrameCodec.MagicByte, 0x00, 0x00, 0x00, 10 }; // < 36 minimum (8 seq + 28 aead)
            Assert.Throws<InvalidDataException>(() => demux2.Feed(tooShortHeader, list));
        }

        [Fact]
        public void CleanupStalePartFiles_DeletesExpiredPartialsAndPreservesFreshOnes()
        {
            string stalePart = Path.Combine(_tempDir, "old.bin.propc.part");
            string freshPart = Path.Combine(_tempDir, "new.bin.propc.part");
            string normalFile = Path.Combine(_tempDir, "keep.bin");

            File.WriteAllBytes(stalePart, new byte[] { 1, 2, 3 });
            File.SetLastWriteTimeUtc(stalePart, DateTime.UtcNow.AddHours(-30));
            File.WriteAllBytes(freshPart, new byte[] { 4, 5, 6 });
            File.WriteAllBytes(normalFile, new byte[] { 7, 8, 9 });

            int removed = SystemController.CleanupStalePartFiles(_tempDir, TimeSpan.FromHours(24));

            Assert.Equal(1, removed);
            Assert.False(File.Exists(stalePart));
            Assert.True(File.Exists(freshPart));
            Assert.True(File.Exists(normalFile));
        }

        [Fact]
        public void BinaryFrameCodec_RoundTripsGetChunkRequest()
        {
            byte[] inner = BinaryFrameCodec.EncodeGetChunk(reqId: 99, @"C:\Media\movie.mkv", offset: 1048576, length: 524288);
            var parsed = BinaryFrameCodec.DecodeInnerPayload(inner);
            Assert.Equal(BinaryOpcode.GetChunk, parsed.Opcode);
            Assert.Equal(99u, parsed.RequestId);

            var req = BinaryFrameCodec.DecodeGetChunkBody(parsed.Body.Span);
            Assert.Equal(@"C:\Media\movie.mkv", req.Path);
            Assert.Equal(1048576L, req.Offset);
            Assert.Equal(524288, req.Length);
        }
    }
}
