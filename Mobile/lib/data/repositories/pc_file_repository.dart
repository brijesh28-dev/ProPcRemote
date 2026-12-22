import 'dart:convert';
import '../../core/models/protocol_models.dart';
import '../../core/protocol/remote_result.dart';

class RemoteFileDto {
  final String name;
  final bool isFolder;
  final int sizeBytes;
  final String modified;
  final String path;
  final bool isFavorite;

  const RemoteFileDto({
    required this.name,
    required this.isFolder,
    required this.sizeBytes,
    required this.modified,
    required this.path,
    this.isFavorite = false,
  });
}

typedef SendWireQuery = Future<String?> Function(String query, {Duration timeout});

/// Repository mediating remote PC filesystem queries and mutations behind typed [RemoteResult]s.
class PcFileRepository {
  final SendWireQuery _sendQuery;

  const PcFileRepository({required SendWireQuery sendQuery}) : _sendQuery = sendQuery;

  Future<RemoteResult<String>> fetchInboxPath() async {
    final res = RemoteResult.fromWireResponse(await _sendQuery('FILE:INBOX'));
    if (res is RemoteSuccess<String> && res.value.trim().isEmpty) {
      return const RemoteFailureResult<String>(RemoteCommandError('EMPTY', 'PC inbox unavailable'));
    }
    return res is RemoteSuccess<String> ? RemoteSuccess<String>(res.value.trim()) : res;
  }

  Future<List<PcQuickFolder>> fetchQuickFolders() async {
    final rsp = await _sendQuery('FILE:QUICK');
    if (rsp == null || !rsp.trim().startsWith('[')) return const [];
    try {
      final raw = jsonDecode(rsp) as List<dynamic>;
      return raw
          .whereType<Map<String, dynamic>>()
          .map(PcQuickFolder.fromJson)
          .where((q) => q.path.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<RemoteResult<List<RemoteFileDto>>> listDirectory(
    String pcPath, {
    Set<String> favoritePaths = const {},
  }) async {
    final res = RemoteResult.fromWireResponse(await _sendQuery('FILE:LIST:$pcPath'));
    if (res is RemoteFailureResult<String>) {
      return RemoteFailureResult<List<RemoteFileDto>>(res.failure);
    }
    final rawJson = (res as RemoteSuccess<String>).value;
    if (rawJson.isEmpty || rawJson == '[]') {
      return const RemoteSuccess<List<RemoteFileDto>>([]);
    }
    try {
      final decoded = jsonDecode(rawJson) as List<dynamic>;
      final items = decoded.whereType<Map<String, dynamic>>().map((item) {
        final name = item['name'] as String? ?? 'Unknown';
        final typeStr = item['type'] as String? ?? 'file';
        final fullPath = item['path'] as String? ?? '$pcPath\\$name';
        return RemoteFileDto(
          name: name,
          isFolder: typeStr == 'folder',
          sizeBytes: (item['sizeBytes'] as num?)?.toInt() ?? 0,
          modified: item['modified'] as String? ?? '',
          path: fullPath,
          isFavorite: favoritePaths.contains(fullPath),
        );
      }).toList(growable: false);
      return RemoteSuccess<List<RemoteFileDto>>(items);
    } catch (e) {
      return RemoteFailureResult<List<RemoteFileDto>>(RemoteCommandError('JSON', '$e'));
    }
  }

  Future<RemoteResult<void>> deleteFile(String pcPath) async {
    final res = RemoteResult.fromWireResponse(await _sendQuery('FILE:DELETE:$pcPath'));
    return switch (res) {
      RemoteSuccess<String>(:final value) when value == 'OK' => const RemoteSuccess<void>(null),
      RemoteSuccess<String>(:final value) =>
        RemoteFailureResult<void>(RemoteCommandError(value, value)),
      RemoteFailureResult<String>(:final failure) => RemoteFailureResult<void>(failure),
    };
  }

  Future<RemoteResult<void>> renameFile(String oldPath, String newPath) async {
    final res = RemoteResult.fromWireResponse(await _sendQuery('FILE:RENAME:$oldPath|$newPath'));
    return switch (res) {
      RemoteSuccess<String>(:final value) when value == 'OK' => const RemoteSuccess<void>(null),
      RemoteSuccess<String>(:final value) =>
        RemoteFailureResult<void>(RemoteCommandError(value, value)),
      RemoteFailureResult<String>(:final failure) => RemoteFailureResult<void>(failure),
    };
  }

  Future<RemoteResult<void>> createFolder(String pcPath) async {
    final res = RemoteResult.fromWireResponse(await _sendQuery('FILE:MKDIR:$pcPath'));
    return switch (res) {
      RemoteSuccess<String>(:final value) when value == 'OK' => const RemoteSuccess<void>(null),
      RemoteSuccess<String>(:final value) =>
        RemoteFailureResult<void>(RemoteCommandError(value, value)),
      RemoteFailureResult<String>(:final failure) => RemoteFailureResult<void>(failure),
    };
  }

  Future<RemoteResult<void>> openFile(String pcPath) async {
    final res = RemoteResult.fromWireResponse(await _sendQuery('FILE:OPEN:$pcPath'));
    return switch (res) {
      RemoteSuccess<String>(:final value) when value == 'OK' => const RemoteSuccess<void>(null),
      RemoteSuccess<String>(:final value) =>
        RemoteFailureResult<void>(RemoteCommandError(value, value)),
      RemoteFailureResult<String>(:final failure) => RemoteFailureResult<void>(failure),
    };
  }
}
