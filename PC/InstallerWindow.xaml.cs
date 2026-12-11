using System;
using System.Threading.Tasks;
using System.Windows;

// Aliases to avoid WPF / WinForms ambiguity (project uses WinForms for tray icon)
using WpfApplication = System.Windows.Application;
using WpfMessageBox  = System.Windows.MessageBox;

using ProPcRemote.Backend;

namespace ProPcRemote
{
    public partial class InstallerWindow : Window
    {
        private bool _installing = false;

        public InstallerWindow()
        {
            InitializeComponent();
            PathBox.Text = InstallerService.DefaultInstallPath;
        }

        // ─────────────────────────────────────────────────────────────────
        // Drag
        // ─────────────────────────────────────────────────────────────────

        private void DragBar_MouseDown(object sender, System.Windows.Input.MouseButtonEventArgs e)
        {
            if (e.LeftButton == System.Windows.Input.MouseButtonState.Pressed)
                DragMove();
        }

        // ─────────────────────────────────────────────────────────────────
        // Browse
        // ─────────────────────────────────────────────────────────────────

        private void Browse_Click(object sender, RoutedEventArgs e)
        {
            using var dialog = new System.Windows.Forms.FolderBrowserDialog
            {
                Description         = "Choose an install location for Pro PC Remote",
                ShowNewFolderButton = true,
                SelectedPath        = PathBox.Text,
            };

            if (dialog.ShowDialog() == System.Windows.Forms.DialogResult.OK)
                PathBox.Text = dialog.SelectedPath;
        }

        // ─────────────────────────────────────────────────────────────────
        // Install (called by button click or by App.xaml.cs for headless mode)
        // ─────────────────────────────────────────────────────────────────

        /// <summary>Called by App.xaml.cs when already running as admin (--install arg mode).</summary>
        public void TriggerInstall() => InstallBtn_Click(InstallBtn, new RoutedEventArgs());

        private async void InstallBtn_Click(object sender, RoutedEventArgs e)
        {
            if (_installing) return;

            string targetPath = PathBox.Text.Trim();
            if (string.IsNullOrEmpty(targetPath))
            {
                WpfMessageBox.Show("Please choose an install location.", "Pro PC Remote Setup",
                    MessageBoxButton.OK, MessageBoxImage.Warning);
                return;
            }

            // If not admin, re-launch elevated with --install arg
            if (!IsRunningAsAdmin())
            {
                string desktopFlag = DesktopShortcutCheck.IsChecked == true ? " --desktop" : "";
                string startupFlag = StartupCheck.IsChecked         == true ? " --startup" : "";
                bool elevated = InstallerService.RelaunchAsAdmin(
                    $"--install \"{targetPath}\"{desktopFlag}{startupFlag}");

                if (elevated)
                    WpfApplication.Current.Shutdown();
                else
                    WpfMessageBox.Show(
                        "Administrator permission is required to install Pro PC Remote.\n\n" +
                        "Please click 'Yes' on the Windows permission dialog.",
                        "Permission Required", MessageBoxButton.OK, MessageBoxImage.Warning);
                return;
            }

            // ── We are admin, proceed ──
            _installing = true;
            InstallBtn.IsEnabled             = false;
            CancelBtn.IsEnabled              = false;
            PathBox.IsEnabled                = false;
            DesktopShortcutCheck.IsEnabled   = false;
            StartupCheck.IsEnabled           = false;
            ProgressPanel.Visibility         = Visibility.Visible;

            bool desktopShortcut = DesktopShortcutCheck.IsChecked == true;
            bool startWithWin    = StartupCheck.IsChecked         == true;
            bool success         = false;

            await Task.Run(() =>
            {
                try
                {
                    InstallerService.Install(
                        targetPath,
                        desktopShortcut,
                        startWithWin,
                        onStatus: msg =>
                            Dispatcher.Invoke(() => StatusText.Text = msg),
                        onProgress: pct =>
                            Dispatcher.Invoke(() => ProgressBar.Value = pct));

                    success = true;
                }
                catch (Exception ex)
                {
                    Dispatcher.Invoke(() => StatusText.Text = $"Error: {ex.Message}");
                }
            });

            if (success)
            {
                StepLabel.Text       = "INSTALLATION COMPLETE";
                InstallBtn.Content   = "Launch";
                InstallBtn.IsEnabled = true;

                // Swap handler: now launch the installed app
                InstallBtn.Click -= InstallBtn_Click;
                InstallBtn.Click += (_, __) =>
                {
                    InstallerService.LaunchInstalledAndExit(targetPath);
                };

                StatusText.Text = "Pro PC Remote is installed. Click Launch to start.";
            }
            else
            {
                _installing                    = false;
                InstallBtn.IsEnabled           = true;
                CancelBtn.IsEnabled            = true;
                PathBox.IsEnabled              = true;
                DesktopShortcutCheck.IsEnabled = true;
                StartupCheck.IsEnabled         = true;
            }
        }

        // ─────────────────────────────────────────────────────────────────
        // Close / Cancel
        // ─────────────────────────────────────────────────────────────────

        private void CloseBtn_Click(object sender, RoutedEventArgs e) => CancelInstall();
        private void CancelBtn_Click(object sender, RoutedEventArgs e) => CancelInstall();

        private void CancelInstall()
        {
            if (_installing) return;
            WpfApplication.Current.Shutdown();
        }

        // ─────────────────────────────────────────────────────────────────
        // Helper
        // ─────────────────────────────────────────────────────────────────

        private static bool IsRunningAsAdmin()
        {
            try
            {
                var identity  = System.Security.Principal.WindowsIdentity.GetCurrent();
                var principal = new System.Security.Principal.WindowsPrincipal(identity);
                return principal.IsInRole(System.Security.Principal.WindowsBuiltInRole.Administrator);
            }
            catch { return false; }
        }
    }
}
