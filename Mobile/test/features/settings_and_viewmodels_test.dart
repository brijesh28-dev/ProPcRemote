import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:remote_app/core/providers/app_providers.dart';
import 'package:remote_app/core/security/biometric_auth_service.dart';
import 'package:remote_app/core/security/credential_store.dart';
import 'package:remote_app/core/services/network_service.dart';
import 'package:remote_app/presentation/controls/controls_viewmodel.dart';
import 'package:remote_app/presentation/dashboard/dashboard_viewmodel.dart';
import 'package:remote_app/presentation/files/files_viewmodel.dart';
import 'package:remote_app/presentation/settings/settings_viewmodel.dart';
import 'package:remote_app/presentation/touchpad/touchpad_viewmodel.dart';

class _FakeNetworkService extends NetworkService {
  final List<String> sentPayloads = [];
  NetworkState initial = const NetworkState();
  Future<String?> Function(String query)? onSendQuery;

  @override
  NetworkState build() => initial;

  void emitState(NetworkState next) {
    state = next;
  }

  @override
  void sendRaw(String raw) {
    sentPayloads.add(raw);
  }

  @override
  Future<String?> sendQuery(String query, {Duration timeout = const Duration(seconds: 8)}) async {
    sentPayloads.add('QUERY:$query');
    if (onSendQuery != null) return onSendQuery!(query);
    return null;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('SettingsViewModel persists themeMode, biometricEnabled, reduceMotion, and pointerSpeed', () async {
    final prefs = await SharedPreferences.getInstance();
    final fakeBio = FakeBiometricAuthPort(supported: true, nextResult: true);
    final fakeNet = _FakeNetworkService();

    final container = ProviderContainer.test(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        biometricAuthProvider.overrideWithValue(fakeBio),
        networkServiceProvider.overrideWith(() => fakeNet),
      ],
    );

    final vm = container.read(settingsViewModelProvider.notifier);
    await Future<void>.delayed(Duration.zero);

    vm.setThemeMode(ThemeMode.light);
    vm.toggleReduceMotion(true);
    vm.toggleBiometric(true);
    vm.setPointerSpeed(0.85);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final state = container.read(settingsViewModelProvider);
    expect(state.themeMode, ThemeMode.light);
    expect(state.reduceMotion, isTrue);
    expect(state.biometricEnabled, isTrue);
    expect(state.pointerSpeed, closeTo(0.85, 1e-6));

    // Re-create container reading same prefs to verify persistence
    final container2 = ProviderContainer.test(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        biometricAuthProvider.overrideWithValue(fakeBio),
        networkServiceProvider.overrideWith(() => fakeNet),
      ],
    );
    container2.read(settingsViewModelProvider);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final reloaded = container2.read(settingsViewModelProvider);
    expect(reloaded.themeMode, ThemeMode.light);
    expect(reloaded.reduceMotion, isTrue);
    expect(reloaded.biometricEnabled, isTrue);
    expect(reloaded.pointerSpeed, closeTo(0.85, 1e-6));
  });

  test('ControlsViewModel and DashboardViewModel sync connection and telemetry live', () async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetworkService();
    final container = ProviderContainer.test(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        networkServiceProvider.overrideWith(() => fakeNet),
      ],
    );

    final dashBefore = container.read(dashboardViewModelProvider);
    final ctrlBefore = container.read(controlsViewModelProvider);
    expect(dashBefore.isConnected, isFalse);
    expect(ctrlBefore.isConnected, isFalse);

    fakeNet.emitState(
      const NetworkState(
        isConnected: true,
        connectedHost: 'WORKSTATION',
        connectedIp: '192.168.1.25',
        latencyMs: 6,
        telemetry: TelemetryData(
          hostname: 'WORKSTATION',
          cpuPercent: 35,
          ramPercent: 52,
          volumePercent: 72,
          isMuted: true,
          brightness: 60,
          nightLight: true,
          safeMode: true,
        ),
      ),
    );

    final dashAfter = container.read(dashboardViewModelProvider);
    final ctrlAfter = container.read(controlsViewModelProvider);
    expect(dashAfter.isConnected, isTrue);
    expect(dashAfter.volume, closeTo(0.72, 1e-6));
    expect(dashAfter.isMuted, isTrue);
    expect(ctrlAfter.isConnected, isTrue);
    expect(ctrlAfter.pcName, 'WORKSTATION');
    expect(ctrlAfter.nightLight, isTrue);
    expect(ctrlAfter.safeMode, isTrue);

    container.read(dashboardViewModelProvider.notifier).commitVolume(0.45);
    container.read(dashboardViewModelProvider.notifier).commitBrightness(0.80);
    expect(fakeNet.sentPayloads, contains('SET:VOLUME:45'));
    expect(fakeNet.sentPayloads, contains('SET:BRIGHTNESS:80'));
  });

  test('TouchpadViewModel sends DragLock LDOWN/LUP and combines ModifierBar with keys', () async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetworkService();
    final container = ProviderContainer.test(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        networkServiceProvider.overrideWith(() => fakeNet),
      ],
    );

    final vm = container.read(touchpadViewModelProvider.notifier);
    vm.toggleDragLock();
    expect(fakeNet.sentPayloads, contains('MOUSE:LDOWN'));
    vm.toggleDragLock();
    expect(fakeNet.sentPayloads, contains('MOUSE:LUP'));

    vm.toggleCtrl();
    vm.toggleShift();
    vm.sendKeyCommand('ESCAPE');
    expect(fakeNet.sentPayloads, contains('KEY:CHORD:CTRL+SHIFT|ESCAPE'));
    // Non-sticky modifiers reset after chord
    final state = container.read(touchpadViewModelProvider);
    expect(state.ctrlPressed, isFalse);
    expect(state.shiftPressed, isFalse);
  });

  test('FilesViewModel filters currentFolderFiles by searchQuery cleanly', () async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetworkService();
    final container = ProviderContainer.test(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        networkServiceProvider.overrideWith(() => fakeNet),
      ],
    );

    final vm = container.read(filesViewModelProvider.notifier);
    vm.seedFilesForTest(const [
      MockFile(id: '1', name: 'Report.pdf', type: FileType.document, size: '1.2 MB', modified: '2026-12-11', path: r'C:\Report.pdf'),
      MockFile(id: '2', name: 'Vacation.png', type: FileType.image, size: '3.4 MB', modified: '2026-12-11', path: r'C:\Vacation.png'),
    ]);

    vm.updateSearch('rep');
    final filtered = container.read(filesViewModelProvider).filteredFiles;
    expect(filtered.length, 1);
    expect(filtered.first.name, 'Report.pdf');
  });

  test('FilesViewModel pipelines multi-chunk download, preserves ordered bytes, and tracks live + peak speed', () async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetworkService();

    // 2.5 MB deterministic payload (spans >2 1MB pipelined chunks)
    final sourceBytes = Uint8List.fromList(
      List<int>.generate(2560 * 1024, (i) => (i * 31 + 7) & 0xFF),
    );
    final tempDir = await Directory.systemTemp.createTemp('propc_dl_test_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    var maxConcurrent = 0;
    var currentConcurrent = 0;

    fakeNet.onSendQuery = (query) async {
      if (query.startsWith('FILE:GETCHUNK:')) {
        currentConcurrent++;
        if (currentConcurrent > maxConcurrent) maxConcurrent = currentConcurrent;
        final spec = query.substring('FILE:GETCHUNK:'.length).split('|');
        final off = int.parse(spec[1]);
        final len = int.parse(spec[2]);
        // Simulate out-of-order network completion (chunk 0 takes longer than chunk 1)
        await Future<void>.delayed(Duration(milliseconds: off == 0 ? 25 : 8));
        currentConcurrent--;
        final slice = sourceBytes.sublist(off, (off + len).clamp(0, sourceBytes.length));
        return base64Encode(slice);
      }
      return null;
    };

    final container = ProviderContainer.test(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        networkServiceProvider.overrideWith(() => fakeNet),
      ],
    );

    final vm = container.read(filesViewModelProvider.notifier);
    vm.setDownloadsDirOverrideForTest(tempDir);

    final savedPath = await vm.downloadPcFile(
      MockFile(
        id: r'C:\big.bin',
        name: 'big.bin',
        type: FileType.archive,
        size: '2.5 MB',
        sizeBytes: sourceBytes.length,
        modified: '2026-12-11',
        path: r'C:\big.bin',
      ),
    );

    expect(savedPath, isNotNull);
    final written = await File(savedPath!).readAsBytes();
    expect(written, orderedEquals(sourceBytes));
    expect(maxConcurrent, greaterThan(1));

    final state = container.read(filesViewModelProvider);
    expect(state.hasActiveTransfers, isFalse);
    expect(state.transfers.first.state, TransferState.completed);
    expect(state.transfers.first.peakBytesPerSec, greaterThan(0));
    expect(state.transfers.first.peakSpeed, contains('/s'));
  });
}
