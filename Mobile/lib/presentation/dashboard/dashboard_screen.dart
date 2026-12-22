import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import 'dashboard_viewmodel.dart';
import 'components/dashboard_header.dart';
import 'components/connection_card.dart';
import 'components/quick_actions_section.dart';
import 'components/performance_card.dart';
import 'components/storage_card.dart';
import 'components/display_sound_card.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(dashboardViewModelProvider);
    final vm = ref.read(dashboardViewModelProvider.notifier);
    final p = context.palette;

    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DashboardHeader(
                pcName: state.pcName,
                isConnected: state.isConnected,
              ),
              const ConnectionCard(),
              const SizedBox(height: 20),
              const QuickActionsSection(),
              const SizedBox(height: 20),
              PerformanceCard(
                cpuUsage: state.cpuUsage,
                ramUsage: state.ramUsage,
                gpuUsage: state.gpuUsage,
                batteryLevel: state.batteryLevel,
                hasBattery: state.hasBattery,
                hasRealData: state.hasRealData,
              ),
              if (state.drives.isNotEmpty) ...[
                const SizedBox(height: 20),
                StorageCard(drives: state.drives),
              ],
              const SizedBox(height: 20),
              DisplaySoundCard(
                volume: state.volume,
                isMuted: state.isMuted,
                brightness: state.brightness,
                brightnessSupported: state.brightnessSupported,
                isConnected: state.isConnected,
                onVolumeChangeStart: (_) => vm.beginVolumeDrag(),
                onVolumeChanged: vm.setVolume,
                onVolumeChangeEnd: vm.commitVolume,
                onMuteToggle: vm.toggleMute,
                onBrightnessChangeStart: (_) => vm.beginBrightnessDrag(),
                onBrightnessChanged: vm.setBrightness,
                onBrightnessChangeEnd: vm.commitBrightness,
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}
