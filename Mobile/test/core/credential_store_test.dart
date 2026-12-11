import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:remote_app/core/security/credential_store.dart';

void main() {
  test('InMemoryCredentialStore persists and clears identity & pairing secrets', () async {
    final store = InMemoryCredentialStore();
    await store.writeCredentials(
      const StoredCredentials(
        deviceId: 'dev1',
        privateKeyB64: 'privB64',
        pairingPin: '123456',
        pairTokenB64: 'tokB64',
        trustedPcPubB64: 'pcPub',
      ),
    );

    final loaded = await store.readCredentials();
    expect(loaded.deviceId, 'dev1');
    expect(loaded.privateKeyB64, 'privB64');
    expect(loaded.pairingPin, '123456');
    expect(loaded.pairTokenB64, 'tokB64');
    expect(loaded.trustedPcPubB64, 'pcPub');

    await store.clearPairingSecrets();
    final afterClear = await store.readCredentials();
    expect(afterClear.deviceId, 'dev1');
    expect(afterClear.privateKeyB64, 'privB64');
    expect(afterClear.pairingPin, isNull);
    expect(afterClear.pairTokenB64, isNull);
    expect(afterClear.trustedPcPubB64, isNull);
  });

  test('MigratingCredentialStore moves legacy SharedPreferences secrets and deletes plaintext keys', () async {
    SharedPreferences.setMockInitialValues({
      'device_id': 'legacy-dev',
      'device_x25519_priv': 'legacy-priv',
      'pairing_pin': '654321',
      'pair_token': 'legacy-tok',
      'trusted_pc_pub': 'legacy-pub',
    });
    final prefs = await SharedPreferences.getInstance();
    final inner = InMemoryCredentialStore();
    final migrating = MigratingCredentialStore(inner: inner, prefs: prefs);

    final creds = await migrating.readCredentials();
    expect(creds.deviceId, 'legacy-dev');
    expect(creds.privateKeyB64, 'legacy-priv');
    expect(creds.pairingPin, '654321');
    expect(creds.pairTokenB64, 'legacy-tok');
    expect(creds.trustedPcPubB64, 'legacy-pub');

    // Legacy plaintext keys must have been scrubbed from SharedPreferences
    expect(prefs.getString('device_x25519_priv'), isNull);
    expect(prefs.getString('pairing_pin'), isNull);
    expect(prefs.getString('pair_token'), isNull);
    expect(prefs.getString('trusted_pc_pub'), isNull);
  });
}
