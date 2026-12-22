import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:remote_app/core/providers/app_providers.dart';
import 'package:remote_app/core/security/credential_store.dart';
import 'package:remote_app/core/services/network_service.dart';
import 'package:remote_app/core/services/public_downloads_port.dart';
import 'package:remote_app/core/theme/app_theme.dart';
import 'package:remote_app/presentation/files/components/transfer_card.dart';
import 'package:remote_app/presentation/files/files_viewmodel.dart';

class _FakePublicDownloadsGroup8 implements PublicDownloadsPort {
  final Map<String, ({String name, String displayPath, Uint8List bytes})> items = {};
  int _nextId = 1;
  bool openedFolder = false;

  @override
  Future<PublicExportResult?> exportToPublicDownloads({
    required String sourcePath,
    required String fileName,
  }) async {
    final bytes = await File(sourcePath).readAsBytes();
    final uri = 'content://media/external/downloads/${_nextId++}';
    final displayPath = 'Downloads/ProPcRemote/$fileName';
    items[uri] = (name: fileName, displayPath: displayPath, bytes: bytes);
    await File(sourcePath).delete();
    return PublicExportResult(path: uri, displayPath: displayPath, name: fileName);
  }

  @override
  Future<List<PublicDownloadEntry>> listPublicDownloads() async {
    return items.entries
        .map((e) => PublicDownloadEntry(
              path: e.key,
              displayPath: e.value.displayPath,
              name: e.value.name,
              sizeBytes: e.value.bytes.length,
              modified: '2026-12-13 23:00',
            ))
        .toList(growable: false);
  }

  @override
  Future<bool> exists(String path) async => items.containsKey(path);

  @override
  Future<int> length(String path) async => items[path]?.bytes.length ?? 0;

  @override
  Future<Uint8List> readBytes(String path) async =>
      items[path]?.bytes ?? Uint8List(0);

  @override
  Future<bool> delete(String path) async => items.remove(path) != null;

  @override
  Future<bool> copyToTempFile({
    required String uri,
    required String tempPath,
  }) async {
    final entry = items[uri];
    if (entry == null) return false;
    await File(tempPath).writeAsBytes(entry.bytes, flush: true);
    return true;
  }

  @override
  Future<bool> openPublicDownloadsFolder() async {
    openedFolder = true;
    return true;
  }
}

class _FakeNetGroup8 extends NetworkService {
  final List<String> sentQueries = [];
  String inboxReply = 'BLOCKED:FILES_DISABLED';
  String deleteReply = 'BLOCKED:SAFE_MODE';
  String openReply = 'BLOCKED:SAFE_MODE';
  String getReply = 'BLOCKED:SAFE_MODE';
  String chunkReply = 'ERROR:CHUNK_FAILED';
  String putChunkReply = 'ERROR:UPLOAD_REJECTED';

  @override
  NetworkState build() => const NetworkState(isConnected: true, connectedHost: 'Dev-PC');

  @override
  void sendRaw(String raw) {
    sentQueries.add('RAW:$raw');
  }

  @override
  Future<String?> sendQuery(String query, {Duration timeout = const Duration(seconds: 8)}) async {
    sentQueries.add('QUERY:$query');
    if (query == 'FILE:INBOX') return inboxReply;
    if (query == 'FILE:QUICK') return '[]';
    if (query.startsWith('FILE:LIST:')) return '[]';
    if (query.startsWith('FILE:DELETE:')) return deleteReply;
    if (query.startsWith('FILE:OPEN:')) return openReply;
    if (query.startsWith('FILE:GET:')) return getReply;
    if (query.startsWith('FILE:GETCHUNK:')) return chunkReply;
    if (query.startsWith('FILE:PUTCHUNK:')) return putChunkReply;
    return 'OK';
  }
}

void main() {
  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('propc_g8_mobile_');
  });

  tearDown(() async {
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  test('FilesViewModel guards inbox/delete/open/download errors, preserves PC tab breadcrumbs, and reuses upload transfer id on retry', () async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetGroup8();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        networkServiceProvider.overrideWith(() => fakeNet),
      ],
    );
    addTearDown(container.dispose);

    final vm = container.read(filesViewModelProvider.notifier);
    vm.setDownloadsDirOverrideForTest(tempDir);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // 1. Blocked FILE:INBOX must not pollute pcInboxPath
    expect(container.read(filesViewModelProvider).pcInboxPath, isNull);

    // 2. Switching PC -> Transfers -> PC preserves active PC breadcrumbs
    vm.openDrive('C:');
    vm.openFolder('Docs');
    expect(container.read(filesViewModelProvider).breadcrumbs, ['PC', 'C:', 'Docs']);
    vm.setTab(FilesTab.transfers);
    vm.setTab(FilesTab.pc);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(container.read(filesViewModelProvider).breadcrumbs, ['PC', 'C:', 'Docs']);

    // 3. deleteSelected preserves files when PC returns BLOCKED:SAFE_MODE
    const sampleFile = RemoteFileEntry(
      id: r'C:\Docs\secret.txt',
      name: 'secret.txt',
      type: FileType.document,
      size: '10 B',
      sizeBytes: 10,
      modified: 'Now',
      path: r'C:\Docs\secret.txt',
    );
    vm.seedFilesForTest([sampleFile]);
    vm.toggleMultiSelect(sampleFile.id);
    final delErr = await vm.deleteSelected();
    expect(delErr, isNotNull);
    expect(container.read(filesViewModelProvider).currentFolderFiles, hasLength(1));

    // 4. openFile uses correlated query and blocks adding to recentFiles when BLOCKED
    final openErr = await vm.openFile(sampleFile.id);
    expect(openErr, 'BLOCKED:SAFE_MODE');
    expect(fakeNet.sentQueries, contains('QUERY:FILE:OPEN:${sampleFile.path}'));
    expect(container.read(filesViewModelProvider).recentFiles, isEmpty);

    // 5. Zero-byte and chunked downloads fail cleanly on BLOCKED:/ERROR: instead of base64Decode crash
    const zeroFile = RemoteFileEntry(
      id: r'C:\Docs\zero.txt',
      name: 'zero.txt',
      type: FileType.document,
      size: '0 B',
      sizeBytes: 0,
      modified: 'Now',
      path: r'C:\Docs\zero.txt',
    );
    final resZero = await vm.downloadPcFile(zeroFile);
    expect(resZero, isNull);
    expect(container.read(filesViewModelProvider).transfers.first.state, TransferState.failed);

    final resChunk = await vm.downloadPcFile(sampleFile);
    expect(resChunk, isNull);
    expect(container.read(filesViewModelProvider).transfers.first.state, TransferState.failed);
    expect(container.read(filesViewModelProvider).transfers.first.errorMessage, contains('CHUNK_FAILED'));

    // 6. retryTransfer on failed upload reuses existing transfer id (no duplicate transfer cards)
    final localSrc = File('${tempDir.path}/upload_retry.txt');
    await localSrc.writeAsString('abc');
    await vm.uploadLocalFileToPc(localSrc, 'upload_retry.txt');
    final uploadItemsBefore = container
        .read(filesViewModelProvider)
        .transfers
        .where((t) => t.fileName == 'upload_retry.txt')
        .toList();
    expect(uploadItemsBefore, hasLength(1));
    await vm.retryTransfer(uploadItemsBefore.first.id);
    final uploadItemsAfter = container
        .read(filesViewModelProvider)
        .transfers
        .where((t) => t.fileName == 'upload_retry.txt')
        .toList();
    expect(uploadItemsAfter, hasLength(1));
    expect(uploadItemsAfter.first.id, uploadItemsBefore.first.id);
  });

  testWidgets('TransferCard hides Pause/Cancel while verifying and hides Retry when declined', (tester) async {
    const verifyingItem = FileTransferItem(
      id: 't_verify',
      fileName: 'iso.zip',
      isUpload: true,
      totalSize: '10 MB',
      totalBytes: 1000,
      progress: 1.0,
      speed: 'Verifying SHA-256…',
      state: TransferState.verifying,
    );
    const declinedItem = FileTransferItem(
      id: 't_declined',
      fileName: 'decline.pdf',
      isUpload: false,
      totalSize: '1 MB',
      totalBytes: 500,
      progress: 0.0,
      speed: 'Declined',
      state: TransferState.declined,
      sourcePath: r'C:\Docs\decline.pdf',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Scaffold(
          body: Column(
            children: [
              TransferCard(
                transfer: verifyingItem,
                onPauseResume: () {},
                onCancel: () {},
              ),
              TransferCard(
                transfer: declinedItem,
                onPauseResume: () {},
                onCancel: () {},
                onRetry: () {},
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.pause_rounded), findsNothing);
    expect(find.byIcon(Icons.close_rounded), findsNothing);
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
  });

  test('FilesViewModel exports downloaded file to PublicDownloadsPort, lists displayPath, and supports re-uploading content URI', () async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetGroup8()
      ..inboxReply = r'C:\Users\Dev\Downloads\ProPcRemote'
      ..chunkReply = base64Encode(utf8.encode('hello world'))
      ..putChunkReply = 'OK';
    final fakePublic = _FakePublicDownloadsGroup8();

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

    const remoteFile = RemoteFileEntry(
      id: r'C:\Docs\hello.txt',
      name: 'hello.txt',
      type: FileType.document,
      size: '11 B',
      sizeBytes: 11,
      modified: 'Now',
      path: r'C:\Docs\hello.txt',
    );
    final saved = await vm.downloadPcFile(remoteFile);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(saved, 'content://media/external/downloads/1');
    final phoneFiles = container.read(filesViewModelProvider).phoneFiles;
    expect(phoneFiles, hasLength(1));
    expect(phoneFiles.first.path, 'content://media/external/downloads/1');
    expect(phoneFiles.first.displayPath, 'Downloads/ProPcRemote/hello.txt');

    final transfer = container.read(filesViewModelProvider).transfers.first;
    expect(transfer.savedDisplayPath, 'Downloads/ProPcRemote/hello.txt');

    final uploaded = await vm.uploadLocalFileToPc(phoneFiles.first.path, phoneFiles.first.name);
    expect(uploaded, isTrue);

    expect(await vm.openPublicDownloadsFolder(), isTrue);
    expect(fakePublic.openedFolder, isTrue);
  });

  test('FilesViewModel removes cancelled transfers immediately instead of keeping cancelled cards', () async {
    final prefs = await SharedPreferences.getInstance();
    final fakeNet = _FakeNetGroup8();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        networkServiceProvider.overrideWith(() => fakeNet),
      ],
    );
    addTearDown(container.dispose);

    final vm = container.read(filesViewModelProvider.notifier);
    vm.seedTransfersForTest([
      const FileTransferItem(
        id: 't_cancel_1',
        fileName: 'big_movie.mkv',
        isUpload: true,
        totalSize: '500 MB',
        totalBytes: 500 * 1024 * 1024,
        progress: 0.25,
        speed: '12 MB/s',
        state: TransferState.transferring,
        sourcePath: r'/tmp/big_movie.mkv',
      ),
      const FileTransferItem(
        id: 't_keep_1',
        fileName: 'keep.txt',
        isUpload: false,
        totalSize: '1 KB',
        totalBytes: 1024,
        progress: 0.5,
        speed: '1 MB/s',
        state: TransferState.transferring,
      ),
    ]);

    vm.cancelTransfer('t_cancel_1');
    final transfers = container.read(filesViewModelProvider).transfers;
    expect(transfers.map((t) => t.id), ['t_keep_1']);
  });
}
