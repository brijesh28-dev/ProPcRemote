import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:remote_app/core/providers/app_providers.dart';
import 'package:remote_app/core/security/biometric_auth_service.dart';
import 'package:remote_app/core/security/credential_store.dart';
import 'package:remote_app/core/services/network_service.dart';
import 'package:remote_app/core/theme/app_theme.dart';
import 'package:remote_app/presentation/common/screenshot_dialog.dart';
import 'package:remote_app/core/models/custom_macro.dart';
import 'package:remote_app/presentation/controls/controls_viewmodel.dart';
import 'package:remote_app/presentation/controls/components/hub_components.dart';
import 'package:remote_app/presentation/dashboard/components/quick_actions_section.dart';
import 'package:remote_app/presentation/dashboard/dashboard_viewmodel.dart';

class _FakeNetGroup567 extends NetworkService {
  final List<String> sentPayloads = [];
  NetworkState initial = const NetworkState(isConnected: true, connectedHost: 'Dev-PC');
  String nextQueryReply = 'OK';

  @override
  NetworkState build() => initial;

  @override
  void sendRaw(String raw) {
    sentPayloads.add(raw);
  }

  @override
  Future<String?> sendQuery(String query, {Duration timeout = const Duration(seconds: 8)}) async {
    sentPayloads.add('QUERY:$query');
    return nextQueryReply;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('ControlsViewModel does not optimistically mutate media/nightLight/powerMode while disconnected', () async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetGroup567()..initial = const NetworkState(isConnected: false);

    final container = ProviderContainer.test(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        networkServiceProvider.overrideWith(() => fakeNet),
      ],
    );

    final vm = container.read(controlsViewModelProvider.notifier);
    vm.togglePlayPause();
    vm.toggleMute();
    vm.toggleNightLight();
    vm.setPowerMode('Performance');

    final state = container.read(controlsViewModelProvider);
    expect(state.isPlaying, isFalse);
    expect(state.isMuted, isFalse);
    expect(state.nightLight, isFalse);
    expect(state.powerMode, 'Balanced');
    expect(fakeNet.sentPayloads, isEmpty);
  });

  testWidgets('confirmAndExecuteCommand blocks offline dispatch, enforces biometrics without confirm dialog, and surfaces BLOCKED:SAFE_MODE', (tester) async {
    SharedPreferences.setMockInitialValues({
      'set_confirmDangerous': false,
      'set_biometric': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetGroup567()
      ..initial = const NetworkState(isConnected: false)
      ..nextQueryReply = 'BLOCKED:SAFE_MODE';
    final fakeBio = FakeBiometricAuthPort(supported: true, nextResult: false);

    late WidgetRef capturedRef;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
          biometricAuthProvider.overrideWithValue(fakeBio),
          networkServiceProvider.overrideWith(() => fakeNet),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                capturedRef = ref;
                return const SizedBox.shrink(key: ValueKey('host'));
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    const shutdownCmd = ControlCommand(
      id: 'cmd_shutdown',
      name: 'Shutdown',
      icon: Icons.power_settings_new,
      categoryId: 'system',
      isDangerous: true,
    );

    // 1. Offline: must NOT record success or send command
    await confirmAndExecuteCommand(
      tester.element(find.byKey(const ValueKey('host'))),
      capturedRef,
      shutdownCmd,
    );
    await tester.pumpAndSettle();
    expect(capturedRef.read(controlsViewModelProvider).recentCommands, isEmpty);

    // 2. Online, biometric fails even with confirmDangerous=false: must NOT send
    fakeNet.emitStateForTest(const NetworkState(isConnected: true, connectedHost: 'Dev-PC'));
    await tester.pump();
    final hostContext = tester.element(find.byKey(const ValueKey('host')));
    ScaffoldMessenger.of(hostContext).clearSnackBars();
    await confirmAndExecuteCommand(hostContext, capturedRef, shutdownCmd);
    await tester.pumpAndSettle();
    expect(fakeNet.sentPayloads.any((p) => p.contains('Shutdown')), isFalse);

    // 3. Online, biometric passes -> sends QUERY:CMD:Shutdown and surfaces BLOCKED:SAFE_MODE
    fakeBio.nextResult = true;
    ScaffoldMessenger.of(hostContext).clearSnackBars();
    await confirmAndExecuteCommand(hostContext, capturedRef, shutdownCmd);
    await tester.pumpAndSettle();
    expect(fakeNet.sentPayloads, contains('QUERY:CMD:Shutdown'));
    expect(capturedRef.read(controlsViewModelProvider).recentCommands.first.success, isFalse);
    expect(find.textContaining('Safe Mode'), findsOneWidget);
  });

  testWidgets('showPcScreenshotDialog handles BLOCKED:SAFE_MODE safely without crashing base64Decode', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetGroup567()..nextQueryReply = 'BLOCKED:SAFE_MODE';

    late WidgetRef capturedRef;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
          networkServiceProvider.overrideWith(() => fakeNet),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                capturedRef = ref;
                return ElevatedButton(
                  onPressed: () => showPcScreenshotDialog(context, ref),
                  child: const Text('Shot'),
                );
              },
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Shot'));
    await tester.pumpAndSettle();
    expect(find.textContaining('blocked'), findsOneWidget);
    expect(capturedRef, isNotNull);
  });

  testWidgets('QuickActionsSection enforces biometrics on Sleep even when confirmDangerousActions is false', (tester) async {
    SharedPreferences.setMockInitialValues({
      'set_confirmDangerous': false,
      'set_biometric': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetGroup567();
    final fakeBio = FakeBiometricAuthPort(supported: true, nextResult: false);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
          biometricAuthProvider.overrideWithValue(fakeBio),
          networkServiceProvider.overrideWith(() => fakeNet),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const Scaffold(body: QuickActionsSection()),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('Sleep'));
    await tester.pumpAndSettle();
    expect(fakeNet.sentPayloads, isEmpty);

    fakeBio.nextResult = true;
    await tester.tap(find.text('Sleep'));
    await tester.pumpAndSettle();
    expect(fakeNet.sentPayloads, contains('QUERY:CMD:Sleep'));
  });

  test('ControlsViewModel.runCustomMacro fails on UNKNOWN and UNKNOWN_CMD responses', () async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetGroup567()..nextQueryReply = 'UNKNOWN_CMD';

    final container = ProviderContainer.test(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        networkServiceProvider.overrideWith(() => fakeNet),
      ],
    );

    final vm = container.read(controlsViewModelProvider.notifier);
    const badMacro = CustomMacro(
      id: 'bad',
      label: 'Bad Macro',
      steps: ['CMD:DoesNotExist'],
    );
    final preErr = await vm.runCustomMacro(badMacro);
    expect(preErr, contains('Step 1 invalid'));
    expect(fakeNet.sentPayloads, isNot(contains('QUERY:CMD:DoesNotExist')));

    const serverRejectedMacro = CustomMacro(
      id: 'bad2',
      label: 'Older Host Macro',
      steps: ['CMD:ToggleNightLight'],
    );
    final err = await vm.runCustomMacro(serverRejectedMacro);
    expect(err, contains('UNKNOWN_CMD'));
  });

  test('DashboardViewModel sends live throttled volume updates and holds off stale telemetry snap-back', () async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetGroup567()
      ..initial = const NetworkState(
        isConnected: true,
        connectedHost: 'Dev-PC',
        telemetry: TelemetryData(
          cpuPercent: 10,
          ramPercent: 40,
          ramUsedGb: 6,
          ramTotalGb: 16,
          hostname: 'Dev-PC',
          volumePercent: 30,
          brightness: -1,
        ),
      );

    final container = ProviderContainer.test(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        networkServiceProvider.overrideWith(() => fakeNet),
      ],
    );

    final vm = container.read(dashboardViewModelProvider.notifier);
    expect(container.read(dashboardViewModelProvider).brightnessSupported, isFalse);

    vm.beginVolumeDrag();
    vm.setVolume(0.8);
    expect(fakeNet.sentPayloads, contains('SET:VOLUME:80'));

    // Stale telemetry tick arrives while dragging — must NOT snap slider back to 30%.
    fakeNet.emitStateForTest(
      const NetworkState(
        isConnected: true,
        connectedHost: 'Dev-PC',
        telemetry: TelemetryData(
          cpuPercent: 12,
          ramPercent: 40,
          ramUsedGb: 6,
          ramTotalGb: 16,
          hostname: 'Dev-PC',
          volumePercent: 30,
          brightness: -1,
        ),
      ),
    );
    expect(container.read(dashboardViewModelProvider).volume, closeTo(0.8, 0.001));

    vm.commitVolume(0.85);
    expect(fakeNet.sentPayloads, contains('QUERY:SET:VOLUME:85'));
  });
}

extension on _FakeNetGroup567 {
  void emitStateForTest(NetworkState next) => state = next;
}
