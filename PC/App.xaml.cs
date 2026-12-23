using System;
using System.Linq;
using System.Threading;
using System.Windows;
using ProPcRemote.Backend;

// Aliases to avoid ambiguity between WPF and WinForms (both are used in this project)
using WpfMessageBox = System.Windows.MessageBox;
using WpfApplication = System.Windows.Application;

namespace ProPcRemote
{
    public partial class App : WpfApplication
    {
        private const string SingleInstanceMutexName = @"Local\ProPcRemote_SingleInstance";
        private const string ShowWindowEventName = @"Local\ProPcRemote_ShowWindow";

        private Mutex? _singleInstanceMutex;
        private EventWaitHandle? _showWindowEvent;
        private RegisteredWaitHandle? _showWindowWaitHandle;

        protected override void OnStartup(StartupEventArgs e)
        {
            base.OnStartup(e);

            string[] args = e.Args;

            // ── Firewall repair elevation mode ──────────────────────────
            if (args.Contains("--elevate-firewall"))
            {
                NetworkServer.TryAddFirewallRules();
                Shutdown();
                return;
            }

            // ── Uninstall mode ──────────────────────────────────────────
            if (args.Contains("--uninstall"))
            {
                HandleUninstall(silent: args.Contains("--silent"));
                return;
            }

            // ── Single-instance guard ───────────────────────────────────
            // Prevent a second instance from failing to bind TCP 45556 while showing
            // a mismatched PIN/QR secret from its own in-memory PairingService.
            _singleInstanceMutex = new Mutex(initiallyOwned: true, SingleInstanceMutexName, out bool createdNew);
            if (!createdNew)
            {
                try
                {
                    using var existingEvent = EventWaitHandle.OpenExisting(ShowWindowEventName);
                    existingEvent.Set();
                }
                catch { }
                _singleInstanceMutex.Dispose();
                _singleInstanceMutex = null;
                Shutdown();
                return;
            }

            _showWindowEvent = new EventWaitHandle(false, EventResetMode.AutoReset, ShowWindowEventName);

            // Always initialize saved isometric theme before creating windows
            ThemeManager.Initialize();

            // Always launch the main companion app directly (installation is handled by Inno Setup)
            bool minimized = args.Contains("--minimized");
            var main = new MainWindow();
            SessionEnding += (_, _) => main.RequestRealClose();
            _showWindowWaitHandle = ThreadPool.RegisterWaitForSingleObject(
                _showWindowEvent,
                (_, _) => Dispatcher.BeginInvoke(() => main.ShowWindow()),
                null,
                Timeout.Infinite,
                executeOnlyOnce: false);

            if (!minimized)
                main.Show();
            // If --minimized: MainWindow constructor handles hiding to tray
        }

        protected override void OnExit(ExitEventArgs e)
        {
            _showWindowWaitHandle?.Unregister(null);
            _showWindowWaitHandle = null;
            _showWindowEvent?.Dispose();
            _showWindowEvent = null;
            if (_singleInstanceMutex != null)
            {
                try { _singleInstanceMutex.ReleaseMutex(); } catch { }
                _singleInstanceMutex.Dispose();
                _singleInstanceMutex = null;
            }
            base.OnExit(e);
        }

        // ─────────────────────────────────────────────────────────────────
        // Uninstall handler
        // ─────────────────────────────────────────────────────────────────

        private static void HandleUninstall(bool silent)
        {
            if (!silent)
            {
                var result = WpfMessageBox.Show(
                    "Are you sure you want to uninstall Pro PC Remote?\n\nThis will remove all files, shortcuts, and firewall rules.",
                    "Uninstall Pro PC Remote",
                    MessageBoxButton.YesNo,
                    MessageBoxImage.Question);

                if (result != MessageBoxResult.Yes)
                {
                    WpfApplication.Current.Shutdown();
                    return;
                }
            }

            // Need admin for firewall rule removal and Program Files deletion
            var identity  = System.Security.Principal.WindowsIdentity.GetCurrent();
            var principal = new System.Security.Principal.WindowsPrincipal(identity);
            bool isAdmin  = principal.IsInRole(System.Security.Principal.WindowsBuiltInRole.Administrator);

            if (!isAdmin)
            {
                string silentArg = silent ? " --silent" : "";
                bool elevated = InstallerService.RelaunchAsAdmin($"--uninstall{silentArg}");
                if (!elevated && !silent)
                    WpfMessageBox.Show("Administrator permission is required to uninstall Pro PC Remote.",
                        "Permission Required", MessageBoxButton.OK, MessageBoxImage.Warning);
                WpfApplication.Current.Shutdown();
                return;
            }

            // Run uninstall
            InstallerService.Uninstall(msg =>
            {
                System.Diagnostics.Debug.WriteLine(msg);
            });

            if (!silent)
                WpfMessageBox.Show("Pro PC Remote has been uninstalled successfully.",
                    "Uninstall Complete", MessageBoxButton.OK, MessageBoxImage.Information);

            WpfApplication.Current.Shutdown();
        }
    }
}
