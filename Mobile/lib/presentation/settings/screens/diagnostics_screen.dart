import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/services/network_service.dart';
import '../../../core/theme/app_colors.dart';
import '../settings_viewmodel.dart';

class DiagnosticsScreen extends ConsumerWidget {
  const DiagnosticsScreen({super.key});

  String _fingerprint(String? b64) {
    if (b64 == null || b64.isEmpty) return 'Not provisioned yet';
    if (b64.length <= 16) return b64;
    return '${b64.substring(0, 8)}…${b64.substring(b64.length - 8)}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final net = ref.watch(networkServiceProvider);
    final devMode = ref.watch(
      settingsViewModelProvider.select((s) => s.developerMode),
    );
    final t = net.telemetry;

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.background,
        elevation: 0,
        title: Text(
          'Connection Diagnostics',
          style: TextStyle(color: p.textPrimary, fontSize: 18),
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.copy_all_rounded, color: p.textSecondary),
            tooltip: 'Copy log',
            onPressed: () {
              Clipboard.setData(
                ClipboardData(text: net.diagnosticsLog.reversed.join('\n')),
              );
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Diagnostics log copied.')),
              );
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  net.protocolVersion != null
                      ? 'PROTOCOL ${net.protocolVersion!.toUpperCase()} IDENTITY & TRAFFIC'
                      : 'IDENTITY & TRAFFIC',
                  style: TextStyle(
                    color: p.textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.0,
                  ),
                ),
                const SizedBox(height: 12),
                _row(p, 'Session State', net.isConnected ? 'Encrypted Online' : 'Offline'),
                _row(p, 'Protocol Version', net.protocolVersion ?? 'Not negotiated'),
                _row(p, 'PC Host', net.connectedHost ?? 'None'),
                _row(p, 'PC Address', net.connectedIp ?? '--'),
                _row(p, 'Latency', net.latencyMs > 0 ? '${net.latencyMs} ms' : '--'),
                _row(p, 'Mobile Device ID', net.deviceId ?? '--'),
                _row(p, 'Mobile Identity Key', _fingerprint(net.mobilePubKeyB64)),
                _row(p, 'Pinned PC Key', _fingerprint(net.trustedPcPubB64)),
                _row(p, 'Pair Token Cached', net.hasPairToken ? 'Yes (Zero-PIN enabled)' : 'No'),
                _row(p, 'Safe Mode (PC)', (t?.safeMode ?? false) ? 'Active' : 'Standard'),
                _row(p, 'Verbose Logging', devMode ? 'Enabled' : 'Standard'),
                _row(p, 'Packets (TX / RX)', '${net.txPacketCount} / ${net.rxPacketCount}'),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'RECENT CONNECTION LOG',
            style: TextStyle(
              color: p.textMuted,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.0,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: p.surfaceInset,
              borderRadius: BorderRadius.circular(14),
            ),
            child: net.diagnosticsLog.isEmpty
                ? Text(
                    'No diagnostic events recorded yet.',
                    style: TextStyle(color: p.textMuted, fontSize: 12),
                  )
                : SelectableText(
                    net.diagnosticsLog.reversed.join('\n'),
                    style: TextStyle(
                      color: p.textSecondary,
                      fontFamily: 'monospace',
                      fontSize: 11,
                      height: 1.45,
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _row(AppPalette p, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 148,
            child: Text(
              label,
              style: TextStyle(color: p.textMuted, fontSize: 12),
            ),
          ),
          Expanded(
            child: Text(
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
  }
}
