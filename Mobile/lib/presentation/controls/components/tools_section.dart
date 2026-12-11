import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../controls_viewmodel.dart';

class ToolsSection extends ConsumerStatefulWidget {
  const ToolsSection({super.key});

  @override
  ConsumerState<ToolsSection> createState() => _ToolsSectionState();
}

class _ToolsSectionState extends ConsumerState<ToolsSection> {
  bool _capturing = false;

  Future<void> _showLiveScreenshot() async {
    if (_capturing) return;
    setState(() => _capturing = true);
    final b64 =
        await ref.read(controlsViewModelProvider.notifier).fetchScreenshotBase64();
    if (!mounted) return;
    setState(() => _capturing = false);

    if (b64 == null || b64.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not capture PC screenshot.')),
      );
      return;
    }

    Uint8List bytes;
    try {
      bytes = base64Decode(b64);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Invalid screenshot payload.')),
        );
      }
      return;
    }

    if (!mounted) return;
    final p = context.palette;
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: p.surface,
        insetPadding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Text(
                    'PC Screen Capture',
                    style: TextStyle(
                      color: p.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: Icon(Icons.close_rounded, color: p.textSecondary),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 420),
              child: InteractiveViewer(
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  Future<void> _syncFromPcClipboard() async {
    final text = await ref.read(controlsViewModelProvider.notifier).getClipboard();
    if (!mounted) return;
    final p = context.palette;
    if (text.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: text));
    }
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(
          'PC Clipboard',
          style: TextStyle(color: p.textPrimary, fontSize: 16),
        ),
        content: SelectableText(
          text.isEmpty ? '(Clipboard is empty)' : text,
          style: TextStyle(color: p.textSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Done', style: TextStyle(color: p.primary)),
          ),
        ],
      ),
    );
  }

  Future<void> _sendPhoneClipboardToPc() async {
    final data = await Clipboard.getData('text/plain');
    final text = data?.text;
    if (text == null || text.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Phone clipboard is empty.')),
        );
      }
      return;
    }
    final sanitized = text.replaceAll('\n', ' ').replaceAll('\r', '');
    final clipped =
        sanitized.length > 4000 ? sanitized.substring(0, 4000) : sanitized;
    ref.read(controlsViewModelProvider.notifier).sendRaw('KEY:TYPE:$clipped');
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sent phone clipboard text to PC.')),
      );
    }
  }

  Future<void> _showSysInfo() async {
    final info = await ref.read(controlsViewModelProvider.notifier).getSysInfo();
    if (!mounted) return;
    final p = context.palette;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(
          'PC Hardware & Session Info',
          style: TextStyle(color: p.textPrimary, fontSize: 16),
        ),
        content: SingleChildScrollView(
          child: SelectableText(
            info,
            style: TextStyle(
              color: p.textSecondary,
              fontFamily: 'monospace',
              fontSize: 12,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Close', style: TextStyle(color: p.primary)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'SCREEN & CLIPBOARD',
            style: TextStyle(
              color: p.textMuted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _buildToolCard(
                  context,
                  _capturing ? 'Capturing...' : 'Screenshot',
                  Icons.camera_alt_outlined,
                  p.primary,
                  _showLiveScreenshot,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildToolCard(
                  context,
                  'Get PC Clip',
                  Icons.content_paste_rounded,
                  Colors.tealAccent,
                  _syncFromPcClipboard,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _buildToolCard(
                  context,
                  'Paste to PC',
                  Icons.upload_rounded,
                  Colors.amberAccent,
                  _sendPhoneClipboardToPc,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildToolCard(
                  context,
                  'System Info',
                  Icons.info_outline_rounded,
                  p.secondary,
                  _showSysInfo,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildToolCard(
    BuildContext context,
    String title,
    IconData icon,
    Color tint,
    VoidCallback onTap,
  ) {
    final p = context.palette;
    return Material(
      color: p.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: p.border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 14),
          child: Row(
            children: [
              Icon(icon, color: tint, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: p.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
