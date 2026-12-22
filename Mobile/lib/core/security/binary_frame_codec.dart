import 'dart:convert';
import 'dart:typed_data';
import 'crypto_service.dart';

enum BinaryOpcode {
  textCommand(0x01),
  putChunk(0x02),
  getChunkResponse(0x03),
  screenshotResponse(0x04),
  errorResponse(0x05),
  okResponse(0x06);

  const BinaryOpcode(this.code);
  final int code;

  static BinaryOpcode? fromCode(int code) {
    for (final v in values) {
      if (v.code == code) return v;
    }
    return null;
  }
}

class DecodedInnerFrame {
  final BinaryOpcode opcode;
  final int reqId;
  final Uint8List body;

  const DecodedInnerFrame({
    required this.opcode,
    required this.reqId,
    required this.body,
  });
}

class DecodedPutChunk {
  final String path;
  final int offset;
  final bool isFinal;
  final Uint8List data;

  const DecodedPutChunk({
    required this.path,
    required this.offset,
    required this.isFinal,
    required this.data,
  });
}

class MuxFrame {
  final bool isBinary;
  final String? textLine;
  final int? sequence;
  final Uint8List? binaryAeadPayload;

  const MuxFrame.text(String this.textLine)
      : isBinary = false,
        sequence = null,
        binaryAeadPayload = null;

  const MuxFrame.binary(int this.sequence, Uint8List this.binaryAeadPayload)
      : isBinary = true,
        textLine = null;
}

class BinaryFrameCodec {
  static const int magicByte = 0x03;
  static const int minBinaryBodyBytes = 8 + 28;

  static Uint8List encodePutChunk({
    required int reqId,
    required String path,
    required int offset,
    required bool isFinal,
    required Uint8List data,
  }) {
    final pathBytes = utf8.encode(path);
    if (pathBytes.length > 0xFFFF) {
      throw ArgumentError('Path too long for binary frame');
    }

    final total = 1 + 4 + 2 + pathBytes.length + 8 + 1 + data.length;
    final out = Uint8List(total);
    final bd = ByteData.sublistView(out);
    var pos = 0;
    out[pos++] = BinaryOpcode.putChunk.code;
    bd.setUint32(pos, reqId, Endian.big);
    pos += 4;
    bd.setUint16(pos, pathBytes.length, Endian.big);
    pos += 2;
    out.setRange(pos, pos + pathBytes.length, pathBytes);
    pos += pathBytes.length;
    bd.setInt64(pos, offset, Endian.big);
    pos += 8;
    out[pos++] = isFinal ? 1 : 0;
    out.setRange(pos, pos + data.length, data);
    return out;
  }

  static Future<Uint8List> encodeEncryptedBinaryFrame(
    CryptoService crypto,
    int seq,
    Uint8List innerPlaintext,
  ) async {
    final aead = await crypto.encryptPacket(seq, innerPlaintext);
    final bodyLen = 8 + aead.length;
    final out = Uint8List(5 + bodyLen);
    final bd = ByteData.sublistView(out);
    out[0] = magicByte;
    bd.setUint32(1, bodyLen, Endian.big);
    bd.setInt64(5, seq, Endian.big);
    out.setRange(13, 13 + aead.length, aead);
    return out;
  }

  static DecodedInnerFrame decodeInnerPayload(Uint8List plaintext) {
    if (plaintext.length < 5) {
      throw const FormatException('Binary inner frame too short.');
    }
    final op = BinaryOpcode.fromCode(plaintext[0]);
    if (op == null) {
      throw FormatException('Unknown binary opcode: ${plaintext[0]}');
    }
    final reqId = ByteData.sublistView(plaintext, 1, 5).getUint32(0, Endian.big);
    return DecodedInnerFrame(
      opcode: op,
      reqId: reqId,
      body: Uint8List.sublistView(plaintext, 5),
    );
  }

  static DecodedPutChunk decodePutChunkBody(Uint8List body) {
    if (body.length < 2 + 8 + 1) {
      throw const FormatException('PUTCHUNK binary body too short.');
    }
    final bd = ByteData.sublistView(body);
    final pathLen = bd.getUint16(0, Endian.big);
    if (body.length < 2 + pathLen + 8 + 1) {
      throw const FormatException('Truncated PUTCHUNK binary body.');
    }
    final path = utf8.decode(Uint8List.sublistView(body, 2, 2 + pathLen));
    var pos = 2 + pathLen;
    final offset = bd.getInt64(pos, Endian.big);
    pos += 8;
    final isFinal = (body[pos++] & 1) != 0;
    final data = Uint8List.fromList(Uint8List.sublistView(body, pos));
    return DecodedPutChunk(
      path: path,
      offset: offset,
      isFinal: isFinal,
      data: data,
    );
  }
}

/// Demultiplexer handling mixed 0x03 binary BIN3 frames and UTF-8 newline frames.
class MuxFrameDecoder {
  MuxFrameDecoder({
    required this.maxTextLineBytes,
    required this.maxBinaryFrameBytes,
  });

  int maxTextLineBytes;
  int maxBinaryFrameBytes;
  final List<int> _buffer = [];

  List<MuxFrame> addBytes(List<int> data) {
    if (data.isNotEmpty) {
      _buffer.addAll(data);
    }

    final frames = <MuxFrame>[];
    var pos = 0;

    while (pos < _buffer.length) {
      if (_buffer[pos] == BinaryFrameCodec.magicByte) {
        if (_buffer.length - pos < 5) break;

        final header = Uint8List.fromList(_buffer.sublist(pos + 1, pos + 5));
        final bodyLen = ByteData.sublistView(header).getInt32(0, Endian.big);
        if (bodyLen < BinaryFrameCodec.minBinaryBodyBytes ||
            bodyLen > maxBinaryFrameBytes) {
          _buffer.clear();
          throw FormatException('Invalid BIN3 frame length $bodyLen.');
        }

        if (_buffer.length - pos < 5 + bodyLen) break;

        final seqBytes = Uint8List.fromList(_buffer.sublist(pos + 5, pos + 13));
        final seq = ByteData.sublistView(seqBytes).getInt64(0, Endian.big);
        final aead = Uint8List.fromList(_buffer.sublist(pos + 13, pos + 5 + bodyLen));
        frames.add(MuxFrame.binary(seq, aead));
        pos += 5 + bodyLen;
      } else {
        final nlIndex = _buffer.indexOf(10 /* '\n' */, pos);
        final chunkLen = nlIndex >= 0 ? (nlIndex - pos) : (_buffer.length - pos);
        if (chunkLen > maxTextLineBytes) {
          _buffer.clear();
          throw FormatException('Incoming text frame exceeds $maxTextLineBytes bytes.');
        }
        if (nlIndex < 0) break;

        final lineBytes = _buffer.sublist(pos, pos + chunkLen);
        final line = utf8.decode(lineBytes, allowMalformed: true).trim();
        pos = nlIndex + 1;
        if (line.isNotEmpty) {
          frames.add(MuxFrame.text(line));
        }
      }
    }

    if (pos > 0) {
      _buffer.removeRange(0, pos);
    }
    return frames;
  }

  void reset() => _buffer.clear();
}
