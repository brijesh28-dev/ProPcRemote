import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/services/network_service.dart';
import '../../core/theme/app_colors.dart';

Future<bool> showPcScreenshotDialog(BuildContext context, WidgetRef ref) async {
  final net = ref.read(networkServiceProvider.notifier);
  if (!ref.read(networkServiceProvider).isConnected) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Connect to PC before capturing screenshot')),
    );
    return false;
  }
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(content: Text('Capturing PC screen snapshot…')),
  );
  final initialBytes = await _fetchScreenshotBytes(context, net);
  if (initialBytes == null) return false;
  if (!context.mounted) return true;

  await showDialog<void>(
    context: context,
    builder: (ctx) => _ScreenshotSnapshotDialog(
      initialBytes: initialBytes,
      onRefresh: () => _fetchScreenshotBytes(ctx, net),
    ),
  );
  return true;
}

Future<Uint8List?> _fetchScreenshotBytes(BuildContext context, NetworkService net) async {
  final b64 = await net.sendQuery(
    'GET:SCREENSHOT',
    timeout: const Duration(seconds: 10),
  );
  if (!context.mounted) return null;
  ScaffoldMessenger.of(context).clearSnackBars();

  if (b64 == null || b64.isEmpty || b64.startsWith('ERROR:') || b64.startsWith('BLOCKED:')) {
    final msg = (b64 != null && b64.startsWith('BLOCKED:'))
        ? 'Screenshot blocked by PC policy ($b64)'
        : 'Failed to capture screenshot';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    return null;
  }

  try {
    return base64Decode(b64);
  } catch (_) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Invalid screenshot data from PC')),
    );
    return null;
  }
}

class _ScreenshotSnapshotDialog extends StatefulWidget {
  final Uint8List initialBytes;
  final Future<Uint8List?> Function() onRefresh;

  const _ScreenshotSnapshotDialog({
    required this.initialBytes,
    required this.onRefresh,
  });

  @override
  State<_ScreenshotSnapshotDialog> createState() => _ScreenshotSnapshotDialogState();
}

class _ScreenshotSnapshotDialogState extends State<_ScreenshotSnapshotDialog> {
  late Uint8List _bytes;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _bytes = widget.initialBytes;
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      final next = await widget.onRefresh();
      if (mounted && next != null) {
        setState(() => _bytes = next);
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Dialog(
      backgroundColor: p.surface,
      insetPadding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'PC Screen Snapshot',
                        style: TextStyle(
                          color: p.textPrimary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        'Single frame — tap refresh to update',
                        style: TextStyle(color: p.textMuted, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh snapshot',
                  onPressed: _refreshing ? null : _refresh,
                  icon: _refreshing
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: p.primary),
                        )
                      : Icon(Icons.refresh_rounded, color: p.textSecondary),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(Icons.close_rounded, color: p.textSecondary),
                ),
              ],
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 420),
            child: InteractiveViewer(
              minScale: 0.8,
              maxScale: 4.0,
              child: Image.memory(_bytes, fit: BoxFit.contain),
            ),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }
}
