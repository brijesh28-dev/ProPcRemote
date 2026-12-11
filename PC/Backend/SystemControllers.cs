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
        public static volatile bool RestrictFilesToUserProfile = false;
        public static volatile string? CustomReceiveInbox = null;

        private const int MaxSingleFileBytes = 10 * 1024 * 1024;
        private const long MaxChunkedFileBytes = 512L * 1024 * 1024;
        private const int MaxChunkSliceBytes = 1024 * 1024;
        private static readonly ConcurrentDictionary<string, object> _partFileLocks =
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
        [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
        [DllImport("user32.dll")] private static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
        [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
        private static extern uint SHEmptyRecycleBin(IntPtr hwnd, string? pszRootPath, uint dwFlags);
        [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
        [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hWnd);
        [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        private static readonly IntPtr HWND_BROADCAST = new IntPtr(0xFFFF);
        private const uint WM_COMMAND = 0x0111;
        private const uint WM_SYSCOMMAND = 0x0112;
        private static readonly IntPtr MIN_ALL = new IntPtr(419);
        private static readonly IntPtr SC_MONITORPOWER = new IntPtr(0xF170);

        // ── Power/Session ────────────────────────────────────────────────────
        public static void Lock() => LockWorkStation();
        public static void Sleep() => SetSuspendState(false, true, false);
        public static void Shutdown() => ExitWindowsEx(0x00000001 | 0x00000010, 0);
        public static void Restart() => ExitWindowsEx(0x00000002 | 0x00000010, 0);

        // ── Window management ────────────────────────────────────────────────
        public static void MinimizeAll() =>
            PostMessage(HWND_BROADCAST, WM_COMMAND, MIN_ALL, IntPtr.Zero);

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

        // ── Display ──────────────────────────────────────────────────────────
        public static void TurnOffDisplay() =>
            SendMessage(HWND_BROADCAST, WM_SYSCOMMAND, SC_MONITORPOWER, new IntPtr(2));

        public static void BrightnessUp() => ChangeBrightness(+10);
        public static void BrightnessDown() => ChangeBrightness(-10);

        public static int GetBrightness()
        {
            try
            {
                using var searcher = new System.Management.ManagementObjectSearcher(
                    "root\\WMI", "SELECT * FROM WmiMonitorBrightness");
                foreach (System.Management.ManagementObject obj in searcher.Get())
                    return Convert.ToInt32(obj["CurrentBrightness"]);
            }
            catch { }
            return -1;
        }

        public static bool SetBrightness(int percent)
        {
            try
            {
                int clamped = Math.Clamp(percent, 0, 100);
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

        private static void ChangeBrightness(int delta)
        {
            int current = GetBrightness();
            if (current < 0) current = 100;
            SetBrightness(current + delta);
        }

        // ── Network toggles ──────────────────────────────────────────────────
        public static void ToggleWifi()
        {
            try
            {
                var wifi = NetworkInterface.GetAllNetworkInterfaces()
                    .FirstOrDefault(n => n.NetworkInterfaceType == NetworkInterfaceType.Wireless80211);
                if (wifi == null) return;
                string safeName = wifi.Name.Replace("\"", "");
                bool isUp = wifi.OperationalStatus == OperationalStatus.Up;
                RunCmd("netsh", $"interface set interface name=\"{safeName}\" admin={(isUp ? "disabled" : "enabled")}");
            }
            catch { }
        }

        public static void ToggleBluetooth()
        {
            try
            {
                RunCmd("powershell", "-NoProfile -Command \"$BT = [System.Runtime.InteropServices.Marshal]::GetTypeForCLSID([guid]'{0850302F-B4B4-4DDD-B5BE-1E2E57DDDBC3}'); if ($BT) { $bt = [System.Activator]::CreateInstance($BT); $bt.SwitchRadioState() }\"");
            }
            catch { }
        }

        public static bool IsNightLightOn()
        {
            try
            {
                const string key = @"SOFTWARE\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current\default$windows.data.bluelightreduction.bluelightreductionstate\windows.data.bluelightreduction.bluelightreductionstate";
                using var rk = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(key, writable: false);
                var data = (byte[]?)rk?.GetValue("Data");
                return data != null && data.Length >= 25 && data[23] == 0x15;
            }
            catch { return false; }
        }

        public static void ToggleNightLight()
        {
            try
            {
                const string key = @"SOFTWARE\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current\default$windows.data.bluelightreduction.bluelightreductionstate\windows.data.bluelightreduction.bluelightreductionstate";
                using var rk = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(key, writable: true);
                if (rk == null) return;
                var data = (byte[]?)rk.GetValue("Data");
                if (data == null || data.Length < 25) return;
                bool isOn = data[23] == 0x15;
                data[23] = isOn ? (byte)0x13 : (byte)0x15;
                rk.SetValue("Data", data);
            }
            catch { }
        }

        public static void SetPowerMode(string modeName)
        {
            var map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
            {
                ["Best Power Efficiency"] = "a1841308-3541-4fab-bc81-f71556f20b4a",
                ["Balanced"] = "381b4222-f694-41f0-9685-ff5bb260df2e",
                ["Best Performance"] = "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c",
                ["High Performance"] = "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c",
            };
            if (map.TryGetValue(modeName, out var guid))
                RunCmd("powercfg", $"/setactive {guid}");
        }

        // ── File Path Guards (Symlink + Secret-Dir + Profile Sandbox) ────────
        public static bool IsPathSafeForRead(string rawPath, out string fullPath) =>
            ValidatePath(rawPath, allowDriveRoot: true, isMutation: false, out fullPath);

        public static bool IsPathSafeForMutation(string rawPath, out string fullPath) =>
            ValidatePath(rawPath, allowDriveRoot: false, isMutation: true, out fullPath);

        private static bool ValidatePath(string rawPath, bool allowDriveRoot, bool isMutation, out string fullPath)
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

                if (RestrictFilesToUserProfile && !IsUnderDirectory(fullPath, Environment.GetFolderPath(Environment.SpecialFolder.UserProfile)))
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
            try
            {
                if (File.Exists(fullPath))
                {
                    var fi = new FileInfo(fullPath);
                    var target = fi.ResolveLinkTarget(returnFinalTarget: true);
                    if (target != null) return Path.GetFullPath(target.FullName);
                }
                else if (Directory.Exists(fullPath))
                {
                    var di = new DirectoryInfo(fullPath);
                    var target = di.ResolveLinkTarget(returnFinalTarget: true);
                    if (target != null) return Path.GetFullPath(target.FullName);
                }
                else
                {
                    string? cur = Path.GetDirectoryName(fullPath);
                    string tail = Path.GetFileName(fullPath);
                    while (!string.IsNullOrEmpty(cur))
                    {
                        if (Directory.Exists(cur))
                        {
                            var di = new DirectoryInfo(cur);
                            var target = di.ResolveLinkTarget(returnFinalTarget: true);
                            if (target != null)
                            {
                                string remainder = Path.GetRelativePath(cur, fullPath);
                                return Path.GetFullPath(Path.Combine(target.FullName, remainder));
                            }
                            break;
                        }
                        cur = Path.GetDirectoryName(cur);
                        _ = tail;
                    }
                }
            }
            catch { }
            return fullPath;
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
        public static bool OpenFile(string path, bool safeMode = false)
        {
            try
            {
                if (!IsPathSafeForRead(path, out string full)) return false;
                if (safeMode && DangerousOpenExtensions.Contains(Path.GetExtension(full)))
                    return false;
                if (File.Exists(full) || Directory.Exists(full))
                {
                    Process.Start(new ProcessStartInfo(full) { UseShellExecute = true });
                    return true;
                }
                return false;
            }
            catch { return false; }
        }

        public static string ResolveReceiveInboxPath()
        {
            string defaultInbox = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
                "Downloads",
                "ProPcRemote");
            string candidate = string.IsNullOrWhiteSpace(CustomReceiveInbox) ? defaultInbox : CustomReceiveInbox!;
            if (!IsPathSafeForMutation(candidate, out string safePath))
                safePath = defaultInbox;
            try { Directory.CreateDirectory(safePath); } catch { }
            return safePath;
        }

        public static string GetQuickFoldersJson()
        {
            try
            {
                var list = new List<object>
                {
                    new { name = "PC Inbox", path = ResolveReceiveInboxPath() },
                };
                void AddFolder(string label, Environment.SpecialFolder folder)
                {
                    string p = Environment.GetFolderPath(folder);
                    if (!string.IsNullOrEmpty(p) && Directory.Exists(p) && IsPathSafeForRead(p, out string safe))
                        list.Add(new { name = label, path = safe });
                }
                string downloads = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads");
                if (Directory.Exists(downloads) && IsPathSafeForRead(downloads, out string safeDl))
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

        public static string ComputeFileSha256Hex(string path)
        {
            try
            {
                if (!IsPathSafeForRead(path, out string full)) return "";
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

        public static long GetPartialFileSize(string path)
        {
            try
            {
                if (!IsPathSafeForMutation(path, out string full)) return 0;
                string partPath = full + ".propc.part";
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

        public static bool CommitUploadedFileWithHash(string path, string expectedSha256Hex)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(expectedSha256Hex) || expectedSha256Hex.Length != 64)
                    return false;
                if (!IsPathSafeForMutation(path, out string fullPath)) return false;

                string partPath = fullPath + ".propc.part";
                object partLock = _partFileLocks.GetOrAdd(partPath, _ => new object());
                lock (partLock)
                {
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

        public static string GetFileInfoJson(string path)
        {
            try
            {
                if (!IsPathSafeForRead(path, out string full)) return "{}";
                var info = new FileInfo(full);
                if (!info.Exists) return "{}";
                long partBytes = GetPartialFileSize(full);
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

        public static string ReadFileBase64(string path)
        {
            try
            {
                if (!IsPathSafeForRead(path, out string full)) return "";
                var info = new FileInfo(full);
                if (!info.Exists || info.Length > MaxSingleFileBytes) return "";
                return Convert.ToBase64String(File.ReadAllBytes(full));
            }
            catch { return ""; }
        }

        public static string ReadFileChunkBase64(string path, long offset, int length)
        {
            try
            {
                if (offset < 0 || length <= 0 || length > MaxChunkSliceBytes) return "";
                if (!IsPathSafeForRead(path, out string full)) return "";
                var info = new FileInfo(full);
                if (!info.Exists || info.Length > MaxChunkedFileBytes || offset >= info.Length) return "";

                int toRead = (int)Math.Min(length, info.Length - offset);
                byte[] buffer = new byte[toRead];
                using var fs = new FileStream(full, FileMode.Open, FileAccess.Read, FileShare.Read);
                fs.Seek(offset, SeekOrigin.Begin);
                int read = fs.Read(buffer, 0, toRead);
                return Convert.ToBase64String(buffer, 0, read);
            }
            catch { return ""; }
        }

        public static bool WriteFileBase64(string path, string base64)
        {
            try
            {
                if (!IsPathSafeForMutation(path, out string fullPath)) return false;
                byte[] bytes = Convert.FromBase64String(base64);
                if (bytes.Length > MaxSingleFileBytes) return false;
                string? dir = Path.GetDirectoryName(fullPath);
                if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
                File.WriteAllBytes(fullPath, bytes);
                return true;
            }
            catch { return false; }
        }

        public static bool WriteFileChunkBase64(string path, long offset, string base64, bool isFinal)
        {
            try
            {
                if (offset < 0 || offset > MaxChunkedFileBytes) return false;
                if (!IsPathSafeForMutation(path, out string fullPath)) return false;
                byte[] bytes = Convert.FromBase64String(base64);
                if (bytes.Length > MaxChunkSliceBytes || offset + bytes.Length > MaxChunkedFileBytes)
                    return false;

                string? dir = Path.GetDirectoryName(fullPath);
                if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);

                string partPath = fullPath + ".propc.part";
                object partLock = _partFileLocks.GetOrAdd(partPath, _ => new object());
                lock (partLock)
                {
                    FileMode mode = offset == 0 ? FileMode.Create : FileMode.OpenOrCreate;
                    using (var fs = new FileStream(partPath, mode, FileAccess.Write, FileShare.None, 262144))
                    {
                        fs.Seek(offset, SeekOrigin.Begin);
                        fs.Write(bytes, 0, bytes.Length);
                    }

                    if (isFinal)
                    {
                        File.Move(partPath, fullPath, overwrite: true);
                        _partFileLocks.TryRemove(partPath, out _);
                    }
                }

                return true;
            }
            catch { return false; }
        }

        public static string ListDirectory(string path)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(path))
                    path = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);

                if (!IsPathSafeForRead(path, out string safePath))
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

        public static bool CreateFolder(string path)
        {
            try
            {
                if (!IsPathSafeForMutation(path, out string fullPath)) return false;
                Directory.CreateDirectory(fullPath);
                return true;
            }
            catch { return false; }
        }

        /// <summary>
        /// Non-destructive soft delete: sends target file or folder to the Windows Recycle Bin.
        /// </summary>
        public static bool DeletePath(string path)
        {
            try
            {
                if (!IsPathSafeForMutation(path, out string fullPath)) return false;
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

        public static bool RenamePath(string oldPath, string newPath)
        {
            try
            {
                if (!IsPathSafeForMutation(oldPath, out string src) ||
                    !IsPathSafeForMutation(newPath, out string dst))
                    return false;
                if (Directory.Exists(src)) { Directory.Move(src, dst); return true; }
                if (File.Exists(src)) { File.Move(src, dst); return true; }
                return false;
            }
            catch { return false; }
        }

        // ── Process / App management ─────────────────────────────────────────
        public static void EmptyRecycleBin()
        {
            try
            {
                SHEmptyRecycleBin(IntPtr.Zero, null, 0x00000001 | 0x00000002 | 0x00000004);
            }
            catch { }
        }

        public static void OpenTaskManager() => Process.Start("taskmgr.exe");
        public static void OpenCommandPrompt() => Process.Start("cmd.exe");
        public static void OpenPowerShell() => Process.Start("powershell.exe");

        public static string GetRunningAppsJson()
        {
            try
            {
                var apps = Process.GetProcesses()
                    .Where(p =>
                    {
                        try { return p.MainWindowHandle != IntPtr.Zero && !string.IsNullOrWhiteSpace(p.MainWindowTitle); }
                        catch { return false; }
                    })
                    .OrderBy(p => p.ProcessName, StringComparer.OrdinalIgnoreCase)
                    .Take(50)
                    .Select(p => new
                    {
                        pid = p.Id,
                        name = p.ProcessName,
                        title = p.MainWindowTitle,
                        memoryMb = Math.Round(p.WorkingSet64 / (1024.0 * 1024.0), 1),
                        responding = SafeResponding(p)
                    })
                    .ToList();
                return JsonSerializer.Serialize(apps);
            }
            catch { return "[]"; }
        }

        private static bool SafeResponding(Process p)
        {
            try { return p.Responding; } catch { return true; }
        }

        public static bool FocusProcess(int pid)
        {
            try
            {
                using var p = Process.GetProcessById(pid);
                if (p.MainWindowHandle == IntPtr.Zero) return false;
                ShowWindow(p.MainWindowHandle, 9 /* SW_RESTORE */);
                return SetForegroundWindow(p.MainWindowHandle);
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
                try { if (p.Id != Environment.ProcessId && !p.Responding && p.MainWindowHandle != IntPtr.Zero) p.Kill(); } catch { }
            }
        }

        public static bool LaunchApp(string appName)
        {
            var map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
            {
                ["chrome"] = "chrome.exe",
                ["notepad"] = "notepad.exe",
                ["calculator"] = "calc.exe",
                ["edge"] = "msedge.exe",
                ["explorer"] = "explorer.exe",
                ["paint"] = "mspaint.exe",
                ["firefox"] = "firefox.exe",
                ["terminal"] = "wt.exe",
                ["vscode"] = "code.exe",
                ["taskmgr"] = "taskmgr.exe",
            };
            if (!map.TryGetValue(appName.Trim(), out var exe)) return false;
            try
            {
                Process.Start(new ProcessStartInfo(exe) { UseShellExecute = true });
                return true;
            }
            catch { return false; }
        }

        // ── Screenshot ───────────────────────────────────────────────────────
        public static string TakeScreenshot()
        {
            try
            {
                var bounds = Screen.PrimaryScreen?.Bounds ?? new Rectangle(0, 0, 1920, 1080);
                using var bmp = new Bitmap(bounds.Width, bounds.Height);
                using var g = Graphics.FromImage(bmp);
                g.CopyFromScreen(bounds.Location, Point.Empty, bounds.Size);
                using var ms = new MemoryStream();
                bmp.Save(ms, System.Drawing.Imaging.ImageFormat.Jpeg);
                return Convert.ToBase64String(ms.ToArray());
            }
            catch (Exception ex) { return $"ERROR:{ex.Message}"; }
        }

        // ── Network helpers ──────────────────────────────────────────────────
        public static void FlushDns() => RunCmd("ipconfig", "/flushdns");

        public static void OpenCDrive() =>
            Process.Start(new ProcessStartInfo("explorer.exe", "C:\\") { UseShellExecute = true });

        // ── Helpers ──────────────────────────────────────────────────────────
        private static void RunCmd(string exe, string args)
        {
            try
            {
                Process.Start(new ProcessStartInfo(exe, args)
                {
                    CreateNoWindow = true,
                    UseShellExecute = false,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true
                })?.WaitForExit(10_000);
            }
            catch { }
        }
    }

    public static class SystemInfoProvider
    {
        private static readonly PerformanceCounter _cpu =
            new PerformanceCounter("Processor", "% Processor Time", "_Total");
        private static bool _cpuPrimed;
        private static DateTime _lastGpuQueryUtc = DateTime.MinValue;
        private static double _cachedGpuLoad;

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

        public static string GetInfoJson()
        {
            float cpu = _cpu.NextValue();
            if (!_cpuPrimed)
            {
                _cpuPrimed = true;
                System.Threading.Thread.Sleep(50);
                cpu = _cpu.NextValue();
            }

            var mem = new MEMORYSTATUSEX { dwLength = (uint)Marshal.SizeOf(typeof(MEMORYSTATUSEX)) };
            GlobalMemoryStatusEx(ref mem);
            double ramTotal = mem.ullTotalPhys / (1024.0 * 1024 * 1024);
            double ramUsed = (mem.ullTotalPhys - mem.ullAvailPhys) / (1024.0 * 1024 * 1024);

            var drives = DriveInfo.GetDrives()
                .Where(d => d.IsReady && d.DriveType == DriveType.Fixed)
                .Select(d => new
                {
                    letter = d.Name.TrimEnd('\\'),
                    totalGb = Math.Round(d.TotalSize / 1073741824.0, 1),
                    freeGb = Math.Round(d.AvailableFreeSpace / 1073741824.0, 1)
                }).ToList();

            var ips = NetworkServer.GetLocalIps();
            var battery = GetBattery();
            double gpuLoad = GetGpuLoadCached();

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
                safeMode = CommandDispatcher.SafeModeEnabled,
                activeWindowTitle = SystemController.GetActiveWindowTitle(),
            };

            return JsonSerializer.Serialize(info);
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

        private static double GetGpuLoadCached()
        {
            if ((DateTime.UtcNow - _lastGpuQueryUtc).TotalSeconds < 4)
                return _cachedGpuLoad;
            _lastGpuQueryUtc = DateTime.UtcNow;
            _cachedGpuLoad = GetGpuLoad();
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
        public static string GetText()
        {
            string result = "";
            var thread = new System.Threading.Thread(() =>
            {
                try { result = Clipboard.GetText(); } catch { }
            });
            thread.SetApartmentState(System.Threading.ApartmentState.STA);
            thread.Start();
            thread.Join(2000);
            return result;
        }

        public static void SetText(string text)
        {
            if (string.IsNullOrEmpty(text)) return;
            var thread = new System.Threading.Thread(() =>
            {
                try { Clipboard.SetText(text); } catch { }
            });
            thread.SetApartmentState(System.Threading.ApartmentState.STA);
            thread.Start();
            thread.Join(2000);
        }
    }
}
