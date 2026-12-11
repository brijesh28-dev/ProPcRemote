using System;
using System.Runtime.InteropServices;
using System.Threading;

namespace ProPcRemote
{
    public static class MouseController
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
            [FieldOffset(0)] public MOUSEINPUT mi;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct MOUSEINPUT
        {
            public int dx, dy;
            public uint mouseData;
            public uint dwFlags;
            public uint time;
            public IntPtr dwExtraInfo;
        }

        private const uint INPUT_MOUSE = 0;
        private const uint MOUSEEVENTF_MOVE = 0x0001;
        private const uint MOUSEEVENTF_LEFTDOWN = 0x0002;
        private const uint MOUSEEVENTF_LEFTUP = 0x0004;
        private const uint MOUSEEVENTF_RIGHTDOWN = 0x0008;
        private const uint MOUSEEVENTF_RIGHTUP = 0x0010;
        private const uint MOUSEEVENTF_MIDDLEDOWN = 0x0020;
        private const uint MOUSEEVENTF_MIDDLEUP = 0x0040;
        private const uint MOUSEEVENTF_WHEEL = 0x0800;

        private static void SendMouseInput(int dx, int dy, uint flags, uint data = 0)
        {
            var input = new INPUT
            {
                type = INPUT_MOUSE,
                U = new InputUnion
                {
                    mi = new MOUSEINPUT { dx = dx, dy = dy, mouseData = data, dwFlags = flags }
                }
            };
            SendInput(1, new[] { input }, Marshal.SizeOf(typeof(INPUT)));
        }

        public static void Move(int dx, int dy) => SendMouseInput(dx, dy, MOUSEEVENTF_MOVE);

        public static void LeftDown() => SendMouseInput(0, 0, MOUSEEVENTF_LEFTDOWN);
        public static void LeftUp() => SendMouseInput(0, 0, MOUSEEVENTF_LEFTUP);

        public static void LeftClick()
        {
            SendMouseInput(0, 0, MOUSEEVENTF_LEFTDOWN);
            Thread.Sleep(25);
            SendMouseInput(0, 0, MOUSEEVENTF_LEFTUP);
        }

        public static void RightClick()
        {
            SendMouseInput(0, 0, MOUSEEVENTF_RIGHTDOWN);
            Thread.Sleep(25);
            SendMouseInput(0, 0, MOUSEEVENTF_RIGHTUP);
        }

        public static void MiddleClick()
        {
            SendMouseInput(0, 0, MOUSEEVENTF_MIDDLEDOWN);
            Thread.Sleep(25);
            SendMouseInput(0, 0, MOUSEEVENTF_MIDDLEUP);
        }

        public static void DoubleClick()
        {
            LeftClick();
            Thread.Sleep(45);
            LeftClick();
        }

        public static void Scroll(int delta) => SendMouseInput(0, 0, MOUSEEVENTF_WHEEL, (uint)delta);
    }
}
