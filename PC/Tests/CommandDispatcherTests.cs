using System;
using System.Collections.Concurrent;
using System.Threading.Tasks;

namespace ProPcRemote.Tests
{
    public class CommandDispatcherTests
    {
        [Fact]
        public async Task SafeMode_BlocksShellPowerAndFileMutations()
        {
            var policy = new ProPcRemote.Backend.InMemoryRemotePolicyStore(
                new ProPcRemote.Backend.RemotePolicySnapshot(SafeModeEnabled: true));
            var responses = new ConcurrentBag<(string Client, string Msg)>();
            using var dispatcher = new CommandDispatcher((c, m) => responses.Add((c, m)), policy);

            dispatcher.Dispatch("c1", "REQ:1:CMD:Shutdown");
            dispatcher.Dispatch("c1", "REQ:2:CMD:CommandPrompt");
            dispatcher.Dispatch("c1", "REQ:3:CMD:PowerShell");
            dispatcher.Dispatch("c1", "REQ:4:FILE:DELETE:C:\\Temp\\foo.txt");
            dispatcher.Dispatch("c1", "REQ:5:APP:KILL:999999");
            dispatcher.Dispatch("c1", "REQ:6:MOUSE:LCLICK");
            dispatcher.Dispatch("c1", "REQ:7:KEY:TYPE:powershell");

            await Task.Delay(250);

            Assert.Contains(responses, r => r.Msg.StartsWith("RSP:1:BLOCKED:SAFE_MODE"));
            Assert.Contains(responses, r => r.Msg.StartsWith("RSP:2:BLOCKED:SAFE_MODE"));
            Assert.Contains(responses, r => r.Msg.StartsWith("RSP:3:BLOCKED:SAFE_MODE"));
            Assert.Contains(responses, r => r.Msg.StartsWith("RSP:4:BLOCKED:SAFE_MODE"));
            Assert.Contains(responses, r => r.Msg.StartsWith("RSP:5:BLOCKED:SAFE_MODE"));
            Assert.Contains(responses, r => r.Msg.StartsWith("RSP:6:BLOCKED:SAFE_MODE"));
            Assert.Contains(responses, r => r.Msg.StartsWith("RSP:7:BLOCKED:SAFE_MODE"));
        }

        [Fact]
        public async Task PerDevicePermissions_GuestMediaOnly_BlocksInputFilesAppsPower_AllowsMedia()
        {
            var policy = new ProPcRemote.Backend.InMemoryRemotePolicyStore(
                new ProPcRemote.Backend.RemotePolicySnapshot(SafeModeEnabled: false, AllowInput: true));
            var responses = new ConcurrentBag<string>();
            using var dispatcher = new CommandDispatcher((_, m) => responses.Add(m), policy);
            dispatcher.SetClientPermissions("guest1", DevicePermissions.GuestMediaOnly);

            dispatcher.Dispatch("guest1", "REQ:1:MOUSE:LCLICK");
            dispatcher.Dispatch("guest1", "REQ:2:KEY:TYPE:calc");
            dispatcher.Dispatch("guest1", "REQ:3:FILE:INBOX");
            dispatcher.Dispatch("guest1", "REQ:4:APP:LAUNCH:notepad");
            dispatcher.Dispatch("guest1", "REQ:5:CMD:Shutdown");
            dispatcher.Dispatch("guest1", "REQ:6:CMD:PlayPause");

            await Task.Delay(250);

            Assert.Contains(responses, r => r.StartsWith("RSP:1:BLOCKED:PERMISSION_DENIED"));
            Assert.Contains(responses, r => r.StartsWith("RSP:2:BLOCKED:PERMISSION_DENIED"));
            Assert.Contains(responses, r => r.StartsWith("RSP:3:BLOCKED:PERMISSION_DENIED"));
            Assert.Contains(responses, r => r.StartsWith("RSP:4:BLOCKED:PERMISSION_DENIED"));
            Assert.Contains(responses, r => r.StartsWith("RSP:5:BLOCKED:PERMISSION_DENIED"));
            Assert.Contains(responses, r => r.StartsWith("RSP:6:OK"));
        }

        [Fact]
        public async Task FireAndForgetInput_DoesNotEmitRspOkSpam_WhileReqEmitsCorrelatedReply()
        {
            var policy = new ProPcRemote.Backend.InMemoryRemotePolicyStore(
                new ProPcRemote.Backend.RemotePolicySnapshot(AllowInput: true));
            var responses = new ConcurrentBag<string>();
            using var dispatcher = new CommandDispatcher((_, m) => responses.Add(m), policy);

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
            var policy = new ProPcRemote.Backend.InMemoryRemotePolicyStore(
                new ProPcRemote.Backend.RemotePolicySnapshot(
                    AllowInput: false,
                    AllowFileAccess: false,
                    AllowPowerControls: false));
            var responses = new ConcurrentBag<string>();
            using var dispatcher = new CommandDispatcher((_, m) => responses.Add(m), policy);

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

        [Fact]
        public async Task DisplayProcessPowerAndTelemetryExtensions_AreSupported()
        {
            var responses = new ConcurrentBag<string>();
            using var dispatcher = new CommandDispatcher((_, m) => responses.Add(m));

            dispatcher.Dispatch("c1", "REQ:30:GET:DISPLAYS");
            dispatcher.Dispatch("c1", "REQ:31:GET:PROCESSES");
            dispatcher.Dispatch("c1", "REQ:32:SET:DISPLAY:\\\\.\\DISPLAY1");
            await Task.Delay(300);

            Assert.Contains(responses, m => m.StartsWith("RSP:30:DISPLAYS:["));
            Assert.Contains(responses, m => m.StartsWith("RSP:31:PROCESSES:["));
            Assert.Contains(responses, m => m.Trim() == "RSP:32:OK");

            Assert.NotNull(SystemController.ResolvePowerPlanGuid("Saver"));
            Assert.NotNull(SystemController.ResolvePowerPlanGuid("Balanced"));
            Assert.NotNull(SystemController.ResolvePowerPlanGuid("Performance"));

            Assert.True(KeyboardController.CanResolveChordKey("/"));
            Assert.True(KeyboardController.CanResolveChordKey("["));

            string sysJson = SystemInfoProvider.GetInfoJson();
            using var doc = System.Text.Json.JsonDocument.Parse(sysJson);
            var root = doc.RootElement;
            Assert.True(root.TryGetProperty("powerMode", out _));
            Assert.True(root.TryGetProperty("cursorX", out _));
            Assert.True(root.TryGetProperty("cursorY", out _));
            Assert.True(root.TryGetProperty("isMediaPlaying", out _));
            Assert.True(root.TryGetProperty("mediaTitle", out _));
            Assert.True(root.TryGetProperty("mediaArtist", out _));
            if (root.TryGetProperty("drives", out var drives) && drives.GetArrayLength() > 0)
            {
                Assert.True(drives[0].TryGetProperty("label", out _));
            }
        }

        [Fact]
        public void ClientInputQueue_CoalescesMoves_AndPreservesDiscreteEventsAtCapacity()
        {
            var queue = new CommandDispatcher.ClientInputQueue(capacity: 8);
            Assert.True(queue.TryEnqueue(null, "MOUSE:MOVE:10:5"));
            Assert.True(queue.TryEnqueue(null, "MOUSE:MOVE:20:-2"));
            Assert.True(queue.TryEnqueue(null, "MOUSE:LCLICK"));
            for (int i = 0; i < 12; i++)
            {
                queue.TryEnqueue(null, $"MOUSE:MOVE:{i}:0");
                if (i == 5) Assert.True(queue.TryEnqueue(null, "MOUSE:LUP"));
            }

            var drained = new List<string>();
            while (queue.TryDequeue(out var item))
                drained.Add(item.Line);

            // Coalesced initial move, discrete LCLICK and LUP preserved.
            Assert.Contains("MOUSE:MOVE:30:3", drained);
            Assert.Contains("MOUSE:LCLICK", drained);
            Assert.Contains("MOUSE:LUP", drained);
        }
    }
}
