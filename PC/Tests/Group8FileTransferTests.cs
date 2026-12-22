using System;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Threading.Tasks;
using ProPcRemote.Backend;
using Xunit;

namespace ProPcRemote.Tests
{
    public class Group8FileTransferTests : IDisposable
    {
        private readonly string _tempDir;
        private readonly string? _junctionDir;

        public Group8FileTransferTests()
        {
            _tempDir = Path.Combine(Path.GetTempPath(), "ProPcRemote_G8_" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(_tempDir);
            _junctionDir = Path.Combine(_tempDir, "SysJunction");
        }

        public void Dispose()
        {
            try
            {
                if (_junctionDir != null && Directory.Exists(_junctionDir))
                    Directory.Delete(_junctionDir, recursive: false);
            }
            catch { }
            try
            {
                if (Directory.Exists(_tempDir))
                    Directory.Delete(_tempDir, recursive: true);
            }
            catch { }
        }

        [Fact]
        public void PathSafety_BlocksExistingSubdirAndFileInsideAncestorJunctionToProtectedRoot()
        {
            // Create a junction pointing directly to %WINDIR% inside _tempDir.
            string winDir = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
            using var mklink = Process.Start(new ProcessStartInfo("cmd.exe", $"/c mklink /J \"{_junctionDir}\" \"{winDir}\"")
            {
                CreateNoWindow = true,
                UseShellExecute = false,
            });
            mklink?.WaitForExit(5000);
            Assert.True(Directory.Exists(_junctionDir), "Expected NTFS junction creation to succeed without admin.");

            // Existing nested file/subdir inside an ancestor junction (leaf is NOT itself a link)
            string existingSystem32Subdir = Path.Combine(_junctionDir!, "System32");
            string existingNotepad = Path.Combine(existingSystem32Subdir, "notepad.exe");
            Assert.True(File.Exists(existingNotepad));

            var di = new DirectoryInfo(_junctionDir!);
            var directTarget = di.ResolveLinkTarget(returnFinalTarget: true);
            Assert.NotNull(directTarget);

            Assert.False(SystemController.IsPathSafeForMutation(existingNotepad, out string resolvedOut1),
                $"Expected false for {existingNotepad}, resolvedOut1={resolvedOut1}, directTarget={directTarget?.FullName}, linkTarget={di.LinkTarget}");
            Assert.False(SystemController.IsPathSafeForMutation(Path.Combine(existingSystem32Subdir, "new_evil_drop.txt"), out string resolvedOut2),
                $"Expected false for new_evil_drop.txt, resolvedOut2={resolvedOut2}");
        }

        [Fact]
        public async Task Dispatcher_FileOpenMissingUnderSafeMode_ReturnsOpenFailedNotSafeMode_AndMalformedFileCmdsReturnError()
        {
            var policy = new ProPcRemote.Backend.InMemoryRemotePolicyStore(
                new ProPcRemote.Backend.RemotePolicySnapshot(SafeModeEnabled: true, AllowFileAccess: true));
            var responses = new ConcurrentBag<string>();
            using var dispatcher = new CommandDispatcher((_, m) => responses.Add(m), policy);

            string missingFile = Path.Combine(_tempDir, "does_not_exist.txt");
            string exeFile = Path.Combine(_tempDir, "blocked_app.exe");
            File.WriteAllText(exeFile, "stub");

            dispatcher.Dispatch("c1", $"REQ:1:FILE:OPEN:{missingFile}");
            dispatcher.Dispatch("c1", $"REQ:2:FILE:OPEN:{exeFile}");
            dispatcher.Dispatch("c1", "REQ:3:FILE:MKDIR");
            dispatcher.Dispatch("c1", "REQ:4:FILE:DELETE");
            dispatcher.Dispatch("c1", "REQ:5:FILE:RENAME:only_one_arg");
            dispatcher.Dispatch("c1", "REQ:6:FILE:NONEXISTENT_SUBCMD:foo");
            await Task.Delay(250);

            Assert.Contains(responses, r => r.Trim() == "RSP:1:ERROR:OPEN_FAILED");
            Assert.Contains(responses, r => r.Trim() == "RSP:2:BLOCKED:SAFE_MODE");
            Assert.Contains(responses, r => r.StartsWith("RSP:3:ERROR:"));
            Assert.Contains(responses, r => r.StartsWith("RSP:4:ERROR:"));
            Assert.Contains(responses, r => r.StartsWith("RSP:5:ERROR:"));
            Assert.Contains(responses, r => r.StartsWith("RSP:6:ERROR:"));
        }

        [Fact]
        public void TransferManager_DuplicateChunkOffsetRetry_DoesNotDoubleCountTransferredBytes()
        {
            var tm = new TransferManager();
            string path = Path.Combine(_tempDir, "retry_test.bin");

            tm.RecordInboundChunk(path, offset: 0, chunkBytes: 4096, isFinal: false, knownTotal: 8192);
            tm.RecordInboundChunk(path, offset: 0, chunkBytes: 4096, isFinal: false, knownTotal: 8192);
            tm.RecordOutboundChunk(path + ".out", fileTotalBytes: 8192, offset: 0, chunkBytes: 4096);
            tm.RecordOutboundChunk(path + ".out", fileTotalBytes: 8192, offset: 0, chunkBytes: 4096);

            var snaps = tm.GetSnapshot();
            var inbound = Assert.Single(snaps, s => s.Direction == TransferDirection.PhoneToPc);
            var outbound = Assert.Single(snaps, s => s.Direction == TransferDirection.PcToPhone);
            Assert.Equal(4096, inbound.TransferredBytes);
            Assert.Equal(4096, outbound.TransferredBytes);
        }

        [Fact]
        public async Task Dispatcher_ZeroBytePutChunkZeroThenPutDone_CommitsEmptyFileWithSha256()
        {
            var policy = new ProPcRemote.Backend.InMemoryRemotePolicyStore(
                new ProPcRemote.Backend.RemotePolicySnapshot(SafeModeEnabled: false, AllowFileAccess: true));
            var responses = new ConcurrentBag<string>();
            using var dispatcher = new CommandDispatcher((_, m) => responses.Add(m), policy);

            string emptyPath = Path.Combine(_tempDir, "empty.txt");
            string emptySha = Convert.ToHexString(SHA256.HashData(Array.Empty<byte>())).ToLowerInvariant();

            dispatcher.Dispatch("c1", $"REQ:10:FILE:PUTCHUNK:{emptyPath}|0|0|");
            await Task.Delay(150);
            dispatcher.Dispatch("c1", $"REQ:11:FILE:PUTDONE:{emptyPath}|{emptySha}");
            await Task.Delay(150);

            Assert.Contains(responses, r => r.Trim() == "RSP:10:OK");
            Assert.Contains(responses, r => r.Trim() == "RSP:11:OK");
            Assert.True(File.Exists(emptyPath));
            Assert.Equal(0, new FileInfo(emptyPath).Length);
        }

        [Fact]
        public void TransferManager_CancelByIdAndCancelledAck_RemoveEntriesImmediately()
        {
            var tm = new TransferManager();
            var offer1 = tm.QueueOutboundOffer("tx_cancel_1", Path.Combine(_tempDir, "a.bin"), 4096, "abc");
            var offer2 = tm.QueueOutboundOffer("tx_cancel_2", Path.Combine(_tempDir, "b.bin"), 4096, "def");
            var offer3 = tm.QueueOutboundOffer("tx_keep", Path.Combine(_tempDir, "c.bin"), 4096, "ghi");

            tm.CancelById(offer1.TransferId);
            tm.SyncOfferAck(offer2.TransferId, "CANCELLED", 0, 0, 0);

            var remaining = tm.GetSnapshot();
            Assert.Single(remaining);
            Assert.Equal(offer3.TransferId, remaining[0].TransferId);
        }
    }
}
