import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:remote_app/core/providers/app_providers.dart';
import 'package:remote_app/core/security/biometric_auth_service.dart';
import 'package:remote_app/core/security/credential_store.dart';
import 'package:remote_app/core/services/network_service.dart';
import 'package:remote_app/main.dart';
import 'package:remote_app/presentation/settings/settings_viewmodel.dart';

class _TestNetworkService extends NetworkService {
  @override
  NetworkState build() => const NetworkState(statusMessage: 'Test Offline');

  @override
  Future<void> startDiscovery() async {}
}

void main() {
  testWidgets('ProPcRemoteApp renders Dashboard & bottom nav in dark and light themes', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
          biometricAuthProvider.overrideWithValue(FakeBiometricAuthPort()),
          networkServiceProvider.overrideWith(_TestNetworkService.new),
        ],
        child: const ProPcRemoteApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Pro PC Remote'), findsOneWidget);
    expect(find.byTooltip('Connect by IP'), findsOneWidget);
    expect(find.text('Pair QR'), findsOneWidget);
    expect(find.text('Dashboard'), findsOneWidget);
    expect(find.text('Touchpad'), findsOneWidget);
    expect(find.text('Controls'), findsOneWidget);
    expect(find.text('Files'), findsOneWidget);

    // Switch through all tabs cleanly without layout or provider exceptions
    await tester.tap(find.text('Touchpad'));
    await tester.pumpAndSettle();
    expect(find.text('Touchpad & Keys'), findsOneWidget);

    await tester.tap(find.text('Controls'));
    await tester.pumpAndSettle();
    expect(find.text('CONTROL HUB'), findsOneWidget);

    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle();
    expect(find.text('Files & Drives'), findsOneWidget);

    // Switch theme dynamically to Light mode and ensure zero build errors
    final element = tester.element(find.byType(ProPcRemoteApp));
    ProviderScope.containerOf(element)
        .read(settingsViewModelProvider.notifier)
        .setThemeMode(ThemeMode.light);
    await tester.pumpAndSettle();

    expect(find.text('Files & Drives'), findsOneWidget);
  });
}
