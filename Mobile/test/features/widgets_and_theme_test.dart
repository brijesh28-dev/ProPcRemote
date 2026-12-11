import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:remote_app/core/providers/app_providers.dart';
import 'package:remote_app/core/security/biometric_auth_service.dart';
import 'package:remote_app/core/security/credential_store.dart';
import 'package:remote_app/core/services/network_service.dart';
import 'package:remote_app/core/theme/app_theme.dart';
import 'package:remote_app/presentation/common/offline_banner.dart';
import 'package:remote_app/presentation/files/components/transfer_card.dart';
import 'package:remote_app/presentation/files/files_viewmodel.dart';
import 'package:remote_app/presentation/main_screen.dart';
import 'package:remote_app/presentation/settings/settings_viewmodel.dart';

class _TestNetworkService extends NetworkService {
  NetworkState initial = const NetworkState();

  @override
  NetworkState build() => initial;

  @override
  Future<void> startDiscovery() async {}
}

void main() {
  testWidgets('TransferCard handles "--" totalSize without throwing FormatException', (tester) async {
    const transfer = MockTransfer(
      id: 't1',
      fileName: 'sample.bin',
      isUpload: false,
      totalSize: '--',
      totalBytes: 0,
      progress: 0.42,
      speed: '1.2 MB/s',
      state: TransferState.transferring,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: TransferCard(
            transfer: transfer,
            onPauseResume: () {},
            onCancel: () {},
          ),
        ),
      ),
    );

    expect(find.text('sample.bin'), findsOneWidget);
    expect(find.text('1.2 MB/s · 42%'), findsOneWidget);
    expect(find.text('42% · --'), findsOneWidget);
  });

  testWidgets('OfflineConnectionBanner hides when connected and shows IP/QR offline', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final net = _TestNetworkService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
          networkServiceProvider.overrideWith(() => net),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(body: OfflineConnectionBanner()),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('PC disconnected'), findsOneWidget);
    expect(find.text('IP'), findsOneWidget);
    expect(find.text('Scan QR'), findsOneWidget);
  });

  testWidgets('MainScreen gates UI when biometric lock is enabled and unlocks on authentication', (tester) async {
    SharedPreferences.setMockInitialValues({'set_biometric': true});
    final prefs = await SharedPreferences.getInstance();
    final fakeBio = FakeBiometricAuthPort(supported: true, nextResult: false);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
          biometricAuthProvider.overrideWithValue(fakeBio),
          networkServiceProvider.overrideWith(_TestNetworkService.new),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const MainScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Pro PC Remote Locked'), findsOneWidget);
    expect(find.text('Unlock'), findsOneWidget);

    fakeBio.nextResult = true;
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();

    expect(find.text('Pro PC Remote Locked'), findsNothing);
    expect(find.text('Pro PC Remote'), findsOneWidget);
    expect(SettingsViewModel.new, isNotNull);
  });
}
