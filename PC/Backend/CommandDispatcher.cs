using System;
using System.Collections.Concurrent;
using System.Threading;
using System.Threading.Channels;
using System.Threading.Tasks;

namespace ProPcRemote
{
    /// <summary>
    /// Routes incoming decrypted command strings from NetworkServer to the backend controllers.
    /// Uses an ordered per-client single-consumer channel for low-latency input (MOUSE/KEY)
    /// and threadpool workers for heavier queries/file transfers.
    /// </summary>
    public class CommandDispatcher : IDisposable
    {
        public static volatile bool SafeModeEnabled = false;
        public static volatile bool AllowInput = true;
        public static volatile bool AllowFileAccess = true;
        public static volatile bool AllowPowerControls = true;

        private readonly Action<string, string> _sendResponse;
        private readonly Action<string>? _log;
        private readonly TransferManager? _transfers;
        private readonly ConcurrentDictionary<string, Channel<(string? ReqId, string Line)>> _inputQueues = new();
        private readonly CancellationTokenSource _cts = new();

        public CommandDispatcher(
            Action<string, string> sendResponse,
            Action<string>? log = null,
            TransferManager? transferManager = null)
        {
            _sendResponse = sendResponse;
            _log = log;
            _transfers = transferManager;
        }

        public void Dispatch(string clientId, string rawLine)
        {
            if (string.IsNullOrWhiteSpace(rawLine) || _cts.IsCancellationRequested) return;

            string? reqId = null;
            string line = rawLine;
            if (line.StartsWith("REQ:", StringComparison.Ordinal))
            {
                int secondColon = line.IndexOf(':', 4);
                if (secondColon > 4)
                {
                    reqId = line.Substring(4, secondColon - 4);
                    line = line.Substring(secondColon + 1);
                }
            }

            if (line.StartsWith("MOUSE:", StringComparison.Ordinal) ||
                line.StartsWith("KEY:", StringComparison.Ordinal))
            {
                var ch = _inputQueues.GetOrAdd(clientId, id =>
                {
                    var created = Channel.CreateBounded<(string?, string)>(
                        new BoundedChannelOptions(256) { FullMode = BoundedChannelFullMode.DropOldest });
                    _ = ProcessInputChannelAsync(id, created.Reader, _cts.Token);
                    return created;
                });
                ch.Writer.TryWrite((reqId, line));
                return;
            }

            Task.Run(() => ExecuteAndRespond(clientId, reqId, line));
        }

        private async Task ProcessInputChannelAsync(
            string clientId,
            ChannelReader<(string? ReqId, string Line)> reader,
            CancellationToken token)
        {
            try
            {
                await foreach (var item in reader.ReadAllAsync(token))
                    ExecuteAndRespond(clientId, item.ReqId, item.Line);
            }
            catch (OperationCanceledException) { }
        }

        private void ExecuteAndRespond(string clientId, string? reqId, string line)
        {
            try
            {
                string? response = HandleLine(line, reqId != null);
                if (response != null)
                    _sendResponse(clientId, FormatResponse(reqId, response) + "\n");
            }
            catch (Exception ex)
            {
                _sendResponse(clientId, FormatResponse(reqId, $"RSP:ERROR:{ex.Message}") + "\n");
            }
        }

        private static string FormatResponse(string? reqId, string rsp)
        {
            if (reqId == null) return rsp;
            return rsp.StartsWith("RSP:", StringComparison.Ordinal)
                ? $"RSP:{reqId}:{rsp.Substring(4)}"
                : $"RSP:{reqId}:{rsp}";
        }

        private string? HandleLine(string line, bool hasReqId)
        {
            // ── MOUSE commands ───────────────────────────────────────────────
            if (line.StartsWith("MOUSE:", StringComparison.Ordinal))
            {
                if (!AllowInput)
                {
                    _log?.Invoke("Policy blocked MOUSE command (AllowInput=false)");
                    return "RSP:BLOCKED:INPUT_DISABLED";
                }
                var parts = line.Split(':');
                if (parts.Length >= 2)
                {
                    switch (parts[1].ToUpperInvariant())
                    {
                        case "MOVE":
                            if (parts.Length >= 4 &&
                                int.TryParse(parts[2], out int dx) &&
                                int.TryParse(parts[3], out int dy))
                                MouseController.Move(Math.Clamp(dx, -2000, 2000), Math.Clamp(dy, -2000, 2000));
                            break;
                        case "LDOWN":  MouseController.LeftDown();    break;
                        case "LUP":    MouseController.LeftUp();      break;
                        case "LCLICK": MouseController.LeftClick();   break;
                        case "RCLICK": MouseController.RightClick();  break;
                        case "DCLICK": MouseController.DoubleClick(); break;
                        case "MCLICK": MouseController.MiddleClick(); break;
                        case "SCROLL":
                            if (parts.Length >= 3 && int.TryParse(parts[2], out int delta))
                                MouseController.Scroll(Math.Clamp(delta, -2400, 2400));
                            break;
                    }
                }
                return hasReqId ? "RSP:OK" : null;
            }

            // ── KEY commands ─────────────────────────────────────────────────
            if (line.StartsWith("KEY:", StringComparison.Ordinal))
            {
                if (!AllowInput)
                {
                    _log?.Invoke("Policy blocked KEY command (AllowInput=false)");
                    return "RSP:BLOCKED:INPUT_DISABLED";
                }
                var parts = line.Split(':', 3);
                if (parts.Length >= 2)
                {
                    switch (parts[1].ToUpperInvariant())
                    {
                        case "TYPE":       if (parts.Length == 3) KeyboardController.TypeText(parts[2]); break;
                        case "CHORD":
                            if (parts.Length == 3)
                            {
                                var cp = parts[2].Split('|', 2);
                                if (cp.Length == 2) KeyboardController.SendChord(cp[0], cp[1]);
                            }
                            break;
                        case "PRESS":      if (parts.Length == 3) KeyboardController.SendKeyByName(parts[2]); break;
                        case "COPY":       KeyboardController.Copy();       break;
                        case "PASTE":      KeyboardController.Paste();      break;
                        case "CUT":        KeyboardController.Cut();        break;
                        case "UNDO":       KeyboardController.Undo();       break;
                        case "REDO":       KeyboardController.Redo();       break;
                        case "SELECTALL":  KeyboardController.SelectAll();  break;
                        case "ESCAPE":     KeyboardController.Escape();     break;
                        case "ENTER":      KeyboardController.Enter();      break;
                        case "TAB":        KeyboardController.Tab();        break;
                        case "BACKSPACE":  KeyboardController.Backspace();  break;
                        case "DELETE":     KeyboardController.Delete();     break;
                        case "HOME":       KeyboardController.Home();       break;
                        case "END":        KeyboardController.End();        break;
                        case "PAGEUP":     KeyboardController.PageUp();     break;
                        case "PAGEDOWN":   KeyboardController.PageDown();   break;
                        case "PRINTSCREEN":KeyboardController.PrintScreen();break;
                        case "ARROWUP":    KeyboardController.ArrowUp();    break;
                        case "ARROWDOWN":  KeyboardController.ArrowDown();  break;
                        case "ARROWLEFT":  KeyboardController.ArrowLeft();  break;
                        case "ARROWRIGHT": KeyboardController.ArrowRight(); break;
                        case "ALTF4":      KeyboardController.CloseWindow();break;
                        case "TASKVIEW":   KeyboardController.TaskView();   break;
                        case "ALTTAB":     KeyboardController.AltTab();     break;
                        case "SHOWDESKTOP":KeyboardController.ShowDesktop();break;
                        case "TASKMANAGER":KeyboardController.TaskManager();break;
                    }
                }
                return hasReqId ? "RSP:OK" : null;
            }

            // ── GET queries ──────────────────────────────────────────────────
            if (line.StartsWith("GET:", StringComparison.Ordinal))
            {
                var query = line.Substring(4).ToUpperInvariant();
                return query switch
                {
                    "SYSINFO"    => "RSP:SYSINFO:"    + SystemInfoProvider.GetInfoJson(),
                    "CLIPBOARD"  => "RSP:CLIPBOARD:"  + ClipboardController.GetText(),
                    "SCREENSHOT" => "RSP:SCREENSHOT:" + SystemController.TakeScreenshot(),
                    "APPS"       => "RSP:APPS:"       + SystemController.GetRunningAppsJson(),
                    _            => "RSP:UNKNOWN"
                };
            }

            // ── SET commands ─────────────────────────────────────────────────
            if (line.StartsWith("SET:", StringComparison.Ordinal))
            {
                if (line.StartsWith("SET:CLIPBOARD:", StringComparison.Ordinal))
                {
                    ClipboardController.SetText(line.Substring(14));
                    return "RSP:OK";
                }
                if (line.StartsWith("SET:VOLUME:", StringComparison.Ordinal) &&
                    int.TryParse(line.AsSpan(11), out int volPct))
                {
                    MediaController.SetVolumePercent(volPct);
                    return "RSP:OK";
                }
                if (line.StartsWith("SET:MUTE:", StringComparison.Ordinal))
                {
                    bool mute = line.Substring(9).Trim() == "1";
                    MediaController.SetMute(mute);
                    return "RSP:OK";
                }
                if (line.StartsWith("SET:BRIGHTNESS:", StringComparison.Ordinal) &&
                    int.TryParse(line.AsSpan(15), out int brPct))
                {
                    SystemController.SetBrightness(brPct);
                    return "RSP:OK";
                }
            }

            // ── APP commands ─────────────────────────────────────────────────
            if (line.StartsWith("APP:", StringComparison.Ordinal))
            {
                var parts = line.Split(':', 3);
                if (parts.Length == 3)
                {
                    switch (parts[1].ToUpperInvariant())
                    {
                        case "FOCUS":
                            return int.TryParse(parts[2], out int fpid) && SystemController.FocusProcess(fpid)
                                ? "RSP:OK" : "RSP:ERROR:APP_FOCUS_FAILED";
                        case "CLOSE":
                            return int.TryParse(parts[2], out int cpid) && SystemController.CloseProcess(cpid)
                                ? "RSP:OK" : "RSP:ERROR:APP_CLOSE_FAILED";
                        case "KILL":
                            if (SafeModeEnabled)
                            {
                                _log?.Invoke("SAFE_MODE blocked APP:KILL");
                                return "RSP:BLOCKED:SAFE_MODE";
                            }
                            return int.TryParse(parts[2], out int kpid) && SystemController.KillProcess(kpid)
                                ? "RSP:OK" : "RSP:ERROR:APP_KILL_FAILED";
                        case "LAUNCH":
                            return SystemController.LaunchApp(parts[2])
                                ? "RSP:OK" : "RSP:ERROR:APP_LAUNCH_FAILED";
                    }
                }
                return "RSP:ERROR:APP_BAD_ARGS";
            }

            // ── FILE commands ────────────────────────────────────────────────
            if (line.StartsWith("FILE:", StringComparison.Ordinal))
            {
                if (!AllowFileAccess)
                {
                    _log?.Invoke("Policy blocked FILE command (AllowFileAccess=false)");
                    return "RSP:BLOCKED:FILES_DISABLED";
                }

                var parts = line.Split(':', 3);
                if (parts.Length >= 2)
                {
                    switch (parts[1].ToUpperInvariant())
                    {
                        case "LIST":
                            return "RSP:FILE_LIST:" + SystemController.ListDirectory(parts.Length == 3 ? parts[2] : "");
                        case "INBOX":
                            return "RSP:FILE_INBOX:" + SystemController.ResolveReceiveInboxPath();
                        case "QUICK":
                            return "RSP:FILE_QUICK:" + SystemController.GetQuickFoldersJson();
                        case "INFO":
                            return "RSP:FILE_INFO:" + (parts.Length == 3 ? SystemController.GetFileInfoJson(parts[2]) : "{}");
                        case "HASH":
                            return "RSP:FILE_HASH:" + (parts.Length == 3 ? SystemController.ComputeFileSha256Hex(parts[2]) : "");
                        case "PARTSIZE":
                            return "RSP:FILE_PARTSIZE:" + (parts.Length == 3 ? SystemController.GetPartialFileSize(parts[2]).ToString() : "0");
                        case "GET":
                            return "RSP:FILE_DATA:" + (parts.Length == 3 ? SystemController.ReadFileBase64(parts[2]) : "");
                        case "GETCHUNK":
                            if (parts.Length == 3)
                            {
                                var gp = parts[2].Split('|', 3);
                                if (gp.Length == 3 && long.TryParse(gp[1], out long off) && int.TryParse(gp[2], out int len))
                                {
                                    string chunkB64 = SystemController.ReadFileChunkBase64(gp[0], off, len);
                                    if (!string.IsNullOrEmpty(chunkB64))
                                    {
                                        try
                                        {
                                            var fi = new System.IO.FileInfo(gp[0]);
                                            int decodedLen = EstimateBase64ByteLength(chunkB64);
                                            _transfers?.RecordOutboundChunk(gp[0], fi.Exists ? fi.Length : off + decodedLen, off, decodedLen);
                                        }
                                        catch { }
                                    }
                                    return "RSP:FILE_CHUNK:" + chunkB64;
                                }
                            }
                            return "RSP:ERROR:GETCHUNK_FAILED";
                        case "PUT":
                            if (SafeModeEnabled)
                            {
                                _log?.Invoke("SAFE_MODE blocked FILE:PUT");
                                return "RSP:BLOCKED:SAFE_MODE";
                            }
                            if (parts.Length == 3)
                            {
                                var pp = parts[2].Split('|', 2);
                                if (pp.Length == 2 && SystemController.WriteFileBase64(pp[0], pp[1]))
                                {
                                    int decodedLen = EstimateBase64ByteLength(pp[1]);
                                    _transfers?.RecordInboundChunk(pp[0], 0, decodedLen, isFinal: true, knownTotal: decodedLen);
                                    return "RSP:OK";
                                }
                            }
                            return "RSP:ERROR:PUT_FAILED";
                        case "PUTCHUNK":
                            if (SafeModeEnabled)
                            {
                                _log?.Invoke("SAFE_MODE blocked FILE:PUTCHUNK");
                                return "RSP:BLOCKED:SAFE_MODE";
                            }
                            if (parts.Length == 3)
                            {
                                var pcp = parts[2].Split('|', 4);
                                if (pcp.Length == 4 &&
                                    long.TryParse(pcp[1], out long off) &&
                                    SystemController.WriteFileChunkBase64(pcp[0], off, pcp[3], pcp[2] == "1"))
                                {
                                    int decodedLen = EstimateBase64ByteLength(pcp[3]);
                                    _transfers?.RecordInboundChunk(pcp[0], off, decodedLen, isFinal: pcp[2] == "1");
                                    return "RSP:OK";
                                }
                            }
                            return "RSP:ERROR:PUTCHUNK_FAILED";
                        case "PUTDONE":
                            if (SafeModeEnabled)
                            {
                                _log?.Invoke("SAFE_MODE blocked FILE:PUTDONE");
                                return "RSP:BLOCKED:SAFE_MODE";
                            }
                            if (parts.Length == 3)
                            {
                                var pd = parts[2].Split('|', 2);
                                if (pd.Length == 2 && SystemController.CommitUploadedFileWithHash(pd[0], pd[1]))
                                {
                                    long len = 0;
                                    try { len = new System.IO.FileInfo(pd[0]).Length; } catch { }
                                    _transfers?.CompleteInbound(pd[0], len, verified: true, sha256: pd[1]);
                                    return "RSP:OK";
                                }
                                if (pd.Length >= 1)
                                    _transfers?.CompleteInbound(pd[0], 0, verified: false, errorMessage: "SHA-256 verification failed");
                            }
                            return "RSP:ERROR:HASH_MISMATCH";
                        case "TRANSFER_ACK":
                            if (parts.Length == 3)
                            {
                                var ta = parts[2].Split('|', 5);
                                if (ta.Length >= 2)
                                {
                                    long.TryParse(ta.Length > 2 ? ta[2] : "0", out long done);
                                    double.TryParse(ta.Length > 3 ? ta[3] : "0", System.Globalization.CultureInfo.InvariantCulture, out double bps);
                                    double.TryParse(ta.Length > 4 ? ta[4] : "0", System.Globalization.CultureInfo.InvariantCulture, out double peak);
                                    _transfers?.SyncOfferAck(ta[0], ta[1], done, bps, peak);
                                    return "RSP:OK";
                                }
                            }
                            return "RSP:ERROR:TRANSFER_ACK_FAILED";
                        case "OPEN":
                            if (parts.Length == 3 && SystemController.OpenFile(parts[2], SafeModeEnabled))
                                return "RSP:OK";
                            return SafeModeEnabled ? "RSP:BLOCKED:SAFE_MODE" : "RSP:ERROR:OPEN_FAILED";
                        case "MKDIR":
                            if (SafeModeEnabled)
                            {
                                _log?.Invoke("SAFE_MODE blocked FILE:MKDIR");
                                return "RSP:BLOCKED:SAFE_MODE";
                            }
                            if (parts.Length == 3 && !SystemController.CreateFolder(parts[2]))
                                return "RSP:ERROR:PATH_BLOCKED";
                            break;
                        case "DELETE":
                            if (SafeModeEnabled)
                            {
                                _log?.Invoke("SAFE_MODE blocked FILE:DELETE");
                                return "RSP:BLOCKED:SAFE_MODE";
                            }
                            if (parts.Length == 3 && !SystemController.DeletePath(parts[2]))
                                return "RSP:ERROR:DELETE_FAILED";
                            break;
                        case "RENAME":
                            if (SafeModeEnabled)
                            {
                                _log?.Invoke("SAFE_MODE blocked FILE:RENAME");
                                return "RSP:BLOCKED:SAFE_MODE";
                            }
                            if (parts.Length == 3)
                            {
                                var rp = parts[2].Split('|', 2);
                                if (rp.Length == 2 && !SystemController.RenamePath(rp[0], rp[1]))
                                    return "RSP:ERROR:RENAME_FAILED";
                            }
                            break;
                    }
                }
                return "RSP:OK";
            }

            // ── CMD named commands ───────────────────────────────────────────
            if (line.StartsWith("CMD:", StringComparison.Ordinal))
            {
                var payload = line.Substring(4);
                var pipeIdx = payload.IndexOf('|');
                var commandStr = pipeIdx > 0 ? payload.Substring(0, pipeIdx) : payload;
                var extra = pipeIdx > 0 ? payload.Substring(pipeIdx + 1) : "";

                if (Enum.TryParse<PcCommand>(commandStr, ignoreCase: true, out var command))
                {
                    if (!AllowPowerControls && IsPowerCommand(command))
                    {
                        _log?.Invoke($"Policy blocked CMD:{command} (AllowPowerControls=false)");
                        return "RSP:BLOCKED:POWER_DISABLED";
                    }
                    if (SafeModeEnabled && IsDestructiveCommand(command))
                    {
                        _log?.Invoke($"SAFE_MODE blocked CMD:{command}");
                        return "RSP:BLOCKED:SAFE_MODE";
                    }
                    ExecuteCommand(command, extra);
                    return "RSP:OK";
                }
                return "RSP:UNKNOWN_CMD";
            }

            return "RSP:UNKNOWN";
        }

        private static int EstimateBase64ByteLength(string b64)
        {
            if (string.IsNullOrEmpty(b64)) return 0;
            int pad = b64.EndsWith("==", StringComparison.Ordinal) ? 2 : (b64.EndsWith('=') ? 1 : 0);
            return Math.Max(0, (b64.Length / 4) * 3 - pad);
        }

        private static bool IsPowerCommand(PcCommand command) =>
            command is PcCommand.Lock or PcCommand.Sleep or PcCommand.Shutdown or PcCommand.Restart;

        private static bool IsDestructiveCommand(PcCommand command) =>
            command is PcCommand.Shutdown or PcCommand.Restart
                or PcCommand.EmptyRecycleBin or PcCommand.KillUnresponsive
                or PcCommand.CommandPrompt or PcCommand.PowerShell;

        private static void ExecuteCommand(PcCommand command, string extra = "")
        {
            switch (command)
            {
                case PcCommand.Lock:            SystemController.Lock();              break;
                case PcCommand.Sleep:           SystemController.Sleep();             break;
                case PcCommand.Shutdown:        SystemController.Shutdown();          break;
                case PcCommand.Restart:         SystemController.Restart();           break;

                case PcCommand.MinimizeAll:     SystemController.MinimizeAll();       break;
                case PcCommand.TaskManager:     SystemController.OpenTaskManager();   break;
                case PcCommand.CommandPrompt:   SystemController.OpenCommandPrompt(); break;
                case PcCommand.PowerShell:      SystemController.OpenPowerShell();    break;
                case PcCommand.KillUnresponsive:SystemController.KillUnresponsive();  break;
                case PcCommand.FlushDns:        SystemController.FlushDns();          break;
                case PcCommand.OpenCDrive:      SystemController.OpenCDrive();        break;
                case PcCommand.EmptyRecycleBin: SystemController.EmptyRecycleBin();   break;
                case PcCommand.Screenshot:      SystemController.TakeScreenshot();    break;

                case PcCommand.TurnOffDisplay:  SystemController.TurnOffDisplay();    break;
                case PcCommand.BrightnessUp:    SystemController.BrightnessUp();      break;
                case PcCommand.BrightnessDown:  SystemController.BrightnessDown();    break;

                case PcCommand.ToggleWifi:       SystemController.ToggleWifi();       break;
                case PcCommand.ToggleBluetooth:  SystemController.ToggleBluetooth();  break;
                case PcCommand.ToggleNightLight: SystemController.ToggleNightLight(); break;
                case PcCommand.SetPowerMode:     SystemController.SetPowerMode(extra);break;

                case PcCommand.VolumeUp:        MediaController.VolumeUp();           break;
                case PcCommand.VolumeDown:      MediaController.VolumeDown();         break;
                case PcCommand.VolumeMute:      MediaController.VolumeMute();         break;
                case PcCommand.PlayPause:       MediaController.PlayPause();          break;
                case PcCommand.NextTrack:       MediaController.NextTrack();          break;
                case PcCommand.PrevTrack:       MediaController.PrevTrack();          break;

                case PcCommand.LaunchChrome:     SystemController.LaunchApp("chrome");     break;
                case PcCommand.LaunchEdge:       SystemController.LaunchApp("edge");       break;
                case PcCommand.LaunchCalculator: SystemController.LaunchApp("calculator"); break;
                case PcCommand.LaunchNotepad:    SystemController.LaunchApp("notepad");    break;
                case PcCommand.LaunchExplorer:   SystemController.LaunchApp("explorer");   break;

                case PcCommand.Copy:        KeyboardController.Copy();        break;
                case PcCommand.Paste:       KeyboardController.Paste();       break;
                case PcCommand.Escape:      KeyboardController.Escape();      break;
                case PcCommand.TaskView:    KeyboardController.TaskView();    break;
                case PcCommand.AltTab:      KeyboardController.AltTab();      break;
                case PcCommand.CloseWindow: KeyboardController.CloseWindow(); break;

                case PcCommand.LeftClick:   MouseController.LeftClick();   break;
                case PcCommand.RightClick:  MouseController.RightClick();  break;
                case PcCommand.DoubleClick: MouseController.DoubleClick(); break;
                case PcCommand.MiddleClick: MouseController.MiddleClick(); break;
            }
        }

        public void Dispose()
        {
            _cts.Cancel();
            foreach (var ch in _inputQueues.Values)
                ch.Writer.TryComplete();
            _inputQueues.Clear();
            _cts.Dispose();
        }
    }

    /// <summary>
    /// Canonical list of all commands the PC accepts from the mobile app.
    /// </summary>
    public enum PcCommand
    {
        Lock, Sleep, Shutdown, Restart,
        MinimizeAll, TaskManager, CommandPrompt, PowerShell,
        KillUnresponsive, FlushDns, OpenCDrive, EmptyRecycleBin, Screenshot,
        TurnOffDisplay, BrightnessUp, BrightnessDown,
        ToggleWifi, ToggleBluetooth, ToggleNightLight, SetPowerMode,
        VolumeUp, VolumeDown, VolumeMute,
        PlayPause, NextTrack, PrevTrack,
        LaunchChrome, LaunchEdge, LaunchCalculator, LaunchNotepad, LaunchExplorer,
        Copy, Paste, Escape, TaskView, AltTab, CloseWindow,
        LeftClick, RightClick, DoubleClick, MiddleClick,
    }
}
