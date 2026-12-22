using System;

namespace ProPcRemote.Backend
{
    internal sealed class InputCommandHandler
    {
        private readonly IRemotePolicyStore _policy;
        private readonly IInputDriver _input;
        private readonly Action<string>? _log;

        public InputCommandHandler(IRemotePolicyStore policy, IInputDriver input, Action<string>? log)
        {
            _policy = policy;
            _input = input;
            _log = log;
        }

        public string? HandleMouse(string line, bool hasReqId)
        {
            if (!_policy.Current.AllowInput)
            {
                _log?.Invoke("Policy blocked MOUSE command (AllowInput=false)");
                return "RSP:BLOCKED:INPUT_DISABLED";
            }
            if (_policy.Current.SafeModeEnabled)
            {
                _log?.Invoke("Policy blocked MOUSE command (SafeModeEnabled=true)");
                return "RSP:BLOCKED:SAFE_MODE";
            }

            var parts = line.Split(':');
            bool valid = true;
            if (parts.Length >= 2)
            {
                switch (parts[1].ToUpperInvariant())
                {
                    case "MOVE":
                        if (parts.Length >= 4 &&
                            int.TryParse(parts[2], out int dx) &&
                            int.TryParse(parts[3], out int dy))
                            _input.MoveMouse(Math.Clamp(dx, -2000, 2000), Math.Clamp(dy, -2000, 2000));
                        else
                            valid = false;
                        break;
                    case "LDOWN":  _input.LeftDown();    break;
                    case "LUP":    _input.LeftUp();      break;
                    case "LCLICK": _input.LeftClick();   break;
                    case "RCLICK": _input.RightClick();  break;
                    case "DCLICK": _input.DoubleClick(); break;
                    case "MCLICK": _input.MiddleClick(); break;
                    case "SCROLL":
                        if (parts.Length >= 3 && int.TryParse(parts[2], out int delta))
                            _input.ScrollMouse(Math.Clamp(delta, -2400, 2400));
                        else
                            valid = false;
                        break;
                    default:
                        valid = false;
                        break;
                }
            }
            else
            {
                valid = false;
            }
            return hasReqId ? (valid ? "RSP:OK" : "RSP:ERROR:MOUSE_BAD_ARGS") : null;
        }

        public string? HandleKey(string line, bool hasReqId)
        {
            if (!_policy.Current.AllowInput)
            {
                _log?.Invoke("Policy blocked KEY command (AllowInput=false)");
                return "RSP:BLOCKED:INPUT_DISABLED";
            }
            if (_policy.Current.SafeModeEnabled)
            {
                _log?.Invoke("Policy blocked KEY command (SafeModeEnabled=true)");
                return "RSP:BLOCKED:SAFE_MODE";
            }

            var parts = line.Split(':', 3);
            bool valid = true;
            if (parts.Length >= 2)
            {
                switch (parts[1].ToUpperInvariant())
                {
                    case "TYPE":
                        if (parts.Length == 3) _input.TypeText(parts[2]);
                        else valid = false;
                        break;
                    case "CHORD":
                        if (parts.Length == 3)
                        {
                            var cp = parts[2].Split('|', 2);
                            valid = cp.Length == 2 && _input.SendChord(cp[0], cp[1]);
                        }
                        else valid = false;
                        break;
                    case "PRESS":
                        valid = parts.Length == 3 && _input.SendKeyByName(parts[2]);
                        break;
                    case "COPY":        _input.Copy();            break;
                    case "PASTE":       _input.Paste();           break;
                    case "CUT":         _input.Cut();             break;
                    case "UNDO":        _input.Undo();            break;
                    case "REDO":        _input.Redo();            break;
                    case "SELECTALL":   _input.SelectAll();       break;
                    case "ESCAPE":      _input.Escape();          break;
                    case "ENTER":       _input.Enter();           break;
                    case "TAB":         _input.Tab();             break;
                    case "BACKSPACE":   _input.Backspace();       break;
                    case "DELETE":      _input.Delete();          break;
                    case "HOME":        _input.Home();            break;
                    case "END":         _input.End();             break;
                    case "PAGEUP":      _input.PageUp();          break;
                    case "PAGEDOWN":    _input.PageDown();        break;
                    case "PRINTSCREEN": _input.PrintScreen();     break;
                    case "ARROWUP":     _input.ArrowUp();         break;
                    case "ARROWDOWN":   _input.ArrowDown();       break;
                    case "ARROWLEFT":   _input.ArrowLeft();       break;
                    case "ARROWRIGHT":  _input.ArrowRight();      break;
                    case "ALTF4":       _input.AltF4();           break;
                    case "TASKVIEW":    _input.TaskView();        break;
                    case "ALTTAB":      _input.AltTab();          break;
                    case "SHOWDESKTOP": _input.ShowDesktop();     break;
                    case "TASKMANAGER": _input.OpenTaskManager(); break;
                    default:            valid = false;            break;
                }
            }
            else
            {
                valid = false;
            }
            return hasReqId ? (valid ? "RSP:OK" : "RSP:ERROR:KEY_INVALID") : null;
        }
    }
}
