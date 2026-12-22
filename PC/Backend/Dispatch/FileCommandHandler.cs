using System;
using System.Globalization;
using System.IO;

namespace ProPcRemote.Backend
{
    internal sealed class FileCommandHandler
    {
        private readonly IRemotePolicyStore _policy;
        private readonly IFileSandboxService _files;
        private readonly TransferManager? _transfers;
        private readonly Action<string>? _log;

        public FileCommandHandler(
            IRemotePolicyStore policy,
            IFileSandboxService files,
            TransferManager? transfers,
            Action<string>? log)
        {
            _policy = policy;
            _files = files;
            _transfers = transfers;
            _log = log;
        }

        public string Handle(string line)
        {
            var snap = _policy.Current;
            if (!snap.AllowFileAccess)
            {
                _log?.Invoke("Policy blocked FILE command (AllowFileAccess=false)");
                return "RSP:BLOCKED:FILES_DISABLED";
            }

            var parts = line.Split(':', 3);
            if (parts.Length < 2)
                return "RSP:ERROR:FILE_BAD_ARGS";

            switch (parts[1].ToUpperInvariant())
            {
                case "LIST":
                    return "RSP:FILE_LIST:" + _files.ListDirectory(parts.Length == 3 ? parts[2] : "");
                case "INBOX":
                    return "RSP:FILE_INBOX:" + _files.ResolveReceiveInboxPath();
                case "QUICK":
                    return "RSP:FILE_QUICK:" + _files.GetQuickFoldersJson();
                case "INFO":
                    return "RSP:FILE_INFO:" + (parts.Length == 3 ? _files.GetFileInfoJson(parts[2]) : "{}");
                case "HASH":
                    return "RSP:FILE_HASH:" + (parts.Length == 3 ? _files.ComputeFileSha256Hex(parts[2]) : "");
                case "PARTSIZE":
                    return "RSP:FILE_PARTSIZE:" + (parts.Length == 3 ? _files.GetPartialFileSize(parts[2]).ToString() : "0");
                case "GET":
                    return "RSP:FILE_DATA:" + (parts.Length == 3 ? _files.ReadFileBase64(parts[2]) : "");
                case "GETCHUNK":
                    if (parts.Length == 3)
                    {
                        var gp = parts[2].Split('|', 3);
                        if (gp.Length == 3 && long.TryParse(gp[1], out long off) && int.TryParse(gp[2], out int len))
                        {
                            string chunkB64 = _files.ReadFileChunkBase64(gp[0], off, len);
                            if (!string.IsNullOrEmpty(chunkB64))
                            {
                                try
                                {
                                    var fi = new FileInfo(gp[0]);
                                    int decodedLen = EstimateBase64ByteLength(chunkB64);
                                    _transfers?.RecordOutboundChunk(gp[0], fi.Exists ? fi.Length : off + decodedLen, off, decodedLen);
                                }
                                catch (Exception ex)
                                {
                                    _log?.Invoke($"Transfer outbound tracking warning: {ex.Message}");
                                }
                            }
                            return "RSP:FILE_CHUNK:" + chunkB64;
                        }
                    }
                    return "RSP:ERROR:GETCHUNK_FAILED";
                case "PUT":
                    if (snap.SafeModeEnabled)
                    {
                        _log?.Invoke("SAFE_MODE blocked FILE:PUT");
                        return "RSP:BLOCKED:SAFE_MODE";
                    }
                    if (parts.Length == 3)
                    {
                        var pp = parts[2].Split('|', 2);
                        if (pp.Length == 2 && _files.WriteFileBase64(pp[0], pp[1]))
                        {
                            int decodedLen = EstimateBase64ByteLength(pp[1]);
                            _transfers?.RecordInboundChunk(pp[0], 0, decodedLen, isFinal: true, knownTotal: decodedLen);
                            return "RSP:OK";
                        }
                    }
                    return "RSP:ERROR:PUT_FAILED";
                case "PUTCHUNK":
                    if (snap.SafeModeEnabled)
                    {
                        _log?.Invoke("SAFE_MODE blocked FILE:PUTCHUNK");
                        return "RSP:BLOCKED:SAFE_MODE";
                    }
                    if (parts.Length == 3)
                    {
                        var pcp = parts[2].Split('|', 4);
                        if (pcp.Length == 4 &&
                            long.TryParse(pcp[1], out long off) &&
                            _files.WriteFileChunkBase64(pcp[0], off, pcp[3], pcp[2] == "1"))
                        {
                            int decodedLen = EstimateBase64ByteLength(pcp[3]);
                            _transfers?.RecordInboundChunk(pcp[0], off, decodedLen, isFinal: pcp[2] == "1");
                            return "RSP:OK";
                        }
                    }
                    return "RSP:ERROR:PUTCHUNK_FAILED";
                case "PUTDONE":
                    if (snap.SafeModeEnabled)
                    {
                        _log?.Invoke("SAFE_MODE blocked FILE:PUTDONE");
                        return "RSP:BLOCKED:SAFE_MODE";
                    }
                    if (parts.Length == 3)
                    {
                        var pd = parts[2].Split('|', 2);
                        if (pd.Length == 2 && _files.CommitUploadedFileWithHash(pd[0], pd[1]))
                        {
                            long len = 0;
                            try { len = new FileInfo(pd[0]).Length; } catch { }
                            _transfers?.CompleteInbound(pd[0], len, verified: true, sha256: pd[1]);
                            return "RSP:OK";
                        }
                        if (pd.Length >= 1)
                            _transfers?.CompleteInbound(pd[0], 0, verified: false, errorMessage: "SHA-256 verification failed");
                    }
                    return "RSP:ERROR:HASH_MISMATCH";
                case "ABORT":
                    if (parts.Length != 3 || string.IsNullOrWhiteSpace(parts[2]))
                        return "RSP:ERROR:FILE_BAD_ARGS";
                    return _files.AbortPartialUpload(parts[2]) ? "RSP:OK" : "RSP:ERROR:ABORT_FAILED";
                case "TRANSFER_ACK":
                    if (parts.Length == 3)
                    {
                        var ta = parts[2].Split('|', 5);
                        if (ta.Length >= 2)
                        {
                            long.TryParse(ta.Length > 2 ? ta[2] : "0", out long done);
                            double.TryParse(ta.Length > 3 ? ta[3] : "0", CultureInfo.InvariantCulture, out double bps);
                            double.TryParse(ta.Length > 4 ? ta[4] : "0", CultureInfo.InvariantCulture, out double peak);
                            _transfers?.SyncOfferAck(ta[0], ta[1], done, bps, peak);
                            return "RSP:OK";
                        }
                    }
                    return "RSP:ERROR:TRANSFER_ACK_FAILED";
                case "OPEN":
                    if (parts.Length == 3)
                    {
                        if (_files.OpenFileWithReason(parts[2], snap.SafeModeEnabled, out string openErr))
                            return "RSP:OK";
                        return "RSP:" + openErr;
                    }
                    return "RSP:ERROR:FILE_BAD_ARGS";
                case "MKDIR":
                    if (parts.Length != 3 || string.IsNullOrWhiteSpace(parts[2]))
                        return "RSP:ERROR:FILE_BAD_ARGS";
                    if (snap.SafeModeEnabled)
                    {
                        _log?.Invoke("SAFE_MODE blocked FILE:MKDIR");
                        return "RSP:BLOCKED:SAFE_MODE";
                    }
                    return _files.CreateFolder(parts[2]) ? "RSP:OK" : "RSP:ERROR:PATH_BLOCKED";
                case "DELETE":
                    if (parts.Length != 3 || string.IsNullOrWhiteSpace(parts[2]))
                        return "RSP:ERROR:FILE_BAD_ARGS";
                    if (snap.SafeModeEnabled)
                    {
                        _log?.Invoke("SAFE_MODE blocked FILE:DELETE");
                        return "RSP:BLOCKED:SAFE_MODE";
                    }
                    return _files.DeletePath(parts[2]) ? "RSP:OK" : "RSP:ERROR:DELETE_FAILED";
                case "RENAME":
                    if (parts.Length != 3)
                        return "RSP:ERROR:FILE_BAD_ARGS";
                    var rp = parts[2].Split('|', 2);
                    if (rp.Length != 2 || string.IsNullOrWhiteSpace(rp[0]) || string.IsNullOrWhiteSpace(rp[1]))
                        return "RSP:ERROR:FILE_BAD_ARGS";
                    if (snap.SafeModeEnabled)
                    {
                        _log?.Invoke("SAFE_MODE blocked FILE:RENAME");
                        return "RSP:BLOCKED:SAFE_MODE";
                    }
                    return _files.RenamePath(rp[0], rp[1]) ? "RSP:OK" : "RSP:ERROR:RENAME_FAILED";
                default:
                    return "RSP:ERROR:UNKNOWN_FILE_CMD";
            }
        }

        private static int EstimateBase64ByteLength(string b64)
        {
            if (string.IsNullOrEmpty(b64)) return 0;
            int pad = b64.EndsWith("==", StringComparison.Ordinal) ? 2 : (b64.EndsWith('=') ? 1 : 0);
            return Math.Max(0, (b64.Length / 4) * 3 - pad);
        }
    }
}
