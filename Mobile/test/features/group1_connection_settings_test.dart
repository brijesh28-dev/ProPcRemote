import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:remote_app/core/providers/app_providers.dart';
import 'package:remote_app/core/security/biometric_auth_service.dart';
import 'package:remote_app/core/security/credential_store.dart';
import 'package:remote_app/core/services/network_service.dart';
import 'package:remote_app/core/theme/app_theme.dart';
import 'package:remote_app/presentation/main_screen.dart';
import 'package:remote_app/presentation/settings/settings_screen.dart';
import 'package:remote_app/presentation/settings/settings_viewmodel.dart';
import 'package:remote_app/presentation/settings/screens/settings_sub_screens.dart';

class _FakeNetGroup1 extends NetworkService {
  NetworkState initial = const NetworkState();
  bool resetCalled = false;
  final List<String> savedPins = [];

  @override
  NetworkState build() => initial;

  @override
  Future<void> startDiscovery() async {}

  @override
  Future<void> savePairingPin(String pin) async {
    savedPins.add(pin);
  }

  @override
  Future<void> resetAll() async {
    resetCalled = true;
    state = const NetworkState();
  }

  void emitState(NetworkState next) => state = next;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('SettingsScreen formats pointer speed with 1.0 + 3.0*speed scale and validates 6-digit PIN', (tester) async {
    SharedPreferences.setMockInitialValues({'set_pointerSpeed': 0.5});
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetGroup1();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
          networkServiceProvider.overrideWith(() => fakeNet),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // At 0.5 pointerSpeed -> 1.0 + 0.5*3.0 = 2.5x speed (not 0.5x speed)
    await tester.scrollUntilVisible(
      find.text('2.5x speed'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('2.5x speed'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('6-Digit Pairing PIN'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('6-Digit Pairing PIN'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '123');
    await tester.tap(find.text('Save PIN'));
    await tester.pumpAndSettle();

    expect(fakeNet.savedPins, isEmpty);
    expect(find.textContaining('6 digits'), findsOneWidget);
  });

  testWidgets('AdvancedSettingsScreen Reset All wipes credentials without re-saving empty PIN and resets SettingsViewModel', (tester) async {
    SharedPreferences.setMockInitialValues({
      'set_biometric': false,
      'set_developerMode': true,
      'set_pointerSpeed': 0.9,
    });
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetGroup1();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
          networkServiceProvider.overrideWith(() => fakeNet),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const AdvancedSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Reset All Pairing & Keys'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset Pairing'));
    await tester.pumpAndSettle();

    expect(fakeNet.resetCalled, isTrue);
    expect(fakeNet.savedPins, isEmpty);
    final element = tester.element(find.byType(AdvancedSettingsScreen));
    final settings = ProviderScope.containerOf(element).read(settingsViewModelProvider);
    // M09: Reset Pairing preserves unrelated user preferences instead of calling prefs.clear().
    expect(settings.developerMode, isTrue);
    expect(settings.pointerSpeed, closeTo(0.9, 1e-6));
  });

  testWidgets('MainScreen surfaces connected PC policy/blocked statusMessage in a SnackBar', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetGroup1()
      ..initial = const NetworkState(isConnected: true, connectedHost: 'Dev-PC');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
          biometricAuthProvider.overrideWithValue(FakeBiometricAuthPort()),
          networkServiceProvider.overrideWith(() => fakeNet),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const MainScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    fakeNet.emitState(
      const NetworkState(
        isConnected: true,
        connectedHost: 'Dev-PC',
        statusMessage: 'Action blocked by PC Safe Mode',
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Action blocked by PC Safe Mode'), findsOneWidget);
  });
}
