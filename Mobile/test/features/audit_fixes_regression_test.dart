import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:remote_app/core/models/custom_macro.dart';
import 'package:remote_app/core/providers/app_providers.dart';
import 'package:remote_app/core/security/credential_store.dart';
import 'package:remote_app/core/services/network_service.dart';
import 'package:remote_app/core/services/public_downloads_port.dart';
import 'package:remote_app/core/theme/app_theme.dart';
import 'package:remote_app/data/repositories/phone_file_repository.dart';
import 'package:remote_app/data/repositories/transfer_queue_service.dart';
import 'package:remote_app/presentation/controls/controls_viewmodel.dart';
import 'package:remote_app/presentation/dashboard/dashboard_viewmodel.dart';
import 'package:remote_app/presentation/files/files_viewmodel.dart';
import 'package:remote_app/presentation/settings/settings_viewmodel.dart';
import 'package:remote_app/presentation/touchpad/components/integrated_trackpad.dart';
import 'package:remote_app/presentation/touchpad/touchpad_viewmodel.dart';

class _ScriptedNet extends NetworkService {
  NetworkState initial = const NetworkState(
    isConnected: true,
    connectedHost: 'PC-A',
    trustedPcPubB64: 'pubA',
    protocolVersion: 'v3',
  );
  final List<String> rawSent = [];
  final List<String> queriesSent = [];
  Future<String?> Function(String query)? queryHandler;

  @override
  NetworkState build() => initial;

  void emitState(NetworkState next) => state = next;

  @override
  Future<void> startDiscovery() async {}

  @override
  void sendRaw(String raw) => rawSent.add(raw);

  @override
  Future<String?> sendQuery(
    String query, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    queriesSent.add(query);
    if (queryHandler != null) return queryHandler!(query);
    if (query == 'FILE:INBOX') return r'C:\Inbox';
    if (query == 'FILE:QUICK') return '[]';
    if (query == 'GET:DISPLAYS') return '[]';
    return 'OK';
  }
}

class _FailingPublicDownloads implements PublicDownloadsPort {
  bool throwOnList = false;
  bool deleteResult = false;
  bool throwOnDelete = false;
  final Map<String, PublicDownloadEntry> items = {};

  @override
  Future<PublicExportResult?> exportToPublicDownloads({
    required String sourcePath,
    required String fileName,
  }) async =>
      null;

  @override
  Future<List<PublicDownloadEntry>> listPublicDownloads() async {
    if (throwOnList) throw const FileSystemException('Storage unavailable');
    return items.values.toList(growable: false);
  }

  @override
  Future<bool> exists(String path) async => items.containsKey(path);

  @override
  Future<int> length(String path) async => items[path]?.sizeBytes ?? 0;

  @override
  Future<Uint8List> readBytes(String path) async => Uint8List(0);

  @override
  Future<bool> delete(String path) async {
    if (throwOnDelete) throw const FileSystemException('Permission denied');
    if (!deleteResult) return false;
    return items.remove(path) != null;
  }

  @override
  Future<bool> copyToTempFile({
    required String uri,
    required String tempPath,
  }) async =>
      false;

  @override
  Future<bool> openPublicDownloadsFolder() async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('propc_audit_');
  });

  tearDown(() async {
    try {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  test('M12 redactWireMessage strips payloads, clipboard text, and file paths', () {
    expect(NetworkService.redactWireMessage('KEY:TYPE:super secret password'), 'KEY:TYPE');
    expect(NetworkService.redactWireMessage('SET:CLIPBOARD:private token 123'), 'SET:CLIPBOARD');
    expect(NetworkService.redactWireMessage(r'FILE:GET:C:\Users\me\secret.pdf'), 'FILE:GET');
    expect(NetworkService.redactWireMessage('CMD:SetPowerMode|Saver'), 'CMD:SetPowerMode');
    expect(NetworkService.redactWireMessage('PING'), 'PING');
  });

  test('M09 resetAll preserves unrelated prefs (theme, macros, favorites)', () async {
    SharedPreferences.setMockInitialValues({
      'set_themeMode': 'light',
      'controls_favorite_ids': ['cmd_lock'],
      'files_favorite_paths': [r'C:\Docs\notes.txt'],
      'last_pc_host': '192.168.1.50',
      'last_pc_port': 45557,
      'saved_pc_profiles_v1': '[]',
    });
    final prefs = await SharedPreferences.getInstance();
    final store = InMemoryCredentialStore();
    await store.writeCredentials(const StoredCredentials(
      deviceId: 'dev1',
      pairTokenB64: 'tokA',
      trustedPcPubB64: 'pubA',
    ));

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);

    await container.read(networkServiceProvider.notifier).resetAll();

    expect(prefs.getString('last_pc_host'), isNull);
    expect(prefs.getInt('last_pc_port'), isNull);
    expect(prefs.getString('saved_pc_profiles_v1'), isNull);
    expect(prefs.getString('set_themeMode'), 'light');
    expect(prefs.getStringList('controls_favorite_ids'), ['cmd_lock']);
    expect(prefs.getStringList('files_favorite_paths'), [r'C:\Docs\notes.txt']);
  });

  test('M01, M02, M03, M04, M06, M07 queue isolation, unique IDs, persist-first, clear keeps failed', () async {
    final prefs = await SharedPreferences.getInstance();
    final net = _ScriptedNet();
    final fixedClock = Clock.fixed(DateTime.utc(2026, 12, 23, 12, 0, 0));

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        clockProvider.overrideWithValue(fixedClock),
        networkServiceProvider.overrideWith(() => net),
      ],
    );
    addTearDown(container.dispose);

    final vm = container.read(filesViewModelProvider.notifier);
    vm.setStagingDirOverrideForTest(tempDir);
    await Future<void>.delayed(const Duration(milliseconds: 10));

    // M04: parallel downloads under fixed clock produce unique IDs
    net.queryHandler = (q) async {
      if (q.startsWith('FILE:GET:')) return 'ERROR:FAIL';
      if (q == 'FILE:INBOX') return r'C:\Inbox';
      if (q == 'FILE:QUICK') return '[]';
      return 'OK';
    };
    const f1 = RemoteFileEntry(
      id: r'C:\a\report.pdf',
      name: 'report.pdf',
      type: FileType.document,
      size: '0 B',
      sizeBytes: 0,
      modified: 'Now',
      path: r'C:\a\report.pdf',
    );
    const f2 = RemoteFileEntry(
      id: r'C:\b\report.pdf',
      name: 'report.pdf',
      type: FileType.document,
      size: '0 B',
      sizeBytes: 0,
      modified: 'Now',
      path: r'C:\b\report.pdf',
    );
    await Future.wait([vm.downloadPcFile(f1), vm.downloadPcFile(f2)]);
    final ids = container.read(filesViewModelProvider).transfers.map((t) => t.id).toSet();
    expect(ids.length, 2);

    // M06: persisted immediately
    expect(prefs.getString('files_resumable_transfers'), isNotNull);

    // M07: clearCompletedTransfers preserves failed jobs
    vm.seedTransfersForTest([
      const FileTransferItem(
        id: 'ok1',
        fileName: 'done.txt',
        isUpload: false,
        totalSize: '1 KB',
        state: TransferState.completed,
      ),
      const FileTransferItem(
        id: 'failA',
        fileName: 'stuck.bin',
        isUpload: true,
        totalSize: '10 KB',
        state: TransferState.failed,
        sourcePath: '/tmp/stuck.bin',
        destPath: r'C:\FolderA\stuck.bin',
        pcId: 'pubA',
      ),
    ]);
    vm.clearCompletedTransfers();
    final afterClear = container.read(filesViewModelProvider).transfers;
    expect(afterClear.map((t) => t.id), ['failA']);

    // M03: switching to PC-B clears PC-specific state
    vm.seedFilesForTest([f1]);
    vm.toggleMultiSelect(f1.id);
    net.emitState(const NetworkState(
      isConnected: true,
      connectedHost: 'PC-B',
      trustedPcPubB64: 'pubB',
      protocolVersion: 'v3',
    ));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final stateOnB = container.read(filesViewModelProvider);
    expect(stateOnB.currentFolderFiles, isEmpty);
    expect(stateOnB.selectedFileIds, isEmpty);
    expect(stateOnB.breadcrumbs, ['PC']);

    // M01: retry of PC-A job is parked while connected to PC-B
    await vm.retryTransfer('failA');
    final parked = container.read(filesViewModelProvider).transfers.firstWhere((t) => t.id == 'failA');
    expect(parked.state, TransferState.failed);
    expect(parked.errorMessage, contains('Original PC'));
  });

  test('M05 concurrent same-name downloads get independent staging paths', () async {
    final repo = PhoneFileRepository(stagingDirOverride: tempDir);
    final s1 = await repo.reserveStagingFile(tempDir, 'report.pdf', 'dl_1');
    final s2 = await repo.reserveStagingFile(tempDir, 'report.pdf', 'dl_2');
    expect(s1.path, isNot(equals(s2.path)));
  });

  test('M08 & M27 phone delete returns failures and listing errors set phoneError', () async {
    final fakePublic = _FailingPublicDownloads()
      ..deleteResult = false
      ..items['content://dl/1'] = const PublicDownloadEntry(
        path: 'content://dl/1',
        displayPath: 'Downloads/ProPcRemote/doc.pdf',
        name: 'doc.pdf',
        sizeBytes: 10,
        modified: '2026-12-23',
      );
    final repo = PhoneFileRepository(publicDownloadsPort: fakePublic);
    final failed = await repo.deleteFiles(['content://dl/1']);
    expect(failed, ['content://dl/1']);

    fakePublic.throwOnDelete = true;
    expect(await repo.deleteFiles(['content://dl/1']), ['content://dl/1']);

    final prefs = await SharedPreferences.getInstance();
    fakePublic.throwOnList = true;
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        publicDownloadsPortProvider.overrideWithValue(fakePublic),
        networkServiceProvider.overrideWith(() => _ScriptedNet()),
      ],
    );
    addTearDown(container.dispose);
    container.read(filesViewModelProvider);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(container.read(filesViewModelProvider).phoneError, isNotNull);
  });

  test('M19 & M20 directory error shown and stale response ignored', () async {
    final prefs = await SharedPreferences.getInstance();
    final net = _ScriptedNet();
    final slowA = Completer<String?>();

    net.queryHandler = (q) async {
      if (q == r'FILE:LIST:C:\SlowA') return slowA.future;
      if (q == r'FILE:LIST:C:\FastB') {
        return jsonEncode([
          {'name': 'b.txt', 'path': r'C:\FastB\b.txt', 'isFolder': false, 'sizeBytes': 1, 'modified': 'Now'},
        ]);
      }
      if (q == r'FILE:LIST:C:\Denied') return 'BLOCKED:PERMISSION_DENIED';
      if (q == 'FILE:INBOX') return r'C:\Inbox';
      if (q == 'FILE:QUICK') return '[]';
      return 'OK';
    };

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        networkServiceProvider.overrideWith(() => net),
      ],
    );
    addTearDown(container.dispose);

    final vm = container.read(filesViewModelProvider.notifier);
    vm.openQuickFolder(const PcQuickFolder(name: 'SlowA', path: r'C:\SlowA'));
    vm.openQuickFolder(const PcQuickFolder(name: 'FastB', path: r'C:\FastB'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    slowA.complete(jsonEncode([
      {'name': 'stale.txt', 'path': r'C:\SlowA\stale.txt', 'isFolder': false, 'sizeBytes': 1, 'modified': 'Now'},
    ]));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(
      container.read(filesViewModelProvider).currentFolderFiles.map((f) => f.name),
      ['b.txt'],
    );

    vm.openQuickFolder(const PcQuickFolder(name: 'Denied', path: r'C:\Denied'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(container.read(filesViewModelProvider).directoryError, 'BLOCKED:PERMISSION_DENIED');
  });

  test('M21, M22, M23, M25, M26 inbox failure, missing file, autoResume clear, rename favorite', () async {
    final prefs = await SharedPreferences.getInstance();
    final net = _ScriptedNet()
      ..queryHandler = (q) async {
        if (q == 'FILE:INBOX') return 'ERROR:NO_INBOX';
        if (q == 'FILE:QUICK') return '[]';
        if (q.startsWith('FILE:RENAME:')) return 'OK';
        return 'OK';
      };

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        networkServiceProvider.overrideWith(() => net),
      ],
    );
    addTearDown(container.dispose);

    final vm = container.read(filesViewModelProvider.notifier);
    vm.setStagingDirOverrideForTest(tempDir);
    await Future<void>.delayed(const Duration(milliseconds: 10));

    // M21: missing inbox creates visible failed card
    final okInbox = await vm.uploadLocalFileToPc('/nonexistent/file.bin', 'file.bin');
    expect(okInbox, isFalse);
    final inboxCard = container.read(filesViewModelProvider).transfers.first;
    expect(inboxCard.state, TransferState.failed);
    expect(inboxCard.errorMessage, contains('inbox'));

    // M22: missing local file fails cleanly instead of throwing
    final okMissing = await vm.uploadLocalFileToPc(
      '${tempDir.path}/does_not_exist.bin',
      'does_not_exist.bin',
      destPathOverride: r'C:\Inbox\does_not_exist.bin',
    );
    expect(okMissing, isFalse);
    expect(container.read(filesViewModelProvider).transfers.first.state, TransferState.failed);

    // M25: turning off autoResume clears persisted queue immediately
    expect(prefs.getString('files_resumable_transfers'), isNotNull);
    container.read(settingsViewModelProvider.notifier).toggleAutoResumeTransfers(false);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(prefs.getString('files_resumable_transfers'), isNull);

    // M26: rename migrates favorite key and recomputes FileType
    const orig = RemoteFileEntry(
      id: r'C:\Docs\notes.txt',
      name: 'notes.txt',
      type: FileType.document,
      size: '10 B',
      sizeBytes: 10,
      modified: 'Now',
      path: r'C:\Docs\notes.txt',
      isFavorite: false,
    );
    vm.seedFilesForTest([orig]);
    vm.toggleFavorite(orig.id);
    expect(container.read(filesViewModelProvider).favoritePaths, contains(orig.path));
    final renamed = await vm.renameFile(orig.id, 'notes.png');
    expect(renamed, isTrue);
    final afterRename = container.read(filesViewModelProvider);
    expect(afterRename.favoritePaths, contains(r'C:\Docs\notes.png'));
    expect(afterRename.favoritePaths, isNot(contains(orig.path)));
    expect(afterRename.currentFolderFiles.first.type, FileType.image);
    expect(afterRename.currentFolderFiles.first.isFavorite, isTrue);

    // M23: TransferQueueService catches staging errors cleanly
    final engine = TransferQueueService(
      phoneRepo: PhoneFileRepository(downloadsDirOverride: Directory('${tempDir.path}\u0000bad')),
    );
    String? terminal;
    await engine.runDownload(
      transferId: 'dl_bad_stage',
      remotePath: r'C:\x.bin',
      fileName: 'x.bin',
      totalBytes: 0,
      autoResume: false,
      expectedSha256: null,
      offerId: null,
      resumePartialPath: null,
      sendQuery: (_, {timeout = const Duration(seconds: 8)}) async => '',
      waitWhilePausedOrCheckCancelled: (_) async => false,
      onProgress: ({
        double? progress,
        String? speed,
        double? bytesPerSec,
        double? peakBytesPerSec,
        bool? checksumVerified,
        String? partialPath,
        bool clearPartialPath = false,
        String? savedPath,
        String? savedDisplayPath,
        String? errorMessage,
        String? terminalState,
      }) {
        if (terminalState != null) terminal = terminalState;
      },
    );
    expect(terminal, 'failed');
  });

  test('M14, M31, M34, M50 touchpad offline draft, drag release, modifiers, timer persistence', () async {
    final prefs = await SharedPreferences.getInstance();
    final net = _ScriptedNet();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        networkServiceProvider.overrideWith(() => net),
      ],
    );
    addTearDown(container.dispose);

    final vm = container.read(touchpadViewModelProvider.notifier);

    // M31: mode switch releases drag lock
    vm.toggleDragLock();
    expect(container.read(touchpadViewModelProvider).isDragLocked, isTrue);
    vm.setMode(TouchpadMode.keyboard);
    expect(container.read(touchpadViewModelProvider).isDragLocked, isFalse);
    expect(net.rawSent, contains('MOUSE:LUP'));

    // M34: multi-char text clears armed modifiers
    vm.toggleCtrl();
    expect(container.read(touchpadViewModelProvider).ctrlPressed, isTrue);
    vm.sendKeyboardText('hello');
    expect(container.read(touchpadViewModelProvider).ctrlPressed, isFalse);

    // M50: presentation timer persists across mode changes
    vm.setMode(TouchpadMode.present);
    vm.togglePresentationTimer();
    expect(container.read(touchpadViewModelProvider).isPresentationTimerRunning, isTrue);
    vm.setMode(TouchpadMode.touchpad);
    expect(container.read(touchpadViewModelProvider).isPresentationTimerRunning, isTrue);
    vm.togglePresentationTimer();

    // M14: offline sendKeyboardTextConfirmed returns error
    net.emitState(const NetworkState(isConnected: false));
    final err = await vm.sendKeyboardTextConfirmed('keep this draft');
    expect(err, isNotNull);
  });

  testWidgets('M32 & M49 multi-touch release stays scroll and fastTapClick fires immediately', (tester) async {
    var panCalls = 0;
    var tapCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: SizedBox(
            width: 300,
            height: 300,
            child: IntegratedTrackpad(
              cursorX: 0.5,
              cursorY: 0.5,
              onPanUpdate: (_, _) => panCalls++,
              onTwoFingerScroll: (_) {},
              onTap: () => tapCalls++,
              onTwoFingerTap: () {},
              onDoubleTap: () {},
              onLeftClick: () {},
              onMiddleClick: () {},
              onRightClick: () {},
              isDragLocked: false,
              onToggleDragLock: () {},
              fastTapClick: true,
              hapticFeedback: false,
            ),
          ),
        ),
      ),
    );

    // M32: two fingers down, lift one, move the remaining finger -> no pan calls
    final g1 = await tester.startGesture(const Offset(100, 100), pointer: 1);
    final g2 = await tester.startGesture(const Offset(150, 100), pointer: 2);
    await g1.moveBy(const Offset(0, 10));
    await g2.up();
    await g1.moveBy(const Offset(25, 25));
    await g1.up();
    expect(panCalls, 0);

    // M49: fastTapClick fires immediately without waiting 210 ms
    final tap = await tester.startGesture(const Offset(100, 100), pointer: 3);
    await tap.up();
    expect(tapCalls, 1);
  });

  test('M17, M36, M38, M39, M41, M42 protocol label, clipboard null, display rollback, macro validation', () async {
    final prefs = await SharedPreferences.getInstance();
    final net = _ScriptedNet()
      ..queryHandler = (q) async {
        if (q == 'GET:CLIPBOARD') return null;
        if (q == 'SET:DISPLAY:Secondary') return 'ERROR:NOT_FOUND';
        if (q == 'CMD:ToggleNightLight') return 'ERROR:NIGHT_LIGHT_UNSUPPORTED';
        if (q == 'GET:APPS') return 'BLOCKED:PERMISSION_DENIED';
        if (q == 'GET:DISPLAYS') return '[]';
        return 'OK';
      };

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        networkServiceProvider.overrideWith(() => net),
      ],
    );
    addTearDown(container.dispose);

    // M17: dashboard quality reflects negotiated protocolVersion
    expect(container.read(dashboardViewModelProvider).connectionQuality, 'Encrypted v3');

    final vm = container.read(controlsViewModelProvider.notifier);

    // M36: null clipboard stays null (timeout)
    expect(await vm.getClipboard(), isNull);

    // M38: failed refresh sets appsError
    await vm.refreshRunningApps();
    expect(container.read(controlsViewModelProvider).appsError, contains('policy'));

    // M39: rejected display change keeps previous selection
    expect(await vm.selectDisplay('Secondary'), isNotNull);
    expect(container.read(controlsViewModelProvider).selectedDisplay, 'Primary');

    // M41: Night Light rolls back and returns error reason
    expect(await vm.toggleNightLight(), isNotNull);
    expect(container.read(controlsViewModelProvider).nightLight, isFalse);

    // M42: macro validation rejects invalid key name before executing step 1
    net.queriesSent.clear();
    const badMacro = CustomMacro(
      id: 'bad',
      label: 'Bad Macro',
      steps: ['CMD:PlayPause', 'KEY:PRESS:NOT_A_REAL_KEY'],
    );
    final badErr = await vm.runCustomMacro(badMacro);
    expect(badErr, contains('Step 2'));
    expect(net.queriesSent, isEmpty);
  });
}
