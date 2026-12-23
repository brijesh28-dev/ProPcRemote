using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using ProPcRemote.Backend;

namespace ProPcRemote
{
    /// <summary>
    /// Modular command router receiving decrypted wire commands and delegating to injected
    /// input, file, and system control handlers.
    /// Uses an ordered per-client bounded channel for low-latency input (MOUSE/KEY) and a
    /// bounded bulkhead semaphore for heavy async operations (FILE/GET/SET/APP/CMD).
    /// </summary>
    public class CommandDispatcher : IDisposable
    {
        /// <summary>
        /// Ordered per-client input queue that coalesces consecutive unacknowledged
        /// MOUSE:MOVE deltas and drops only excess movement/scroll events when full so
        /// discrete key presses, clicks, and button releases are preserved under heavy load.
        /// </summary>
        internal sealed class ClientInputQueue
        {
            private readonly object _lock = new();
            private readonly List<(string? ReqId, string Line)> _items = new();
            private readonly SemaphoreSlim _signal = new(0);
            private readonly int _capacity;
            private bool _completed;

            public ClientInputQueue(int capacity = 256) => _capacity = Math.Max(8, capacity);

            public bool TryEnqueue(string? reqId, string line)
            {
                lock (_lock)
                {
                    if (_completed) return false;

                    // Coalesce consecutive unacknowledged MOUSE:MOVE deltas.
                    if (reqId == null && TryParseMoveDelta(line, out int dx, out int dy) &&
                        _items.Count > 0 && _items[^1].ReqId == null &&
                        TryParseMoveDelta(_items[^1].Line, out int prevDx, out int prevDy))
                    {
                        int mx = Math.Clamp(prevDx + dx, -2000, 2000);
                        int my = Math.Clamp(prevDy + dy, -2000, 2000);
                        _items[^1] = (null, $"MOUSE:MOVE:{mx}:{my}");
                        return true;
                    }

                    if (_items.Count >= _capacity)
                    {
                        int dropIdx = -1;
                        for (int i = 0; i < _items.Count; i++)
                        {
                            if (IsDroppableMotion(_items[i].ReqId, _items[i].Line))
                            {
                                dropIdx = i;
                                break;
                            }
                        }
                        if (dropIdx >= 0)
                        {
                            _items.RemoveAt(dropIdx);
                            _items.Add((reqId, line));
                            return true;
                        }
                        // Never drop discrete key/button events silently; only drop incoming motion.
                        if (IsDroppableMotion(reqId, line))
                            return false;
                    }

                    _items.Add((reqId, line));
                    _signal.Release();
                    return true;
                }
            }

            public async Task<bool> WaitToReadAsync(CancellationToken token)
            {
                while (true)
                {
                    lock (_lock)
                    {
                        if (_items.Count > 0) return true;
                        if (_completed) return false;
                    }
                    await _signal.WaitAsync(token).ConfigureAwait(false);
                }
            }

            public bool TryDequeue(out (string? ReqId, string Line) item)
            {
                lock (_lock)
                {
                    if (_items.Count == 0)
                    {
                        item = default;
                        return false;
                    }
                    item = _items[0];
                    _items.RemoveAt(0);
                    return true;
                }
            }

            public void Complete()
            {
                lock (_lock)
                {
                    _completed = true;
                    _signal.Release();
                }
            }

            private static bool IsDroppableMotion(string? reqId, string line) =>
                reqId == null && (line.StartsWith("MOUSE:MOVE:", StringComparison.Ordinal) ||
                                  line.StartsWith("MOUSE:SCROLL:", StringComparison.Ordinal));

            private static bool TryParseMoveDelta(string line, out int dx, out int dy)
            {
                dx = 0;
                dy = 0;
                if (!line.StartsWith("MOUSE:MOVE:", StringComparison.Ordinal)) return false;
                var parts = line.Split(':');
                return parts.Length == 4 &&
                       int.TryParse(parts[2], out dx) &&
                       int.TryParse(parts[3], out dy);
            }
        }

        private readonly Action<string, string> _sendResponse;
        private readonly IRemotePolicyStore _policy;
        private readonly InputCommandHandler _inputHandler;
        private readonly FileCommandHandler _fileHandler;
        private readonly SystemControlHandler _systemHandler;
        private readonly ConcurrentDictionary<string, ClientInputQueue> _inputQueues = new();
        private readonly ConcurrentDictionary<string, DevicePermissions> _clientPermissions = new();
        private readonly SemaphoreSlim _heavyWorkGate = new(8, 8);
        private readonly CancellationTokenSource _cts = new();

        public CommandDispatcher(
            Action<string, string> sendResponse,
            Action<string>? log = null,
            TransferManager? transferManager = null)
            : this(sendResponse, new InMemoryRemotePolicyStore(), null, log, transferManager)
        {
        }

        public CommandDispatcher(
            Action<string, string> sendResponse,
            IRemotePolicyStore policyStore,
            BackendServices? services = null,
            Action<string>? log = null,
            TransferManager? transferManager = null)
        {
            _sendResponse = sendResponse;
            _policy = policyStore ?? throw new ArgumentNullException(nameof(policyStore));
            var resolved = services ?? BackendServices.CreateDefault(_policy);
            _inputHandler = new InputCommandHandler(_policy, resolved.Input, log);
            _fileHandler = new FileCommandHandler(_policy, resolved.FileSandbox, transferManager, log);
            _systemHandler = new SystemControlHandler(_policy, resolved, log);
        }

        public IRemotePolicyStore PolicyStore => _policy;

        public void SetClientPermissions(string clientId, DevicePermissions permissions)
        {
            if (!string.IsNullOrWhiteSpace(clientId))
                _clientPermissions[clientId] = permissions ?? DevicePermissions.Full;
        }

        public void ClearClientPermissions(string clientId)
        {
            if (!string.IsNullOrWhiteSpace(clientId))
                _clientPermissions.TryRemove(clientId, out _);
        }

        public bool ClientAllowsFiles(string clientId)
        {
            if (string.IsNullOrWhiteSpace(clientId)) return true;
            return !_clientPermissions.TryGetValue(clientId, out var perms) || perms.AllowFiles;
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
                var q = _inputQueues.GetOrAdd(clientId, id =>
                {
                    var created = new ClientInputQueue(256);
                    _ = ProcessInputQueueAsync(id, created, _cts.Token);
                    return created;
                });
                q.TryEnqueue(reqId, line);
                return;
            }

            _ = ExecuteHeavyAsync(clientId, reqId, line);
        }

        private async Task ExecuteHeavyAsync(string clientId, string? reqId, string line)
        {
            bool acquired = false;
            try
            {
                await _heavyWorkGate.WaitAsync(_cts.Token).ConfigureAwait(false);
                acquired = true;
                await Task.Run(() => ExecuteAndRespond(clientId, reqId, line), _cts.Token).ConfigureAwait(false);
            }
            catch (OperationCanceledException) { }
            finally
            {
                if (acquired) _heavyWorkGate.Release();
            }
        }

        private async Task ProcessInputQueueAsync(
            string clientId,
            ClientInputQueue queue,
            CancellationToken token)
        {
            try
            {
                while (await queue.WaitToReadAsync(token).ConfigureAwait(false))
                {
                    while (queue.TryDequeue(out var item))
                        ExecuteAndRespond(clientId, item.ReqId, item.Line);
                }
            }
            catch (OperationCanceledException) { }
        }

        private void ExecuteAndRespond(string clientId, string? reqId, string line)
        {
            try
            {
                string? response = HandleLine(clientId, line, reqId != null);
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

        internal string? HandleLine(string line, bool hasReqId) =>
            HandleLine(string.Empty, line, hasReqId);

        internal string? HandleLine(string clientId, string line, bool hasReqId)
        {
            var perms = (!string.IsNullOrEmpty(clientId) &&
                         _clientPermissions.TryGetValue(clientId, out var p))
                ? p
                : DevicePermissions.Full;

            if (line.StartsWith("MOUSE:", StringComparison.Ordinal))
            {
                if (!perms.AllowInput) return hasReqId ? "RSP:BLOCKED:PERMISSION_DENIED" : null;
                return _inputHandler.HandleMouse(line, hasReqId);
            }

            if (line.StartsWith("KEY:", StringComparison.Ordinal))
            {
                if (!perms.AllowInput) return hasReqId ? "RSP:BLOCKED:PERMISSION_DENIED" : null;
                if (!perms.AllowPower && line.Equals("KEY:TASKMANAGER", StringComparison.OrdinalIgnoreCase))
                    return "RSP:BLOCKED:PERMISSION_DENIED";
                return _inputHandler.HandleKey(line, hasReqId);
            }

            if (line.StartsWith("GET:", StringComparison.Ordinal))
                return _systemHandler.HandleGet(line);

            if (line.StartsWith("SET:", StringComparison.Ordinal))
            {
                if (!perms.AllowInput &&
                    !line.StartsWith("SET:VOLUME:", StringComparison.Ordinal) &&
                    !line.StartsWith("SET:MUTE:", StringComparison.Ordinal))
                {
                    return "RSP:BLOCKED:PERMISSION_DENIED";
                }
                return _systemHandler.HandleSet(line);
            }

            if (line.StartsWith("APP:", StringComparison.Ordinal))
            {
                if (!perms.AllowApps) return "RSP:BLOCKED:PERMISSION_DENIED";
                return _systemHandler.HandleApp(line);
            }

            if (line.StartsWith("FILE:", StringComparison.Ordinal))
            {
                if (!perms.AllowFiles) return "RSP:BLOCKED:PERMISSION_DENIED";
                return _fileHandler.Handle(line);
            }

            if (line.StartsWith("CMD:", StringComparison.Ordinal))
            {
                if (!perms.AllowPower && IsPowerOrShellCmd(line))
                    return "RSP:BLOCKED:PERMISSION_DENIED";
                return _systemHandler.HandleCmd(line);
            }

            return "RSP:UNKNOWN";
        }

        private static bool IsPowerOrShellCmd(string line)
        {
            string cmd = line.Length > 4 ? line.Substring(4) : string.Empty;
            int pipe = cmd.IndexOf('|');
            if (pipe >= 0) cmd = cmd.Substring(0, pipe);
            return cmd.Equals("Lock", StringComparison.OrdinalIgnoreCase) ||
                   cmd.Equals("Sleep", StringComparison.OrdinalIgnoreCase) ||
                   cmd.Equals("Restart", StringComparison.OrdinalIgnoreCase) ||
                   cmd.Equals("Shutdown", StringComparison.OrdinalIgnoreCase) ||
                   cmd.Equals("TurnOffDisplay", StringComparison.OrdinalIgnoreCase) ||
                   cmd.Equals("CommandPrompt", StringComparison.OrdinalIgnoreCase) ||
                   cmd.Equals("PowerShell", StringComparison.OrdinalIgnoreCase) ||
                   cmd.Equals("KillUnresponsive", StringComparison.OrdinalIgnoreCase) ||
                   cmd.Equals("EmptyRecycleBin", StringComparison.OrdinalIgnoreCase) ||
                   cmd.Equals("TaskManager", StringComparison.OrdinalIgnoreCase) ||
                   cmd.Equals("ToggleWifi", StringComparison.OrdinalIgnoreCase) ||
                   cmd.Equals("ToggleBluetooth", StringComparison.OrdinalIgnoreCase) ||
                   cmd.Equals("ToggleNightLight", StringComparison.OrdinalIgnoreCase) ||
                   cmd.Equals("FlushDns", StringComparison.OrdinalIgnoreCase) ||
                   cmd.Equals("OpenCDrive", StringComparison.OrdinalIgnoreCase) ||
                   cmd.Equals("Screenshot", StringComparison.OrdinalIgnoreCase) ||
                   cmd.Equals("SetPowerMode", StringComparison.OrdinalIgnoreCase);
        }

        public void Dispose()
        {
            _cts.Cancel();
            foreach (var q in _inputQueues.Values)
                q.Complete();
            _inputQueues.Clear();
            _heavyWorkGate.Dispose();
            _cts.Dispose();
        }
    }

    /// <summary>
    /// Canonical list of all commands the PC accepts from the mobile app.
    /// </summary>
    public enum PcCommand
    {
        Lock, Sleep, Shutdown, Restart,
        MinimizeAll, MinimizeWindow, MaximizeWindow, TaskManager, CommandPrompt, PowerShell,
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
