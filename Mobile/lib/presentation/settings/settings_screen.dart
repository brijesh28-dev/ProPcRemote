import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/services/network_service.dart';
import '../../core/theme/app_colors.dart';
import '../common/offline_banner.dart';
import '../qr/qr_scanner_screen.dart';
import 'settings_viewmodel.dart';
import '../common/grouped_surface.dart';
import '../common/rating_dialog.dart';
import 'components/settings_category_card.dart';
import 'components/settings_section_title.dart';
import 'screens/settings_sub_screens.dart';
import 'screens/diagnostics_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  String _searchQuery = '';

  Future<void> _showPinDialog(BuildContext context, String currentPin) async {
    final p = context.palette;
    final controller = TextEditingController(text: currentPin);
    final formKey = GlobalKey<FormState>();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(
          'Pairing PIN',
          style: TextStyle(color: p.textPrimary, fontSize: 16),
        ),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: controller,
            keyboardType: TextInputType.number,
            maxLength: 6,
            style: TextStyle(
              color: p.textPrimary,
              fontSize: 20,
              letterSpacing: 6,
              fontWeight: FontWeight.w700,
            ),
            textAlign: TextAlign.center,
            validator: (v) {
              final cleaned = (v ?? '').trim();
              if (cleaned.length != 6 || int.tryParse(cleaned) == null) {
                return 'PIN must be 6 digits';
              }
              return null;
            },
            decoration: InputDecoration(
              hintText: '6-digit PIN',
              hintStyle: TextStyle(color: p.textDisabled, letterSpacing: 1),
              filled: true,
              fillColor: p.surfaceInset,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: p.border),
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Cancel', style: TextStyle(color: p.textMuted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: p.primary,
              foregroundColor: p.onPrimary,
            ),
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.of(ctx).pop(controller.text.trim());
              }
            },
            child: const Text('Save PIN'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result != null) {
      await ref
          .read(settingsViewModelProvider.notifier)
          .setPairingPin(result, ref.read(networkServiceProvider.notifier));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = ref.watch(settingsViewModelProvider);
    final net = ref.watch(networkServiceProvider);
    final q = _searchQuery.trim().toLowerCase();

    final items = <_SettingItem>[
      _SettingItem(
        section: 'Connection',
        icon: Icons.computer_rounded,
        title: 'Connected PCs & Discovery',
        description: 'Manage trusted PC identity, manual IP connect, or unpair',
        value: net.isConnected
            ? '${net.connectedHost ?? "PC"} (${net.connectedIp ?? ""})'
            : (net.hasPairToken ? 'Paired (Offline)' : 'Not Paired'),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const ConnectedPcsScreen()),
        ),
      ),
      _SettingItem(
        section: 'Connection',
        icon: Icons.qr_code_scanner_rounded,
        title: 'Scan PC QR Code',
        description: 'Zero-typing X25519 identity exchange & auto-pair',
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const QRScannerScreen()),
        ),
      ),
      _SettingItem(
        section: 'Connection',
        icon: Icons.pin_outlined,
        title: '6-Digit Pairing PIN',
        description: 'Fallback credential stored in hardware secure storage',
        value: settings.pairingPin.isEmpty ? 'Not Set' : '••••••',
        onTap: () => _showPinDialog(context, settings.pairingPin),
      ),
      _SettingItem(
        section: 'Preferences',
        icon: Icons.shield_outlined,
        title: 'Security & Biometric Lock',
        description: 'App unlock biometric gate & dangerous action alerts',
        value: settings.biometricEnabled ? 'Biometrics ON' : 'Standard',
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const SecuritySettingsScreen()),
        ),
      ),
      _SettingItem(
        section: 'Preferences',
        icon: Icons.touch_app_outlined,
        title: 'Touchpad & Haptics',
        description: 'Pointer sensitivity, natural scroll & key feedback',
        value: '${(1.0 + settings.pointerSpeed * 3.0).toStringAsFixed(1)}x speed',
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const TouchpadSettingsScreen()),
        ),
      ),
      _SettingItem(
        section: 'Preferences',
        icon: Icons.folder_copy_outlined,
        title: 'File Transfers',
        description: 'Auto-receive PC files & interrupted transfer resume',
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const FileTransferSettingsScreen(),
          ),
        ),
      ),
      _SettingItem(
        section: 'Preferences',
        icon: Icons.palette_outlined,
        title: 'Appearance & Motion',
        description: 'Dark, Light, or System theme and Reduce Motion',
        value: settings.themeMode.name.toUpperCase(),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const AppearanceSettingsScreen()),
        ),
      ),
      _SettingItem(
        section: 'Diagnostics',
        icon: Icons.monitor_heart_outlined,
        title: 'Connection Diagnostics',
        description: net.protocolVersion != null
            ? 'Protocol ${net.protocolVersion} keys, packet counts & live transport log'
            : 'Identity keys, packet counts & live transport log',
        value: 'TX ${net.txPacketCount} · RX ${net.rxPacketCount}',
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const DiagnosticsScreen()),
        ),
      ),
      _SettingItem(
        section: 'Diagnostics',
        icon: Icons.tune_rounded,
        title: 'Advanced & Reset',
        description: 'Developer logging and reset saved credentials',
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const AdvancedSettingsScreen()),
        ),
      ),
      _SettingItem(
        section: 'Diagnostics',
        icon: Icons.mail_outline_rounded,
        title: 'Report Issue / Email',
        description: 'Send a bug report directly to ${RatingDialog.reportEmail}',
        onTap: () => RatingDialog.showReportIssueDialog(context),
      ),
      _SettingItem(
        section: 'Diagnostics',
        icon: Icons.star_outline_rounded,
        title: 'Rate & Feedback',
        description: 'Share feedback or copy the Pro PC Remote GitHub link',
        onTap: () => showDialog<void>(
          context: context,
          builder: (_) => const RatingDialog(),
        ),
      ),
    ].where((item) {
      if (q.isEmpty) return true;
      return item.title.toLowerCase().contains(q) ||
          item.description.toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            const SliverToBoxAdapter(child: OfflineConnectionBanner()),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Settings',
                      style: TextStyle(
                        color: p.textPrimary,
                        fontSize: 22,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      height: 42,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: p.surface,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.search_rounded,
                            color: p.textMuted,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              onChanged: (v) =>
                                  setState(() => _searchQuery = v),
                              style: TextStyle(
                                color: p.textPrimary,
                                fontSize: 13,
                              ),
                              decoration: InputDecoration(
                                hintText: 'Filter settings...',
                                hintStyle: TextStyle(
                                  color: p.textDisabled,
                                  fontSize: 13,
                                ),
                                border: InputBorder.none,
                                isDense: true,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverList(
              delegate: SliverChildListDelegate([
                for (final section in ['Connection', 'Preferences', 'Diagnostics'])
                  if (items.any((i) => i.section == section)) ...[
                    SettingsSectionTitle(title: section),
                    GroupedSurface(
                      margin: const EdgeInsets.symmetric(horizontal: 16),
                      dividerIndent: 68,
                      children: [
                        for (final item in items.where((i) => i.section == section))
                          SettingsCategoryCard(
                            icon: item.icon,
                            title: item.title,
                            description: item.description,
                            value: item.value,
                            onTap: item.onTap,
                          ),
                      ],
                    ),
                  ],
                const SizedBox(height: 32),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingItem {
  final String section;
  final IconData icon;
  final String title;
  final String description;
  final String? value;
  final VoidCallback onTap;

  const _SettingItem({
    required this.section,
    required this.icon,
    required this.title,
    required this.description,
    this.value,
    required this.onTap,
  });
}
