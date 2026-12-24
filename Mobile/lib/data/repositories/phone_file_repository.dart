import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart' as crypto_pkg;
import 'package:path_provider/path_provider.dart';
import '../../core/services/public_downloads_port.dart';
import 'partial_cleanup.dart';

class PhoneSavedFileDto {
  final String name;
  final int sizeBytes;
  final String modified;
  final String path;
  final String? displayPath;

  const PhoneSavedFileDto({
    required this.name,
    required this.sizeBytes,
    required this.modified,
    required this.path,
    this.displayPath,
  });
}

/// Streams and hashes [filePath] inside a background [Isolate] using a constant-size
/// read buffer so large multi-hundred-MB transfers never block the UI isolate.
Future<String> computeFileSha256Hex(String filePath, {int chunkBytes = 256 * 1024}) {
  return Isolate.run(() async {
    final raf = File(filePath).openSync(mode: FileMode.read);
    try {
      final sink = crypto_pkg.Sha256().newHashSink();
      while (true) {
        final chunk = raf.readSync(chunkBytes);
        if (chunk.isEmpty) break;
        sink.add(chunk);
      }
      sink.close();
      final digest = await sink.hash();
      return digest.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    } finally {
      raf.closeSync();
    }
  });
}

/// Repository encapsulating all phone-local filesystem I/O and Isolate SHA-256 hashing
/// so presentation ViewModels stay free of `dart:io` and `dart:isolate`.
class PhoneFileRepository {
  Directory? _downloadsDirOverride;
  Directory? _stagingDirOverride;
  final PublicDownloadsPort? _publicDownloadsPort;
  final bool? _isIOSOverride;

  PhoneFileRepository({
    Directory? downloadsDirOverride,
    Directory? stagingDirOverride,
    PublicDownloadsPort? publicDownloadsPort,
    bool? isIOSOverride,
  })  : _downloadsDirOverride = downloadsDirOverride,
        _stagingDirOverride = stagingDirOverride,
        _publicDownloadsPort = publicDownloadsPort,
        _isIOSOverride = isIOSOverride;

  void setDownloadsDirOverride(Object? dirOrPath) {
    if (dirOrPath == null) {
      _downloadsDirOverride = null;
    } else if (dirOrPath is Directory) {
      _downloadsDirOverride = dirOrPath;
    } else if (dirOrPath is String) {
      _downloadsDirOverride = Directory(dirOrPath);
    }
  }

  void setStagingDirOverride(Object? dirOrPath) {
    if (dirOrPath == null) {
      _stagingDirOverride = null;
    } else if (dirOrPath is Directory) {
      _stagingDirOverride = dirOrPath;
    } else if (dirOrPath is String) {
      _stagingDirOverride = Directory(dirOrPath);
    }
  }

  static bool isContentUri(String path) => path.startsWith('content://');

  /// Strips directory traversal, path separators, and reserved filename characters.
  static String sanitizeFileName(String rawName) {
    final segments = rawName.split(RegExp(r'[/\\]+')).where((s) => s.isNotEmpty).toList();
    var base = segments.isEmpty ? '' : segments.last;
    base = base.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_').trim();
    while (base.endsWith('.')) {
      base = base.substring(0, base.length - 1).trim();
    }
    if (base.isEmpty || base == '.' || base == '..') {
      return 'download';
    }
    return base;
  }

  static String resolvePath(Object fileOrPath) {
    if (fileOrPath is String) return fileOrPath;
    if (fileOrPath is File) return fileOrPath.path;
    throw ArgumentError('Expected File or String path, got ${fileOrPath.runtimeType}');
  }

  static String resolveDefaultDeviceHostname() {
    final trimmed = Platform.localHostname.trim();
    if (trimmed.isEmpty) {
      if (Platform.isAndroid) return 'Android Device';
      if (Platform.isIOS) return 'iPhone';
      return 'Mobile Device';
    }
    return trimmed;
  }

  Future<Directory> resolveDownloadsDir() async {
    if (_downloadsDirOverride != null) return _downloadsDirOverride!;
    if (_stagingDirOverride != null) return _stagingDirOverride!;
    final isIos = _isIOSOverride ?? Platform.isIOS;
    if (isIos) {
      final docs = await getApplicationDocumentsDirectory();
      final sub = Directory('${docs.path}/ProPcRemote');
      await sub.create(recursive: true);
      return sub;
    }
    try {
      final dl = await getDownloadsDirectory();
      if (dl != null) {
        final sub = Directory('${dl.path}/ProPcRemote');
        await sub.create(recursive: true);
        return sub;
      }
    } catch (_) {}
    final docs = await getApplicationDocumentsDirectory();
    final sub = Directory('${docs.path}/ProPcRemote');
    await sub.create(recursive: true);
    return sub;
  }

  Future<File> resolveUniqueFile(String fileName) async {
    final dir = await resolveDownloadsDir();
    return uniqueFileInDir(dir, fileName);
  }

  Future<File> uniqueFileInDir(Directory dir, String fileName) async {
    final safeName = sanitizeFileName(fileName);
    final base = File('${dir.path}/$safeName');
    if (!await base.exists()) return base;
    final dot = safeName.lastIndexOf('.');
    final stem = dot > 0 ? safeName.substring(0, dot) : safeName;
    final ext = dot > 0 ? safeName.substring(dot) : '';
    for (int i = 1; i < 1000; i++) {
      final candidate = File('${dir.path}/$stem ($i)$ext');
      if (!await candidate.exists()) return candidate;
    }
    return base;
  }

  Future<void> discardPartial(String path, String id) async {
    try {
      await removeTransferPartial(await resolveDownloadsDir(), path, id);
    } catch (_) {
      // An active worker may already have closed and deleted its staging file.
    }
  }

  /// Creates a unique per-transfer staging path so simultaneous downloads of the same
  /// basename never collide on the same `.propc.part` file.
  Future<File> reserveStagingFile(Directory dir, String fileName, String transferId) async {
    final safeName = sanitizeFileName(fileName);
    final safeId = transferId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    var candidate = File('${dir.path}/$safeName.$safeId.propc.part');
    if (!await candidate.exists()) return candidate;
    for (int i = 1; i < 1000; i++) {
      candidate = File('${dir.path}/$safeName.$safeId.$i.propc.part');
      if (!await candidate.exists()) return candidate;
    }
    return candidate;
  }

  /// Exports a verified staged file into the OS public Downloads folder when
  /// supported, returning the final usable path and user-facing display path.
  /// Falls back to [stagedFile.path] if export is unavailable or fails.
  Future<({String path, String? displayPath})> exportDownloadedFile(
    File stagedFile,
    String fileName,
  ) async {
    final safeName = sanitizeFileName(fileName);
    if (_downloadsDirOverride == null && _publicDownloadsPort != null) {
      final exported = await _publicDownloadsPort.exportToPublicDownloads(
        sourcePath: stagedFile.path,
        fileName: safeName,
      );
      if (exported != null) {
        return (path: exported.path, displayPath: exported.displayPath);
      }
    }
    return (path: stagedFile.path, displayPath: null);
  }

  Future<List<PhoneSavedFileDto>> listDownloads() async {
    final files = <PhoneSavedFileDto>[];
    final seenPaths = <String>{};

    if (_downloadsDirOverride == null && _publicDownloadsPort != null) {
      final publicEntries = await _publicDownloadsPort.listPublicDownloads();
      for (final entry in publicEntries) {
        if (seenPaths.add(entry.path)) {
          files.add(
            PhoneSavedFileDto(
              name: entry.name,
              sizeBytes: entry.sizeBytes,
              modified: entry.modified,
              path: entry.path,
              displayPath: entry.displayPath,
            ),
          );
        }
      }
    }

    final dir = await resolveDownloadsDir();
    if (await dir.exists()) {
      final entities = await dir.list().toList();
      for (final e in entities) {
        if (e is File && !e.path.endsWith('.propc.part') && seenPaths.add(e.path)) {
          final stat = await e.stat();
          final name = e.uri.pathSegments.isNotEmpty ? e.uri.pathSegments.last : e.path;
          files.add(
            PhoneSavedFileDto(
              name: name,
              sizeBytes: stat.size,
              modified: stat.modified.toString().substring(0, 16),
              path: e.path,
            ),
          );
        }
      }
    }
    return files;
  }

  /// Deletes the requested phone paths and returns any paths that failed to delete.
  Future<List<String>> deleteFiles(Iterable<String> paths) async {
    final failed = <String>[];
    for (final p in paths) {
      try {
        if (isContentUri(p) && _publicDownloadsPort != null) {
          final ok = await _publicDownloadsPort.delete(p);
          if (!ok) failed.add(p);
        } else {
          final f = File(p);
          if (await f.exists()) {
            await f.delete();
            if (await f.exists()) failed.add(p);
          } else {
            failed.add(p);
          }
        }
      } catch (_) {
        failed.add(p);
      }
    }
    return failed;
  }

  Future<bool> fileExists(String path) async {
    if (isContentUri(path) && _publicDownloadsPort != null) {
      return _publicDownloadsPort.exists(path);
    }
    return File(path).exists();
  }

  Future<int> fileLength(String path) async {
    if (isContentUri(path) && _publicDownloadsPort != null) {
      return _publicDownloadsPort.length(path);
    }
    return File(path).length();
  }

  Future<Uint8List> readBytes(String path) async {
    if (isContentUri(path) && _publicDownloadsPort != null) {
      return _publicDownloadsPort.readBytes(path);
    }
    return File(path).readAsBytes();
  }

  Future<String> readText(String path) async {
    if (isContentUri(path) && _publicDownloadsPort != null) {
      final bytes = await _publicDownloadsPort.readBytes(path);
      return utf8.decode(bytes, allowMalformed: true);
    }
    return File(path).readAsString();
  }

  /// Ensures [path] is readable by `dart:io` [File] (copies Android `content://`
  /// URIs into a temporary file and returns a cleanup callback).
  Future<({String path, Future<void> Function() cleanup})> materializeReadablePath(
    String path,
  ) async {
    if (!isContentUri(path)) {
      return (path: path, cleanup: () async {});
    }
    final port = _publicDownloadsPort;
    if (port == null) {
      throw FileSystemException('PublicDownloadsPort required for content URI', path);
    }
    final tmpDir = await Directory.systemTemp.createTemp('propc_upload_');
    final tmpPath = '${tmpDir.path}/payload.bin';
    try {
      if (!await port.copyToTempFile(uri: path, tempPath: tmpPath)) {
        throw FileSystemException('Could not read content URI', path);
      }
    } catch (_) {
      try {
        await tmpDir.delete(recursive: true);
      } catch (_) {}
      rethrow;
    }
    return (
      path: tmpPath,
      cleanup: () async {
        try {
          if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
        } catch (_) {}
      },
    );
  }

  Future<bool> openPublicDownloadsFolder() async {
    if (_publicDownloadsPort == null) return false;
    return _publicDownloadsPort.openPublicDownloadsFolder();
  }

  Future<String> computeSha256Hex(String filePath, {int chunkBytes = 256 * 1024}) =>
      computeFileSha256Hex(filePath, chunkBytes: chunkBytes);
}
