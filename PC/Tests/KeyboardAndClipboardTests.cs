using System;
using System.Collections.Concurrent;
using System.Threading.Tasks;

namespace ProPcRemote.Tests
{
    public class KeyboardAndClipboardTests
    {
        [Fact]
        public void InputStructSize_MatchesNativeWin32InputSize()
        {
            int expected = IntPtr.Size == 8 ? 40 : 28;
            Assert.Equal(expected, KeyboardController.InputStructSize);
            Assert.Equal(expected, MouseController.InputStructSize);
        }

        [Fact]
        public void BuildKeyInput_SetsExtendedFlagForNavigationAndWinKeys()
        {
            Assert.True(KeyboardController.IsExtendedVirtualKey(0x25)); // Left
            Assert.True(KeyboardController.IsExtendedVirtualKey(0x26)); // Up
            Assert.True(KeyboardController.IsExtendedVirtualKey(0x27)); // Right
            Assert.True(KeyboardController.IsExtendedVirtualKey(0x28)); // Down
            Assert.True(KeyboardController.IsExtendedVirtualKey(0x2E)); // Delete
            Assert.True(KeyboardController.IsExtendedVirtualKey(0x24)); // Home
            Assert.True(KeyboardController.IsExtendedVirtualKey(0x23)); // End
            Assert.True(KeyboardController.IsExtendedVirtualKey(0x21)); // PgUp
            Assert.True(KeyboardController.IsExtendedVirtualKey(0x22)); // PgDn
            Assert.True(KeyboardController.IsExtendedVirtualKey(0x5B)); // LWin
            Assert.False(KeyboardController.IsExtendedVirtualKey(0x41)); // 'A'
            Assert.False(KeyboardController.IsExtendedVirtualKey(0x0D)); // Enter
        }

        [Fact]
        public void BuildUnicodeInputs_KeepsSurrogatePairAdjacentBeforeKeyUp()
        {
            var events = KeyboardController.BuildUnicodeKeyEvents("A😀");
            // 'A' down+up (2) + surrogate high down, low down, high up, low up (4) = 6
            Assert.Equal(6, events.Length);
            Assert.Equal('A', (char)events[0].Scan);
            Assert.Equal(0u, events[0].Flags & 0x0002u); // down
            Assert.Equal(0x0002u, events[1].Flags & 0x0002u); // up
            // Surrogate pair: high down, low down, high up, low up
            Assert.Equal(0u, events[2].Flags & 0x0002u);
            Assert.Equal(0u, events[3].Flags & 0x0002u);
            Assert.Equal(0x0002u, events[4].Flags & 0x0002u);
            Assert.Equal(0x0002u, events[5].Flags & 0x0002u);
        }

        [Fact]
        public async Task AllowInputFalse_BlocksAllKeyboardAndMouseCmdShortcuts()
        {
            var policy = new ProPcRemote.Backend.InMemoryRemotePolicyStore(
                new ProPcRemote.Backend.RemotePolicySnapshot(AllowInput: false));
            var responses = new ConcurrentBag<string>();
            using var dispatcher = new CommandDispatcher((_, m) => responses.Add(m), policy);

            string[] inputCmds =
            {
                "REQ:1:CMD:Copy",
                "REQ:2:CMD:Paste",
                "REQ:3:CMD:Escape",
                "REQ:4:CMD:TaskView",
                "REQ:5:CMD:AltTab",
                "REQ:6:CMD:CloseWindow",
                "REQ:7:CMD:LeftClick",
                "REQ:8:CMD:RightClick",
                "REQ:9:CMD:DoubleClick",
                "REQ:10:CMD:MiddleClick",
            };

            foreach (var c in inputCmds)
                dispatcher.Dispatch("c1", c);

            await Task.Delay(300);

            for (int i = 1; i <= 10; i++)
                Assert.Contains(responses, r => r.StartsWith($"RSP:{i}:BLOCKED:INPUT_DISABLED"));
        }

        [Fact]
        public async Task MalformedKeyAndMouseCommands_ReturnErrorWhenReqCorrelated()
        {
            var responses = new ConcurrentBag<string>();
            using var dispatcher = new CommandDispatcher((_, m) => responses.Add(m));

            dispatcher.Dispatch("c1", "REQ:20:KEY:PRESS:UNKNOWN_KEY_NAME");
            dispatcher.Dispatch("c1", "REQ:21:KEY:CHORD:CTRL|UNKNOWN_KEY_NAME");
            dispatcher.Dispatch("c1", "REQ:22:MOUSE:MOVE:notint:10");

            await Task.Delay(250);

            Assert.Contains(responses, r => r.StartsWith("RSP:20:ERROR:"));
            Assert.Contains(responses, r => r.StartsWith("RSP:21:ERROR:"));
            Assert.Contains(responses, r => r.StartsWith("RSP:22:ERROR:"));
        }
    }
}
