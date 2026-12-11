using System;
using System.Runtime.InteropServices;

namespace ProPcRemote
{
    public static class MediaController
    {
        [DllImport("user32.dll")]
        private static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);

        private static readonly IntPtr HWND_BROADCAST = new IntPtr(0xFFFF);
        private const uint WM_APPCOMMAND = 0x0319;

        private static void AppCommand(int command) =>
            SendMessage(HWND_BROADCAST, WM_APPCOMMAND, IntPtr.Zero, new IntPtr(command << 16));

        public static void VolumeUp()    => AppCommand(10);
        public static void VolumeDown()  => AppCommand(9);
        public static void VolumeMute()  => AppCommand(8);
        public static void PlayPause()   => AppCommand(14);
        public static void Stop()        => AppCommand(13);
        public static void NextTrack()   => AppCommand(11);
        public static void PrevTrack()   => AppCommand(12);

        public static int GetVolumePercent()
        {
            return WithEndpointVolume(vol =>
            {
                vol.GetMasterVolumeLevelScalar(out float scalar);
                return Math.Clamp((int)Math.Round(scalar * 100f), 0, 100);
            }, -1);
        }

        public static bool SetVolumePercent(int percent)
        {
            int clamped = Math.Clamp(percent, 0, 100);
            return WithEndpointVolume(vol =>
            {
                Guid ctx = Guid.Empty;
                int hr = vol.SetMasterVolumeLevelScalar(clamped / 100f, ref ctx);
                return hr == 0;
            }, false);
        }

        public static bool GetMute()
        {
            return WithEndpointVolume(vol =>
            {
                vol.GetMute(out bool muted);
                return muted;
            }, false);
        }

        public static bool SetMute(bool muted)
        {
            return WithEndpointVolume(vol =>
            {
                Guid ctx = Guid.Empty;
                int hr = vol.SetMute(muted, ref ctx);
                return hr == 0;
            }, false);
        }

        private static T WithEndpointVolume<T>(Func<IAudioEndpointVolume, T> action, T fallback)
        {
            object? devEnumObj = null;
            IMMDevice? device = null;
            object? epVolObj = null;
            try
            {
                var clsid = new Guid("BCDE0395-E52F-467C-8E3D-C4579291692E");
                var type = Type.GetTypeFromCLSID(clsid);
                if (type == null) return fallback;
                devEnumObj = Activator.CreateInstance(type);
                if (devEnumObj is not IMMDeviceEnumerator devEnum) return fallback;

                if (devEnum.GetDefaultAudioEndpoint(0 /* eRender */, 1 /* eMultimedia */, out device) != 0 || device == null)
                    return fallback;

                var iid = new Guid("5CDF2C82-841E-4546-9722-0CF74078229A");
                if (device.Activate(iid, 23 /* CLSCTX_ALL */, IntPtr.Zero, out epVolObj) != 0 || epVolObj is not IAudioEndpointVolume epVol)
                    return fallback;

                return action(epVol);
            }
            catch
            {
                return fallback;
            }
            finally
            {
                if (epVolObj != null) try { Marshal.ReleaseComObject(epVolObj); } catch { }
                if (device != null) try { Marshal.ReleaseComObject(device); } catch { }
                if (devEnumObj != null) try { Marshal.ReleaseComObject(devEnumObj); } catch { }
            }
        }

        [ComImport]
        [Guid("A95664D2-9614-4F35-A746-DE8DB63617E6")]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IMMDeviceEnumerator
        {
            [PreserveSig]
            int EnumAudioEndpoints(int dataFlow, int dwStateMask, out IntPtr ppDevices);
            [PreserveSig]
            int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice ppEndpoint);
        }

        [ComImport]
        [Guid("D666063F-1587-4E43-81F1-B948E807363F")]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IMMDevice
        {
            [PreserveSig]
            int Activate([MarshalAs(UnmanagedType.LPStruct)] Guid iid, int dwClsCtx, IntPtr pActivationParams, [MarshalAs(UnmanagedType.IUnknown)] out object ppInterface);
        }

        [ComImport]
        [Guid("5CDF2C82-841E-4546-9722-0CF74078229A")]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IAudioEndpointVolume
        {
            [PreserveSig] int RegisterControlChangeNotify(IntPtr pNotify);
            [PreserveSig] int UnregisterControlChangeNotify(IntPtr pNotify);
            [PreserveSig] int GetChannelCount(out uint pnChannelCount);
            [PreserveSig] int SetMasterVolumeLevel(float fLevelDB, ref Guid pguidEventContext);
            [PreserveSig] int SetMasterVolumeLevelScalar(float fLevel, ref Guid pguidEventContext);
            [PreserveSig] int GetMasterVolumeLevel(out float pfLevelDB);
            [PreserveSig] int GetMasterVolumeLevelScalar(out float pfLevel);
            [PreserveSig] int SetChannelVolumeLevel(uint nChannel, float fLevelDB, ref Guid pguidEventContext);
            [PreserveSig] int SetChannelVolumeLevelScalar(uint nChannel, float fLevel, ref Guid pguidEventContext);
            [PreserveSig] int GetChannelVolumeLevel(uint nChannel, out float pfLevelDB);
            [PreserveSig] int GetChannelVolumeLevelScalar(uint nChannel, out float pfLevel);
            [PreserveSig] int SetMute([MarshalAs(UnmanagedType.Bool)] bool bMute, ref Guid pguidEventContext);
            [PreserveSig] int GetMute([MarshalAs(UnmanagedType.Bool)] out bool pbMute);
        }
    }
}
