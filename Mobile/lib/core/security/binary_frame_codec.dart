import 'dart:convert';
import 'dart:typed_data';
import 'crypto_service.dart';

enum BinaryOpcode {
  textCommand(0x01),
  putChunk(0x02),
  getChunkResponse(0x03),
  screenshotResponse(0x04),
  errorResponse(0x05),
  okResponse(0x06),
  getChunk(0x07);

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

  static Uint8List encodeGetChunk({
    required int reqId,
    required String path,
    required int offset,
    required int length,
  }) {
    final pathBytes = utf8.encode(path);
    if (pathBytes.length > 0xFFFF) {
      throw ArgumentError('Path too long for binary frame');
    }

    // [1B op][4B reqId][2B pathLen][pathUtf8][8B offset][4B length]
    final total = 1 + 4 + 2 + pathBytes.length + 8 + 4;
    final out = Uint8List(total);
    final bd = ByteData.sublistView(out);
    var pos = 0;
    out[pos++] = BinaryOpcode.getChunk.code;
    bd.setUint32(pos, reqId, Endian.big);
    pos += 4;
    bd.setUint16(pos, pathBytes.length, Endian.big);
    pos += 2;
    out.setRange(pos, pos + pathBytes.length, pathBytes);
    pos += pathBytes.length;
    bd.setInt64(pos, offset, Endian.big);
    pos += 8;
    bd.setInt32(pos, length, Endian.big);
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

/// Demultiplexer handling mixed 0x03 binary BIN3 frames and UTF-8 newline frames
/// using a contiguous growing Uint8List buffer to avoid boxed-int List copies.
class MuxFrameDecoder {
  MuxFrameDecoder({
    required this.maxTextLineBytes,
    required this.maxBinaryFrameBytes,
  });

  int maxTextLineBytes;
  int maxBinaryFrameBytes;
  Uint8List _buffer = Uint8List(16 * 1024);
  int _readPos = 0;
  int _writePos = 0;

  void _ensureCapacity(int additional) {
    final unread = _writePos - _readPos;
    if (_writePos + additional <= _buffer.length) return;
    if (unread + additional <= _buffer.length) {
      _buffer.setRange(0, unread, _buffer, _readPos);
      _readPos = 0;
      _writePos = unread;
      return;
    }
    var nextSize = _buffer.length * 2;
    while (nextSize < unread + additional) {
      nextSize *= 2;
    }
    final next = Uint8List(nextSize);
    next.setRange(0, unread, _buffer, _readPos);
    _buffer = next;
    _readPos = 0;
    _writePos = unread;
  }

  List<MuxFrame> addBytes(List<int> data) {
    if (data.isNotEmpty) {
      _ensureCapacity(data.length);
      _buffer.setRange(_writePos, _writePos + data.length, data);
      _writePos += data.length;
    }

    final frames = <MuxFrame>[];

    while (_readPos < _writePos) {
      final avail = _writePos - _readPos;
      if (_buffer[_readPos] == BinaryFrameCodec.magicByte) {
        if (avail < 5) break;

        final bodyLen =
            ByteData.sublistView(_buffer, _readPos + 1, _readPos + 5)
                .getInt32(0, Endian.big);
        if (bodyLen < BinaryFrameCodec.minBinaryBodyBytes ||
            bodyLen > maxBinaryFrameBytes) {
          reset();
          throw FormatException('Invalid BIN3 frame length $bodyLen.');
        }

        if (avail < 5 + bodyLen) break;

        final seq =
            ByteData.sublistView(_buffer, _readPos + 5, _readPos + 13)
                .getInt64(0, Endian.big);
        final aead = Uint8List.fromList(
          Uint8List.sublistView(_buffer, _readPos + 13, _readPos + 5 + bodyLen),
        );
        frames.add(MuxFrame.binary(seq, aead));
        _readPos += 5 + bodyLen;
      } else {
        var nlIndex = -1;
        for (var i = _readPos; i < _writePos; i++) {
          if (_buffer[i] == 10 /* '\n' */) {
            nlIndex = i;
            break;
          }
        }
        final chunkLen = nlIndex >= 0 ? (nlIndex - _readPos) : avail;
        if (chunkLen > maxTextLineBytes) {
          reset();
          throw FormatException('Incoming text frame exceeds $maxTextLineBytes bytes.');
        }
        if (nlIndex < 0) break;

        final lineBytes = Uint8List.sublistView(_buffer, _readPos, _readPos + chunkLen);
        final line = utf8.decode(lineBytes, allowMalformed: true).trim();
        _readPos = nlIndex + 1;
        if (line.isNotEmpty) {
          frames.add(MuxFrame.text(line));
        }
      }
    }

    if (_readPos == _writePos) {
      _readPos = 0;
      _writePos = 0;
    } else if (_readPos > 64 * 1024 && _readPos * 2 >= _writePos) {
      final unread = _writePos - _readPos;
      _buffer.setRange(0, unread, _buffer, _readPos);
      _readPos = 0;
      _writePos = unread;
    }
    return frames;
  }

  void reset() {
    _readPos = 0;
    _writePos = 0;
  }
}
