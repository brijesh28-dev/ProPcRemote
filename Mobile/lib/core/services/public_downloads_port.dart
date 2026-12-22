import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

@immutable
class PublicExportResult {
  final String path;
  final String displayPath;
  final String name;

  const PublicExportResult({
    required this.path,
    required this.displayPath,
    required this.name,
  });
}

@immutable
class PublicDownloadEntry {
  final String path;
  final String displayPath;
  final String name;
  final int sizeBytes;
  final String modified;

  const PublicDownloadEntry({
    required this.path,
    required this.displayPath,
    required this.name,
    required this.sizeBytes,
    required this.modified,
  });
}

abstract interface class PublicDownloadsPort {
  Future<PublicExportResult?> exportToPublicDownloads({
    required String sourcePath,
    required String fileName,
  });

  Future<List<PublicDownloadEntry>> listPublicDownloads();

  Future<bool> exists(String path);

  Future<int> length(String path);

  Future<Uint8List> readBytes(String path);

  Future<bool> delete(String path);

  Future<bool> copyToTempFile({
    required String uri,
    required String tempPath,
  });

  Future<bool> openPublicDownloadsFolder();
}

class MethodChannelPublicDownloadsPort implements PublicDownloadsPort {
  static const MethodChannel _channel = MethodChannel('com.propc.remote/files');

  @override
  Future<PublicExportResult?> exportToPublicDownloads({
    required String sourcePath,
    required String fileName,
  }) async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'exportToPublicDownloads',
        {
          'sourcePath': sourcePath,
          'fileName': fileName,
        },
      );
      if (raw == null) return null;
      final path = raw['path'] as String?;
      final displayPath = raw['displayPath'] as String?;
      final name = raw['name'] as String?;
      if (path == null || path.isEmpty) return null;
      return PublicExportResult(
        path: path,
        displayPath: displayPath ?? path,
        name: name ?? fileName,
      );
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<PublicDownloadEntry>> listPublicDownloads() async {
    try {
      final rawList = await _channel.invokeListMethod<dynamic>('listPublicDownloads');
      if (rawList == null) return const [];
      final out = <PublicDownloadEntry>[];
      for (final item in rawList) {
        if (item is! Map) continue;
        final path = item['path'] as String?;
        final name = item['name'] as String?;
        if (path == null || name == null) continue;
        out.add(
          PublicDownloadEntry(
            path: path,
            displayPath: (item['displayPath'] as String?) ?? path,
            name: name,
            sizeBytes: (item['sizeBytes'] as num?)?.toInt() ?? 0,
            modified: (item['modified'] as String?) ?? '',
          ),
        );
      }
      return out;
    } on MissingPluginException {
      return const [];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<bool> exists(String path) async {
    try {
      final res = await _channel.invokeMethod<bool>('fileExists', {'path': path});
      return res ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<int> length(String path) async {
    try {
      final res = await _channel.invokeMethod<int>('fileLength', {'path': path});
      return res ?? 0;
    } on MissingPluginException {
      return 0;
    } catch (_) {
      return 0;
    }
  }

  @override
  Future<Uint8List> readBytes(String path) async {
    try {
      final res = await _channel.invokeMethod<Uint8List>('readFileBytes', {'path': path});
      return res ?? Uint8List(0);
    } on MissingPluginException {
      return Uint8List(0);
    } catch (_) {
      return Uint8List(0);
    }
  }

  @override
  Future<bool> delete(String path) async {
    try {
      final res = await _channel.invokeMethod<bool>('deleteFile', {'path': path});
      return res ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> copyToTempFile({
    required String uri,
    required String tempPath,
  }) async {
    try {
      final res = await _channel.invokeMethod<bool>(
        'copyToTempFile',
        {'uri': uri, 'tempPath': tempPath},
      );
      return res ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openPublicDownloadsFolder() async {
    try {
      final res = await _channel.invokeMethod<bool>('openPublicDownloadsFolder');
      return res ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }
}
