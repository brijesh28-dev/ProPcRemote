import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';

typedef BulkPacketCipher = Future<Uint8List> Function(
  bool encrypt, Uint8List key, Uint8List nonce, Uint8List aad, Uint8List data,
);

/// Protocol v2 CryptoService:
/// - Persistent X25519 identity keypair + fresh per-session ephemeral X25519 keypair
/// - HKDF-SHA256 directional AES-256-GCM keys (kM2P, kP2M) + HMAC-SHA256 authMacKey
/// - Rejects low-order all-zero X25519 shared secrets
/// - Hybrid 12-byte nonce ([4B random session salt][8B big-endian seq]) + AAD binding
/// - Packet layout: [nonce 12B][mac/tag 16B][ciphertext NB]
class CryptoService {
  // Only large packets cross the platform channel. Handshake and controls
  // continue to use the low-overhead Dart path.
  final BulkPacketCipher? _bulkCipher;

  CryptoService({BulkPacketCipher? bulkCipher}) : _bulkCipher = bulkCipher;

  static const _bulkThreshold = 64 * 1024;

  static final List<int> _hkdfInfo = utf8.encode('ProPcRemote-v2');
  static final List<int> _hkdfInfoV3 = utf8.encode('ProPcRemote-v3');

  final X25519 _x25519 = X25519();
  final AesGcm _aesGcm = AesGcm.with256bits();
  final Hmac _hmacSha256 = Hmac.sha256();

  SimpleKeyPair? _keyPair;
  SimpleKeyPair? _ephemeralKeyPair;
  SecretKey? _txKey;
  SecretKey? _rxKey;
  SecretKey? _authMacKey;
  Uint8List _txSalt = Uint8List(4);
  bool _isServer = false;
  int _txSeq = 0;
  int _rxSeq = -1;

  bool get isReady => _txKey != null && _rxKey != null;

  /// Generates or restores the device's persistent 32-byte X25519 identity keypair.
  Future<List<int>> generateKeyPair({List<int>? savedPrivateKey}) async {
    if (savedPrivateKey != null && savedPrivateKey.length == 32) {
      _keyPair = await _x25519.newKeyPairFromSeed(savedPrivateKey);
    } else {
      _keyPair = await _x25519.newKeyPair();
    }
    final pubKey = await _keyPair!.extractPublicKey();
    return pubKey.bytes;
  }

  Future<List<int>> extractPrivateKey() async {
    if (_keyPair == null) {
      throw Exception('Keypair not generated.');
    }
    return await _keyPair!.extractPrivateKeyBytes();
  }

  /// Generates a fresh ephemeral X25519 keypair for a single TCP session (Forward Secrecy).
  Future<List<int>> generateEphemeralKeyPair({List<int>? savedPrivateKey}) async {
    if (savedPrivateKey != null && savedPrivateKey.length == 32) {
      _ephemeralKeyPair = await _x25519.newKeyPairFromSeed(savedPrivateKey);
    } else {
      _ephemeralKeyPair = await _x25519.newKeyPair();
    }
    final pubKey = await _ephemeralKeyPair!.extractPublicKey();
    return pubKey.bytes;
  }

  int nextTxSeq() => ++_txSeq;

  bool validateRxSeq(int seq) {
    if (seq <= _rxSeq) return false;
    _rxSeq = seq;
    return true;
  }

  void resetSession() {
    _ephemeralKeyPair = null;
    _txKey = null;
    _rxKey = null;
    _authMacKey = null;
    _txSalt = Uint8List(4);
    _txSeq = 0;
    _rxSeq = -1;
  }

  /// Protocol v2 HKDF-SHA256 directional key derivation.
  Future<void> deriveSessionKeys(
    List<int> peerEphemeralPublicKeyBytes,
    List<int> salt, {
    bool isServer = false,
  }) async {
    final activePair = _ephemeralKeyPair ?? _keyPair;
    if (activePair == null) {
      throw Exception('Ephemeral keypair not generated.');
    }
    if (peerEphemeralPublicKeyBytes.length != 32) {
      throw Exception(
          'Expected 32-byte X25519 key, got ${peerEphemeralPublicKeyBytes.length} bytes.');
    }

    final peerPub = SimplePublicKey(peerEphemeralPublicKeyBytes, type: KeyPairType.x25519);
    final rawSecret = await _x25519.sharedSecretKey(
      keyPair: activePair,
      remotePublicKey: peerPub,
    );
    final rawBytes = await rawSecret.extractBytes();
    var allZero = 0;
    for (final b in rawBytes) {
      allZero |= b;
    }
    if (allZero == 0) {
      throw Exception('Rejected low-order X25519 peer public key.');
    }

    final hkdf = Hkdf(hmac: _hmacSha256, outputLength: 96);
    final okm = await hkdf.deriveKey(
      secretKey: rawSecret,
      nonce: salt,
      info: _hkdfInfo,
    );
    final okmBytes = okm.bytes;
    final kM2P = okmBytes.sublist(0, 32);
    final kP2M = okmBytes.sublist(32, 64);
    final macKey = okmBytes.sublist(64, 96);

    _isServer = isServer;
    _txKey = SecretKey(isServer ? kP2M : kM2P);
    _rxKey = SecretKey(isServer ? kM2P : kP2M);
    _authMacKey = SecretKey(macKey);

    final rng = Random.secure();
    _txSalt = Uint8List.fromList(List<int>.generate(4, (_) => rng.nextInt(256)));
    _txSeq = 0;
    _rxSeq = -1;
  }

  Future<List<int>> _agreeRawBytes(SimpleKeyPair localPair, List<int> peerPubBytes) async {
    if (peerPubBytes.length != 32) {
      throw Exception('Expected 32-byte X25519 key, got ${peerPubBytes.length} bytes.');
    }
    final peerPub = SimplePublicKey(peerPubBytes, type: KeyPairType.x25519);
    final rawSecret = await _x25519.sharedSecretKey(
      keyPair: localPair,
      remotePublicKey: peerPub,
    );
    final rawBytes = await rawSecret.extractBytes();
    var allZero = 0;
    for (final b in rawBytes) {
      allZero |= b;
    }
    if (allZero == 0) {
      throw Exception('Rejected low-order X25519 peer public key.');
    }
    return rawBytes;
  }

  /// Protocol v3 mutually authenticated key schedule (Noise-style ee || es || se):
  /// mixes ephemeral-ephemeral, clientEphemeral-serverStatic, and clientStatic-serverEphemeral DH
  /// into HKDF-SHA256(info="ProPcRemote-v3") and returns a 6-digit SAS verification code.
  Future<String> deriveSessionKeysV3({
    CryptoService? staticIdentityKeyPair,
    required List<int> peerStaticPublicKeyBytes,
    required List<int> peerEphemeralPublicKeyBytes,
    required List<int> salt,
    bool isServer = false,
  }) async {
    final ephPair = _ephemeralKeyPair;
    if (ephPair == null) {
      throw Exception('Ephemeral keypair not generated.');
    }
    final staticPair = (staticIdentityKeyPair ?? this)._keyPair;
    if (staticPair == null) {
      throw Exception('Static identity keypair not generated.');
    }
    if (salt.isEmpty) {
      throw Exception('HKDF salt must be non-empty.');
    }

    final ee = await _agreeRawBytes(ephPair, peerEphemeralPublicKeyBytes);
    final es = isServer
        ? await _agreeRawBytes(staticPair, peerEphemeralPublicKeyBytes)
        : await _agreeRawBytes(ephPair, peerStaticPublicKeyBytes);
    final se = isServer
        ? await _agreeRawBytes(ephPair, peerStaticPublicKeyBytes)
        : await _agreeRawBytes(staticPair, peerEphemeralPublicKeyBytes);

    final ikm = Uint8List(96)
      ..setRange(0, 32, ee)
      ..setRange(32, 64, es)
      ..setRange(64, 96, se);

    final hkdf = Hkdf(hmac: _hmacSha256, outputLength: 100);
    final okm = await hkdf.deriveKey(
      secretKey: SecretKey(ikm),
      nonce: salt,
      info: _hkdfInfoV3,
    );
    final okmBytes = okm.bytes;
    final kM2P = okmBytes.sublist(0, 32);
    final kP2M = okmBytes.sublist(32, 64);
    final macKey = okmBytes.sublist(64, 96);
    final sasBytes = Uint8List.fromList(okmBytes.sublist(96, 100));
    final sasNum = ByteData.sublistView(sasBytes).getUint32(0, Endian.big) % 1000000;

    _isServer = isServer;
    _txKey = SecretKey(isServer ? kP2M : kM2P);
    _rxKey = SecretKey(isServer ? kM2P : kP2M);
    _authMacKey = SecretKey(macKey);

    final rng = Random.secure();
    _txSalt = Uint8List.fromList(List<int>.generate(4, (_) => rng.nextInt(256)));
    _txSeq = 0;
    _rxSeq = -1;

    return sasNum.toString().padLeft(6, '0');
  }

  Future<List<int>> computeProof(String label, String transcript, List<int> secretBytes) async {
    if (_authMacKey == null) throw Exception('Session keys not derived.');
    final prefix = utf8.encode('$label|$transcript|');
    final input = BytesBuilder(copy: false)
      ..add(prefix)
      ..add(secretBytes);
    final mac = await _hmacSha256.calculateMac(input.toBytes(), secretKey: _authMacKey!);
    return mac.bytes;
  }

  Future<bool> verifyProof(
    String label,
    String transcript,
    List<int> secretBytes,
    List<int> candidateProof,
  ) async {
    if (candidateProof.length != 32) return false;
    final expected = await computeProof(label, transcript, secretBytes);
    int diff = 0;
    for (int i = 0; i < 32; i++) {
      diff |= expected[i] ^ candidateProof[i];
    }
    return diff == 0;
  }

  Future<List<int>> encryptPacket(int seq, List<int> plaintext) async {
    if (_txKey == null) throw Exception('Session keys not derived.');
    if (seq <= 0) throw ArgumentError('Sequence number must be positive.');

    final nonce = Uint8List(12);
    nonce.setRange(0, 4, _txSalt);
    final seqView = ByteData.sublistView(nonce, 4, 12);
    seqView.setUint64(0, seq, Endian.big);

    final dir = _isServer ? 'P2M' : 'M2P';
    final aad = utf8.encode('v2|$dir|$seq');

    final bulk = _bulkCipher;
    if (bulk != null && plaintext.length >= _bulkThreshold) {
      final sessionKey = _txKey!;
      final result = await bulk(
        true,
        Uint8List.fromList(await sessionKey.extractBytes()),
        nonce,
        aad,
        plaintext is Uint8List ? plaintext : Uint8List.fromList(plaintext),
      );
      if (!identical(sessionKey, _txKey)) throw StateError('Session changed');
      return result;
    }

    final box = await _aesGcm.encrypt(
      plaintext,
      secretKey: _txKey!,
      nonce: nonce,
      aad: aad,
    );

    final out = BytesBuilder(copy: false)
      ..add(box.nonce)
      ..add(box.mac.bytes)
      ..add(box.cipherText);
    return out.toBytes();
  }

  Future<List<int>> decryptPacket(int seq, List<int> payload) async {
    if (_rxKey == null) throw Exception('Session keys not derived.');
    if (payload.length < 28) {
      throw Exception('Payload too short (${payload.length} bytes).');
    }

    final nonce = Uint8List.fromList(payload.sublist(0, 12));
    final nonceSeq = ByteData.sublistView(nonce, 4, 12).getUint64(0, Endian.big);
    if (nonceSeq != seq) {
      throw Exception('Nonce sequence mismatch.');
    }

    final dir = _isServer ? 'M2P' : 'P2M';
    final aad = utf8.encode('v2|$dir|$seq');
    final bulk = _bulkCipher;
    if (bulk != null && payload.length >= _bulkThreshold) {
      final sessionKey = _rxKey!;
      final result = await bulk(
        false,
        Uint8List.fromList(await sessionKey.extractBytes()),
        nonce,
        aad,
        payload is Uint8List ? payload : Uint8List.fromList(payload),
      );
      if (!identical(sessionKey, _rxKey)) throw StateError('Session changed');
      return result;
    }

    final macBytes = payload.sublist(12, 28);
    final ciphertext = payload.sublist(28);

    final box = SecretBox(ciphertext, nonce: nonce, mac: Mac(macBytes));
    return await _aesGcm.decrypt(box, secretKey: _rxKey!, aad: aad);
  }

  /// Decrypts and verifies AEAD tag BEFORE advancing the replay sequence window.
  Future<List<int>> decryptAndValidateSeq(int seq, List<int> payload) async {
    if (seq <= 0 || seq <= _rxSeq) {
      throw Exception('Replay or out-of-order sequence ($seq).');
    }
    final plain = await decryptPacket(seq, payload);
    if (!validateRxSeq(seq)) {
      throw Exception('Replay or out-of-order sequence ($seq).');
    }
    return plain;
  }
}
