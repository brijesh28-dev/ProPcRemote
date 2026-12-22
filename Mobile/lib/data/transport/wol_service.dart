import 'dart:io';
import 'dart:typed_data';

/// Builds and broadcasts Wake-on-LAN (WoL) magic packets (UDP port 9).
class WolService {
  static List<int> parseMacBytes(String macAddress) {
    final cleaned = macAddress.trim().replaceAll(RegExp(r'[:\-.]'), '');
    if (cleaned.length != 12 || !RegExp(r'^[0-9a-fA-F]{12}$').hasMatch(cleaned)) {
      throw FormatException('Invalid MAC address: "$macAddress"');
    }
    return List<int>.generate(
      6,
      (i) => int.parse(cleaned.substring(i * 2, i * 2 + 2), radix: 16),
      growable: false,
    );
  }

  /// 102-byte WoL magic packet: 6x 0xFF followed by 16 repetitions of the 6-byte MAC.
  static Uint8List buildMagicPacket(String macAddress) {
    final mac = parseMacBytes(macAddress);
    final packet = Uint8List(102);
    for (var i = 0; i < 6; i++) {
      packet[i] = 0xFF;
    }
    for (var rep = 0; rep < 16; rep++) {
      packet.setRange(6 + rep * 6, 6 + (rep + 1) * 6, mac);
    }
    return packet;
  }

  static Future<bool> sendMagicPacket(
    String macAddress, {
    List<String> extraTargets = const [],
    int port = 9,
  }) async {
    final packet = buildMagicPacket(macAddress);
    final targets = <String>{'255.255.255.255', ...extraTargets.where((t) => t.trim().isNotEmpty)};
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      var sentAny = false;
      for (final target in targets) {
        final addr = InternetAddress.tryParse(target);
        if (addr != null) {
          socket.send(packet, addr, port);
          sentAny = true;
        }
      }
      return sentAny;
    } catch (_) {
      return false;
    } finally {
      socket?.close();
    }
  }
}
