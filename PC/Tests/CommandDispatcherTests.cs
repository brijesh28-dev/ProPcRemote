using System;
using System.Collections.Concurrent;
using System.Threading.Tasks;

namespace ProPcRemote.Tests
{
    public class CommandDispatcherTests : IDisposable
    {
        public void Dispose()
        {
            CommandDispatcher.SafeModeEnabled = false;
            CommandDispatcher.AllowInput = true;
            CommandDispatcher.AllowFileAccess = true;
            CommandDispatcher.AllowPowerControls = true;
        }

        [Fact]
        public async Task SafeMode_BlocksShellPowerAndFileMutations()
        {
            var responses = new ConcurrentBag<(string Client, string Msg)>();
            using var dispatcher = new CommandDispatcher((c, m) => responses.Add((c, m)));
            CommandDispatcher.SafeModeEnabled = true;

            dispatcher.Dispatch("c1", "REQ:1:CMD:Shutdown");
            dispatcher.Dispatch("c1", "REQ:2:CMD:CommandPrompt");
            dispatcher.Dispatch("c1", "REQ:3:CMD:PowerShell");
            dispatcher.Dispatch("c1", "REQ:4:FILE:DELETE:C:\\Temp\\foo.txt");
            dispatcher.Dispatch("c1", "REQ:5:APP:KILL:999999");

            await Task.Delay(250);

            Assert.Contains(responses, r => r.Msg.StartsWith("RSP:1:BLOCKED:SAFE_MODE"));
            Assert.Contains(responses, r => r.Msg.StartsWith("RSP:2:BLOCKED:SAFE_MODE"));
            Assert.Contains(responses, r => r.Msg.StartsWith("RSP:3:BLOCKED:SAFE_MODE"));
            Assert.Contains(responses, r => r.Msg.StartsWith("RSP:4:BLOCKED:SAFE_MODE"));
            Assert.Contains(responses, r => r.Msg.StartsWith("RSP:5:BLOCKED:SAFE_MODE"));
        }

        [Fact]
        public async Task FireAndForgetInput_DoesNotEmitRspOkSpam_WhileReqEmitsCorrelatedReply()
        {
            var responses = new ConcurrentBag<string>();
            using var dispatcher = new CommandDispatcher((_, m) => responses.Add(m));
            CommandDispatcher.AllowInput = false; // test blocked reply on REQ, and silent drop without REQ? Wait: if allowed, no spam!
            CommandDispatcher.AllowInput = true;

            // Fire-and-forget MOUSE:MOVE should NOT send RSP:OK back
            dispatcher.Dispatch("c1", "MOUSE:MOVE:0:0");
            dispatcher.Dispatch("c1", "REQ:99:GET:APPS");

            await Task.Delay(300);

            Assert.DoesNotContain(responses, m => m.Trim() == "RSP:OK");
            Assert.Contains(responses, m => m.StartsWith("RSP:99:APPS:"));
        }

        [Fact]
        public async Task PolicyFlags_BlockInputAndFilesWhenDisabled()
        {
            var responses = new ConcurrentBag<string>();
            using var dispatcher = new CommandDispatcher((_, m) => responses.Add(m));
            CommandDispatcher.AllowInput = false;
            CommandDispatcher.AllowFileAccess = false;
            CommandDispatcher.AllowPowerControls = false;

            dispatcher.Dispatch("c1", "REQ:10:MOUSE:LCLICK");
            dispatcher.Dispatch("c1", "REQ:11:FILE:LIST:C:\\");
            dispatcher.Dispatch("c1", "REQ:12:CMD:Lock");

            await Task.Delay(250);

            Assert.Contains(responses, m => m.StartsWith("RSP:10:BLOCKED:INPUT_DISABLED"));
            Assert.Contains(responses, m => m.StartsWith("RSP:11:BLOCKED:FILES_DISABLED"));
            Assert.Contains(responses, m => m.StartsWith("RSP:12:BLOCKED:POWER_DISABLED"));
        }

        [Fact]
        public async Task ExtendedFileCommands_InboxQuickHashAndPutDone_RouteCleanly()
        {
            var tempDir = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "ProPcRemote_Disp_" + Guid.NewGuid().ToString("N"));
            System.IO.Directory.CreateDirectory(tempDir);
            try
            {
                string filePath = System.IO.Path.Combine(tempDir, "doc.txt");
                byte[] payload = System.Text.Encoding.UTF8.GetBytes("hello protocol v2 transfer");
                string sha = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(payload)).ToLowerInvariant();
                string b64 = Convert.ToBase64String(payload);

                var tm = new TransferManager();
                var responses = new ConcurrentBag<string>();
                using var dispatcher = new CommandDispatcher((_, m) => responses.Add(m), transferManager: tm);

                dispatcher.Dispatch("c1", "REQ:20:FILE:INBOX");
                dispatcher.Dispatch("c1", "REQ:21:FILE:QUICK");
                dispatcher.Dispatch("c1", $"REQ:22:FILE:PUTCHUNK:{filePath}|0|0|{b64}");
                await Task.Delay(200);

                dispatcher.Dispatch("c1", $"REQ:23:FILE:PARTSIZE:{filePath}");
                dispatcher.Dispatch("c1", $"REQ:24:FILE:PUTDONE:{filePath}|{sha}");
                await Task.Delay(200);

                dispatcher.Dispatch("c1", $"REQ:25:FILE:HASH:{filePath}");
                await Task.Delay(200);

                Assert.Contains(responses, m => m.StartsWith("RSP:20:FILE_INBOX:"));
                Assert.Contains(responses, m => m.StartsWith("RSP:21:FILE_QUICK:["));
                Assert.Contains(responses, m => m.Trim() == "RSP:22:OK");
                Assert.Contains(responses, m => m.Trim() == $"RSP:23:FILE_PARTSIZE:{payload.Length}");
                Assert.Contains(responses, m => m.Trim() == "RSP:24:OK");
                Assert.Contains(responses, m => m.Trim() == $"RSP:25:FILE_HASH:{sha}");
                Assert.Contains(tm.GetSnapshot(), t => t.FullPath.Equals(filePath, StringComparison.OrdinalIgnoreCase) && t.ChecksumVerified);
            }
            finally
            {
                try { System.IO.Directory.Delete(tempDir, recursive: true); } catch { }
            }
        }
    }
}
