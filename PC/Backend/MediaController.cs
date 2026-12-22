using System;
using System.Diagnostics;
using System.Runtime.InteropServices;

namespace ProPcRemote
{
    public static class MediaController
    {
        [DllImport("user32.dll")]
        private static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);

        private static readonly IntPtr HWND_BROADCAST = new IntPtr(0xFFFF);
        private const uint WM_APPCOMMAND = 0x0319;

        public static ushort GetVirtualKeyForAction(string action) => action switch
        {
            "VolumeMute" => 0xAD,
            "VolumeDown" => 0xAE,
            "VolumeUp"   => 0xAF,
            "NextTrack"  => 0xB0,
            "PrevTrack"  => 0xB1,
            "Stop"       => 0xB2,
            "PlayPause"  => 0xB3,
            _            => 0
        };

        private static void SendMediaKey(string action, int appCommandFallback)
        {
            ushort vk = GetVirtualKeyForAction(action);
            if (vk != 0 && KeyboardController.SendKeyByVirtualKey(vk))
                return;
            SendMessage(HWND_BROADCAST, WM_APPCOMMAND, IntPtr.Zero, new IntPtr(appCommandFallback << 16));
        }

        public static void VolumeUp()    => SendMediaKey("VolumeUp", 10);
        public static void VolumeDown()  => SendMediaKey("VolumeDown", 9);
        public static void VolumeMute()  => SendMediaKey("VolumeMute", 8);
        public static void PlayPause()   => SendMediaKey("PlayPause", 14);
        public static void Stop()        => SendMediaKey("Stop", 13);
        public static void NextTrack()   => SendMediaKey("NextTrack", 11);
        public static void PrevTrack()   => SendMediaKey("PrevTrack", 12);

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

        public static (bool IsPlaying, string Title, string Artist) GetActiveMediaInfo()
        {
            object? devEnumObj = null;
            IMMDevice? device = null;
            object? sessionMgrObj = null;
            IAudioSessionEnumerator? enumerator = null;
            try
            {
                var clsid = new Guid("BCDE0395-E52F-467C-8E3D-C4579291692E");
                var type = Type.GetTypeFromCLSID(clsid);
                if (type == null) return (false, "", "");
                devEnumObj = Activator.CreateInstance(type);
                if (devEnumObj is not IMMDeviceEnumerator devEnum) return (false, "", "");

                if (devEnum.GetDefaultAudioEndpoint(0 /* eRender */, 1 /* eMultimedia */, out device) != 0 || device == null)
                    return (false, "", "");

                var iidMgr2 = new Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F");
                if (device.Activate(iidMgr2, 23 /* CLSCTX_ALL */, IntPtr.Zero, out sessionMgrObj) != 0 ||
                    sessionMgrObj is not IAudioSessionManager2 mgr2)
                    return (false, "", "");

                if (mgr2.GetSessionEnumerator(out enumerator) != 0 || enumerator == null)
                    return (false, "", "");

                if (enumerator.GetCount(out int count) != 0 || count <= 0)
                    return (false, "", "");

                for (int i = 0; i < count; i++)
                {
                    object? sessObj = null;
                    try
                    {
                        if (enumerator.GetSession(i, out sessObj) != 0 || sessObj is not IAudioSessionControl2 s2)
                            continue;
                        if (s2.GetState(out int state) != 0 || state != 1 /* AudioSessionStateActive */)
                            continue;
                        if (s2.IsSystemSoundsSession() == 0 /* S_OK */)
                            continue;

                        s2.GetProcessId(out uint pid);
                        string title = "";
                        string artist = "";
                        if (pid > 0)
                        {
                            try
                            {
                                using var proc = Process.GetProcessById((int)pid);
                                string winTitle = proc.MainWindowTitle?.Trim() ?? "";
                                string procName = proc.ProcessName ?? "";
                                if (!string.IsNullOrEmpty(winTitle))
                                {
                                    int dashIdx = winTitle.LastIndexOf(" - ", StringComparison.Ordinal);
                                    if (dashIdx > 0 && dashIdx + 3 < winTitle.Length)
                                    {
                                        title = winTitle.Substring(0, dashIdx).Trim();
                                        artist = winTitle.Substring(dashIdx + 3).Trim();
                                    }
                                    else
                                    {
                                        title = winTitle;
                                        artist = procName;
                                    }
                                }
                                else if (!string.IsNullOrEmpty(procName))
                                {
                                    title = procName;
                                    artist = "Active Audio";
                                }
                            }
                            catch { }
                        }

                        if (string.IsNullOrEmpty(title))
                        {
                            try
                            {
                                if (s2.GetDisplayName(out string disp) == 0 && !string.IsNullOrWhiteSpace(disp))
                                    title = disp.Trim();
                            }
                            catch { }
                        }

                        return (true, title, artist);
                    }
                    finally
                    {
                        if (sessObj != null) try { Marshal.ReleaseComObject(sessObj); } catch { }
                    }
                }
                return (false, "", "");
            }
            catch
            {
                return (false, "", "");
            }
            finally
            {
                if (enumerator != null) try { Marshal.ReleaseComObject(enumerator); } catch { }
                if (sessionMgrObj != null) try { Marshal.ReleaseComObject(sessionMgrObj); } catch { }
                if (device != null) try { Marshal.ReleaseComObject(device); } catch { }
                if (devEnumObj != null) try { Marshal.ReleaseComObject(devEnumObj); } catch { }
            }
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

        [ComImport]
        [Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F")]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IAudioSessionManager2
        {
            [PreserveSig] int GetAudioSessionControl(ref Guid AudioSessionGuid, uint StreamFlags, out IntPtr SessionControl);
            [PreserveSig] int GetSimpleAudioVolume(ref Guid AudioSessionGuid, uint StreamFlags, out IntPtr AudioVolume);
            [PreserveSig] int GetSessionEnumerator(out IAudioSessionEnumerator SessionEnum);
            [PreserveSig] int RegisterSessionNotification(IntPtr SessionNotification);
            [PreserveSig] int UnregisterSessionNotification(IntPtr SessionNotification);
            [PreserveSig] int RegisterDuckNotification([MarshalAs(UnmanagedType.LPWStr)] string sessionID, IntPtr duckNotification);
            [PreserveSig] int UnregisterDuckNotification(IntPtr duckNotification);
        }

        [ComImport]
        [Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8")]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IAudioSessionEnumerator
        {
            [PreserveSig] int GetCount(out int SessionCount);
            [PreserveSig] int GetSession(int SessionCount, [MarshalAs(UnmanagedType.IUnknown)] out object Session);
        }

        [ComImport]
        [Guid("BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D")]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IAudioSessionControl2
        {
            [PreserveSig] int GetState(out int pRetVal);
            [PreserveSig] int GetDisplayName([MarshalAs(UnmanagedType.LPWStr)] out string pRetVal);
            [PreserveSig] int SetDisplayName([MarshalAs(UnmanagedType.LPWStr)] string Value, ref Guid EventContext);
            [PreserveSig] int GetIconPath([MarshalAs(UnmanagedType.LPWStr)] out string pRetVal);
            [PreserveSig] int SetIconPath([MarshalAs(UnmanagedType.LPWStr)] string Value, ref Guid EventContext);
            [PreserveSig] int GetGroupingParam(out Guid pRetVal);
            [PreserveSig] int SetGroupingParam(ref Guid Override, ref Guid EventContext);
            [PreserveSig] int RegisterAudioSessionNotification(IntPtr NewNotifications);
            [PreserveSig] int UnregisterAudioSessionNotification(IntPtr NewNotifications);
            [PreserveSig] int GetSessionIdentifier([MarshalAs(UnmanagedType.LPWStr)] out string pRetVal);
            [PreserveSig] int GetSessionInstanceIdentifier([MarshalAs(UnmanagedType.LPWStr)] out string pRetVal);
            [PreserveSig] int GetProcessId(out uint pRetVal);
            [PreserveSig] int IsSystemSoundsSession();
            [PreserveSig] int SetDuckingPreference([MarshalAs(UnmanagedType.Bool)] bool optOut);
        }
    }
}
