using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;

namespace ProPcRemote.Backend
{
    /// <summary>
    /// Synchronizes the native Windows DWM caption/title bar (minimize, maximize, close)
    /// and window border with the active Dark or Light isometric theme.
    /// </summary>
    public static class WindowTitleBarTheme
    {
        private const int DWMWA_USE_IMMERSIVE_DARK_MODE_BEFORE_20H1 = 19;
        private const int DWMWA_USE_IMMERSIVE_DARK_MODE = 20;
        private const int DWMWA_BORDER_COLOR = 34;
        private const int DWMWA_CAPTION_COLOR = 35;
        private const int DWMWA_TEXT_COLOR = 36;

        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr hwnd, int dwAttribute, ref int pvAttribute, int cbAttribute);

        /// <summary>Converts RGB bytes to a Win32 COLORREF (0x00BBGGRR).</summary>
        public static int ToColorRef(byte r, byte g, byte b) => r | (g << 8) | (b << 16);

        public static (int CaptionColor, int TextColor, int BorderColor, bool UseDark) GetPalette(AppThemeMode mode) =>
            mode == AppThemeMode.Light
                ? (
                    CaptionColor: ToColorRef(0xEA, 0xEC, 0xEF), // IsoSidebarColor (IsoLight.xaml)
                    TextColor: ToColorRef(0x09, 0x09, 0x0B),    // IsoTextPrimary
                    BorderColor: ToColorRef(0xE2, 0xE4, 0xE9),  // IsoCardBorderColor
                    UseDark: false
                )
                : (
                    CaptionColor: ToColorRef(0x0E, 0x10, 0x15), // IsoSidebarColor (IsoDark.xaml)
                    TextColor: ToColorRef(0xF4, 0xF4, 0xF5),    // IsoTextPrimary
                    BorderColor: ToColorRef(0x23, 0x27, 0x32),  // IsoCardBorderColor
                    UseDark: true
                );

        public static bool Apply(Window window, AppThemeMode mode)
        {
            if (window == null) return false;
            try
            {
                IntPtr hwnd = new WindowInteropHelper(window).Handle;
                if (hwnd == IntPtr.Zero) return false;

                var palette = GetPalette(mode);
                int darkFlag = palette.UseDark ? 1 : 0;

                int hrDark = DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, ref darkFlag, sizeof(int));
                if (hrDark != 0)
                {
                    DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE_BEFORE_20H1, ref darkFlag, sizeof(int));
                }

                // Windows 11 22000+: match exact caption, text, and border colors; ignored cleanly on Win10.
                int caption = palette.CaptionColor;
                int text = palette.TextColor;
                int border = palette.BorderColor;
                DwmSetWindowAttribute(hwnd, DWMWA_CAPTION_COLOR, ref caption, sizeof(int));
                DwmSetWindowAttribute(hwnd, DWMWA_TEXT_COLOR, ref text, sizeof(int));
                DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, ref border, sizeof(int));
                return true;
            }
            catch
            {
                return false;
            }
        }
    }
}
