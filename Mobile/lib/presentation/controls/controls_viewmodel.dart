import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/custom_macro.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/network_service.dart';

class ControlCategory {
  final String id;
  final String name;
  final String description;
  final IconData icon;

  const ControlCategory({
    required this.id,
    required this.name,
    required this.description,
    required this.icon,
  });
}

class ControlCommand {
  final String id;
  final String name;
  final IconData icon;
  final String categoryId;
  final bool isFavorite;
  final bool isDangerous;

  const ControlCommand({
    required this.id,
    required this.name,
    required this.icon,
    required this.categoryId,
    this.isFavorite = false,
    this.isDangerous = false,
  });

  ControlCommand copyWith({bool? isFavorite}) {
    return ControlCommand(
      id: id,
      name: name,
      icon: icon,
      categoryId: categoryId,
      isFavorite: isFavorite ?? this.isFavorite,
      isDangerous: isDangerous,
    );
  }
}

class RecentCommand {
  final String commandName;
  final IconData icon;
  final String time;
  final bool success;

  const RecentCommand({
    required this.commandName,
    required this.icon,
    required this.time,
    this.success = true,
  });
}

@immutable
class ControlsState {
  final String pcName;
  final bool isConnected;
  final String searchQuery;
  final List<ControlCategory> categories;
  final List<ControlCommand> allCommands;
  final List<RecentCommand> recentCommands;

  // Audio/Media
  final bool isPlaying;
  final double volume;
  final bool isMuted;
  final String? songName;
  final String? artistName;

  // Display & Toggles
  final double brightness;
  final bool brightnessSupported;
  final String selectedDisplay;
  final List<DisplayInfo> availableDisplays;
  final bool nightLight;
  final bool safeMode;
  final String powerMode;

  // Live PC Apps & Processes
  final List<RemoteAppInfo> runningApps;
  final bool isLoadingApps;
  final String? appsError;
  final List<RemoteAppInfo> runningProcesses;
  final bool isLoadingProcesses;
  final String? processesError;
  final String? displaysError;
  final List<CustomMacro> customMacros;

  const ControlsState({
    required this.pcName,
    required this.isConnected,
    required this.searchQuery,
    required this.categories,
    required this.allCommands,
    required this.recentCommands,
    required this.isPlaying,
    required this.volume,
    required this.isMuted,
    this.songName,
    this.artistName,
    required this.brightness,
    this.brightnessSupported = false,
    required this.selectedDisplay,
    required this.availableDisplays,
    this.nightLight = false,
    this.safeMode = false,
    this.powerMode = 'Balanced',
    this.runningApps = const [],
    this.isLoadingApps = false,
    this.appsError,
    this.runningProcesses = const [],
    this.isLoadingProcesses = false,
    this.processesError,
    this.displaysError,
    this.customMacros = CustomMacro.defaultPresets,
  });

  List<ControlCommand> get favoriteCommands =>
      allCommands.where((c) => c.isFavorite).toList(growable: false);

  ControlsState copyWith({
    String? pcName,
    bool? isConnected,
    String? searchQuery,
    List<ControlCategory>? categories,
    List<ControlCommand>? allCommands,
    List<RecentCommand>? recentCommands,
    bool? isPlaying,
    double? volume,
    bool? isMuted,
    String? songName,
    String? artistName,
    bool clearMediaMeta = false,
    double? brightness,
    bool? brightnessSupported,
    String? selectedDisplay,
    List<DisplayInfo>? availableDisplays,
    bool? nightLight,
    bool? safeMode,
    String? powerMode,
    List<RemoteAppInfo>? runningApps,
    bool? isLoadingApps,
    String? appsError,
    bool clearAppsError = false,
    List<RemoteAppInfo>? runningProcesses,
    bool? isLoadingProcesses,
    String? processesError,
    bool clearProcessesError = false,
    String? displaysError,
    bool clearDisplaysError = false,
    List<CustomMacro>? customMacros,
  }) {
    return ControlsState(
      pcName: pcName ?? this.pcName,
      isConnected: isConnected ?? this.isConnected,
      searchQuery: searchQuery ?? this.searchQuery,
      categories: categories ?? this.categories,
      allCommands: allCommands ?? this.allCommands,
      recentCommands: recentCommands ?? this.recentCommands,
      isPlaying: isPlaying ?? this.isPlaying,
      volume: volume ?? this.volume,
      isMuted: isMuted ?? this.isMuted,
      songName: clearMediaMeta ? null : (songName ?? this.songName),
      artistName: clearMediaMeta ? null : (artistName ?? this.artistName),
      brightness: brightness ?? this.brightness,
      brightnessSupported: brightnessSupported ?? this.brightnessSupported,
      selectedDisplay: selectedDisplay ?? this.selectedDisplay,
      availableDisplays: availableDisplays ?? this.availableDisplays,
      nightLight: nightLight ?? this.nightLight,
      safeMode: safeMode ?? this.safeMode,
      powerMode: powerMode ?? this.powerMode,
      runningApps: runningApps ?? this.runningApps,
      isLoadingApps: isLoadingApps ?? this.isLoadingApps,
      appsError: clearAppsError ? null : (appsError ?? this.appsError),
      runningProcesses: runningProcesses ?? this.runningProcesses,
      isLoadingProcesses: isLoadingProcesses ?? this.isLoadingProcesses,
      processesError: clearProcessesError ? null : (processesError ?? this.processesError),
      displaysError: clearDisplaysError ? null : (displaysError ?? this.displaysError),
      customMacros: customMacros ?? this.customMacros,
    );
  }
}

class ControlsViewModel extends Notifier<ControlsState> {
  static const _favoritesPrefKey = 'controls_favorite_ids';
  static const _macrosPrefKey = 'controls_custom_macros_v1';
  static const Duration _throttleInterval = Duration(milliseconds: 60);
  static const Duration _telemetryHoldDuration = Duration(milliseconds: 2200);

  bool _draggingVolume = false;
  bool _draggingBrightness = false;
  DateTime? _volumeHoldUntil;
  DateTime? _brightnessHoldUntil;
  DateTime? _muteHoldUntil;
  DateTime? _nightLightHoldUntil;
  int? _pendingVolumePct;
  int? _pendingBrightnessPct;
  Timer? _volumeThrottle;
  Timer? _brightnessThrottle;
  String? _lastHostKey;

  String? _hostKey(NetworkState s) {
    final pub = s.trustedPcPubB64;
    if (pub != null && pub.isNotEmpty) return pub;
    final host = s.connectedHost;
    if (host != null && host.isNotEmpty) return host;
    return s.connectedIp;
  }

  @override
  ControlsState build() {
    ref.onDispose(() {
      _volumeThrottle?.cancel();
      _brightnessThrottle?.cancel();
    });
    ref.listen(networkServiceProvider, (prev, next) {
      final becameConnected = !(prev?.isConnected ?? false) && next.isConnected;
      final nextHostKey = next.isConnected ? _hostKey(next) : null;
      final hostChanged = next.isConnected &&
          _lastHostKey != null &&
          nextHostKey != null &&
          nextHostKey != _lastHostKey;
      if (hostChanged || (!next.isConnected && (prev?.isConnected ?? false))) {
        // M38: clear obsolete host-scoped lists and errors on disconnect or host switch.
        state = state.copyWith(
          runningApps: const [],
          runningProcesses: const [],
          availableDisplays: const [DisplayInfo(id: 'Primary', name: 'Primary', isPrimary: true)],
          selectedDisplay: 'Primary',
          clearAppsError: true,
          clearProcessesError: true,
          clearDisplaysError: true,
        );
      }
      if (next.isConnected) _lastHostKey = nextHostKey;
      _syncFromNetwork(next);
      if (becameConnected || hostChanged) {
        unawaited(refreshDisplays());
      }
    });

    final prefs = ref.read(sharedPreferencesProvider);
    final savedFavs = prefs.getStringList(_favoritesPrefKey)?.toSet();
    final savedMacros = CustomMacro.decodeList(prefs.getString(_macrosPrefKey));

    const defaultCategories = [
      ControlCategory(id: 'system', name: 'SYSTEM & POWER', description: 'Power, lock and session controls', icon: Icons.power_settings_new),
      ControlCategory(id: 'audio', name: 'AUDIO & MEDIA', description: 'Master volume, mute and playback', icon: Icons.volume_up),
      ControlCategory(id: 'display', name: 'DISPLAY', description: 'Brightness, night light and screen', icon: Icons.monitor),
      ControlCategory(id: 'apps', name: 'APPLICATIONS', description: 'Launch, switch and close PC apps', icon: Icons.apps),
      ControlCategory(id: 'processes', name: 'PROCESSES', description: 'Monitor & terminate unresponsive tasks', icon: Icons.memory),
      ControlCategory(id: 'windows', name: 'WINDOWS', description: 'Window management and multitasking', icon: Icons.window),
      ControlCategory(id: 'input', name: 'INPUT', description: 'Clipboard shortcuts and quick keys', icon: Icons.keyboard),
      ControlCategory(id: 'network', name: 'NETWORK & DEVICES', description: 'Wi-Fi, Bluetooth, DNS and toggles', icon: Icons.wifi),
      ControlCategory(id: 'capture', name: 'SCREEN & CLIPBOARD', description: 'On-demand screen snapshot & clipboard sync', icon: Icons.camera_alt),
      ControlCategory(id: 'storage', name: 'STORAGE & TOOLS', description: 'C: Drive, Recycle Bin, Terminal & PowerShell', icon: Icons.build),
    ];

    final rawCommands = [
      const ControlCommand(id: 'cmd_lock', name: 'Lock PC', icon: Icons.lock, categoryId: 'system', isFavorite: true, isDangerous: true),
      const ControlCommand(id: 'cmd_sleep', name: 'Sleep', icon: Icons.nightlight_round, categoryId: 'system', isDangerous: true),
      const ControlCommand(id: 'cmd_restart', name: 'Restart', icon: Icons.restart_alt, categoryId: 'system', isDangerous: true),
      const ControlCommand(id: 'cmd_shutdown', name: 'Shutdown', icon: Icons.power_settings_new, categoryId: 'system', isDangerous: true),

      const ControlCommand(id: 'cmd_win_min_all', name: 'Minimize All', icon: Icons.minimize, categoryId: 'windows'),
      const ControlCommand(id: 'cmd_win_minimize', name: 'Minimize Window', icon: Icons.keyboard_arrow_down_rounded, categoryId: 'windows'),
      const ControlCommand(id: 'cmd_win_maximize', name: 'Maximize / Restore', icon: Icons.crop_square_rounded, categoryId: 'windows'),
      const ControlCommand(id: 'cmd_win_close', name: 'Close Current', icon: Icons.close, categoryId: 'windows'),
      const ControlCommand(id: 'cmd_win_task_view', name: 'Task View', icon: Icons.view_agenda, categoryId: 'windows'),

      const ControlCommand(id: 'cmd_inp_copy', name: 'Copy (Ctrl+C)', icon: Icons.copy, categoryId: 'input'),
      const ControlCommand(id: 'cmd_inp_paste', name: 'Paste (Ctrl+V)', icon: Icons.paste, categoryId: 'input'),
      const ControlCommand(id: 'cmd_inp_esc', name: 'Escape', icon: Icons.keyboard_return, categoryId: 'input'),

      const ControlCommand(id: 'cmd_volume_up', name: 'Volume Up', icon: Icons.volume_up, categoryId: 'audio', isFavorite: true),
      const ControlCommand(id: 'cmd_volume_dn', name: 'Volume Down', icon: Icons.volume_down, categoryId: 'audio'),
      const ControlCommand(id: 'cmd_mute', name: 'Mute', icon: Icons.volume_off, categoryId: 'audio'),
      const ControlCommand(id: 'cmd_play', name: 'Play / Pause', icon: Icons.play_circle_outline, categoryId: 'audio'),
      const ControlCommand(id: 'cmd_next', name: 'Next Track', icon: Icons.skip_next, categoryId: 'audio'),
      const ControlCommand(id: 'cmd_prev', name: 'Prev Track', icon: Icons.skip_previous, categoryId: 'audio'),

      const ControlCommand(id: 'cmd_disp_off', name: 'Turn Off Screen', icon: Icons.monitor, categoryId: 'display'),

      const ControlCommand(id: 'cmd_proc_kill_not_resp', name: 'Kill Unresponsive', icon: Icons.gavel, categoryId: 'processes', isDangerous: true),
      const ControlCommand(id: 'cmd_proc_taskmgr', name: 'Task Manager', icon: Icons.list_alt, categoryId: 'processes'),

      const ControlCommand(id: 'cmd_net_flush_dns', name: 'Flush DNS', icon: Icons.cleaning_services, categoryId: 'network'),
      const ControlCommand(id: 'cmd_net_wifi', name: 'Toggle Wi-Fi', icon: Icons.wifi, categoryId: 'network', isDangerous: true),
      const ControlCommand(id: 'cmd_dev_bt', name: 'Toggle Bluetooth', icon: Icons.bluetooth, categoryId: 'network'),

      const ControlCommand(id: 'cmd_screenshot', name: 'Screenshot', icon: Icons.camera_alt, categoryId: 'capture', isFavorite: true),

      const ControlCommand(id: 'cmd_store_c', name: 'Open C: Drive', icon: Icons.folder, categoryId: 'storage'),
      const ControlCommand(id: 'cmd_store_recycle', name: 'Empty Recycle Bin', icon: Icons.delete_sweep, categoryId: 'storage', isDangerous: true),
      const ControlCommand(id: 'cmd_adv_cmd', name: 'Command Prompt', icon: Icons.terminal, categoryId: 'storage', isDangerous: true),
      const ControlCommand(id: 'cmd_adv_ps', name: 'PowerShell', icon: Icons.code, categoryId: 'storage', isDangerous: true),
    ].map((c) => savedFavs != null ? c.copyWith(isFavorite: savedFavs.contains(c.id)) : c).toList(growable: false);

    final net = ref.read(networkServiceProvider);
    _lastHostKey = net.isConnected ? _hostKey(net) : null;
    final t = net.telemetry;
    if (net.isConnected) {
      unawaited(Future.microtask(refreshDisplays));
    }
    return ControlsState(
      pcName: t?.hostname.isNotEmpty == true ? t!.hostname : (net.connectedHost ?? 'Windows PC'),
      isConnected: net.isConnected,
      searchQuery: '',
      categories: defaultCategories,
      allCommands: rawCommands,
      recentCommands: const [],
      isPlaying: t?.isMediaPlaying ?? false,
      songName: (t != null && t.mediaTitle.isNotEmpty) ? t.mediaTitle : null,
      artistName: (t != null && t.mediaArtist.isNotEmpty) ? t.mediaArtist : null,
      volume: t != null && t.volumePercent >= 0 ? t.volumePercent / 100.0 : 0.5,
      isMuted: t?.isMuted ?? false,
      brightness: t != null && t.brightness >= 0 ? t.brightness / 100.0 : 0.0,
      brightnessSupported: t != null && t.brightness >= 0,
      selectedDisplay: 'Primary',
      availableDisplays: const [DisplayInfo(id: 'Primary', name: 'Primary', isPrimary: true)],
      nightLight: t?.nightLight ?? false,
      powerMode: t?.powerMode ?? 'Balanced',
      safeMode: t?.safeMode ?? false,
      customMacros: savedMacros,
    );
  }

  void _syncFromNetwork(NetworkState next) {
    final t = next.telemetry;
    final hasTitle = t != null && t.mediaTitle.isNotEmpty;
    final now = ref.read(clockProvider).now();

    double nextVolume = state.volume;
    if (t != null && t.volumePercent >= 0) {
      final telVol = t.volumePercent / 100.0;
      final volHold = _draggingVolume ||
          (_volumeHoldUntil != null && now.isBefore(_volumeHoldUntil!));
      if (!volHold || (!_draggingVolume && (telVol - state.volume).abs() <= 0.02)) {
        nextVolume = telVol;
        _volumeHoldUntil = null;
      }
    }

    final brSupported = t != null && t.brightness >= 0;
    double nextBrightness = state.brightness;
    if (brSupported) {
      final telBr = t.brightness / 100.0;
      final brHold = _draggingBrightness ||
          (_brightnessHoldUntil != null && now.isBefore(_brightnessHoldUntil!));
      if (!brHold || (!_draggingBrightness && (telBr - state.brightness).abs() <= 0.02)) {
        nextBrightness = telBr;
        _brightnessHoldUntil = null;
      }
    }

    bool nextMuted = state.isMuted;
    if (t != null) {
      final muteHold = _muteHoldUntil != null && now.isBefore(_muteHoldUntil!);
      if (!muteHold || t.isMuted == state.isMuted) {
        nextMuted = t.isMuted;
        _muteHoldUntil = null;
      }
    }

    bool nextNightLight = state.nightLight;
    if (t != null) {
      final nlHold = _nightLightHoldUntil != null && now.isBefore(_nightLightHoldUntil!);
      if (!nlHold || t.nightLight == state.nightLight) {
        nextNightLight = t.nightLight;
        _nightLightHoldUntil = null;
      }
    }

    state = state.copyWith(
      isConnected: next.isConnected,
      pcName: t?.hostname.isNotEmpty == true ? t!.hostname : (next.connectedHost ?? state.pcName),
      volume: nextVolume,
      isMuted: nextMuted,
      brightness: nextBrightness,
      brightnessSupported: brSupported,
      nightLight: nextNightLight,
      powerMode: t?.powerMode ?? state.powerMode,
      isPlaying: t?.isMediaPlaying ?? state.isPlaying,
      songName: hasTitle ? t.mediaTitle : null,
      artistName: hasTitle && t.mediaArtist.isNotEmpty ? t.mediaArtist : null,
      clearMediaMeta: t != null && !hasTitle,
      safeMode: t?.safeMode ?? state.safeMode,
    );
  }

  void updateSearch(String query) => state = state.copyWith(searchQuery: query);

  void toggleFavorite(String commandId) {
    final updated = state.allCommands
        .map((c) => c.id == commandId ? c.copyWith(isFavorite: !c.isFavorite) : c)
        .toList(growable: false);
    state = state.copyWith(allCommands: updated);
    final favIds = updated.where((c) => c.isFavorite).map((c) => c.id).toList();
    ref.read(sharedPreferencesProvider).setStringList(_favoritesPrefKey, favIds);
  }

  static const Map<String, String> _cmdMap = {
    'cmd_lock': 'Lock',
    'cmd_sleep': 'Sleep',
    'cmd_restart': 'Restart',
    'cmd_shutdown': 'Shutdown',
    'cmd_win_min_all': 'MinimizeAll',
    'cmd_win_minimize': 'MinimizeWindow',
    'cmd_win_maximize': 'MaximizeWindow',
    'cmd_win_close': 'CloseWindow',
    'cmd_win_task_view': 'TaskView',
    'cmd_inp_copy': 'Copy',
    'cmd_inp_paste': 'Paste',
    'cmd_inp_esc': 'Escape',
    'cmd_volume_up': 'VolumeUp',
    'cmd_volume_dn': 'VolumeDown',
    'cmd_mute': 'VolumeMute',
    'cmd_play': 'PlayPause',
    'cmd_next': 'NextTrack',
    'cmd_prev': 'PrevTrack',
    'cmd_disp_off': 'TurnOffDisplay',
    'cmd_proc_kill_not_resp': 'KillUnresponsive',
    'cmd_proc_taskmgr': 'TaskManager',
    'cmd_store_c': 'OpenCDrive',
    'cmd_store_recycle': 'EmptyRecycleBin',
    'cmd_net_flush_dns': 'FlushDns',
    'cmd_net_wifi': 'ToggleWifi',
    'cmd_dev_bt': 'ToggleBluetooth',
    'cmd_screenshot': 'Screenshot',
    'cmd_adv_cmd': 'CommandPrompt',
    'cmd_adv_ps': 'PowerShell',
  };

  Future<String?> executeCommand(ControlCommand cmd) async {
    final pcCmd = _cmdMap[cmd.id];
    if (pcCmd == null) {
      recordCommandActivity(cmd, success: false);
      return 'Unsupported command.';
    }
    if (!ref.read(networkServiceProvider).isConnected) {
      return 'Connect to PC before sending commands.';
    }
    final rsp = await ref.read(networkServiceProvider.notifier).sendQuery('CMD:$pcCmd');
    final err = _formatCommandError(rsp);
    recordCommandActivity(cmd, success: err == null);
    return err;
  }

  static String? _formatCommandError(String? rsp) {
    if (rsp == null) return 'No response from PC.';
    if (rsp == 'OK') return null;
    if (rsp == 'BLOCKED:SAFE_MODE') return 'Blocked by PC Safe Mode.';
    if (rsp == 'BLOCKED:POWER_DISABLED') return 'Power controls are disabled on PC.';
    if (rsp == 'BLOCKED:INPUT_DISABLED') return 'Remote input is disabled on PC.';
    if (rsp.startsWith('BLOCKED:')) return 'Blocked by PC policy ($rsp).';
    if (rsp.startsWith('ERROR:')) return 'PC action failed (${rsp.substring(6)}).';
    return rsp;
  }

  void recordCommandActivity(ControlCommand cmd, {bool success = true}) {
    final now = ref.read(clockProvider).now();
    final timeStr =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final newRecent = RecentCommand(
      commandName: cmd.name,
      icon: cmd.icon,
      time: timeStr,
      success: success,
    );
    state = state.copyWith(
      recentCommands: [newRecent, ...state.recentCommands].take(10).toList(growable: false),
    );
  }

  void togglePlayPause() {
    if (!state.isConnected) return;
    state = state.copyWith(isPlaying: !state.isPlaying);
    _sendCmd('PlayPause');
  }

  void skipPrev() {
    if (!state.isConnected) return;
    _sendCmd('PrevTrack');
  }

  void skipNext() {
    if (!state.isConnected) return;
    _sendCmd('NextTrack');
  }

  void beginVolumeDrag() {
    _draggingVolume = true;
  }

  void setVolume(double val) {
    final clamped = val.clamp(0.0, 1.0);
    _draggingVolume = true;
    state = state.copyWith(volume: clamped);
    if (!state.isConnected) return;
    _pendingVolumePct = (clamped * 100).round();
    if (_volumeThrottle == null || !_volumeThrottle!.isActive) {
      _flushPendingVolume();
      _volumeThrottle = Timer(_throttleInterval, () {
        if (_pendingVolumePct != null) _flushPendingVolume();
      });
    }
  }

  void _flushPendingVolume() {
    final pct = _pendingVolumePct;
    _pendingVolumePct = null;
    if (pct == null || !state.isConnected) return;
    sendRaw('SET:VOLUME:$pct');
  }

  void commitVolume(double val) {
    _volumeThrottle?.cancel();
    _pendingVolumePct = null;
    _draggingVolume = false;
    final clamped = val.clamp(0.0, 1.0);
    _volumeHoldUntil = ref.read(clockProvider).now().add(_telemetryHoldDuration);
    state = state.copyWith(volume: clamped);
    if (!state.isConnected) return;
    unawaited(
      ref.read(networkServiceProvider.notifier).sendQuery('SET:VOLUME:${(clamped * 100).round()}'),
    );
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

  void setBrightness(double val) {
    final clamped = val.clamp(0.0, 1.0);
    _draggingBrightness = true;
    state = state.copyWith(brightness: clamped);
    if (!state.isConnected || !state.brightnessSupported) return;
    _pendingBrightnessPct = (clamped * 100).round();
    if (_brightnessThrottle == null || !_brightnessThrottle!.isActive) {
      _flushPendingBrightness();
      _brightnessThrottle = Timer(_throttleInterval, () {
        if (_pendingBrightnessPct != null) _flushPendingBrightness();
      });
    }
  }

  void _flushPendingBrightness() {
    final pct = _pendingBrightnessPct;
    _pendingBrightnessPct = null;
    if (pct == null || !state.isConnected || !state.brightnessSupported) return;
    sendRaw('SET:BRIGHTNESS:$pct');
  }

  void commitBrightness(double val) {
    _brightnessThrottle?.cancel();
    _pendingBrightnessPct = null;
    _draggingBrightness = false;
    final clamped = val.clamp(0.0, 1.0);
    _brightnessHoldUntil = ref.read(clockProvider).now().add(_telemetryHoldDuration);
    state = state.copyWith(brightness: clamped);
    if (!state.isConnected || !state.brightnessSupported) return;
    unawaited(
      ref
          .read(networkServiceProvider.notifier)
          .sendQuery('SET:BRIGHTNESS:${(clamped * 100).round()}')
          .then((rsp) {
        if (ref.mounted && rsp != null && rsp.contains('BRIGHTNESS_UNSUPPORTED')) {
          _brightnessHoldUntil = null;
          state = state.copyWith(brightnessSupported: false);
        }
      }),
    );
  }

  void turnOffDisplay() {
    if (!state.isConnected) return;
    _sendCmd('TurnOffDisplay');
  }

  /// M39: keeps the previous display selection until the PC acknowledges SET:DISPLAY.
  Future<String?> selectDisplay(String displayId) async {
    if (!state.isConnected) return 'Connect to PC before selecting display.';
    final rsp = await ref.read(networkServiceProvider.notifier).sendQuery('SET:DISPLAY:$displayId');
    final err = _formatCommandError(rsp);
    if (err == null && ref.mounted) {
      state = state.copyWith(selectedDisplay: displayId);
    }
    return err;
  }

  Future<void> refreshDisplays() async {
    try {
      final raw = await ref.read(networkServiceProvider.notifier).sendQuery('GET:DISPLAYS');
      if (!ref.mounted) return;
      if (raw == null || raw.isEmpty || raw.startsWith('ERROR:') || raw.startsWith('BLOCKED:')) {
        state = state.copyWith(
          displaysError: _formatCommandError(raw) ?? 'Could not load displays.',
        );
        return;
      }
      final decoded = jsonDecode(raw) as List<dynamic>;
      final displays = decoded
          .whereType<Map<String, dynamic>>()
          .map(DisplayInfo.fromJson)
          .toList(growable: false);
      if (displays.isNotEmpty) {
        final hasCurrent = displays.any((d) => d.id == state.selectedDisplay);
        final primary = displays.where((d) => d.isPrimary).firstOrNull ?? displays.first;
        state = state.copyWith(
          availableDisplays: displays,
          selectedDisplay: hasCurrent ? state.selectedDisplay : primary.id,
          clearDisplaysError: true,
        );
      } else {
        state = state.copyWith(clearDisplaysError: true);
      }
    } catch (e) {
      if (ref.mounted) {
        state = state.copyWith(displaysError: 'Failed to parse display list: $e');
      }
    }
  }

  /// M41: returns structured error text on unsupported/denied/timeout instead of silent sendRaw.
  Future<String?> toggleBluetooth() async {
    if (!state.isConnected) return 'Connect to PC before toggling Bluetooth.';
    final rsp = await ref.read(networkServiceProvider.notifier).sendQuery('CMD:ToggleBluetooth');
    return _formatCommandError(rsp);
  }

  Future<String?> toggleWifi() async {
    if (!state.isConnected) return 'Connect to PC before toggling Wi-Fi.';
    final rsp = await ref.read(networkServiceProvider.notifier).sendQuery('CMD:ToggleWifi');
    return _formatCommandError(rsp);
  }

  Future<String?> toggleNightLight() async {
    if (!state.isConnected) return 'Connect to PC before toggling Night Light.';
    final prev = state.nightLight;
    _nightLightHoldUntil = ref.read(clockProvider).now().add(_telemetryHoldDuration);
    state = state.copyWith(nightLight: !prev);
    final rsp = await ref.read(networkServiceProvider.notifier).sendQuery('CMD:ToggleNightLight');
    final err = _formatCommandError(rsp);
    if (err != null && ref.mounted) {
      _nightLightHoldUntil = null;
      state = state.copyWith(nightLight: prev);
    }
    return err;
  }

  Future<String?> setPowerMode(String mode) async {
    if (!state.isConnected) return 'Connect to PC before changing power mode.';
    final prev = state.powerMode;
    state = state.copyWith(powerMode: mode);
    final rsp = await ref.read(networkServiceProvider.notifier).sendQuery('CMD:SetPowerMode|$mode');
    final err = _formatCommandError(rsp);
    if (err != null && ref.mounted) {
      state = state.copyWith(powerMode: prev);
    }
    return err;
  }

  Future<void> refreshRunningApps() async {
    state = state.copyWith(isLoadingApps: true, clearAppsError: true);
    try {
      final raw = await ref.read(networkServiceProvider.notifier).sendQuery('GET:APPS');
      if (!ref.mounted) return;
      if (raw != null && raw.isNotEmpty && !raw.startsWith('ERROR:') && !raw.startsWith('BLOCKED:')) {
        final decoded = jsonDecode(raw) as List<dynamic>;
        final apps = decoded
            .whereType<Map<String, dynamic>>()
            .map(RemoteAppInfo.fromJson)
            .toList(growable: false);
        state = state.copyWith(runningApps: apps, isLoadingApps: false, clearAppsError: true);
        return;
      }
      state = state.copyWith(
        runningApps: const [],
        isLoadingApps: false,
        appsError: _formatCommandError(raw) ?? 'Could not load running apps.',
      );
    } catch (e) {
      if (ref.mounted) {
        state = state.copyWith(
          runningApps: const [],
          isLoadingApps: false,
          appsError: 'Failed to load running apps: $e',
        );
      }
    }
  }

  Future<void> refreshRunningProcesses() async {
    state = state.copyWith(isLoadingProcesses: true, clearProcessesError: true);
    try {
      final raw = await ref.read(networkServiceProvider.notifier).sendQuery('GET:PROCESSES');
      if (!ref.mounted) return;
      if (raw != null && raw.isNotEmpty && !raw.startsWith('ERROR:') && !raw.startsWith('BLOCKED:')) {
        final decoded = jsonDecode(raw) as List<dynamic>;
        final procs = decoded
            .whereType<Map<String, dynamic>>()
            .map(RemoteAppInfo.fromJson)
            .toList(growable: false);
        state = state.copyWith(
          runningProcesses: procs,
          isLoadingProcesses: false,
          clearProcessesError: true,
        );
        return;
      }
      state = state.copyWith(
        runningProcesses: const [],
        isLoadingProcesses: false,
        processesError: _formatCommandError(raw) ?? 'Could not load running processes.',
      );
    } catch (e) {
      if (ref.mounted) {
        state = state.copyWith(
          runningProcesses: const [],
          isLoadingProcesses: false,
          processesError: 'Failed to load running processes: $e',
        );
      }
    }
  }

  Future<String?> focusApp(int pid) => _runAppAction('APP:FOCUS:$pid');
  Future<String?> minimizeApp(int pid) => _runAppAction('APP:MINIMIZE:$pid');
  Future<String?> maximizeApp(int pid) => _runAppAction('APP:MAXIMIZE:$pid');

  Future<String?> closeApp(int pid, {bool isProcessView = false}) async {
    final err = await _runAppAction('APP:CLOSE:$pid');
    if (err == null) {
      if (isProcessView) {
        unawaited(refreshRunningProcesses());
      } else {
        unawaited(refreshRunningApps());
      }
    }
    return err;
  }

  Future<String?> killApp(int pid, {bool isProcessView = false}) async {
    final err = await _runAppAction('APP:KILL:$pid');
    if (err == null) {
      if (isProcessView) {
        unawaited(refreshRunningProcesses());
      } else {
        unawaited(refreshRunningApps());
      }
    }
    return err;
  }

  Future<String?> launchApp(String key) => _runAppAction('APP:LAUNCH:$key');

  Future<String?> _runAppAction(String query) async {
    if (!ref.read(networkServiceProvider).isConnected) {
      return 'Connect to PC first.';
    }
    final rsp = await ref.read(networkServiceProvider.notifier).sendQuery(query);
    if (rsp == null) return 'No response from PC.';
    if (rsp == 'OK') return null;
    if (rsp == 'BLOCKED:SAFE_MODE') return 'Blocked by PC Safe Mode.';
    if (rsp.startsWith('BLOCKED:')) return 'Blocked by PC policy ($rsp).';
    if (rsp.startsWith('ERROR:')) return 'PC action failed (${rsp.substring(6)}).';
    return rsp;
  }

  /// M36: preserves null (timeout/disconnect) distinct from empty string (empty clipboard).
  Future<String?> getClipboard() async {
    return await ref.read(networkServiceProvider.notifier).sendQuery('GET:CLIPBOARD');
  }

  Future<String?> sendClipboardToPc(String text) async {
    return await ref.read(networkServiceProvider.notifier).sendQuery('SET:CLIPBOARD:$text');
  }

  Future<String?> pasteOnPc() async {
    final rsp = await ref.read(networkServiceProvider.notifier).sendQuery('CMD:Paste');
    return _formatCommandError(rsp);
  }

  Future<String> getSysInfo() async {
    return await ref.read(networkServiceProvider.notifier).sendQuery('GET:SYSINFO') ?? '';
  }

  void addCustomMacro(CustomMacro macro) {
    final updated = [...state.customMacros, macro];
    state = state.copyWith(customMacros: updated);
    unawaited(ref.read(sharedPreferencesProvider).setString(_macrosPrefKey, CustomMacro.encodeList(updated)));
  }

  void deleteCustomMacro(String id) {
    final updated = state.customMacros.where((m) => m.id != id).toList(growable: false);
    state = state.copyWith(customMacros: updated);
    unawaited(ref.read(sharedPreferencesProvider).setString(_macrosPrefKey, CustomMacro.encodeList(updated)));
  }

  Future<String?> runCustomMacro(CustomMacro macro) async {
    if (!ref.read(networkServiceProvider).isConnected) {
      return 'Connect to PC first.';
    }
    // M42: validate every step before executing any step.
    final badStep = CustomMacro.validateAllSteps(macro.steps);
    if (badStep != null) {
      return 'Step ${badStep.index + 1} invalid (${badStep.step}): ${badStep.error}';
    }
    for (var i = 0; i < macro.steps.length; i++) {
      final step = macro.steps[i];
      final rsp = await ref.read(networkServiceProvider.notifier).sendQuery(step);
      if (rsp == null) return 'No response at step ${i + 1} during "${macro.label}".';
      if (rsp == 'BLOCKED:SAFE_MODE') return 'Blocked by PC Safe Mode at step ${i + 1}.';
      if (rsp == 'BLOCKED:PERMISSION_DENIED') {
        return 'Blocked by PC device permissions at step ${i + 1}.';
      }
      if (rsp == 'UNKNOWN' ||
          rsp == 'UNKNOWN_CMD' ||
          rsp.startsWith('BLOCKED:') ||
          rsp.startsWith('ERROR:')) {
        return 'Step ${i + 1} failed ($rsp).';
      }
    }
    return null;
  }

  void sendRaw(String raw) => ref.read(networkServiceProvider.notifier).sendRaw(raw);
  void _sendCmd(String pcCommand) => sendRaw('CMD:$pcCommand');
}

final controlsViewModelProvider =
    NotifierProvider<ControlsViewModel, ControlsState>(ControlsViewModel.new);
