using System;
using System.Diagnostics;
using System.Linq;
using System.Text.Json;
using System.Windows.Forms;

namespace ProPcRemote.Backend
{
    public sealed class WindowsClipboardService : IClipboardService
    {
        public bool TryGetText(out string text) => ClipboardController.TryGetText(out text);
        public bool SetText(string text) => ClipboardController.SetText(text);
    }

    public sealed class WindowsProcessWindowService : IProcessWindowService
    {
        public string GetRunningAppsJson() => SystemController.GetRunningAppsJson();
        public bool FocusProcess(int pid) => SystemController.FocusProcess(pid);
        public bool MinimizeProcess(int pid) => SystemController.MinimizeProcess(pid);
        public bool MaximizeProcess(int pid) => SystemController.MaximizeProcess(pid);
        public bool CloseProcess(int pid) => SystemController.CloseProcess(pid);
        public bool KillProcess(int pid) => SystemController.KillProcess(pid);
        public void KillUnresponsive() => SystemController.KillUnresponsive();
        public bool LaunchApp(string name) => SystemController.LaunchApp(name);
        public void MinimizeAll() => SystemController.MinimizeAll();
        public bool MinimizeForegroundWindow() => SystemController.MinimizeForegroundWindow();
        public bool MaximizeForegroundWindow() => SystemController.MaximizeForegroundWindow();
        public void OpenTaskManager() => SystemController.OpenTaskManager();
        public void OpenCommandPrompt() => SystemController.OpenCommandPrompt();
        public void OpenPowerShell() => SystemController.OpenPowerShell();
    }

    public sealed class WindowsPowerNetworkService : IPowerNetworkService
    {
        public bool Lock() => SystemController.Lock();
        public bool Sleep() => SystemController.Sleep();
        public bool Shutdown() => SystemController.Shutdown();
        public bool Restart() => SystemController.Restart();
        public bool ToggleWifi() => SystemController.ToggleWifi();
        public bool ToggleBluetooth() => SystemController.ToggleBluetooth();
        public bool ToggleNightLight() => SystemController.ToggleNightLight();
        public bool SetPowerMode(string modeName) => SystemController.SetPowerMode(modeName);
        public bool FlushDns() => SystemController.FlushDns();
        public void OpenCDrive() => SystemController.OpenCDrive();
        public bool EmptyRecycleBin() => SystemController.EmptyRecycleBin();
    }

    public sealed class WindowsScreenDisplayService : IScreenDisplayService
    {
        private readonly IRemotePolicyStore _policy;

        public WindowsScreenDisplayService(IRemotePolicyStore policy)
        {
            _policy = policy;
        }

        public string GetDisplaysJson()
        {
            try
            {
                var screens = Screen.AllScreens;
                if (screens.Length == 0)
                {
                    return JsonSerializer.Serialize(new[]
                    {
                        new { id = "Primary", name = "Primary · 1920×1080", primary = true, width = 1920, height = 1080 }
                    });
                }
                var list = screens.Select((s, idx) => new
                {
                    id = s.DeviceName,
                    name = s.Primary
                        ? $"Primary · {s.Bounds.Width}×{s.Bounds.Height}"
                        : $"Display {idx + 1} · {s.Bounds.Width}×{s.Bounds.Height}",
                    primary = s.Primary,
                    width = s.Bounds.Width,
                    height = s.Bounds.Height,
                }).ToList();
                return JsonSerializer.Serialize(list);
            }
            catch
            {
                return "[{\"id\":\"Primary\",\"name\":\"Primary\",\"primary\":true,\"width\":1920,\"height\":1080}]";
            }
        }

        public string GetProcessesJson()
        {
            try
            {
                var procs = Process.GetProcesses()
                    .Where(p => p.Id > 4)
                    .Select(p =>
                    {
                        try
                        {
                            bool responding;
                            try { responding = p.Responding; } catch { responding = true; }
                            return new
                            {
                                pid = p.Id,
                                name = p.ProcessName,
                                title = string.IsNullOrWhiteSpace(p.MainWindowTitle) ? p.ProcessName : p.MainWindowTitle,
                                memoryMb = Math.Round(p.WorkingSet64 / (1024.0 * 1024.0), 1),
                                responding,
                            };
                        }
                        catch
                        {
                            return null;
                        }
                        finally
                        {
                            p.Dispose();
                        }
                    })
                    .Where(x => x != null)
                    .OrderBy(x => x!.responding)
                    .ThenByDescending(x => x!.memoryMb)
                    .Take(60)
                    .ToList();
                return JsonSerializer.Serialize(procs);
            }
            catch { return "[]"; }
        }

        public void SetActiveDisplay(string? displayId)
        {
            string? cleaned = string.IsNullOrWhiteSpace(displayId) ? null : displayId.Trim();
            _policy.Update(p => p with { ActiveTargetDisplay = cleaned });
        }

        public bool SetBrightness(int percent) => SystemController.SetBrightness(percent);
        public void BrightnessUp() => SystemController.BrightnessUp();
        public void BrightnessDown() => SystemController.BrightnessDown();
        public void TurnOffDisplay() => SystemController.TurnOffDisplay();

        public string TakeScreenshot(string? displayId = null) =>
            SystemController.TakeScreenshot(displayId ?? _policy.Current.ActiveTargetDisplay);
    }

    public sealed class WindowsSystemInfoService : ISystemInfoService
    {
        private readonly IRemotePolicyStore _policy;

        public WindowsSystemInfoService(IRemotePolicyStore policy)
        {
            _policy = policy;
        }

        public string GetInfoJson() => SystemInfoProvider.GetInfoJson(_policy.Current.SafeModeEnabled);
    }

    public sealed class WindowsFileSandboxService : IFileSandboxService
    {
        private readonly IRemotePolicyStore _policy;

        public WindowsFileSandboxService(IRemotePolicyStore policy)
        {
            _policy = policy;
        }

        public bool IsPathSafeForRead(string rawPath, out string fullPath) =>
            SystemController.IsPathSafeForRead(rawPath, out fullPath, _policy.Current.RestrictFilesToUserProfile);

        public bool IsPathSafeForMutation(string rawPath, out string fullPath) =>
            SystemController.IsPathSafeForMutation(rawPath, out fullPath, _policy.Current.RestrictFilesToUserProfile);

        public string ResolveReceiveInboxPath()
        {
            var snap = _policy.Current;
            return SystemController.ResolveReceiveInboxPath(snap.CustomReceiveInbox, snap.RestrictFilesToUserProfile);
        }

        public string GetQuickFoldersJson()
        {
            var snap = _policy.Current;
            return SystemController.GetQuickFoldersJson(snap.CustomReceiveInbox, snap.RestrictFilesToUserProfile);
        }

        public string ListDirectory(string path) =>
            SystemController.ListDirectory(path, _policy.Current.RestrictFilesToUserProfile);

        public string GetFileInfoJson(string path) =>
            SystemController.GetFileInfoJson(path, _policy.Current.RestrictFilesToUserProfile);

        public string ComputeFileSha256Hex(string path) =>
            SystemController.ComputeFileSha256Hex(path, _policy.Current.RestrictFilesToUserProfile);

        public long GetPartialFileSize(string path) =>
            SystemController.GetPartialFileSize(path, _policy.Current.RestrictFilesToUserProfile);

        public string ReadFileBase64(string path) =>
            SystemController.ReadFileBase64(path, _policy.Current.RestrictFilesToUserProfile);

        public string ReadFileChunkBase64(string path, long offset, int length) =>
            SystemController.ReadFileChunkBase64(path, offset, length, _policy.Current.RestrictFilesToUserProfile);

        public byte[] ReadFileChunkBytes(string path, long offset, int length) =>
            SystemController.ReadFileChunkBytes(path, offset, length, _policy.Current.RestrictFilesToUserProfile);

        public bool WriteFileBase64(string path, string base64) =>
            SystemController.WriteFileBase64(path, base64, _policy.Current.RestrictFilesToUserProfile);

        public bool WriteFileChunkBase64(string path, long offset, string base64, bool isFinal) =>
            SystemController.WriteFileChunkBase64(path, offset, base64, isFinal, _policy.Current.RestrictFilesToUserProfile);

        public bool WriteFileChunkBytes(string path, long offset, ReadOnlySpan<byte> bytes, bool isFinal) =>
            SystemController.WriteFileChunkBytes(path, offset, bytes, isFinal, _policy.Current.RestrictFilesToUserProfile);

        public bool CommitUploadedFileWithHash(string path, string expectedSha256Hex) =>
            SystemController.CommitUploadedFileWithHash(path, expectedSha256Hex, _policy.Current.RestrictFilesToUserProfile);

        public bool OpenFileWithReason(string path, bool safeMode, out string errorResponse) =>
            SystemController.OpenFileWithReason(path, safeMode, out errorResponse, _policy.Current.RestrictFilesToUserProfile);

        public bool CreateFolder(string path) =>
            SystemController.CreateFolder(path, _policy.Current.RestrictFilesToUserProfile);

        public bool DeletePath(string path) =>
            SystemController.DeletePath(path, _policy.Current.RestrictFilesToUserProfile);

        public bool RenamePath(string oldPath, string newPath) =>
            SystemController.RenamePath(oldPath, newPath, _policy.Current.RestrictFilesToUserProfile);

        public bool AbortPartialUpload(string path) =>
            SystemController.AbortPartialUpload(path, _policy.Current.RestrictFilesToUserProfile);
    }
}
