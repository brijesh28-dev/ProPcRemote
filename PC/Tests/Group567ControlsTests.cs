using System;
using System.Collections.Concurrent;
using System.Threading.Tasks;

namespace ProPcRemote.Tests
{
    public class Group567ControlsTests
    {
        [Fact]
        public void MediaController_MapsMediaActionsToExtendedHardwareVirtualKeys()
        {
            Assert.Equal((ushort)0xB3, MediaController.GetVirtualKeyForAction("PlayPause"));
            Assert.Equal((ushort)0xB0, MediaController.GetVirtualKeyForAction("NextTrack"));
            Assert.Equal((ushort)0xB1, MediaController.GetVirtualKeyForAction("PrevTrack"));
            Assert.Equal((ushort)0xB2, MediaController.GetVirtualKeyForAction("Stop"));
            Assert.Equal((ushort)0xAF, MediaController.GetVirtualKeyForAction("VolumeUp"));
            Assert.Equal((ushort)0xAE, MediaController.GetVirtualKeyForAction("VolumeDown"));
            Assert.Equal((ushort)0xAD, MediaController.GetVirtualKeyForAction("VolumeMute"));
            Assert.True(KeyboardController.IsExtendedVirtualKey(0xB3));
            Assert.True(KeyboardController.IsExtendedVirtualKey(0xAF));
        }

        [Fact]
        public async Task PowerPolicy_BlocksTurnOffDisplayAndSetPowerModeWhenAllowPowerControlsFalse()
        {
            var policy = new ProPcRemote.Backend.InMemoryRemotePolicyStore(
                new ProPcRemote.Backend.RemotePolicySnapshot(AllowPowerControls: false));
            var responses = new ConcurrentBag<string>();
            using var dispatcher = new CommandDispatcher((_, m) => responses.Add(m), policy);

            dispatcher.Dispatch("c1", "REQ:1:CMD:TurnOffDisplay");
            dispatcher.Dispatch("c1", "REQ:2:CMD:SetPowerMode|Saver");
            await Task.Delay(250);

            Assert.Contains(responses, r => r.StartsWith("RSP:1:BLOCKED:POWER_DISABLED"));
            Assert.Contains(responses, r => r.StartsWith("RSP:2:BLOCKED:POWER_DISABLED"));
        }

        [Fact]
        public void ShutdownPrivilegeTokenHelper_DoesNotThrow()
        {
            // Just verify privilege helper executes cleanly without crashing (may return true or false depending on token)
            _ = SystemController.TryEnableShutdownPrivilege();
        }
    }
}
