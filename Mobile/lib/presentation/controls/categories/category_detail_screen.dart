import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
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
                volume: state.volume,
                isMuted: state.isMuted,
                songName: state.songName,
                artistName: state.artistName,
                onPlayPause: vm.togglePlayPause,
                onPrevious: vm.skipPrev,
                onNext: vm.skipNext,
                onVolumeChanged: vm.setVolume,
                onVolumeChangeEnd: vm.commitVolume,
                onMuteToggle: vm.toggleMute,
              ),
              const SizedBox(height: 24),
            ] else if (category.id == 'display') ...[
              DisplaySection(
                brightness: state.brightness,
                selectedDisplay: state.selectedDisplay,
                availableDisplays: state.availableDisplays,
                onBrightnessChanged: vm.setBrightness,
                onBrightnessChangeEnd: vm.commitBrightness,
                onDisplayChanged: vm.selectDisplay,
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
                onToggleBluetooth: vm.toggleBluetooth,
                onToggleWifi: vm.toggleWifi,
                onToggleNightLight: vm.toggleNightLight,
                onPowerModeChanged: vm.setPowerMode,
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
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                itemCount: categoryCommands.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final cmd = categoryCommands[index];
                  return _buildCommandRow(context, ref, cmd, vm);
                },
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
      color: p.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: p.border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => confirmAndExecuteCommand(context, ref, cmd),
        child: Container(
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
