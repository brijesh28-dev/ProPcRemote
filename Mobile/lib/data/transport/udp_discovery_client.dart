import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Pure-Dart LAN UDP discovery client listening for PC broadcasts & PROPC_ACK responses.
class UdpDiscoveryClient {
  final int discoveryPort;
  RawDatagramSocket? _socket;
  Timer? _pingTimer;

  UdpDiscoveryClient({this.discoveryPort = 45555});

  bool get isActive => _socket != null;

  Future<void> start({
    required void Function(String ip, int port, String host) onHostDiscovered,
    void Function(Object error)? onError,
  }) async {
    stop();
    try {
      final sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, discoveryPort);
      sock.broadcastEnabled = true;
      _socket = sock;

      sock.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = sock.receive();
        if (dg == null) return;
        final msg = utf8.decode(dg.data, allowMalformed: true);
        if (msg.startsWith('PROPC_ACK:') || msg.startsWith('PROPC_HERE:')) {
          final parts = msg.split(':');
          if (parts.length >= 3) {
            final host = parts[1];
            final port = int.tryParse(parts[2]);
            if (port != null) {
              onHostDiscovered(dg.address.address, port, host);
            }
          }
        }
      });

      _pingTimer = Timer.periodic(const Duration(seconds: 2), (_) => sendDiscoverPing());
      sendDiscoverPing();
    } catch (e) {
      onError?.call(e);
      stop();
    }
  }

  void sendDiscoverPing() {
    try {
      _socket?.send(utf8.encode('PROPC_DISCOVER'), InternetAddress('255.255.255.255'), discoveryPort);
    } catch (_) {}
  }

  void stop() {
    _pingTimer?.cancel();
    _pingTimer = null;
    try {
      _socket?.close();
    } catch (_) {}
    _socket = null;
  }
}
