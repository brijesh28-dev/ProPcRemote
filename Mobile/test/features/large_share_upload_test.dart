import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:remote_app/core/providers/app_providers.dart';
import 'package:remote_app/core/security/biometric_auth_service.dart';
import 'package:remote_app/core/security/credential_store.dart';
import 'package:remote_app/core/services/network_service.dart';
import 'package:remote_app/core/services/public_downloads_port.dart';
import 'package:remote_app/core/theme/app_theme.dart';
import 'package:remote_app/data/repositories/phone_file_repository.dart';
import 'package:remote_app/data/repositories/transfer_queue_service.dart';
import 'package:remote_app/presentation/files/file_browser_screen.dart';
import 'package:remote_app/presentation/files/files_viewmodel.dart';
import 'package:remote_app/presentation/main_screen.dart';
import 'package:remote_app/presentation/files/components/transfer_card.dart';

class _FakeSharePublicDownloads implements PublicDownloadsPort {
  final Map<String, ({String name, int? reportedLength, Uint8List? bytes})> entries = {};

  @override
  Future<PublicExportResult?> exportToPublicDownloads({
    required String sourcePath,
    required String fileName,
  }) async =>
      null;

  @override
  Future<List<PublicDownloadEntry>> listPublicDownloads() async => entries.entries
      .map((e) => PublicDownloadEntry(
            path: e.key,
            displayPath: 'Downloads/ProPcRemote/${e.value.name}',
            name: e.value.name,
            sizeBytes: e.value.reportedLength ?? e.value.bytes?.length ?? 0,
            modified: '2026-12-22 10:30',
          ))
      .toList(growable: false);

  @override
  Future<bool> exists(String path) async => entries.containsKey(path);

  @override
  Future<int> length(String path) async => entries[path]?.reportedLength ?? 0;

  @override
  Future<Uint8List> readBytes(String path) async =>
      entries[path]?.bytes ?? Uint8List(0);

  @override
  Future<bool> delete(String path) async => entries.remove(path) != null;

  @override
  Future<bool> copyToTempFile({
    required String uri,
    required String tempPath,
  }) async {
    final entry = entries[uri];
    if (entry == null || entry.bytes == null) return false;
    await File(tempPath).writeAsBytes(entry.bytes!, flush: true);
    return true;
  }

  @override
  Future<bool> openPublicDownloadsFolder() async => true;
}

class _FakeUploadNet extends NetworkService {
  final List<String> sentQueries = [];
  int putChunkCount = 0;
  int totalUploadedPayloadBytes = 0;
  bool connectedOnBuild = true;

  @override
  NetworkState build() => NetworkState(
        isConnected: connectedOnBuild,
        connectedHost: connectedOnBuild ? 'Dev-PC' : null,
      );

  void simulateConnected() {
    state = const NetworkState(isConnected: true, connectedHost: 'Dev-PC');
  }

  @override
  Future<void> startDiscovery() async {}

  @override
  void sendRaw(String raw) {}

  @override
  Future<String?> sendQuery(
    String query, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    sentQueries.add(query);
    if (query == 'FILE:INBOX') return r'C:\Users\Dev\Downloads\ProPcRemote';
    if (query == 'FILE:QUICK') return '[]';
    if (query.startsWith('FILE:PARTSIZE:')) return '0';
    if (query.startsWith('FILE:PUTCHUNK:')) {
      putChunkCount++;
      final parts = query.split('|');
      if (parts.length >= 4) {
        totalUploadedPayloadBytes += base64Decode(parts[3]).length;
      }
      return 'OK';
    }
    if (query.startsWith('FILE:PUTDONE:')) return 'OK';
    return 'OK';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const shareChannel = MethodChannel('com.propc.remote/share');
  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('propc_large_share_');
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareChannel, null);
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  testWidgets('Preparing has no fake percent and switches to acknowledged progress', (tester) async {
    const item = FileTransferItem(
      id: 'pending',
      fileName: 'movie.mp4',
      totalSize: '1 GB',
      totalBytes: 1073741824,
      isUpload: true,
      state: TransferState.transferring,
    );
    Future<void> render(FileTransferItem transfer) => tester.pumpWidget(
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
    await render(item);
    expect(find.text('Preparing file…'), findsOneWidget);
    final bar = find.byType(LinearProgressIndicator);
    expect(tester.widget<LinearProgressIndicator>(bar).value, isNull);
    await render(item.copyWith(progress: 0.25, bytesPerSec: 1024));
    expect(find.text('Preparing file…'), findsNothing);
    expect(tester.widget<LinearProgressIndicator>(bar).value, 0.25);
  });

  testWidgets('MainScreen uploads >10 MB shared file immediately without confirmation dialog', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeUploadNet();
    final fakePublic = _FakeSharePublicDownloads();
    const bigUri = 'content://media/external/file/9001';
    fakePublic.entries[bigUri] = (
      name: 'big_video.mp4',
      reportedLength: 11 * 1024 * 1024,
      bytes: Uint8List(16),
    );

    Map<String, String>? pendingShare = {
      'type': 'file',
      'uri': bigUri,
      'fileName': 'big_video.mp4',
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareChannel, (call) async {
      if (call.method == 'consumePendingShare') {
        final out = pendingShare;
        pendingShare = null;
        return out;
      }
      return null;
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
          biometricAuthProvider.overrideWithValue(FakeBiometricAuthPort()),
          publicDownloadsPortProvider.overrideWithValue(fakePublic),
          networkServiceProvider.overrideWith(() => fakeNet),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const MainScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Upload Large File(s)?'), findsNothing);
    for (var i = 0; i < 40 && fakeNet.putChunkCount == 0; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump();
    }
    expect(fakeNet.putChunkCount, greaterThan(0));
  });

  testWidgets('MainScreen retains pending share while disconnected and uploads immediately once connected', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeUploadNet()..connectedOnBuild = false;
    final fakePublic = _FakeSharePublicDownloads();
    const bigUri = 'content://media/external/file/9002';
    fakePublic.entries[bigUri] = (
      name: 'queued_share.zip',
      reportedLength: 12 * 1024 * 1024,
      bytes: Uint8List(32),
    );

    Map<String, String>? pendingShare = {
      'type': 'file',
      'uri': bigUri,
      'fileName': 'queued_share.zip',
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(shareChannel, (call) async {
      if (call.method == 'consumePendingShare') {
        final out = pendingShare;
        pendingShare = null;
        return out;
      }
      return null;
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
          biometricAuthProvider.overrideWithValue(FakeBiometricAuthPort()),
          publicDownloadsPortProvider.overrideWithValue(fakePublic),
          networkServiceProvider.overrideWith(() => fakeNet),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const MainScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Still disconnected — nothing uploaded or lost.
    expect(fakeNet.putChunkCount, 0);

    // PC connection comes online right after app foregrounds — starts immediately with no prompt.
    fakeNet.simulateConnected();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Upload Large File(s)?'), findsNothing);
    for (var i = 0; i < 40 && fakeNet.putChunkCount == 0; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump();
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    final container = ProviderScope.containerOf(tester.element(find.byType(MainScreen)));
    final tx = container.read(filesViewModelProvider).transfers;
    expect(
      fakeNet.putChunkCount,
      greaterThan(0),
      reason: 'queries=${fakeNet.sentQueries}, tx=${tx.map((t) => '${t.fileName}:${t.state}:${t.speed}:${t.errorMessage}').toList()}',
    );
  });

  testWidgets('Phone tab action sheet uploads >10 MB file immediately without confirmation dialog', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeUploadNet();
    final fakePublic = _FakeSharePublicDownloads();
    const uri = 'content://media/external/downloads/5';
    fakePublic.entries[uri] = (
      name: 'phone_movie.mp4',
      reportedLength: 15 * 1024 * 1024,
      bytes: Uint8List(64),
    );

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        publicDownloadsPortProvider.overrideWithValue(fakePublic),
        networkServiceProvider.overrideWith(() => fakeNet),
      ],
    );
    addTearDown(container.dispose);

    final vm = container.read(filesViewModelProvider.notifier);
    vm.setStagingDirOverrideForTest(tempDir);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const FileBrowserScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.runAsync(() async {
      vm.setTab(FilesTab.phone);
      for (var i = 0; i < 40; i++) {
        if (container.read(filesViewModelProvider).phoneFiles.isNotEmpty) break;
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    });
    await tester.pumpAndSettle();

    await tester.tap(find.text('phone_movie.mp4'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Upload to PC Folder'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Upload Large File(s)?'), findsNothing);
    for (var i = 0; i < 40 && fakeNet.putChunkCount == 0; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump();
    }
    expect(fakeNet.putChunkCount, greaterThan(0));
  });

  test('uploadLocalFileToPc measures materialized content:// size when OpenableColumns.SIZE returns 0 and fails cleanly when unreadable', () async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeUploadNet();
    final fakePublic = _FakeSharePublicDownloads();

    // Case 1: content:// provider reports size=0, but actual stream has 128 bytes
    const zeroReportedUri = 'content://provider/unknown_size';
    fakePublic.entries[zeroReportedUri] = (
      name: 'mystery.bin',
      reportedLength: 0,
      bytes: Uint8List.fromList(List<int>.generate(128, (i) => i & 0xFF)),
    );

    // Case 2: unreadable content:// URI (copyToTempFile returns false)
    const brokenUri = 'content://provider/revoked';
    fakePublic.entries[brokenUri] = (
      name: 'revoked.bin',
      reportedLength: 4096,
      bytes: null,
    );

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        publicDownloadsPortProvider.overrideWithValue(fakePublic),
        networkServiceProvider.overrideWith(() => fakeNet),
      ],
    );
    addTearDown(container.dispose);

    final vm = container.read(filesViewModelProvider.notifier);
    vm.setStagingDirOverrideForTest(tempDir);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final ok = await vm.uploadLocalFileToPc(zeroReportedUri, 'mystery.bin');
    expect(ok, isTrue);
    expect(fakeNet.totalUploadedPayloadBytes, 128);
    final mysteryItem = container
        .read(filesViewModelProvider)
        .transfers
        .firstWhere((t) => t.fileName == 'mystery.bin');
    expect(mysteryItem.totalBytes, 128);
    expect(mysteryItem.state, TransferState.completed);

    // Unreadable URI must NOT throw uncaught or stay stuck in transferring
    final badOk = await vm.uploadLocalFileToPc(brokenUri, 'revoked.bin');
    expect(badOk, isFalse);
    final badItem = container
        .read(filesViewModelProvider)
        .transfers
        .firstWhere((t) => t.fileName == 'revoked.bin');
    expect(badItem.state, TransferState.failed);
  });

  test('TransferQueueService.runUpload sends FILE:ABORT if cancelled before chunk 0 starts', () async {
    final payloadFile = File('${tempDir.path}/abort_me.bin');
    await payloadFile.writeAsBytes(List<int>.filled(2048, 7));

    final queries = <String>[];
    String? terminal;
    final engine = TransferQueueService(phoneRepo: PhoneFileRepository());

    final ok = await engine.runUpload(
      transferId: 'ul_cancel_0',
      localPath: payloadFile.path,
      destPath: r'C:\Inbox\abort_me.bin',
      totalBytes: 2048,
      autoResume: false,
      sendQuery: (q, {timeout = const Duration(seconds: 8)}) async {
        queries.add(q);
        return 'OK';
      },
      waitWhilePausedOrCheckCancelled: (_) async => true,
      onProgress: ({
        double? progress,
        String? speed,
        double? bytesPerSec,
        double? peakBytesPerSec,
        bool? checksumVerified,
        String? errorMessage,
        String? terminalState,
      }) {
        if (terminalState != null) terminal = terminalState;
      },
    );

    expect(ok, isFalse);
    expect(terminal, 'cancelled');
    expect(queries.any((q) => q.startsWith('FILE:PUTCHUNK:')), isFalse);
    expect(queries, contains(r'FILE:ABORT:C:\Inbox\abort_me.bin'));
  });
}
