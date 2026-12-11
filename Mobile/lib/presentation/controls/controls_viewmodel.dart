import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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

class MockCommand {
  final String id;
  final String name;
  final IconData icon;
  final String categoryId;
  final bool isFavorite;
  final bool isDangerous;

  const MockCommand({
    required this.id,
    required this.name,
    required this.icon,
    required this.categoryId,
    this.isFavorite = false,
    this.isDangerous = false,
  });

  MockCommand copyWith({bool? isFavorite}) {
    return MockCommand(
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
  final List<MockCommand> allCommands;
  final List<RecentCommand> recentCommands;

  // Audio/Media
  final bool isPlaying;
  final double volume;
  final bool isMuted;
  final String? songName;
  final String? artistName;

  // Display & Toggles
  final double brightness;
  final String selectedDisplay;
  final List<String> availableDisplays;
  final bool nightLight;
  final bool safeMode;
  final String powerMode;

  // Live PC Apps
  final List<RemoteAppInfo> runningApps;
  final bool isLoadingApps;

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
    required this.selectedDisplay,
    required this.availableDisplays,
    this.nightLight = false,
    this.safeMode = false,
    this.powerMode = 'Balanced',
    this.runningApps = const [],
    this.isLoadingApps = false,
  });

  List<MockCommand> get favoriteCommands =>
      allCommands.where((c) => c.isFavorite).toList(growable: false);

  ControlsState copyWith({
    String? pcName,
    bool? isConnected,
    String? searchQuery,
    List<ControlCategory>? categories,
    List<MockCommand>? allCommands,
    List<RecentCommand>? recentCommands,
    bool? isPlaying,
    double? volume,
    bool? isMuted,
    String? songName,
    String? artistName,
    double? brightness,
    String? selectedDisplay,
    List<String>? availableDisplays,
    bool? nightLight,
    bool? safeMode,
    String? powerMode,
    List<RemoteAppInfo>? runningApps,
    bool? isLoadingApps,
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
      songName: songName ?? this.songName,
      artistName: artistName ?? this.artistName,
      brightness: brightness ?? this.brightness,
      selectedDisplay: selectedDisplay ?? this.selectedDisplay,
      availableDisplays: availableDisplays ?? this.availableDisplays,
      nightLight: nightLight ?? this.nightLight,
      safeMode: safeMode ?? this.safeMode,
      powerMode: powerMode ?? this.powerMode,
      runningApps: runningApps ?? this.runningApps,
      isLoadingApps: isLoadingApps ?? this.isLoadingApps,
    );
  }
}

class ControlsViewModel extends Notifier<ControlsState> {
  static const _favoritesPrefKey = 'controls_favorite_ids';

  @override
  ControlsState build() {
    ref.listen(networkServiceProvider, (_, next) {
      _syncFromNetwork(next);
    });

    final prefs = ref.read(sharedPreferencesProvider);
    final savedFavs = prefs.getStringList(_favoritesPrefKey)?.toSet();

    const defaultCategories = [
      ControlCategory(id: 'system', name: 'SYSTEM & POWER', description: 'Power, lock and session controls', icon: Icons.power_settings_new),
      ControlCategory(id: 'audio', name: 'AUDIO & MEDIA', description: 'Master volume, mute and playback', icon: Icons.volume_up),
      ControlCategory(id: 'display', name: 'DISPLAY', description: 'Brightness, night light and screen', icon: Icons.monitor),
      ControlCategory(id: 'apps', name: 'APPLICATIONS', description: 'Launch, switch and close PC apps', icon: Icons.apps),
      ControlCategory(id: 'processes', name: 'PROCESSES', description: 'Monitor & terminate unresponsive tasks', icon: Icons.memory),
      ControlCategory(id: 'windows', name: 'WINDOWS', description: 'Window management and multitasking', icon: Icons.window),
      ControlCategory(id: 'input', name: 'INPUT', description: 'Clipboard shortcuts and quick keys', icon: Icons.keyboard),
      ControlCategory(id: 'network', name: 'NETWORK & DEVICES', description: 'Wi-Fi, Bluetooth, DNS and toggles', icon: Icons.wifi),
      ControlCategory(id: 'capture', name: 'SCREEN & CLIPBOARD', description: 'Live screenshot preview and clipboard sync', icon: Icons.camera_alt),
      ControlCategory(id: 'storage', name: 'STORAGE & TOOLS', description: 'C: Drive, Recycle Bin, Terminal & PowerShell', icon: Icons.build),
    ];

    final rawCommands = [
      const MockCommand(id: 'cmd_lock', name: 'Lock PC', icon: Icons.lock, categoryId: 'system', isFavorite: true),
      const MockCommand(id: 'cmd_sleep', name: 'Sleep', icon: Icons.nightlight_round, categoryId: 'system', isDangerous: true),
      const MockCommand(id: 'cmd_restart', name: 'Restart', icon: Icons.restart_alt, categoryId: 'system', isDangerous: true),
      const MockCommand(id: 'cmd_shutdown', name: 'Shutdown', icon: Icons.power_settings_new, categoryId: 'system', isDangerous: true),

      const MockCommand(id: 'cmd_win_min_all', name: 'Minimize All', icon: Icons.minimize, categoryId: 'windows'),
      const MockCommand(id: 'cmd_win_close', name: 'Close Current', icon: Icons.close, categoryId: 'windows'),
      const MockCommand(id: 'cmd_win_task_view', name: 'Task View', icon: Icons.view_agenda, categoryId: 'windows'),

      const MockCommand(id: 'cmd_inp_copy', name: 'Copy (Ctrl+C)', icon: Icons.copy, categoryId: 'input'),
      const MockCommand(id: 'cmd_inp_paste', name: 'Paste (Ctrl+V)', icon: Icons.paste, categoryId: 'input'),
      const MockCommand(id: 'cmd_inp_esc', name: 'Escape', icon: Icons.keyboard_return, categoryId: 'input'),

      const MockCommand(id: 'cmd_volume_up', name: 'Volume Up', icon: Icons.volume_up, categoryId: 'audio', isFavorite: true),
      const MockCommand(id: 'cmd_volume_dn', name: 'Volume Down', icon: Icons.volume_down, categoryId: 'audio'),
      const MockCommand(id: 'cmd_mute', name: 'Mute', icon: Icons.volume_off, categoryId: 'audio'),
      const MockCommand(id: 'cmd_play', name: 'Play / Pause', icon: Icons.play_circle_outline, categoryId: 'audio'),
      const MockCommand(id: 'cmd_next', name: 'Next Track', icon: Icons.skip_next, categoryId: 'audio'),
      const MockCommand(id: 'cmd_prev', name: 'Prev Track', icon: Icons.skip_previous, categoryId: 'audio'),

      const MockCommand(id: 'cmd_disp_off', name: 'Turn Off Screen', icon: Icons.monitor, categoryId: 'display'),

      const MockCommand(id: 'cmd_proc_kill_not_resp', name: 'Kill Unresponsive', icon: Icons.gavel, categoryId: 'processes', isDangerous: true),
      const MockCommand(id: 'cmd_proc_taskmgr', name: 'Task Manager', icon: Icons.list_alt, categoryId: 'processes'),

      const MockCommand(id: 'cmd_net_flush_dns', name: 'Flush DNS', icon: Icons.cleaning_services, categoryId: 'network'),
      const MockCommand(id: 'cmd_net_wifi', name: 'Toggle Wi-Fi', icon: Icons.wifi, categoryId: 'network'),
      const MockCommand(id: 'cmd_dev_bt', name: 'Toggle Bluetooth', icon: Icons.bluetooth, categoryId: 'network'),

      const MockCommand(id: 'cmd_screenshot', name: 'Screenshot', icon: Icons.camera_alt, categoryId: 'capture', isFavorite: true),

      const MockCommand(id: 'cmd_store_c', name: 'Open C: Drive', icon: Icons.folder, categoryId: 'storage'),
      const MockCommand(id: 'cmd_store_recycle', name: 'Empty Recycle Bin', icon: Icons.delete_sweep, categoryId: 'storage', isDangerous: true),
      const MockCommand(id: 'cmd_adv_cmd', name: 'Command Prompt', icon: Icons.terminal, categoryId: 'storage', isDangerous: true),
      const MockCommand(id: 'cmd_adv_ps', name: 'PowerShell', icon: Icons.code, categoryId: 'storage', isDangerous: true),
    ].map((c) => savedFavs != null ? c.copyWith(isFavorite: savedFavs.contains(c.id)) : c).toList(growable: false);

    final net = ref.read(networkServiceProvider);
    final t = net.telemetry;
    return ControlsState(
      pcName: t?.hostname.isNotEmpty == true ? t!.hostname : (net.connectedHost ?? 'Windows PC'),
      isConnected: net.isConnected,
      searchQuery: '',
      categories: defaultCategories,
      allCommands: rawCommands,
      recentCommands: const [],
      isPlaying: false,
      volume: t != null && t.volumePercent >= 0 ? t.volumePercent / 100.0 : 0.5,
      isMuted: t?.isMuted ?? false,
      brightness: t != null && t.brightness >= 0 ? t.brightness / 100.0 : 0.75,
      selectedDisplay: 'Primary',
      availableDisplays: const ['Primary'],
      nightLight: t?.nightLight ?? false,
      safeMode: t?.safeMode ?? false,
    );
  }

  void _syncFromNetwork(NetworkState next) {
    final t = next.telemetry;
    state = state.copyWith(
      isConnected: next.isConnected,
      pcName: t?.hostname.isNotEmpty == true ? t!.hostname : (next.connectedHost ?? state.pcName),
      volume: t != null && t.volumePercent >= 0 ? t.volumePercent / 100.0 : state.volume,
      isMuted: t?.isMuted ?? state.isMuted,
      brightness: t != null && t.brightness >= 0 ? t.brightness / 100.0 : state.brightness,
      nightLight: t?.nightLight ?? state.nightLight,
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

  void executeCommand(MockCommand cmd) {
    final pcCmd = _cmdMap[cmd.id];
    if (pcCmd != null) {
      ref.read(networkServiceProvider.notifier).sendRaw('CMD:$pcCmd');
    }

    final now = ref.read(clockProvider).now();
    final timeStr =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final newRecent = RecentCommand(
      commandName: cmd.name,
      icon: cmd.icon,
      time: timeStr,
      success: pcCmd != null,
    );
    state = state.copyWith(
      recentCommands: [newRecent, ...state.recentCommands].take(10).toList(growable: false),
    );
  }

  void togglePlayPause() {
    state = state.copyWith(isPlaying: !state.isPlaying);
    _sendCmd('PlayPause');
  }

  void skipPrev() => _sendCmd('PrevTrack');
  void skipNext() => _sendCmd('NextTrack');

  void setVolume(double val) => state = state.copyWith(volume: val.clamp(0.0, 1.0));

  void commitVolume(double val) {
    final clamped = val.clamp(0.0, 1.0);
    state = state.copyWith(volume: clamped);
    sendRaw('SET:VOLUME:${(clamped * 100).round()}');
  }

  void toggleMute() {
    final nextMute = !state.isMuted;
    state = state.copyWith(isMuted: nextMute);
    sendRaw('SET:MUTE:${nextMute ? '1' : '0'}');
  }

  void setBrightness(double val) => state = state.copyWith(brightness: val.clamp(0.0, 1.0));

  void commitBrightness(double val) {
    final clamped = val.clamp(0.0, 1.0);
    state = state.copyWith(brightness: clamped);
    sendRaw('SET:BRIGHTNESS:${(clamped * 100).round()}');
  }

  void turnOffDisplay() => _sendCmd('TurnOffDisplay');

  void selectDisplay(String display) => state = state.copyWith(selectedDisplay: display);

  void toggleBluetooth() => _sendCmd('ToggleBluetooth');
  void toggleWifi() => _sendCmd('ToggleWifi');

  void toggleNightLight() {
    state = state.copyWith(nightLight: !state.nightLight);
    _sendCmd('ToggleNightLight');
  }

  void setPowerMode(String mode) {
    state = state.copyWith(powerMode: mode);
    sendRaw('CMD:SetPowerMode|$mode');
  }

  Future<String?> fetchScreenshotBase64() async {
    return await ref.read(networkServiceProvider.notifier).sendQuery('GET:SCREENSHOT');
  }

  Future<void> refreshRunningApps() async {
    state = state.copyWith(isLoadingApps: true);
    try {
      final raw = await ref.read(networkServiceProvider.notifier).sendQuery('GET:APPS');
      if (!ref.mounted) return;
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as List<dynamic>;
        final apps = decoded
            .whereType<Map<String, dynamic>>()
            .map(RemoteAppInfo.fromJson)
            .toList(growable: false);
        state = state.copyWith(runningApps: apps, isLoadingApps: false);
        return;
      }
    } catch (_) {}
    if (ref.mounted) {
      state = state.copyWith(isLoadingApps: false);
    }
  }

  void focusApp(int pid) => sendRaw('APP:FOCUS:$pid');
  void closeApp(int pid) => sendRaw('APP:CLOSE:$pid');
  void killApp(int pid) => sendRaw('APP:KILL:$pid');
  void launchApp(String key) => sendRaw('APP:LAUNCH:$key');

  Future<String> getClipboard() async {
    return await ref.read(networkServiceProvider.notifier).sendQuery('GET:CLIPBOARD') ?? '';
  }

  Future<String> getSysInfo() async {
    return await ref.read(networkServiceProvider.notifier).sendQuery('GET:SYSINFO') ?? '';
  }

  void sendRaw(String raw) => ref.read(networkServiceProvider.notifier).sendRaw(raw);
  void _sendCmd(String pcCommand) => sendRaw('CMD:$pcCommand');
}

final controlsViewModelProvider =
    NotifierProvider<ControlsViewModel, ControlsState>(ControlsViewModel.new);
