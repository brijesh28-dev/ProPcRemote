import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:remote_app/core/security/binary_frame_codec.dart';
import 'package:remote_app/core/security/crypto_service.dart';

void main() {
  test('MuxFrameDecoder & BinaryFrameCodec round-trip mixed text and encrypted binary chunk frames', () async {
    final host = CryptoService();
    final mobile = CryptoService();
    final hPub = await host.generateEphemeralKeyPair();
    final mPub = await mobile.generateEphemeralKeyPair();
    final salt = List<int>.generate(32, (i) => i + 5);

    await host.deriveSessionKeys(mPub, salt, isServer: true);
    await mobile.deriveSessionKeys(hPub, salt, isServer: false);

    final rng = Random(99);
    final rawChunk = Uint8List.fromList(List<int>.generate(32768 + 11, (_) => rng.nextInt(256)));
    final inner = BinaryFrameCodec.encodePutChunk(
      reqId: 42,
      path: r'C:\Inbox\demo.bin',
      offset: 2048,
      isFinal: false,
      data: rawChunk,
    );
    final seq = mobile.nextTxSeq();
    final wireBin = await BinaryFrameCodec.encodeEncryptedBinaryFrame(mobile, seq, inner);

    final builder = BytesBuilder(copy: false)
      ..add(utf8.encode('ENC2:0:PRE\n'))
      ..add(wireBin)
      ..add(utf8.encode('PONG\n'));
    final allBytes = builder.toBytes();

    final decoder = MuxFrameDecoder(
      maxTextLineBytes: 64 * 1024,
      maxBinaryFrameBytes: 16 * 1024 * 1024,
    );
    final frames = <MuxFrame>[];
    for (int off = 0; off < allBytes.length; off += 13) {
      final end = min(allBytes.length, off + 13);
      frames.addAll(decoder.addBytes(allBytes.sublist(off, end)));
    }

    expect(frames, hasLength(3));
    expect(frames[0].isBinary, isFalse);
    expect(frames[0].textLine, 'ENC2:0:PRE');

    expect(frames[1].isBinary, isTrue);
    final decBytes = await host.decryptAndValidateSeq(frames[1].sequence!, frames[1].binaryAeadPayload!);
    final parsed = BinaryFrameCodec.decodeInnerPayload(Uint8List.fromList(decBytes));
    expect(parsed.opcode, BinaryOpcode.putChunk);
    expect(parsed.reqId, 42);

    final put = BinaryFrameCodec.decodePutChunkBody(parsed.body);
    expect(put.path, r'C:\Inbox\demo.bin');
    expect(put.offset, 2048);
    expect(put.isFinal, isFalse);
    expect(put.data, rawChunk);

    expect(frames[2].isBinary, isFalse);
    expect(frames[2].textLine, 'PONG');
  });

  test('MuxFrameDecoder rejects oversized binary headers and invalid short frame lengths', () {
    final decoder = MuxFrameDecoder(maxTextLineBytes: 64 * 1024, maxBinaryFrameBytes: 1024 * 1024);
    expect(
      () => decoder.addBytes([BinaryFrameCodec.magicByte, 0x05, 0x00, 0x00, 0x00]),
      throwsFormatException,
    );

    final decoder2 = MuxFrameDecoder(maxTextLineBytes: 64 * 1024, maxBinaryFrameBytes: 1024 * 1024);
    expect(
      () => decoder2.addBytes([BinaryFrameCodec.magicByte, 0x00, 0x00, 0x00, 10]),
      throwsFormatException,
    );
  });
}
