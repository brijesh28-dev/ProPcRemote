using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace ProPcRemote
{
    public static class KeyboardController
    {
        [DllImport("user32.dll", SetLastError = true)]
        private static extern uint SendInput(uint nInputs, INPUT[] pInputs, int cbSize);

        [StructLayout(LayoutKind.Sequential)]
        private struct INPUT
        {
            public uint type;
            public InputUnion U;
        }

        [StructLayout(LayoutKind.Explicit)]
        private struct InputUnion
        {
            [FieldOffset(0)] public KEYBDINPUT ki;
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
        private const uint KEYEVENTF_KEYUP = 0x0002;
        private const uint KEYEVENTF_UNICODE = 0x0004;
        private const int MaxTypeLength = 4096;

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

        private static void PressKey(ushort vk, bool keyUp = false)
        {
            var input = new INPUT
            {
                type = INPUT_KEYBOARD,
                U = new InputUnion
                {
                    ki = new KEYBDINPUT
                    {
                        wVk = vk,
                        dwFlags = keyUp ? KEYEVENTF_KEYUP : 0
                    }
                }
            };
            SendInput(1, new[] { input }, Marshal.SizeOf(typeof(INPUT)));
        }

        private static void KeyStroke(ushort vk)
        {
            PressKey(vk, false);
            PressKey(vk, true);
        }

        private static void Combo(ushort modifier, ushort key)
        {
            PressKey(modifier, false);
            KeyStroke(key);
            PressKey(modifier, true);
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
        public static void MinimizeAll() => Combo(0x5B, 0x4D /* M */);
        // Alt + F4
        public static void CloseWindow() { PressKey(0x12); KeyStroke(0x73 /* F4 */); PressKey(0x12, true); }
        // Win + Tab
        public static void TaskView() { PressKey(0x5B); KeyStroke(0x09); PressKey(0x5B, true); }
        // Alt + Tab
        public static void AltTab() { PressKey(0x12); KeyStroke(0x09); PressKey(0x12, true); }
        // Ctrl + Shift + Esc = Task Manager
        public static void TaskManager() { PressKey(0x11); PressKey(0x10); KeyStroke(0x1B); PressKey(0x10, true); PressKey(0x11, true); }

        // Arrow keys
        public static void ArrowUp()    => KeyStroke(0x26);
        public static void ArrowDown()  => KeyStroke(0x28);
        public static void ArrowLeft()  => KeyStroke(0x25);
        public static void ArrowRight() => KeyStroke(0x27);

        public static bool SendKeyByName(string keyName)
        {
            if (TryResolveVk(keyName, out ushort vk))
            {
                KeyStroke(vk);
                return true;
            }
            return false;
        }

        public static bool SendChord(string modsSpec, string keyName)
        {
            if (!TryResolveVk(keyName, out ushort targetVk))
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

            foreach (var m in modVks) PressKey(m, false);
            try
            {
                KeyStroke(targetVk);
            }
            finally
            {
                for (int i = modVks.Count - 1; i >= 0; i--)
                    PressKey(modVks[i], true);
            }
            return true;
        }

        private static bool TryResolveVk(string keyName, out ushort vk)
        {
            vk = 0;
            if (string.IsNullOrWhiteSpace(keyName)) return false;
            string trimmed = keyName.Trim();
            if (KeyLookup.TryGetValue(trimmed, out vk)) return true;
            if (trimmed.Length == 1)
            {
                char upper = char.ToUpperInvariant(trimmed[0]);
                if (upper is >= 'A' and <= 'Z' || upper is >= '0' and <= '9')
                {
                    vk = upper;
                    return true;
                }
            }
            return false;
        }

        // Type a bounded unicode string
        public static void TypeText(string text)
        {
            if (string.IsNullOrEmpty(text)) return;
            int len = Math.Min(text.Length, MaxTypeLength);
            for (int idx = 0; idx < len; idx++)
            {
                char c = text[idx];
                var down = new INPUT
                {
                    type = INPUT_KEYBOARD,
                    U = new InputUnion
                    {
                        ki = new KEYBDINPUT { wVk = 0, wScan = c, dwFlags = KEYEVENTF_UNICODE }
                    }
                };
                var up = new INPUT
                {
                    type = INPUT_KEYBOARD,
                    U = new InputUnion
                    {
                        ki = new KEYBDINPUT { wVk = 0, wScan = c, dwFlags = KEYEVENTF_UNICODE | KEYEVENTF_KEYUP }
                    }
                };
                SendInput(1, new[] { down }, Marshal.SizeOf(typeof(INPUT)));
                SendInput(1, new[] { up }, Marshal.SizeOf(typeof(INPUT)));
            }
        }
    }
}
