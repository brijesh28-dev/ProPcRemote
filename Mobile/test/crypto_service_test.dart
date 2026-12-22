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

  test('decryptAndValidateSeq does not advance rxSeq when GCM tag fails', () async {
    final hostCrypto = CryptoService();
    final mobileCrypto = CryptoService();
    final hostEphPub = await hostCrypto.generateEphemeralKeyPair();
    final mobileEphPub = await mobileCrypto.generateEphemeralKeyPair();
    final salt = List<int>.generate(32, (i) => i + 3);

    await hostCrypto.deriveSessionKeys(mobileEphPub, salt, isServer: true);
    await mobileCrypto.deriveSessionKeys(hostEphPub, salt, isServer: false);

    final seq1 = mobileCrypto.nextTxSeq();
    final pkt1 = await mobileCrypto.encryptPacket(seq1, utf8.encode('PING'));
    final dec1 = await hostCrypto.decryptAndValidateSeq(seq1, pkt1);
    expect(utf8.decode(dec1), 'PING');

    final forged = Uint8List.fromList(
      await mobileCrypto.encryptPacket(999, utf8.encode('EVIL')),
    );
    forged[forged.length - 1] ^= 0xFF;
    await expectLater(hostCrypto.decryptAndValidateSeq(999, forged), throwsException);

    final seq2 = mobileCrypto.nextTxSeq();
    expect(seq2, 2);
    final pkt2 = await mobileCrypto.encryptPacket(seq2, utf8.encode('OK'));
    final dec2 = await hostCrypto.decryptAndValidateSeq(seq2, pkt2);
    expect(utf8.decode(dec2), 'OK');
  });

  test('deriveSessionKeysV3 binds static and ephemeral keys and rejects impostor', () async {
    final pcStaticPriv = List<int>.filled(32, 0x11);
    final mobStaticPriv = List<int>.filled(32, 0x22);
    final pcEphPriv = List<int>.filled(32, 0x33);
    final mobEphPriv = List<int>.filled(32, 0x44);
    final impostorStaticPriv = List<int>.filled(32, 0x99);

    final pcStatic = CryptoService();
    final pcStaticPub = await pcStatic.generateKeyPair(savedPrivateKey: pcStaticPriv);
    final mobStatic = CryptoService();
    final mobStaticPub = await mobStatic.generateKeyPair(savedPrivateKey: mobStaticPriv);

    final pcEph = CryptoService();
    final pcEphPub = await pcEph.generateEphemeralKeyPair(savedPrivateKey: pcEphPriv);
    final mobEph = CryptoService();
    final mobEphPub = await mobEph.generateEphemeralKeyPair(savedPrivateKey: mobEphPriv);

    final impostorStatic = CryptoService();
    await impostorStatic.generateKeyPair(savedPrivateKey: impostorStaticPriv);

    final salt = List<int>.generate(32, (i) => i + 1);

    final serverSas = await pcEph.deriveSessionKeysV3(
      staticIdentityKeyPair: pcStatic,
      peerStaticPublicKeyBytes: mobStaticPub,
      peerEphemeralPublicKeyBytes: mobEphPub,
      salt: salt,
      isServer: true,
    );
    final clientSas = await mobEph.deriveSessionKeysV3(
      staticIdentityKeyPair: mobStatic,
      peerStaticPublicKeyBytes: pcStaticPub,
      peerEphemeralPublicKeyBytes: pcEphPub,
      salt: salt,
      isServer: false,
    );

    expect(serverSas.length, 6);
    expect(clientSas, serverSas);
    expect(serverSas, '411333');

    final proof = await mobEph.computeProof('C2S', 'v3-transcript', utf8.encode('123456'));
    expect(await pcEph.verifyProof('C2S', 'v3-transcript', utf8.encode('123456'), proof), isTrue);
    final proofHex = proof.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    expect(proofHex, '1b30b0ff3f094d54e315b804ada29df00dbf5e2edec2b9b2f2b9e513a8911183');

    final impostorEph = CryptoService();
    await impostorEph.generateEphemeralKeyPair(savedPrivateKey: pcEphPriv);
    await impostorEph.deriveSessionKeysV3(
      staticIdentityKeyPair: impostorStatic,
      peerStaticPublicKeyBytes: mobStaticPub,
      peerEphemeralPublicKeyBytes: mobEphPub,
      salt: salt,
      isServer: true,
    );
    expect(await impostorEph.verifyProof('C2S', 'v3-transcript', utf8.encode('123456'), proof), isFalse);
  });
}
