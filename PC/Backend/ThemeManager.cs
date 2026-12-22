using System;
using System.IO;
using System.Text.Json;
using System.Windows;

using WpfApplication = System.Windows.Application;

namespace ProPcRemote.Backend
{
    public enum AppThemeMode
    {
        Dark,
        Light
    }

    internal sealed class UiSettingsRecord
    {
        public string Theme { get; set; } = "Dark";
        public bool SafeMode { get; set; } = false;
        public bool RequirePinApproval { get; set; } = true;
        public bool RestrictFilesToUserProfile { get; set; } = false;
        public bool AllowInput { get; set; } = true;
        public bool AllowFileAccess { get; set; } = true;
        public bool AllowPowerControls { get; set; } = true;
        public string ReceiveFolder { get; set; } = string.Empty;
        public bool AutoAcceptUploads { get; set; } = true;
    }

    /// <summary>
    /// Manages runtime switching and persistence of Dark/Light Isometric themes and Security Policies.
    /// </summary>
    public static class ThemeManager
    {
        private static readonly string SettingsPath = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "ProPcRemote",
            "ui_settings.json");

        public static IRemotePolicyStore PolicyStore { get; } = new InMemoryRemotePolicyStore();
        public static AppThemeMode CurrentTheme { get; private set; } = AppThemeMode.Dark;
        public static bool SafeMode { get; private set; }
        public static bool RequirePinApproval { get; private set; } = true;
        public static bool RestrictFilesToUserProfile { get; private set; }
        public static bool AllowInput { get; private set; } = true;
        public static bool AllowFileAccess { get; private set; } = true;
        public static bool AllowPowerControls { get; private set; } = true;
        public static string ReceiveFolder { get; private set; } = string.Empty;
        public static bool AutoAcceptUploads { get; private set; } = true;

        public static void Initialize()
        {
            var record = LoadSettings();
            var mode = string.Equals(record.Theme, "Light", StringComparison.OrdinalIgnoreCase)
                ? AppThemeMode.Light
                : AppThemeMode.Dark;

            SafeMode = record.SafeMode;
            RequirePinApproval = record.RequirePinApproval;
            RestrictFilesToUserProfile = record.RestrictFilesToUserProfile;
            AllowInput = record.AllowInput;
            AllowFileAccess = record.AllowFileAccess;
            AllowPowerControls = record.AllowPowerControls;
            ReceiveFolder = record.ReceiveFolder;
            AutoAcceptUploads = record.AutoAcceptUploads;

            SyncStaticPolicies();
            ApplyTheme(mode, persist: false);
        }

        public static void SetSafeMode(bool enabled, bool persist = true)
        {
            SafeMode = enabled;
            SyncStaticPolicies();
            if (persist) SaveSettings();
        }

        public static void SetRequirePinApproval(bool enabled, bool persist = true)
        {
            RequirePinApproval = enabled;
            if (persist) SaveSettings();
        }

        public static void SetRestrictFilesToUserProfile(bool enabled, bool persist = true)
        {
            RestrictFilesToUserProfile = enabled;
            SyncStaticPolicies();
            if (persist) SaveSettings();
        }

        public static void SetAllowInput(bool enabled, bool persist = true)
        {
            AllowInput = enabled;
            SyncStaticPolicies();
            if (persist) SaveSettings();
        }

        public static void SetAllowFileAccess(bool enabled, bool persist = true)
        {
            AllowFileAccess = enabled;
            SyncStaticPolicies();
            if (persist) SaveSettings();
        }

        public static void SetAllowPowerControls(bool enabled, bool persist = true)
        {
            AllowPowerControls = enabled;
            SyncStaticPolicies();
            if (persist) SaveSettings();
        }

        public static void SetReceiveFolder(string path, bool persist = true)
        {
            ReceiveFolder = path?.Trim() ?? string.Empty;
            SyncStaticPolicies();
            if (persist) SaveSettings();
        }

        public static void SetAutoAcceptUploads(bool enabled, bool persist = true)
        {
            AutoAcceptUploads = enabled;
            if (persist) SaveSettings();
        }

        private static void SyncStaticPolicies()
        {
            PolicyStore.Update(prev => prev with
            {
                SafeModeEnabled = SafeMode,
                AllowInput = AllowInput,
                AllowFileAccess = AllowFileAccess,
                AllowPowerControls = AllowPowerControls,
                RestrictFilesToUserProfile = RestrictFilesToUserProfile,
                CustomReceiveInbox = string.IsNullOrWhiteSpace(ReceiveFolder) ? null : ReceiveFolder
            });
        }

        public static void ApplyTheme(AppThemeMode mode, bool persist = true)
        {
            CurrentTheme = mode;
            var app = WpfApplication.Current;
            if (app != null)
            {
                string themeFile = mode == AppThemeMode.Light
                    ? "pack://application:,,,/Themes/IsoLight.xaml"
                    : "pack://application:,,,/Themes/IsoDark.xaml";

                var merged = app.Resources.MergedDictionaries;
                var newDict = new ResourceDictionary { Source = new Uri(themeFile, UriKind.Absolute) };

                int existingIdx = -1;
                for (int i = 0; i < merged.Count; i++)
                {
                    string src = merged[i].Source?.ToString() ?? string.Empty;
                    if (src.Contains("IsoDark.xaml", StringComparison.OrdinalIgnoreCase) ||
                        src.Contains("IsoLight.xaml", StringComparison.OrdinalIgnoreCase))
                    {
                        existingIdx = i;
                        break;
                    }
                }

                if (existingIdx >= 0)
                    merged[existingIdx] = newDict;
                else
                    merged.Insert(0, newDict);
            }

            if (persist)
                SaveSettings();
        }

        private static UiSettingsRecord LoadSettings()
        {
            try
            {
                if (!File.Exists(SettingsPath)) return new UiSettingsRecord();
                var json = File.ReadAllText(SettingsPath);
                return JsonSerializer.Deserialize<UiSettingsRecord>(json) ?? new UiSettingsRecord();
            }
            catch
            {
                return new UiSettingsRecord();
            }
        }

        private static void SaveSettings()
        {
            try
            {
                string? dir = Path.GetDirectoryName(SettingsPath);
                if (!string.IsNullOrEmpty(dir))
                    Directory.CreateDirectory(dir);

                var record = new UiSettingsRecord
                {
                    Theme = CurrentTheme.ToString(),
                    SafeMode = SafeMode,
                    RequirePinApproval = RequirePinApproval,
                    RestrictFilesToUserProfile = RestrictFilesToUserProfile,
                    AllowInput = AllowInput,
                    AllowFileAccess = AllowFileAccess,
                    AllowPowerControls = AllowPowerControls,
                    ReceiveFolder = ReceiveFolder,
                    AutoAcceptUploads = AutoAcceptUploads
                };
                File.WriteAllText(SettingsPath, JsonSerializer.Serialize(record));
            }
            catch { }
        }
    }
}
