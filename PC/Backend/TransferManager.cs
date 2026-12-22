using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;

namespace ProPcRemote
{
    public enum TransferDirection
    {
        PcToPhone,
        PhoneToPc
    }

    public enum TransferStatus
    {
        Queued,
        Transferring,
        Verifying,
        Completed,
        Failed,
        Cancelled,
        Declined
    }

    public sealed record TransferItemSnapshot(
        string TransferId,
        string FileName,
        string FullPath,
        TransferDirection Direction,
        long TotalBytes,
        long TransferredBytes,
        double BytesPerSec,
        double PeakBytesPerSec,
        TransferStatus Status,
        bool ChecksumVerified,
        string Sha256Hex,
        DateTimeOffset StartedAt,
        string? ErrorMessage = null)
    {
        public bool IsActive => Status is TransferStatus.Queued or TransferStatus.Transferring or TransferStatus.Verifying;
        public bool IsCompleted => Status == TransferStatus.Completed;
        public bool IsFailed => Status is TransferStatus.Failed or TransferStatus.Declined;
        public bool CanCancel => IsActive;
        public bool CanOpenFolder => Status == TransferStatus.Completed || File.Exists(FullPath);
        public string DirectionBadge => Direction == TransferDirection.PcToPhone ? "PC -> PHONE" : "PHONE -> PC";
        public double ProgressPercent => TotalBytes > 0
            ? Math.Clamp(TransferredBytes * 100.0 / TotalBytes, 0.0, 100.0)
            : (Status == TransferStatus.Completed ? 100.0 : 0.0);

        public string SpeedText => Status switch
        {
            TransferStatus.Transferring or TransferStatus.Verifying => TransferManager.FormatSpeed(BytesPerSec),
            TransferStatus.Queued => "Waiting…",
            TransferStatus.Completed => BytesPerSec > 0
                ? $"Avg {TransferManager.FormatSpeed(BytesPerSec)}"
                : "Completed",
            TransferStatus.Failed => ErrorMessage ?? "Failed",
            TransferStatus.Cancelled => "Cancelled",
            TransferStatus.Declined => "Declined on Phone",
            _ => TransferManager.FormatSpeed(BytesPerSec),
        };

        public string PeakSpeedText => PeakBytesPerSec > 0
            ? $"Max {TransferManager.FormatSpeed(PeakBytesPerSec)}"
            : string.Empty;

        public string SizeSummary => TotalBytes > 0
            ? $"{TransferManager.FormatBytes(TransferredBytes)} / {TransferManager.FormatBytes(TotalBytes)} ({ProgressPercent:F0}%)"
            : TransferManager.FormatBytes(TransferredBytes);

        public string VerifiedBadge => ChecksumVerified ? "SHA-256 Verified" : string.Empty;
    }

    /// <summary>
    /// Thread-safe bidirectional file transfer state and speed telemetry tracker shared
    /// by NetworkServer, CommandDispatcher, and the Windows WPF Transfer deck.
    /// </summary>
    public sealed class TransferManager
    {
        private sealed class MutableEntry
        {
            public required string TransferId;
            public required string FileName;
            public required string FullPath;
            public TransferDirection Direction;
            public long TotalBytes;
            public long TransferredBytes;
            public long WindowBytes;
            public double EmaBps;
            public double PeakBps;
            public TransferStatus Status;
            public bool ChecksumVerified;
            public string Sha256Hex = string.Empty;
            public DateTimeOffset StartedAt;
            public string? ErrorMessage;
            public readonly Stopwatch TotalSw = Stopwatch.StartNew();
            public readonly Stopwatch WindowSw = Stopwatch.StartNew();
            private readonly Dictionary<long, int> _chunksByOffset = new();
            public bool IsActive => Status is TransferStatus.Queued or TransferStatus.Transferring or TransferStatus.Verifying;

            public void RecordBytes(int added, long? totalOverride = null, long? offset = null)
            {
                if (totalOverride.HasValue && totalOverride.Value > TotalBytes)
                    TotalBytes = totalOverride.Value;

                int effectiveAdded = added;
                if (offset.HasValue)
                {
                    if (_chunksByOffset.TryGetValue(offset.Value, out int prevLen))
                    {
                        if (added <= prevLen)
                            return; // Duplicate / retried identical chunk; ignore to avoid inflating progress
                        effectiveAdded = added - prevLen;
                    }
                    _chunksByOffset[offset.Value] = added;
                }

                TransferredBytes += effectiveAdded;
                if (TotalBytes > 0 && TransferredBytes > TotalBytes)
                    TransferredBytes = TotalBytes;

                WindowBytes += effectiveAdded;
                long winMs = WindowSw.ElapsedMilliseconds;
                if (winMs >= 120)
                {
                    double instant = (WindowBytes * 1000.0) / winMs;
                    EmaBps = EmaBps == 0 ? instant : (EmaBps * 0.45 + instant * 0.55);
                    WindowBytes = 0;
                    WindowSw.Restart();
                }
                else if (EmaBps == 0)
                {
                    long totalMs = Math.Max(1, TotalSw.ElapsedMilliseconds);
                    EmaBps = (TransferredBytes * 1000.0) / totalMs;
                }

                if (EmaBps > PeakBps)
                    PeakBps = EmaBps;
            }

            public TransferItemSnapshot ToSnapshot() => new(
                TransferId, FileName, FullPath, Direction, TotalBytes, TransferredBytes,
                EmaBps, PeakBps, Status, ChecksumVerified, Sha256Hex, StartedAt, ErrorMessage);
        }

        private readonly object _gate = new();
        private readonly List<MutableEntry> _entries = new();
        private long _lastNotifyMs;

        public event Action? TransfersUpdated;

        public bool HasActiveTransfers
        {
            get
            {
                lock (_gate)
                    return _entries.Any(e => e.Status is TransferStatus.Queued or TransferStatus.Transferring or TransferStatus.Verifying);
            }
        }

        public int ActiveCount
        {
            get
            {
                lock (_gate)
                    return _entries.Count(e => e.Status is TransferStatus.Queued or TransferStatus.Transferring or TransferStatus.Verifying);
            }
        }

        public double TotalLiveBytesPerSec
        {
            get
            {
                lock (_gate)
                    return _entries.Where(e => e.Status == TransferStatus.Transferring).Sum(e => e.EmaBps);
            }
        }

        public double MaxPeakBytesPerSec
        {
            get
            {
                lock (_gate)
                    return _entries.Count == 0 ? 0 : _entries.Max(e => e.PeakBps);
            }
        }

        public long TotalSessionBytes
        {
            get
            {
                lock (_gate)
                    return _entries.Sum(e => e.TransferredBytes);
            }
        }

        public IReadOnlyList<TransferItemSnapshot> GetSnapshot()
        {
            lock (_gate)
                return _entries.Select(e => e.ToSnapshot()).ToList();
        }

        public TransferItemSnapshot QueueOutboundOffer(string transferId, string fullPath, long totalBytes, string sha256Hex)
        {
            TransferItemSnapshot snap;
            lock (_gate)
            {
                var entry = new MutableEntry
                {
                    TransferId = transferId,
                    FileName = Path.GetFileName(fullPath),
                    FullPath = fullPath,
                    Direction = TransferDirection.PcToPhone,
                    TotalBytes = totalBytes,
                    Status = TransferStatus.Queued,
                    Sha256Hex = sha256Hex,
                    StartedAt = DateTimeOffset.UtcNow,
                };
                _entries.Insert(0, entry);
                TrimOldEntriesLocked();
                snap = entry.ToSnapshot();
            }
            Notify(force: true);
            return snap;
        }

        public void RecordOutboundChunk(string fullPath, long fileTotalBytes, long offset, int chunkBytes)
        {
            lock (_gate)
            {
                var entry = _entries.FirstOrDefault(e =>
                    e.Direction == TransferDirection.PcToPhone &&
                    string.Equals(e.FullPath, fullPath, StringComparison.OrdinalIgnoreCase) &&
                    e.Status is TransferStatus.Queued or TransferStatus.Transferring);

                if (entry == null)
                {
                    entry = new MutableEntry
                    {
                        TransferId = $"out_{Guid.NewGuid():N}"[..16],
                        FileName = Path.GetFileName(fullPath),
                        FullPath = fullPath,
                        Direction = TransferDirection.PcToPhone,
                        TotalBytes = fileTotalBytes,
                        Status = TransferStatus.Transferring,
                        StartedAt = DateTimeOffset.UtcNow,
                    };
                    _entries.Insert(0, entry);
                    TrimOldEntriesLocked();
                }

                entry.Status = TransferStatus.Transferring;
                entry.RecordBytes(chunkBytes, fileTotalBytes, offset);

                if (fileTotalBytes > 0 && entry.TransferredBytes >= fileTotalBytes)
                {
                    double sec = Math.Max(0.001, entry.TotalSw.ElapsedMilliseconds / 1000.0);
                    entry.EmaBps = entry.TransferredBytes / sec;
                    if (entry.EmaBps > entry.PeakBps) entry.PeakBps = entry.EmaBps;
                    entry.Status = TransferStatus.Completed;
                }
            }
            Notify(force: false);
        }

        public void RecordInboundChunk(string fullPath, long offset, int chunkBytes, bool isFinal, long? knownTotal = null)
        {
            bool changedStatus = false;
            lock (_gate)
            {
                var entry = _entries.FirstOrDefault(e =>
                    e.Direction == TransferDirection.PhoneToPc &&
                    string.Equals(e.FullPath, fullPath, StringComparison.OrdinalIgnoreCase) &&
                    e.Status is TransferStatus.Queued or TransferStatus.Transferring or TransferStatus.Verifying);

                if (entry == null)
                {
                    entry = new MutableEntry
                    {
                        TransferId = $"in_{Guid.NewGuid():N}"[..16],
                        FileName = Path.GetFileName(fullPath),
                        FullPath = fullPath,
                        Direction = TransferDirection.PhoneToPc,
                        TotalBytes = knownTotal ?? (offset + chunkBytes),
                        Status = TransferStatus.Transferring,
                        StartedAt = DateTimeOffset.UtcNow,
                    };
                    _entries.Insert(0, entry);
                    TrimOldEntriesLocked();
                    changedStatus = true;
                }

                entry.Status = TransferStatus.Transferring;
                long estTotal = knownTotal ?? Math.Max(entry.TotalBytes, offset + chunkBytes);
                entry.RecordBytes(chunkBytes, estTotal, offset);

                if (isFinal)
                {
                    entry.Status = TransferStatus.Completed;
                    double sec = Math.Max(0.001, entry.TotalSw.ElapsedMilliseconds / 1000.0);
                    entry.EmaBps = entry.TransferredBytes / sec;
                    if (entry.EmaBps > entry.PeakBps) entry.PeakBps = entry.EmaBps;
                    changedStatus = true;
                }
            }
            Notify(force: changedStatus);
        }

        public void CompleteInbound(string fullPath, long totalBytes, bool verified, string sha256 = "", string? errorMessage = null)
        {
            lock (_gate)
            {
                var entry = _entries.FirstOrDefault(e =>
                    e.Direction == TransferDirection.PhoneToPc &&
                    string.Equals(e.FullPath, fullPath, StringComparison.OrdinalIgnoreCase) &&
                    e.Status is TransferStatus.Queued or TransferStatus.Transferring or TransferStatus.Verifying or TransferStatus.Completed);

                if (entry == null)
                {
                    entry = new MutableEntry
                    {
                        TransferId = $"in_{Guid.NewGuid():N}"[..16],
                        FileName = Path.GetFileName(fullPath),
                        FullPath = fullPath,
                        Direction = TransferDirection.PhoneToPc,
                        TotalBytes = totalBytes,
                        TransferredBytes = totalBytes,
                        StartedAt = DateTimeOffset.UtcNow,
                    };
                    _entries.Insert(0, entry);
                    TrimOldEntriesLocked();
                }

                entry.TotalBytes = Math.Max(entry.TotalBytes, totalBytes);
                if (errorMessage == null)
                {
                    entry.TransferredBytes = entry.TotalBytes;
                    entry.Status = TransferStatus.Completed;
                    entry.ChecksumVerified = verified;
                    if (!string.IsNullOrEmpty(sha256)) entry.Sha256Hex = sha256;
                    double sec = Math.Max(0.001, entry.TotalSw.ElapsedMilliseconds / 1000.0);
                    if (entry.TotalBytes > 0)
                    {
                        entry.EmaBps = entry.TotalBytes / sec;
                        if (entry.EmaBps > entry.PeakBps) entry.PeakBps = entry.EmaBps;
                    }
                }
                else
                {
                    entry.Status = TransferStatus.Failed;
                    entry.ErrorMessage = errorMessage;
                    entry.EmaBps = 0;
                }
            }
            Notify(force: true);
        }

        public void SyncOfferAck(string transferId, string status, long doneBytes, double bps, double peakBps)
        {
            lock (_gate)
            {
                var entry = _entries.FirstOrDefault(e => e.TransferId == transferId);
                if (entry == null) return;

                if (doneBytes > entry.TransferredBytes)
                    entry.TransferredBytes = entry.TotalBytes > 0 ? Math.Min(doneBytes, entry.TotalBytes) : doneBytes;
                if (bps > 0) entry.EmaBps = bps;
                if (peakBps > entry.PeakBps) entry.PeakBps = peakBps;

                switch (status.ToUpperInvariant())
                {
                    case "ACCEPTED":
                    case "TRANSFERRING":
                        entry.Status = TransferStatus.Transferring;
                        break;
                    case "VERIFYING":
                        entry.Status = TransferStatus.Verifying;
                        break;
                    case "COMPLETED":
                    case "VERIFIED":
                        entry.Status = TransferStatus.Completed;
                        entry.TransferredBytes = entry.TotalBytes;
                        entry.ChecksumVerified = true;
                        break;
                    case "DECLINED":
                        entry.Status = TransferStatus.Declined;
                        entry.EmaBps = 0;
                        break;
                    case "CANCELLED":
                        entry.Status = TransferStatus.Cancelled;
                        entry.EmaBps = 0;
                        break;
                    case "FAILED":
                        entry.Status = TransferStatus.Failed;
                        entry.EmaBps = 0;
                        break;
                }
            }
            Notify(force: true);
        }

        public void CancelById(string transferId)
        {
            lock (_gate)
            {
                var entry = _entries.FirstOrDefault(e => e.TransferId == transferId);
                if (entry is { IsActive: true })
                {
                    entry.Status = TransferStatus.Cancelled;
                    entry.EmaBps = 0;
                }
            }
            Notify(force: true);
        }

        public void ClearCompleted()
        {
            lock (_gate)
                _entries.RemoveAll(e => !e.IsActive);
            Notify(force: true);
        }

        private void TrimOldEntriesLocked()
        {
            if (_entries.Count > 50)
                _entries.RemoveRange(50, _entries.Count - 50);
        }

        private void Notify(bool force)
        {
            long now = Environment.TickCount64;
            if (!force && now - _lastNotifyMs < 110) return;
            _lastNotifyMs = now;
            TransfersUpdated?.Invoke();
        }

        public static string FormatSpeed(double bytesPerSec)
        {
            if (bytesPerSec <= 0) return "0 B/s";
            if (bytesPerSec >= 1024 * 1024) return $"{bytesPerSec / (1024 * 1024):F1} MB/s";
            if (bytesPerSec >= 1024) return $"{bytesPerSec / 1024:F0} KB/s";
            return $"{bytesPerSec:F0} B/s";
        }

        public static string FormatBytes(long bytes)
        {
            if (bytes < 1024) return $"{bytes} B";
            if (bytes < 1024 * 1024) return $"{bytes / 1024.0:F1} KB";
            if (bytes < 1024L * 1024 * 1024) return $"{bytes / (1024.0 * 1024):F1} MB";
            return $"{bytes / (1024.0 * 1024 * 1024):F2} GB";
        }
    }
}
