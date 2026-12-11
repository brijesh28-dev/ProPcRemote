import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/services/network_service.dart';

typedef DriveState = DriveTelemetry;

@immutable
class DashboardState {
  final String pcName;
  final bool isConnected;
  final String connectionType;
  final String connectionQuality;
  final int latencyMs;
  final double cpuUsage;
  final double ramUsage;
  final double gpuUsage;
  final double batteryLevel;
  final bool hasBattery;
  final bool isCharging;
  final double volume;
  final bool isMuted;
  final double brightness;
  final bool safeMode;
  final String activeWindowTitle;
  final List<DriveState> drives;
  final bool hasRealData;

  const DashboardState({
    required this.pcName,
    required this.isConnected,
    required this.connectionType,
    required this.connectionQuality,
    required this.latencyMs,
    required this.cpuUsage,
    required this.ramUsage,
    required this.gpuUsage,
    required this.batteryLevel,
    this.hasBattery = false,
    required this.isCharging,
    required this.volume,
    this.isMuted = false,
    required this.brightness,
    this.safeMode = false,
    this.activeWindowTitle = '',
    required this.drives,
    this.hasRealData = false,
  });

  DashboardState copyWith({
    String? pcName,
    bool? isConnected,
    String? connectionType,
    String? connectionQuality,
    int? latencyMs,
    double? cpuUsage,
    double? ramUsage,
    double? gpuUsage,
    double? batteryLevel,
    bool? hasBattery,
    bool? isCharging,
    double? volume,
    bool? isMuted,
    double? brightness,
    bool? safeMode,
    String? activeWindowTitle,
    List<DriveState>? drives,
    bool? hasRealData,
  }) {
    return DashboardState(
      pcName: pcName ?? this.pcName,
      isConnected: isConnected ?? this.isConnected,
      connectionType: connectionType ?? this.connectionType,
      connectionQuality: connectionQuality ?? this.connectionQuality,
      latencyMs: latencyMs ?? this.latencyMs,
      cpuUsage: cpuUsage ?? this.cpuUsage,
      ramUsage: ramUsage ?? this.ramUsage,
      gpuUsage: gpuUsage ?? this.gpuUsage,
      batteryLevel: batteryLevel ?? this.batteryLevel,
      hasBattery: hasBattery ?? this.hasBattery,
      isCharging: isCharging ?? this.isCharging,
      volume: volume ?? this.volume,
      isMuted: isMuted ?? this.isMuted,
      brightness: brightness ?? this.brightness,
      safeMode: safeMode ?? this.safeMode,
      activeWindowTitle: activeWindowTitle ?? this.activeWindowTitle,
      drives: drives ?? this.drives,
      hasRealData: hasRealData ?? this.hasRealData,
    );
  }
}

class DashboardViewModel extends Notifier<DashboardState> {
  @override
  DashboardState build() {
    ref.listen(networkServiceProvider, (_, next) {
      _syncFromNetwork(next);
    });

    final current = ref.read(networkServiceProvider);
    return _mapState(
      const DashboardState(
        pcName: 'Windows PC',
        isConnected: false,
        connectionType: 'LAN',
        connectionQuality: 'Encrypted v2',
        latencyMs: 0,
        cpuUsage: 0,
        ramUsage: 0,
        gpuUsage: 0,
        batteryLevel: 0.0,
        isCharging: false,
        volume: 0.50,
        brightness: 0.75,
        drives: [],
      ),
      current,
    );
  }

  void _syncFromNetwork(NetworkState next) {
    state = _mapState(state, next);
  }

  static DashboardState _mapState(DashboardState prev, NetworkState next) {
    final t = next.telemetry;
    if (t == null) {
      return prev.copyWith(
        isConnected: next.isConnected,
        pcName: next.connectedHost ?? prev.pcName,
        latencyMs: next.latencyMs,
        hasRealData: false,
      );
    }
    return prev.copyWith(
      isConnected: next.isConnected,
      pcName: t.hostname.isNotEmpty ? t.hostname : (next.connectedHost ?? prev.pcName),
      latencyMs: next.latencyMs,
      cpuUsage: t.cpuPercent / 100.0,
      ramUsage: t.ramPercent / 100.0,
      gpuUsage: t.gpuPercent / 100.0,
      batteryLevel: t.hasBattery ? t.batteryPercent / 100.0 : prev.batteryLevel,
      hasBattery: t.hasBattery,
      isCharging: t.isCharging,
      brightness: t.brightness >= 0 ? t.brightness / 100.0 : prev.brightness,
      volume: t.volumePercent >= 0 ? t.volumePercent / 100.0 : prev.volume,
      isMuted: t.isMuted,
      safeMode: t.safeMode,
      activeWindowTitle: t.activeWindowTitle,
      drives: t.drives,
      hasRealData: true,
    );
  }

  void setVolume(double value) {
    state = state.copyWith(volume: value.clamp(0.0, 1.0));
  }

  void commitVolume(double value) {
    final clamped = value.clamp(0.0, 1.0);
    state = state.copyWith(volume: clamped);
    final pct = (clamped * 100).round();
    ref.read(networkServiceProvider.notifier).sendRaw('SET:VOLUME:$pct');
  }

  void toggleMute() {
    final nextMute = !state.isMuted;
    state = state.copyWith(isMuted: nextMute);
    ref.read(networkServiceProvider.notifier).sendRaw('SET:MUTE:${nextMute ? '1' : '0'}');
  }

  void setBrightness(double value) {
    state = state.copyWith(brightness: value.clamp(0.0, 1.0));
  }

  void commitBrightness(double value) {
    final clamped = value.clamp(0.0, 1.0);
    state = state.copyWith(brightness: clamped);
    final pct = (clamped * 100).round();
    ref.read(networkServiceProvider.notifier).sendRaw('SET:BRIGHTNESS:$pct');
  }
}

final dashboardViewModelProvider =
    NotifierProvider<DashboardViewModel, DashboardState>(DashboardViewModel.new);
