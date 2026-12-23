import '../../../core/services/android_upload.dart';
import '../../files/files_viewmodel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/services/network_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../common/grouped_surface.dart';
import '../../dashboard/components/connection_card.dart';
import '../settings_viewmodel.dart';
import '../components/settings_row.dart';
import '../components/settings_section_title.dart';
import '../components/danger_zone_button.dart';
import 'diagnostics_screen.dart';

class ConnectedPcsScreen extends ConsumerWidget {
  const ConnectedPcsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final net = ref.watch(networkServiceProvider);
    final vm = ref.read(networkServiceProvider.notifier);

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.background,
        elevation: 0,
        title: Text(
          'Connected PCs',
          style: TextStyle(color: p.textPrimary, fontSize: 18),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const SettingsSectionTitle(title: 'Current / Trusted PC'),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      net.isConnected
                          ? Icons.computer_rounded
                          : Icons.desktop_access_disabled_rounded,
                      color: net.isConnected ? p.success : p.textMuted,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            net.connectedHost ?? 'No Active PC Session',
                            style: TextStyle(
                              color: p.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 15,
                            ),
                          ),
                          Text(
                            net.connectedIp ?? 'Pair via QR or Manual IP below',
                            style: TextStyle(color: p.textMuted, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    if (net.isConnected)
                      TextButton(
                        onPressed: vm.disconnect,
                        child: Text(
                          'Disconnect',
                          style: TextStyle(color: p.error),
                        ),
                      ),
                  ],
                ),
                if (net.trustedPcPubB64 != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Pinned Identity Key: ${net.trustedPcPubB64!.substring(0, net.trustedPcPubB64!.length.clamp(0, 16))}…',
                    style: TextStyle(color: p.textSecondary, fontSize: 11),
                  ),
                ],
              ],
            ),
          ),
          const SettingsSectionTitle(title: 'Actions'),
          GroupedSurface(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            dividerIndent: 64,
            children: [
              SettingsRow.navigation(
                icon: Icons.badge_outlined,
                title: 'Phone Device Name',
                description: 'Shown on your PC when paired or connected',
                value: ref.watch(settingsViewModelProvider.select((s) => s.deviceName)),
                onTap: () async {
                  final ctrl = TextEditingController(
                    text: ref.read(settingsViewModelProvider).deviceName,
                  );
                  final saved = await showDialog<String>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      backgroundColor: p.surface,
                      title: Text('Phone Device Name', style: TextStyle(color: p.textPrimary)),
                      content: TextField(
                        controller: ctrl,
                        autofocus: true,
                        style: TextStyle(color: p.textPrimary),
                        decoration: const InputDecoration(hintText: 'e.g. Pixel 9 Pro'),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
                          child: const Text('Save'),
                        ),
                      ],
                    ),
                  );
                  ctrl.dispose();
                  if (saved != null && saved.isNotEmpty) {
                    ref.read(settingsViewModelProvider.notifier).setDeviceName(saved);
                  }
                },
              ),
              SettingsRow(
                icon: Icons.lan_outlined,
                title: 'Connect by IP Address',
                description: 'Enter PC IPv4, TCP port, and optional 6-digit PIN',
                onTap: () => showManualIpConnectDialog(context, ref),
              ),
              SettingsRow(
                icon: Icons.radar_rounded,
                title: 'Scan Local Network (UDP)',
                description: net.isDiscovering
                    ? 'Searching LAN on UDP 45555...'
                    : 'Broadcast discovery packet to find paired PC',
                onTap: vm.startDiscovery,
              ),
            ],
          ),
          if (net.trustedPcPubB64 != null || net.hasPairToken)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: DangerZoneButton(
                icon: Icons.link_off_rounded,
                title: 'Unpair & Forget Trusted PC',
                description:
                    'Clears pinned PC identity key and saved pair token.',
                onTap: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      backgroundColor: p.surface,
                      title: Text('Unpair Trusted PC?', style: TextStyle(color: p.textPrimary)),
                      content: Text(
                        'This disconnects and clears your saved PC pairing credentials. Your theme, favorites, and custom macros will be kept.',
                        style: TextStyle(color: p.textSecondary, fontSize: 13),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(ctx).pop(false),
                          child: Text('Cancel', style: TextStyle(color: p.textMuted)),
                        ),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: p.error,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () => Navigator.of(ctx).pop(true),
                          child: const Text('Unpair'),
                        ),
                      ],
                    ),
                  );
                  if (ok != true) return;
                  await vm.disconnect();
                  await vm.clearPairingPin();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Cleared trusted PC pairing.'),
                      ),
                    );
                  }
                },
              ),
            ),
        ],
      ),
    );
  }
}

class SecuritySettingsScreen extends ConsumerWidget {
  const SecuritySettingsScreen({super.key});

  Future<void> _toggleBiometric(
    BuildContext context,
    WidgetRef ref,
    bool enable,
  ) async {
    final vm = ref.read(settingsViewModelProvider.notifier);
    if (!enable) {
      vm.toggleBiometric(false);
      return;
    }
    final bio = ref.read(biometricAuthProvider);
    final supported = await bio.isSupported();
    if (!supported) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Biometric or device credential lock is not configured on this device.',
            ),
          ),
        );
      }
      return;
    }
    final ok = await bio.authenticate(
      reason: 'Enable Biometric Lock for Pro PC Remote',
    );
    if (ok) {
      vm.toggleBiometric(true);
    } else if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Biometric verification cancelled.')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final state = ref.watch(settingsViewModelProvider);
    final vm = ref.read(settingsViewModelProvider.notifier);

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.background,
        elevation: 0,
        title: Text(
          'Security & Auth',
          style: TextStyle(color: p.textPrimary, fontSize: 18),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const SettingsSectionTitle(title: 'Connection Verification'),
          GroupedSurface(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            dividerIndent: 64,
            children: [
              SettingsRow(
                icon: Icons.verified_user_outlined,
                iconColor: p.success,
                title: 'Encrypted Session Enforced',
                description:
                    'X25519 key exchange + AES-256-GCM transport is always required${ref.watch(networkServiceProvider.select((s) => s.protocolVersion)) != null ? " (active: ${ref.watch(networkServiceProvider.select((s) => s.protocolVersion))})" : ""}',
                trailing: Text(
                  'Active',
                  style: TextStyle(
                    color: p.success,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              SettingsRow.toggle(
                icon: Icons.warning_amber_rounded,
                title: 'Confirm Dangerous Actions',
                description:
                    'Prompt before Shutdown, Restart, Sleep, Kill, or File Delete',
                value: state.confirmDangerousActions,
                onChanged: vm.toggleConfirmDangerous,
              ),
              SettingsRow.toggle(
                icon: Icons.fingerprint_rounded,
                title: 'Biometric Lock',
                description: 'Protect app unlock and destructive PC commands',
                value: state.biometricEnabled,
                onChanged: (v) => _toggleBiometric(context, ref, v),
              ),
              SettingsRow.toggle(
                icon: Icons.notifications_active_outlined,
                title: 'Connection Alerts',
                description: 'Notify when PC connects or disconnects unexpectedly',
                value: state.connectionAlerts,
                onChanged: vm.toggleConnectionAlerts,
              ),
            ],
          ),
          const SettingsSectionTitle(title: 'Network Policy'),
          GroupedSurface(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            dividerIndent: 64,
            children: [
              SettingsRow.toggle(
                icon: Icons.flash_on_rounded,
                title: 'Auto-Connect on Launch',
                description: 'Reconnect automatically to the last paired PC',
                value: state.autoConnect,
                onChanged: vm.toggleAutoConnect,
              ),
              SettingsRow.toggle(
                icon: Icons.autorenew_rounded,
                title: 'Auto-Reconnect on Drop',
                description: 'Retry TCP connection with backoff if Wi-Fi drops',
                value: state.autoReconnect,
                onChanged: vm.toggleAutoReconnect,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class TouchpadSettingsScreen extends ConsumerWidget {
  const TouchpadSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final state = ref.watch(settingsViewModelProvider);
    final vm = ref.read(settingsViewModelProvider.notifier);

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.background,
        elevation: 0,
        title: Text(
          'Touchpad & Input',
          style: TextStyle(color: p.textPrimary, fontSize: 18),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const SettingsSectionTitle(title: 'Pointer & Scrolling'),
          GroupedSurface(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            dividerIndent: 64,
            children: [
              SettingsRow.slider(
                icon: Icons.speed_rounded,
                title:
                    'Pointer Speed (${(1.0 + state.pointerSpeed * 3.0).toStringAsFixed(1)}x)',
                value: state.pointerSpeed,
                min: 0.0,
                max: 1.0,
                divisions: 10,
                onChanged: vm.setPointerSpeed,
              ),
              SettingsRow.toggle(
                icon: Icons.swap_vert_rounded,
                title: 'Natural Scrolling',
                description: 'Invert vertical two-finger scroll direction',
                value: state.naturalScrolling,
                onChanged: vm.toggleNaturalScrolling,
              ),
              SettingsRow.toggle(
                icon: Icons.flash_on_outlined,
                title: 'Instant Tap-to-Click',
                description: 'Fire single tap immediately (disables double-tap gesture to remove 210 ms delay)',
                value: state.fastTapClick,
                onChanged: vm.toggleFastTapClick,
              ),
              SettingsRow.toggle(
                icon: Icons.vibration_rounded,
                title: 'Haptic Feedback',
                description: 'Subtle vibration on clicks, keys, and mode switches',
                value: state.hapticFeedback,
                onChanged: vm.toggleHaptics,
              ),
              SettingsRow.toggle(
                icon: Icons.feedback_outlined,
                title: 'Command Feedback Toast',
                description: 'Show brief confirmation after sending PC commands',
                value: state.commandFeedback,
                onChanged: vm.toggleCommandFeedback,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class FileTransferSettingsScreen extends ConsumerWidget {
  const FileTransferSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final state = ref.watch(settingsViewModelProvider);
    final vm = ref.read(settingsViewModelProvider.notifier);

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.background,
        elevation: 0,
        title: Text(
          'File Transfers',
          style: TextStyle(color: p.textPrimary, fontSize: 18),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const SettingsSectionTitle(title: 'Safety & Reliability'),
          GroupedSurface(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            dividerIndent: 64,
            children: [
              SettingsRow.toggle(
                icon: Icons.download_for_offline_outlined,
                title: 'Auto-Receive PC Files',
                description:
                    'Download pushed files automatically when dropped on PC (off = ask first)',
                value: state.autoReceivePcFiles,
                onChanged: vm.toggleAutoReceivePcFiles,
              ),
              SettingsRow.toggle(
                icon: Icons.sync_rounded,
                title: 'Auto-Resume Interrupted Transfers',
                description: 'Keep transfer progress and resume when reconnected',
                value: state.autoResumeTransfers,
                onChanged: vm.toggleAutoResumeTransfers,
              ),
              if (AndroidUpload.available)
                SettingsRow.navigation(
                  icon: Icons.cleaning_services_outlined,
                  title: 'Clear upload cache',
                  description: 'Remove old temporary copies and keep queued files',
                  onTap: () async {
                    String message;
                    try {
                      final keep = ref.read(filesViewModelProvider).transfers
                          .where((t) => t.isUpload && t.state != TransferState.completed)
                          .map((t) => t.sourcePath).whereType<String>().toList();
                      final bytes = await AndroidUpload.clearCache(keep);
                      message = 'Freed ${(bytes / 1048576).toStringAsFixed(1)} MB';
                    } catch (_) {
                      message = 'Could not clear upload cache';
                    }
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
                    }
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class AppearanceSettingsScreen extends ConsumerWidget {
  const AppearanceSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final state = ref.watch(settingsViewModelProvider);
    final vm = ref.read(settingsViewModelProvider.notifier);

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.background,
        elevation: 0,
        title: Text(
          'Appearance',
          style: TextStyle(color: p.textPrimary, fontSize: 18),
        ),
      ),
      body: ListView(
        children: [
          const SettingsSectionTitle(title: 'Theme'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: SegmentedButton<ThemeMode>(
              segments: const [
                ButtonSegment(
                  value: ThemeMode.dark,
                  icon: Icon(Icons.dark_mode_rounded),
                  label: Text('Dark'),
                ),
                ButtonSegment(
                  value: ThemeMode.light,
                  icon: Icon(Icons.light_mode_rounded),
                  label: Text('Light'),
                ),
                ButtonSegment(
                  value: ThemeMode.system,
                  icon: Icon(Icons.brightness_auto_rounded),
                  label: Text('System'),
                ),
              ],
              selected: {state.themeMode},
              onSelectionChanged: (sel) => vm.setThemeMode(sel.first),
            ),
          ),
          const SettingsSectionTitle(title: 'Motion & Accessibility'),
          GroupedSurface(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            dividerIndent: 64,
            children: [
              SettingsRow.toggle(
                icon: Icons.motion_photos_off_outlined,
                title: 'Reduce Motion',
                description: 'Minimize transitions and animations throughout the app',
                value: state.reduceMotion,
                onChanged: vm.toggleReduceMotion,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class AdvancedSettingsScreen extends ConsumerWidget {
  const AdvancedSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final state = ref.watch(settingsViewModelProvider);
    final vm = ref.read(settingsViewModelProvider.notifier);

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.background,
        elevation: 0,
        title: Text(
          'Advanced & Diagnostics',
          style: TextStyle(color: p.textPrimary, fontSize: 18),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const SettingsSectionTitle(title: 'Telemetry & Protocol'),
          GroupedSurface(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            dividerIndent: 64,
            children: [
              SettingsRow.navigation(
                icon: Icons.monitor_heart_outlined,
                title: 'Connection Diagnostics & Keys',
                description: 'Inspect X25519 fingerprints, packet counters, and logs',
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const DiagnosticsScreen()),
                  );
                },
              ),
              SettingsRow.toggle(
                icon: Icons.bug_report_outlined,
                title: 'Verbose Developer Mode',
                description: 'Include additional protocol tracing in diagnostics log',
                value: state.developerMode,
                onChanged: vm.toggleDeveloperMode,
              ),
            ],
          ),
          const SettingsSectionTitle(title: 'Danger Zone'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: DangerZoneButton(
              icon: Icons.delete_forever_outlined,
              title: 'Reset All Pairing & Keys',
              description:
                  'Disconnects PC and wipes trusted keys, pair token, and saved PIN.',
              onTap: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    backgroundColor: p.surface,
                    title: Text(
                      'Reset Everything?',
                      style: TextStyle(color: p.textPrimary),
                    ),
                    content: Text(
                      'This disconnects and wipes your trusted PC keys, pair tokens, and saved PIN. Your theme, macros, favorites, and settings will be preserved.',
                      style: TextStyle(color: p.textSecondary, fontSize: 13),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(false),
                        child: Text(
                          'Cancel',
                          style: TextStyle(color: p.textMuted),
                        ),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: p.error,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () => Navigator.of(ctx).pop(true),
                        child: const Text('Reset Pairing'),
                      ),
                    ],
                  ),
                );
                if (ok == true) {
                  await ref.read(networkServiceProvider.notifier).resetAll();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Pairing credentials and keys cleared. Preferences kept.'),
                      ),
                    );
                  }
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}
