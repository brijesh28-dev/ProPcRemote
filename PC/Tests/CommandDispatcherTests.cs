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
    }
}
