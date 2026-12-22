using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using System.IO;
using System.Text;

namespace ProPcRemote.Backend.Protocol
{
    public enum BinaryOpcode : byte
    {
        TextCommand = 0x01,
        PutChunk = 0x02,
        GetChunkResponse = 0x03,
        ScreenshotResponse = 0x04,
        ErrorResponse = 0x05,
        OkResponse = 0x06,
        GetChunk = 0x07,
    }

    public readonly record struct DecodedInnerFrame(BinaryOpcode Opcode, uint RequestId, ReadOnlyMemory<byte> Body);
    public readonly record struct DecodedPutChunk(string Path, long Offset, bool IsFinal, ReadOnlyMemory<byte> Data);
    public readonly record struct DecodedGetChunk(string Path, long Offset, int Length);
    public readonly record struct MuxFrame(bool IsBinary, string? TextLine, long Sequence, byte[]? BinaryAeadPayload);

    public static class BinaryFrameCodec
    {
        public const byte MagicByte = 0x03;
        public const int MinBinaryBodyBytes = 8 + 28; // seq (8B) + AES-GCM wire overhead (12B nonce + 16B tag)

        public static byte[] EncodePutChunk(uint reqId, string path, long offset, bool isFinal, ReadOnlySpan<byte> data)
        {
            byte[] pathBytes = Encoding.UTF8.GetBytes(path);
            if (pathBytes.Length > ushort.MaxValue)
                throw new ArgumentException("Path too long for binary frame.", nameof(path));

            // [1B op][4B reqId][2B pathLen][pathUtf8][8B offset][1B flags][data]
            int total = 1 + 4 + 2 + pathBytes.Length + 8 + 1 + data.Length;
            byte[] buf = new byte[total];
            int pos = 0;
            buf[pos++] = (byte)BinaryOpcode.PutChunk;
            BinaryPrimitives.WriteUInt32BigEndian(buf.AsSpan(pos, 4), reqId);
            pos += 4;
            BinaryPrimitives.WriteUInt16BigEndian(buf.AsSpan(pos, 2), (ushort)pathBytes.Length);
            pos += 2;
            Buffer.BlockCopy(pathBytes, 0, buf, pos, pathBytes.Length);
            pos += pathBytes.Length;
            BinaryPrimitives.WriteInt64BigEndian(buf.AsSpan(pos, 8), offset);
            pos += 8;
            buf[pos++] = isFinal ? (byte)1 : (byte)0;
            data.CopyTo(buf.AsSpan(pos));
            return buf;
        }

        public static byte[] EncodeSimpleBinaryResponse(BinaryOpcode opcode, uint reqId, ReadOnlySpan<byte> payload)
        {
            byte[] buf = new byte[5 + payload.Length];
            buf[0] = (byte)opcode;
            BinaryPrimitives.WriteUInt32BigEndian(buf.AsSpan(1, 4), reqId);
            payload.CopyTo(buf.AsSpan(5));
            return buf;
        }

        public static byte[] EncodeEncryptedBinaryFrame(CryptoService crypto, long seq, byte[] innerPlaintext)
        {
            byte[] aead = crypto.EncryptPacket(seq, innerPlaintext);
            int bodyLen = 8 + aead.Length;
            byte[] wire = new byte[5 + bodyLen];
            wire[0] = MagicByte;
            BinaryPrimitives.WriteInt32BigEndian(wire.AsSpan(1, 4), bodyLen);
            BinaryPrimitives.WriteInt64BigEndian(wire.AsSpan(5, 8), seq);
            Buffer.BlockCopy(aead, 0, wire, 13, aead.Length);
            return wire;
        }

        public static DecodedInnerFrame DecodeInnerPayload(ReadOnlySpan<byte> plaintext)
        {
            if (plaintext.Length < 5)
                throw new InvalidDataException("Binary inner frame too short.");
            var op = (BinaryOpcode)plaintext[0];
            uint reqId = BinaryPrimitives.ReadUInt32BigEndian(plaintext.Slice(1, 4));
            byte[] body = plaintext.Slice(5).ToArray();
            return new DecodedInnerFrame(op, reqId, body);
        }

        public static DecodedPutChunk DecodePutChunkBody(ReadOnlySpan<byte> body)
        {
            if (body.Length < 2 + 8 + 1)
                throw new InvalidDataException("PUTCHUNK binary body too short.");
            int pathLen = BinaryPrimitives.ReadUInt16BigEndian(body.Slice(0, 2));
            if (body.Length < 2 + pathLen + 8 + 1)
                throw new InvalidDataException("Truncated PUTCHUNK binary path/metadata.");
            string path = Encoding.UTF8.GetString(body.Slice(2, pathLen));
            int pos = 2 + pathLen;
            long offset = BinaryPrimitives.ReadInt64BigEndian(body.Slice(pos, 8));
            pos += 8;
            bool isFinal = (body[pos++] & 1) != 0;
            byte[] data = body.Slice(pos).ToArray();
            return new DecodedPutChunk(path, offset, isFinal, data);
        }

        public static byte[] EncodeGetChunk(uint reqId, string path, long offset, int length)
        {
            byte[] pathBytes = Encoding.UTF8.GetBytes(path);
            if (pathBytes.Length > ushort.MaxValue)
                throw new ArgumentException("Path too long for binary frame.", nameof(path));

            // [1B op][4B reqId][2B pathLen][pathUtf8][8B offset][4B length]
            int total = 1 + 4 + 2 + pathBytes.Length + 8 + 4;
            byte[] buf = new byte[total];
            int pos = 0;
            buf[pos++] = (byte)BinaryOpcode.GetChunk;
            BinaryPrimitives.WriteUInt32BigEndian(buf.AsSpan(pos, 4), reqId);
            pos += 4;
            BinaryPrimitives.WriteUInt16BigEndian(buf.AsSpan(pos, 2), (ushort)pathBytes.Length);
            pos += 2;
            Buffer.BlockCopy(pathBytes, 0, buf, pos, pathBytes.Length);
            pos += pathBytes.Length;
            BinaryPrimitives.WriteInt64BigEndian(buf.AsSpan(pos, 8), offset);
            pos += 8;
            BinaryPrimitives.WriteInt32BigEndian(buf.AsSpan(pos, 4), length);
            return buf;
        }

        public static DecodedGetChunk DecodeGetChunkBody(ReadOnlySpan<byte> body)
        {
            if (body.Length < 2 + 8 + 4)
                throw new InvalidDataException("GETCHUNK binary body too short.");
            int pathLen = BinaryPrimitives.ReadUInt16BigEndian(body.Slice(0, 2));
            if (body.Length < 2 + pathLen + 8 + 4)
                throw new InvalidDataException("Truncated GETCHUNK binary path/metadata.");
            string path = Encoding.UTF8.GetString(body.Slice(2, pathLen));
            int pos = 2 + pathLen;
            long offset = BinaryPrimitives.ReadInt64BigEndian(body.Slice(pos, 8));
            pos += 8;
            int length = BinaryPrimitives.ReadInt32BigEndian(body.Slice(pos, 4));
            return new DecodedGetChunk(path, offset, length);
        }
    }

    /// <summary>
    /// Stateful incremental demultiplexer separating 0x03-prefixed binary BIN3 frames
    /// from newline-delimited UTF-8 control lines across arbitrary socket read boundaries.
    /// </summary>
    public sealed class MuxFrameDecoder
    {
        public int MaxTextLineBytes { get; set; }
        public int MaxBinaryFrameBytes { get; set; }

        private byte[] _buf = new byte[8192];
        private int _len;

        public MuxFrameDecoder(int maxTextLineBytes, int maxBinaryFrameBytes)
        {
            MaxTextLineBytes = maxTextLineBytes;
            MaxBinaryFrameBytes = maxBinaryFrameBytes;
        }

        public void Feed(ReadOnlySpan<byte> incoming, List<MuxFrame> output)
        {
            if (incoming.Length > 0)
            {
                EnsureCapacity(_len + incoming.Length);
                incoming.CopyTo(_buf.AsSpan(_len));
                _len += incoming.Length;
            }

            int pos = 0;
            while (pos < _len)
            {
                if (_buf[pos] == BinaryFrameCodec.MagicByte)
                {
                    if (_len - pos < 5)
                        break; // need 5-byte binary header

                    int bodyLen = BinaryPrimitives.ReadInt32BigEndian(_buf.AsSpan(pos + 1, 4));
                    if (bodyLen < BinaryFrameCodec.MinBinaryBodyBytes || bodyLen > MaxBinaryFrameBytes)
                    {
                        _len = 0;
                        throw new InvalidDataException($"Invalid BIN3 frame length {bodyLen} (max={MaxBinaryFrameBytes}).");
                    }

                    if (_len - pos < 5 + bodyLen)
                        break; // wait for full binary frame

                    long seq = BinaryPrimitives.ReadInt64BigEndian(_buf.AsSpan(pos + 5, 8));
                    byte[] aead = _buf.AsSpan(pos + 13, bodyLen - 8).ToArray();
                    output.Add(new MuxFrame(IsBinary: true, TextLine: null, Sequence: seq, BinaryAeadPayload: aead));
                    pos += 5 + bodyLen;
                }
                else
                {
                    int avail = _len - pos;
                    int nlRel = Array.IndexOf(_buf, (byte)'\n', pos, avail);
                    int chunkLen = nlRel >= 0 ? (nlRel - pos) : avail;

                    if (chunkLen > MaxTextLineBytes)
                    {
                        _len = 0;
                        throw new InvalidDataException($"Oversized text line frame (>{MaxTextLineBytes}B).");
                    }

                    if (nlRel < 0)
                        break;

                    string line = Encoding.UTF8.GetString(_buf, pos, chunkLen).TrimEnd('\r', '\n');
                    pos = nlRel + 1;
                    if (!string.IsNullOrEmpty(line))
                        output.Add(new MuxFrame(IsBinary: false, TextLine: line, Sequence: 0, BinaryAeadPayload: null));
                }
            }

            if (pos > 0)
            {
                int remaining = _len - pos;
                if (remaining > 0)
                    Buffer.BlockCopy(_buf, pos, _buf, 0, remaining);
                _len = remaining;
            }
        }

        private void EnsureCapacity(int required)
        {
            if (required <= _buf.Length) return;
            int nextSize = Math.Max(required, _buf.Length * 2);
            Array.Resize(ref _buf, nextSize);
        }
    }
}
