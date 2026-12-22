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

        [Fact]
        public void WindowTitleBarTheme_ReturnsExpectedColorRefPaletteForDarkAndLight()
        {
            var dark = ProPcRemote.Backend.WindowTitleBarTheme.GetPalette(ProPcRemote.Backend.AppThemeMode.Dark);
            var light = ProPcRemote.Backend.WindowTitleBarTheme.GetPalette(ProPcRemote.Backend.AppThemeMode.Light);

            Assert.True(dark.UseDark);
            Assert.Equal(ProPcRemote.Backend.WindowTitleBarTheme.ToColorRef(0x0E, 0x10, 0x15), dark.CaptionColor);
            Assert.False(light.UseDark);
            Assert.Equal(ProPcRemote.Backend.WindowTitleBarTheme.ToColorRef(0xEA, 0xEC, 0xEF), light.CaptionColor);
        }

        [Fact]
        public void LaunchExecutableMap_IncludesVlcForDefaultMovieNightMacro()
        {
            Assert.Equal("vlc.exe", SystemController.ResolveLaunchExecutable("vlc"));
        }

        [Fact]
        public async Task PerClientPermissions_BlocksFlushDnsNightLightOpenCDriveScreenshotAndTaskManager()
        {
            var responses = new ConcurrentBag<string>();
            using var dispatcher = new CommandDispatcher((_, m) => responses.Add(m));
            dispatcher.SetClientPermissions("restricted", new DevicePermissions(
                AllowInput: true,
                AllowApps: true,
                AllowFiles: false,
                AllowPower: false));

            dispatcher.Dispatch("restricted", "REQ:1:CMD:FlushDns");
            dispatcher.Dispatch("restricted", "REQ:2:CMD:ToggleNightLight");
            dispatcher.Dispatch("restricted", "REQ:3:CMD:OpenCDrive");
            dispatcher.Dispatch("restricted", "REQ:4:CMD:Screenshot");
            dispatcher.Dispatch("restricted", "REQ:5:KEY:TASKMANAGER");
            await Task.Delay(250);

            Assert.Contains(responses, r => r.StartsWith("RSP:1:BLOCKED:PERMISSION_DENIED"));
            Assert.Contains(responses, r => r.StartsWith("RSP:2:BLOCKED:PERMISSION_DENIED"));
            Assert.Contains(responses, r => r.StartsWith("RSP:3:BLOCKED:PERMISSION_DENIED"));
            Assert.Contains(responses, r => r.StartsWith("RSP:4:BLOCKED:PERMISSION_DENIED"));
            Assert.Contains(responses, r => r.StartsWith("RSP:5:BLOCKED:PERMISSION_DENIED"));
            Assert.False(dispatcher.ClientAllowsFiles("restricted"));
        }

        [Fact]
        public void ReportMailtoHelper_BuildsEncodedMailtoForReportEmail()
        {
            string uri = MainWindow.BuildReportMailtoUri(
                "aebexa.masterlibrary@gmail.com",
                "Pro PC Remote Issue",
                "Line 1\nLine 2");

            Assert.StartsWith("mailto:aebexa.masterlibrary@gmail.com?", uri);
            Assert.Contains("subject=Pro%20PC%20Remote%20Issue", uri);
            Assert.Contains("body=Line%201%0ALine%202", uri);
        }
    }
}
