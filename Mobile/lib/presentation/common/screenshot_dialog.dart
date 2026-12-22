import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/services/network_service.dart';
import '../../core/theme/app_colors.dart';

Future<void> showPcScreenshotDialog(BuildContext context, WidgetRef ref) async {
  final net = ref.read(networkServiceProvider.notifier);
  if (!ref.read(networkServiceProvider).isConnected) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Connect to PC before capturing screenshot')),
    );
    return;
  }
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(content: Text('Capturing PC screen…')),
  );
  final b64 = await net.sendQuery(
    'GET:SCREENSHOT',
    timeout: const Duration(seconds: 10),
  );
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).clearSnackBars();

  if (b64 == null || b64.isEmpty || b64.startsWith('ERROR:') || b64.startsWith('BLOCKED:')) {
    final msg = (b64 != null && b64.startsWith('BLOCKED:'))
        ? 'Screenshot blocked by PC policy ($b64)'
        : 'Failed to capture screenshot';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    return;
  }

  late final Uint8List bytes;
  try {
    bytes = base64Decode(b64);
  } catch (_) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Invalid screenshot data from PC')),
    );
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (ctx) {
      final p = ctx.palette;
      return Dialog(
        backgroundColor: p.surface,
        insetPadding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'PC Screen Capture',
                    style: TextStyle(
                      color: p.textPrimary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx),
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
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      );
    },
  );
}
