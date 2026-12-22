namespace ProPcRemote.Backend
{
    public sealed class Win32InputDriver : IInputDriver
    {
        public void MoveMouse(int dx, int dy) => MouseController.Move(dx, dy);
        public void LeftDown() => MouseController.LeftDown();
        public void LeftUp() => MouseController.LeftUp();
        public void LeftClick() => MouseController.LeftClick();
        public void RightClick() => MouseController.RightClick();
        public void DoubleClick() => MouseController.DoubleClick();
        public void MiddleClick() => MouseController.MiddleClick();
        public void ScrollMouse(int delta) => MouseController.Scroll(delta);

        public void TypeText(string text) => KeyboardController.TypeText(text);
        public bool SendChord(string mods, string key) => KeyboardController.SendChord(mods, key);
        public bool SendKeyByName(string keyName) => KeyboardController.SendKeyByName(keyName);
        public void Copy() => KeyboardController.Copy();
        public void Paste() => KeyboardController.Paste();
        public void Cut() => KeyboardController.Cut();
        public void Undo() => KeyboardController.Undo();
        public void Redo() => KeyboardController.Redo();
        public void SelectAll() => KeyboardController.SelectAll();
        public void Escape() => KeyboardController.Escape();
        public void Enter() => KeyboardController.Enter();
        public void Tab() => KeyboardController.Tab();
        public void Backspace() => KeyboardController.Backspace();
        public void Delete() => KeyboardController.Delete();
        public void Home() => KeyboardController.Home();
        public void End() => KeyboardController.End();
        public void PageUp() => KeyboardController.PageUp();
        public void PageDown() => KeyboardController.PageDown();
        public void PrintScreen() => KeyboardController.PrintScreen();
        public void ArrowUp() => KeyboardController.ArrowUp();
        public void ArrowDown() => KeyboardController.ArrowDown();
        public void ArrowLeft() => KeyboardController.ArrowLeft();
        public void ArrowRight() => KeyboardController.ArrowRight();
        public void AltF4() => KeyboardController.CloseWindow();
        public void TaskView() => KeyboardController.TaskView();
        public void AltTab() => KeyboardController.AltTab();
        public void ShowDesktop() => KeyboardController.ShowDesktop();
        public void OpenTaskManager() => KeyboardController.TaskManager();
    }

    public sealed class WindowsMediaControlService : IMediaControlService
    {
        public void SetVolume(int percent) => MediaController.SetVolumePercent(percent);
        public void SetMute(bool muted) => MediaController.SetMute(muted);
        public void VolumeUp() => MediaController.VolumeUp();
        public void VolumeDown() => MediaController.VolumeDown();
        public void VolumeMute() => MediaController.VolumeMute();
        public void PlayPause() => MediaController.PlayPause();
        public void NextTrack() => MediaController.NextTrack();
        public void PrevTrack() => MediaController.PrevTrack();
        public void Stop() => MediaController.Stop();
    }
}
