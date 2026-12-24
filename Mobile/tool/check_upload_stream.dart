import 'dart:typed_data';
import 'package:remote_app/data/repositories/upload_stream.dart';

Future<void> main() async {
  for (final size in [0, 1, 8, 9, 33, 128]) {
    for (final start in [0, if (size > 8) 8]) {
      var cursor = 0;
      final sent = <int>[];
      await streamUpload(
        total: size,
        start: start,
        chunk: 8,
        depth: 3,
        cancelled: () async => false,
        read: (n) async => Uint8List.fromList(
          List.generate(size == 0 ? 0 : n, (_) => cursor++),
        ),
        send: (offset, bytes) async {
          if (offset != start + sent.length) throw StateError('offset');
          sent.addAll(bytes);
          return 'OK';
        },
        progress: (_) {},
      );
      if (cursor != size ||
          sent.length != size - start ||
          sent.asMap().entries.any((e) => e.value != start + e.key)) {
        throw StateError('incorrect bytes');
      }
    }
  }
  for (final mode in ['unknown', 'cancel', 'short', 'failure']) {
    var sent = 0;
    try {
      final ok = await streamUpload(
        total: mode == 'unknown' ? 0 : 32,
        start: 0,
        chunk: 8,
        depth: 2,
        cancelled: () async => mode == 'cancel',
        read: (n) async => Uint8List(
          mode == 'short'
              ? 0
              : mode == 'unknown'
              ? 3
              : n,
        ),
        send: (_, bytes) async {
          sent += bytes.length;
          return mode == 'failure' ? 'ERR' : 'OK';
        },
        progress: (_) {},
      );
      if (mode == 'cancel' && !ok && sent == 0) continue;
      if (mode == 'unknown' && ok && sent == 3) continue;
    } on StateError {
      if (mode == 'short' || mode == 'failure') continue;
    }
    throw Exception(mode);
  }
  var active = 0;
  var peak = 0;
  var firstAck = false;
  var acknowledged = 0;
  await streamUpload(
    total: 256,
    start: 0,
    chunk: 8,
    depth: 4,
    cancelled: () async => false,
    read: (count) async => Uint8List(count),
    send: (offset, data) async {
      if (offset != 0 && !firstAck) throw StateError('Receiver not ready');
      active++;
      if (active > peak) peak = active;
      await Future<void>.delayed(Duration(milliseconds: offset % 3 + 1));
      if (offset == 0) firstAck = true;
      active--;
      return 'OK';
    },
    progress: (count) => acknowledged += count,
  );
  if (active != 0 || peak != 4 || acknowledged != 256) {
    throw StateError('Unexpected upload concurrency or outstanding writes');
  }
}
