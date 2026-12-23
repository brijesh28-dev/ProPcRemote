import 'dart:io';
import 'package:flutter/services.dart';

/// A content URI is opened once. The native reader hashes the same bytes it
/// sends, including any prefix skipped by a resumed upload.
class AndroidUpload {
  static const _channel = MethodChannel('com.propc.remote/files');
  final String _key;
  AndroidUpload._(this._key);

  static bool get available => Platform.isAndroid;

  static bool supports(String path) =>
      Platform.isAndroid && path.startsWith('content://');

  static Future<String?> pick() => _channel.invokeMethod<String>('pickUpload');

  static Future<String> name(String uri) async {
    final raw = await _channel.invokeMethod<String>('uploadName', {'uri': uri});
    final safe = (raw ?? '')
        .replaceAll(RegExp(r'[\x00-\x1f<>:"/\\|?*]'), '_')
        .trim();
    return safe.isEmpty || safe == '.' || safe == '..' ? 'shared_file' : safe;
  }

  static Future<AndroidUpload> open(String uri) async {
    final key = await _channel.invokeMethod<String>('openUpload', {'uri': uri});
    return AndroidUpload._(key!);
  }

  Future<Uint8List> read(int count) async => (await _channel
      .invokeMethod<Uint8List>('readUpload', {'key': _key, 'count': count}))!;

  Future<String?> finish() =>
      _channel.invokeMethod<String>('finishUpload', {'key': _key});

  Future<void> close() =>
      _channel.invokeMethod<void>('closeUpload', {'key': _key});

  static Future<int> clearCache(List<String> keep) async =>
      await _channel.invokeMethod<int>('clearUploadCache', {'keep': keep}) ?? 0;
}
