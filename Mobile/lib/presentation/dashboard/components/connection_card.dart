import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/services/network_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../qr/qr_scanner_screen.dart';

Future<void> showManualIpConnectDialog(BuildContext context, WidgetRef ref) async {
  final ipCtrl = TextEditingController();
  final portCtrl = TextEditingController(text: '45556');
  final pinCtrl = TextEditingController();
  final formKey = GlobalKey<FormState>();

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final p = ctx.palette;
      return AlertDialog(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: p.border),
        ),
        title: Text('Connect by IP', style: TextStyle(color: p.textPrimary)),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: ipCtrl,
                style: TextStyle(color: p.textPrimary),
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: 'PC IPv4 Address',
                  hintText: '192.168.1.50',
                  labelStyle: TextStyle(color: p.textSecondary),
                ),
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter IP address' : null,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: portCtrl,
                style: TextStyle(color: p.textPrimary),
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'TCP Port',
                  labelStyle: TextStyle(color: p.textSecondary),
                ),
                validator: (v) {
                  final n = int.tryParse(v ?? '');
                  return (n == null || n < 1 || n > 65535) ? 'Valid port 1-65535' : null;
                },
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: pinCtrl,
                style: TextStyle(color: p.textPrimary),
                keyboardType: TextInputType.number,
                maxLength: 6,
                decoration: InputDecoration(
                  labelText: '6-digit PIN (if not paired yet)',
                  counterText: '',
                  labelStyle: TextStyle(color: p.textSecondary),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) Navigator.pop(ctx, true);
            },
            child: const Text('Connect'),
          ),
        ],
      );
    },
  );

  try {
    if (confirmed == true && context.mounted) {
      final host = ipCtrl.text.trim();
      final port = int.tryParse(portCtrl.text.trim()) ?? 45556;
      final pin = pinCtrl.text.trim().isEmpty ? null : pinCtrl.text.trim();
      final ok = await ref.read(networkServiceProvider.notifier).connectToIp(
            host,
            port: port,
            pin: pin,
          );
      if (context.mounted) {
        final statusMsg = ref.read(networkServiceProvider).statusMessage;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              ok
                  ? 'Connected to $host!'
                  : (statusMsg ?? 'Connection failed. Check IP, PIN, and firewall.'),
            ),
          ),
        );
      }
    }
  } finally {
    ipCtrl.dispose();
    portCtrl.dispose();
    pinCtrl.dispose();
  }
}

class ConnectionCard extends ConsumerWidget {
  const ConnectionCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final netState = ref.watch(networkServiceProvider);
    final network = ref.read(networkServiceProvider.notifier);
    final p = context.palette;

    final isConnected = netState.isConnected;
    final isDiscovering = netState.isDiscovering;
    final displayName = netState.connectedHost ?? 'Windows PC';
    final displayIp = netState.connectedIp;
    final safeMode = netState.telemetry?.safeMode ?? false;

    final protoLabel = netState.protocolVersion;
    final statusColor = isConnected ? p.success : (isDiscovering ? p.secondary : p.textMuted);
    final statusText = isConnected
        ? (protoLabel != null
            ? (safeMode ? 'Encrypted $protoLabel · Safe Mode' : 'Encrypted Bridge $protoLabel')
            : (safeMode ? 'Encrypted · Safe Mode' : 'Encrypted Bridge'))
        : (netState.statusMessage ?? (isDiscovering ? 'Searching LAN…' : 'Offline'));

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Container(
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(16),
          border: isConnected
              ? Border.all(color: p.success.withValues(alpha: 0.35), width: 1)
              : null,
        ),
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: p.surfaceInset,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                Icons.computer,
                color: isConnected ? p.success : p.textMuted,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      if (isDiscovering && !isConnected)
                        SizedBox(
                          width: 8,
                          height: 8,
                          child: CircularProgressIndicator(strokeWidth: 1.5, color: statusColor),
                        )
                      else
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle),
                        ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          displayIp != null ? '$statusText · $displayIp' : statusText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: p.textMuted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (isConnected)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${netState.latencyMs} ms',
                    style: TextStyle(
                      fontSize: 12,
                      color: p.textSecondary,
                      fontWeight: FontWeight.w500,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Disconnect',
                    icon: Icon(Icons.link_off, size: 18, color: p.textMuted),
                    onPressed: network.disconnect,
                  ),
                ],
              )
            else
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Connect by IP',
                    icon: Icon(Icons.lan_outlined, size: 18, color: p.textSecondary),
                    onPressed: () => showManualIpConnectDialog(context, ref),
                  ),
                  TextButton(
                    onPressed: isDiscovering ? network.disconnect : network.startDiscovery,
                    style: TextButton.styleFrom(
                      foregroundColor: p.textSecondary,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      minimumSize: const Size(0, 36),
                    ),
                    child: Text(
                      isDiscovering ? 'Stop' : 'Retry',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                    ),
                  ),
                  const SizedBox(width: 4),
                  FilledButton.icon(
                    onPressed: () {
                      Navigator.of(context).push<void>(
                        MaterialPageRoute(builder: (_) => const QRScannerScreen()),
                      );
                    },
                    icon: const Icon(Icons.qr_code_scanner, size: 16),
                    label: const Text('Pair QR', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    style: FilledButton.styleFrom(
                      backgroundColor: p.primary,
                      foregroundColor: p.onPrimary,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      minimumSize: const Size(0, 36),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ],
              ),
          ],
        ),
            if (netState.savedPcs.isNotEmpty) ...[
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final pc in netState.savedPcs) ...[
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ActionChip(
                          avatar: Icon(
                            pc.pcIdPubB64 == netState.trustedPcPubB64 && isConnected
                                ? Icons.check_circle
                                : Icons.desktop_windows_outlined,
                            size: 16,
                            color: pc.pcIdPubB64 == netState.trustedPcPubB64 && isConnected
                                ? p.success
                                : p.textSecondary,
                          ),
                          label: Text(pc.name, style: TextStyle(fontSize: 12, color: p.textPrimary)),
                          backgroundColor: p.surfaceInset,
                          side: BorderSide.none,
                          onPressed: () async {
                            final ok = await network.switchSavedPc(pc.pcIdPubB64);
                            if (!ok && context.mounted) {
                              final msg = ref.read(networkServiceProvider).statusMessage ??
                                  'Could not switch to ${pc.name} — scan QR or enter PIN to re-pair.';
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(msg)),
                              );
                            }
                          },
                        ),
                      ),
                      if (!isConnected && (pc.macAddress?.isNotEmpty ?? false))
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ActionChip(
                            avatar: Icon(Icons.power_settings_new, size: 16, color: p.primary),
                            label: Text('Wake ${pc.name}', style: TextStyle(fontSize: 12, color: p.primary)),
                            backgroundColor: p.surfaceInset,
                            side: BorderSide.none,
                            onPressed: () => network.wakeSavedPc(pc.pcIdPubB64),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
