using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;

namespace ProPcRemote
{
    public static class KeyboardController
    {
        public readonly record struct UnicodeKeyEvent(ushort Scan, uint Flags);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern uint SendInput(uint nInputs, INPUT[] pInputs, int cbSize);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern short VkKeyScanW(char ch);

        [StructLayout(LayoutKind.Sequential)]
        private struct INPUT
        {
            public uint type;
            public InputUnion U;
        }

        // Must include MOUSEINPUT so sizeof(INPUT) matches native Win32 INPUT (40 bytes on x64, 28 on x86).
        [StructLayout(LayoutKind.Explicit)]
        private struct InputUnion
        {
            [FieldOffset(0)] public MOUSEINPUT mi;
            [FieldOffset(0)] public KEYBDINPUT ki;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct MOUSEINPUT
        {
            public int dx;
            public int dy;
            public uint mouseData;
            public uint dwFlags;
            public uint time;
            public IntPtr dwExtraInfo;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct KEYBDINPUT
        {
            public ushort wVk;
            public ushort wScan;
            public uint dwFlags;
            public uint time;
            public IntPtr dwExtraInfo;
        }

        private const uint INPUT_KEYBOARD = 1;
        private const uint KEYEVENTF_EXTENDEDKEY = 0x0001;
        private const uint KEYEVENTF_KEYUP = 0x0002;
        private const uint KEYEVENTF_UNICODE = 0x0004;
        private const int MaxTypeLength = 4096;

        public static int InputStructSize => Marshal.SizeOf(typeof(INPUT));

        private static readonly Dictionary<string, ushort> KeyLookup = new(StringComparer.OrdinalIgnoreCase)
        {
            ["ESC"] = 0x1B, ["ESCAPE"] = 0x1B,
            ["TAB"] = 0x09,
            ["ENTER"] = 0x0D, ["RETURN"] = 0x0D,
            ["SPACE"] = 0x20,
            ["BACK"] = 0x08, ["BACKSPACE"] = 0x08,
            ["DEL"] = 0x2E, ["DELETE"] = 0x2E,
            ["INS"] = 0x2D, ["INSERT"] = 0x2D,
            ["HOME"] = 0x24,
            ["END"] = 0x23,
            ["PGUP"] = 0x21, ["PAGEUP"] = 0x21,
            ["PGDN"] = 0x22, ["PAGEDOWN"] = 0x22,
            ["PRTSC"] = 0x2C, ["PRINTSCREEN"] = 0x2C,
            ["UP"] = 0x26, ["ARROWUP"] = 0x26,
            ["DOWN"] = 0x28, ["ARROWDOWN"] = 0x28,
            ["LEFT"] = 0x25, ["ARROWLEFT"] = 0x25,
            ["RIGHT"] = 0x27, ["ARROWRIGHT"] = 0x27,
            ["F1"] = 0x70, ["F2"] = 0x71, ["F3"] = 0x72, ["F4"] = 0x73,
            ["F5"] = 0x74, ["F6"] = 0x75, ["F7"] = 0x76, ["F8"] = 0x77,
            ["F9"] = 0x78, ["F10"] = 0x79, ["F11"] = 0x7A, ["F12"] = 0x7B,
        };

        public static bool IsExtendedVirtualKey(ushort vk) =>
            vk is (>= 0x21 and <= 0x28) // PgUp, PgDn, End, Home, Left, Up, Right, Down
                or 0x2C // PrintScreen
                or 0x2D // Insert
                or 0x2E // Delete
                or 0x5B // LWin
                or 0x5C // RWin
                or 0xA3 // RControl
                or 0xA5 // RMenu
                or 0x6F // Divide
                or (>= 0xAD and <= 0xB3); // Volume/Media keys

        private static INPUT BuildVkInput(ushort vk, bool keyUp)
        {
            uint flags = keyUp ? KEYEVENTF_KEYUP : 0u;
            if (IsExtendedVirtualKey(vk)) flags |= KEYEVENTF_EXTENDEDKEY;
            return new INPUT
            {
                type = INPUT_KEYBOARD,
                U = new InputUnion
                {
                    ki = new KEYBDINPUT
                    {
                        wVk = vk,
                        dwFlags = flags
                    }
                }
            };
        }

        private static bool PressKey(ushort vk, bool keyUp = false)
        {
            var inputs = new[] { BuildVkInput(vk, keyUp) };
            return SendInput((uint)inputs.Length, inputs, InputStructSize) > 0;
        }

        private static bool KeyStroke(ushort vk)
        {
            var inputs = new[] { BuildVkInput(vk, false), BuildVkInput(vk, true) };
            return SendInput((uint)inputs.Length, inputs, InputStructSize) == 2;
        }

        public static bool SendKeyByVirtualKey(ushort vk) => KeyStroke(vk);

        private static bool Combo(ushort modifier, ushort key)
        {
            var inputs = new[]
            {
                BuildVkInput(modifier, false),
                BuildVkInput(key, false),
                BuildVkInput(key, true),
                BuildVkInput(modifier, true),
            };
            return SendInput((uint)inputs.Length, inputs, InputStructSize) == (uint)inputs.Length;
        }

        public static void Copy() => Combo(0x11 /* CTRL */, 0x43 /* C */);
        public static void Paste() => Combo(0x11, 0x56 /* V */);
        public static void Cut() => Combo(0x11, 0x58 /* X */);
        public static void Undo() => Combo(0x11, 0x5A /* Z */);
        public static void Redo() => Combo(0x11, 0x59 /* Y */);
        public static void SelectAll() => Combo(0x11, 0x41 /* A */);
        public static void Escape() => KeyStroke(0x1B);
        public static void Enter() => KeyStroke(0x0D);
        public static void Tab() => KeyStroke(0x09);
        public static void Backspace() => KeyStroke(0x08);
        public static void Delete() => KeyStroke(0x2E);
        public static void Home() => KeyStroke(0x24);
        public static void End() => KeyStroke(0x23);
        public static void PageUp() => KeyStroke(0x21);
        public static void PageDown() => KeyStroke(0x22);
        public static void PrintScreen() => KeyStroke(0x2C);

        // Win + D = Show Desktop
        public static void ShowDesktop() => Combo(0x5B /* WIN */, 0x44 /* D */);
        // Win + M = Minimize All
        public static bool MinimizeAll() => Combo(0x5B, 0x4D /* M */);
        // Alt + F4
        public static void CloseWindow() => Combo(0x12 /* ALT */, 0x73 /* F4 */);
        // Win + Tab
        public static void TaskView() => Combo(0x5B, 0x09);
        // Alt + Tab (brief hold so Windows Task Switcher registers & activates previous window)
        public static void AltTab()
        {
            PressKey(0x12, false);
            try
            {
                KeyStroke(0x09);
                Thread.Sleep(50);
            }
            finally
            {
                PressKey(0x12, true);
            }
        }
        // Ctrl + Shift + Esc = Task Manager
        public static void TaskManager()
        {
            var inputs = new[]
            {
                BuildVkInput(0x11, false),
                BuildVkInput(0x10, false),
                BuildVkInput(0x1B, false),
                BuildVkInput(0x1B, true),
                BuildVkInput(0x10, true),
                BuildVkInput(0x11, true),
            };
            SendInput((uint)inputs.Length, inputs, InputStructSize);
        }

        // Arrow keys
        public static void ArrowUp()    => KeyStroke(0x26);
        public static void ArrowDown()  => KeyStroke(0x28);
        public static void ArrowLeft()  => KeyStroke(0x25);
        public static void ArrowRight() => KeyStroke(0x27);

        public static bool SendKeyByName(string keyName)
        {
            if (!TryResolveVk(keyName, out ushort vk, out byte shiftState))
                return false;

            var mods = ExtractShiftModifiers(shiftState);
            return SendWithModifiers(mods, vk);
        }

        public static bool SendChord(string modsSpec, string keyName)
        {
            if (!TryResolveVk(keyName, out ushort targetVk, out byte shiftState))
                return false;

            var modVks = new List<ushort>(4);
            if (!string.IsNullOrWhiteSpace(modsSpec))
            {
                foreach (var token in modsSpec.Split('+', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
                {
                    ushort? modVk = token.ToUpperInvariant() switch
                    {
                        "CTRL" or "CONTROL" => (ushort)0x11,
                        "ALT" => (ushort)0x12,
                        "SHIFT" => (ushort)0x10,
                        "WIN" or "LWIN" => (ushort)0x5B,
                        _ => null
                    };
                    if (modVk.HasValue && !modVks.Contains(modVk.Value))
                        modVks.Add(modVk.Value);
                }
            }

            foreach (var extraMod in ExtractShiftModifiers(shiftState))
            {
                if (!modVks.Contains(extraMod))
                    modVks.Add(extraMod);
            }

            return SendWithModifiers(modVks, targetVk);
        }

        private static bool SendWithModifiers(IReadOnlyList<ushort> modVks, ushort targetVk)
        {
            var inputs = new List<INPUT>(modVks.Count * 2 + 2);
            for (int i = 0; i < modVks.Count; i++)
                inputs.Add(BuildVkInput(modVks[i], false));
            inputs.Add(BuildVkInput(targetVk, false));
            inputs.Add(BuildVkInput(targetVk, true));
            for (int i = modVks.Count - 1; i >= 0; i--)
                inputs.Add(BuildVkInput(modVks[i], true));

            return SendInput((uint)inputs.Count, inputs.ToArray(), InputStructSize) == (uint)inputs.Count;
        }

        private static List<ushort> ExtractShiftModifiers(byte shiftState)
        {
            var mods = new List<ushort>(3);
            if ((shiftState & 1) != 0) mods.Add(0x10); // SHIFT
            if ((shiftState & 2) != 0) mods.Add(0x11); // CTRL
            if ((shiftState & 4) != 0) mods.Add(0x12); // ALT
            return mods;
        }

        public static bool CanResolveChordKey(string keyName) =>
            TryResolveVk(keyName, out _, out _);

        private static bool TryResolveVk(string keyName, out ushort vk, out byte shiftState)
        {
            vk = 0;
            shiftState = 0;
            if (string.IsNullOrWhiteSpace(keyName)) return false;
            string trimmed = keyName.Trim();
            if (KeyLookup.TryGetValue(trimmed, out vk)) return true;
            if (trimmed.Length == 1)
            {
                char ch = trimmed[0];
                char upper = char.ToUpperInvariant(ch);
                if (upper is >= 'A' and <= 'Z' || upper is >= '0' and <= '9')
                {
                    vk = upper;
                    return true;
                }
                short vkScan = VkKeyScanW(ch);
                if (vkScan != -1)
                {
                    byte low = (byte)(vkScan & 0xFF);
                    byte shift = (byte)((vkScan >> 8) & 0xFF);
                    if (low != 0)
                    {
                        vk = low;
                        shiftState = shift;
                        return true;
                    }
                }
            }
            return false;
        }

        public static UnicodeKeyEvent[] BuildUnicodeKeyEvents(string text)
        {
            if (string.IsNullOrEmpty(text)) return Array.Empty<UnicodeKeyEvent>();
            int len = Math.Min(text.Length, MaxTypeLength);
            var events = new List<UnicodeKeyEvent>(len * 2);

            for (int idx = 0; idx < len; idx++)
            {
                char c = text[idx];
                if (char.IsHighSurrogate(c) && idx + 1 < len && char.IsLowSurrogate(text[idx + 1]))
                {
                    char low = text[++idx];
                    events.Add(new UnicodeKeyEvent(c, KEYEVENTF_UNICODE));
                    events.Add(new UnicodeKeyEvent(low, KEYEVENTF_UNICODE));
                    events.Add(new UnicodeKeyEvent(c, KEYEVENTF_UNICODE | KEYEVENTF_KEYUP));
                    events.Add(new UnicodeKeyEvent(low, KEYEVENTF_UNICODE | KEYEVENTF_KEYUP));
                }
                else
                {
                    events.Add(new UnicodeKeyEvent(c, KEYEVENTF_UNICODE));
                    events.Add(new UnicodeKeyEvent(c, KEYEVENTF_UNICODE | KEYEVENTF_KEYUP));
                }
            }

            return events.ToArray();
        }

        // Type a bounded unicode string
        public static void TypeText(string text)
        {
            var events = BuildUnicodeKeyEvents(text);
            if (events.Length == 0) return;

            var inputs = new INPUT[events.Length];
            for (int i = 0; i < events.Length; i++)
            {
                inputs[i] = new INPUT
                {
                    type = INPUT_KEYBOARD,
                    U = new InputUnion
                    {
                        ki = new KEYBDINPUT { wVk = 0, wScan = events[i].Scan, dwFlags = events[i].Flags }
                    }
                };
            }
            SendInput((uint)inputs.Length, inputs, InputStructSize);
        }
    }
}
