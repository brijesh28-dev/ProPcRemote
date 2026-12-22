import 'package:flutter_test/flutter_test.dart';
import 'package:remote_app/core/security/crypto_service.dart';
import 'package:remote_app/data/transport/pairing_handshake.dart';

void main() {
  test('plain-text AUTH_FAIL does not clear stored pair token', () async {
    final coordinator = PairingHandshakeCoordinator(
      crypto: CryptoService(),
      deviceId: 'phone-1',
      deviceName: 'Test Phone',
      mobileIdPubB64: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
      storedPairTokenB64: 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=',
    );

    final outcome = await coordinator.handlePreAuthOrReadyLine(
      'AUTH_FAIL',
      sendEncrypted: (_) async {},
    );

    expect(outcome.handled, isTrue);
    expect(outcome.clearStoredPairToken, isFalse);
    expect(outcome.authenticated, isFalse);
    expect(outcome.errorMessage, isNotNull);
  });
}
