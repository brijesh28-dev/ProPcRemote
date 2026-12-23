import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/models/custom_macro.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/services/network_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../common/grouped_surface.dart';
import '../../common/screenshot_dialog.dart';
import '../../settings/settings_viewmodel.dart';
import '../controls_viewmodel.dart';

Future<void> confirmAndExecuteCommand(
  BuildContext context,
  WidgetRef ref,
  ControlCommand cmd,
) async {
  if (!ref.read(networkServiceProvider).isConnected) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Connect to PC before sending commands')),
      );
    }
    return;
  }

  final settings = ref.read(settingsViewModelProvider);
  final p = context.palette;

  if (cmd.isDangerous && settings.confirmDangerousActions) {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(
          'Confirm ${cmd.name}',
          style: TextStyle(color: p.textPrimary, fontSize: 17),
        ),
        content: Text(
          'This action modifies system state or terminates a process on your PC. Proceed?',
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
            child: const Text('Run Action'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
  }

  if (cmd.isDangerous && settings.biometricEnabled) {
    final ok = await ref
        .read(biometricAuthProvider)
        .authenticate(reason: 'Confirm ${cmd.name}');
    if (!ok) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Authentication required for ${cmd.name}')),
        );
      }
      return;
    }
  }

  if (settings.hapticFeedback) HapticFeedback.lightImpact();
  if (cmd.id == 'cmd_screenshot') {
    if (!context.mounted) return;
    // M37: record actual screenshot outcome after request completes.
    final ok = await showPcScreenshotDialog(context, ref);
    ref.read(controlsViewModelProvider.notifier).recordCommandActivity(cmd, success: ok);
    return;
  }
  final err = await ref.read(controlsViewModelProvider.notifier).executeCommand(cmd);
  if (!context.mounted) return;
  if (err != null) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
  } else if (settings.commandFeedback) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Sent: ${cmd.name}'),
        duration: const Duration(milliseconds: 1100),
      ),
    );
  }
}

/// M10: applies consistent confirmation and biometric checks before running a macro.
Future<void> confirmAndRunMacro(
  BuildContext context,
  WidgetRef ref,
  CustomMacro macro,
) async {
  if (!ref.read(networkServiceProvider).isConnected) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Connect to PC before running macros')),
      );
    }
    return;
  }
  final settings = ref.read(settingsViewModelProvider);
  final p = context.palette;
  final needsConfirm = macro.requiresConfirmation ||
      (macro.hasDangerousStep && settings.confirmDangerousActions);

  if (needsConfirm) {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(
          'Run "${macro.label}"?',
          style: TextStyle(color: p.textPrimary, fontSize: 17),
        ),
        content: Text(
          'This macro will run ${macro.steps.length} step(s):\n${macro.steps.join('\n')}',
          style: TextStyle(color: p.textSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('Cancel', style: TextStyle(color: p.textMuted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: macro.hasDangerousStep ? p.error : p.primary,
              foregroundColor: macro.hasDangerousStep ? Colors.white : p.onPrimary,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Run Macro'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
  }

  if (macro.hasDangerousStep && settings.biometricEnabled) {
    final ok = await ref
        .read(biometricAuthProvider)
        .authenticate(reason: 'Confirm macro "${macro.label}"');
    if (!ok) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Authentication required for "${macro.label}"')),
        );
      }
      return;
    }
  }

  final err = await ref.read(controlsViewModelProvider.notifier).runCustomMacro(macro);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(err ?? 'Macro "${macro.label}" executed')),
    );
  }
}

class FavoritesStrip extends StatelessWidget {
  final List<ControlCommand> favorites;
  final Function(ControlCommand) onExecute;

  const FavoritesStrip({
    super.key,
    required this.favorites,
    required this.onExecute,
  });

  @override
  Widget build(BuildContext context) {
    if (favorites.isEmpty) return const SizedBox.shrink();
    final p = context.palette;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0),
          child: Text(
            'FAVORITES',
            style: TextStyle(
              color: p.textMuted,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.0,
            ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 44,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            scrollDirection: Axis.horizontal,
            itemCount: favorites.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final cmd = favorites[index];
              final accent = cmd.isDangerous ? p.error : p.primary;
              return Material(
                color: p.surface,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onExecute(cmd),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    alignment: Alignment.center,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(cmd.icon, color: accent, size: 16),
                        const SizedBox(width: 8),
                        Text(
                          cmd.name,
                          style: TextStyle(
                            color: p.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class CategoriesGrid extends StatelessWidget {
  final List<ControlCategory> categories;
  final Function(ControlCategory) onCategoryTap;

  const CategoriesGrid({
    super.key,
    required this.categories,
    required this.onCategoryTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1.5,
        ),
        itemCount: categories.length,
        itemBuilder: (context, index) {
          final cat = categories[index];
          return Material(
            color: p.surface,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => onCategoryTap(cat),
              child: Padding(
                padding: const EdgeInsets.all(14.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Icon(cat.icon, color: p.primary, size: 22),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: p.textDisabled,
                          size: 18,
                        ),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          cat.name,
                          style: TextStyle(
                            color: p.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.2,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          cat.description,
                          style: TextStyle(color: p.textMuted, fontSize: 11),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class RecentActivityList extends StatelessWidget {
  final List<RecentCommand> recent;

  const RecentActivityList({super.key, required this.recent});

  @override
  Widget build(BuildContext context) {
    if (recent.isEmpty) return const SizedBox.shrink();
    final p = context.palette;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0),
          child: Text(
            'RECENT ACTIVITY',
            style: TextStyle(
              color: p.textMuted,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.0,
            ),
          ),
        ),
        const SizedBox(height: 10),
        GroupedSurface(
          margin: const EdgeInsets.symmetric(horizontal: 16.0),
          dividerIndent: 44,
          children: [
            for (final item in recent)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    Icon(item.icon, color: p.textSecondary, size: 18),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        item.commandName,
                        style: TextStyle(color: p.textPrimary, fontSize: 13),
                      ),
                    ),
                    Text(
                      item.time,
                      style: TextStyle(color: p.textMuted, fontSize: 11),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: item.success ? p.success : p.error,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}
