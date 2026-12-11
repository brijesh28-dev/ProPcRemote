import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:remote_app/core/security/crypto_service.dart';

void main() {
  test('CryptoService derives Protocol v2 directional keys, verifies proofs, and encrypts/decrypts with AAD', () async {
    final hostCrypto = CryptoService();
    final mobileCrypto = CryptoService();

    final hostEphPub = await hostCrypto.generateEphemeralKeyPair();
    final mobileEphPub = await mobileCrypto.generateEphemeralKeyPair();
    final salt = List<int>.generate(32, (i) => i + 1);

    await hostCrypto.deriveSessionKeys(mobileEphPub, salt, isServer: true);
    await mobileCrypto.deriveSessionKeys(hostEphPub, salt, isServer: false);

    final secret = utf8.encode('123456');
    const transcript = 'dev1|mobPub|pcPub|hostEph|mobEph|srvNonce|cliNonce';

    final c2s = await mobileCrypto.computeProof('C2S', transcript, secret);
    expect(await hostCrypto.verifyProof('C2S', transcript, secret, c2s), isTrue);
    expect(await hostCrypto.verifyProof('C2S', transcript, utf8.encode('000000'), c2s), isFalse);

    final s2c = await hostCrypto.computeProof('S2C', transcript, secret);
    expect(await mobileCrypto.verifyProof('S2C', transcript, secret, s2c), isTrue);

    final payload = utf8.encode('{"command":"lock_screen"}');
    final seq = mobileCrypto.nextTxSeq();
    final encrypted = await mobileCrypto.encryptPacket(seq, payload);

    expect(hostCrypto.validateRxSeq(seq), isTrue);
    expect(hostCrypto.validateRxSeq(seq), isFalse);

    final decrypted = await hostCrypto.decryptPacket(seq, encrypted);
    expect(utf8.decode(decrypted), '{"command":"lock_screen"}');

    final tampered = Uint8List.fromList(encrypted);
    tampered[tampered.length - 1] ^= 0xFF;
    await expectLater(hostCrypto.decryptPacket(seq, tampered), throwsException);
  });

  test('CryptoService rejects all-zero low-order X25519 peer public key', () async {
    final client = CryptoService();
    await client.generateEphemeralKeyPair();
    final zeroKey = List<int>.filled(32, 0);
    final salt = List<int>.filled(32, 7);

    await expectLater(
      client.deriveSessionKeys(zeroKey, salt, isServer: false),
      throwsException,
    );
  });
}
