using System.Collections.Concurrent;
using System.Threading.Tasks;
using ProPcRemote.Backend;
using Xunit;

namespace ProPcRemote.Tests
{
    public class PolicyAndDiIsolationTests
    {
        private sealed class SpyProcessWindowService : IProcessWindowService
        {
            public readonly ConcurrentBag<string> Calls = new();
            public bool MinimizeResult { get; set; } = true;
            public bool MaximizeResult { get; set; } = true;

            public string GetRunningAppsJson() => "[]";
            public bool FocusProcess(int pid) { Calls.Add($"FOCUS:{pid}"); return true; }
            public bool MinimizeProcess(int pid) { Calls.Add($"MIN_PID:{pid}"); return true; }
            public bool MaximizeProcess(int pid) { Calls.Add($"MAX_PID:{pid}"); return true; }
            public bool CloseProcess(int pid) { Calls.Add($"CLOSE_PID:{pid}"); return true; }
            public bool KillProcess(int pid) { Calls.Add($"KILL_PID:{pid}"); return true; }
            public void KillUnresponsive() => Calls.Add("KILL_UNRESPONSIVE");
            public bool LaunchApp(string name) { Calls.Add($"LAUNCH:{name}"); return name == "calc"; }
            public void MinimizeAll() => Calls.Add("MIN_ALL");
            public bool MinimizeForegroundWindow() { Calls.Add("MIN_FG"); return MinimizeResult; }
            public bool MaximizeForegroundWindow() { Calls.Add("MAX_FG"); return MaximizeResult; }
            public void OpenTaskManager() => Calls.Add("TASKMGR");
            public void OpenCommandPrompt() => Calls.Add("CMD");
            public void OpenPowerShell() => Calls.Add("PS");
        }

        [Fact]
        public async Task ConcurrentDispatchers_HaveIsolatedPolicyStoresWithoutStaticGlobalInterference()
        {
            var safePolicy = new InMemoryRemotePolicyStore(new RemotePolicySnapshot(SafeModeEnabled: true, AllowInput: false));
            var openPolicy = new InMemoryRemotePolicyStore(new RemotePolicySnapshot(SafeModeEnabled: false, AllowInput: true));

            var safeResponses = new ConcurrentBag<string>();
            var openResponses = new ConcurrentBag<string>();
            var allSafe = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            var allOpen = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);

            using var safeDisp = new CommandDispatcher((_, m) =>
            {
                safeResponses.Add(m);
                if (safeResponses.Count >= 20) allSafe.TrySetResult(true);
            }, safePolicy);
            using var openDisp = new CommandDispatcher((_, m) =>
            {
                openResponses.Add(m);
                if (openResponses.Count >= 20) allOpen.TrySetResult(true);
            }, openPolicy);

            var tasks = new Task[20];
            for (int i = 0; i < 10; i++)
            {
                int id = i + 1;
                tasks[i] = Task.Run(() =>
                {
                    safeDisp.Dispatch("c1", $"REQ:{id}:CMD:Copy");
                    safeDisp.Dispatch("c1", $"REQ:{100 + id}:CMD:Shutdown");
                });
                tasks[10 + i] = Task.Run(() =>
                {
                    openDisp.Dispatch("c2", $"REQ:{id}:MOUSE:MOVE:0:0");
                    openDisp.Dispatch("c2", $"REQ:{100 + id}:APP:LAUNCH:nonexistent_app");
                });
            }

            await Task.WhenAll(tasks);
            await Task.WhenAll(allSafe.Task, allOpen.Task).WaitAsync(TimeSpan.FromSeconds(5));

            for (int i = 1; i <= 10; i++)
            {
                Assert.Contains(safeResponses, r => r.StartsWith($"RSP:{i}:BLOCKED:INPUT_DISABLED"));
                Assert.Contains(safeResponses, r => r.StartsWith($"RSP:{100 + i}:BLOCKED:SAFE_MODE"));
                Assert.Contains(openResponses, r => r.Trim() == $"RSP:{i}:OK");
                Assert.Contains(openResponses, r => r.StartsWith($"RSP:{100 + i}:ERROR:APP_LAUNCH_FAILED"));
            }
        }

        [Fact]
        public async Task InjectedProcessWindowService_RoutesWindowAndLaunchCommandsWithoutTouchingHostDesktop()
        {
            var spyProc = new SpyProcessWindowService();
            var policy = new InMemoryRemotePolicyStore();
            var responses = new ConcurrentBag<string>();

            var services = BackendServices.CreateDefault(policy) with { ProcessWindow = spyProc };
            using var dispatcher = new CommandDispatcher((_, m) => responses.Add(m), policy, services);

            dispatcher.Dispatch("c1", "REQ:1:CMD:MinimizeWindow");
            dispatcher.Dispatch("c1", "REQ:2:CMD:MaximizeWindow");
            dispatcher.Dispatch("c1", "REQ:3:APP:LAUNCH:calc");
            dispatcher.Dispatch("c1", "REQ:4:APP:MINIMIZE:4242");
            await Task.Delay(200);

            Assert.Contains("MIN_FG", spyProc.Calls);
            Assert.Contains("MAX_FG", spyProc.Calls);
            Assert.Contains("LAUNCH:calc", spyProc.Calls);
            Assert.Contains("MIN_PID:4242", spyProc.Calls);
            Assert.Contains(responses, r => r.Trim() == "RSP:1:OK");
            Assert.Contains(responses, r => r.Trim() == "RSP:2:OK");
            Assert.Contains(responses, r => r.Trim() == "RSP:3:OK");
            Assert.Contains(responses, r => r.Trim() == "RSP:4:OK");
        }
    }
}
