import 'package:flutter_secure_storage/flutter_secure_storage.dart' as fss;
import 'package:shared_preferences/shared_preferences.dart';

class StoredCredentials {
  final String? deviceId;
  final String? privateKeyB64;
  final String? pairingPin;
  final String? pairTokenB64;
  final String? trustedPcPubB64;

  const StoredCredentials({
    this.deviceId,
    this.privateKeyB64,
    this.pairingPin,
    this.pairTokenB64,
    this.trustedPcPubB64,
  });

  StoredCredentials copyWith({
    String? deviceId,
    String? privateKeyB64,
    String? pairingPin,
    bool clearPin = false,
    String? pairTokenB64,
    bool clearPairToken = false,
    String? trustedPcPubB64,
    bool clearTrustedPcPub = false,
  }) {
    return StoredCredentials(
      deviceId: deviceId ?? this.deviceId,
      privateKeyB64: privateKeyB64 ?? this.privateKeyB64,
      pairingPin: clearPin ? null : (pairingPin ?? this.pairingPin),
      pairTokenB64: clearPairToken ? null : (pairTokenB64 ?? this.pairTokenB64),
      trustedPcPubB64: clearTrustedPcPub ? null : (trustedPcPubB64 ?? this.trustedPcPubB64),
    );
  }
}

/// Platform storage port for cryptographic keys and pairing secrets.
abstract interface class CredentialStore {
  Future<StoredCredentials> readCredentials();
  Future<void> writeCredentials(StoredCredentials credentials);
  Future<void> clearPairingSecrets();
  Future<void> clearAll();
}

class SecureCredentialStore implements CredentialStore {
  static const _kDeviceId = 'sec_device_id';
  static const _kPrivKey = 'sec_device_x25519_priv';
  static const _kPin = 'sec_pairing_pin';
  static const _kPairToken = 'sec_pair_token';
  static const _kTrustedPcPub = 'sec_trusted_pc_pub';

  final fss.FlutterSecureStorage _storage;

  SecureCredentialStore({fss.FlutterSecureStorage? storage})
      : _storage = storage ??
            const fss.FlutterSecureStorage(
              aOptions: fss.AndroidOptions(),
            );

  @override
  Future<StoredCredentials> readCredentials() async {
    return StoredCredentials(
      deviceId: await _storage.read(key: _kDeviceId),
      privateKeyB64: await _storage.read(key: _kPrivKey),
      pairingPin: await _storage.read(key: _kPin),
      pairTokenB64: await _storage.read(key: _kPairToken),
      trustedPcPubB64: await _storage.read(key: _kTrustedPcPub),
    );
  }

  @override
  Future<void> writeCredentials(StoredCredentials credentials) async {
    Future<void> writeOrDelete(String key, String? val) async {
      if (val == null || val.isEmpty) {
        await _storage.delete(key: key);
      } else {
        await _storage.write(key: key, value: val);
      }
    }

    await writeOrDelete(_kDeviceId, credentials.deviceId);
    await writeOrDelete(_kPrivKey, credentials.privateKeyB64);
    await writeOrDelete(_kPin, credentials.pairingPin);
    await writeOrDelete(_kPairToken, credentials.pairTokenB64);
    await writeOrDelete(_kTrustedPcPub, credentials.trustedPcPubB64);
  }

  @override
  Future<void> clearPairingSecrets() async {
    await _storage.delete(key: _kPin);
    await _storage.delete(key: _kPairToken);
    await _storage.delete(key: _kTrustedPcPub);
  }

  @override
  Future<void> clearAll() async {
    await _storage.deleteAll();
  }
}

/// One-time migration wrapper that moves legacy plaintext SharedPreferences secrets
/// into the encrypted CredentialStore and deletes the plaintext keys.
class MigratingCredentialStore implements CredentialStore {
  static const _legacyKeys = (
    deviceId: 'device_id',
    privKey: 'device_x25519_priv',
    pin: 'pairing_pin',
    pairToken: 'pair_token',
    trustedPcPub: 'trusted_pc_pub',
  );

  final CredentialStore inner;
  final SharedPreferences prefs;

  MigratingCredentialStore({required this.inner, required this.prefs});

  @override
  Future<StoredCredentials> readCredentials() async {
    final current = await inner.readCredentials();
    final legacyDev = prefs.getString(_legacyKeys.deviceId);
    final legacyPriv = prefs.getString(_legacyKeys.privKey);
    final legacyPin = prefs.getString(_legacyKeys.pin);
    final legacyTok = prefs.getString(_legacyKeys.pairToken);
    final legacyPub = prefs.getString(_legacyKeys.trustedPcPub);

    final hasLegacy = [legacyDev, legacyPriv, legacyPin, legacyTok, legacyPub]
        .any((v) => v != null && v.isNotEmpty);

    if (!hasLegacy) return current;

    final merged = StoredCredentials(
      deviceId: current.deviceId ?? legacyDev,
      privateKeyB64: current.privateKeyB64 ?? legacyPriv,
      pairingPin: current.pairingPin ?? legacyPin,
      pairTokenB64: current.pairTokenB64 ?? legacyTok,
      trustedPcPubB64: current.trustedPcPubB64 ?? legacyPub,
    );

    await inner.writeCredentials(merged);
    await prefs.remove(_legacyKeys.deviceId);
    await prefs.remove(_legacyKeys.privKey);
    await prefs.remove(_legacyKeys.pin);
    await prefs.remove(_legacyKeys.pairToken);
    await prefs.remove(_legacyKeys.trustedPcPub);
    return merged;
  }

  @override
  Future<void> writeCredentials(StoredCredentials credentials) =>
      inner.writeCredentials(credentials);

  @override
  Future<void> clearPairingSecrets() => inner.clearPairingSecrets();

  @override
  Future<void> clearAll() => inner.clearAll();
}

/// Pure in-memory fake for tests.
class InMemoryCredentialStore implements CredentialStore {
  StoredCredentials _creds = const StoredCredentials();

  @override
  Future<StoredCredentials> readCredentials() async => _creds;

  @override
  Future<void> writeCredentials(StoredCredentials credentials) async {
    _creds = credentials;
  }

  @override
  Future<void> clearPairingSecrets() async {
    _creds = _creds.copyWith(
      clearPin: true,
      clearPairToken: true,
      clearTrustedPcPub: true,
    );
  }

  @override
  Future<void> clearAll() async {
    _creds = const StoredCredentials();
  }
}
