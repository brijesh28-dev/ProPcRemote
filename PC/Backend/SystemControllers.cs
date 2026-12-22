using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Windows.Forms;

namespace ProPcRemote
{
    public static class SystemController
    {
        private const int MaxSingleFileBytes = 10 * 1024 * 1024;
        private const long MaxChunkedFileBytes = 16L * 1024 * 1024 * 1024;
        private const int MaxChunkSliceBytes = 2 * 1024 * 1024;
        private static readonly ConcurrentDictionary<string, object> _partFileLocks =
            new(StringComparer.OrdinalIgnoreCase);
        private sealed class CachedPartStream
        {
            public required FileStream Stream;
            public long LastUsedTickMs;
        }
        private static readonly ConcurrentDictionary<string, CachedPartStream> _openPartStreams =
            new(StringComparer.OrdinalIgnoreCase);

        private static readonly HashSet<string> ReservedDosNames = new(StringComparer.OrdinalIgnoreCase)
        {
            "CON", "PRN", "AUX", "NUL",
            "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
            "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"
        };

        private static readonly HashSet<string> DangerousOpenExtensions = new(StringComparer.OrdinalIgnoreCase)
        {
            ".exe", ".bat", ".cmd", ".ps1", ".vbs", ".js", ".jse", ".wsf", ".msi", ".scr", ".com", ".pif"
        };

        [DllImport("user32.dll")] private static extern bool LockWorkStation();
        [DllImport("user32.dll")] private static extern bool ExitWindowsEx(uint uFlags, uint dwReason);
        [DllImport("powrprof.dll")] private static extern bool SetSuspendState(bool hibernate, bool forceCritical, bool disableWakeEvent);
        [DllImport("advapi32.dll", SetLastError = true)]
        private static extern bool OpenProcessToken(IntPtr ProcessHandle, uint DesiredAccess, out IntPtr TokenHandle);
        [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool LookupPrivilegeValueW(string? lpSystemName, string lpName, out LUID lpLuid);
        [DllImport("advapi32.dll", SetLastError = true)]
        private static extern bool AdjustTokenPrivileges(IntPtr TokenHandle, bool DisableAllPrivileges, ref TOKEN_PRIVILEGES NewState, int BufferLength, IntPtr PreviousState, IntPtr ReturnLength);
        [DllImport("kernel32.dll")] private static extern IntPtr GetCurrentProcess();
        [DllImport("kernel32.dll", SetLastError = true)] private static extern bool CloseHandle(IntPtr hObject);

        [StructLayout(LayoutKind.Sequential)]
        private struct LUID { public uint LowPart; public int HighPart; }

        [StructLayout(LayoutKind.Sequential)]
        private struct TOKEN_PRIVILEGES
        {
            public uint PrivilegeCount;
            public LUID Luid;
            public uint Attributes;
        }

        public static bool TryEnableShutdownPrivilege()
        {
            IntPtr hToken = IntPtr.Zero;
            try
            {
                if (!OpenProcessToken(GetCurrentProcess(), 0x0020 | 0x0008 /* TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY */, out hToken))
                    return false;
                if (!LookupPrivilegeValueW(null, "SeShutdownPrivilege", out var luid))
                    return false;
                var tp = new TOKEN_PRIVILEGES { PrivilegeCount = 1, Luid = luid, Attributes = 0x00000002 /* SE_PRIVILEGE_ENABLED */ };
                return AdjustTokenPrivileges(hToken, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero) &&
                       Marshal.GetLastWin32Error() == 0;
            }
            catch
            {
                return false;
            }
            finally
            {
                if (hToken != IntPtr.Zero) CloseHandle(hToken);
            }
        }
        [DllImport("powrprof.dll", SetLastError = true)] private static extern uint PowerGetActiveScheme(IntPtr UserRootPowerKey, ref IntPtr ActivePolicyGuid);
        [DllImport("kernel32.dll", SetLastError = true)] private static extern IntPtr LocalFree(IntPtr hMem);
        private static DateTime _lastPowerQueryUtc = DateTime.MinValue;
        private static string _cachedPowerMode = "Balanced";
        [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
        [DllImport("user32.dll")] private static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
        [DllImport("user32.dll", SetLastError = true)]
        private static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
        private const uint SMTO_ABORTIFHUNG = 0x0002;
        [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
        private static extern uint SHEmptyRecycleBin(IntPtr hwnd, string? pszRootPath, uint dwFlags);
        [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
        [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hWnd);
        [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
        [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr hWnd);
        [DllImport("user32.dll")] private static extern bool IsZoomed(IntPtr hWnd);
        [DllImport("user32.dll")] private static extern bool BringWindowToTop(IntPtr hWnd);
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
        [DllImport("user32.dll")] private static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);
        [DllImport("kernel32.dll")] private static extern uint GetCurrentThreadId();

        private const int SW_SHOW = 5;
        private const int SW_MINIMIZE = 6;
        private const int SW_MAXIMIZE = 3;
        private const int SW_RESTORE = 9;

        private static readonly IntPtr HWND_BROADCAST = new IntPtr(0xFFFF);
        private const uint WM_COMMAND = 0x0111;
        private const uint WM_SYSCOMMAND = 0x0112;
        private static readonly IntPtr MIN_ALL = new IntPtr(419);
        private static readonly IntPtr SC_MONITORPOWER = new IntPtr(0xF170);

        // ── Power/Session ────────────────────────────────────────────────────
        public static bool Lock() => LockWorkStation();
        public static bool Sleep() => SetSuspendState(false, true, false);
        public static bool Shutdown()
        {
            TryEnableShutdownPrivilege();
            // EWX_POWEROFF (0x08) | EWX_FORCEIFHUNG (0x10)
            return ExitWindowsEx(0x00000008 | 0x00000010, 0);
        }
        public static bool Restart()
        {
            TryEnableShutdownPrivilege();
            return ExitWindowsEx(0x00000002 | 0x00000010, 0);
        }

        // ── Window management ────────────────────────────────────────────────
        public static void MinimizeAll()
        {
            if (!KeyboardController.MinimizeAll())
                PostMessage(HWND_BROADCAST, WM_COMMAND, MIN_ALL, IntPtr.Zero);
        }

        public static bool MinimizeForegroundWindow()
        {
            IntPtr hwnd = GetForegroundWindow();
            if (hwnd == IntPtr.Zero) return false;
            return ShowWindow(hwnd, SW_MINIMIZE);
        }

        public static bool MaximizeForegroundWindow()
        {
            IntPtr hwnd = GetForegroundWindow();
            if (hwnd == IntPtr.Zero) return false;
            return ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE);
        }

        public static string GetActiveWindowTitle()
        {
            try
            {
                IntPtr hwnd = GetForegroundWindow();
                if (hwnd == IntPtr.Zero) return string.Empty;
                var sb = new StringBuilder(256);
                int len = GetWindowText(hwnd, sb, sb.Capacity);
                return len > 0 ? sb.ToString() : string.Empty;
            }
            catch { return string.Empty; }
        }

        // ── Display (WMI internal panel + DDC/CI external monitor fallback) ──
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct PHYSICAL_MONITOR
        {
            public IntPtr hPhysicalMonitor;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
            public string szPhysicalMonitorDescription;
        }

        [DllImport("user32.dll")]
        private static extern IntPtr MonitorFromPoint(Point pt, uint dwFlags);
        [DllImport("dxva2.dll", SetLastError = true)]
        private static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, out uint pdwNumberOfPhysicalMonitors);
        [DllImport("dxva2.dll", SetLastError = true)]
        private static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, uint dwPhysicalMonitorArraySize, [Out] PHYSICAL_MONITOR[] pPhysicalMonitorArray);
        [DllImport("dxva2.dll", SetLastError = true)]
        private static extern bool GetMonitorBrightness(IntPtr hMonitor, out uint pdwMinimumBrightness, out uint pdwCurrentBrightness, out uint pdwMaximumBrightness);
        [DllImport("dxva2.dll", SetLastError = true)]
        private static extern bool SetMonitorBrightness(IntPtr hMonitor, uint dwNewBrightness);
        [DllImport("dxva2.dll", SetLastError = true)]
        private static extern bool DestroyPhysicalMonitors(uint dwPhysicalMonitorArraySize, [In] PHYSICAL_MONITOR[] pPhysicalMonitorArray);

        private static long _lastBrightnessReadTickMs;
        private static int _cachedBrightness = -1;
        private static int _brightnessUnavailableUntilTickMs;

        public static void TurnOffDisplay() =>
            SendMessageTimeout(HWND_BROADCAST, WM_SYSCOMMAND, SC_MONITORPOWER, new IntPtr(2), SMTO_ABORTIFHUNG, 1500, out _);

        public static void BrightnessUp() => ChangeBrightness(+10);
        public static void BrightnessDown() => ChangeBrightness(-10);

        public static int GetBrightness()
        {
            long now = Environment.TickCount64;
            if (now - _lastBrightnessReadTickMs < 1500 && _lastBrightnessReadTickMs != 0)
                return _cachedBrightness;
            if (unchecked((int)now - _brightnessUnavailableUntilTickMs) < 0)
                return -1;

            int val = ReadBrightnessWmi();
            if (val < 0)
                val = ReadBrightnessDdcCi();

            _cachedBrightness = val;
            _lastBrightnessReadTickMs = now;
            if (val < 0)
                _brightnessUnavailableUntilTickMs = unchecked((int)(now + 30_000));
            return val;
        }

        private static int ReadBrightnessWmi()
        {
            try
            {
                using var searcher = new System.Management.ManagementObjectSearcher(
                    "root\\WMI", "SELECT CurrentBrightness FROM WmiMonitorBrightness");
                foreach (System.Management.ManagementObject obj in searcher.Get())
                    return Convert.ToInt32(obj["CurrentBrightness"]);
            }
            catch { }
            return -1;
        }

        private static int ReadBrightnessDdcCi()
        {
            try
            {
                IntPtr hMon = MonitorFromPoint(new Point(0, 0), 1 /* MONITOR_DEFAULTTOPRIMARY */);
                if (hMon == IntPtr.Zero || !GetNumberOfPhysicalMonitorsFromHMONITOR(hMon, out uint count) || count == 0)
                    return -1;
                var monitors = new PHYSICAL_MONITOR[count];
                if (!GetPhysicalMonitorsFromHMONITOR(hMon, count, monitors))
                    return -1;
                try
                {
                    foreach (var m in monitors)
                    {
                        if (GetMonitorBrightness(m.hPhysicalMonitor, out uint min, out uint cur, out uint max) && max > min)
                            return Math.Clamp((int)Math.Round((cur - min) * 100.0 / (max - min)), 0, 100);
                    }
                }
                finally
                {
                    DestroyPhysicalMonitors(count, monitors);
                }
            }
            catch { }
            return -1;
        }

        public static bool SetBrightness(int percent)
        {
            int clamped = Math.Clamp(percent, 0, 100);
            bool ok = SetBrightnessWmi(clamped);
            if (!ok)
                ok = SetBrightnessDdcCi(clamped);
            if (ok)
            {
                _cachedBrightness = clamped;
                _lastBrightnessReadTickMs = Environment.TickCount64;
                _brightnessUnavailableUntilTickMs = 0;
            }
            return ok;
        }

        private static bool SetBrightnessWmi(int clamped)
        {
            try
            {
                using var methods = new System.Management.ManagementObjectSearcher(
                    "root\\WMI", "SELECT * FROM WmiMonitorBrightnessMethods");
                bool any = false;
                foreach (System.Management.ManagementObject obj in methods.Get())
                {
                    obj.InvokeMethod("WmiSetBrightness", new object[] { 1, (byte)clamped });
                    any = true;
                }
                return any;
            }
            catch { return false; }
        }

        private static bool SetBrightnessDdcCi(int clamped)
        {
            try
            {
                IntPtr hMon = MonitorFromPoint(new Point(0, 0), 1 /* MONITOR_DEFAULTTOPRIMARY */);
                if (hMon == IntPtr.Zero || !GetNumberOfPhysicalMonitorsFromHMONITOR(hMon, out uint count) || count == 0)
                    return false;
                var monitors = new PHYSICAL_MONITOR[count];
                if (!GetPhysicalMonitorsFromHMONITOR(hMon, count, monitors))
                    return false;
                try
                {
                    bool any = false;
                    foreach (var m in monitors)
                    {
                        if (GetMonitorBrightness(m.hPhysicalMonitor, out uint min, out _, out uint max) && max > min)
                        {
                            uint target = min + (uint)Math.Round(clamped * (max - min) / 100.0);
                            if (SetMonitorBrightness(m.hPhysicalMonitor, target))
                                any = true;
                        }
                    }
                    return any;
                }
                finally
                {
                    DestroyPhysicalMonitors(count, monitors);
                }
            }
            catch { return false; }
        }

        private static void ChangeBrightness(int delta)
        {
            int current = GetBrightness();
            if (current < 0) current = 100;
            SetBrightness(current + delta);
        }

        // ── Network toggles ──────────────────────────────────────────────────
        public static string BuildRadioTogglePowerShellScript(string radioKind)
        {
            string normalizedKind = string.Equals(radioKind, "Bluetooth", StringComparison.OrdinalIgnoreCase)
                ? "Bluetooth"
                : "WiFi";

            return $@"
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {{ $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' }})[0]
Function Await($WinRtTask, $ResultType) {{
    $asTask = $asTaskGeneric.MakeGenericMethod($ResultType)
    $netTask = $asTask.Invoke($null, @($WinRtTask))
    $netTask.Wait(-1) | Out-Null
    $netTask.Result
}}
[void][Windows.Devices.Radios.Radio,Windows.Devices.Radios,ContentType=WindowsRuntime]
$access = Await ([Windows.Devices.Radios.Radio]::RequestAccessAsync()) ([Windows.Devices.Radios.RadioAccessStatus])
if ($access -ne [Windows.Devices.Radios.RadioAccessStatus]::Allowed) {{ exit 2 }}
$radios = Await ([Windows.Devices.Radios.Radio]::GetRadiosAsync()) ([System.Collections.Generic.IReadOnlyList[Windows.Devices.Radios.Radio]])
$target = $radios | Where-Object {{ $_.Kind -eq [Windows.Devices.Radios.RadioKind]::{normalizedKind} }} | Select-Object -First 1
if (-not $target) {{ exit 3 }}
$nextState = if ($target.State -eq [Windows.Devices.Radios.RadioState]::On) {{ [Windows.Devices.Radios.RadioState]::Off }} else {{ [Windows.Devices.Radios.RadioState]::On }}
$res = Await ($target.SetStateAsync($nextState)) ([Windows.Devices.Radios.RadioAccessStatus])
if ($res -ne [Windows.Devices.Radios.RadioAccessStatus]::Allowed) {{ exit 4 }}
";
        }

        private static bool RunPowerShellEncoded(string script)
        {
            try
            {
                string encoded = Convert.ToBase64String(Encoding.Unicode.GetBytes(script));
                using var proc = Process.Start(new ProcessStartInfo("powershell", $"-NoProfile -NonInteractive -EncodedCommand {encoded}")
                {
                    CreateNoWindow = true,
                    UseShellExecute = false,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true
                });
                if (proc == null) return false;
                return proc.WaitForExit(10_000) && proc.ExitCode == 0;
            }
            catch { return false; }
        }

        public static bool ToggleWifi()
        {
            if (RunPowerShellEncoded(BuildRadioTogglePowerShellScript("WiFi")))
                return true;

            try
            {
                var wifi = NetworkInterface.GetAllNetworkInterfaces()
                    .FirstOrDefault(n => n.NetworkInterfaceType == NetworkInterfaceType.Wireless80211);
                if (wifi == null) return false;
                string safeName = wifi.Name.Replace("\"", "");
                bool isUp = wifi.OperationalStatus == OperationalStatus.Up;
                return RunCmd("netsh", $"interface set interface name=\"{safeName}\" admin={(isUp ? "disabled" : "enabled")}");
            }
            catch { return false; }
        }

        public static bool ToggleBluetooth()
        {
            return RunPowerShellEncoded(BuildRadioTogglePowerShellScript("Bluetooth"));
        }

        public static bool IsNightLightOnData(byte[]? data) =>
            data != null &&
            data.Length >= 25 &&
            (data[18] == 0x15 || (data.Length >= 43 && data[23] == 0x10 && data[24] == 0x00));

        public static byte[] ToggleNightLightData(byte[] data)
        {
            if (data.Length < 25) return (byte[])data.Clone();

            bool isOn = IsNightLightOnData(data);
            byte[] result;

            if (isOn)
            {
                if (data.Length >= 27 && data[23] == 0x10 && data[24] == 0x00)
                {
                    result = new byte[data.Length - 2];
                    Array.Copy(data, 0, result, 0, 23);
                    Array.Copy(data, 25, result, 23, data.Length - 25);
                }
                else
                {
                    result = (byte[])data.Clone();
                }
                result[18] = 0x13;
            }
            else
            {
                result = new byte[data.Length + 2];
                Array.Copy(data, 0, result, 0, 23);
                result[18] = 0x15;
                result[23] = 0x10;
                result[24] = 0x00;
                Array.Copy(data, 23, result, 25, data.Length - 23);
            }

            // Increment CloudStore timestamp header bytes 10..14 so Windows applies the change immediately.
            for (int i = 10; i < 15 && i < result.Length; i++)
            {
                unchecked { result[i]++; }
                if (result[i] != 0) break;
            }

            return result;
        }

        public static bool IsNightLightOn()
        {
            try
            {
                const string key = @"SOFTWARE\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current\default$windows.data.bluelightreduction.bluelightreductionstate\windows.data.bluelightreduction.bluelightreductionstate";
                using var rk = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(key, writable: false);
                var data = (byte[]?)rk?.GetValue("Data");
                return IsNightLightOnData(data);
            }
            catch { return false; }
        }

        public static bool ToggleNightLight()
        {
            try
            {
                const string key = @"SOFTWARE\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current\default$windows.data.bluelightreduction.bluelightreductionstate\windows.data.bluelightreduction.bluelightreductionstate";
                using var rk = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(key, writable: true);
                if (rk == null) return false;
                var data = (byte[]?)rk.GetValue("Data");
                if (data == null || data.Length < 25) return false;
                rk.SetValue("Data", ToggleNightLightData(data), Microsoft.Win32.RegistryValueKind.Binary);
                return true;
            }
            catch { return false; }
        }

        private static readonly Dictionary<string, string> PowerPlanGuids = new(StringComparer.OrdinalIgnoreCase)
        {
            ["Saver"] = "a1841308-3541-4fab-bc81-f71556f20b4a",
            ["Power Saver"] = "a1841308-3541-4fab-bc81-f71556f20b4a",
            ["Best Power Efficiency"] = "a1841308-3541-4fab-bc81-f71556f20b4a",
            ["Balanced"] = "381b4222-f694-41f0-9685-ff5bb260df2e",
            ["Performance"] = "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c",
            ["Best Performance"] = "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c",
            ["High Performance"] = "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c",
        };

        public static string? ResolvePowerPlanGuid(string modeName) =>
            PowerPlanGuids.TryGetValue(modeName?.Trim() ?? "", out var guid) ? guid : null;

        public static bool SetPowerMode(string modeName)
        {
            var guid = ResolvePowerPlanGuid(modeName);
            if (guid == null) return false;
            bool ok = RunCmd("powercfg", $"/setactive {guid}");
            if (ok) _lastPowerQueryUtc = DateTime.MinValue;
            return ok;
        }

        public static string GetActivePowerMode()
        {
            if ((DateTime.UtcNow - _lastPowerQueryUtc).TotalSeconds < 4)
                return _cachedPowerMode;
            _lastPowerQueryUtc = DateTime.UtcNow;
            IntPtr pGuid = IntPtr.Zero;
            try
            {
                if (PowerGetActiveScheme(IntPtr.Zero, ref pGuid) == 0 && pGuid != IntPtr.Zero)
                {
                    var active = Marshal.PtrToStructure<Guid>(pGuid).ToString("D");
                    if (string.Equals(active, "a1841308-3541-4fab-bc81-f71556f20b4a", StringComparison.OrdinalIgnoreCase))
                        return _cachedPowerMode = "Saver";
                    if (string.Equals(active, "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c", StringComparison.OrdinalIgnoreCase))
                        return _cachedPowerMode = "Performance";
                    return _cachedPowerMode = "Balanced";
                }
            }
            catch { }
            finally
            {
                if (pGuid != IntPtr.Zero) LocalFree(pGuid);
            }
            return _cachedPowerMode;
        }

        // ── File Path Guards (Symlink + Secret-Dir + Profile Sandbox) ────────
        public static bool IsPathSafeForRead(string rawPath, out string fullPath, bool restrictToUserProfile = false) =>
            ValidatePath(rawPath, allowDriveRoot: true, isMutation: false, restrictToUserProfile, out fullPath);

        public static bool IsPathSafeForMutation(string rawPath, out string fullPath, bool restrictToUserProfile = false) =>
            ValidatePath(rawPath, allowDriveRoot: false, isMutation: true, restrictToUserProfile, out fullPath);

        private static bool ValidatePath(string rawPath, bool allowDriveRoot, bool isMutation, bool restrictToUserProfile, out string fullPath)
        {
            fullPath = string.Empty;
            if (string.IsNullOrWhiteSpace(rawPath)) return false;
            if (rawPath.StartsWith(@"\\", StringComparison.Ordinal) || rawPath.StartsWith("//", StringComparison.Ordinal))
                return false;

            try
            {
                string candidate = rawPath.Trim();
                if (candidate.Length == 2 && candidate[1] == ':')
                    candidate += "\\";

                fullPath = Path.GetFullPath(candidate);

                string fileNameOnly = Path.GetFileNameWithoutExtension(fullPath);
                if (!string.IsNullOrEmpty(fileNameOnly) && ReservedDosNames.Contains(fileNameOnly))
                    return false;

                string root = Path.GetPathRoot(fullPath) ?? string.Empty;
                if (string.IsNullOrEmpty(root)) return false;

                bool isDriveRoot = string.Equals(fullPath.TrimEnd('\\'), root.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase);
                if (isDriveRoot && !allowDriveRoot)
                    return false;

                // Resolve symlinks / junctions if target or existing parent exists
                string resolved = ResolveDeepestLinkTarget(fullPath);
                if (!string.Equals(resolved, fullPath, StringComparison.OrdinalIgnoreCase))
                    fullPath = resolved;

                if (IsInsideProtectedAppData(fullPath))
                    return false;

                if (restrictToUserProfile && !IsUnderDirectory(fullPath, Environment.GetFolderPath(Environment.SpecialFolder.UserProfile)))
                    return false;

                if (isMutation && IsUnderAnyProtectedRoot(fullPath))
                    return false;

                return true;
            }
            catch
            {
                return false;
            }
        }

        private static string ResolveDeepestLinkTarget(string fullPath)
        {
            string current = Path.GetFullPath(fullPath);
            for (int depth = 0; depth < 8; depth++)
            {
                bool rewritten = false;

                try
                {
                    if (File.Exists(current))
                    {
                        var fi = new FileInfo(current);
                        var target = fi.ResolveLinkTarget(returnFinalTarget: true);
                        if (target != null)
                        {
                            current = Path.GetFullPath(target.FullName);
                            rewritten = true;
                        }
                    }
                }
                catch { }

                if (!rewritten)
                {
                    string? probe;
                    try
                    {
                        probe = Directory.Exists(current)
                            ? current
                            : Path.GetDirectoryName(current);
                    }
                    catch
                    {
                        probe = null;
                    }

                    while (!string.IsNullOrEmpty(probe))
                    {
                        string? parent = null;
                        try
                        {
                            parent = Path.GetDirectoryName(probe);
                            if (Directory.Exists(probe))
                            {
                                var di = new DirectoryInfo(probe);
                                var target = di.ResolveLinkTarget(returnFinalTarget: true);
                                if (target != null)
                                {
                                    string targetRoot = Path.GetFullPath(target.FullName);
                                    if (string.Equals(probe, current, StringComparison.OrdinalIgnoreCase))
                                    {
                                        current = targetRoot;
                                    }
                                    else
                                    {
                                        string remainder = Path.GetRelativePath(probe, current);
                                        current = Path.GetFullPath(Path.Combine(targetRoot, remainder));
                                    }
                                    rewritten = true;
                                    break;
                                }
                            }
                        }
                        catch { }
                        probe = parent;
                    }
                }

                if (!rewritten)
                    break;
            }
            return current;
        }

        private static bool IsInsideProtectedAppData(string fullPath)
        {
            string appDataDir = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "ProPcRemote");
            return IsUnderDirectory(fullPath, appDataDir);
        }

        private static bool IsUnderAnyProtectedRoot(string fullPath)
        {
            string norm = fullPath.TrimEnd('\\') + "\\";
            string[] protectedRoots =
            {
                Environment.GetFolderPath(Environment.SpecialFolder.Windows),
                Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
                Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86),
                Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
                AppContext.BaseDirectory,
            };

            foreach (string p in protectedRoots)
            {
                if (string.IsNullOrWhiteSpace(p)) continue;
                string pn = Path.GetFullPath(p).TrimEnd('\\') + "\\";
                if (norm.StartsWith(pn, StringComparison.OrdinalIgnoreCase) ||
                    pn.StartsWith(norm, StringComparison.OrdinalIgnoreCase))
                    return true;
            }
            return false;
        }

        private static bool IsUnderDirectory(string path, string baseDir)
        {
            if (string.IsNullOrWhiteSpace(baseDir)) return false;
            string pNorm = Path.GetFullPath(path).TrimEnd('\\') + "\\";
            string bNorm = Path.GetFullPath(baseDir).TrimEnd('\\') + "\\";
            return pNorm.StartsWith(bNorm, StringComparison.OrdinalIgnoreCase);
        }

        // ── File Operations ──────────────────────────────────────────────────
        public static bool OpenFile(string path, bool safeMode = false, bool restrictToUserProfile = false) =>
            OpenFileWithReason(path, safeMode, out _, restrictToUserProfile);

        public static bool OpenFileWithReason(string path, bool safeMode, out string errorResponse, bool restrictToUserProfile = false)
        {
            errorResponse = "ERROR:OPEN_FAILED";
            try
            {
                if (!IsPathSafeForRead(path, out string full, restrictToUserProfile))
                    return false;
                if (safeMode && DangerousOpenExtensions.Contains(Path.GetExtension(full)))
                {
                    errorResponse = "BLOCKED:SAFE_MODE";
                    return false;
                }
                if (File.Exists(full) || Directory.Exists(full))
                {
                    Process.Start(new ProcessStartInfo(full) { UseShellExecute = true });
                    errorResponse = "OK";
                    return true;
                }
                return false;
            }
            catch { return false; }
        }

        public static string ResolveReceiveInboxPath(string? customReceiveInbox = null, bool restrictToUserProfile = false)
        {
            string defaultInbox = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
                "Downloads",
                "ProPcRemote");
            string candidate = string.IsNullOrWhiteSpace(customReceiveInbox) ? defaultInbox : customReceiveInbox!;
            if (!IsPathSafeForMutation(candidate, out string safePath, restrictToUserProfile))
                safePath = defaultInbox;
            try { Directory.CreateDirectory(safePath); } catch { }
            return safePath;
        }

        public static string GetQuickFoldersJson(string? customReceiveInbox = null, bool restrictToUserProfile = false)
        {
            try
            {
                var list = new List<object>
                {
                    new { name = "PC Inbox", path = ResolveReceiveInboxPath(customReceiveInbox, restrictToUserProfile) },
                };
                void AddFolder(string label, Environment.SpecialFolder folder)
                {
                    string p = Environment.GetFolderPath(folder);
                    if (!string.IsNullOrEmpty(p) && Directory.Exists(p) && IsPathSafeForRead(p, out string safe, restrictToUserProfile))
                        list.Add(new { name = label, path = safe });
                }
                string downloads = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads");
                if (Directory.Exists(downloads) && IsPathSafeForRead(downloads, out string safeDl, restrictToUserProfile))
                    list.Add(new { name = "Downloads", path = safeDl });
                AddFolder("Desktop", Environment.SpecialFolder.DesktopDirectory);
                AddFolder("Documents", Environment.SpecialFolder.MyDocuments);
                AddFolder("Pictures", Environment.SpecialFolder.MyPictures);
                return JsonSerializer.Serialize(list);
            }
            catch
            {
                return "[]";
            }
        }

        public static string ComputeFileSha256Hex(string path, bool restrictToUserProfile = false)
        {
            try
            {
                if (!IsPathSafeForRead(path, out string full, restrictToUserProfile)) return "";
                var info = new FileInfo(full);
                if (!info.Exists || info.Length > MaxChunkedFileBytes) return "";
                return ComputeStreamSha256Hex(full);
            }
            catch { return ""; }
        }

        private static string ComputeStreamSha256Hex(string filePath)
        {
            using var sha = System.Security.Cryptography.IncrementalHash.CreateHash(System.Security.Cryptography.HashAlgorithmName.SHA256);
            using var fs = new FileStream(filePath, FileMode.Open, FileAccess.Read, FileShare.Read, 1024 * 1024);
            byte[] buf = new byte[1024 * 1024];
            int read;
            while ((read = fs.Read(buf, 0, buf.Length)) > 0)
                sha.AppendData(buf, 0, read);
            return Convert.ToHexString(sha.GetHashAndReset()).ToLowerInvariant();
        }

        public static long GetPartialFileSize(string path, bool restrictToUserProfile = false)
        {
            try
            {
                if (!IsPathSafeForMutation(path, out string full, restrictToUserProfile)) return 0;
                string partPath = full + ".propc.part";
                if (_partFileLocks.TryGetValue(partPath, out var partLock))
                {
                    lock (partLock)
                    {
                        if (_openPartStreams.TryGetValue(partPath, out var cached))
                            return cached.Stream.Length;
                    }
                }
                var info = new FileInfo(partPath);
                return info.Exists ? info.Length : 0;
            }
            catch { return 0; }
        }

        public static string GetUniqueDestinationPath(string desiredPath)
        {
            try
            {
                string full = Path.GetFullPath(desiredPath);
                if (!File.Exists(full)) return full;
                string? dir = Path.GetDirectoryName(full);
                string stem = Path.GetFileNameWithoutExtension(full);
                string ext = Path.GetExtension(full);
                for (int i = 1; i < 10000; i++)
                {
                    string candidate = Path.Combine(dir ?? string.Empty, $"{stem} ({i}){ext}");
                    if (!File.Exists(candidate)) return candidate;
                }
                return full;
            }
            catch { return desiredPath; }
        }

        private static void CloseCachedPartStreamLocked(string partPath)
        {
            if (_openPartStreams.TryRemove(partPath, out var cached))
            {
                try { cached.Stream.Flush(); } catch { }
                try { cached.Stream.Dispose(); } catch { }
            }
        }

        public static bool CommitUploadedFileWithHash(string path, string expectedSha256Hex, bool restrictToUserProfile = false)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(expectedSha256Hex) || expectedSha256Hex.Length != 64)
                    return false;
                if (!IsPathSafeForMutation(path, out string fullPath, restrictToUserProfile)) return false;

                string partPath = fullPath + ".propc.part";
                object partLock = _partFileLocks.GetOrAdd(partPath, _ => new object());
                lock (partLock)
                {
                    CloseCachedPartStreamLocked(partPath);
                    if (!File.Exists(partPath)) return false;
                    string actual = ComputeStreamSha256Hex(partPath);
                    if (!string.Equals(actual, expectedSha256Hex.Trim(), StringComparison.OrdinalIgnoreCase))
                        return false;

                    string? dir = Path.GetDirectoryName(fullPath);
                    if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
                    File.Move(partPath, fullPath, overwrite: true);
                    _partFileLocks.TryRemove(partPath, out _);
                    return true;
                }
            }
            catch { return false; }
        }

        public static bool AbortPartialUpload(string path, bool restrictToUserProfile = false)
        {
            try
            {
                if (!IsPathSafeForMutation(path, out string fullPath, restrictToUserProfile)) return false;
                string partPath = fullPath + ".propc.part";
                if (_partFileLocks.TryRemove(partPath, out object? partLock) && partLock != null)
                {
                    lock (partLock)
                    {
                        CloseCachedPartStreamLocked(partPath);
                        if (File.Exists(partPath)) File.Delete(partPath);
                    }
                    return true;
                }
                CloseCachedPartStreamLocked(partPath);
                if (File.Exists(partPath)) File.Delete(partPath);
                return true;
            }
            catch { return false; }
        }

        public static int CleanupStalePartFiles(string directory, TimeSpan maxAge)
        {
            int removed = 0;
            try
            {
                if (string.IsNullOrWhiteSpace(directory) || !Directory.Exists(directory))
                    return 0;
                DateTime cutoff = DateTime.UtcNow - maxAge;
                foreach (string partFile in Directory.EnumerateFiles(directory, "*.propc.part", SearchOption.TopDirectoryOnly))
                {
                    try
                    {
                        if (File.GetLastWriteTimeUtc(partFile) < cutoff)
                        {
                            _partFileLocks.TryRemove(partFile, out _);
                            File.Delete(partFile);
                            removed++;
                        }
                    }
                    catch { }
                }
            }
            catch { }
            return removed;
        }

        public static string GetFileInfoJson(string path, bool restrictToUserProfile = false)
        {
            try
            {
                if (!IsPathSafeForRead(path, out string full, restrictToUserProfile)) return "{}";
                var info = new FileInfo(full);
                if (!info.Exists) return "{}";
                long partBytes = GetPartialFileSize(full, restrictToUserProfile);
                string sha = info.Length <= 64 * 1024 * 1024 ? ComputeStreamSha256Hex(full) : "";
                return JsonSerializer.Serialize(new
                {
                    name = info.Name,
                    path = info.FullName,
                    sizeBytes = info.Length,
                    partBytes,
                    sha256 = sha,
                    modified = info.LastWriteTime.ToString("yyyy-MM-dd HH:mm")
                });
            }
            catch { return "{}"; }
        }

        public static string ReadFileBase64(string path, bool restrictToUserProfile = false)
        {
            try
            {
                if (!IsPathSafeForRead(path, out string full, restrictToUserProfile)) return "";
                var info = new FileInfo(full);
                if (!info.Exists || info.Length > MaxSingleFileBytes) return "";
                return Convert.ToBase64String(File.ReadAllBytes(full));
            }
            catch { return ""; }
        }

        public static byte[] ReadFileChunkBytes(string path, long offset, int length, bool restrictToUserProfile = false)
        {
            try
            {
                if (offset < 0 || length <= 0 || length > MaxChunkSliceBytes) return Array.Empty<byte>();
                if (!IsPathSafeForRead(path, out string full, restrictToUserProfile)) return Array.Empty<byte>();
                var info = new FileInfo(full);
                if (!info.Exists || info.Length > MaxChunkedFileBytes || offset >= info.Length) return Array.Empty<byte>();

                int toRead = (int)Math.Min(length, info.Length - offset);
                byte[] buffer = new byte[toRead];
                using var fs = new FileStream(full, FileMode.Open, FileAccess.Read, FileShare.Read, 262144);
                fs.Seek(offset, SeekOrigin.Begin);
                int read = 0;
                while (read < toRead)
                {
                    int n = fs.Read(buffer, read, toRead - read);
                    if (n <= 0) break;
                    read += n;
                }
                return read == toRead ? buffer : buffer[..read];
            }
            catch { return Array.Empty<byte>(); }
        }

        public static string ReadFileChunkBase64(string path, long offset, int length, bool restrictToUserProfile = false)
        {
            byte[] raw = ReadFileChunkBytes(path, offset, length, restrictToUserProfile);
            return raw.Length == 0 ? "" : Convert.ToBase64String(raw);
        }

        public static bool WriteFileBase64(string path, string base64, bool restrictToUserProfile = false)
        {
            try
            {
                if (!IsPathSafeForMutation(path, out string fullPath, restrictToUserProfile)) return false;
                byte[] bytes = Convert.FromBase64String(base64);
                if (bytes.Length > MaxSingleFileBytes) return false;
                string? dir = Path.GetDirectoryName(fullPath);
                if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
                File.WriteAllBytes(fullPath, bytes);
                return true;
            }
            catch { return false; }
        }

        public static bool WriteFileChunkBytes(string path, long offset, ReadOnlySpan<byte> bytes, bool isFinal, bool restrictToUserProfile = false)
        {
            try
            {
                if (offset < 0 || offset > MaxChunkedFileBytes) return false;
                if (!IsPathSafeForMutation(path, out string fullPath, restrictToUserProfile)) return false;
                if (bytes.Length > MaxChunkSliceBytes || offset + bytes.Length > MaxChunkedFileBytes)
                    return false;

                string? dir = Path.GetDirectoryName(fullPath);
                if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);

                string partPath = fullPath + ".propc.part";
                object partLock = _partFileLocks.GetOrAdd(partPath, _ => new object());
                lock (partLock)
                {
                    if (offset == 0 && _openPartStreams.ContainsKey(partPath))
                        CloseCachedPartStreamLocked(partPath);

                    var cached = _openPartStreams.GetOrAdd(partPath, p =>
                    {
                        FileMode mode = (offset == 0 || !File.Exists(p)) ? FileMode.Create : FileMode.OpenOrCreate;
                        return new CachedPartStream
                        {
                            Stream = new FileStream(p, mode, FileAccess.Write, FileShare.Read, 262144),
                            LastUsedTickMs = Environment.TickCount64,
                        };
                    });

                    cached.Stream.Seek(offset, SeekOrigin.Begin);
                    cached.Stream.Write(bytes);
                    cached.LastUsedTickMs = Environment.TickCount64;

                    // Keep zero-byte chunk writes materialized cleanly and close when final.
                    if (bytes.Length == 0 || isFinal)
                        cached.Stream.Flush();

                    if (isFinal)
                    {
                        CloseCachedPartStreamLocked(partPath);
                        File.Move(partPath, fullPath, overwrite: true);
                        _partFileLocks.TryRemove(partPath, out _);
                    }
                }

                return true;
            }
            catch { return false; }
        }

        public static bool WriteFileChunkBase64(string path, long offset, string base64, bool isFinal, bool restrictToUserProfile = false)
        {
            try
            {
                if (offset < 0 || offset > MaxChunkedFileBytes) return false;
                byte[] bytes = Convert.FromBase64String(base64);
                return WriteFileChunkBytes(path, offset, bytes, isFinal, restrictToUserProfile);
            }
            catch { return false; }
        }

        public static string ListDirectory(string path, bool restrictToUserProfile = false)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(path))
                    path = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);

                if (!IsPathSafeForRead(path, out string safePath, restrictToUserProfile))
                    return "[]";

                var dir = new DirectoryInfo(safePath);
                if (!dir.Exists) return "[]";

                var items = dir.GetFileSystemInfos()
                    .Where(i => !i.Attributes.HasFlag(FileAttributes.System) && !IsInsideProtectedAppData(i.FullName))
                    .OrderByDescending(i => i is DirectoryInfo)
                    .ThenBy(i => i.Name, StringComparer.OrdinalIgnoreCase)
                    .Take(250)
                    .Select(i =>
                    {
                        bool isDir = i is DirectoryInfo;
                        long sizeBytes = 0;
                        if (!isDir)
                        {
                            try { sizeBytes = ((FileInfo)i).Length; } catch { }
                        }
                        return new
                        {
                            name = i.Name,
                            type = isDir ? "folder" : "file",
                            sizeBytes,
                            modified = i.LastWriteTime.ToString("yyyy-MM-dd HH:mm"),
                            path = i.FullName
                        };
                    });

                return JsonSerializer.Serialize(items);
            }
            catch
            {
                return "[]";
            }
        }

        public static bool CreateFolder(string path, bool restrictToUserProfile = false)
        {
            try
            {
                if (!IsPathSafeForMutation(path, out string fullPath, restrictToUserProfile)) return false;
                Directory.CreateDirectory(fullPath);
                return true;
            }
            catch { return false; }
        }

        /// <summary>
        /// Non-destructive soft delete: sends target file or folder to the Windows Recycle Bin.
        /// </summary>
        public static bool DeletePath(string path, bool restrictToUserProfile = false)
        {
            try
            {
                if (!IsPathSafeForMutation(path, out string fullPath, restrictToUserProfile)) return false;
                if (Directory.Exists(fullPath))
                {
                    Microsoft.VisualBasic.FileIO.FileSystem.DeleteDirectory(
                        fullPath,
                        Microsoft.VisualBasic.FileIO.UIOption.OnlyErrorDialogs,
                        Microsoft.VisualBasic.FileIO.RecycleOption.SendToRecycleBin);
                    return true;
                }
                if (File.Exists(fullPath))
                {
                    Microsoft.VisualBasic.FileIO.FileSystem.DeleteFile(
                        fullPath,
                        Microsoft.VisualBasic.FileIO.UIOption.OnlyErrorDialogs,
                        Microsoft.VisualBasic.FileIO.RecycleOption.SendToRecycleBin);
                    return true;
                }
                return false;
            }
            catch { return false; }
        }

        public static bool RenamePath(string oldPath, string newPath, bool restrictToUserProfile = false)
        {
            try
            {
                if (!IsPathSafeForMutation(oldPath, out string src, restrictToUserProfile) ||
                    !IsPathSafeForMutation(newPath, out string dst, restrictToUserProfile))
                    return false;
                if (Directory.Exists(src)) { Directory.Move(src, dst); return true; }
                if (File.Exists(src)) { File.Move(src, dst); return true; }
                return false;
            }
            catch { return false; }
        }

        // ── Process / App management ─────────────────────────────────────────
        public static bool EmptyRecycleBin()
        {
            try
            {
                // S_OK (0) or E_UNEXPECTED when bin already empty (0x8000FFFF)
                uint hr = SHEmptyRecycleBin(IntPtr.Zero, null, 0x00000001 | 0x00000002 | 0x00000004);
                return hr == 0 || hr == 0x8000FFFF;
            }
            catch { return false; }
        }

        public static void OpenTaskManager() { try { using var _ = Process.Start("taskmgr.exe"); } catch { } }
        public static void OpenCommandPrompt() { try { using var _ = Process.Start("cmd.exe"); } catch { } }
        public static void OpenPowerShell() { try { using var _ = Process.Start("powershell.exe"); } catch { } }

        public static string GetRunningAppsJson()
        {
            try
            {
                var all = Process.GetProcesses();
                var list = new List<(string Name, object Item)>();
                foreach (var p in all)
                {
                    try
                    {
                        if (p.MainWindowHandle != IntPtr.Zero && !string.IsNullOrWhiteSpace(p.MainWindowTitle))
                        {
                            string pName = p.ProcessName;
                            list.Add((pName, new
                            {
                                pid = p.Id,
                                name = pName,
                                title = p.MainWindowTitle,
                                memoryMb = Math.Round(p.WorkingSet64 / (1024.0 * 1024.0), 1),
                                responding = SafeResponding(p)
                            }));
                        }
                    }
                    catch { }
                    finally
                    {
                        p.Dispose();
                    }
                }
                var ordered = list
                    .OrderBy(x => x.Name, StringComparer.OrdinalIgnoreCase)
                    .Take(50)
                    .Select(x => x.Item)
                    .ToList();
                return JsonSerializer.Serialize(ordered);
            }
            catch { return "[]"; }
        }

        private static bool SafeResponding(Process p)
        {
            try { return p.Responding; } catch { return true; }
        }

        private static bool BringToForegroundPreservingState(IntPtr hwnd)
        {
            if (IsIconic(hwnd))
                ShowWindow(hwnd, SW_RESTORE);
            else
                ShowWindow(hwnd, SW_SHOW);

            IntPtr fg = GetForegroundWindow();
            uint fgThread = fg != IntPtr.Zero ? GetWindowThreadProcessId(fg, out _) : 0;
            uint curThread = GetCurrentThreadId();
            bool attached = false;
            try
            {
                if (fgThread != 0 && fgThread != curThread)
                    attached = AttachThreadInput(curThread, fgThread, true);
                BringWindowToTop(hwnd);
                return SetForegroundWindow(hwnd);
            }
            finally
            {
                if (attached)
                    AttachThreadInput(curThread, fgThread, false);
            }
        }

        public static bool FocusProcess(int pid)
        {
            try
            {
                using var p = Process.GetProcessById(pid);
                if (p.MainWindowHandle == IntPtr.Zero) return false;
                return BringToForegroundPreservingState(p.MainWindowHandle);
            }
            catch { return false; }
        }

        public static bool MinimizeProcess(int pid)
        {
            try
            {
                using var p = Process.GetProcessById(pid);
                if (p.MainWindowHandle == IntPtr.Zero) return false;
                return ShowWindow(p.MainWindowHandle, SW_MINIMIZE);
            }
            catch { return false; }
        }

        public static bool MaximizeProcess(int pid)
        {
            try
            {
                using var p = Process.GetProcessById(pid);
                if (p.MainWindowHandle == IntPtr.Zero) return false;
                IntPtr hwnd = p.MainWindowHandle;
                ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE);
                BringToForegroundPreservingState(hwnd);
                return true;
            }
            catch { return false; }
        }

        public static bool CloseProcess(int pid)
        {
            try
            {
                using var p = Process.GetProcessById(pid);
                return p.CloseMainWindow();
            }
            catch { return false; }
        }

        public static bool KillProcess(int pid)
        {
            try
            {
                if (pid <= 4 || pid == Environment.ProcessId) return false;
                using var p = Process.GetProcessById(pid);
                p.Kill();
                return true;
            }
            catch { return false; }
        }

        public static void KillUnresponsive()
        {
            foreach (var p in Process.GetProcesses())
            {
                try
                {
                    if (p.Id != Environment.ProcessId && !p.Responding && p.MainWindowHandle != IntPtr.Zero)
                        p.Kill();
                }
                catch { }
                finally
                {
                    p.Dispose();
                }
            }
        }

        private static readonly Dictionary<string, string> LaunchExecutableMap = new(StringComparer.OrdinalIgnoreCase)
        {
            ["chrome"] = "chrome.exe",
            ["notepad"] = "notepad.exe",
            ["calc"] = "calc.exe",
            ["calculator"] = "calc.exe",
            ["edge"] = "msedge.exe",
            ["explorer"] = "explorer.exe",
            ["paint"] = "mspaint.exe",
            ["firefox"] = "firefox.exe",
            ["terminal"] = "wt.exe",
            ["vscode"] = "code.exe",
            ["taskmgr"] = "taskmgr.exe",
            ["vlc"] = "vlc.exe",
        };

        public static string? ResolveLaunchExecutable(string? appName)
        {
            if (string.IsNullOrWhiteSpace(appName)) return null;
            return LaunchExecutableMap.TryGetValue(appName.Trim(), out var exe) ? exe : null;
        }

        public static bool LaunchApp(string appName)
        {
            string? exe = ResolveLaunchExecutable(appName);
            if (exe == null) return false;
            try
            {
                using var _ = Process.Start(new ProcessStartInfo(exe) { UseShellExecute = true });
                return true;
            }
            catch
            {
                if (string.Equals(exe, "vlc.exe", StringComparison.OrdinalIgnoreCase))
                {
                    foreach (string candidate in new[]
                    {
                        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "VideoLAN", "VLC", "vlc.exe"),
                        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), "VideoLAN", "VLC", "vlc.exe"),
                        "wmplayer.exe",
                    })
                    {
                        try
                        {
                            if (candidate.Contains('\\') && !File.Exists(candidate)) continue;
                            using var _ = Process.Start(new ProcessStartInfo(candidate) { UseShellExecute = true });
                            return true;
                        }
                        catch { }
                    }
                }
                return false;
            }
        }

        public static string TakeScreenshot(string? displayId = null)
        {
            try
            {
                string? target = string.IsNullOrWhiteSpace(displayId) ? null : displayId;
                Screen? chosen = null;
                if (!string.IsNullOrWhiteSpace(target))
                {
                    chosen = Screen.AllScreens.FirstOrDefault(s =>
                        string.Equals(s.DeviceName, target, StringComparison.OrdinalIgnoreCase));
                }
                var bounds = (chosen ?? Screen.PrimaryScreen)?.Bounds ?? new Rectangle(0, 0, 1920, 1080);
                using var bmp = new Bitmap(bounds.Width, bounds.Height);
                using var g = Graphics.FromImage(bmp);
                g.CopyFromScreen(bounds.Location, Point.Empty, bounds.Size);
                byte[] jpegBytes = EncodeJpegWithQuality(bmp, 80L);
                if (jpegBytes.Length > 9 * 1024 * 1024)
                    jpegBytes = EncodeJpegWithQuality(bmp, 50L);
                return Convert.ToBase64String(jpegBytes);
            }
            catch (Exception ex) { return $"ERROR:{ex.Message}"; }
        }

        private static byte[] EncodeJpegWithQuality(Bitmap bmp, long quality)
        {
            using var ms = new MemoryStream();
            var codec = System.Drawing.Imaging.ImageCodecInfo.GetImageEncoders()
                .FirstOrDefault(c => c.FormatID == System.Drawing.Imaging.ImageFormat.Jpeg.Guid);
            if (codec != null)
            {
                using var ep = new System.Drawing.Imaging.EncoderParameters(1);
                ep.Param[0] = new System.Drawing.Imaging.EncoderParameter(System.Drawing.Imaging.Encoder.Quality, quality);
                bmp.Save(ms, codec, ep);
            }
            else
            {
                bmp.Save(ms, System.Drawing.Imaging.ImageFormat.Jpeg);
            }
            return ms.ToArray();
        }

        public static bool SaveScreenshotToInbox()
        {
            try
            {
                string b64 = TakeScreenshot();
                if (string.IsNullOrWhiteSpace(b64) || b64.StartsWith("ERROR:", StringComparison.Ordinal))
                    return false;
                string inbox = ResolveReceiveInboxPath();
                string dest = GetUniqueDestinationPath(Path.Combine(inbox, $"Screenshot_{DateTime.Now:yyyyMMdd_HHmmss}.jpg"));
                File.WriteAllBytes(dest, Convert.FromBase64String(b64));
                return true;
            }
            catch { return false; }
        }

        // ── Network helpers ──────────────────────────────────────────────────
        public static bool FlushDns() => RunCmd("ipconfig", "/flushdns");

        public static void OpenCDrive() =>
            Process.Start(new ProcessStartInfo("explorer.exe", "C:\\") { UseShellExecute = true });

        // ── Helpers ──────────────────────────────────────────────────────────
        private static bool RunCmd(string exe, string args)
        {
            try
            {
                using var proc = Process.Start(new ProcessStartInfo(exe, args)
                {
                    CreateNoWindow = true,
                    UseShellExecute = false,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true
                });
                return proc != null && proc.WaitForExit(10_000) && proc.ExitCode == 0;
            }
            catch { return false; }
        }
    }

    public static class SystemInfoProvider
    {
        private static PerformanceCounter? _cpu;
        private static bool _cpuInitAttempted;
        private static bool _cpuPrimed;
        private static DateTime _lastGpuQueryUtc = DateTime.MinValue;
        private static double _cachedGpuLoad;

        private static float ReadCpuPercentSafe()
        {
            try
            {
                if (!_cpuInitAttempted)
                {
                    _cpuInitAttempted = true;
                    _cpu = new PerformanceCounter("Processor", "% Processor Time", "_Total");
                }
                if (_cpu == null) return 0f;
                float cpu = _cpu.NextValue();
                if (!_cpuPrimed)
                {
                    _cpuPrimed = true;
                    System.Threading.Thread.Sleep(50);
                    cpu = _cpu.NextValue();
                }
                return cpu;
            }
            catch
            {
                return 0f;
            }
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct MEMORYSTATUSEX
        {
            public uint dwLength;
            public uint dwMemoryLoad;
            public ulong ullTotalPhys;
            public ulong ullAvailPhys;
            public ulong ullTotalPageFile;
            public ulong ullAvailPageFile;
            public ulong ullTotalVirtual;
            public ulong ullAvailVirtual;
            public ulong ullAvailExtendedVirtual;
        }

        [DllImport("kernel32.dll")]
        private static extern bool GlobalMemoryStatusEx(ref MEMORYSTATUSEX lpBuffer);

        public static string GetInfoJson() => GetInfoJson(safeMode: false);

        public static string GetInfoJson(bool safeMode)
        {
            float cpu = ReadCpuPercentSafe();

            var mem = new MEMORYSTATUSEX { dwLength = (uint)Marshal.SizeOf(typeof(MEMORYSTATUSEX)) };
            GlobalMemoryStatusEx(ref mem);
            double ramTotal = mem.ullTotalPhys / (1024.0 * 1024 * 1024);
            double ramUsed = (mem.ullTotalPhys - mem.ullAvailPhys) / (1024.0 * 1024 * 1024);

            var drives = DriveInfo.GetDrives()
                .Where(d => d.IsReady && d.DriveType == DriveType.Fixed)
                .Select(d => new
                {
                    letter = d.Name.TrimEnd('\\'),
                    label = SafeVolumeLabel(d),
                    totalGb = Math.Round(d.TotalSize / 1073741824.0, 1),
                    freeGb = Math.Round(d.AvailableFreeSpace / 1073741824.0, 1)
                }).ToList();

            var ips = NetworkServer.GetLocalIps();
            var battery = GetBattery();
            double gpuLoad = GetGpuLoadCached();
            var media = MediaController.GetActiveMediaInfo();
            var cursor = MouseController.GetNormalizedCursorPosition();

            var info = new
            {
                cpu = Math.Round(cpu, 1),
                ramTotalGb = Math.Round(ramTotal, 1),
                ramUsedGb = Math.Round(ramUsed, 1),
                ramPercent = ramTotal > 0 ? Math.Round(ramUsed / ramTotal * 100, 1) : 0,
                drives,
                ips,
                hostname = Dns.GetHostName(),
                timestamp = DateTimeOffset.Now.ToUnixTimeMilliseconds(),
                batteryPercent = battery.percent,
                isCharging = battery.isCharging,
                hasBattery = battery.hasBattery,
                gpuPercent = Math.Round(gpuLoad, 1),
                brightness = SystemController.GetBrightness(),
                volumePercent = MediaController.GetVolumePercent(),
                isMuted = MediaController.GetMute(),
                nightLight = SystemController.IsNightLightOn(),
                powerMode = SystemController.GetActivePowerMode(),
                isMediaPlaying = media.IsPlaying,
                mediaTitle = media.Title,
                mediaArtist = media.Artist,
                cursorX = cursor.X,
                cursorY = cursor.Y,
                safeMode = safeMode,
                activeWindowTitle = SystemController.GetActiveWindowTitle(),
            };

            return JsonSerializer.Serialize(info);
        }

        private static string SafeVolumeLabel(DriveInfo d)
        {
            try
            {
                return string.IsNullOrWhiteSpace(d.VolumeLabel) ? "Local Disk" : d.VolumeLabel.Trim();
            }
            catch
            {
                return "Local Disk";
            }
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct SYSTEM_POWER_STATUS
        {
            public byte ACLineStatus;
            public byte BatteryFlag;
            public byte BatteryLifePercent;
            public byte SystemStatusFlag;
            public uint BatteryLifeTime;
            public uint BatteryFullLifeTime;
        }

        [DllImport("kernel32.dll")]
        private static extern bool GetSystemPowerStatus(ref SYSTEM_POWER_STATUS lpSystemPowerStatus);

        private static (int percent, bool isCharging, bool hasBattery) GetBattery()
        {
            var status = new SYSTEM_POWER_STATUS();
            if (!GetSystemPowerStatus(ref status)) return (0, false, false);
            bool hasBattery = (status.BatteryFlag & 128) == 0;
            int percent = status.BatteryLifePercent == 255 ? 0 : status.BatteryLifePercent;
            bool isCharging = status.ACLineStatus == 1;
            return (percent, isCharging, hasBattery);
        }

        private static int _gpuRefreshRunning;

        private static double GetGpuLoadCached()
        {
            if ((DateTime.UtcNow - _lastGpuQueryUtc).TotalSeconds >= 5 &&
                System.Threading.Interlocked.CompareExchange(ref _gpuRefreshRunning, 1, 0) == 0)
            {
                _lastGpuQueryUtc = DateTime.UtcNow;
                _ = System.Threading.Tasks.Task.Run(() =>
                {
                    try { _cachedGpuLoad = GetGpuLoad(); }
                    finally { System.Threading.Interlocked.Exchange(ref _gpuRefreshRunning, 0); }
                });
            }
            return _cachedGpuLoad;
        }

        private static double GetGpuLoad()
        {
            try
            {
                using var searcher = new System.Management.ManagementObjectSearcher(
                    "SELECT * FROM Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine");
                double maxUtil = 0;
                foreach (System.Management.ManagementObject obj in searcher.Get())
                {
                    var nameObj = obj["Name"];
                    if (nameObj == null) continue;
                    string name = nameObj.ToString() ?? "";
                    if (!name.Contains("engtype_3D", StringComparison.OrdinalIgnoreCase)) continue;
                    var utilObj = obj["UtilizationPercentage"];
                    if (utilObj != null && double.TryParse(utilObj.ToString(), out double util))
                        maxUtil = Math.Max(maxUtil, util);
                }
                return maxUtil;
            }
            catch { return 0; }
        }
    }

    public static class ClipboardController
    {
        public static bool TryGetText(out string text)
        {
            string result = "";
            bool ok = false;
            var thread = new System.Threading.Thread(() =>
            {
                for (int attempt = 0; attempt < 4; attempt++)
                {
                    try
                    {
                        result = Clipboard.GetText();
                        ok = true;
                        return;
                    }
                    catch (ExternalException)
                    {
                        System.Threading.Thread.Sleep(25);
                    }
                    catch
                    {
                        return;
                    }
                }
            });
            thread.SetApartmentState(System.Threading.ApartmentState.STA);
            thread.Start();
            if (!thread.Join(2000))
            {
                text = "";
                return false;
            }
            text = result;
            return ok;
        }

        public static string GetText() => TryGetText(out var text) ? text : "";

        public static bool SetText(string text)
        {
            bool ok = false;
            var thread = new System.Threading.Thread(() =>
            {
                for (int attempt = 0; attempt < 5; attempt++)
                {
                    try
                    {
                        if (string.IsNullOrEmpty(text))
                            Clipboard.Clear();
                        else
                            Clipboard.SetText(text);
                        ok = true;
                        return;
                    }
                    catch (ExternalException)
                    {
                        System.Threading.Thread.Sleep(25);
                    }
                    catch
                    {
                        return;
                    }
                }
            });
            thread.SetApartmentState(System.Threading.ApartmentState.STA);
            thread.Start();
            if (!thread.Join(2000)) return false;
            return ok;
        }
    }
}
