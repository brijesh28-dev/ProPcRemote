import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../common/screenshot_dialog.dart';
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
    try {
      await showPcScreenshotDialog(context, ref);
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Future<void> _syncFromPcClipboard() async {
    if (!ref.read(controlsViewModelProvider).isConnected) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Connect to PC before reading clipboard.')),
        );
      }
      return;
    }
    final res = await ref.read(controlsViewModelProvider.notifier).getClipboard();
    if (!mounted) return;
    if (res.startsWith('ERROR:') || res.startsWith('BLOCKED:')) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to read PC clipboard: $res')),
      );
      return;
    }
    final p = context.palette;
    if (res.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: res));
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
          res.isEmpty ? '(Clipboard is empty)' : res,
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
    final clipped = text.length > 65536 ? text.substring(0, 65536) : text;
    final reply = await ref
        .read(controlsViewModelProvider.notifier)
        .sendClipboardToPc(clipped);
    if (!mounted) return;
    if (reply != 'OK') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            reply == null
                ? 'Connect to PC to paste clipboard.'
                : 'Failed to update PC clipboard: $reply',
          ),
        ),
      );
      return;
    }
    ref.read(controlsViewModelProvider.notifier).sendRaw('CMD:Paste');
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Copied to PC clipboard and pasted.')),
    );
  }

  Future<void> _showSysInfo() async {
    final info = await ref.read(controlsViewModelProvider.notifier).getSysInfo();
    if (!mounted) return;
    if (info.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Connect to PC to inspect hardware info.')),
      );
      return;
    }

    Map<String, dynamic>? decoded;
    try {
      final raw = jsonDecode(info);
      if (raw is Map<String, dynamic>) decoded = raw;
    } catch (_) {}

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
          child: decoded == null
              ? SelectableText(
                  info,
                  style: TextStyle(
                    color: p.textSecondary,
                    fontFamily: 'monospace',
                    fontSize: 12,
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: _formatSysInfoRows(p, decoded),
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

  List<Widget> _formatSysInfoRows(AppPalette p, Map<String, dynamic> d) {
    Widget row(String label, String value) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 105,
                child: Text(
                  label,
                  style: TextStyle(color: p.textMuted, fontSize: 12),
                ),
              ),
              Expanded(
                child: SelectableText(
                  value,
                  style: TextStyle(
                    color: p.textPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        );

    final drives = (d['drives'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map((drv) {
          final rawLetter = '${drv['letter'] ?? ''}'.replaceAll(':', '').replaceAll('\\', '');
          return '$rawLetter:\\ (${drv['freeGb']}/${drv['totalGb']} GB)';
        })
        .join(', ');
    final ips = (d['ips'] as List<dynamic>? ?? const []).join(', ');
    final mediaTitle = d['mediaTitle'] as String? ?? '';

    return [
      row('Hostname', '${d['hostname'] ?? '--'}'),
      row('CPU Load', '${d['cpu'] ?? 0}%'),
      row('Memory', '${d['ramUsedGb'] ?? 0} / ${d['ramTotalGb'] ?? 0} GB (${d['ramPercent'] ?? 0}%)'),
      row('GPU 3D Load', '${d['gpuPercent'] ?? 0}%'),
      row('Power Mode', '${d['powerMode'] ?? 'Balanced'}'),
      if (d['hasBattery'] == true)
        row('Battery', '${d['batteryPercent'] ?? 0}% ${d['isCharging'] == true ? '(Charging)' : ''}'),
      row('Volume', '${d['volumePercent'] ?? '--'}% ${d['isMuted'] == true ? '(Muted)' : ''}'),
      row('Brightness', '${d['brightness'] ?? '--'}%'),
      if (mediaTitle.isNotEmpty) row('Now Playing', mediaTitle),
      if ((d['activeWindowTitle'] as String? ?? '').isNotEmpty)
        row('Active App', '${d['activeWindowTitle']}'),
      if (drives.isNotEmpty) row('Drives', drives),
      if (ips.isNotEmpty) row('Local IPs', ips),
      row('Safe Mode', d['safeMode'] == true ? 'Active' : 'Standard'),
    ];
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
