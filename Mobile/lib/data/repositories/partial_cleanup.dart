import 'dart:io';

/// Only discard a staging file reserved for this transfer in the app's
/// download directory. A restored path may be stale or point elsewhere.
Future<void> removeTransferPartial(
  Directory dir,
  String path,
  String id,
) async {
  final file = File(path);
  final safeId = id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  if (safeId.isEmpty || file.parent.absolute.path != dir.absolute.path) return;
  final suffix = RegExp(
    '\\.$safeId'
    r'(?:\.\d+)?\.propc\.part$',
  );
  if (!suffix.hasMatch(file.uri.pathSegments.last)) return;
  if (await FileSystemEntity.type(path, followLinks: false) ==
      FileSystemEntityType.file) {
    await file.delete();
  }
}
