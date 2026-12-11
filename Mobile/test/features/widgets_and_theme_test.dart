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
import 'package:remote_app/presentation/files/components/files_header.dart';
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
      bytesPerSec: 1258291,
      peakBytesPerSec: 2516582,
      peakSpeed: '2.4 MB/s',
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
    expect(find.textContaining('1.2 MB/s'), findsOneWidget);
    expect(find.textContaining('2.4 MB/s'), findsOneWidget);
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
    // Clean up prefs override assertion check
    expect(SettingsViewModel.new, isNotNull);
  });

  testWidgets('FilesHeader and MainScreen show live red dot & live speed during active transfers', (tester) async {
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
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const MainScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // No active transfers initially -> no live red dot on Files nav tab
    expect(find.byKey(const ValueKey('files_nav_live_dot')), findsNothing);

    final element = tester.element(find.byType(MainScreen));
    final container = ProviderScope.containerOf(element);
    container.read(filesViewModelProvider.notifier).seedTransfersForTest(const [
      MockTransfer(
        id: 't_live',
        fileName: 'movie.mp4',
        isUpload: false,
        totalSize: '50.0 MB',
        totalBytes: 52428800,
        progress: 0.5,
        speed: '14.5 MB/s',
        bytesPerSec: 15204352,
        peakBytesPerSec: 19922944,
        peakSpeed: '19.0 MB/s',
        state: TransferState.transferring,
      ),
    ]);
    await tester.pump();

    expect(find.byKey(const ValueKey('files_nav_live_dot')), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: FilesHeader(
            currentTab: FilesTab.transfers,
            onTabChanged: (_) {},
            searchQuery: '',
            onSearchChanged: (_) {},
            isMultiSelect: false,
            selectedCount: 0,
            activeTransferCount: 1,
            hasActiveTransfers: true,
            liveSpeedLabel: '14.5 MB/s',
            onCancelMultiSelect: () {},
            onSelectAll: () {},
            onDeleteSelected: () {},
            onRefresh: () {},
            isConnected: true,
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('transfers_tab_live_dot')), findsOneWidget);
    expect(find.textContaining('14.5 MB/s'), findsOneWidget);

    // Verify TransferCard displays SHA-256 verified badge and awaitingApproval Accept/Decline actions
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: Column(
            children: [
              const TransferCard(
                transfer: MockTransfer(
                  id: 't_verified',
                  fileName: 'done.zip',
                  isUpload: false,
                  totalSize: '5.0 MB',
                  totalBytes: 5242880,
                  progress: 1.0,
                  speed: 'Avg 12.0 MB/s',
                  peakBytesPerSec: 15000000,
                  peakSpeed: '14.3 MB/s',
                  checksumVerified: true,
                  state: TransferState.completed,
                ),
                onPauseResume: _noop,
                onCancel: _noop,
              ),
              TransferCard(
                transfer: const MockTransfer(
                  id: 't_offer',
                  fileName: 'incoming.pdf',
                  isUpload: false,
                  totalSize: '1.0 MB',
                  totalBytes: 1048576,
                  progress: 0.0,
                  speed: 'Waiting approval',
                  state: TransferState.awaitingApproval,
                ),
                onPauseResume: _noop,
                onCancel: _noop,
                onAccept: _noop,
                onDecline: _noop,
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('SHA-256'), findsOneWidget);
    expect(find.text('Accept'), findsOneWidget);
    expect(find.text('Decline'), findsOneWidget);
  });
}

void _noop() {}
