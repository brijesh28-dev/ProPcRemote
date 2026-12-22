using System;
using System.IO;

namespace ProPcRemote.Backend
{
    internal sealed class SystemControlHandler
    {
        private readonly IRemotePolicyStore _policy;
        private readonly BackendServices _services;
        private readonly Action<string>? _log;

        public SystemControlHandler(IRemotePolicyStore policy, BackendServices services, Action<string>? log)
        {
            _policy = policy;
            _services = services;
            _log = log;
        }

        public string HandleGet(string line)
        {
            var query = line.Substring(4).ToUpperInvariant();
            return query switch
            {
                "SYSINFO" => "RSP:SYSINFO:" + _services.SystemInfo.GetInfoJson(),
                "CLIPBOARD" => _services.Clipboard.TryGetText(out var clipText)
                    ? "RSP:CLIPBOARD:" + clipText
                    : "RSP:ERROR:CLIPBOARD_FAILED",
                "SCREENSHOT" => "RSP:SCREENSHOT:" + _services.ScreenDisplay.TakeScreenshot(),
                "APPS" => "RSP:APPS:" + _services.ProcessWindow.GetRunningAppsJson(),
                "PROCESSES" => "RSP:PROCESSES:" + _services.ScreenDisplay.GetProcessesJson(),
                "DISPLAYS" => "RSP:DISPLAYS:" + _services.ScreenDisplay.GetDisplaysJson(),
                _ => "RSP:UNKNOWN"
            };
        }

        public string HandleSet(string line)
        {
            if (line.StartsWith("SET:CLIPBOARD:", StringComparison.Ordinal))
            {
                return _services.Clipboard.SetText(line.Substring(14))
                    ? "RSP:OK"
                    : "RSP:ERROR:CLIPBOARD_FAILED";
            }
            if (line.StartsWith("SET:VOLUME:", StringComparison.Ordinal) &&
                int.TryParse(line.AsSpan(11), out int volPct))
            {
                _services.Media.SetVolume(volPct);
                return "RSP:OK";
            }
            if (line.StartsWith("SET:MUTE:", StringComparison.Ordinal))
            {
                bool mute = line.Substring(9).Trim() == "1";
                _services.Media.SetMute(mute);
                return "RSP:OK";
            }
            if (line.StartsWith("SET:BRIGHTNESS:", StringComparison.Ordinal) &&
                int.TryParse(line.AsSpan(15), out int brPct))
            {
                return _services.ScreenDisplay.SetBrightness(brPct)
                    ? "RSP:OK"
                    : "RSP:ERROR:BRIGHTNESS_UNSUPPORTED";
            }
            if (line.StartsWith("SET:DISPLAY:", StringComparison.Ordinal))
            {
                _services.ScreenDisplay.SetActiveDisplay(line.Substring(12));
                return "RSP:OK";
            }
            return "RSP:UNKNOWN";
        }

        public string HandleApp(string line)
        {
            var parts = line.Split(':', 3);
            if (parts.Length == 3)
            {
                switch (parts[1].ToUpperInvariant())
                {
                    case "FOCUS":
                        return int.TryParse(parts[2], out int fpid) && _services.ProcessWindow.FocusProcess(fpid)
                            ? "RSP:OK" : "RSP:ERROR:APP_FOCUS_FAILED";
                    case "MINIMIZE":
                        return int.TryParse(parts[2], out int mpid) && _services.ProcessWindow.MinimizeProcess(mpid)
                            ? "RSP:OK" : "RSP:ERROR:APP_MINIMIZE_FAILED";
                    case "MAXIMIZE":
                        return int.TryParse(parts[2], out int xpid) && _services.ProcessWindow.MaximizeProcess(xpid)
                            ? "RSP:OK" : "RSP:ERROR:APP_MAXIMIZE_FAILED";
                    case "CLOSE":
                        return int.TryParse(parts[2], out int cpid) && _services.ProcessWindow.CloseProcess(cpid)
                            ? "RSP:OK" : "RSP:ERROR:APP_CLOSE_FAILED";
                    case "KILL":
                        if (_policy.Current.SafeModeEnabled)
                        {
                            _log?.Invoke("SAFE_MODE blocked APP:KILL");
                            return "RSP:BLOCKED:SAFE_MODE";
                        }
                        return int.TryParse(parts[2], out int kpid) && _services.ProcessWindow.KillProcess(kpid)
                            ? "RSP:OK" : "RSP:ERROR:APP_KILL_FAILED";
                    case "LAUNCH":
                        return _services.ProcessWindow.LaunchApp(parts[2])
                            ? "RSP:OK" : "RSP:ERROR:APP_LAUNCH_FAILED";
                }
            }
            return "RSP:ERROR:APP_BAD_ARGS";
        }

        public string HandleCmd(string line)
        {
            var payload = line.Substring(4);
            var pipeIdx = payload.IndexOf('|');
            var commandStr = pipeIdx > 0 ? payload.Substring(0, pipeIdx) : payload;
            var extra = pipeIdx > 0 ? payload.Substring(pipeIdx + 1) : "";

            if (!Enum.TryParse<PcCommand>(commandStr, ignoreCase: true, out var command))
                return "RSP:UNKNOWN_CMD";

            var snap = _policy.Current;
            if (!snap.AllowInput && IsInputCommand(command))
            {
                _log?.Invoke($"Policy blocked CMD:{command} (AllowInput=false)");
                return "RSP:BLOCKED:INPUT_DISABLED";
            }
            if (!snap.AllowPowerControls && IsPowerCommand(command))
            {
                _log?.Invoke($"Policy blocked CMD:{command} (AllowPowerControls=false)");
                return "RSP:BLOCKED:POWER_DISABLED";
            }
            if (snap.SafeModeEnabled && IsDestructiveCommand(command))
            {
                _log?.Invoke($"SAFE_MODE blocked CMD:{command}");
                return "RSP:BLOCKED:SAFE_MODE";
            }

            return ExecuteCommand(command, extra);
        }

        private string ExecuteCommand(PcCommand command, string extra)
        {
            switch (command)
            {
                case PcCommand.Lock:            return _services.PowerNetwork.Lock() ? "RSP:OK" : "RSP:ERROR:LOCK_FAILED";
                case PcCommand.Sleep:           return _services.PowerNetwork.Sleep() ? "RSP:OK" : "RSP:ERROR:SLEEP_FAILED";
                case PcCommand.Shutdown:        return _services.PowerNetwork.Shutdown() ? "RSP:OK" : "RSP:ERROR:SHUTDOWN_FAILED";
                case PcCommand.Restart:         return _services.PowerNetwork.Restart() ? "RSP:OK" : "RSP:ERROR:RESTART_FAILED";

                case PcCommand.MinimizeAll:     _services.ProcessWindow.MinimizeAll(); break;
                case PcCommand.MinimizeWindow:  return _services.ProcessWindow.MinimizeForegroundWindow() ? "RSP:OK" : "RSP:ERROR:MINIMIZE_FAILED";
                case PcCommand.MaximizeWindow:  return _services.ProcessWindow.MaximizeForegroundWindow() ? "RSP:OK" : "RSP:ERROR:MAXIMIZE_FAILED";
                case PcCommand.TaskManager:     _services.ProcessWindow.OpenTaskManager(); break;
                case PcCommand.CommandPrompt:   _services.ProcessWindow.OpenCommandPrompt(); break;
                case PcCommand.PowerShell:      _services.ProcessWindow.OpenPowerShell(); break;
                case PcCommand.KillUnresponsive:_services.ProcessWindow.KillUnresponsive(); break;
                case PcCommand.FlushDns:        return _services.PowerNetwork.FlushDns() ? "RSP:OK" : "RSP:ERROR:FLUSH_DNS_FAILED";
                case PcCommand.OpenCDrive:      _services.PowerNetwork.OpenCDrive(); break;
                case PcCommand.EmptyRecycleBin: return _services.PowerNetwork.EmptyRecycleBin() ? "RSP:OK" : "RSP:ERROR:RECYCLE_FAILED";
                case PcCommand.Screenshot:      return SaveScreenshotToInbox() ? "RSP:OK" : "RSP:ERROR:SCREENSHOT_FAILED";

                case PcCommand.TurnOffDisplay:  _services.ScreenDisplay.TurnOffDisplay(); break;
                case PcCommand.BrightnessUp:    _services.ScreenDisplay.BrightnessUp(); break;
                case PcCommand.BrightnessDown:  _services.ScreenDisplay.BrightnessDown(); break;

                case PcCommand.ToggleWifi:       return _services.PowerNetwork.ToggleWifi() ? "RSP:OK" : "RSP:ERROR:WIFI_TOGGLE_FAILED";
                case PcCommand.ToggleBluetooth:  return _services.PowerNetwork.ToggleBluetooth() ? "RSP:OK" : "RSP:ERROR:BLUETOOTH_TOGGLE_FAILED";
                case PcCommand.ToggleNightLight: return _services.PowerNetwork.ToggleNightLight() ? "RSP:OK" : "RSP:ERROR:NIGHT_LIGHT_UNSUPPORTED";
                case PcCommand.SetPowerMode:     return _services.PowerNetwork.SetPowerMode(extra) ? "RSP:OK" : "RSP:ERROR:POWER_MODE_FAILED";

                case PcCommand.VolumeUp:        _services.Media.VolumeUp(); break;
                case PcCommand.VolumeDown:      _services.Media.VolumeDown(); break;
                case PcCommand.VolumeMute:      _services.Media.VolumeMute(); break;
                case PcCommand.PlayPause:       _services.Media.PlayPause(); break;
                case PcCommand.NextTrack:       _services.Media.NextTrack(); break;
                case PcCommand.PrevTrack:       _services.Media.PrevTrack(); break;

                case PcCommand.LaunchChrome:     return _services.ProcessWindow.LaunchApp("chrome") ? "RSP:OK" : "RSP:ERROR:APP_LAUNCH_FAILED";
                case PcCommand.LaunchEdge:       return _services.ProcessWindow.LaunchApp("edge") ? "RSP:OK" : "RSP:ERROR:APP_LAUNCH_FAILED";
                case PcCommand.LaunchCalculator: return _services.ProcessWindow.LaunchApp("calculator") ? "RSP:OK" : "RSP:ERROR:APP_LAUNCH_FAILED";
                case PcCommand.LaunchNotepad:    return _services.ProcessWindow.LaunchApp("notepad") ? "RSP:OK" : "RSP:ERROR:APP_LAUNCH_FAILED";
                case PcCommand.LaunchExplorer:   return _services.ProcessWindow.LaunchApp("explorer") ? "RSP:OK" : "RSP:ERROR:APP_LAUNCH_FAILED";

                case PcCommand.Copy:        _services.Input.Copy(); break;
                case PcCommand.Paste:       _services.Input.Paste(); break;
                case PcCommand.Escape:      _services.Input.Escape(); break;
                case PcCommand.TaskView:    _services.Input.TaskView(); break;
                case PcCommand.AltTab:      _services.Input.AltTab(); break;
                case PcCommand.CloseWindow: _services.Input.AltF4(); break;

                case PcCommand.LeftClick:   _services.Input.LeftClick(); break;
                case PcCommand.RightClick:  _services.Input.RightClick(); break;
                case PcCommand.DoubleClick: _services.Input.DoubleClick(); break;
                case PcCommand.MiddleClick: _services.Input.MiddleClick(); break;
            }
            return "RSP:OK";
        }

        private bool SaveScreenshotToInbox()
        {
            try
            {
                string b64 = _services.ScreenDisplay.TakeScreenshot();
                if (string.IsNullOrWhiteSpace(b64) || b64.StartsWith("ERROR:", StringComparison.Ordinal))
                    return false;
                string inbox = _services.FileSandbox.ResolveReceiveInboxPath();
                string dest = SystemController.GetUniqueDestinationPath(
                    Path.Combine(inbox, $"Screenshot_{DateTime.Now:yyyyMMdd_HHmmss}.jpg"));
                File.WriteAllBytes(dest, Convert.FromBase64String(b64));
                return true;
            }
            catch (Exception ex)
            {
                _log?.Invoke($"SaveScreenshotToInbox failed: {ex.Message}");
                return false;
            }
        }

        private static bool IsInputCommand(PcCommand command) =>
            command is PcCommand.Copy or PcCommand.Paste or PcCommand.Escape
                or PcCommand.TaskView or PcCommand.AltTab or PcCommand.CloseWindow
                or PcCommand.LeftClick or PcCommand.RightClick
                or PcCommand.DoubleClick or PcCommand.MiddleClick;

        private static bool IsPowerCommand(PcCommand command) =>
            command is PcCommand.Lock or PcCommand.Sleep or PcCommand.Shutdown or PcCommand.Restart
                or PcCommand.TurnOffDisplay or PcCommand.SetPowerMode;

        private static bool IsDestructiveCommand(PcCommand command) =>
            command is PcCommand.Shutdown or PcCommand.Restart
                or PcCommand.EmptyRecycleBin or PcCommand.KillUnresponsive
                or PcCommand.CommandPrompt or PcCommand.PowerShell;
    }
}
