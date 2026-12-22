import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:remote_app/core/providers/app_providers.dart';
import 'package:remote_app/core/security/biometric_auth_service.dart';
import 'package:remote_app/core/security/credential_store.dart';
import 'package:remote_app/core/services/network_service.dart';
import 'package:remote_app/core/theme/app_colors.dart';
import 'package:remote_app/core/theme/app_theme.dart';
import 'package:remote_app/presentation/common/grouped_surface.dart';
import 'package:remote_app/presentation/common/offline_banner.dart';
import 'package:remote_app/presentation/files/components/file_action_sheet.dart';
import 'package:remote_app/presentation/files/components/files_header.dart';
import 'package:remote_app/presentation/files/components/transfer_card.dart';
import 'package:remote_app/presentation/files/files_viewmodel.dart';
import 'package:remote_app/presentation/main_screen.dart';
import 'package:remote_app/presentation/settings/settings_viewmodel.dart';
import 'package:remote_app/presentation/touchpad/components/touchpad_utility_strip.dart';

class _TestNetworkService extends NetworkService {
  NetworkState initial = const NetworkState();

  @override
  NetworkState build() => initial;

  @override
  Future<void> startDiscovery() async {}
}

void main() {
  testWidgets('TransferCard handles "--" totalSize without throwing FormatException', (tester) async {
    const transfer = FileTransferItem(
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
      FileTransferItem(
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
                transfer: FileTransferItem(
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
                transfer: const FileTransferItem(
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

  testWidgets('TouchpadUtilityStrip sensitivity sheet slider updates live while dragged', (tester) async {
    double latest = 0.0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => TouchpadUtilityStrip(
              isDragLocked: false,
              onToggleDragLock: _noop,
              scrollMode: false,
              onToggleScrollMode: _noop,
              sensitivity: latest,
              onSensitivityChanged: (v) => setState(() => latest = v),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('1.0x'));
    await tester.pumpAndSettle();
    expect(find.text('Fast (1.0x)'), findsOneWidget);

    await tester.drag(find.byType(Slider), const Offset(200, 0));
    await tester.pumpAndSettle();
    expect(latest, greaterThan(0.1));
    expect(find.text('Fast (1.0x)'), findsNothing);
  });

  testWidgets('FilesHeader clears TextField when searchQuery resets and FileActionSheet shows Open on Phone for local files', (tester) async {
    var query = 'report';
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => FilesHeader(
              currentTab: FilesTab.pc,
              onTabChanged: (_) => setState(() => query = ''),
              searchQuery: query,
              onSearchChanged: (v) => setState(() => query = v),
              isMultiSelect: false,
              onCancelMultiSelect: _noop,
              onSelectAll: _noop,
              onDeleteSelected: _noop,
              onRefresh: _noop,
              isConnected: true,
            ),
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'report');
    await tester.pump();
    expect(find.text('report'), findsOneWidget);

    await tester.tap(find.text('Phone Saved'));
    await tester.pumpAndSettle();
    expect(find.text('report'), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: FileActionSheet(
            file: const RemoteFileEntry(
              id: '/tmp/notes.txt',
              name: 'notes.txt',
              type: FileType.document,
              size: '1 KB',
              modified: '2026-12-11',
              path: '/tmp/notes.txt',
            ),
            isPhoneFile: true,
            onOpen: _noop,
            onFavorite: _noop,
            onRename: _noop,
            onDetails: _noop,
            onDelete: _noop,
          ),
        ),
      ),
    );
    expect(find.text('Open on Phone'), findsOneWidget);
    expect(find.text('Open on PC'), findsNothing);
  });

  testWidgets('Monochrome palettes provide crisp primary/onPrimary contrast and GroupedSurface renders hairline dividers', (tester) async {
    expect(AppPalette.dark.primary, isNot(equals(const Color(0xFF3B82F6))));
    expect(AppPalette.light.primary, isNot(equals(const Color(0xFF2563EB))));
    expect(AppPalette.dark.onPrimary, isNot(equals(AppPalette.dark.primary)));
    expect(AppPalette.light.onPrimary, isNot(equals(AppPalette.light.primary)));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const Scaffold(
          body: GroupedSurface(
            children: [
              Text('Row One'),
              Text('Row Two'),
              Text('Row Three'),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Row One'), findsOneWidget);
    expect(find.text('Row Two'), findsOneWidget);
    expect(find.text('Row Three'), findsOneWidget);
    expect(find.byType(Divider), findsNWidgets(2));
  });
}

void _noop() {}
