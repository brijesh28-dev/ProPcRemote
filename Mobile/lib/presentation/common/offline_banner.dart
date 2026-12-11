import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/services/network_service.dart';
import '../../core/theme/app_colors.dart';
import '../qr/qr_scanner_screen.dart';
import '../dashboard/components/connection_card.dart';

class OfflineConnectionBanner extends ConsumerWidget {
  const OfflineConnectionBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final net = ref.watch(
      networkServiceProvider.select((s) => (s.isConnected, s.isDiscovering, s.statusMessage)),
    );
    if (net.$1) return const SizedBox.shrink();

    final p = context.palette;
    final isDiscovering = net.$2;
    final msg = net.$3 ?? (isDiscovering ? 'Searching local Wi-Fi…' : 'PC disconnected');

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.secondary.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Icon(
            isDiscovering ? Icons.wifi_find : Icons.link_off,
            color: p.secondary,
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              msg,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: p.textSecondary, fontWeight: FontWeight.w500),
            ),
          ),
          TextButton(
            onPressed: () => showManualIpConnectDialog(context, ref),
            style: TextButton.styleFrom(
              foregroundColor: p.primary,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 36),
            ),
            child: const Text('IP', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => const QRScannerScreen()),
              );
            },
            style: TextButton.styleFrom(
              foregroundColor: p.primary,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 36),
            ),
            child: const Text('Scan QR', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}
