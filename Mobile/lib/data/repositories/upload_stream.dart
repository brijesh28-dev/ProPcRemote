import 'dart:math' as math;
import 'dart:typed_data';

const maxPcUploadBytes = 16 * 1024 * 1024 * 1024;

/// One sequential reader, bounded outstanding writes. Offset zero must be
/// acknowledged first because it initializes the receiver's partial file.
Future<bool> streamUpload({
  required int total,
  required int start,
  bool skipPrefix = false,
  required int chunk,
  required int depth,
  required Future<bool> Function() cancelled,
  required Future<Uint8List> Function(int) read,
  required Future<String?> Function(int, Uint8List) send,
  required void Function(int) progress,
}) async {
  final pending = <Future<void>>[];
  String? failure;
  Future<void> write(int offset, Uint8List data) async {
    try {
      final response = await send(offset, data);
      if (response != 'OK') {
        failure ??= response ?? 'Upload failed';
      } else {
        progress(data.length);
      }
    } catch (e) {
      failure ??= e.toString();
    }
  }

  var offset = skipPrefix ? start : 0;
  try {
    while (total <= 0 || offset < total) {
      if (await cancelled()) return false;
      if (failure != null) throw StateError(failure!);
      final count = total > 0 ? math.min(chunk, total - offset) : chunk;
      final bytes = await read(count);
      if (total > 0 && bytes.length != count) {
        throw StateError('File ended before its reported size');
      }
      if (offset + bytes.length > maxPcUploadBytes) {
        throw StateError('PC supports files up to 16 GiB');
      }
      if (bytes.isEmpty && offset > 0) break;
      // Read through the resumed prefix so the digest covers the whole file.
      if (offset >= start) {
        if (await cancelled()) return false;
        if (failure != null) throw StateError(failure!);
        pending.add(write(offset, bytes));
        if (offset == 0 || pending.length >= depth) {
          await pending.removeAt(0);
        }
      }
      offset += bytes.length;
      if (bytes.length < count) break;
    }
  } finally {
    await Future.wait(pending);
  }
  if (failure != null) throw StateError(failure!);
  return true;
}
