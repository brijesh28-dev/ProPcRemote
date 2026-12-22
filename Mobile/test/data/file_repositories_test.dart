import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:remote_app/core/protocol/remote_result.dart';
import 'package:remote_app/core/services/public_downloads_port.dart';
import 'package:remote_app/data/repositories/pc_file_repository.dart';
import 'package:remote_app/data/repositories/phone_file_repository.dart';

class _FakePublicDownloadsPort implements PublicDownloadsPort {
  final Map<String, ({String name, String displayPath, Uint8List bytes, String modified})>
      entries = {};
  int nextId = 1;
  bool failExport = false;
  bool openedFolder = false;

  @override
  Future<PublicExportResult?> exportToPublicDownloads({
    required String sourcePath,
    required String fileName,
  }) async {
    if (failExport) return null;
    final bytes = await File(sourcePath).readAsBytes();
    final uri = 'content://media/external/downloads/${nextId++}';
    final displayPath = 'Downloads/ProPcRemote/$fileName';
    entries[uri] = (
      name: fileName,
      displayPath: displayPath,
      bytes: bytes,
      modified: '2026-12-13 23:00',
    );
    await File(sourcePath).delete();
    return PublicExportResult(path: uri, displayPath: displayPath, name: fileName);
  }

  @override
  Future<List<PublicDownloadEntry>> listPublicDownloads() async {
    return entries.entries
        .map((e) => PublicDownloadEntry(
              path: e.key,
              displayPath: e.value.displayPath,
              name: e.value.name,
              sizeBytes: e.value.bytes.length,
              modified: e.value.modified,
            ))
        .toList(growable: false);
  }

  @override
  Future<bool> exists(String path) async => entries.containsKey(path);

  @override
  Future<int> length(String path) async => entries[path]?.bytes.length ?? 0;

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

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('propc_repo_test_');
  });

  tearDown(() async {
    try {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  test('PhoneFileRepository scans local files, skips .propc.part, resolves unique names, and computes SHA-256', () async {
    final repo = PhoneFileRepository(downloadsDirOverride: tempDir);
    await File('${tempDir.path}/alpha.txt').writeAsString('hello');
    await File('${tempDir.path}/skip.bin.propc.part').writeAsString('temp');

    final files = await repo.listDownloads();
    expect(files, hasLength(1));
    expect(files.first.name, 'alpha.txt');

    final unique = await repo.resolveUniqueFile('alpha.txt');
    expect(unique.path, endsWith('alpha (1).txt'));

    final sha = await repo.computeSha256Hex('${tempDir.path}/alpha.txt');
    expect(sha, '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824');
  });

  test('PhoneFileRepository sanitizes untrusted filenames against path traversal', () {
    expect(PhoneFileRepository.sanitizeFileName('../../etc/passwd'), 'passwd');
    expect(PhoneFileRepository.sanitizeFileName(r'..\..\secret\doc.pdf'), 'doc.pdf');
    expect(PhoneFileRepository.sanitizeFileName('bad:name*?.txt'), 'bad_name__.txt');
    expect(PhoneFileRepository.sanitizeFileName('..'), 'download');
    expect(PhoneFileRepository.sanitizeFileName('   '), 'download');
  });

  test('PhoneFileRepository exports to public downloads, lists, reads, materializes, and deletes content URIs', () async {
    final fakePort = _FakePublicDownloadsPort();
    final repo = PhoneFileRepository(
      publicDownloadsPort: fakePort,
      stagingDirOverride: tempDir,
    );
    final staged = File('${tempDir.path}/report.pdf');
    await staged.writeAsBytes([1, 2, 3, 4]);

    final exported = await repo.exportDownloadedFile(staged, '../sub/report.pdf');
    expect(exported.path, startsWith('content://'));
    expect(exported.displayPath, 'Downloads/ProPcRemote/report.pdf');
    expect(await staged.exists(), isFalse);

    final listed = await repo.listDownloads();
    expect(listed, hasLength(1));
    expect(listed.first.path, exported.path);
    expect(listed.first.displayPath, 'Downloads/ProPcRemote/report.pdf');
    expect(listed.first.sizeBytes, 4);

    expect(await repo.fileExists(exported.path), isTrue);
    expect(await repo.fileLength(exported.path), 4);
    expect(await repo.readBytes(exported.path), orderedEquals([1, 2, 3, 4]));

    final materialized = await repo.materializeReadablePath(exported.path);
    expect(materialized.path, isNot(startsWith('content://')));
    expect(await File(materialized.path).readAsBytes(), orderedEquals([1, 2, 3, 4]));
    await materialized.cleanup();
    expect(await File(materialized.path).exists(), isFalse);

    await repo.deleteFiles([exported.path]);
    expect(await repo.fileExists(exported.path), isFalse);
    expect(await repo.listDownloads(), isEmpty);
  });

  test('PhoneFileRepository keeps staged file as fallback if public downloads export fails', () async {
    final fakePort = _FakePublicDownloadsPort()..failExport = true;
    final repo = PhoneFileRepository(
      publicDownloadsPort: fakePort,
      stagingDirOverride: tempDir,
    );
    final staged = File('${tempDir.path}/fallback.txt');
    await staged.writeAsString('safe');

    final exported = await repo.exportDownloadedFile(staged, 'fallback.txt');
    expect(exported.path, staged.path);
    expect(await staged.exists(), isTrue);
  });

  test('PcFileRepository maps BLOCKED/ERROR replies into typed RemoteFailure objects', () async {
    final repo = PcFileRepository(
      sendQuery: (q, {Duration timeout = const Duration(seconds: 8)}) async {
        if (q.startsWith('FILE:OPEN:')) return 'BLOCKED:SAFE_MODE';
        if (q.startsWith('FILE:LIST:')) return '[{"name":"notes.txt","type":"file","sizeBytes":12,"modified":"2026-12-13","path":"C:\\\\notes.txt"}]';
        return 'OK';
      },
    );

    final openRes = await repo.openFile(r'C:\bad.exe');
    expect(openRes, isA<RemoteFailureResult<void>>());
    expect((openRes as RemoteFailureResult<void>).failure, isA<SafeModeBlockedFailure>());

    final listRes = await repo.listDirectory(r'C:\', favoritePaths: {r'C:\notes.txt'});
    expect(listRes, isA<RemoteSuccess<List<RemoteFileDto>>>());
    final items = (listRes as RemoteSuccess<List<RemoteFileDto>>).value;
    expect(items, hasLength(1));
    expect(items.first.isFavorite, isTrue);
  });
}
