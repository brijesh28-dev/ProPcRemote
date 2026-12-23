import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/services/network_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../common/screenshot_dialog.dart';
import '../../settings/settings_viewmodel.dart';

class QuickActionsSection extends ConsumerWidget {
  const QuickActionsSection({super.key});

  Future<void> _dispatch(BuildContext context, WidgetRef ref, String pcCmd, String feedback) async {
    final isConnected = ref.read(networkServiceProvider).isConnected;
    if (!isConnected) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Connect to PC before sending commands')),
      );
      return;
    }
    final rsp = await ref.read(networkServiceProvider.notifier).sendQuery('CMD:$pcCmd');
    if (!context.mounted) return;
    final msg = switch (rsp) {
      'OK' => feedback,
      'BLOCKED:SAFE_MODE' => 'Action blocked by PC Safe Mode',
      'BLOCKED:POWER_DISABLED' => 'Power controls disabled on PC',
      null => 'No response from PC',
      _ => rsp.startsWith('BLOCKED:') || rsp.startsWith('ERROR:')
          ? 'PC rejected command ($rsp)'
          : feedback,
    };
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _confirmAndDispatch(
    BuildContext context,
    WidgetRef ref,
    String title,
    String content,
    String actionText,
    String pcCmd,
  ) async {
    if (!ref.read(networkServiceProvider).isConnected) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Connect to PC before sending commands')),
      );
      return;
    }

    final settings = ref.read(settingsViewModelProvider);
    if (settings.confirmDangerousActions) {
      final p = context.palette;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: p.border),
          ),
          title: Text(title, style: TextStyle(color: p.textPrimary, fontSize: 16)),
          content: Text(content, style: TextStyle(color: p.textSecondary, fontSize: 13)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: (actionText == 'Power Off' || actionText == 'Restart') ? p.error : p.primary,
                foregroundColor: (actionText == 'Power Off' || actionText == 'Restart') ? Colors.white : p.onPrimary,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(actionText),
            ),
          ],
        ),
      );
      if (ok != true || !context.mounted) return;
    }

    if (settings.biometricEnabled &&
        (pcCmd == 'Shutdown' || pcCmd == 'Restart' || pcCmd == 'Sleep' || pcCmd == 'Lock')) {
      final authed = await ref
          .read(biometricAuthProvider)
          .authenticate(reason: 'Confirm PC $actionText');
      if (!authed || !context.mounted) return;
    }

    await _dispatch(context, ref, pcCmd, '$actionText command sent');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isConnected = ref.watch(networkServiceProvider.select((s) => s.isConnected));
    final p = context.palette;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'QUICK ACTIONS',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.8,
              color: p.textMuted,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _buildActionBtn(
                  context,
                  label: 'Lock',
                  icon: Icons.lock_outline,
                  enabled: isConnected,
                  onTap: () => _confirmAndDispatch(
                    context, ref, 'Lock PC?', 'The PC session will lock.', 'Lock', 'Lock',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildActionBtn(
                  context,
                  label: 'Sleep',
                  icon: Icons.nightlight_round,
                  enabled: isConnected,
                  onTap: () => _confirmAndDispatch(
                    context, ref, 'Sleep PC?', 'The PC will enter sleep mode.', 'Sleep', 'Sleep',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildActionBtn(
                  context,
                  label: 'Capture',
                  icon: Icons.camera_alt_outlined,
                  enabled: isConnected,
                  onTap: () => showPcScreenshotDialog(context, ref),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _buildActionBtn(
                  context,
                  label: 'Minimize',
                  icon: Icons.minimize,
                  enabled: isConnected,
                  onTap: () => _dispatch(context, ref, 'MinimizeAll', 'Minimize command sent'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildActionBtn(
                  context,
                  label: 'Restart',
                  icon: Icons.restart_alt,
                  enabled: isConnected,
                  onTap: () => _confirmAndDispatch(
                    context, ref, 'Restart PC?', 'The PC will restart immediately.', 'Restart', 'Restart',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildActionBtn(
                  context,
                  label: 'Power Off',
                  icon: Icons.power_settings_new,
                  enabled: isConnected,
                  isDanger: true,
                  onTap: () => _confirmAndDispatch(
                    context, ref, 'Power Off PC?', 'This will shut down the PC.', 'Power Off', 'Shutdown',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _buildActionBtn(
                  context,
                  label: 'Push Clipboard',
                  icon: Icons.content_paste_go_rounded,
                  enabled: isConnected,
                  onTap: () async {
                    if (!isConnected) return;
                    final clip = await Clipboard.getData('text/plain');
                    final text = clip?.text ?? '';
                    if (text.isEmpty) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Phone clipboard is empty')),
                        );
                      }
                      return;
                    }
                    final rsp = await ref.read(networkServiceProvider.notifier).sendQuery('SET:CLIPBOARD:$text');
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(rsp == 'OK' ? 'Clipboard sent to PC' : 'Clipboard push failed')),
                      );
                    }
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildActionBtn(
                  context,
                  label: 'Pull Clipboard',
                  icon: Icons.content_copy_rounded,
                  enabled: isConnected,
                  onTap: () async {
                    if (!isConnected) return;
                    final pcClip = await ref.read(networkServiceProvider.notifier).sendQuery('GET:CLIPBOARD');
                    if (pcClip == null || pcClip.startsWith('ERROR:') || pcClip.startsWith('BLOCKED:')) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(pcClip == null ? 'Timed out reading PC clipboard' : 'Clipboard read failed: $pcClip')),
                        );
                      }
                      return;
                    }
                    if (pcClip.isNotEmpty) {
                      await Clipboard.setData(ClipboardData(text: pcClip));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Copied PC clipboard to phone')),
                        );
                      }
                    } else if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('PC clipboard is empty')),
                      );
                    }
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActionBtn(
    BuildContext context, {
    required String label,
    required IconData icon,
    required VoidCallback onTap,
    required bool enabled,
    bool isDanger = false,
  }) {
    final p = context.palette;
    final fgColor = !enabled ? p.textDisabled : (isDanger ? p.error : p.textPrimary);
    final borderColor = enabled && isDanger ? p.error.withValues(alpha: 0.3) : p.border;

    return Material(
      color: p.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: borderColor, width: 1),
        borderRadius: BorderRadius.circular(10),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12.0),
          child: Column(
            children: [
              Icon(icon, color: fgColor, size: 20),
              const SizedBox(height: 6),
              Text(
                label,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: fgColor),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
