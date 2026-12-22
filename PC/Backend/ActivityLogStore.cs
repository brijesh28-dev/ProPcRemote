using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace ProPcRemote.Backend
{
    public sealed record ActivityLogEntry(
        DateTimeOffset Timestamp,
        string SessionId,
        string Category,
        string Message)
    {
        public string FormattedLine =>
            $"[{Timestamp.DateTime:yyyy-MM-dd HH:mm:ss}] [{SessionId}] {Category,-5} {Message}";
    }

    public sealed record LogFilterCriteria(
        DateOnly? Date = null,
        TimeSpan? FromTime = null,
        TimeSpan? ToTime = null,
        string? SessionId = null,
        string Category = "ALL",
        string? SearchText = null)
    {
        public static LogFilterCriteria All { get; } = new();
    }

    /// <summary>
    /// Thread-safe persistent activity log store backed by daily JSONL files under LocalAppData\ProPcRemote\logs.
    /// Tracks host/device sessions and supports filtering and exporting by date, time-of-day, session, category, and search text.
    /// </summary>
    public sealed class ActivityLogStore
    {
        public const int MaxInMemoryEntries = 5000;
        private const int MaxRetentionDays = 30;

        private sealed class StoredLogRecord
        {
            [JsonPropertyName("ts")] public DateTimeOffset Timestamp { get; set; }
            [JsonPropertyName("session")] public string SessionId { get; set; } = string.Empty;
            [JsonPropertyName("cat")] public string Category { get; set; } = "SYS";
            [JsonPropertyName("msg")] public string Message { get; set; } = string.Empty;
        }

        private readonly string _logDirectory;
        private readonly Func<DateTimeOffset> _now;
        private readonly object _lock = new();
        private readonly List<ActivityLogEntry> _entries = new();
        private readonly HashSet<string> _knownSessions = new(StringComparer.Ordinal);
        private string _currentSessionId;

        public string LogDirectory => _logDirectory;

        public string CurrentSessionId
        {
            get
            {
                lock (_lock) return _currentSessionId;
            }
        }

        public int TotalCount
        {
            get
            {
                lock (_lock) return _entries.Count;
            }
        }

        public ActivityLogStore(string? logDirectory = null, Func<DateTimeOffset>? nowProvider = null)
        {
            _logDirectory = string.IsNullOrWhiteSpace(logDirectory)
                ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ProPcRemote", "logs")
                : logDirectory;
            _now = nowProvider ?? (() => DateTimeOffset.Now);

            LoadFromDisk();
            _currentSessionId = AllocateUniqueSessionId($"{_now().DateTime:MM-dd HH:mm:ss} · Host");
        }

        public string StartSession(string label)
        {
            string cleanLabel = SanitizeLabel(label);
            lock (_lock)
            {
                string candidate = $"{_now().DateTime:MM-dd HH:mm:ss} · {cleanLabel}";
                _currentSessionId = AllocateUniqueSessionId(candidate);
                return _currentSessionId;
            }
        }

        public ActivityLogEntry Add(string category, string message)
        {
            string normCategory = string.IsNullOrWhiteSpace(category) ? "SYS" : category.Trim().ToUpperInvariant();
            string cleanMessage = message ?? string.Empty;

            lock (_lock)
            {
                var entry = new ActivityLogEntry(_now(), _currentSessionId, normCategory, cleanMessage);
                _entries.Insert(0, entry);
                _knownSessions.Add(entry.SessionId);
                if (_entries.Count > MaxInMemoryEntries)
                    _entries.RemoveAt(_entries.Count - 1);

                AppendEntryToDisk(entry);
                return entry;
            }
        }

        public IReadOnlyList<ActivityLogEntry> Query(LogFilterCriteria? criteria)
        {
            var filter = criteria ?? LogFilterCriteria.All;
            lock (_lock)
            {
                return _entries.Where(e => Matches(e, filter)).ToList();
            }
        }

        public IReadOnlyList<DateOnly> GetDistinctDates()
        {
            lock (_lock)
            {
                return _entries
                    .Select(e => DateOnly.FromDateTime(e.Timestamp.DateTime))
                    .Distinct()
                    .OrderByDescending(d => d)
                    .ToList();
            }
        }

        public IReadOnlyList<string> GetDistinctSessions()
        {
            lock (_lock)
            {
                var seen = new HashSet<string>(StringComparer.Ordinal);
                var result = new List<string>();
                foreach (var entry in _entries)
                {
                    if (seen.Add(entry.SessionId))
                        result.Add(entry.SessionId);
                }
                return result;
            }
        }

        public void Clear()
        {
            lock (_lock)
            {
                _entries.Clear();
                _knownSessions.Clear();
                _knownSessions.Add(_currentSessionId);
                try
                {
                    if (Directory.Exists(_logDirectory))
                    {
                        foreach (var file in Directory.GetFiles(_logDirectory, "activity-*.jsonl"))
                        {
                            try { File.Delete(file); } catch { }
                        }
                    }
                }
                catch { }
            }
        }

        public int ExportFiltered(string filePath, LogFilterCriteria? criteria)
        {
            var filter = criteria ?? LogFilterCriteria.All;
            var matched = Query(filter);
            string ext = Path.GetExtension(filePath).ToLowerInvariant();
            string content = ext == ".csv"
                ? FormatCsv(matched)
                : FormatText(matched, filter, _now().DateTime);

            string? dir = Path.GetDirectoryName(filePath);
            if (!string.IsNullOrEmpty(dir))
                Directory.CreateDirectory(dir);
            File.WriteAllText(filePath, content, Encoding.UTF8);
            return matched.Count;
        }

        public static string BuildSuggestedFileName(LogFilterCriteria filter, DateTime localNow)
        {
            var parts = new List<string> { "propcremote-log" };
            parts.Add(filter.Date.HasValue
                ? filter.Date.Value.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture)
                : localNow.ToString("yyyyMMdd-HHmm", CultureInfo.InvariantCulture));

            if (!string.IsNullOrWhiteSpace(filter.SessionId))
                parts.Add(SanitizeFileToken(filter.SessionId));

            if (!string.Equals(filter.Category, "ALL", StringComparison.OrdinalIgnoreCase))
                parts.Add(filter.Category.ToLowerInvariant());

            return string.Join("-", parts) + ".txt";
        }

        public static bool TryParseTimeInput(string? raw, bool isEndBoundary, out TimeSpan result)
        {
            result = default;
            if (string.IsNullOrWhiteSpace(raw)) return false;

            string trimmed = raw.Trim();
            string[] formatsWithSeconds = { "hh\\:mm\\:ss", "h\\:mm\\:ss" };
            if (TimeSpan.TryParseExact(trimmed, formatsWithSeconds, CultureInfo.InvariantCulture, out var tsSec) &&
                tsSec >= TimeSpan.Zero && tsSec < TimeSpan.FromDays(1))
            {
                result = isEndBoundary ? tsSec.Add(TimeSpan.FromTicks(TimeSpan.TicksPerSecond - 1)) : tsSec;
                return true;
            }

            string[] formatsHm = { "hh\\:mm", "h\\:mm" };
            if (TimeSpan.TryParseExact(trimmed, formatsHm, CultureInfo.InvariantCulture, out var tsHm) &&
                tsHm >= TimeSpan.Zero && tsHm < TimeSpan.FromDays(1))
            {
                result = isEndBoundary ? tsHm.Add(TimeSpan.FromMinutes(1) - TimeSpan.FromTicks(1)) : tsHm;
                return true;
            }

            return false;
        }

        public static bool Matches(ActivityLogEntry entry, LogFilterCriteria filter)
        {
            var localDt = entry.Timestamp.DateTime;

            if (filter.Date.HasValue && DateOnly.FromDateTime(localDt) != filter.Date.Value)
                return false;

            var timeOfDay = localDt.TimeOfDay;
            if (filter.FromTime.HasValue && filter.ToTime.HasValue)
            {
                var from = filter.FromTime.Value;
                var to = filter.ToTime.Value;
                if (from <= to)
                {
                    if (timeOfDay < from || timeOfDay > to) return false;
                }
                else
                {
                    // Overnight wrap (e.g. 23:00 .. 01:00)
                    if (timeOfDay < from && timeOfDay > to) return false;
                }
            }
            else if (filter.FromTime.HasValue && timeOfDay < filter.FromTime.Value)
            {
                return false;
            }
            else if (filter.ToTime.HasValue && timeOfDay > filter.ToTime.Value)
            {
                return false;
            }

            if (!string.IsNullOrWhiteSpace(filter.SessionId) &&
                !string.Equals(entry.SessionId, filter.SessionId, StringComparison.Ordinal))
            {
                return false;
            }

            string catFilter = string.IsNullOrWhiteSpace(filter.Category) ? "ALL" : filter.Category.Trim().ToUpperInvariant();
            if (catFilter == "AUTH")
            {
                bool isAuth = string.Equals(entry.Category, "AUTH", StringComparison.OrdinalIgnoreCase) ||
                              entry.Message.Contains("authenticated", StringComparison.Ordinal) ||
                              entry.Message.Contains("Revoked", StringComparison.Ordinal);
                if (!isAuth) return false;
            }
            else if (catFilter == "CMD")
            {
                if (!string.Equals(entry.Category, "CMD", StringComparison.OrdinalIgnoreCase) &&
                    !entry.Message.Contains("CMD", StringComparison.Ordinal))
                {
                    return false;
                }
            }
            else if (catFilter == "SEC")
            {
                bool isSec = string.Equals(entry.Category, "SEC", StringComparison.OrdinalIgnoreCase) ||
                             entry.Message.Contains("SAFE_MODE", StringComparison.Ordinal) ||
                             entry.Message.Contains("RATE_LIMIT", StringComparison.Ordinal) ||
                             entry.Message.Contains("FAILED", StringComparison.Ordinal) ||
                             entry.Message.Contains("blocked", StringComparison.Ordinal) ||
                             entry.Message.Contains("Oversized", StringComparison.Ordinal) ||
                             entry.Message.Contains("Replay", StringComparison.Ordinal);
                if (!isSec) return false;
            }

            if (!string.IsNullOrWhiteSpace(filter.SearchText))
            {
                string q = filter.SearchText.Trim();
                bool hit = entry.Message.Contains(q, StringComparison.OrdinalIgnoreCase) ||
                           entry.SessionId.Contains(q, StringComparison.OrdinalIgnoreCase) ||
                           entry.Category.Contains(q, StringComparison.OrdinalIgnoreCase);
                if (!hit) return false;
            }

            return true;
        }

        private string AllocateUniqueSessionId(string baseId)
        {
            string candidate = baseId;
            int suffix = 2;
            while (_knownSessions.Contains(candidate))
            {
                candidate = $"{baseId} #{suffix}";
                suffix++;
            }
            _knownSessions.Add(candidate);
            return candidate;
        }

        private void LoadFromDisk()
        {
            try
            {
                if (!Directory.Exists(_logDirectory)) return;

                var cutoffDate = DateOnly.FromDateTime(_now().DateTime).AddDays(-MaxRetentionDays);
                var files = Directory.GetFiles(_logDirectory, "activity-*.jsonl")
                    .OrderBy(f => f, StringComparer.OrdinalIgnoreCase);

                var loaded = new List<(ActivityLogEntry Entry, int Order)>();
                int order = 0;
                foreach (var file in files)
                {
                    string stem = Path.GetFileNameWithoutExtension(file);
                    if (stem.Length == "activity-yyyy-MM-dd".Length &&
                        DateOnly.TryParseExact(stem.AsSpan("activity-".Length), "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var fileDate) &&
                        fileDate < cutoffDate)
                    {
                        continue;
                    }

                    foreach (var line in File.ReadLines(file))
                    {
                        if (string.IsNullOrWhiteSpace(line)) continue;
                        try
                        {
                            var rec = JsonSerializer.Deserialize<StoredLogRecord>(line);
                            if (rec == null) continue;
                            var entry = new ActivityLogEntry(
                                rec.Timestamp,
                                string.IsNullOrWhiteSpace(rec.SessionId) ? "Host" : rec.SessionId,
                                string.IsNullOrWhiteSpace(rec.Category) ? "SYS" : rec.Category,
                                rec.Message ?? string.Empty);
                            loaded.Add((entry, order++));
                            _knownSessions.Add(entry.SessionId);
                        }
                        catch { }
                    }
                }

                _entries.AddRange(
                    loaded.OrderByDescending(x => x.Entry.Timestamp)
                          .ThenByDescending(x => x.Order)
                          .Take(MaxInMemoryEntries)
                          .Select(x => x.Entry));
            }
            catch { }
        }

        private void AppendEntryToDisk(ActivityLogEntry entry)
        {
            try
            {
                Directory.CreateDirectory(_logDirectory);
                string fileName = $"activity-{entry.Timestamp.DateTime:yyyy-MM-dd}.jsonl";
                string fullPath = Path.Combine(_logDirectory, fileName);
                var rec = new StoredLogRecord
                {
                    Timestamp = entry.Timestamp,
                    SessionId = entry.SessionId,
                    Category = entry.Category,
                    Message = entry.Message
                };
                string jsonLine = JsonSerializer.Serialize(rec) + Environment.NewLine;
                File.AppendAllText(fullPath, jsonLine, Encoding.UTF8);
            }
            catch { }
        }

        private static string FormatText(IReadOnlyList<ActivityLogEntry> entries, LogFilterCriteria filter, DateTime exportedAt)
        {
            var sb = new StringBuilder();
            sb.AppendLine("# Pro PC Remote Activity Log Export");
            sb.AppendLine($"# Exported: {exportedAt:yyyy-MM-dd HH:mm:ss}");
            sb.AppendLine($"# Date Filter: {(filter.Date.HasValue ? filter.Date.Value.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) : "All Dates")}");
            sb.AppendLine($"# Time Filter: {(filter.FromTime.HasValue ? filter.FromTime.Value.ToString(@"hh\:mm\:ss") : "00:00:00")} - {(filter.ToTime.HasValue ? filter.ToTime.Value.ToString(@"hh\:mm\:ss") : "23:59:59")}");
            sb.AppendLine($"# Session Filter: {(string.IsNullOrWhiteSpace(filter.SessionId) ? "All Sessions" : filter.SessionId)}");
            sb.AppendLine($"# Category: {filter.Category} | Search: {(string.IsNullOrWhiteSpace(filter.SearchText) ? "(none)" : filter.SearchText)}");
            sb.AppendLine($"# Entries: {entries.Count}");
            sb.AppendLine(new string('-', 72));
            foreach (var entry in entries)
                sb.AppendLine(entry.FormattedLine);
            return sb.ToString();
        }

        private static string FormatCsv(IReadOnlyList<ActivityLogEntry> entries)
        {
            var sb = new StringBuilder();
            sb.AppendLine("Timestamp,Date,Time,Session,Category,Message");
            foreach (var entry in entries)
            {
                var dt = entry.Timestamp.DateTime;
                sb.Append(CsvEscape(entry.Timestamp.ToString("o", CultureInfo.InvariantCulture))).Append(',');
                sb.Append(CsvEscape(dt.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture))).Append(',');
                sb.Append(CsvEscape(dt.ToString("HH:mm:ss", CultureInfo.InvariantCulture))).Append(',');
                sb.Append(CsvEscape(entry.SessionId)).Append(',');
                sb.Append(CsvEscape(entry.Category)).Append(',');
                sb.AppendLine(CsvEscape(entry.Message));
            }
            return sb.ToString();
        }

        private static string CsvEscape(string value)
        {
            if (value.Contains('"') || value.Contains(',') || value.Contains('\n') || value.Contains('\r'))
                return $"\"{value.Replace("\"", "\"\"")}\"";
            return value;
        }

        private static string SanitizeLabel(string? raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return "Host";
            var sb = new StringBuilder(24);
            foreach (char ch in raw.Trim())
            {
                if (sb.Length >= 24) break;
                if (char.IsControl(ch) || ch == '[' || ch == ']') continue;
                sb.Append(ch);
            }
            string res = sb.ToString().Trim();
            return string.IsNullOrWhiteSpace(res) ? "Host" : res;
        }

        private static string SanitizeFileToken(string raw)
        {
            var invalid = Path.GetInvalidFileNameChars();
            var sb = new StringBuilder(24);
            foreach (char ch in raw)
            {
                if (sb.Length >= 24) break;
                if (invalid.Contains(ch) || ch == ' ' || ch == '·' || ch == ':')
                {
                    if (sb.Length > 0 && sb[^1] != '_') sb.Append('_');
                    continue;
                }
                sb.Append(ch);
            }
            return sb.ToString().Trim('_');
        }
    }
}
