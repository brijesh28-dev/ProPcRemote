using System;

namespace ProPcRemote.Backend
{
    public interface IInputDriver
    {
        void MoveMouse(int dx, int dy);
        void LeftDown();
        void LeftUp();
        void LeftClick();
        void RightClick();
        void DoubleClick();
        void MiddleClick();
        void ScrollMouse(int delta);

        void TypeText(string text);
        bool SendChord(string mods, string key);
        bool SendKeyByName(string keyName);
        void Copy();
        void Paste();
        void Cut();
        void Undo();
        void Redo();
        void SelectAll();
        void Escape();
        void Enter();
        void Tab();
        void Backspace();
        void Delete();
        void Home();
        void End();
        void PageUp();
        void PageDown();
        void PrintScreen();
        void ArrowUp();
        void ArrowDown();
        void ArrowLeft();
        void ArrowRight();
        void AltF4();
        void TaskView();
        void AltTab();
        void ShowDesktop();
        void OpenTaskManager();
    }

    public interface IMediaControlService
    {
        void SetVolume(int percent);
        void SetMute(bool muted);
        void VolumeUp();
        void VolumeDown();
        void VolumeMute();
        void PlayPause();
        void NextTrack();
        void PrevTrack();
        void Stop();
    }

    public interface IProcessWindowService
    {
        string GetRunningAppsJson();
        bool FocusProcess(int pid);
        bool MinimizeProcess(int pid);
        bool MaximizeProcess(int pid);
        bool CloseProcess(int pid);
        bool KillProcess(int pid);
        void KillUnresponsive();
        bool LaunchApp(string name);
        void MinimizeAll();
        bool MinimizeForegroundWindow();
        bool MaximizeForegroundWindow();
        void OpenTaskManager();
        void OpenCommandPrompt();
        void OpenPowerShell();
    }

    public interface IPowerNetworkService
    {
        bool Lock();
        bool Sleep();
        bool Shutdown();
        bool Restart();
        bool ToggleWifi();
        bool ToggleBluetooth();
        bool ToggleNightLight();
        bool SetPowerMode(string modeName);
        bool FlushDns();
        void OpenCDrive();
        bool EmptyRecycleBin();
    }

    public interface IScreenDisplayService
    {
        string GetDisplaysJson();
        string GetProcessesJson();
        void SetActiveDisplay(string? displayId);
        bool SetBrightness(int percent);
        void BrightnessUp();
        void BrightnessDown();
        void TurnOffDisplay();
        string TakeScreenshot(string? displayId = null);
    }

    public interface IClipboardService
    {
        bool TryGetText(out string text);
        bool SetText(string text);
    }

    public interface ISystemInfoService
    {
        string GetInfoJson();
    }

    public interface IFileSandboxService
    {
        bool IsPathSafeForRead(string rawPath, out string fullPath);
        bool IsPathSafeForMutation(string rawPath, out string fullPath);
        string ResolveReceiveInboxPath();
        string GetQuickFoldersJson();
        string ListDirectory(string path);
        string GetFileInfoJson(string path);
        string ComputeFileSha256Hex(string path);
        long GetPartialFileSize(string path);
        string ReadFileBase64(string path);
        string ReadFileChunkBase64(string path, long offset, int length);
        byte[] ReadFileChunkBytes(string path, long offset, int length);
        bool WriteFileBase64(string path, string base64);
        bool WriteFileChunkBase64(string path, long offset, string base64, bool isFinal);
        bool WriteFileChunkBytes(string path, long offset, ReadOnlySpan<byte> bytes, bool isFinal);
        bool CommitUploadedFileWithHash(string path, string expectedSha256Hex);
        bool OpenFileWithReason(string path, bool safeMode, out string errorResponse);
        bool CreateFolder(string path);
        bool DeletePath(string path);
        bool RenamePath(string oldPath, string newPath);
        bool AbortPartialUpload(string path);
    }

    public sealed record BackendServices(
        IInputDriver Input,
        IMediaControlService Media,
        IProcessWindowService ProcessWindow,
        IPowerNetworkService PowerNetwork,
        IScreenDisplayService ScreenDisplay,
        IClipboardService Clipboard,
        ISystemInfoService SystemInfo,
        IFileSandboxService FileSandbox)
    {
        public static BackendServices CreateDefault(IRemotePolicyStore policyStore) => new(
            new Win32InputDriver(),
            new WindowsMediaControlService(),
            new WindowsProcessWindowService(),
            new WindowsPowerNetworkService(),
            new WindowsScreenDisplayService(policyStore),
            new WindowsClipboardService(),
            new WindowsSystemInfoService(policyStore),
            new WindowsFileSandboxService(policyStore));
    }
}
