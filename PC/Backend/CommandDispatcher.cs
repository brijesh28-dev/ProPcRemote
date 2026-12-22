using System;
using System.Collections.Concurrent;
using System.Threading;
using System.Threading.Channels;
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
        private readonly Action<string, string> _sendResponse;
        private readonly IRemotePolicyStore _policy;
        private readonly InputCommandHandler _inputHandler;
        private readonly FileCommandHandler _fileHandler;
        private readonly SystemControlHandler _systemHandler;
        private readonly ConcurrentDictionary<string, Channel<(string? ReqId, string Line)>> _inputQueues = new();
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

        private async Task ProcessInputChannelAsync(
            string clientId,
            ChannelReader<(string? ReqId, string Line)> reader,
            CancellationToken token)
        {
            try
            {
                await foreach (var item in reader.ReadAllAsync(token).ConfigureAwait(false))
                    ExecuteAndRespond(clientId, item.ReqId, item.Line);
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
            foreach (var ch in _inputQueues.Values)
                ch.Writer.TryComplete();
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
