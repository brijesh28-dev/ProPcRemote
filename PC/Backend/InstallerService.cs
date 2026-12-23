using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using Microsoft.Win32;

namespace ProPcRemote.Backend
{
    /// <summary>
    /// All non-UI installer logic: detection, file copy, registry, shortcuts, firewall, uninstall.
    /// </summary>
    internal static class InstallerService
    {
        // ─────────────────────────────────────────────────────────────────
        // Constants
        // ─────────────────────────────────────────────────────────────────

        public const string AppName        = "Pro PC Remote";
        public const string AppVersion     = "1.0.0";
        public const string ExeName        = "ProPcRemote.exe";
        public const string UninstallRegKey = @"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\ProPcRemote";
        public const string RunRegKey       = @"SOFTWARE\Microsoft\Windows\CurrentVersion\Run";
        public const string FirewallTcpRule = "ProPcRemote-TCP";
        public const string FirewallUdpRule = "ProPcRemote-UDP";
        public const int    TcpPort         = 45556;
        public const int    UdpPort         = 45555;

        // ─────────────────────────────────────────────────────────────────
        // Default install path
        // ─────────────────────────────────────────────────────────────────

        public static string DefaultInstallPath =>
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), AppName);

        // ─────────────────────────────────────────────────────────────────
        // Detection: is this exe running FROM its install directory?
        // ─────────────────────────────────────────────────────────────────

        public static bool IsRunningFromInstallDir()
        {
            string? installedPath = GetInstalledPath();
            if (installedPath == null) return false;

            string currentDir = AppContext.BaseDirectory.TrimEnd(Path.DirectorySeparatorChar);
            string installDir = installedPath.TrimEnd(Path.DirectorySeparatorChar);

            return string.Equals(currentDir, installDir, StringComparison.OrdinalIgnoreCase);
        }

        public static string? GetInstalledPath()
        {
            try
            {
                using var key = Registry.LocalMachine.OpenSubKey(UninstallRegKey);
                return key?.GetValue("InstallLocation") as string;
            }
            catch { return null; }
        }

        // ─────────────────────────────────────────────────────────────────
        // Install
        // ─────────────────────────────────────────────────────────────────

        public static void Install(
            string installPath,
            bool createDesktopShortcut,
            bool startWithWindows,
            Action<string> onStatus,
            Action<int>    onProgress)
        {
            // 1. Create install directory
            onStatus("Creating install directory…");
            Directory.CreateDirectory(installPath);
            onProgress(10);

            // 2. Copy all files from current directory to install directory
            onStatus("Copying files…");
            string sourceDir = AppContext.BaseDirectory;
            string[] files = Directory.GetFiles(sourceDir);
            int total = files.Length;
            int copied = 0;

            foreach (string srcFile in files)
            {
                string fileName = Path.GetFileName(srcFile);
                // Skip the .pdb file in release installs — not needed by users
                if (fileName.EndsWith(".pdb", StringComparison.OrdinalIgnoreCase)) { copied++; continue; }

                string destFile = Path.Combine(installPath, fileName);
                File.Copy(srcFile, destFile, overwrite: true);
                copied++;
                onProgress(10 + (int)(copied / (double)total * 40));
            }
            onProgress(50);

            // 3. Write uninstall registry entry (HKLM requires admin)
            onStatus("Registering application…");
            WriteUninstallEntry(installPath);
            onProgress(60);

            // 4. Create Start Menu shortcut
            onStatus("Creating shortcuts…");
            string exePath = Path.Combine(installPath, ExeName);
            CreateStartMenuShortcut(exePath);
            if (createDesktopShortcut)
                CreateDesktopShortcut(exePath);
            onProgress(70);

            // 5. Firewall rules (requires admin — which we have at install time)
            onStatus("Configuring firewall…");
            AddFirewallRule(FirewallTcpRule, "TCP", TcpPort);
            AddFirewallRule(FirewallUdpRule, "UDP", UdpPort);
            onProgress(85);

            // 6. Optional: start with Windows
            if (startWithWindows)
            {
                onStatus("Configuring startup…");
                SetStartWithWindows(exePath, enable: true);
            }
            onProgress(95);

            onStatus("Done!");
            onProgress(100);
        }

        // ─────────────────────────────────────────────────────────────────
        // Uninstall
        // ─────────────────────────────────────────────────────────────────

        public static string? GetInnoUninstallerPath()
        {
            string localUnins = Path.Combine(AppContext.BaseDirectory, "unins000.exe");
            if (File.Exists(localUnins)) return localUnins;

            const string innoSubKey = @"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{8F3A2B7C-E4D1-4F9A-B2C6-1A3D5E7F9B2E}_is1";
            foreach (var view in new[] { RegistryView.Registry64, RegistryView.Registry32 })
            {
                try
                {
                    using var hklm = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, view);
                    using var key = hklm.OpenSubKey(innoSubKey);
                    string? loc = key?.GetValue("InstallLocation") as string;
                    if (!string.IsNullOrWhiteSpace(loc))
                    {
                        string candidate = Path.Combine(loc.TrimEnd(Path.DirectorySeparatorChar), "unins000.exe");
                        if (File.Exists(candidate)) return candidate;
                    }
                }
                catch { }
            }
            return null;
        }

        public static void Uninstall(Action<string> onStatus)
        {
            string? installPath = GetInstalledPath();
            if (string.IsNullOrWhiteSpace(installPath))
                installPath = AppContext.BaseDirectory.TrimEnd(Path.DirectorySeparatorChar);

            // Remove firewall rules
            onStatus("Removing firewall rules…");
            RemoveFirewallRule(FirewallTcpRule);
            RemoveFirewallRule(FirewallUdpRule);

            // Remove Start Menu shortcut
            onStatus("Removing shortcuts…");
            RemoveStartMenuShortcut();
            RemoveDesktopShortcut();

            // Remove startup entry (both current and legacy value names)
            onStatus("Removing startup entry…");
            SetStartWithWindows(null, enable: false);

            // Remove uninstall registry entries (both 64-bit and 32-bit views)
            onStatus("Removing registry entries…");
            foreach (var view in new[] { RegistryView.Registry64, RegistryView.Registry32 })
            {
                try
                {
                    using var hklm = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, view);
                    hklm.DeleteSubKey(UninstallRegKey, throwOnMissingSubKey: false);
                }
                catch { }
            }

            // Stop any other running ProPcRemote instances before removing files
            onStatus("Stopping running instances…");
            StopOtherInstances();

            // Schedule self-delete via batch script (can't delete running exe directly)
            if (IsSafeInstallDir(installPath))
            {
                onStatus("Scheduling file removal…");
                ScheduleSelfDelete(installPath);
            }
        }

        // ─────────────────────────────────────────────────────────────────
        // Registry helpers
        // ─────────────────────────────────────────────────────────────────

        private static void WriteUninstallEntry(string installPath)
        {
            string exePath = Path.Combine(installPath, ExeName);

            using var key = Registry.LocalMachine.CreateSubKey(UninstallRegKey, writable: true);
            if (key == null) return;

            key.SetValue("DisplayName",          AppName);
            key.SetValue("DisplayVersion",        AppVersion);
            key.SetValue("Publisher",             "ProPcRemote");
            key.SetValue("InstallLocation",       installPath);
            key.SetValue("UninstallString",       $"\"{exePath}\" --uninstall");
            key.SetValue("QuietUninstallString",  $"\"{exePath}\" --uninstall --silent");
            key.SetValue("DisplayIcon",           exePath);
            key.SetValue("NoModify",              1, RegistryValueKind.DWord);
            key.SetValue("NoRepair",              1, RegistryValueKind.DWord);
            key.SetValue("EstimatedSize",         180000, RegistryValueKind.DWord); // ~180 MB in KB
        }

        public static void SetStartWithWindows(string? exePath, bool enable)
        {
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(RunRegKey, writable: true);
                if (key == null) return;

                if (enable && exePath != null)
                {
                    key.SetValue("ProPcRemote", $"\"{exePath}\" --minimized");
                    key.DeleteValue("Pro PC Remote", throwOnMissingValue: false);
                }
                else
                {
                    key.DeleteValue("ProPcRemote", throwOnMissingValue: false);
                    key.DeleteValue("Pro PC Remote", throwOnMissingValue: false);
                }
            }
            catch { }
        }

        public static bool IsStartWithWindowsEnabled()
        {
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(RunRegKey);
                return key?.GetValue("ProPcRemote") != null || key?.GetValue("Pro PC Remote") != null;
            }
            catch { return false; }
        }

        public static bool IsStartMinimizedEnabled()
        {
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(RunRegKey);
                string? val = (key?.GetValue("ProPcRemote") as string)
                           ?? (key?.GetValue("Pro PC Remote") as string);
                return val?.Contains("--minimized", StringComparison.OrdinalIgnoreCase) == true;
            }
            catch { return false; }
        }

        // ─────────────────────────────────────────────────────────────────
        // Shortcut helpers (WScript.Shell COM)
        // ─────────────────────────────────────────────────────────────────

        private static void CreateStartMenuShortcut(string exePath)
        {
            string startMenu = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.CommonStartMenu),
                "Programs", AppName);
            Directory.CreateDirectory(startMenu);
            CreateShortcut(Path.Combine(startMenu, $"{AppName}.lnk"), exePath);
        }

        private static void CreateDesktopShortcut(string exePath)
        {
            string desktop = Environment.GetFolderPath(Environment.SpecialFolder.CommonDesktopDirectory);
            CreateShortcut(Path.Combine(desktop, $"{AppName}.lnk"), exePath);
        }

        private static void RemoveStartMenuShortcut()
        {
            string startMenu = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.CommonStartMenu),
                "Programs", AppName);
            try { Directory.Delete(startMenu, recursive: true); } catch { }
        }

        private static void RemoveDesktopShortcut()
        {
            string desktop = Environment.GetFolderPath(Environment.SpecialFolder.CommonDesktopDirectory);
            string lnk = Path.Combine(desktop, $"{AppName}.lnk");
            try { File.Delete(lnk); } catch { }
        }

        private static void CreateShortcut(string lnkPath, string targetPath)
        {
            try
            {
                // Use WScript.Shell COM object — available on all Windows versions
                Type? shellType = Type.GetTypeFromProgID("WScript.Shell");
                if (shellType == null) return;

                dynamic shell = Activator.CreateInstance(shellType)!;
                dynamic shortcut = shell.CreateShortcut(lnkPath);
                shortcut.TargetPath        = targetPath;
                shortcut.WorkingDirectory  = Path.GetDirectoryName(targetPath) ?? "";
                shortcut.Description       = $"{AppName} — PC companion app";
                shortcut.WindowStyle       = 7; // minimized (starts in tray)
                shortcut.Save();
            }
            catch { /* shortcut creation failure is non-fatal */ }
        }

        // ─────────────────────────────────────────────────────────────────
        // Firewall helpers
        // ─────────────────────────────────────────────────────────────────

        private static void AddFirewallRule(string ruleName, string protocol, int port)
        {
            // Delete existing rule first (idempotent)
            RunNetsh($"advfirewall firewall delete rule name=\"{ruleName}\"");

            RunNetsh($"advfirewall firewall add rule " +
                     $"name=\"{ruleName}\" " +
                     $"dir=in action=allow protocol={protocol} localport={port}");
        }

        private static void RemoveFirewallRule(string ruleName)
        {
            RunNetsh($"advfirewall firewall delete rule name=\"{ruleName}\"");
        }

        private static void RunNetsh(string args)
        {
            try
            {
                var psi = new ProcessStartInfo("netsh", args)
                {
                    CreateNoWindow         = true,
                    UseShellExecute        = false,
                    RedirectStandardOutput = true,
                    RedirectStandardError  = true,
                };
                using var p = Process.Start(psi);
                p?.WaitForExit(10_000);
            }
            catch { }
        }

        // ─────────────────────────────────────────────────────────────────
        // Launch installed exe and exit current process
        // ─────────────────────────────────────────────────────────────────

        public static void LaunchInstalledAndExit(string installPath)
        {
            string exePath = Path.Combine(installPath, ExeName);
            Process.Start(new ProcessStartInfo(exePath)
            {
                UseShellExecute = true,
            });
            // Give it a moment to start
            System.Threading.Thread.Sleep(500);
            Environment.Exit(0);
        }

        // ─────────────────────────────────────────────────────────────────
        // Self-delete on uninstall
        // ─────────────────────────────────────────────────────────────────

        internal static bool IsSafeInstallDir(string? path)
        {
            if (string.IsNullOrWhiteSpace(path)) return false;
            try
            {
                string trimmed = Path.GetFullPath(path).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
                string? root = Path.GetPathRoot(trimmed)?.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
                if (string.Equals(trimmed, root, StringComparison.OrdinalIgnoreCase))
                    return false;

                string folderName = Path.GetFileName(trimmed);
                return string.Equals(folderName, AppName, StringComparison.OrdinalIgnoreCase)
                    || string.Equals(folderName, "ProPcRemote", StringComparison.OrdinalIgnoreCase);
            }
            catch
            {
                return false;
            }
        }

        internal static string BuildSelfDeleteScript(int pid, string installPath)
        {
            string cleanPath = installPath.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            return
                "@echo off\r\n" +
                ":wait\r\n" +
                $"tasklist /FI \"PID eq {pid}\" 2>NUL | find /I \"{pid}\" >NUL\r\n" +
                "if not ERRORLEVEL 1 (\r\n" +
                "  ping -n 2 127.0.0.1 >NUL\r\n" +
                "  goto wait\r\n" +
                ")\r\n" +
                $"taskkill /F /T /IM {ExeName} >NUL 2>&1\r\n" +
                "set tries=0\r\n" +
                ":retry\r\n" +
                $"if not exist \"{cleanPath}\" goto done\r\n" +
                $"rd /s /q \"{cleanPath}\" >NUL 2>&1\r\n" +
                $"if not exist \"{cleanPath}\" goto done\r\n" +
                "set /a tries+=1\r\n" +
                "if %tries% GEQ 15 goto done\r\n" +
                "ping -n 2 127.0.0.1 >NUL\r\n" +
                "goto retry\r\n" +
                ":done\r\n" +
                "del \"%~f0\"\r\n";
        }

        private static void StopOtherInstances()
        {
            int selfPid = Process.GetCurrentProcess().Id;
            string procName = Path.GetFileNameWithoutExtension(ExeName);
            foreach (var proc in Process.GetProcessesByName(procName))
            {
                try
                {
                    if (proc.Id == selfPid) continue;
                    proc.Kill(entireProcessTree: true);
                    proc.WaitForExit(3000);
                }
                catch { }
                finally
                {
                    proc.Dispose();
                }
            }
        }

        private static void ScheduleSelfDelete(string installPath)
        {
            // Write a batch file to temp, run it after this process exits
            string bat = Path.Combine(Path.GetTempPath(), "ProPcRemote_uninstall.bat");
            int pid = Process.GetCurrentProcess().Id;
            string script = BuildSelfDeleteScript(pid, installPath);

            File.WriteAllText(bat, script);

            Process.Start(new ProcessStartInfo("cmd.exe", $"/C \"{bat}\"")
            {
                CreateNoWindow  = true,
                UseShellExecute = false,
            });
        }

        // ─────────────────────────────────────────────────────────────────
        // Re-launch with admin elevation
        // ─────────────────────────────────────────────────────────────────

        /// <summary>
        /// Re-launches current exe with the given args as Administrator.
        /// Returns true if the elevation was initiated successfully.
        /// </summary>
        public static bool RelaunchAsAdmin(string args)
        {
            try
            {
                string? exe = Process.GetCurrentProcess().MainModule?.FileName;
                if (exe == null) return false;

                var psi = new ProcessStartInfo(exe, args)
                {
                    Verb            = "runas",
                    UseShellExecute = true,
                };
                Process.Start(psi);
                return true;
            }
            catch (System.ComponentModel.Win32Exception)
            {
                // User cancelled UAC
                return false;
            }
        }
    }
}
