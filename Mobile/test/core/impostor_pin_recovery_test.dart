import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:remote_app/core/security/crypto_service.dart';
import 'package:remote_app/core/security/protocol_v2_codec.dart';
import 'package:remote_app/data/transport/pairing_handshake.dart';

void main() {
  test('impostor server cannot recover 6-digit PIN offline from AUTH3 proof', () async {
    // Real victim PC static identity keypair (attacker only knows its public key)
    final victimStatic = CryptoService();
    final victimPcIdPubB64 = base64Encode(await victimStatic.generateKeyPair());

    const userPin = '000427';

    // Attacker (active MITM) generates its own ephemeral AND fake static keys
    final impostorStatic = CryptoService();
    await impostorStatic.generateKeyPair();
    final impostorEph = CryptoService();
    final impostorEphPub = await impostorEph.generateEphemeralKeyPair();
    final serverNonce = List<int>.generate(16, (i) => 0xA0 + i);
    final serverNonceB64 = base64Encode(serverNonce);

    // Impostor impersonates victim PC by echoing victimPcIdPubB64 in WELCOME3
    final welcome3 =
        'WELCOME3:$victimPcIdPubB64:${base64Encode(impostorEphPub)}:$serverNonceB64:v3,bin3';

    // Mobile client connects with its static identity keypair and Protocol v3 handshake
    final mobileCrypto = CryptoService();
    final mobileIdPubB64 = base64Encode(await mobileCrypto.generateKeyPair());
    final coordinator = PairingHandshakeCoordinator(
      crypto: mobileCrypto,
      deviceId: 'phone-1',
      deviceName: 'Test Phone',
      mobileIdPubB64: mobileIdPubB64,
      trustedPcPubB64: victimPcIdPubB64,
      pinOverride: userPin,
    );

    // Downgrade attempt via WELCOME2 is rejected immediately
    final downgradeOutcome = await coordinator.handlePreAuthOrReadyLine(
      'WELCOME2:$victimPcIdPubB64:${base64Encode(impostorEphPub)}:$serverNonceB64',
      sendEncrypted: (_) async {},
    );
    expect(downgradeOutcome.outboundRawLine, isNull);
    expect(downgradeOutcome.errorMessage, isNotNull);

    // Protocol v3 challenge proceeds with static-ephemeral DH bound to victimPcIdPubB64
    final outcome = await coordinator.handlePreAuthOrReadyLine(
      welcome3,
      sendEncrypted: (_) async {},
    );
    expect(outcome.outboundRawLine, isNotNull);
    final authLine = outcome.outboundRawLine!.trim();
    expect(authLine, startsWith('AUTH3:'));

    final parts = authLine.substring('AUTH3:'.length).split(':');
    final deviceId = parts[0];
    final deviceName = parts[1];
    final mobIdPubB64 = parts[2];
    final mobEphPubB64 = parts[3];
    final clientNonceB64 = parts[4];
    final authMode = parts[5];
    final clientProof = base64Decode(parts[6]);
    final caps = parts[7];
    expect(authMode, '1');

    // Impostor tries deriving v3 keys using its own static key (lacks victim PC's static private key)
    final salt = <int>[...serverNonce, ...base64Decode(clientNonceB64)];
    await impostorEph.deriveSessionKeysV3(
      staticIdentityKeyPair: impostorStatic,
      peerStaticPublicKeyBytes: base64Decode(mobIdPubB64),
      peerEphemeralPublicKeyBytes: base64Decode(mobEphPubB64),
      salt: salt,
      isServer: true,
    );

    final transcript = ProtocolV2Codec.buildAuthTranscriptV3(
      negotiatedCaps: caps,
      authMode: authMode,
      deviceId: deviceId,
      deviceName: deviceName,
      pcIdPubB64: victimPcIdPubB64,
      mobileIdPubB64: mobIdPubB64,
      pcEphPubB64: base64Encode(impostorEphPub),
      mobileEphPubB64: mobEphPubB64,
      serverNonceB64: serverNonceB64,
      clientNonceB64: clientNonceB64,
    );

    // Offline dictionary attack MUST fail across the entire candidate space
    String? recoveredPin;
    for (var candidate = 0; candidate < 1000; candidate++) {
      final pin = candidate.toString().padLeft(6, '0');
      final match = await impostorEph.verifyProof(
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

    expect(recoveredPin, isNull);
  });
}
