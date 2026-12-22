import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../data/repositories/phone_file_repository.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/services/network_service.dart';

@immutable
class SettingsState {
  final String deviceName;
  final String pairingPin;
  final bool autoConnect;
  final bool autoReconnect;
  final bool requireAuth;
  final bool confirmDangerousActions;
  final bool biometricEnabled;
  final double pointerSpeed;
  final bool naturalScrolling;
  final bool hapticFeedback;
  final bool confirmLargeFiles;
  final bool autoResumeTransfers;
  final bool autoReceivePcFiles;
  final ThemeMode themeMode;
  final bool reduceMotion;
  final bool developerMode;
  final bool connectionAlerts;
  final bool commandFeedback;

  const SettingsState({
    required this.deviceName,
    required this.pairingPin,
    required this.autoConnect,
    required this.autoReconnect,
    required this.requireAuth,
    required this.confirmDangerousActions,
    required this.biometricEnabled,
    required this.pointerSpeed,
    required this.naturalScrolling,
    required this.hapticFeedback,
    required this.confirmLargeFiles,
    required this.autoResumeTransfers,
    this.autoReceivePcFiles = true,
    required this.themeMode,
    required this.reduceMotion,
    required this.developerMode,
    required this.connectionAlerts,
    required this.commandFeedback,
  });

  SettingsState copyWith({
    String? deviceName,
    String? pairingPin,
    bool? autoConnect,
    bool? autoReconnect,
    bool? requireAuth,
    bool? confirmDangerousActions,
    bool? biometricEnabled,
    double? pointerSpeed,
    bool? naturalScrolling,
    bool? hapticFeedback,
    bool? confirmLargeFiles,
    bool? autoResumeTransfers,
    bool? autoReceivePcFiles,
    ThemeMode? themeMode,
    bool? reduceMotion,
    bool? developerMode,
    bool? connectionAlerts,
    bool? commandFeedback,
  }) {
    return SettingsState(
      deviceName: deviceName ?? this.deviceName,
      pairingPin: pairingPin ?? this.pairingPin,
      autoConnect: autoConnect ?? this.autoConnect,
      autoReconnect: autoReconnect ?? this.autoReconnect,
      requireAuth: requireAuth ?? this.requireAuth,
      confirmDangerousActions: confirmDangerousActions ?? this.confirmDangerousActions,
      biometricEnabled: biometricEnabled ?? this.biometricEnabled,
      pointerSpeed: pointerSpeed ?? this.pointerSpeed,
      naturalScrolling: naturalScrolling ?? this.naturalScrolling,
      hapticFeedback: hapticFeedback ?? this.hapticFeedback,
      confirmLargeFiles: confirmLargeFiles ?? this.confirmLargeFiles,
      autoResumeTransfers: autoResumeTransfers ?? this.autoResumeTransfers,
      autoReceivePcFiles: autoReceivePcFiles ?? this.autoReceivePcFiles,
      themeMode: themeMode ?? this.themeMode,
      reduceMotion: reduceMotion ?? this.reduceMotion,
      developerMode: developerMode ?? this.developerMode,
      connectionAlerts: connectionAlerts ?? this.connectionAlerts,
      commandFeedback: commandFeedback ?? this.commandFeedback,
    );
  }
}

class SettingsViewModel extends Notifier<SettingsState> {
  @override
  SettingsState build() {
    final prefs = ref.read(sharedPreferencesProvider);
    final savedTheme = prefs.getString('set_themeMode');
    final initialTheme = switch (savedTheme) {
      'light' => ThemeMode.light,
      'system' => ThemeMode.system,
      _ => ThemeMode.dark,
    };

    unawaited(_loadSecurePin());

    final savedName = prefs.getString('set_deviceName');
    return SettingsState(
      deviceName: (savedName != null && savedName.trim().isNotEmpty)
          ? savedName.trim()
          : PhoneFileRepository.resolveDefaultDeviceHostname(),
      pairingPin: '',
      autoConnect: prefs.getBool('set_autoConnect') ?? true,
      autoReconnect: prefs.getBool('set_autoReconnect') ?? true,
      requireAuth: prefs.getBool('set_requireAuth') ?? true,
      confirmDangerousActions: prefs.getBool('set_confirmDangerous') ?? true,
      biometricEnabled: prefs.getBool('set_biometric') ?? false,
      pointerSpeed: prefs.getDouble('set_pointerSpeed') ?? 0.5,
      naturalScrolling: prefs.getBool('set_naturalScroll') ?? true,
      hapticFeedback: prefs.getBool('set_haptics') ?? true,
      confirmLargeFiles: prefs.getBool('set_confirmLargeFiles') ?? true,
      autoResumeTransfers: prefs.getBool('set_autoResumeTransfers') ?? true,
      autoReceivePcFiles: prefs.getBool('set_autoReceivePcFiles') ?? true,
      themeMode: initialTheme,
      reduceMotion: prefs.getBool('set_reduceMotion') ?? false,
      developerMode: prefs.getBool('set_developerMode') ?? false,
      connectionAlerts: prefs.getBool('set_connectionAlerts') ?? true,
      commandFeedback: prefs.getBool('set_commandFeedback') ?? true,
    );
  }

  Future<void> _loadSecurePin() async {
    final creds = await ref.read(credentialStoreProvider).readCredentials();
    if (!ref.mounted) return;
    if (creds.pairingPin != null && creds.pairingPin!.isNotEmpty) {
      state = state.copyWith(pairingPin: creds.pairingPin);
    }
  }

  void _saveBool(String key, bool val) {
    unawaited(ref.read(sharedPreferencesProvider).setBool(key, val));
  }

  void toggleAutoConnect(bool val) {
    state = state.copyWith(autoConnect: val);
    _saveBool('set_autoConnect', val);
    ref.read(networkServiceProvider.notifier).setConnectionPreferences(autoConnect: val);
  }

  void toggleAutoReconnect(bool val) {
    state = state.copyWith(autoReconnect: val);
    _saveBool('set_autoReconnect', val);
    ref.read(networkServiceProvider.notifier).setConnectionPreferences(autoReconnect: val);
  }

  void toggleRequireAuth(bool val) {
    state = state.copyWith(requireAuth: val);
    _saveBool('set_requireAuth', val);
  }

  void toggleConfirmDangerous(bool val) {
    state = state.copyWith(confirmDangerousActions: val);
    _saveBool('set_confirmDangerous', val);
  }

  void toggleBiometric(bool val) {
    state = state.copyWith(biometricEnabled: val);
    _saveBool('set_biometric', val);
  }

  Future<void> setPairingPin(String pin, NetworkService networkService) async {
    state = state.copyWith(pairingPin: pin);
    await networkService.savePairingPin(pin);
  }

  void setPointerSpeed(double val) {
    state = state.copyWith(pointerSpeed: val);
    unawaited(ref.read(sharedPreferencesProvider).setDouble('set_pointerSpeed', val));
  }

  void toggleNaturalScrolling(bool val) {
    state = state.copyWith(naturalScrolling: val);
    _saveBool('set_naturalScroll', val);
  }

  void toggleHaptics(bool val) {
    state = state.copyWith(hapticFeedback: val);
    _saveBool('set_haptics', val);
  }

  void toggleConfirmLargeFiles(bool val) {
    state = state.copyWith(confirmLargeFiles: val);
    _saveBool('set_confirmLargeFiles', val);
  }

  void toggleAutoResumeTransfers(bool val) {
    state = state.copyWith(autoResumeTransfers: val);
    _saveBool('set_autoResumeTransfers', val);
  }

  void toggleAutoReceivePcFiles(bool val) {
    state = state.copyWith(autoReceivePcFiles: val);
    _saveBool('set_autoReceivePcFiles', val);
  }

  void setThemeMode(ThemeMode mode) {
    state = state.copyWith(themeMode: mode);
    unawaited(ref.read(sharedPreferencesProvider).setString('set_themeMode', mode.name));
  }

  void toggleReduceMotion(bool val) {
    state = state.copyWith(reduceMotion: val);
    _saveBool('set_reduceMotion', val);
  }

  void setDeviceName(String name) {
    final cleaned = name.trim();
    final effective = cleaned.isEmpty ? PhoneFileRepository.resolveDefaultDeviceHostname() : cleaned;
    state = state.copyWith(deviceName: effective);
    unawaited(ref.read(sharedPreferencesProvider).setString('set_deviceName', effective));
    ref.read(networkServiceProvider.notifier).setDeviceName(effective);
  }

  void toggleDeveloperMode(bool val) {
    state = state.copyWith(developerMode: val);
    _saveBool('set_developerMode', val);
    ref.read(networkServiceProvider.notifier).setDeveloperMode(val);
  }

  void toggleConnectionAlerts(bool val) {
    state = state.copyWith(connectionAlerts: val);
    _saveBool('set_connectionAlerts', val);
  }

  void toggleCommandFeedback(bool val) {
    state = state.copyWith(commandFeedback: val);
    _saveBool('set_commandFeedback', val);
  }

  void resetDefaults() {
    state = SettingsState(
      deviceName: PhoneFileRepository.resolveDefaultDeviceHostname(),
      pairingPin: '',
      autoConnect: true,
      autoReconnect: true,
      requireAuth: true,
      confirmDangerousActions: true,
      biometricEnabled: false,
      pointerSpeed: 0.5,
      naturalScrolling: true,
      hapticFeedback: true,
      confirmLargeFiles: true,
      autoResumeTransfers: true,
      autoReceivePcFiles: true,
      themeMode: ThemeMode.dark,
      reduceMotion: false,
      developerMode: false,
      connectionAlerts: true,
      commandFeedback: true,
    );
  }
}

final settingsViewModelProvider =
    NotifierProvider<SettingsViewModel, SettingsState>(SettingsViewModel.new);
