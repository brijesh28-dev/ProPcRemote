using System;
using System.IO;
using System.Linq;
using ProPcRemote.Backend;

namespace ProPcRemote.Tests
{
    public class ActivityLogStoreTests : IDisposable
    {
        private readonly string _tempDir;

        public ActivityLogStoreTests()
        {
            _tempDir = Path.Combine(Path.GetTempPath(), "ProPcRemote_LogTests_" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(_tempDir);
        }

        public void Dispose()
        {
            try { Directory.Delete(_tempDir, recursive: true); } catch { }
        }

        [Fact]
        public void AddAndReload_PersistsEntriesAcrossDailyJsonlFiles()
        {
            var now = new DateTimeOffset(2026, 12, 12, 23, 50, 15, TimeSpan.Zero);
            var store = new ActivityLogStore(_tempDir, () => now);
            string hostSession = store.StartSession("Host");
            store.Add("SYS", "Server listening on port 45556");

            now = new DateTimeOffset(2026, 12, 13, 9, 15, 30, TimeSpan.Zero);
            string phoneSession = store.StartSession("Pixel_9");
            store.Add("AUTH", "Mobile connected from 192.168.1.25");
            store.Add("CMD", "MOUSE:MOVE  ·  -");

            Assert.True(File.Exists(Path.Combine(_tempDir, "activity-2026-12-12.jsonl")));
            Assert.True(File.Exists(Path.Combine(_tempDir, "activity-2026-12-13.jsonl")));

            var reloaded = new ActivityLogStore(_tempDir, () => now);
            var all = reloaded.Query(LogFilterCriteria.All);
            Assert.Equal(3, all.Count);
            Assert.Equal("CMD", all[0].Category);
            Assert.Equal(phoneSession, all[0].SessionId);
            Assert.Equal("AUTH", all[1].Category);
            Assert.Equal("SYS", all[2].Category);
            Assert.Equal(hostSession, all[2].SessionId);
        }

        [Fact]
        public void Query_FiltersByDateTimeRangeSessionCategoryAndSearch()
        {
            var t0 = new DateTimeOffset(2026, 12, 12, 14, 10, 0, TimeSpan.FromHours(5.5));
            var current = t0;
            var store = new ActivityLogStore(_tempDir, () => current);
            string s1 = store.StartSession("Host");
            store.Add("SYS", "Bridge started");

            current = new DateTimeOffset(2026, 12, 13, 9, 5, 10, TimeSpan.FromHours(5.5));
            string s2 = store.StartSession("Pixel_9");
            store.Add("AUTH", "Mobile connected from 192.168.1.25");

            current = new DateTimeOffset(2026, 12, 13, 9, 15, 45, TimeSpan.FromHours(5.5));
            store.Add("CMD", "KEY:COPY  ·  -");

            current = new DateTimeOffset(2026, 12, 13, 11, 20, 0, TimeSpan.FromHours(5.5));
            string s3 = store.StartSession("Galaxy_S24");
            store.Add("SEC", "SAFE_MODE blocked Shutdown");

            // Date filter
            var dec13 = store.Query(new LogFilterCriteria(Date: new DateOnly(2026, 12, 13)));
            Assert.Equal(3, dec13.Count);

            // Time range inclusive of minute end (09:05 .. 09:15 includes 09:15:45)
            Assert.True(ActivityLogStore.TryParseTimeInput("09:05", isEndBoundary: false, out var fromTime));
            Assert.True(ActivityLogStore.TryParseTimeInput("09:15", isEndBoundary: true, out var toTime));
            var morning = store.Query(new LogFilterCriteria(
                Date: new DateOnly(2026, 12, 13),
                FromTime: fromTime,
                ToTime: toTime));
            Assert.Equal(2, morning.Count);

            // Session filter
            var s2Only = store.Query(new LogFilterCriteria(SessionId: s2));
            Assert.Equal(2, s2Only.Count);
            Assert.All(s2Only, e => Assert.Equal(s2, e.SessionId));

            // Category + search
            var secBlocked = store.Query(new LogFilterCriteria(Category: "SEC", SearchText: "shutdown"));
            Assert.Single(secBlocked);
            Assert.Equal(s3, secBlocked[0].SessionId);

            // Distinct dates and sessions
            var dates = store.GetDistinctDates();
            Assert.Equal(new[] { new DateOnly(2026, 12, 13), new DateOnly(2026, 12, 12) }, dates);

            var sessions = store.GetDistinctSessions();
            Assert.Equal(new[] { s3, s2, s1 }, sessions);
        }

        [Fact]
        public void Query_SupportsOvernightTimeRangeWrap()
        {
            var current = new DateTimeOffset(2026, 12, 12, 23, 30, 0, TimeSpan.Zero);
            var store = new ActivityLogStore(_tempDir, () => current);
            store.StartSession("Host");
            store.Add("AUTH", "Late night connect");

            current = new DateTimeOffset(2026, 12, 13, 0, 45, 0, TimeSpan.Zero);
            store.Add("CMD", "KEY:PASTE  ·  -");

            current = new DateTimeOffset(2026, 12, 13, 12, 0, 0, TimeSpan.Zero);
            store.Add("SYS", "Noon heartbeat");

            Assert.True(ActivityLogStore.TryParseTimeInput("23:00", isEndBoundary: false, out var fromTime));
            Assert.True(ActivityLogStore.TryParseTimeInput("01:00", isEndBoundary: true, out var toTime));

            var overnight = store.Query(new LogFilterCriteria(FromTime: fromTime, ToTime: toTime));
            Assert.Equal(2, overnight.Count);
            Assert.DoesNotContain(overnight, e => e.Message.Contains("Noon"));
        }

        [Fact]
        public void ExportFiltered_WritesFormattedTextAndCsvFilesWithMetadata()
        {
            var now = new DateTimeOffset(2026, 12, 13, 9, 30, 0, TimeSpan.Zero);
            var store = new ActivityLogStore(_tempDir, () => now);
            string s1 = store.StartSession("Pixel 9");
            store.Add("AUTH", "Mobile connected from 10.0.0.5");

            var filter = new LogFilterCriteria(
                Date: new DateOnly(2026, 12, 13),
                FromTime: new TimeSpan(9, 0, 0),
                ToTime: new TimeSpan(9, 59, 59),
                SessionId: s1,
                Category: "AUTH");

            string txtPath = Path.Combine(_tempDir, "export.txt");
            int writtenTxt = store.ExportFiltered(txtPath, filter);
            Assert.Equal(1, writtenTxt);
            string txt = File.ReadAllText(txtPath);
            Assert.Contains("Date Filter: 2026-12-13", txt);
            Assert.Contains($"Session Filter: {s1}", txt);
            Assert.Contains("Mobile connected from 10.0.0.5", txt);

            string csvPath = Path.Combine(_tempDir, "export.csv");
            int writtenCsv = store.ExportFiltered(csvPath, filter);
            Assert.Equal(1, writtenCsv);
            string csv = File.ReadAllText(csvPath);
            Assert.Contains("Timestamp,Date,Time,Session,Category,Message", csv);
            Assert.Contains("Mobile connected from 10.0.0.5", csv);

            string suggested = ActivityLogStore.BuildSuggestedFileName(filter, now.LocalDateTime);
            Assert.Contains("2026-12-13", suggested);
            Assert.EndsWith(".txt", suggested);
        }

        [Fact]
        public void Clear_RemovesMemoryAndPersistedJsonlFiles()
        {
            var now = new DateTimeOffset(2026, 12, 13, 9, 0, 0, TimeSpan.Zero);
            var store = new ActivityLogStore(_tempDir, () => now);
            store.StartSession("Host");
            store.Add("SYS", "Started");

            Assert.NotEmpty(Directory.GetFiles(_tempDir, "activity-*.jsonl"));
            store.Clear();

            Assert.Empty(store.Query(LogFilterCriteria.All));
            Assert.Empty(Directory.GetFiles(_tempDir, "activity-*.jsonl"));
        }
    }
}
