import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import '../../core/protocol/remote_result.dart';
import '../../core/security/binary_frame_codec.dart';
import '../../core/security/crypto_service.dart';
import '../../core/security/protocol_v2_codec.dart';

/// Pure-Dart encrypted TCP transport supporting mixed ENC2 text and BIN3 binary frames,
/// serialized TX writes, decrypt-before-seq-advance, and correlated queries.
class RemoteSocketTransport {
  final CryptoService crypto;
  final MuxFrameDecoder _mux = MuxFrameDecoder(
    maxTextLineBytes: ProtocolV2Codec.maxPreAuthLineBytes,
    maxBinaryFrameBytes: ProtocolV2Codec.maxPostAuthLineBytes,
  );

  Socket? _socket;
  final Queue<Future<void> Function()> _priorityTxQueue = Queue();
  final Queue<Future<void> Function()> _bulkTxQueue = Queue();
  bool _txPumping = false;
  bool _handshakeComplete = false;
  int _nextReqId = 0;

  final Map<int, Completer<String?>> _pendingTextQueries = {};
  final Map<int, Completer<RemoteResult<Uint8List>>> _pendingBinaryQueries = {};

  FutureOr<void> Function(String line)? onTextLine;
  void Function(int packetCount)? onTxPacket;
  void Function()? onRxPacket;
  void Function()? onDisconnected;
  void Function(String msg)? onLog;

  RemoteSocketTransport({CryptoService? crypto}) : crypto = crypto ?? CryptoService();

  bool get isSocketOpen => _socket != null;
  bool get handshakeComplete => _handshakeComplete;

  Future<bool> connect(
    String ip,
    int port, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    await closeSocketOnly();
    _handshakeComplete = false;
    crypto.resetSession();
    _mux.maxTextLineBytes = ProtocolV2Codec.maxPreAuthLineBytes;
    _mux.reset();

    final sock = await Socket.connect(ip, port, timeout: timeout);
    sock.encoding = utf8;
    try {
      sock.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
    _socket = sock;

    // A small control packet must never overtake a pending native decrypt.
    // Pause input until this batch is authenticated, including across awaits.
    void disconnected() {
      if (identical(sock, _socket)) _handleDisconnectInternal();
    }
    late final StreamSubscription<Uint8List> subscription;
    subscription = sock.listen(
      (data) {
        if (!identical(sock, _socket)) return;
        subscription.pause(_processChunkAsync(sock, data));
      },
      onError: (_) => disconnected(),
      onDone: disconnected,
      cancelOnError: true,
    );
    return true;
  }

  void markHandshakeComplete() {
    _handshakeComplete = true;
    _mux.maxTextLineBytes = ProtocolV2Codec.maxPostAuthLineBytes;
  }

  void writeRaw(String rawLine) {
    _socket?.write(rawLine);
  }

  static bool isBulkPayload(String payload) {
    var body = payload;
    if (body.startsWith('REQ:')) {
      final idx = body.indexOf(':', 4);
      if (idx > 4) body = body.substring(idx + 1);
    }
    return body.startsWith('FILE:PUTCHUNK:') || body.startsWith('FILE:GETCHUNK:');
  }

  Future<void> _enqueueTx(Future<void> Function() task, {required bool priority}) {
    final done = Completer<void>();
    final owner = _socket;
    Future<void> wrapped() async {
      try {
        await task();
        if (!done.isCompleted) done.complete();
      } catch (e) {
        if (!done.isCompleted) done.complete();
        if (!identical(owner, _socket)) return;
        onLog?.call('Encrypted send error: $e');
        _handleDisconnectInternal();
      }
    }

    if (priority) {
      _priorityTxQueue.add(wrapped);
    } else {
      _bulkTxQueue.add(wrapped);
    }
    _scheduleTxPump();
    return done.future;
  }

  void _scheduleTxPump() {
    if (_txPumping) return;
    _txPumping = true;
    unawaited(_pumpTxLoop());
  }

  Future<void> _pumpTxLoop() async {
    try {
      while (_priorityTxQueue.isNotEmpty || _bulkTxQueue.isNotEmpty) {
        final next = _priorityTxQueue.isNotEmpty
            ? _priorityTxQueue.removeFirst()
            : _bulkTxQueue.removeFirst();
        await next();
      }
    } finally {
      _txPumping = false;
      if (_priorityTxQueue.isNotEmpty || _bulkTxQueue.isNotEmpty) {
        _scheduleTxPump();
      }
    }
  }

  Future<void> sendEncryptedLine(String payload) {
    final isPriority = !isBulkPayload(payload);
    return _enqueueTx(() async {
      final sock = _socket;
      if (sock == null || !crypto.isReady) return;
      final seq = crypto.nextTxSeq();
      final encrypted = await crypto.encryptPacket(seq, utf8.encode(payload));
      sock.write('ENC2:$seq:${base64Encode(encrypted)}\n');
      onTxPacket?.call(1);
    }, priority: isPriority);
  }

  Future<String?> sendTextQuery(
    String query, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (_socket == null || !_handshakeComplete) return null;
    final reqId = ++_nextReqId;
    final completer = Completer<String?>();
    _pendingTextQueries[reqId] = completer;
    unawaited(sendEncryptedLine('REQ:$reqId:$query'));
    try {
      return await completer.future.timeout(timeout, onTimeout: () => null);
    } catch (_) {
      return null;
    } finally {
      _pendingTextQueries.remove(reqId);
    }
  }

  Future<RemoteResult<String>> sendTypedTextQuery(
    String query, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (_socket == null || !_handshakeComplete) {
      return const RemoteFailureResult<String>(DisconnectedFailure());
    }
    final rsp = await sendTextQuery(query, timeout: timeout);
    return RemoteResult.fromWireResponse(rsp);
  }

  Future<RemoteResult<void>> sendBinaryPutChunk({
    required String path,
    required int offset,
    required bool isFinal,
    required Uint8List data,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final sock = _socket;
    if (sock == null || !_handshakeComplete || !crypto.isReady) {
      return const RemoteFailureResult<void>(DisconnectedFailure());
    }
    final reqId = ++_nextReqId;
    final completer = Completer<RemoteResult<Uint8List>>();
    _pendingBinaryQueries[reqId] = completer;

    final inner = BinaryFrameCodec.encodePutChunk(
      reqId: reqId,
      path: path,
      offset: offset,
      isFinal: isFinal,
      data: data,
    );

    unawaited(_enqueueTx(() async {
      final active = _socket;
      if (active == null || !crypto.isReady) return;
      final seq = crypto.nextTxSeq();
      final wire = await BinaryFrameCodec.encodeEncryptedBinaryFrame(crypto, seq, inner);
      active.add(wire);
      onTxPacket?.call(1);
    }, priority: false).catchError((e) {
      if (!completer.isCompleted) {
        completer.complete(RemoteFailureResult<Uint8List>(IoFailure('$e')));
      }
    }));

    try {
      final res = await completer.future.timeout(
        timeout,
        onTimeout: () => const RemoteFailureResult<Uint8List>(TimeoutFailure()),
      );
      return switch (res) {
        RemoteSuccess<Uint8List>() => const RemoteSuccess<void>(null),
        RemoteFailureResult<Uint8List>(:final failure) => RemoteFailureResult<void>(failure),
      };
    } finally {
      _pendingBinaryQueries.remove(reqId);
    }
  }

  Future<RemoteResult<Uint8List>> sendBinaryGetChunk({
    required String path,
    required int offset,
    required int length,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final sock = _socket;
    if (sock == null || !_handshakeComplete || !crypto.isReady) {
      return const RemoteFailureResult<Uint8List>(DisconnectedFailure());
    }
    final reqId = ++_nextReqId;
    final completer = Completer<RemoteResult<Uint8List>>();
    _pendingBinaryQueries[reqId] = completer;

    final inner = BinaryFrameCodec.encodeGetChunk(
      reqId: reqId,
      path: path,
      offset: offset,
      length: length,
    );

    unawaited(_enqueueTx(() async {
      final active = _socket;
      if (active == null || !crypto.isReady) return;
      final seq = crypto.nextTxSeq();
      final wire = await BinaryFrameCodec.encodeEncryptedBinaryFrame(crypto, seq, inner);
      active.add(wire);
      onTxPacket?.call(1);
    }, priority: false).catchError((e) {
      if (!completer.isCompleted) {
        completer.complete(RemoteFailureResult<Uint8List>(IoFailure('$e')));
      }
    }));

    try {
      return await completer.future.timeout(
        timeout,
        onTimeout: () => const RemoteFailureResult<Uint8List>(TimeoutFailure()),
      );
    } finally {
      _pendingBinaryQueries.remove(reqId);
    }
  }

  Future<void> _processChunkAsync(Socket source, Uint8List data) async {
    try {
      final frames = _mux.addBytes(data);
      for (final f in frames) {
        if (!identical(source, _socket)) return;
        if (f.isBinary) {
          final plain = await crypto.decryptAndValidateSeq(f.sequence!, f.binaryAeadPayload!);
          if (!identical(source, _socket)) return;
          onRxPacket?.call();
          final inner = BinaryFrameCodec.decodeInnerPayload(
            plain is Uint8List ? plain : Uint8List.fromList(plain),
          );
          final pending = _pendingBinaryQueries.remove(inner.reqId);
          if (pending != null && !pending.isCompleted) {
            if (inner.opcode == BinaryOpcode.errorResponse) {
              final err = utf8.decode(inner.body);
              final mapped = RemoteResult.fromWireResponse(err).failureOrNull ??
                  RemoteCommandError(err, err);
              pending.complete(RemoteFailureResult<Uint8List>(mapped));
            } else {
              pending.complete(RemoteSuccess<Uint8List>(inner.body));
            }
          }
          continue;
        }

        var line = f.textLine!;
        if (line.startsWith('ENC2:')) {
          final secondColon = line.indexOf(':', 5);
          if (secondColon <= 5) continue;
          final seq = int.tryParse(line.substring(5, secondColon));
          if (seq == null) continue;
          final encrypted = base64Decode(line.substring(secondColon + 1));
          final plainBytes = await crypto.decryptAndValidateSeq(seq, encrypted);
          if (!identical(source, _socket)) return;
          onRxPacket?.call();
          line = utf8.decode(plainBytes);
          if (!_handshakeComplete &&
              (line.startsWith('READY3:') || line.startsWith('READY2:'))) {
            await onTextLine?.call(line);
            continue;
          }
        }

        if (_tryResolveTextResponse(line)) continue;
        await onTextLine?.call(line);
      }
    } catch (e) {
      if (!identical(source, _socket)) return;
      onLog?.call('Transport frame/decrypt error: $e');
      _handleDisconnectInternal();
    }
  }

  bool _tryResolveTextResponse(String line) {
    if (!line.startsWith('RSP:')) return false;
    final rest = line.substring(4);
    final firstColon = rest.indexOf(':');
    if (firstColon <= 0) return false;
    final reqId = int.tryParse(rest.substring(0, firstColon));
    if (reqId == null || !_pendingTextQueries.containsKey(reqId)) return false;
    final completer = _pendingTextQueries.remove(reqId)!;
    final payload = rest.substring(firstColon + 1);
    if (!completer.isCompleted) {
      completer.complete(stripWirePayloadPrefix(payload));
    }
    return true;
  }

  static String stripWirePayloadPrefix(String payload) {
    const prefixes = [
      'FILE_LIST:',
      'FILE_INBOX:',
      'FILE_QUICK:',
      'FILE_HASH:',
      'FILE_PARTSIZE:',
      'FILE_INFO:',
      'FILE_DATA:',
      'FILE_CHUNK:',
      'CLIPBOARD:',
      'SYSINFO:',
      'SCREENSHOT:',
      'APPS:',
      'PROCESSES:',
      'DISPLAYS:',
    ];
    for (final p in prefixes) {
      if (payload.startsWith(p)) return payload.substring(p.length);
    }
    return payload;
  }

  void _handleDisconnectInternal() {
    closeSocketOnlySync();
    _failPendingQueries();
    onDisconnected?.call();
  }

  void _failPendingQueries() {
    for (final c in _pendingTextQueries.values) {
      if (!c.isCompleted) c.complete(null);
    }
    _pendingTextQueries.clear();
    for (final c in _pendingBinaryQueries.values) {
      if (!c.isCompleted) {
        c.complete(const RemoteFailureResult<Uint8List>(DisconnectedFailure()));
      }
    }
    _pendingBinaryQueries.clear();
  }

  Future<void> closeSocketOnly() async {
    closeSocketOnlySync();
  }

  void closeSocketOnlySync() {
    _priorityTxQueue.clear();
    _bulkTxQueue.clear();
    try {
      _socket?.destroy();
    } catch (_) {}
    _socket = null;
    _handshakeComplete = false;
  }

  Future<void> dispose() async {
    if (_socket != null && crypto.isReady) {
      try {
        await sendEncryptedLine('BYE');
        await _socket?.flush();
      } catch (_) {}
    }
    closeSocketOnlySync();
    _failPendingQueries();
  }
}
