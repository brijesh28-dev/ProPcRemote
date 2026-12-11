import 'package:flutter_test/flutter_test.dart';
import 'package:remote_app/core/models/protocol_models.dart';
import 'package:remote_app/core/security/protocol_v2_codec.dart';

void main() {
  test('ProtocolV2Codec parses WELCOME2, builds transcript with ephemeral keys, and formats AUTH2', () {
    const line = 'WELCOME2:pcIdPubB64:pcEphPubB64:srvNonceB64';
    final challenge = ProtocolV2Codec.parseWelcome2(line);

    expect(challenge, isNotNull);
    expect(challenge!.pcIdentityPubB64, 'pcIdPubB64');
    expect(challenge.pcEphemeralPubB64, 'pcEphPubB64');
    expect(challenge.serverNonceB64, 'srvNonceB64');

    final transcript = ProtocolV2Codec.buildAuthTranscript(
      deviceId: 'dev_1',
      mobileIdPubB64: 'mobId',
      pcIdPubB64: challenge.pcIdentityPubB64,
      pcEphPubB64: challenge.pcEphemeralPubB64,
      mobileEphPubB64: 'mobEph',
      serverNonceB64: challenge.serverNonceB64,
      clientNonceB64: 'cliNonce',
    );
    expect(
      transcript,
      'dev_1|mobId|pcIdPubB64|pcEphPubB64|mobEph|srvNonceB64|cliNonce',
    );

    final auth2 = ProtocolV2Codec.formatAuth2(
      deviceId: 'dev_1',
      deviceName: 'Pixel:9\nPro',
      mobileIdPubB64: 'mobId',
      mobileEphPubB64: 'mobEph',
      clientNonceB64: 'cliNonce',
      authMode: AuthMode.qrSecret,
      proofB64: 'proofB64',
    );
    expect(
      auth2,
      'AUTH2:dev_1:Pixel_9_Pro:mobId:mobEph:cliNonce:2:proofB64\n',
    );
  });

  test('QrPairingPayload parses v2 payload with qrSecret and host list', () {
    const raw =
        '{"v":2,"host":"192.168.1.50","hosts":["192.168.1.50","10.0.0.2"],"port":45556,"pin":"123456","qrSecret":"abc_123","pub":"pcPub"}';
    final parsed = QrPairingPayload.tryParse(raw);
    expect(parsed, isNotNull);
    expect(parsed!.hosts, ['192.168.1.50', '10.0.0.2']);
    expect(parsed.port, 45556);
    expect(parsed.pin, '123456');
    expect(parsed.qrSecret, 'abc_123');
    expect(parsed.pcIdentityPubB64, 'pcPub');
  });

  test('BoundedLineDecoder rejects lines exceeding maxBytes', () {
    final decoder = BoundedLineDecoder(maxLineBytes: 16);
    expect(() => decoder.addBytes('12345678901234567'.codeUnits), throwsFormatException);

    final decoder2 = BoundedLineDecoder(maxLineBytes: 32);
    final lines = decoder2.addBytes('HELLO\nWOR'.codeUnits);
    expect(lines, ['HELLO']);
    final lines2 = decoder2.addBytes('LD\n'.codeUnits);
    expect(lines2, ['WORLD']);
  });
}
