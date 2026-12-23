using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using ProPcRemote.Backend;

namespace ProPcRemote
{
    public sealed record PairedDeviceViewItem(string DeviceId, string DeviceName, string Subtitle);
    public sealed record LogFilterChoice(string Label, string? Value)
    {
        public override string ToString() => Label;
    }

    public partial class MainWindow : Window
    {
        private readonly NetworkServer _server = new(policyStore: ThemeManager.PolicyStore);
        private readonly ActivityLogStore _logStore = new();
        private readonly ObservableCollection<string> _visibleLogs = new();
        private readonly TextBlock[] _pinDigits;
        private readonly DispatcherTimer _localTelemetryTimer;
        private readonly DispatcherTimer _pinCountdownTimer;

        private System.Windows.Forms.NotifyIcon? _tray;
        private System.Windows.Forms.ToolStripMenuItem? _trayPinItem;
        private System.Windows.Forms.ToolStripMenuItem? _traySafeModeItem;
        private Icon? _trayIcon;
        private bool _realClose;
        private bool _isClientConnected;
        private bool _isPollingLocalTelemetry;
        private bool _initializingUi = true;
        private bool _updatingLogFilters;
        private int _activeNavIndex;
        private string _logFilter = "ALL";
        private string? _selectedLogDate;
        private string? _selectedLogSession;
        private Storyboard? _pulseAnim;

        public MainWindow()
        {
            InitializeComponent();

            _pinDigits = new[] { PinDigit0, PinDigit1, PinDigit2, PinDigit3, PinDigit4, PinDigit5 };
            LogList.ItemsSource = _visibleLogs;

            string hostname = Dns.GetHostName();
            string ip = GetPrimaryIp();

            DashHostname.Text = hostname;
            DashIp.Text = ip;
            SideHostname.Text = hostname;
            SideIp.Text = ip;
            RefreshLocalIpChips();
            FooterStatus.Text = $"Server starting on {ip}:45556…";

            SetupTray();
            ApplyStartWithWindowsSetting();
            LoadSecurityPolicyCheckboxes();
            ApplyThemeVisuals();

            _pulseAnim = (Storyboard)FindResource("PulseAnim");

            _server.RequirePinApproval = ThemeManager.RequirePinApproval;
            _server.OnPairApprovalRequested = PromptPairApprovalAsync;
            _server.OnLogMessage += s => Dispatcher.Invoke(() => AddLog($"SYS   {s}"));
            _server.OnClientConnected += id =>
            {
                OnConnected(id);
                Dispatcher.Invoke(RefreshPairedDevicesUi);
            };
            _server.OnDeviceSessionConnected += (deviceName, ip) => Dispatcher.BeginInvoke(() =>
            {
                _tray?.ShowBalloonTip(
                    2500,
                    "Pro PC Remote",
                    $"{deviceName} ({ip}) connected.",
                    System.Windows.Forms.ToolTipIcon.Info);
            });
            _server.OnClientDisconnected += OnDisconnected;
            _server.OnCommandReceived += OnCommand;
            _server.OnTelemetryReceived += UpdateTelemetry;
            _server.OnPinChanged += pin => Dispatcher.Invoke(() => DisplayPin(pin));
            _server.Transfers.TransfersUpdated += () => Dispatcher.BeginInvoke(RefreshTransfersUi);
            _server.Start();
            RefreshPairedDevicesUi();
            RefreshTransfersUi();
            LoadTransferPrefsUi();

            SetOffline();
            RefreshLogFilterDropdowns();
            ApplyLogFilter();
            NavDashboard_Click(this, new RoutedEventArgs());

            _localTelemetryTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(3) };
            _localTelemetryTimer.Tick += async (_, _) => await PollLocalTelemetryAsync();
            _localTelemetryTimer.Start();

            _pinCountdownTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
            _pinCountdownTimer.Tick += (_, _) => UpdatePinCountdown();
            _pinCountdownTimer.Start();

            Loaded += async (_, _) => await PollLocalTelemetryAsync();
            SourceInitialized += (_, _) =>
            {
                WindowTitleBarTheme.Apply(this, ThemeManager.CurrentTheme);
                HwndSource.FromHwnd(new WindowInteropHelper(this).Handle)?.AddHook(WndProc);
            };

            if (Environment.GetCommandLineArgs().Contains("--minimized"))
            {
                Loaded += (_, _) =>
                {
                    Hide();
                    _tray?.ShowBalloonTip(
                        2000,
                        "Pro PC Remote",
                        "Running in the background. Double-click the tray icon to open.",
                        System.Windows.Forms.ToolTipIcon.Info);
                };
            }

            _initializingUi = false;
        }

        // ─────────────────────────────────────────────────────────────────
        // Navigation
        // ─────────────────────────────────────────────────────────────────

        private void NavDashboard_Click(object s, RoutedEventArgs e) => SwitchPanel(0);
        private void NavTransfers_Click(object s, RoutedEventArgs e) => SwitchPanel(1);
        private void NavActivity_Click(object s, RoutedEventArgs e) => SwitchPanel(2);
        private void NavSettings_Click(object s, RoutedEventArgs e) => SwitchPanel(3);

        private void SwitchPanel(int idx)
        {
            _activeNavIndex = idx;
            PanelDashboard.Visibility = idx == 0 ? Visibility.Visible : Visibility.Collapsed;
            PanelTransfers.Visibility = idx == 1 ? Visibility.Visible : Visibility.Collapsed;
            PanelActivity.Visibility = idx == 2 ? Visibility.Visible : Visibility.Collapsed;
            PanelSettings.Visibility = idx == 3 ? Visibility.Visible : Visibility.Collapsed;
            SetNavHighlight(idx);
        }

        private void SetNavHighlight(int idx)
        {
            var navButtons = new[] { NavDashboard, NavTransfers, NavActivity, NavSettings };
            var labels = new[] { NavDashLbl, NavTransfersLbl, NavActivityLbl, NavSettingsLbl };
            var activeBg = ResolveBrush("IsoNavActiveBg", System.Windows.Media.Brushes.Transparent);
            var textPrimary = ResolveBrush("IsoTextPrimary", System.Windows.Media.Brushes.White);
            var textSecondary = ResolveBrush("IsoTextSecondary", System.Windows.Media.Brushes.Gray);

            for (int i = 0; i < navButtons.Length; i++)
            {
                bool active = i == idx;
                navButtons[i].Background = active ? activeBg : System.Windows.Media.Brushes.Transparent;
                navButtons[i].BorderBrush = System.Windows.Media.Brushes.Transparent;
                navButtons[i].BorderThickness = new Thickness(0);
                labels[i].Foreground = active ? textPrimary : textSecondary;
            }
        }

        // ─────────────────────────────────────────────────────────────────
        // Theme Switching
        // ─────────────────────────────────────────────────────────────────

        private void SidebarTheme_Click(object s, RoutedEventArgs e)
        {
            var next = ThemeManager.CurrentTheme == AppThemeMode.Dark
                ? AppThemeMode.Light
                : AppThemeMode.Dark;
            ThemeManager.ApplyTheme(next);
            ApplyThemeVisuals();
        }

        private void ThemeDark_Click(object s, RoutedEventArgs e)
        {
            ThemeManager.ApplyTheme(AppThemeMode.Dark);
            ApplyThemeVisuals();
        }

        private void ThemeLight_Click(object s, RoutedEventArgs e)
        {
            ThemeManager.ApplyTheme(AppThemeMode.Light);
            ApplyThemeVisuals();
        }

        private void ApplyThemeVisuals()
        {
            bool isDark = ThemeManager.CurrentTheme == AppThemeMode.Dark;
            SidebarThemeIcon.Text = isDark ? "☀" : "🌙";
            SidebarThemeText.Text = isDark ? "Switch to Light" : "Switch to Dark";

            ThemeDarkBtn.Style = (Style)FindResource(isDark ? "IsoPrimaryButton" : "IsoSecondaryButton");
            ThemeLightBtn.Style = (Style)FindResource(isDark ? "IsoSecondaryButton" : "IsoPrimaryButton");

            SetNavHighlight(_activeNavIndex);
            ApplyBridgeStateBrushes(online: _isClientConnected);
            WindowTitleBarTheme.Apply(this, ThemeManager.CurrentTheme);
        }

        // ─────────────────────────────────────────────────────────────────
        // Server events, Pairing Approval & Local Telemetry
        // ─────────────────────────────────────────────────────────────────

        private async Task<bool> PromptPairApprovalAsync(PendingPairRequest req)
        {
            return await Dispatcher.InvokeAsync(() =>
            {
                ShowWindow();
                var result = System.Windows.MessageBox.Show(
                    $"A device is requesting to pair with this PC using your 6-digit PIN:\n\n" +
                    $"Device: {req.DeviceName}\n" +
                    $"IP: {req.RemoteIp}\n" +
                    $"ID: {req.DeviceId[..Math.Min(12, req.DeviceId.Length)]}…\n" +
                    (string.IsNullOrEmpty(req.SasCode) ? "" : $"Security Code (confirm match on phone): {req.SasCode}\n") +
                    $"\nAllow this device to control your PC?",
                    "Approve New Device Pairing",
                    MessageBoxButton.YesNo,
                    MessageBoxImage.Question);
                return result == MessageBoxResult.Yes;
            });
        }

        private async Task PollLocalTelemetryAsync()
        {
            if (!IsVisible || _isClientConnected || _isPollingLocalTelemetry) return;
            _isPollingLocalTelemetry = true;
            try
            {
                string json = await Task.Run(SystemInfoProvider.GetInfoJson);
                UpdateTelemetry(json);
            }
            catch { }
            finally
            {
                _isPollingLocalTelemetry = false;
            }
        }

        private void OnConnected(string ip)
        {
            Dispatcher.Invoke(() =>
            {
                _isClientConnected = true;
                var paired = _server.PairedDevice;
                string deviceLabel = paired != null && !string.IsNullOrWhiteSpace(paired.DeviceName)
                    ? paired.DeviceName
                    : "Android device";
                DeviceName.Text = deviceLabel;
                DeviceIp.Text = $"Encrypted session active · {ip} · TCP :{_server.ActiveTcpPort}";
                DisconnectSessionBtn.Visibility = Visibility.Visible;
                SetOnline(ip);
                _logStore.StartSession(paired != null && !string.IsNullOrWhiteSpace(paired.DeviceName) ? paired.DeviceName : ip);
                AddLog($"AUTH  Mobile connected from {ip}");
            });
        }

        private void OnDisconnected(string ip)
        {
            Dispatcher.Invoke(() =>
            {
                _isClientConnected = false;
                DeviceName.Text = "No device connected";
                DeviceIp.Text = "Waiting for Android companion on local Wi-Fi or hotspot…";
                DisconnectSessionBtn.Visibility = Visibility.Collapsed;
                SetOffline();
                AddLog($"AUTH  Mobile disconnected: {ip}");
                _logStore.StartSession("Host");
                RefreshLogFilterDropdowns();
            });
        }

        private void OnCommand(string action, string detail)
        {
            Dispatcher.Invoke(() => AddLog($"CMD   {action}  ·  {detail}"));
        }

        public void UpdateTelemetry(string json)
        {
            Dispatcher.Invoke(() =>
            {
                try
                {
                    using var doc = JsonDocument.Parse(json);
                    var root = doc.RootElement;

                    if (root.TryGetProperty("cpu", out var cpu))
                    {
                        double v = cpu.GetDouble();
                        CpuValue.Text = $"{v:F1}%";
                        CpuBar.Value = Math.Clamp(v, 0, 100);
                        CpuBar.Foreground = GetLoadBrush(v);
                    }
                    if (root.TryGetProperty("ramPercent", out var ram))
                    {
                        double v = ram.GetDouble();
                        RamValue.Text = $"{v:F1}%";
                        RamBar.Value = Math.Clamp(v, 0, 100);
                        RamBar.Foreground = GetLoadBrush(v);

                        if (root.TryGetProperty("ramUsedGb", out var used) &&
                            root.TryGetProperty("ramTotalGb", out var total))
                        {
                            RamSubText.Text = $"{used.GetDouble():F1} / {total.GetDouble():F1} GB";
                        }
                    }
                    if (root.TryGetProperty("drives", out var drives) && drives.GetArrayLength() > 0)
                    {
                        var d = drives[0];
                        double total = d.GetProperty("totalGb").GetDouble();
                        double free = d.GetProperty("freeGb").GetDouble();
                        double usePct = total > 0 ? (total - free) / total * 100 : 0;
                        DiskValue.Text = $"{usePct:F0}%";
                        DiskBar.Value = Math.Clamp(usePct, 0, 100);
                        DiskBar.Foreground = GetLoadBrush(usePct);
                        DiskSubText.Text = $"{free:F0} GB free of {total:F0} GB";
                    }
                    if (root.TryGetProperty("gpuPercent", out var gpu))
                    {
                        double gv = gpu.GetDouble();
                        bool hasBat = root.TryGetProperty("hasBattery", out var hb) && hb.GetBoolean();
                        if (hasBat && root.TryGetProperty("batteryPercent", out var bat))
                        {
                            bool charging = root.TryGetProperty("isCharging", out var ch) && ch.GetBoolean();
                            int bp = bat.GetInt32();
                            GpuValue.Text = $"{gv:F0}%";
                            GpuSubText.Text = $"Battery {bp}%{(charging ? " ⚡" : "")}";
                        }
                        else
                        {
                            GpuValue.Text = $"{gv:F1}%";
                            GpuSubText.Text = "Graphics & AC power";
                        }
                        GpuBar.Value = Math.Clamp(gv, 0, 100);
                        GpuBar.Foreground = GetLoadBrush(gv);
                    }
                    if (root.TryGetProperty("volumePercent", out var vol))
                    {
                        int vp = vol.GetInt32();
                        bool muted = root.TryGetProperty("isMuted", out var m) && m.GetBoolean();
                        VolumeBadgeText.Text = vp >= 0 ? (muted ? $"Vol {vp}% (Muted)" : $"Vol {vp}%") : "Vol —";
                    }
                    if (root.TryGetProperty("activeWindowTitle", out var win))
                    {
                        string title = win.GetString() ?? "";
                        ActiveWindowLabel.Text = string.IsNullOrWhiteSpace(title) ? "Local machine identity" : $"Active: {title}";
                    }
                    if (root.TryGetProperty("ips", out var ips) && ips.GetArrayLength() > 0)
                    {
                        string primary = ips[0].GetString() ?? DashIp.Text;
                        DashIp.Text = primary;
                        SideIp.Text = primary;
                        RefreshLocalIpChips();
                    }
                }
                catch { }
            });
        }

        private void RefreshLocalIpChips()
        {
            LocalIpChips.ItemsSource = _server.LocalIps;
        }

        private void CopyIpChip_Click(object s, RoutedEventArgs e)
        {
            if (s is System.Windows.Controls.Button btn && btn.Content is string ip)
            {
                System.Windows.Clipboard.SetText(ip);
                FooterStatus.Text = $"Copied IP {ip} to clipboard.";
            }
        }

        private void PauseServer_Click(object s, RoutedEventArgs e)
        {
            bool nextPaused = !_server.IsPaused;
            _server.SetPaused(nextPaused);
            PauseServerBtn.Content = nextPaused ? "Resume Bridge" : "Pause Bridge";
            if (nextPaused)
            {
                BrandStatus.Text = "Paused";
                StatusBadgeTxt.Text = "●  PAUSED";
                FooterStatus.Text = "Bridge paused — incoming connections rejected.";
            }
            else if (!_isClientConnected)
            {
                SetOffline();
            }
        }

        private void DisconnectSession_Click(object s, RoutedEventArgs e)
        {
            _server.DisconnectActiveClients();
            AddLog("AUTH  Active session disconnected by PC host.");
        }

        // ─────────────────────────────────────────────────────────────────
        // Status & Visual Helpers
        // ─────────────────────────────────────────────────────────────────

        private void SetOnline(string ip)
        {
            _pulseAnim?.Begin(this, true);
            BrandStatus.Text = $"Connected · {ip}";
            StatusBadgeTxt.Text = "●  ONLINE";
            FooterStatus.Text = $"Encrypted bridge active · {ip}";
            ApplyBridgeStateBrushes(online: true);
        }

        private void SetOffline()
        {
            _pulseAnim?.Stop(this);
            BrandStatus.Text = _server.IsPaused ? "Paused" : "Listening…";
            StatusBadgeTxt.Text = _server.IsPaused ? "●  PAUSED" : "●  LISTENING";
            FooterStatus.Text = $"Server listening · {GetPrimaryIp()}:{_server.ActiveTcpPort}";
            ApplyBridgeStateBrushes(online: false);
        }

        private void ApplyBridgeStateBrushes(bool online)
        {
            var statusBrush = ResolveBrush(online ? "IsoGreen" : "IsoAmber", System.Windows.Media.Brushes.Orange);
            var badgeBg = ResolveBrush(online ? "IsoGreenBg" : "IsoAmberBg", System.Windows.Media.Brushes.Transparent);
            var badgeBorder = ResolveBrush(online ? "IsoGreenBorder" : "IsoAmberBorder", System.Windows.Media.Brushes.Transparent);

            StatusDot.Fill = statusBrush;
            StatusPulse.Fill = statusBrush;
            StatusBadgeTxt.Foreground = statusBrush;
            StatusBadge.Background = badgeBg;
            StatusBadge.BorderBrush = badgeBorder;

            HeroBridgePath.Stroke = statusBrush;
            HeroNode1.Fill = statusBrush;
            HeroNode2.Fill = statusBrush;
            HeroNode3.Fill = statusBrush;
            HeroPcLed.Fill = statusBrush;
            HeroPhoneLed.Fill = statusBrush;
        }

        private System.Windows.Media.Brush GetLoadBrush(double pct)
        {
            if (pct >= 85) return ResolveBrush("IsoDanger", System.Windows.Media.Brushes.Red);
            if (pct >= 65) return ResolveBrush("IsoAmber", System.Windows.Media.Brushes.Orange);
            return ResolveBrush("IsoPrimary", System.Windows.Media.Brushes.WhiteSmoke);
        }

        private System.Windows.Media.Brush ResolveBrush(string key, System.Windows.Media.Brush fallback) =>
            TryFindResource(key) as System.Windows.Media.Brush ?? fallback;

        // ─────────────────────────────────────────────────────────────────
        // Logs with Persistent Storage, Date/Time/Session Filter & Export
        // ─────────────────────────────────────────────────────────────────

        private void AddLog(string msg)
        {
            var (category, body) = SplitCategoryAndMessage(msg);
            _logStore.Add(category, body);
            RefreshLogFilterDropdowns();
            ApplyLogFilter();
        }

        private static (string Category, string Message) SplitCategoryAndMessage(string raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return ("SYS", string.Empty);
            string[] prefixes = { "UNINST ", "AUTH  ", "CMD   ", "SYS   ", "SEC   ", "QR    ", "SET   " };
            foreach (var prefix in prefixes)
            {
                if (raw.StartsWith(prefix, StringComparison.Ordinal))
                {
                    return (prefix.Trim(), raw.Substring(prefix.Length).TrimStart());
                }
            }
            return ("SYS", raw.Trim());
        }

        private LogFilterCriteria BuildCurrentLogFilter()
        {
            DateOnly? date = null;
            if (!string.IsNullOrEmpty(_selectedLogDate) &&
                DateOnly.TryParseExact(_selectedLogDate, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var parsedDate))
            {
                date = parsedDate;
            }

            TimeSpan? fromTime = null;
            string rawFrom = LogFromTimeBox?.Text?.Trim() ?? string.Empty;
            if (!string.IsNullOrEmpty(rawFrom))
            {
                if (ActivityLogStore.TryParseTimeInput(rawFrom, isEndBoundary: false, out var parsedFrom))
                {
                    fromTime = parsedFrom;
                    LogFromTimeBox!.BorderBrush = ResolveBrush("IsoCardBorder", System.Windows.Media.Brushes.Gray);
                }
                else
                {
                    LogFromTimeBox!.BorderBrush = ResolveBrush("IsoDanger", System.Windows.Media.Brushes.Red);
                }
            }
            else if (LogFromTimeBox != null)
            {
                LogFromTimeBox.BorderBrush = ResolveBrush("IsoCardBorder", System.Windows.Media.Brushes.Gray);
            }

            TimeSpan? toTime = null;
            string rawTo = LogToTimeBox?.Text?.Trim() ?? string.Empty;
            if (!string.IsNullOrEmpty(rawTo))
            {
                if (ActivityLogStore.TryParseTimeInput(rawTo, isEndBoundary: true, out var parsedTo))
                {
                    toTime = parsedTo;
                    LogToTimeBox!.BorderBrush = ResolveBrush("IsoCardBorder", System.Windows.Media.Brushes.Gray);
                }
                else
                {
                    LogToTimeBox!.BorderBrush = ResolveBrush("IsoDanger", System.Windows.Media.Brushes.Red);
                }
            }
            else if (LogToTimeBox != null)
            {
                LogToTimeBox.BorderBrush = ResolveBrush("IsoCardBorder", System.Windows.Media.Brushes.Gray);
            }

            string query = LogSearchBox?.Text?.Trim() ?? string.Empty;
            return new LogFilterCriteria(
                Date: date,
                FromTime: fromTime,
                ToTime: toTime,
                SessionId: _selectedLogSession,
                Category: _logFilter,
                SearchText: string.IsNullOrEmpty(query) ? null : query);
        }

        private void RefreshLogFilterDropdowns()
        {
            if (LogDateFilter == null || LogSessionFilter == null) return;
            _updatingLogFilters = true;
            try
            {
                var today = DateOnly.FromDateTime(DateTime.Now);
                var dateItems = new List<LogFilterChoice> { new("All Dates", null) };
                foreach (var d in _logStore.GetDistinctDates())
                {
                    string iso = d.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
                    string label = d == today ? $"{iso} (Today)" : iso;
                    dateItems.Add(new LogFilterChoice(label, iso));
                }

                LogDateFilter.ItemsSource = dateItems;
                var matchedDate = dateItems.FirstOrDefault(i => i.Value == _selectedLogDate) ?? dateItems[0];
                LogDateFilter.SelectedItem = matchedDate;
                _selectedLogDate = matchedDate.Value;

                var sessionItems = new List<LogFilterChoice> { new("All Sessions", null) };
                foreach (var sess in _logStore.GetDistinctSessions())
                {
                    sessionItems.Add(new LogFilterChoice(sess, sess));
                }

                LogSessionFilter.ItemsSource = sessionItems;
                var matchedSess = sessionItems.FirstOrDefault(i => i.Value == _selectedLogSession) ?? sessionItems[0];
                LogSessionFilter.SelectedItem = matchedSess;
                _selectedLogSession = matchedSess.Value;
            }
            finally
            {
                _updatingLogFilters = false;
            }
        }

        private void ApplyLogFilter()
        {
            var filter = BuildCurrentLogFilter();
            var filtered = _logStore.Query(filter);

            _visibleLogs.Clear();
            foreach (var entry in filtered)
                _visibleLogs.Add(entry.FormattedLine);

            int total = _logStore.TotalCount;
            LogCountText.Text = _visibleLogs.Count == total
                ? (total == 1 ? "1 event recorded · Auto-saved" : $"{total} events recorded · Auto-saved")
                : $"{_visibleLogs.Count} of {total} events shown · Auto-saved";
        }

        private void LogFilter_Click(object s, RoutedEventArgs e)
        {
            if (s is not System.Windows.Controls.Button btn || btn.Tag is not string tag) return;
            _logFilter = tag;
            var allBtns = new[] { FilterAllBtn, FilterAuthBtn, FilterCmdBtn, FilterSecBtn };
            foreach (var b in allBtns)
                b.Style = (Style)FindResource(ReferenceEquals(b, btn) ? "IsoPrimaryButton" : "IsoSecondaryButton");
            ApplyLogFilter();
        }

        private void LogSearchBox_TextChanged(object s, TextChangedEventArgs e)
        {
            if (LogSearchPlaceholder != null)
                LogSearchPlaceholder.Visibility = string.IsNullOrEmpty(LogSearchBox.Text) ? Visibility.Visible : Visibility.Collapsed;
            ApplyLogFilter();
        }

        private void LogTimeFilter_TextChanged(object s, TextChangedEventArgs e)
        {
            if (LogFromTimePlaceholder != null)
                LogFromTimePlaceholder.Visibility = string.IsNullOrEmpty(LogFromTimeBox.Text) ? Visibility.Visible : Visibility.Collapsed;
            if (LogToTimePlaceholder != null)
                LogToTimePlaceholder.Visibility = string.IsNullOrEmpty(LogToTimeBox.Text) ? Visibility.Visible : Visibility.Collapsed;
            ApplyLogFilter();
        }

        private void LogDateFilter_SelectionChanged(object s, SelectionChangedEventArgs e)
        {
            if (_updatingLogFilters) return;
            _selectedLogDate = (LogDateFilter.SelectedItem as LogFilterChoice)?.Value;
            ApplyLogFilter();
        }

        private void LogSessionFilter_SelectionChanged(object s, SelectionChangedEventArgs e)
        {
            if (_updatingLogFilters) return;
            _selectedLogSession = (LogSessionFilter.SelectedItem as LogFilterChoice)?.Value;
            ApplyLogFilter();
        }

        private void ResetLogFilters_Click(object s, RoutedEventArgs e)
        {
            _updatingLogFilters = true;
            try
            {
                _logFilter = "ALL";
                _selectedLogDate = null;
                _selectedLogSession = null;

                var allBtns = new[] { FilterAllBtn, FilterAuthBtn, FilterCmdBtn, FilterSecBtn };
                foreach (var b in allBtns)
                    b.Style = (Style)FindResource(ReferenceEquals(b, FilterAllBtn) ? "IsoPrimaryButton" : "IsoSecondaryButton");

                LogSearchBox.Text = string.Empty;
                LogFromTimeBox.Text = string.Empty;
                LogToTimeBox.Text = string.Empty;
                if (LogDateFilter.Items.Count > 0) LogDateFilter.SelectedIndex = 0;
                if (LogSessionFilter.Items.Count > 0) LogSessionFilter.SelectedIndex = 0;
            }
            finally
            {
                _updatingLogFilters = false;
            }
            ApplyLogFilter();
        }

        private void ClearLog_Click(object s, RoutedEventArgs e)
        {
            if (_logStore.TotalCount == 0) return;
            var confirm = System.Windows.MessageBox.Show(
                "Clear all saved activity logs from disk and view?",
                "Clear Activity Logs",
                MessageBoxButton.YesNo,
                MessageBoxImage.Warning);
            if (confirm != MessageBoxResult.Yes) return;

            _logStore.Clear();
            RefreshLogFilterDropdowns();
            ApplyLogFilter();
        }

        private void OpenLogsFolder_Click(object s, RoutedEventArgs e)
        {
            try
            {
                Directory.CreateDirectory(_logStore.LogDirectory);
                System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(_logStore.LogDirectory) { UseShellExecute = true });
            }
            catch (Exception ex)
            {
                FooterStatus.Text = $"Unable to open logs folder: {ex.Message}";
            }
        }

        private void ExportLog_Click(object s, RoutedEventArgs e)
        {
            var filter = BuildCurrentLogFilter();
            if (_visibleLogs.Count == 0)
            {
                FooterStatus.Text = "No matching log lines to save.";
                return;
            }

            Directory.CreateDirectory(_logStore.LogDirectory);
            using var dlg = new System.Windows.Forms.SaveFileDialog
            {
                InitialDirectory = _logStore.LogDirectory,
                FileName = ActivityLogStore.BuildSuggestedFileName(filter, DateTime.Now),
                Filter = "Text Files (*.txt)|*.txt|Log Files (*.log)|*.log|CSV Files (*.csv)|*.csv"
            };
            if (dlg.ShowDialog() == System.Windows.Forms.DialogResult.OK)
            {
                int count = _logStore.ExportFiltered(dlg.FileName, filter);
                FooterStatus.Text = $"Saved {count} filtered log line(s) to {Path.GetFileName(dlg.FileName)}.";
            }
        }

        private async void CopyLog_Click(object s, RoutedEventArgs e)
        {
            await CopyLinesToClipboardAsync(_visibleLogs.ToArray());
        }

        private async void CopySelectedLog_Click(object s, RoutedEventArgs e)
        {
            var selected = LogList.SelectedItems.Cast<string>().ToArray();
            if (selected.Length == 0)
                selected = _visibleLogs.ToArray();
            await CopyLinesToClipboardAsync(selected);
        }

        private async Task CopyLinesToClipboardAsync(string[] lines)
        {
            if (lines.Length == 0)
            {
                FooterStatus.Text = "Activity log is empty.";
                return;
            }

            try
            {
                System.Windows.Clipboard.SetText(string.Join(Environment.NewLine, lines));
                CopyLogBtn.Content = "Copied!";
                FooterStatus.Text = $"Copied {lines.Length} log line(s) to clipboard.";
                await Task.Delay(1500);
                CopyLogBtn.Content = "Copy Log";
            }
            catch (Exception ex)
            {
                FooterStatus.Text = $"Clipboard error: {ex.Message}";
            }
        }

        // ─────────────────────────────────────────────────────────────────
        // System Tray (Multi-Res Tray Icon + Rich Menu)
        // ─────────────────────────────────────────────────────────────────

        private void SetupTray()
        {
            _trayIcon = LoadTrayIcon();
            _tray = new System.Windows.Forms.NotifyIcon
            {
                Icon = _trayIcon,
                Text = "Pro PC Remote — Encrypted Bridge",
                Visible = true
            };

            var menu = new System.Windows.Forms.ContextMenuStrip();
            menu.Items.Add("Show Control Deck", null, (_, _) => ShowWindow());
            menu.Items.Add("Send Files to Phone…", null, (_, _) => Dispatcher.Invoke(() =>
            {
                ShowWindow();
                SwitchPanel(1);
                SendFilesToPhone_Click(this, new RoutedEventArgs());
            }));
            menu.Items.Add("Open Receive Folder", null, (_, _) => Dispatcher.Invoke(() => OpenReceiveFolder_Click(this, new RoutedEventArgs())));
            menu.Items.Add(new System.Windows.Forms.ToolStripSeparator());
            _trayPinItem = new System.Windows.Forms.ToolStripMenuItem($"Copy PIN ({_server.CurrentPin})", null, (_, _) =>
            {
                System.Windows.Clipboard.SetText(_server.CurrentPin);
                _tray?.ShowBalloonTip(1500, "Pro PC Remote", "Pairing PIN copied to clipboard.", System.Windows.Forms.ToolTipIcon.Info);
            });
            menu.Items.Add(_trayPinItem);
            menu.Items.Add("Refresh PIN", null, (_, _) => Dispatcher.Invoke(() => _server.RefreshPin()));

            _traySafeModeItem = new System.Windows.Forms.ToolStripMenuItem("Safe Mode")
            {
                CheckOnClick = true,
                Checked = ThemeManager.SafeMode
            };
            _traySafeModeItem.CheckedChanged += (_, _) => Dispatcher.Invoke(() =>
            {
                SafeModeCheck.IsChecked = _traySafeModeItem.Checked;
            });
            menu.Items.Add(_traySafeModeItem);
            menu.Items.Add("Disconnect Phone", null, (_, _) => _server.DisconnectActiveClients());
            menu.Items.Add(new System.Windows.Forms.ToolStripSeparator());
            menu.Items.Add("Quit", null, (_, _) => { _realClose = true; Close(); });

            _tray.ContextMenuStrip = menu;
            _tray.DoubleClick += (_, _) => ShowWindow();
        }

        private static Icon LoadTrayIcon()
        {
            var resourceInfo = System.Windows.Application.GetResourceStream(
                new Uri("pack://application:,,,/Assets/ProPcRemoteTray.ico"));
            if (resourceInfo != null)
            {
                using var stream = resourceInfo.Stream;
                return new Icon(stream, System.Windows.Forms.SystemInformation.SmallIconSize);
            }
            return (Icon)System.Drawing.SystemIcons.Application.Clone();
        }

        internal void ShowWindow()
        {
            Show();
            WindowState = WindowState.Normal;
            Activate();
            _ = PollLocalTelemetryAsync();
        }

        internal void RequestRealClose()
        {
            _realClose = true;
            Close();
        }

        private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
        {
            const int WM_QUERYENDSESSION = 0x0011;
            const int WM_ENDSESSION = 0x0016;

            if (msg == WM_QUERYENDSESSION)
            {
                handled = true;
                return new IntPtr(1);
            }
            if (msg == WM_ENDSESSION && wParam != IntPtr.Zero)
            {
                _realClose = true;
                System.Windows.Application.Current.Shutdown();
            }
            return IntPtr.Zero;
        }

        private void Window_Closing(object s, System.ComponentModel.CancelEventArgs e)
        {
            if (!_realClose)
            {
                e.Cancel = true;
                Hide();
                _tray?.ShowBalloonTip(
                    2000,
                    "Pro PC Remote",
                    "Still running in the background. Double-click the tray icon to reopen.",
                    System.Windows.Forms.ToolTipIcon.Info);
            }
            else
            {
                _localTelemetryTimer.Stop();
                _pinCountdownTimer.Stop();
                _server.Stop();
                _tray?.Dispose();
                _trayIcon?.Dispose();
            }
        }

        // ─────────────────────────────────────────────────────────────────
        // PIN, Countdown, QR & Multi-Device Allowlist
        // ─────────────────────────────────────────────────────────────────

        private void UpdatePinCountdown()
        {
            _server.CheckPinExpiry();
            int sec = _server.SecondsUntilPinExpiry;
            int min = sec / 60;
            int rem = sec % 60;
            PinExpiryText.Text = $"Expires {min:D2}:{rem:D2}";
        }

        private void DisplayPin(string pin)
        {
            for (int i = 0; i < _pinDigits.Length; i++)
                _pinDigits[i].Text = i < pin.Length ? pin[i].ToString() : "—";
            if (_trayPinItem != null)
                _trayPinItem.Text = $"Copy PIN ({pin})";
            RenderQrCode();
            UpdatePinCountdown();
        }

        private void RenderQrCode()
        {
            try
            {
                string payload = _server.GetQrPayload();
                bool[,] matrix = QrMatrixGenerator.Generate(payload);
                int size = matrix.GetLength(0);
                const int quiet = 4;
                int total = size + quiet * 2;
                var wb = new System.Windows.Media.Imaging.WriteableBitmap(total, total, 96, 96, PixelFormats.Bgra32, null);
                byte[] pixels = new byte[total * total * 4];
                for (int y = 0; y < total; y++)
                {
                    for (int x = 0; x < total; x++)
                    {
                        int my = y - quiet;
                        int mx = x - quiet;
                        bool dark = mx >= 0 && my >= 0 && mx < size && my < size && matrix[my, mx];
                        int idx = (y * total + x) * 4;
                        byte v = dark ? (byte)0x00 : (byte)0xFF;
                        pixels[idx] = v;
                        pixels[idx + 1] = v;
                        pixels[idx + 2] = v;
                        pixels[idx + 3] = 0xFF;
                    }
                }
                wb.WritePixels(new Int32Rect(0, 0, total, total), pixels, total * 4, 0);
                QrCodeImage.Source = wb;
            }
            catch (Exception ex)
            {
                AddLog($"QR    Failed to render QR: {ex.Message}");
            }
        }

        private void RefreshPairedDevicesUi()
        {
            var devices = _server.PairedDevices;
            PairedDeviceText.Text = devices.Count > 0
                ? $"Paired devices ({devices.Count}/{PairingService.MaxPairedDevices})"
                : "Paired devices: None";

            PairedDevicesList.ItemsSource = devices.Select(d =>
            {
                string shortId = d.DeviceId.Length > 8 ? d.DeviceId[..8] : d.DeviceId;
                var perms = d.EffectivePermissions;
                string scope = (perms.AllowInput && perms.AllowFiles && perms.AllowPower && perms.AllowApps)
                    ? "Full access"
                    : "Media only";
                return new PairedDeviceViewItem(
                    d.DeviceId,
                    d.DeviceName,
                    $"ID {shortId} · {scope} · Paired {d.PairedAtUtc.ToLocalTime():MMM d, HH:mm}");
            }).ToList();
        }

        private void RefreshPin_Click(object s, RoutedEventArgs e)
        {
            _server.RefreshPin();
            AddLog("AUTH  Pairing PIN refreshed.");
        }

        private void CopyPin_Click(object s, RoutedEventArgs e)
        {
            System.Windows.Clipboard.SetText(_server.CurrentPin);
            FooterStatus.Text = "Pairing PIN copied to clipboard.";
        }

        private void RevokeSingleDevice_Click(object s, RoutedEventArgs e)
        {
            if (s is System.Windows.Controls.Button btn && btn.Tag is string devId)
            {
                if (_server.RevokeDevice(devId))
                {
                    RefreshPairedDevicesUi();
                    AddLog($"AUTH  Revoked paired device ({devId[..Math.Min(8, devId.Length)]}).");
                }
            }
        }

        private void RevokeDevice_Click(object s, RoutedEventArgs e)
        {
            _server.RevokePairedDevice();
            RefreshPairedDevicesUi();
            RenderQrCode();
            AddLog("AUTH  All paired devices revoked.");
        }

        // ─────────────────────────────────────────────────────────────────
        // Settings & Security Policy Handlers
        // ─────────────────────────────────────────────────────────────────

        private void LoadSecurityPolicyCheckboxes()
        {
            SafeModeCheck.IsChecked = ThemeManager.SafeMode;
            PinApprovalCheck.IsChecked = ThemeManager.RequirePinApproval;
            UserFilesOnlyCheck.IsChecked = ThemeManager.RestrictFilesToUserProfile;
            AllowInputCheck.IsChecked = ThemeManager.AllowInput;
            AllowFilesCheck.IsChecked = ThemeManager.AllowFileAccess;
            AllowPowerCheck.IsChecked = ThemeManager.AllowPowerControls;
        }

        private void SecurityPolicy_Changed(object s, RoutedEventArgs e)
        {
            if (_initializingUi) return;

            bool safe = SafeModeCheck.IsChecked == true;
            bool pinApprove = PinApprovalCheck.IsChecked == true;
            bool userFilesOnly = UserFilesOnlyCheck.IsChecked == true;
            bool allowInput = AllowInputCheck.IsChecked == true;
            bool allowFiles = AllowFilesCheck.IsChecked == true;
            bool allowPower = AllowPowerCheck.IsChecked == true;

            ThemeManager.SetSafeMode(safe);
            ThemeManager.SetRequirePinApproval(pinApprove);
            ThemeManager.SetRestrictFilesToUserProfile(userFilesOnly);
            ThemeManager.SetAllowInput(allowInput);
            ThemeManager.SetAllowFileAccess(allowFiles);
            ThemeManager.SetAllowPowerControls(allowPower);

            _server.RequirePinApproval = pinApprove;
            if (_traySafeModeItem != null) _traySafeModeItem.Checked = safe;

            AddLog($"SEC   Policy updated (SafeMode={safe}, PinApprove={pinApprove}, UserFilesOnly={userFilesOnly})");
        }

        private void RepairFirewall_Click(object s, RoutedEventArgs e)
        {
            if (InstallerService.RelaunchAsAdmin("--elevate-firewall"))
                FooterStatus.Text = "Windows Firewall rules updated for UDP :45555 and TCP :45556.";
            else
                FooterStatus.Text = "Firewall repair cancelled (admin permission declined).";
        }

        private void StartWithWindows_Changed(object s, RoutedEventArgs e)
        {
            if (_initializingUi) return;
            bool enable = StartWithWindowsCheck.IsChecked == true;
            string? exePath = System.Diagnostics.Process.GetCurrentProcess().MainModule?.FileName;
            InstallerService.SetStartWithWindows(exePath, enable);
            AddLog($"SET   Start with Windows: {enable}");
        }

        private void ApplyStartWithWindowsSetting()
        {
            StartWithWindowsCheck.IsChecked = InstallerService.IsStartWithWindowsEnabled();
            StartMinimizedCheck.IsChecked = InstallerService.IsStartMinimizedEnabled();
        }

        private void StartMinimized_Changed(object s, RoutedEventArgs e)
        {
            if (_initializingUi) return;
            bool enabled = StartMinimizedCheck.IsChecked == true;
            string? exePath = System.Diagnostics.Process.GetCurrentProcess().MainModule?.FileName;
            if (exePath != null)
            {
                using var key = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(
                    @"SOFTWARE\Microsoft\Windows\CurrentVersion\Run", writable: true);
                if (key != null && (key.GetValue("ProPcRemote") != null || key.GetValue("Pro PC Remote") != null))
                {
                    string newVal = enabled ? $"\"{exePath}\" --minimized" : $"\"{exePath}\"";
                    key.SetValue("ProPcRemote", newVal);
                    key.DeleteValue("Pro PC Remote", throwOnMissingValue: false);
                }
            }
            AddLog($"SET   Start minimized: {enabled}");
        }

        private void Uninstall_Click(object s, RoutedEventArgs e)
        {
            string? innoUnins = InstallerService.GetInnoUninstallerPath();
            if (innoUnins != null)
            {
                var confirm = System.Windows.MessageBox.Show(
                    "Launch the Pro PC Remote uninstaller?\n\nThe application will close before uninstalling.",
                    "Uninstall Pro PC Remote",
                    MessageBoxButton.YesNo,
                    MessageBoxImage.Warning);

                if (confirm != MessageBoxResult.Yes) return;

                _localTelemetryTimer.Stop();
                _pinCountdownTimer.Stop();
                _server.Stop();
                _realClose = true;
                _tray?.Dispose();
                _trayIcon?.Dispose();

                System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(innoUnins) { UseShellExecute = true });
                Environment.Exit(0);
                return;
            }

            var result = System.Windows.MessageBox.Show(
                "This will completely remove Pro PC Remote from your system.\n\nContinue?",
                "Uninstall Pro PC Remote",
                MessageBoxButton.YesNo,
                MessageBoxImage.Warning);

            if (result != MessageBoxResult.Yes) return;

            var identity = System.Security.Principal.WindowsIdentity.GetCurrent();
            var principal = new System.Security.Principal.WindowsPrincipal(identity);
            bool isAdmin = principal.IsInRole(System.Security.Principal.WindowsBuiltInRole.Administrator);
            if (!isAdmin)
            {
                _localTelemetryTimer.Stop();
                _pinCountdownTimer.Stop();
                _server.Stop();
                _realClose = true;
                _tray?.Dispose();
                if (!InstallerService.RelaunchAsAdmin("--uninstall --silent"))
                {
                    System.Windows.MessageBox.Show(
                        "Administrator permission is required to uninstall Pro PC Remote.",
                        "Permission Required", MessageBoxButton.OK, MessageBoxImage.Warning);
                }
                Environment.Exit(0);
                return;
            }

            AddLog("SYS   Uninstall initiated by user.");
            _localTelemetryTimer.Stop();
            _pinCountdownTimer.Stop();
            _server.Stop();
            _realClose = true;

            InstallerService.Uninstall(msg => Dispatcher.Invoke(() => AddLog($"UNINST {msg}")));
            System.Windows.MessageBox.Show("Pro PC Remote has been removed.\nThe application will now close.",
                "Uninstall Complete", MessageBoxButton.OK, MessageBoxImage.Information);

            _tray?.Dispose();
            _trayIcon?.Dispose();
            Environment.Exit(0);
        }

        private static string GetPrimaryIp() => NetworkServer.GetPrimaryIp();

        // ─────────────────────────────────────────────────────────────────
        // Bidirectional File Transfers UI & Drag-and-Drop Handlers
        // ─────────────────────────────────────────────────────────────────

        private void LoadTransferPrefsUi()
        {
            ReceiveFolderText.Text = SystemController.ResolveReceiveInboxPath(ThemeManager.PolicyStore.Current.CustomReceiveInbox, ThemeManager.PolicyStore.Current.RestrictFilesToUserProfile);
        }

        private void RefreshTransfersUi()
        {
            var list = _server.Transfers.GetSnapshot();
            bool hasActive = _server.Transfers.HasActiveTransfers;
            NavTransferDot.Visibility = hasActive ? Visibility.Visible : Visibility.Collapsed;
            TransferList.ItemsSource = list;
            TransferEmptyHint.Visibility = list.Count == 0 ? Visibility.Visible : Visibility.Collapsed;

            if (hasActive)
            {
                TransferLiveDot.Fill = new SolidColorBrush(System.Windows.Media.Color.FromRgb(255, 59, 48));
                TransferLiveSpeedText.Text = $"LIVE · {TransferManager.FormatSpeed(_server.Transfers.TotalLiveBytesPerSec)}";
            }
            else
            {
                TransferLiveDot.Fill = ResolveBrush("IsoGreen", System.Windows.Media.Brushes.LimeGreen);
                TransferLiveSpeedText.Text = "Idle · 0 B/s";
            }
            TransferMaxSpeedText.Text = $"Max {TransferManager.FormatSpeed(_server.Transfers.MaxPeakBytesPerSec)}";
        }

        private async void SendFilesToPhone_Click(object s, RoutedEventArgs e)
        {
            var dlg = new Microsoft.Win32.OpenFileDialog
            {
                Title = "Select files to send to your connected phone",
                Multiselect = true,
                Filter = "All files (*.*)|*.*"
            };
            if (dlg.ShowDialog() == true && dlg.FileNames.Length > 0)
                await PushSelectedFilesAsync(dlg.FileNames);
        }

        private void TransferDropZone_DragOver(object s, System.Windows.DragEventArgs e)
        {
            if (e.Data.GetDataPresent(System.Windows.DataFormats.FileDrop))
            {
                e.Effects = System.Windows.DragDropEffects.Copy;
                TransferDropZone.BorderBrush = ResolveBrush("IsoPrimary", System.Windows.Media.Brushes.DeepSkyBlue);
            }
            else
            {
                e.Effects = System.Windows.DragDropEffects.None;
            }
            e.Handled = true;
        }

        private void TransferDropZone_DragLeave(object s, System.Windows.DragEventArgs e)
        {
            TransferDropZone.BorderBrush = ResolveBrush("IsoCardBorder", System.Windows.Media.Brushes.Gray);
        }

        private async void TransferDropZone_Drop(object s, System.Windows.DragEventArgs e)
        {
            TransferDropZone.BorderBrush = ResolveBrush("IsoCardBorder", System.Windows.Media.Brushes.Gray);
            if (!e.Data.GetDataPresent(System.Windows.DataFormats.FileDrop)) return;
            if (e.Data.GetData(System.Windows.DataFormats.FileDrop) is string[] dropped)
                await PushSelectedFilesAsync(ExpandDroppedFiles(dropped));
        }

        private static List<string> ExpandDroppedFiles(IEnumerable<string> paths)
        {
            var files = new List<string>();
            foreach (var p in paths)
            {
                if (File.Exists(p))
                    files.Add(p);
                else if (Directory.Exists(p))
                {
                    try
                    {
                        foreach (var child in Directory.EnumerateFiles(p, "*", SearchOption.AllDirectories))
                        {
                            files.Add(child);
                            if (files.Count >= 50) return files;
                        }
                    }
                    catch { }
                }
                if (files.Count >= 50) break;
            }
            return files;
        }

        private async Task PushSelectedFilesAsync(IEnumerable<string> paths)
        {
            var pushed = await _server.PushFileOffersAsync(paths);
            if (pushed.Count == 0)
                FooterStatus.Text = "No readable files queued (check policy or selection).";
            else
                FooterStatus.Text = $"Sent {pushed.Count} file offer(s) to phone.";
        }

        private void OpenReceiveFolder_Click(object s, RoutedEventArgs e)
        {
            string dir = SystemController.ResolveReceiveInboxPath(ThemeManager.PolicyStore.Current.CustomReceiveInbox, ThemeManager.PolicyStore.Current.RestrictFilesToUserProfile);
            try
            {
                System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(dir) { UseShellExecute = true });
            }
            catch { }
        }

        private void ChangeReceiveFolder_Click(object s, RoutedEventArgs e)
        {
            using var dlg = new System.Windows.Forms.FolderBrowserDialog
            {
                Description = "Choose default folder for files received from your phone",
                SelectedPath = SystemController.ResolveReceiveInboxPath(ThemeManager.PolicyStore.Current.CustomReceiveInbox, ThemeManager.PolicyStore.Current.RestrictFilesToUserProfile),
                UseDescriptionForTitle = true
            };
            if (dlg.ShowDialog() == System.Windows.Forms.DialogResult.OK && !string.IsNullOrWhiteSpace(dlg.SelectedPath))
            {
                ThemeManager.SetReceiveFolder(dlg.SelectedPath);
                LoadTransferPrefsUi();
                FooterStatus.Text = $"Receive folder updated: {dlg.SelectedPath}";
                AddLog($"SET   Receive Inbox: {dlg.SelectedPath}");
            }
        }

        private void ClearCompletedTransfers_Click(object s, RoutedEventArgs e)
        {
            _server.Transfers.ClearCompleted();
        }

        private void CancelTransferItem_Click(object s, RoutedEventArgs e)
        {
            if (s is System.Windows.Controls.Button btn && btn.Tag is string id)
                _server.CancelTransfer(id);
        }

        public const string ReportEmailAddress = "aebexa.masterlibrary@gmail.com";

        public static string BuildReportMailtoUri(string to, string subject, string body) =>
            $"mailto:{to}?subject={Uri.EscapeDataString(subject)}&body={Uri.EscapeDataString(body)}";

        private void ReportIssue_Click(object s, RoutedEventArgs e)
        {
            string subject = "Pro PC Remote Issue Report";
            string body = $"Version: 1.0.1\nOS: {Environment.OSVersion}\n\nDescribe the issue:\n";
            string mailto = BuildReportMailtoUri(ReportEmailAddress, subject, body);
            try
            {
                System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(mailto)
                {
                    UseShellExecute = true
                });
                FooterStatus.Text = $"Opened email client for {ReportEmailAddress}";
            }
            catch
            {
                try { System.Windows.Clipboard.SetText(ReportEmailAddress); } catch { }
                FooterStatus.Text = $"Could not open email app — copied {ReportEmailAddress}";
                System.Windows.MessageBox.Show(
                    $"No default email app was found.\n\nSend your report to:\n{ReportEmailAddress}\n\n(The email address has been copied to your clipboard.)",
                    "Report Issue",
                    MessageBoxButton.OK,
                    MessageBoxImage.Information);
            }
        }

        private void OpenTransferFolder_Click(object s, RoutedEventArgs e)
        {
            if (s is System.Windows.Controls.Button btn && btn.Tag is string path)
            {
                try
                {
                    if (File.Exists(path))
                        System.Diagnostics.Process.Start("explorer.exe", $"/select,\"{path}\"");
                    else
                    {
                        string? dir = Path.GetDirectoryName(path);
                        if (!string.IsNullOrEmpty(dir) && Directory.Exists(dir))
                            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(dir) { UseShellExecute = true });
                    }
                }
                catch { }
            }
        }
    }
}
