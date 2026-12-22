import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:remote_app/core/providers/app_providers.dart';
import 'package:remote_app/core/security/credential_store.dart';
import 'package:remote_app/core/services/network_service.dart';
import 'package:remote_app/core/theme/app_theme.dart';
import 'package:remote_app/presentation/touchpad/touchpad_screen.dart';
import 'package:remote_app/presentation/touchpad/touchpad_viewmodel.dart';

class _FakeNetworkService extends NetworkService {
  final List<String> sentPayloads = [];
  NetworkState initial = const NetworkState(
    isConnected: true,
    connectedHost: 'Dev-PC',
    telemetry: TelemetryData(
      hostname: 'Dev-PC',
      cursorX: 0.25,
      cursorY: 0.30,
    ),
  );

  @override
  NetworkState build() => initial;

  void emitState(NetworkState next) {
    state = next;
  }

  @override
  void sendRaw(String raw) {
    sentPayloads.add(raw);
    // Simulate real NetworkService incrementing txPacketCount on every sent packet.
    state = state.copyWith(txPacketCount: state.txPacketCount + 1);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('cursorX/cursorY do not snap back when NetworkState emits txPacketCount/latency/rx updates', () async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetworkService();
    var now = DateTime.utc(2026, 12, 13, 9, 0, 0);

    final container = ProviderContainer.test(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        clockProvider.overrideWithValue(Clock(() => now)),
        networkServiceProvider.overrideWith(() => fakeNet),
      ],
    );

    final vm = container.read(touchpadViewModelProvider.notifier);
    expect(container.read(touchpadViewModelProvider).cursorX, closeTo(0.25, 1e-6));
    expect(container.read(touchpadViewModelProvider).cursorY, closeTo(0.30, 1e-6));

    // User drags right and down, then coalesced flush sends MOUSE:MOVE and bumps txPacketCount.
    vm.onPanUpdate(40, 30);
    final movedState = container.read(touchpadViewModelProvider);
    expect(movedState.cursorX, greaterThan(0.25));
    expect(movedState.cursorY, greaterThan(0.30));

    // Wait for 16ms coalesce timer to flush MOUSE:MOVE -> bumps txPacketCount on fakeNet.
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(fakeNet.sentPayloads, isNotEmpty);

    // Also emit PONG latency and rxPacketCount updates with unchanged telemetry.
    fakeNet.emitState(
      fakeNet.initial.copyWith(
        txPacketCount: 5,
        rxPacketCount: 9,
        latencyMs: 4,
      ),
    );

    final afterNetworkUpdates = container.read(touchpadViewModelProvider);
    expect(afterNetworkUpdates.cursorX, closeTo(movedState.cursorX, 1e-6));
    expect(afterNetworkUpdates.cursorY, closeTo(movedState.cursorY, 1e-6));
  });

  test('stale telemetry within settle window does not snap cursor back, but fresh telemetry after settle window syncs', () async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetworkService();
    var now = DateTime.utc(2026, 12, 13, 9, 0, 0);

    final container = ProviderContainer.test(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        clockProvider.overrideWithValue(Clock(() => now)),
        networkServiceProvider.overrideWith(() => fakeNet),
      ],
    );

    final vm = container.read(touchpadViewModelProvider.notifier);
    vm.onPanUpdate(60, 40);
    final movedState = container.read(touchpadViewModelProvider);

    // 150ms later, an in-flight telemetry packet from before the move arrives.
    now = now.add(const Duration(milliseconds: 150));
    fakeNet.emitState(
      fakeNet.initial.copyWith(
        telemetry: const TelemetryData(
          hostname: 'Dev-PC',
          cpuPercent: 22,
          cursorX: 0.25,
          cursorY: 0.30,
        ),
      ),
    );

    final duringSettle = container.read(touchpadViewModelProvider);
    expect(duringSettle.cursorX, closeTo(movedState.cursorX, 1e-6));
    expect(duringSettle.cursorY, closeTo(movedState.cursorY, 1e-6));

    // 600ms later (past settle window), real telemetry arrives with updated PC cursor.
    now = now.add(const Duration(milliseconds: 600));
    fakeNet.emitState(
      fakeNet.initial.copyWith(
        telemetry: const TelemetryData(
          hostname: 'Dev-PC',
          cpuPercent: 25,
          cursorX: 0.68,
          cursorY: 0.72,
        ),
      ),
    );

    final synced = container.read(touchpadViewModelProvider);
    expect(synced.cursorX, closeTo(0.68, 1e-6));
    expect(synced.cursorY, closeTo(0.72, 1e-6));
  });

  test('scrollMode pan updates send scroll commands without moving cursorX/cursorY', () async {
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
    vm.toggleScrollMode();
    vm.onPanUpdate(25, 45);

    final state = container.read(touchpadViewModelProvider);
    expect(state.cursorX, closeTo(0.25, 1e-6));
    expect(state.cursorY, closeTo(0.30, 1e-6));
    expect(fakeNet.sentPayloads.any((p) => p.startsWith('MOUSE:SCROLL:')), isTrue);
  });

  test('active pointer holds telemetry cursor sync even past 500ms, and onPointerEnd flushes trailing move', () async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetworkService();
    var now = DateTime.utc(2026, 12, 13, 9, 0, 0);

    final container = ProviderContainer.test(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        clockProvider.overrideWithValue(Clock(() => now)),
        networkServiceProvider.overrideWith(() => fakeNet),
      ],
    );

    final vm = container.read(touchpadViewModelProvider.notifier);
    vm.onPointerStart();
    vm.onPanUpdate(30, 20);
    final movedState = container.read(touchpadViewModelProvider);

    // Even if finger pauses >500ms while still touching, telemetry must not jump the dot.
    now = now.add(const Duration(seconds: 2));
    fakeNet.emitState(
      fakeNet.initial.copyWith(
        telemetry: const TelemetryData(
          hostname: 'Dev-PC',
          cpuPercent: 40,
          cursorX: 0.10,
          cursorY: 0.10,
        ),
      ),
    );
    expect(container.read(touchpadViewModelProvider).cursorX, closeTo(movedState.cursorX, 1e-6));

    // Lifting finger flushes any remaining coalesced move immediately.
    vm.onPointerEnd();
    expect(fakeNet.sentPayloads.any((p) => p.startsWith('MOUSE:MOVE:')), isTrue);
  });

  testWidgets('TouchpadScreen cursor dot stays at dragged position without snapping back or firing tap', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetworkService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
          networkServiceProvider.overrideWith(() => fakeNet),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const TouchpadScreen(),
        ),
      ),
    );
    await tester.pump();

    final dotFinder = find.byKey(const ValueKey('trackpad_cursor_dot'));
    expect(dotFinder, findsOneWidget);
    final beforeCenter = tester.getCenter(dotFinder);

    // Slow multi-step drag (small per-frame delta, large total travel) on the trackpad.
    final gesture = await tester.startGesture(beforeCenter);
    for (var i = 0; i < 15; i++) {
      await gesture.moveBy(const Offset(1.2, 1.0));
      await tester.pump(const Duration(milliseconds: 10));
    }
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 50));

    final afterCenter = tester.getCenter(dotFinder);
    expect(afterCenter.dx, greaterThan(beforeCenter.dx));
    expect(afterCenter.dy, greaterThan(beforeCenter.dy));
    expect(fakeNet.sentPayloads.any((p) => p.startsWith('MOUSE:MOVE:')), isTrue);
    expect(fakeNet.sentPayloads, isNot(contains('MOUSE:LCLICK')));
  });
}
