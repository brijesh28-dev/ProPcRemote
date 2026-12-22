using System;
using System.Collections.Concurrent;
using System.Threading.Tasks;

namespace ProPcRemote.Tests
{
    public class Group4WindowAndAppTests
    {
        [Fact]
        public void LaunchApp_ResolvesCalcAliasAndAllQuickLaunchKeys()
        {
            string[] expectedKeys = { "chrome", "edge", "vscode", "terminal", "explorer", "calc", "calculator", "notepad", "taskmgr" };
            foreach (var key in expectedKeys)
            {
                string? exe = SystemController.ResolveLaunchExecutable(key);
                Assert.False(string.IsNullOrWhiteSpace(exe), $"Missing executable mapping for '{key}'");
            }
            Assert.Equal("calc.exe", SystemController.ResolveLaunchExecutable("calc"));
        }

        [Fact]
        public async Task WindowCommands_DispatchMinimizeMaximizeAndAppMinimizeMaximize()
        {
            var responses = new ConcurrentBag<string>();
            using var dispatcher = new CommandDispatcher((_, m) => responses.Add(m));

            dispatcher.Dispatch("c1", "REQ:1:CMD:MinimizeWindow");
            await Task.Delay(120);
            dispatcher.Dispatch("c1", "REQ:2:CMD:MaximizeWindow");
            await Task.Delay(120);
            dispatcher.Dispatch("c1", "REQ:3:CMD:MinimizeAll");
            dispatcher.Dispatch("c1", "REQ:4:APP:MINIMIZE:-1");
            dispatcher.Dispatch("c1", "REQ:5:APP:MAXIMIZE:-1");

            await Task.Delay(250);

            Assert.Contains(responses, r => r.Trim() == "RSP:1:OK" || r.Trim() == "RSP:1:ERROR:MINIMIZE_FAILED");
            Assert.Contains(responses, r => r.Trim() == "RSP:2:OK" || r.Trim() == "RSP:2:ERROR:MAXIMIZE_FAILED");
            Assert.Contains(responses, r => r.Trim() == "RSP:3:OK");
            Assert.Contains(responses, r => r.StartsWith("RSP:4:ERROR:APP_MINIMIZE_FAILED"));
            Assert.Contains(responses, r => r.StartsWith("RSP:5:ERROR:APP_MAXIMIZE_FAILED"));
        }
    }
}
