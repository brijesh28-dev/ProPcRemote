import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:remote_app/core/protocol/remote_result.dart';
import 'package:remote_app/core/security/binary_frame_codec.dart';
import 'package:remote_app/core/security/crypto_service.dart';
import 'package:remote_app/core/security/protocol_v2_codec.dart';
import 'package:remote_app/data/transport/pairing_handshake.dart';
import 'package:remote_app/data/transport/remote_socket_transport.dart';

void main() {
  test('RemoteFailure.fromWireResponse maps BLOCKED and ERROR tokens exhaustively', () {
    expect(RemoteResult.fromWireResponse('OK'), isA<RemoteSuccess<String>>());
    expect(
      (RemoteResult.fromWireResponse('BLOCKED:SAFE_MODE') as RemoteFailureResult<String>).failure,
      isA<SafeModeBlockedFailure>(),
    );
    expect(
      (RemoteResult.fromWireResponse('BLOCKED:INPUT_DISABLED') as RemoteFailureResult<String>).failure,
      isA<PolicyBlockedFailure>(),
    );
    expect(
      (RemoteResult.fromWireResponse('ERROR:OPEN_FAILED') as RemoteFailureResult<String>).failure,
      isA<RemoteCommandError>(),
    );
    expect(
      (RemoteResult.fromWireResponse(null) as RemoteFailureResult<String>).failure,
      isA<TimeoutFailure>(),
    );
  });

  test('RemoteSocketTransport completes loopback Protocol v2 handshake, CAPS:BIN3, text RPC, and binary chunk', () async {
    final serverCrypto = CryptoService();
    final serverIdPub = base64Encode(await serverCrypto.generateKeyPair());
    final serverEphPub = base64Encode(await serverCrypto.generateEphemeralKeyPair());
    final serverNonce = List<int>.generate(16, (i) => i + 1);
    final serverNonceB64 = base64Encode(serverNonce);
    const pin = '654321';

    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);

    final mux = MuxFrameDecoder(maxTextLineBytes: 64 * 1024, maxBinaryFrameBytes: 16 * 1024 * 1024);
    late Socket serverClient;
    final serverDone = Completer<void>();

    server.listen((sock) {
      serverClient = sock;
      sock.write('WELCOME2:$serverIdPub:$serverEphPub:$serverNonceB64\n');

      sock.listen((chunk) async {
        final frames = mux.addBytes(chunk);
        for (final f in frames) {
          if (!f.isBinary) {
            final line = f.textLine!;
            if (line.startsWith('AUTH2:')) {
              final parts = line.substring(6).split(':');
              final mobIdPub = parts[2];
              final mobEphPub = parts[3];
              final cliNonceB64 = parts[4];
              final proofB64 = parts[6];

              final salt = [...serverNonce, ...base64Decode(cliNonceB64)];
              await serverCrypto.deriveSessionKeys(base64Decode(mobEphPub), salt, isServer: true);
              final transcript = ProtocolV2Codec.buildAuthTranscript(
                deviceId: parts[0],
                mobileIdPubB64: mobIdPub,
                pcIdPubB64: serverIdPub,
                pcEphPubB64: serverEphPub,
                mobileEphPubB64: mobEphPub,
                serverNonceB64: serverNonceB64,
                clientNonceB64: cliNonceB64,
              );
              final ok = await serverCrypto.verifyProof(
                'C2S',
                transcript,
                utf8.encode(pin),
                base64Decode(proofB64),
              );
              expect(ok, isTrue);
              final s2c = await serverCrypto.computeProof('S2C', transcript, utf8.encode(pin));
              final readySeq = serverCrypto.nextTxSeq();
              final enc = await serverCrypto.encryptPacket(
                readySeq,
                utf8.encode('READY2:${base64Encode(s2c)}:tok_abc123'),
              );
              sock.write('ENC2:$readySeq:${base64Encode(enc)}\n');
            } else if (line.startsWith('ENC2:')) {
              final idx = line.indexOf(':', 5);
              final seq = int.parse(line.substring(5, idx));
              final plain = utf8.decode(
                await serverCrypto.decryptAndValidateSeq(seq, base64Decode(line.substring(idx + 1))),
              );
              if (plain.startsWith('REQ:')) {
                final c2 = plain.indexOf(':', 4);
                final reqId = plain.substring(4, c2);
                final cmd = plain.substring(c2 + 1);
                final rSeq = serverCrypto.nextTxSeq();
                final reply = cmd == 'CAPS:BIN3' ? 'RSP:$reqId:BIN3' : 'RSP:$reqId:OK';
                final enc = await serverCrypto.encryptPacket(rSeq, utf8.encode(reply));
                sock.write('ENC2:$rSeq:${base64Encode(enc)}\n');
              }
            }
          } else {
            final plain = await serverCrypto.decryptAndValidateSeq(f.sequence!, f.binaryAeadPayload!);
            final decoded = BinaryFrameCodec.decodeInnerPayload(Uint8List.fromList(plain));
            expect(decoded.opcode, BinaryOpcode.putChunk);
            final rSeq = serverCrypto.nextTxSeq();
            final okInner = Uint8List(5);
            okInner[0] = BinaryOpcode.okResponse.code;
            ByteData.sublistView(okInner).setUint32(1, decoded.reqId, Endian.big);
            final wire = await BinaryFrameCodec.encodeEncryptedBinaryFrame(serverCrypto, rSeq, okInner);
            sock.add(wire);
            if (!serverDone.isCompleted) serverDone.complete();
          }
        }
      });
    });

    final transport = RemoteSocketTransport();
    final mobPub = base64Encode(await transport.crypto.generateKeyPair());

    final completer = Completer<bool>();
    final handshake = PairingHandshakeCoordinator(
      crypto: transport.crypto,
      deviceId: 'dev_loop_1',
      deviceName: 'TestPhone',
      mobileIdPubB64: mobPub,
      pinOverride: pin,
      allowNewPc: true,
      allowLegacyV2: true,
    );

    transport.onTextLine = (line) async {
      if (!transport.handshakeComplete) {
        final step = await handshake.handlePreAuthOrReadyLine(line, sendEncrypted: transport.sendEncryptedLine);
        if (step.outboundRawLine != null) transport.writeRaw(step.outboundRawLine!);
        if (step.authenticated) {
          transport.markHandshakeComplete();
          if (!completer.isCompleted) completer.complete(true);
        }
      }
    };

    final connected = await transport.connect('127.0.0.1', server.port);
    expect(connected, isTrue);
    expect(await completer.future.timeout(const Duration(seconds: 4)), isTrue);

    final capsRes = await transport.sendTypedTextQuery('CAPS:BIN3');
    expect(capsRes, isA<RemoteSuccess<String>>());
    expect((capsRes as RemoteSuccess<String>).value, 'BIN3');

    final binRes = await transport.sendBinaryPutChunk(
      path: r'C:\Inbox\fast.bin',
      offset: 0,
      isFinal: false,
      data: Uint8List.fromList([1, 2, 3, 4, 5]),
    );
    expect(binRes, isA<RemoteSuccess<void>>());
    await serverDone.future.timeout(const Duration(seconds: 2));
    await transport.dispose();
    serverClient.destroy();
  });

  test('RemoteSocketTransport classifies bulk vs priority payloads accurately', () {
    expect(RemoteSocketTransport.isBulkPayload('MOUSE:MOVE:4:5'), isFalse);
    expect(RemoteSocketTransport.isBulkPayload('REQ:7:KEY:TYPE:hi'), isFalse);
    expect(RemoteSocketTransport.isBulkPayload('REQ:8:FILE:PUTCHUNK:C:\\a|0|1|AA=='), isTrue);
    expect(RemoteSocketTransport.isBulkPayload('REQ:9:FILE:GETCHUNK:C:\\a|0|1024'), isTrue);
  });
}
