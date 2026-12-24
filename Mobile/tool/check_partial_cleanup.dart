import 'dart:io';
import 'package:remote_app/data/repositories/partial_cleanup.dart';

Future<void> main() async {
  final root = await Directory.systemTemp.createTemp('transfer-test');
  try {
    final dir = await Directory('${root.path}/downloads').create();
    final movie = await File('${dir.path}/movie.mp4').create();
    final outside = await File(
      '${root.path}/movie.mp4.dl1.propc.part',
    ).create();
    final part = await File('${dir.path}/movie.mp4.dl1.1.propc.part').create();
    final other = await File('${dir.path}/movie.mp4.dl2.propc.part').create();
    for (final file in [movie, outside, other, part, part]) {
      await removeTransferPartial(dir, file.path, 'dl1');
    }
    if (await part.exists() ||
        !await movie.exists() ||
        !await outside.exists() ||
        !await other.exists()) {
      throw StateError('Incorrect cancellation cleanup');
    }
  } finally {
    await root.delete(recursive: true);
  }
}
