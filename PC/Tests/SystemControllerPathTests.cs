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
    }
}
