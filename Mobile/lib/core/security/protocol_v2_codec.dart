import 'dart:convert';
import 'dart:typed_data';

enum AuthMode {
  pairToken('0'),
  pin('1'),
  qrSecret('2');

  const AuthMode(this.wireCode);
  final String wireCode;
}

class Welcome2Challenge {
  final String pcIdentityPubB64;
  final String pcEphemeralPubB64;
  final String serverNonceB64;

  const Welcome2Challenge({
    required this.pcIdentityPubB64,
    required this.pcEphemeralPubB64,
    required this.serverNonceB64,
  });
}

class Welcome3Challenge {
  final String pcIdentityPubB64;
  final String pcEphemeralPubB64;
  final String serverNonceB64;
  final String serverCaps;

  const Welcome3Challenge({
    required this.pcIdentityPubB64,
    required this.pcEphemeralPubB64,
    required this.serverNonceB64,
    required this.serverCaps,
  });
}

class ProtocolV2Codec {
  static const int maxPreAuthLineBytes = 64 * 1024;
  static const int maxPostAuthLineBytes = 16 * 1024 * 1024;
  static const String defaultClientCapsV3 = 'v3,bin3,wol,clip';

  static Welcome2Challenge? parseWelcome2(String line) {
    if (!line.startsWith('WELCOME2:')) return null;
    final parts = line.substring(9).split(':');
    if (parts.length != 3 ||
        parts[0].isEmpty ||
        parts[1].isEmpty ||
        parts[2].isEmpty) {
      return null;
    }
    return Welcome2Challenge(
      pcIdentityPubB64: parts[0],
      pcEphemeralPubB64: parts[1],
      serverNonceB64: parts[2],
    );
  }

  static Welcome3Challenge? parseWelcome3(String line) {
    if (!line.startsWith('WELCOME3:')) return null;
    final parts = line.substring(9).split(':');
    if (parts.length < 3 ||
        parts[0].isEmpty ||
        parts[1].isEmpty ||
        parts[2].isEmpty) {
      return null;
    }
    return Welcome3Challenge(
      pcIdentityPubB64: parts[0],
      pcEphemeralPubB64: parts[1],
      serverNonceB64: parts[2],
      serverCaps: parts.length >= 4 ? parts[3].trim() : 'v3,bin3',
    );
  }

  static String buildAuthTranscript({
    required String deviceId,
    required String mobileIdPubB64,
    required String pcIdPubB64,
    required String pcEphPubB64,
    required String mobileEphPubB64,
    required String serverNonceB64,
    required String clientNonceB64,
  }) {
    return '$deviceId|$mobileIdPubB64|$pcIdPubB64|$pcEphPubB64|$mobileEphPubB64|$serverNonceB64|$clientNonceB64';
  }

  static String buildAuthTranscriptV3({
    required String negotiatedCaps,
    required String authMode,
    required String deviceId,
    required String deviceName,
    required String pcIdPubB64,
    required String mobileIdPubB64,
    required String pcEphPubB64,
    required String mobileEphPubB64,
    required String serverNonceB64,
    required String clientNonceB64,
  }) {
    return 'ProPcRemote-v3|3|$negotiatedCaps|$authMode|$deviceId|$deviceName|$pcIdPubB64|$mobileIdPubB64|$pcEphPubB64|$mobileEphPubB64|$serverNonceB64|$clientNonceB64';
  }

  static String sanitizeDeviceName(String raw) {
    final buf = StringBuffer();
    for (final rune in raw.trim().runes) {
      if (buf.length >= 48) break;
      final isCtrl = rune < 32 || rune == 127;
      if (isCtrl || rune == 58 /* ':' */) {
        final s = buf.toString();
        if (s.isNotEmpty && !s.endsWith('_')) buf.write('_');
        continue;
      }
      if (rune == 95 /* '_' */ && buf.toString().endsWith('_')) continue;
      buf.writeCharCode(rune);
    }
    final cleaned = buf.toString().replaceAll(RegExp(r'^_+|_+$'), '').trim();
    return cleaned.isEmpty ? 'Mobile Device' : cleaned;
  }

  static String formatAuth2({
    required String deviceId,
    required String deviceName,
    required String mobileIdPubB64,
    required String mobileEphPubB64,
    required String clientNonceB64,
    required AuthMode authMode,
    required String proofB64,
  }) {
    final safeName = sanitizeDeviceName(deviceName);
    return 'AUTH2:$deviceId:$safeName:$mobileIdPubB64:$mobileEphPubB64:$clientNonceB64:${authMode.wireCode}:$proofB64\n';
  }

  static String formatAuth3({
    required String deviceId,
    required String deviceName,
    required String mobileIdPubB64,
    required String mobileEphPubB64,
    required String clientNonceB64,
    required AuthMode authMode,
    required String proofB64,
    String caps = defaultClientCapsV3,
  }) {
    final safeName = sanitizeDeviceName(deviceName);
    return 'AUTH3:$deviceId:$safeName:$mobileIdPubB64:$mobileEphPubB64:$clientNonceB64:${authMode.wireCode}:$proofB64:$caps\n';
  }
}

/// Decodes newline-delimited UTF-8 frames with a strict byte limit before decoding.
class BoundedLineDecoder {
  BoundedLineDecoder({required this.maxLineBytes});

  int maxLineBytes;
  final BytesBuilder _buffer = BytesBuilder(copy: false);

  List<String> addBytes(List<int> data) {
    final lines = <String>[];
    var offset = 0;

    while (offset < data.length) {
      final nlIndex = data.indexOf(10 /* '\n' */, offset);
      final chunkLen = nlIndex >= 0 ? (nlIndex - offset) : (data.length - offset);

      if (_buffer.length + chunkLen > maxLineBytes) {
        _buffer.clear();
        throw FormatException('Incoming frame exceeds $maxLineBytes bytes.');
      }

      if (chunkLen > 0) {
        _buffer.add(data.sublist(offset, offset + chunkLen));
      }

      if (nlIndex < 0) break;

      final line = utf8.decode(_buffer.takeBytes(), allowMalformed: true).trim();
      if (line.isNotEmpty) lines.add(line);
      offset = nlIndex + 1;
    }

    return lines;
  }

  void reset() => _buffer.clear();
}
