import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../common/grouped_surface.dart';
import '../controls_viewmodel.dart';
import '../components/hub_components.dart';
import '../components/system_section.dart';
import '../components/media_section.dart';
import '../components/display_section.dart';
import '../components/toggles_section.dart';
import '../components/tools_section.dart';
import '../components/applications_section.dart';

class CategoryDetailScreen extends ConsumerWidget {
  final ControlCategory category;

  const CategoryDetailScreen({super.key, required this.category});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final state = ref.watch(controlsViewModelProvider);
    final vm = ref.read(controlsViewModelProvider.notifier);

    final categoryCommands = state.allCommands
        .where((c) => c.categoryId == category.id)
        .toList();

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.background,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios_new, color: p.textPrimary, size: 18),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          category.name,
          style: TextStyle(
            color: p.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 32, top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (category.id == 'system') ...[
              SystemSection(
                onExecute: (action) {
                  final match = state.allCommands.where(
                    (c) => c.name.toLowerCase().contains(action.toLowerCase()),
                  );
                  if (match.isNotEmpty) {
                    confirmAndExecuteCommand(context, ref, match.first);
                  } else {
                    vm.sendRaw('CMD:$action');
                  }
                },
              ),
              const SizedBox(height: 24),
            ] else if (category.id == 'audio') ...[
              MediaSection(
                isPlaying: state.isPlaying,
                isConnected: state.isConnected,
                volume: state.volume,
                isMuted: state.isMuted,
                songName: state.songName,
                artistName: state.artistName,
                onPlayPause: vm.togglePlayPause,
                onPrevious: vm.skipPrev,
                onNext: vm.skipNext,
                onVolumeChangeStart: (_) => vm.beginVolumeDrag(),
                onVolumeChanged: vm.setVolume,
                onVolumeChangeEnd: vm.commitVolume,
                onMuteToggle: vm.toggleMute,
              ),
              const SizedBox(height: 24),
            ] else if (category.id == 'display') ...[
              DisplaySection(
                brightness: state.brightness,
                brightnessSupported: state.brightnessSupported,
                isConnected: state.isConnected,
                selectedDisplay: state.selectedDisplay,
                availableDisplays: state.availableDisplays,
                displaysError: state.displaysError,
                onBrightnessChangeStart: (_) => vm.beginBrightnessDrag(),
                onBrightnessChanged: vm.setBrightness,
                onBrightnessChangeEnd: vm.commitBrightness,
                onDisplayChanged: (id) async {
                  final err = await vm.selectDisplay(id);
                  if (err != null && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
                  }
                },
                onRefreshDisplays: vm.refreshDisplays,
                onTurnOffDisplay: vm.turnOffDisplay,
              ),
              const SizedBox(height: 24),
            ] else if (category.id == 'apps') ...[
              const ApplicationsSection(showAllProcesses: false),
              const SizedBox(height: 24),
            ] else if (category.id == 'processes') ...[
              const ApplicationsSection(showAllProcesses: true),
              const SizedBox(height: 24),
            ] else if (category.id == 'network') ...[
              TogglesSection(
                nightLight: state.nightLight,
                powerMode: state.powerMode,
                onToggleBluetooth: () async {
                  final err = await vm.toggleBluetooth();
                  if (err != null && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
                  }
                },
                onToggleWifi: () async {
                  // M40: explicit disconnect warning before toggling Wi-Fi.
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      backgroundColor: p.surface,
                      title: Text('Toggle PC Wi-Fi?', style: TextStyle(color: p.textPrimary)),
                      content: Text(
                        'Turning off Wi-Fi on your PC may immediately disconnect this remote session.',
                        style: TextStyle(color: p.textSecondary, fontSize: 13),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(ctx).pop(false),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: p.error,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () => Navigator.of(ctx).pop(true),
                          child: const Text('Toggle Wi-Fi'),
                        ),
                      ],
                    ),
                  );
                  if (confirmed != true || !context.mounted) return;
                  final err = await vm.toggleWifi();
                  if (err != null && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
                  }
                },
                onToggleNightLight: () async {
                  final err = await vm.toggleNightLight();
                  if (err != null && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
                  }
                },
                onPowerModeChanged: (mode) async {
                  final err = await vm.setPowerMode(mode);
                  if (err != null && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
                  }
                },
              ),
              const SizedBox(height: 24),
            ] else if (category.id == 'capture') ...[
              const ToolsSection(),
              const SizedBox(height: 24),
            ],

            if (categoryCommands.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: Text(
                  'COMMANDS',
                  style: TextStyle(
                    color: p.textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.0,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              GroupedSurface(
                margin: const EdgeInsets.symmetric(horizontal: 16.0),
                dividerIndent: 58,
                children: [
                  for (final cmd in categoryCommands)
                    _buildCommandRow(context, ref, cmd, vm),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCommandRow(
    BuildContext context,
    WidgetRef ref,
    ControlCommand cmd,
    ControlsViewModel vm,
  ) {
    final p = context.palette;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => confirmAndExecuteCommand(context, ref, cmd),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: cmd.isDangerous
                      ? p.error.withValues(alpha: 0.14)
                      : p.primaryTint,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  cmd.icon,
                  color: cmd.isDangerous ? p.error : p.primary,
                  size: 18,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  cmd.name,
                  style: TextStyle(
                    color: cmd.isDangerous ? p.error : p.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              IconButton(
                icon: Icon(
                  cmd.isFavorite ? Icons.star_rounded : Icons.star_border_rounded,
                  color: cmd.isFavorite ? Colors.amberAccent : p.textDisabled,
                  size: 20,
                ),
                onPressed: () => vm.toggleFavorite(cmd.id),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
