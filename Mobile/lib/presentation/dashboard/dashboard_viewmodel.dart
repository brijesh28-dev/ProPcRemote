import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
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
  final bool brightnessSupported;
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
    this.brightnessSupported = false,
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
    bool? brightnessSupported,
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
      brightnessSupported: brightnessSupported ?? this.brightnessSupported,
      safeMode: safeMode ?? this.safeMode,
      activeWindowTitle: activeWindowTitle ?? this.activeWindowTitle,
      drives: drives ?? this.drives,
      hasRealData: hasRealData ?? this.hasRealData,
    );
  }
}

class DashboardViewModel extends Notifier<DashboardState> {
  static const Duration _throttleInterval = Duration(milliseconds: 60);
  static const Duration _telemetryHoldDuration = Duration(milliseconds: 2200);

  bool _draggingVolume = false;
  bool _draggingBrightness = false;
  DateTime? _volumeHoldUntil;
  DateTime? _brightnessHoldUntil;
  DateTime? _muteHoldUntil;
  int? _pendingVolumePct;
  int? _pendingBrightnessPct;
  Timer? _volumeThrottle;
  Timer? _brightnessThrottle;

  @override
  DashboardState build() {
    ref.onDispose(() {
      _volumeThrottle?.cancel();
      _brightnessThrottle?.cancel();
    });
    ref.listen(networkServiceProvider, (_, next) {
      _syncFromNetwork(next);
    });

    final current = ref.read(networkServiceProvider);
    return _mapState(
      const DashboardState(
        pcName: 'Windows PC',
        isConnected: false,
        connectionType: 'LAN',
        connectionQuality: 'Offline',
        latencyMs: 0,
        cpuUsage: 0,
        ramUsage: 0,
        gpuUsage: 0,
        batteryLevel: 0.0,
        isCharging: false,
        volume: 0.50,
        brightness: 0.0,
        brightnessSupported: false,
        drives: [],
      ),
      current,
    );
  }

  void _syncFromNetwork(NetworkState next) {
    state = _mapState(state, next);
  }

  DashboardState _mapState(DashboardState prev, NetworkState next) {
    final t = next.telemetry;
    final qualityLabel = next.isConnected
        ? (next.protocolVersion != null ? 'Encrypted ${next.protocolVersion}' : 'Encrypted')
        : 'Offline';
    if (t == null) {
      return prev.copyWith(
        isConnected: next.isConnected,
        connectionQuality: qualityLabel,
        pcName: next.connectedHost ?? prev.pcName,
        latencyMs: next.latencyMs,
        brightnessSupported: false,
        hasRealData: false,
      );
    }

    final now = ref.read(clockProvider).now();
    final volHoldActive = _draggingVolume ||
        (_volumeHoldUntil != null && now.isBefore(_volumeHoldUntil!));
    double nextVolume = prev.volume;
    if (t.volumePercent >= 0) {
      final telVol = t.volumePercent / 100.0;
      if (!volHoldActive) {
        nextVolume = telVol;
        _volumeHoldUntil = null;
      } else if (!_draggingVolume && (telVol - prev.volume).abs() <= 0.02) {
        nextVolume = telVol;
        _volumeHoldUntil = null;
      }
    }

    final brSupported = t.brightness >= 0;
    final brHoldActive = _draggingBrightness ||
        (_brightnessHoldUntil != null && now.isBefore(_brightnessHoldUntil!));
    double nextBrightness = prev.brightness;
    if (brSupported) {
      final telBr = t.brightness / 100.0;
      if (!brHoldActive) {
        nextBrightness = telBr;
        _brightnessHoldUntil = null;
      } else if (!_draggingBrightness && (telBr - prev.brightness).abs() <= 0.02) {
        nextBrightness = telBr;
        _brightnessHoldUntil = null;
      }
    }

    final muteHoldActive = _muteHoldUntil != null && now.isBefore(_muteHoldUntil!);
    bool nextMuted = prev.isMuted;
    if (!muteHoldActive || t.isMuted == prev.isMuted) {
      nextMuted = t.isMuted;
      _muteHoldUntil = null;
    }

    return prev.copyWith(
      isConnected: next.isConnected,
      connectionQuality: qualityLabel,
      pcName: t.hostname.isNotEmpty ? t.hostname : (next.connectedHost ?? prev.pcName),
      latencyMs: next.latencyMs,
      cpuUsage: t.cpuPercent / 100.0,
      ramUsage: t.ramPercent / 100.0,
      gpuUsage: t.gpuPercent / 100.0,
      batteryLevel: t.hasBattery ? t.batteryPercent / 100.0 : prev.batteryLevel,
      hasBattery: t.hasBattery,
      isCharging: t.isCharging,
      brightness: nextBrightness,
      brightnessSupported: brSupported,
      volume: nextVolume,
      isMuted: nextMuted,
      safeMode: t.safeMode,
      activeWindowTitle: t.activeWindowTitle,
      drives: t.drives,
      hasRealData: true,
    );
  }

  void beginVolumeDrag() {
    _draggingVolume = true;
  }

  void setVolume(double value) {
    final clamped = value.clamp(0.0, 1.0);
    _draggingVolume = true;
    state = state.copyWith(volume: clamped);
    if (!state.isConnected) return;
    _pendingVolumePct = (clamped * 100).round();
    if (_volumeThrottle == null || !_volumeThrottle!.isActive) {
      _flushPendingVolume();
      _volumeThrottle = Timer(_throttleInterval, () {
        if (_pendingVolumePct != null) {
          _flushPendingVolume();
        }
      });
    }
  }

  void _flushPendingVolume() {
    final pct = _pendingVolumePct;
    _pendingVolumePct = null;
    if (pct == null || !state.isConnected) return;
    ref.read(networkServiceProvider.notifier).sendRaw('SET:VOLUME:$pct');
  }

  void commitVolume(double value) {
    _volumeThrottle?.cancel();
    _pendingVolumePct = null;
    _draggingVolume = false;
    final clamped = value.clamp(0.0, 1.0);
    final now = ref.read(clockProvider).now();
    _volumeHoldUntil = now.add(_telemetryHoldDuration);
    state = state.copyWith(volume: clamped);
    if (!state.isConnected) return;
    final pct = (clamped * 100).round();
    unawaited(ref.read(networkServiceProvider.notifier).sendQuery('SET:VOLUME:$pct'));
  }

  void toggleMute() {
    if (!state.isConnected) return;
    final nextMute = !state.isMuted;
    _muteHoldUntil = ref.read(clockProvider).now().add(_telemetryHoldDuration);
    state = state.copyWith(isMuted: nextMute);
    unawaited(
      ref.read(networkServiceProvider.notifier).sendQuery('SET:MUTE:${nextMute ? '1' : '0'}'),
    );
  }

  void beginBrightnessDrag() {
    _draggingBrightness = true;
  }

  void setBrightness(double value) {
    final clamped = value.clamp(0.0, 1.0);
    _draggingBrightness = true;
    state = state.copyWith(brightness: clamped);
    if (!state.isConnected || !state.brightnessSupported) return;
    _pendingBrightnessPct = (clamped * 100).round();
    if (_brightnessThrottle == null || !_brightnessThrottle!.isActive) {
      _flushPendingBrightness();
      _brightnessThrottle = Timer(_throttleInterval, () {
        if (_pendingBrightnessPct != null) {
          _flushPendingBrightness();
        }
      });
    }
  }

  void _flushPendingBrightness() {
    final pct = _pendingBrightnessPct;
    _pendingBrightnessPct = null;
    if (pct == null || !state.isConnected || !state.brightnessSupported) return;
    ref.read(networkServiceProvider.notifier).sendRaw('SET:BRIGHTNESS:$pct');
  }

  void commitBrightness(double value) {
    _brightnessThrottle?.cancel();
    _pendingBrightnessPct = null;
    _draggingBrightness = false;
    final clamped = value.clamp(0.0, 1.0);
    final now = ref.read(clockProvider).now();
    _brightnessHoldUntil = now.add(_telemetryHoldDuration);
    state = state.copyWith(brightness: clamped);
    if (!state.isConnected || !state.brightnessSupported) return;
    final pct = (clamped * 100).round();
    unawaited(
      ref.read(networkServiceProvider.notifier).sendQuery('SET:BRIGHTNESS:$pct').then((rsp) {
        if (ref.mounted && rsp != null && rsp.contains('BRIGHTNESS_UNSUPPORTED')) {
          _brightnessHoldUntil = null;
          state = state.copyWith(brightnessSupported: false);
        }
      }),
    );
  }
}

final dashboardViewModelProvider =
    NotifierProvider<DashboardViewModel, DashboardState>(DashboardViewModel.new);
