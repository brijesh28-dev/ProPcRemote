using System;
using System.IO;
using System.Text;

namespace ProPcRemote.Tests
{
    public class SystemControllerPathTests : IDisposable
    {
        private readonly string _tempDir;

        public SystemControllerPathTests()
        {
            _tempDir = Path.Combine(Path.GetTempPath(), "ProPcRemote_FileTests_" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(_tempDir);
        }

        public void Dispose()
        {
            SystemController.RestrictFilesToUserProfile = false;
            try { Directory.Delete(_tempDir, recursive: true); } catch { }
        }

        [Fact]
        public void PathGuard_BlocksProtectedAndSecretPathsForBothReadAndMutation()
        {
            string secretDir = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "ProPcRemote", "paired_devices.dat");

            Assert.False(SystemController.IsPathSafeForRead(secretDir, out _));
            Assert.False(SystemController.IsPathSafeForMutation(secretDir, out _));

            Assert.False(SystemController.IsPathSafeForMutation(@"C:\Windows\System32\cmd.exe", out _));
            Assert.False(SystemController.IsPathSafeForRead(@"\\127.0.0.1\c$\secret.txt", out _));
            Assert.False(SystemController.IsPathSafeForRead(@"\\.\PhysicalDrive0", out _));
            Assert.False(SystemController.IsPathSafeForMutation(@"C:\", out _));
        }

        [Fact]
        public void PathGuard_RestrictToUserProfile_BlocksOutsideProfile()
        {
            SystemController.RestrictFilesToUserProfile = true;
            string inside = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "test.txt");
            string outside = Path.Combine(Path.GetPathRoot(Environment.SystemDirectory) ?? @"C:\", "OutsideFolder", "file.txt");

            Assert.True(SystemController.IsPathSafeForRead(inside, out _));
            Assert.False(SystemController.IsPathSafeForRead(outside, out _));
            Assert.False(SystemController.IsPathSafeForMutation(outside, out _));
        }

        [Fact]
        public void ChunkedFileUploadAndDownload_RoundTripsExactBytes()
        {
            string filePath = Path.Combine(_tempDir, "payload.bin");
            byte[] original = new byte[5000];
            new Random(42).NextBytes(original);

            int half = 2500;
            string part1 = Convert.ToBase64String(original, 0, half);
            string part2 = Convert.ToBase64String(original, half, original.Length - half);

            Assert.True(SystemController.WriteFileChunkBase64(filePath, 0, part1, isFinal: false));
            Assert.True(SystemController.WriteFileChunkBase64(filePath, half, part2, isFinal: true));

            byte[] loaded = File.ReadAllBytes(filePath);
            Assert.Equal(original, loaded);

            string read1 = SystemController.ReadFileChunkBase64(filePath, 0, half);
            string read2 = SystemController.ReadFileChunkBase64(filePath, half, original.Length - half);
            byte[] combined = new byte[original.Length];
            Buffer.BlockCopy(Convert.FromBase64String(read1), 0, combined, 0, half);
            Buffer.BlockCopy(Convert.FromBase64String(read2), 0, combined, half, original.Length - half);
            Assert.Equal(original, combined);
        }

        [Fact]
        public async Task ConcurrentOutOfOrderChunks_WriteAndRead_RoundTripsExactBytes()
        {
            string filePath = Path.Combine(_tempDir, "pipelined_2mb.bin");
            const int sliceSize = 256 * 1024;
            const int totalBytes = 6 * sliceSize + 12345; // ~1.51 MB across 7 slices
            byte[] original = new byte[totalBytes];
            new Random(99).NextBytes(original);

            // Chunk 0 first (initializes .propc.part)
            Assert.True(SystemController.WriteFileChunkBase64(
                filePath, 0, Convert.ToBase64String(original, 0, sliceSize), isFinal: false));

            // Middle chunks 1..5 in parallel out-of-order (reversed scheduling + ThreadPool jitter)
            var midIndices = new[] { 5, 3, 1, 4, 2 };
            var tasks = new System.Threading.Tasks.Task<bool>[midIndices.Length];
            for (int i = 0; i < midIndices.Length; i++)
            {
                int chunkIdx = midIndices[i];
                tasks[i] = System.Threading.Tasks.Task.Run(() =>
                {
                    int off = chunkIdx * sliceSize;
                    return SystemController.WriteFileChunkBase64(
                        filePath, off, Convert.ToBase64String(original, off, sliceSize), isFinal: false);
                });
            }
            var results = await System.Threading.Tasks.Task.WhenAll(tasks);
            Assert.All(results, Assert.True);

            // Final chunk commits .propc.part -> final target
            int lastOffset = 6 * sliceSize;
            Assert.True(SystemController.WriteFileChunkBase64(
                filePath,
                lastOffset,
                Convert.ToBase64String(original, lastOffset, totalBytes - lastOffset),
                isFinal: true));

            byte[] loaded = await File.ReadAllBytesAsync(filePath);
            Assert.Equal(original, loaded);
        }

        [Fact]
        public void Sha256_ResumePartSize_UniqueInboxName_AndCommitHashVerification()
        {
            string filePath = Path.Combine(_tempDir, "hashcheck.bin");
            byte[] data = new byte[8192];
            new Random(77).NextBytes(data);
            string expectedHash = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(data)).ToLowerInvariant();

            Assert.True(SystemController.WriteFileChunkBase64(filePath, 0, Convert.ToBase64String(data), isFinal: false));
            Assert.Equal(data.Length, SystemController.GetPartialFileSize(filePath));
            Assert.False(File.Exists(filePath));

            // Wrong hash rejects promotion cleanly
            Assert.False(SystemController.CommitUploadedFileWithHash(filePath, new string('0', 64)));
            Assert.False(File.Exists(filePath));

            // Matching hash commits .propc.part -> final path
            Assert.True(SystemController.CommitUploadedFileWithHash(filePath, expectedHash));
            Assert.True(File.Exists(filePath));
            Assert.Equal(expectedHash, SystemController.ComputeFileSha256Hex(filePath));

            // Unique destination preserves original and picks "hashcheck (1).bin"
            string unique = SystemController.GetUniqueDestinationPath(filePath);
            Assert.EndsWith("hashcheck (1).bin", unique, StringComparison.OrdinalIgnoreCase);
        }

        [Fact]
        public void TransferManager_TracksLiveAndPeakSpeed_AndClearsCompleted()
        {
            var tm = new TransferManager();
            Assert.False(tm.HasActiveTransfers);

            tm.RecordInboundChunk(@"C:\Users\Public\demo.bin", offset: 0, chunkBytes: 1024 * 1024, isFinal: false);
            Assert.True(tm.HasActiveTransfers);
            Assert.Single(tm.GetSnapshot());

            tm.CompleteInbound(@"C:\Users\Public\demo.bin", totalBytes: 1024 * 1024, verified: true, sha256: "abc123");
            Assert.False(tm.HasActiveTransfers);
            var item = Assert.Single(tm.GetSnapshot());
            Assert.Equal(TransferStatus.Completed, item.Status);
            Assert.True(item.ChecksumVerified);
            Assert.True(tm.MaxPeakBytesPerSec >= 0);

            tm.ClearCompleted();
            Assert.Empty(tm.GetSnapshot());
        }
    }
}
