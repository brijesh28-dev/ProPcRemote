import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:remote_app/core/security/crypto_service.dart';
import 'package:remote_app/core/security/protocol_v2_codec.dart';
import 'package:remote_app/data/transport/pairing_handshake.dart';

void main() {
  test('impostor server cannot recover 6-digit PIN offline from AUTH2 proof', () async {
    // Victim PC identity public key (publicly observable in WELCOME2)
    final victimPcIdPubB64 = base64Encode(List<int>.generate(32, (i) => i + 1));

    // Secret PIN chosen by the user (using a low value to keep the test fast)
    const userPin = '000427';

    // Attacker (active MITM) generates its own ephemeral X25519 key pair
    final impostorCrypto = CryptoService();
    final impostorEphPub = await impostorCrypto.generateEphemeralKeyPair();
    final serverNonce = List<int>.generate(16, (i) => 0xA0 + i);
    final serverNonceB64 = base64Encode(serverNonce);

    // Impostor impersonates the victim PC by echoing victimPcIdPubB64
    final welcome2 =
        'WELCOME2:$victimPcIdPubB64:${base64Encode(impostorEphPub)}:$serverNonceB64';

    // Mobile client connects and runs Protocol v2 PIN handshake
    final mobileCrypto = CryptoService();
    final mobileIdPubB64 = base64Encode(List<int>.generate(32, (i) => i + 50));
    final coordinator = PairingHandshakeCoordinator(
      crypto: mobileCrypto,
      deviceId: 'phone-1',
      deviceName: 'Test Phone',
      mobileIdPubB64: mobileIdPubB64,
      trustedPcPubB64: victimPcIdPubB64,
      pinOverride: userPin,
    );

    final outcome = await coordinator.handlePreAuthOrReadyLine(
      welcome2,
      sendEncrypted: (_) async {},
    );

    // Client accepted the unverified WELCOME2 and emitted AUTH2
    expect(outcome.outboundRawLine, isNotNull);
    final authLine = outcome.outboundRawLine!;
    expect(authLine, startsWith('AUTH2:'));

    final parts = authLine.trim().substring('AUTH2:'.length).split(':');
    final deviceId = parts[0];
    final mobIdPubB64 = parts[2];
    final mobEphPubB64 = parts[3];
    final clientNonceB64 = parts[4];
    final authMode = parts[5];
    final clientProof = base64Decode(parts[6]);
    expect(authMode, '1'); // PIN mode

    // Impostor derives the same session keys (since static identity key is never mixed in)
    final salt = <int>[...serverNonce, ...base64Decode(clientNonceB64)];
    await impostorCrypto.deriveSessionKeys(
      base64Decode(mobEphPubB64),
      salt,
      isServer: true,
    );

    final transcript = ProtocolV2Codec.buildAuthTranscript(
      deviceId: deviceId,
      mobileIdPubB64: mobIdPubB64,
      pcIdPubB64: victimPcIdPubB64,
      pcEphPubB64: base64Encode(impostorEphPub),
      mobileEphPubB64: mobEphPubB64,
      serverNonceB64: serverNonceB64,
      clientNonceB64: clientNonceB64,
    );

    // Offline dictionary attack against the captured HMAC proof
    String? recoveredPin;
    for (var candidate = 0; candidate < 1000; candidate++) {
      final pin = candidate.toString().padLeft(6, '0');
      final match = await impostorCrypto.verifyProof(
        'C2S',
        transcript,
        utf8.encode(pin),
        clientProof,
      );
      if (match) {
        recoveredPin = pin;
        break;
      }
    }

    // Security regression expectation: an impostor MUST NOT recover the PIN offline.
    // This fails on Protocol v2 because the PC identity key is never proven
    // and PIN proof is an HMAC under a MITM-known key.
    expect(
      recoveredPin,
      isNull,
      reason: 'Impostor recovered PIN $recoveredPin offline from AUTH2 proof',
    );
  });
}
