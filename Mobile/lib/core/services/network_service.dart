import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/protocol_models.dart';
import '../providers/app_providers.dart';
import '../security/crypto_service.dart';
import '../security/protocol_v2_codec.dart';

export '../models/protocol_models.dart';

class NetworkService extends Notifier<NetworkState> {
  RawDatagramSocket? _udpSocket;
  Socket? _tcpSocket;
  Timer? _discoveryTimer;
  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;
  final BoundedLineDecoder _lineDecoder =
      BoundedLineDecoder(maxLineBytes: ProtocolV2Codec.maxPreAuthLineBytes);
  final CryptoService _crypto = CryptoService();
  Future<void> _txChain = Future.value();

  String? _pairingPin;
  String? _pairTokenB64;
  String? _trustedPcPubB64;
  String? _deviceId;
  String? _pubKeyB64;
  String? _lastHost;
  int _lastPort = 45556;
  bool _autoConnectEnabled = true;
  bool _autoReconnectEnabled = true;

  bool _manualDisconnect = false;
  bool _connectingFromQr = false;
  bool _isConnecting = false;
  bool _authFailed = false;
  int _connectionEpoch = 0;
  int _reconnectAttempts = 0;
  DateTime? _lastPingSentAt;
  DateTime? _lastRxAt;

  // Active Protocol v2 handshake scratch state
  bool _handshakeComplete = false;
  String? _pendingPinOverride;
  String? _pendingQrSecretOverride;
  String? _pendingExpectedPcPubB64;
  bool _pendingAllowNewPc = false;
  String? _pendingPcIdPubB64;
  String? _pendingTranscript;
  List<int>? _pendingAuthSecret;
  Completer<bool>? _authCompleter;

  int _nextReqId = 0;
  final Map<int, Completer<String?>> _pendingQueries = {};
  final StreamController<IncomingFileOffer> _offerController =
      StreamController<IncomingFileOffer>.broadcast();
  final StreamController<String> _cancelledOfferController =
      StreamController<String>.broadcast();

  Stream<IncomingFileOffer> get incomingFileOffers => _offerController.stream;
  Stream<String> get cancelledOfferIds => _cancelledOfferController.stream;

  static const int _discoveryPort = 45555;
  static const String _lastHostPrefKey = 'last_pc_host';
  static const String _lastPortPrefKey = 'last_pc_port';

  @override
  NetworkState build() {
    ref.onDispose(_disposeResources);

    Future.microtask(() async {
      await _initIdentityAndPrefs();
      if (!_autoConnectEnabled) return;
      if (_lastHost != null && _lastHost!.isNotEmpty) {
        await _connectTcp(_lastHost!, _lastPort, _lastHost!);
      }
      if (!state.isConnected && !_authFailed) {
        unawaited(startDiscovery());
      }
    });
    return const NetworkState();
  }

  void _disposeResources() {
    _connectionEpoch++;
    _reconnectTimer?.cancel();
    _heartbeatTimer?.cancel();
    _discoveryTimer?.cancel();
    _udpSocket?.close();
    _closeActiveSocket();
    for (final c in _pendingQueries.values) {
      if (!c.isCompleted) c.complete(null);
    }
    _pendingQueries.clear();
    unawaited(_offerController.close());
    unawaited(_cancelledOfferController.close());
  }

  Future<void> _initIdentityAndPrefs() async {
    final prefs = ref.read(sharedPreferencesProvider);
    final store = ref.read(credentialStoreProvider);
    var creds = await store.readCredentials();

    _lastHost = prefs.getString(_lastHostPrefKey);
    _lastPort = prefs.getInt(_lastPortPrefKey) ?? 45556;
    _autoConnectEnabled = prefs.getBool('set_autoConnect') ?? true;
    _autoReconnectEnabled = prefs.getBool('set_autoReconnect') ?? true;

    var deviceId = creds.deviceId;
    var needsSave = false;
    if (deviceId == null || deviceId.isEmpty) {
      final rnd = Random.secure();
      deviceId = List.generate(
        16,
        (_) => rnd.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      needsSave = true;
    }

    List<int>? savedPriv;
    if (creds.privateKeyB64 != null && creds.privateKeyB64!.isNotEmpty) {
      try {
        savedPriv = base64Decode(creds.privateKeyB64!);
      } catch (_) {}
    }

    final pubBytes = await _crypto.generateKeyPair(savedPrivateKey: savedPriv);
    _pubKeyB64 = base64Encode(pubBytes);

    var privB64 = creds.privateKeyB64;
    if (savedPriv == null) {
      final privBytes = await _crypto.extractPrivateKey();
      privB64 = base64Encode(privBytes);
      needsSave = true;
    }

    if (needsSave) {
      creds = creds.copyWith(deviceId: deviceId, privateKeyB64: privB64);
      await store.writeCredentials(creds);
    }

    _deviceId = deviceId;
    _pairingPin = creds.pairingPin;
    _pairTokenB64 = creds.pairTokenB64;
    _trustedPcPubB64 = creds.trustedPcPubB64;

    state = state.copyWith(
      deviceId: _deviceId,
      mobilePubKeyB64: _pubKeyB64,
      trustedPcPubB64: _trustedPcPubB64,
      hasPairToken: _pairTokenB64 != null && _pairTokenB64!.isNotEmpty,
    );
    _log('Identity initialized in encrypted store');
  }

  void setConnectionPreferences({bool? autoConnect, bool? autoReconnect}) {
    if (autoConnect != null) _autoConnectEnabled = autoConnect;
    if (autoReconnect != null) _autoReconnectEnabled = autoReconnect;
  }

  Future<void> savePairingPin(String pin) async {
    final store = ref.read(credentialStoreProvider);
    final current = await store.readCredentials();
    await store.writeCredentials(
      current.copyWith(pairingPin: pin, clearPairToken: true),
    );
    _pairingPin = pin;
    _pairTokenB64 = null;
    _authFailed = false;
    _reconnectAttempts = 0;
    state = state.copyWith(clearStatusMessage: true, hasPairToken: false);
    _log('Pairing PIN saved securely.');
  }

  Future<void> clearPairingPin() async {
    final store = ref.read(credentialStoreProvider);
    await store.clearPairingSecrets();
    _pairingPin = null;
    _pairTokenB64 = null;
    _trustedPcPubB64 = null;
    _authFailed = false;
    state = state.copyWith(clearTrustedPcPub: true, hasPairToken: false);
    _log('Pairing credentials cleared.');
  }

  Future<void> resetAll() async {
    await disconnect();
    final prefs = ref.read(sharedPreferencesProvider);
    final store = ref.read(credentialStoreProvider);
    await store.clearAll();
    await prefs.clear();
    _pairingPin = null;
    _pairTokenB64 = null;
    _trustedPcPubB64 = null;
    _lastHost = null;
    _lastPort = 45556;
    _authFailed = false;
    await _initIdentityAndPrefs();
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Discovery
  // ───────────────────────────────────────────────────────────────────────────

  Future<void> startDiscovery() async {
    if (state.isConnected || state.isDiscovering) return;
    _manualDisconnect = false;
    _authFailed = false;
    _reconnectTimer?.cancel();

    _log('Starting LAN UDP discovery…');
    state = state.copyWith(isDiscovering: true, clearStatusMessage: true);

    try {
      _udpSocket?.close();
      _udpSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, _discoveryPort);
      _udpSocket!.broadcastEnabled = true;

      _udpSocket!.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = _udpSocket?.receive();
        if (dg == null) return;

        final msg = utf8.decode(dg.data, allowMalformed: true);
        if (msg.startsWith('PROPC_ACK:') || msg.startsWith('PROPC_HERE:')) {
          final parts = msg.split(':');
          if (parts.length >= 3) {
            final host = parts[1];
            final port = int.tryParse(parts[2]);
            if (port != null && !state.isConnected && !_isConnecting && !_authFailed) {
              _log('Discovered PC "$host" at ${dg.address.address}:$port');
              unawaited(_connectTcp(dg.address.address, port, host));
            }
          }
        }
      });

      _discoveryTimer?.cancel();
      _discoveryTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        if (state.isConnected || _authFailed) {
          _discoveryTimer?.cancel();
          return;
        }
        _sendPing();
      });

      _sendPing();
    } catch (e) {
      _log('Discovery error: $e');
      state = state.copyWith(isDiscovering: false);
    }
  }

  void _sendPing() {
    try {
      final data = utf8.encode('PROPC_DISCOVER');
      _udpSocket?.send(data, InternetAddress('255.255.255.255'), _discoveryPort);
    } catch (_) {}
  }

  Future<bool> connectToIp(String ip, {int port = 45556, String? pin}) async {
    if (pin != null && pin.isNotEmpty) {
      await savePairingPin(pin);
    }
    await disconnect();
    _manualDisconnect = false;
    _authFailed = false;
    _reconnectAttempts = 0;
    _lastPort = port;
    _log('Manual connect to $ip:$port…');
    state = state.copyWith(isDiscovering: true, clearStatusMessage: true);

    final completer = Completer<bool>();
    _authCompleter = completer;
    final ok = await _connectTcp(
      ip.trim(),
      port,
      ip.trim(),
      overridePin: pin,
      allowNewPc: true,
    );
    if (!ok) {
      _authCompleter = null;
      state = state.copyWith(
        isDiscovering: false,
        statusMessage: state.statusMessage ?? 'Unable to reach $ip:$port',
      );
      return false;
    }
    final authed = await completer.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => false,
    );
    _authCompleter = null;
    if (!authed) {
      _closeActiveSocket();
      state = state.copyWith(
        isDiscovering: false,
        statusMessage: state.statusMessage ?? 'Authentication timed out',
      );
    }
    return authed;
  }

  Future<bool> connectFromQr(String qrJson) async {
    _connectingFromQr = true;
    try {
      final parsed = QrPairingPayload.tryParse(qrJson);
      if (parsed == null) {
        state = state.copyWith(isDiscovering: false, statusMessage: 'Invalid QR code');
        return false;
      }

      if (parsed.pin.isNotEmpty) {
        await savePairingPin(parsed.pin);
      }
      await disconnect();
      _manualDisconnect = false;
      _authFailed = false;
      _lastPort = parsed.port;
      state = state.copyWith(isDiscovering: true, clearStatusMessage: true);

      for (final ip in parsed.hosts) {
        final completer = Completer<bool>();
        _authCompleter = completer;
        final tcpOk = await _connectTcp(
          ip,
          parsed.port,
          ip,
          overridePin: parsed.pin.isNotEmpty ? parsed.pin : null,
          overrideQrSecret: parsed.qrSecret,
          expectedPcPub: parsed.pcIdentityPubB64,
          allowNewPc: true,
        );
        if (!tcpOk) {
          _authCompleter = null;
          continue;
        }
        final authed = await completer.future.timeout(
          const Duration(seconds: 6),
          onTimeout: () => false,
        );
        _authCompleter = null;
        if (authed) return true;
        _closeActiveSocket();
      }
      state = state.copyWith(
        isDiscovering: false,
        statusMessage: state.statusMessage ?? 'Could not pair via QR',
      );
      return false;
    } catch (e) {
      _log('QR parse/connect error: $e');
      state = state.copyWith(isDiscovering: false, statusMessage: 'Invalid QR payload');
      return false;
    } finally {
      _authCompleter = null;
      _connectingFromQr = false;
    }
  }

  // ───────────────────────────────────────────────────────────────────────────
  // TCP connection (Epoch-guarded)
  // ───────────────────────────────────────────────────────────────────────────

  Future<bool> _connectTcp(
    String ip,
    int port,
    String host, {
    String? overridePin,
    String? overrideQrSecret,
    String? expectedPcPub,
    bool allowNewPc = false,
  }) async {
    if (state.isConnected || _isConnecting) return state.isConnected;
    _isConnecting = true;
    final epoch = ++_connectionEpoch;
    try {
      if (_deviceId == null || _pubKeyB64 == null) {
        await _initIdentityAndPrefs();
      }

      _handshakeComplete = false;
      _pendingPinOverride = overridePin;
      _pendingQrSecretOverride = overrideQrSecret;
      _pendingExpectedPcPubB64 = expectedPcPub;
      _pendingAllowNewPc = allowNewPc ||
          (overridePin != null && overridePin.isNotEmpty) ||
          (overrideQrSecret != null && overrideQrSecret.isNotEmpty);
      _pendingPcIdPubB64 = null;
      _pendingTranscript = null;
      _pendingAuthSecret = null;
      _crypto.resetSession();
      _lineDecoder.maxLineBytes = ProtocolV2Codec.maxPreAuthLineBytes;
      _lineDecoder.reset();

      _closeActiveSocket();
      final socket = await Socket.connect(ip, port, timeout: const Duration(seconds: 4));
      if (epoch != _connectionEpoch || _manualDisconnect) {
        socket.destroy();
        return false;
      }

      socket.encoding = utf8;
      try {
        socket.setOption(SocketOption.tcpNoDelay, true);
      } catch (_) {}
      _tcpSocket = socket;
      _lastRxAt = ref.read(clockProvider).now();

      state = state.copyWith(
        isDiscovering: true,
        connectedIp: ip,
        connectedHost: host,
      );
      _log('TCP connected to $host ($ip:$port) — awaiting WELCOME2…');

      socket.listen(
        (data) {
          if (epoch != _connectionEpoch) return;
          _onData(data, epoch);
        },
        onError: (_) => _handleDisconnect(epoch),
        onDone: () => _handleDisconnect(epoch),
        cancelOnError: true,
      );
      return true;
    } catch (e) {
      _log('TCP connect to $ip:$port failed: $e');
      if (epoch == _connectionEpoch) {
        state = state.copyWith(isDiscovering: _connectingFromQr);
      }
      return false;
    } finally {
      _isConnecting = false;
    }
  }

  void _closeActiveSocket() {
    try {
      _tcpSocket?.destroy();
    } catch (_) {}
    _tcpSocket = null;
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Incoming data from PC
  // ───────────────────────────────────────────────────────────────────────────

  void _onData(List<int> data, int epoch) {
    _lastRxAt = ref.read(clockProvider).now();
    try {
      final lines = _lineDecoder.addBytes(data);
      for (final line in lines) {
        unawaited(_handleServerLine(line, epoch));
      }
    } catch (e) {
      _log('Frame violation: $e');
      _handleDisconnect(epoch);
    }
  }

  Future<void> _handleServerLine(String line, int epoch) async {
    if (epoch != _connectionEpoch) return;

    if (line.startsWith('WELCOME2:') && !_handshakeComplete) {
      final challenge = ProtocolV2Codec.parseWelcome2(line);
      if (challenge == null) {
        _failAuth('Malformed server challenge', epoch);
        return;
      }

      if (_pendingExpectedPcPubB64 != null &&
          _pendingExpectedPcPubB64!.isNotEmpty &&
          _pendingExpectedPcPubB64 != challenge.pcIdentityPubB64) {
        _failAuth('PC key does not match scanned QR code', epoch);
        return;
      }
      if (!_pendingAllowNewPc &&
          _trustedPcPubB64 != null &&
          _trustedPcPubB64!.isNotEmpty &&
          _trustedPcPubB64 != challenge.pcIdentityPubB64) {
        _failAuth('PC identity changed — scan QR to re-pair', epoch);
        return;
      }

      late final List<int> authSecret;
      late final AuthMode authMode;

      if (_pendingQrSecretOverride != null && _pendingQrSecretOverride!.isNotEmpty) {
        authSecret = utf8.encode(_pendingQrSecretOverride!);
        authMode = AuthMode.qrSecret;
      } else if (_pendingPinOverride != null && _pendingPinOverride!.isNotEmpty) {
        authSecret = utf8.encode(_pendingPinOverride!);
        authMode = AuthMode.pin;
      } else if (_pairTokenB64 != null &&
          _pairTokenB64!.isNotEmpty &&
          (_trustedPcPubB64 == null || _trustedPcPubB64 == challenge.pcIdentityPubB64)) {
        authSecret = base64Decode(_pairTokenB64!);
        authMode = AuthMode.pairToken;
      } else if (_pairingPin != null && _pairingPin!.isNotEmpty) {
        authSecret = utf8.encode(_pairingPin!);
        authMode = AuthMode.pin;
      } else {
        _failAuth('Enter PIN or scan QR to pair', epoch);
        return;
      }

      try {
        final pcEphPub = base64Decode(challenge.pcEphemeralPubB64);
        final serverNonce = base64Decode(challenge.serverNonceB64);
        final mobileEphPub = await _crypto.generateEphemeralKeyPair();
        final mobileEphPubB64 = base64Encode(mobileEphPub);

        final rnd = Random.secure();
        final clientNonce = List<int>.generate(16, (_) => rnd.nextInt(256));
        final clientNonceB64 = base64Encode(clientNonce);
        final salt = <int>[...serverNonce, ...clientNonce];

        await _crypto.deriveSessionKeys(pcEphPub, salt, isServer: false);

        final transcript = ProtocolV2Codec.buildAuthTranscript(
          deviceId: _deviceId!,
          mobileIdPubB64: _pubKeyB64!,
          pcIdPubB64: challenge.pcIdentityPubB64,
          pcEphPubB64: challenge.pcEphemeralPubB64,
          mobileEphPubB64: mobileEphPubB64,
          serverNonceB64: challenge.serverNonceB64,
          clientNonceB64: clientNonceB64,
        );
        final clientProof = await _crypto.computeProof('C2S', transcript, authSecret);

        _pendingPcIdPubB64 = challenge.pcIdentityPubB64;
        _pendingTranscript = transcript;
        _pendingAuthSecret = authSecret;

        if (epoch != _connectionEpoch) return;
        _tcpSocket?.write(
          ProtocolV2Codec.formatAuth2(
            deviceId: _deviceId!,
            deviceName: Platform.localHostname,
            mobileIdPubB64: _pubKeyB64!,
            mobileEphPubB64: mobileEphPubB64,
            clientNonceB64: clientNonceB64,
            authMode: authMode,
            proofB64: base64Encode(clientProof),
          ),
        );
      } catch (e) {
        _failAuth('Handshake crypto error: $e', epoch);
      }
      return;
    }

    if (line.startsWith('RATE_LIMIT:')) {
      final sec = int.tryParse(line.substring(11).trim()) ?? 15;
      _log('Rate-limited by PC for ${sec}s');
      if (epoch == _connectionEpoch) {
        state = state.copyWith(statusMessage: 'Too many attempts — wait ${sec}s');
        _completeAuth(false);
        _closeActiveSocket();
        if (_autoReconnectEnabled && !_manualDisconnect && !_connectingFromQr) {
          _reconnectTimer?.cancel();
          _reconnectTimer = Timer(Duration(seconds: sec), () {
            if (!_manualDisconnect && !state.isConnected && !_authFailed) {
              unawaited(startDiscovery());
            }
          });
        }
      }
      return;
    }

    if (line == 'AUTH_DENIED') {
      _failAuth('Pairing request declined on PC', epoch);
      return;
    }

    if (line == 'AUTH_FAIL') {
      final store = ref.read(credentialStoreProvider);
      final current = await store.readCredentials();
      await store.writeCredentials(current.copyWith(clearPairToken: true));
      _pairTokenB64 = null;
      state = state.copyWith(hasPairToken: false);
      _failAuth('Authentication failed — enter new PIN or scan QR', epoch);
      return;
    }

    if (!line.startsWith('ENC2:')) {
      _log('Ignored non-encrypted frame');
      return;
    }

    try {
      final secondColon = line.indexOf(':', 5);
      if (secondColon <= 5) return;
      final seq = int.tryParse(line.substring(5, secondColon));
      if (seq == null || !_crypto.validateRxSeq(seq)) {
        _log('Replay/out-of-order seq dropped.');
        return;
      }
      final encrypted = base64Decode(line.substring(secondColon + 1));
      final plainBytes = await _crypto.decryptPacket(seq, encrypted);
      line = utf8.decode(plainBytes);
    } catch (e) {
      _log('Decrypt error: $e');
      _handleDisconnect(epoch);
      return;
    }

    if (epoch != _connectionEpoch) return;
    state = state.copyWith(rxPacketCount: state.rxPacketCount + 1);

    if (line.startsWith('READY2:') && !_handshakeComplete) {
      final parts = line.substring(7).split(':');
      if (parts.isEmpty || _pendingTranscript == null || _pendingAuthSecret == null) {
        _failAuth('Invalid server confirmation', epoch);
        return;
      }

      final serverProof = base64Decode(parts[0]);
      final ok = await _crypto.verifyProof(
        'S2C',
        _pendingTranscript!,
        _pendingAuthSecret!,
        serverProof,
      );
      if (!ok) {
        _failAuth('Server key confirmation failed', epoch);
        return;
      }

      final newToken = parts.length > 1 ? parts[1].trim() : '';
      final store = ref.read(credentialStoreProvider);
      var creds = await store.readCredentials();
      if (_pendingPcIdPubB64 != null) {
        _trustedPcPubB64 = _pendingPcIdPubB64;
        creds = creds.copyWith(trustedPcPubB64: _trustedPcPubB64);
      }
      if (newToken.isNotEmpty) {
        _pairTokenB64 = newToken;
        creds = creds.copyWith(pairTokenB64: newToken);
      }
      await store.writeCredentials(creds);

      final prefs = ref.read(sharedPreferencesProvider);
      final ip = state.connectedIp ?? '';
      final host = state.connectedHost ?? '';
      _lastHost = ip;
      await prefs.setString(_lastHostPrefKey, ip);
      await prefs.setInt(_lastPortPrefKey, _lastPort);

      _pendingPinOverride = null;
      _pendingQrSecretOverride = null;
      _pendingAuthSecret = null;
      _handshakeComplete = true;
      _lineDecoder.maxLineBytes = ProtocolV2Codec.maxPostAuthLineBytes;
      _reconnectAttempts = 0;
      _authFailed = false;

      _discoveryTimer?.cancel();
      _discoveryTimer = null;
      _udpSocket?.close();
      _udpSocket = null;
      _reconnectTimer?.cancel();

      state = state.copyWith(
        isConnected: true,
        isDiscovering: false,
        connectedIp: ip,
        connectedHost: host,
        trustedPcPubB64: _trustedPcPubB64,
        hasPairToken: _pairTokenB64 != null && _pairTokenB64!.isNotEmpty,
        clearStatusMessage: true,
      );
      _completeAuth(true);
      _startHeartbeat(epoch);
      _log('READY2 — Encrypted bridge v2 active with $host ($ip)');
      return;
    }

    if (!_handshakeComplete) return;

    if (line == 'PONG') {
      if (_lastPingSentAt != null) {
        final rtt = ref.read(clockProvider).now().difference(_lastPingSentAt!).inMilliseconds;
        state = state.copyWith(latencyMs: rtt);
      }
      return;
    }

    if (line.startsWith('TELEMETRY:')) {
      try {
        final json = jsonDecode(line.substring(10)) as Map<String, dynamic>;
        final telemetry = TelemetryData.fromJson(json);
        state = state.copyWith(
          telemetry: telemetry,
          connectedHost: telemetry.hostname.isNotEmpty ? telemetry.hostname : state.connectedHost,
        );
      } catch (_) {}
      return;
    }

    if (line.startsWith('FILE_OFFER:')) {
      final parts = line.substring(11).split('|');
      if (parts.length >= 5) {
        try {
          final id = parts[0].trim();
          final size = int.tryParse(parts[1].trim()) ?? 0;
          final sha = parts[2].trim();
          final pcPath = utf8.decode(base64Decode(parts[3].trim()));
          final fileName = utf8.decode(base64Decode(parts[4].trim()));
          if (id.isNotEmpty && pcPath.isNotEmpty && !_offerController.isClosed) {
            _offerController.add(
              IncomingFileOffer(
                id: id,
                fileName: fileName,
                pcPath: pcPath,
                sizeBytes: size,
                sha256: sha,
              ),
            );
          }
        } catch (_) {}
      }
      return;
    }

    if (line.startsWith('FILE_OFFER_CANCEL:')) {
      final id = line.substring(18).trim();
      if (id.isNotEmpty && !_cancelledOfferController.isClosed) {
        _cancelledOfferController.add(id);
      }
      return;
    }

    if (line.startsWith('RSP:')) {
      final rest = line.substring(4);
      final firstColon = rest.indexOf(':');
      if (firstColon > 0) {
        final maybeReqId = int.tryParse(rest.substring(0, firstColon));
        if (maybeReqId != null && _pendingQueries.containsKey(maybeReqId)) {
          final completer = _pendingQueries.remove(maybeReqId)!;
          final payload = rest.substring(firstColon + 1);
          if (!completer.isCompleted) {
            if (payload.startsWith('FILE_LIST:')) {
              completer.complete(payload.substring(10));
            } else if (payload.startsWith('FILE_INBOX:')) {
              completer.complete(payload.substring(11));
            } else if (payload.startsWith('FILE_QUICK:')) {
              completer.complete(payload.substring(11));
            } else if (payload.startsWith('FILE_HASH:')) {
              completer.complete(payload.substring(10));
            } else if (payload.startsWith('FILE_PARTSIZE:')) {
              completer.complete(payload.substring(14));
            } else if (payload.startsWith('FILE_INFO:')) {
              completer.complete(payload.substring(10));
            } else if (payload.startsWith('FILE_DATA:')) {
              completer.complete(payload.substring(10));
            } else if (payload.startsWith('FILE_CHUNK:')) {
              completer.complete(payload.substring(11));
            } else if (payload.startsWith('CLIPBOARD:')) {
              completer.complete(payload.substring(10));
            } else if (payload.startsWith('SYSINFO:')) {
              completer.complete(payload.substring(8));
            } else if (payload.startsWith('SCREENSHOT:')) {
              completer.complete(payload.substring(11));
            } else if (payload.startsWith('APPS:')) {
              completer.complete(payload.substring(5));
            } else {
              completer.complete(payload);
            }
          }
          return;
        }
      }

      if (rest == 'BLOCKED:SAFE_MODE') {
        state = state.copyWith(statusMessage: 'Action blocked by PC Safe Mode');
      } else if (rest.startsWith('BLOCKED:')) {
        state = state.copyWith(statusMessage: 'Action blocked by PC policy');
      }
    }
  }

  void _failAuth(String message, int epoch) {
    if (epoch != _connectionEpoch) return;
    _log('Auth failure: $message');
    _authFailed = true;
    _completeAuth(false);
    state = state.copyWith(statusMessage: message);
    _handleDisconnect(epoch);
  }

  void _completeAuth(bool success) {
    if (_authCompleter != null && !_authCompleter!.isCompleted) {
      _authCompleter!.complete(success);
    }
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Send commands & correlated queries
  // ───────────────────────────────────────────────────────────────────────────

  void sendCommand(String actionName, int key) => _send('CMD:$actionName|$key');

  void sendRaw(String raw) => _send(raw);

  Future<String?> sendQuery(String query, {Duration timeout = const Duration(seconds: 8)}) async {
    if (!state.isConnected || _tcpSocket == null || !_handshakeComplete) return null;
    final reqId = ++_nextReqId;
    final completer = Completer<String?>();
    _pendingQueries[reqId] = completer;
    _send('REQ:$reqId:$query');
    try {
      return await completer.future.timeout(timeout, onTimeout: () => null);
    } catch (_) {
      return null;
    } finally {
      _pendingQueries.remove(reqId);
    }
  }

  void _startHeartbeat(int epoch) {
    _heartbeatTimer?.cancel();
    final clock = ref.read(clockProvider);
    _lastRxAt = clock.now();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (epoch != _connectionEpoch || !state.isConnected) return;
      final now = clock.now();
      final lastRx = _lastRxAt;
      if (lastRx != null && now.difference(lastRx) > const Duration(seconds: 12)) {
        _log('Dead-peer watchdog triggered (12s silent) — reconnecting…');
        _handleDisconnect(epoch);
        return;
      }
      _lastPingSentAt = now;
      _send('PING');
    });
  }

  void _send(String payload) {
    if (!state.isConnected || _tcpSocket == null || !_crypto.isReady) return;
    final epoch = _connectionEpoch;
    _txChain = _txChain.then((_) => _sendEncrypted(payload, epoch));
  }

  Future<void> _sendEncrypted(String payload, int epoch) async {
    if (epoch != _connectionEpoch || !state.isConnected || _tcpSocket == null || !_crypto.isReady) {
      return;
    }
    try {
      final seq = _crypto.nextTxSeq();
      final encrypted = await _crypto.encryptPacket(seq, utf8.encode(payload));
      if (epoch != _connectionEpoch) return;
      _tcpSocket?.write('ENC2:$seq:${base64Encode(encrypted)}\n');
      state = state.copyWith(txPacketCount: state.txPacketCount + 1);
    } catch (e) {
      _log('Encrypted send error: $e');
      _handleDisconnect(epoch);
    }
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Disconnect & Backoff Reconnect
  // ───────────────────────────────────────────────────────────────────────────

  void _handleDisconnect(int epoch) {
    if (epoch != _connectionEpoch) return;
    _heartbeatTimer?.cancel();
    _closeActiveSocket();
    _handshakeComplete = false;
    _completeAuth(false);

    for (final c in _pendingQueries.values) {
      if (!c.isCompleted) c.complete(null);
    }
    _pendingQueries.clear();

    state = state.copyWith(
      isConnected: false,
      isDiscovering: _connectingFromQr,
      clearConnectedIp: true,
      clearConnectedHost: true,
      latencyMs: 0,
      clearTelemetry: true,
    );

    if (_manualDisconnect || _connectingFromQr || _authFailed || !_autoReconnectEnabled) return;

    _reconnectAttempts++;
    final baseSec = min(15, 1 << min(_reconnectAttempts - 1, 4));
    final jitterMs = Random().nextInt(400);
    final delay = Duration(seconds: baseSec, milliseconds: jitterMs);

    _log('Disconnected — reconnecting in ${delay.inMilliseconds}ms…');
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(delay, () async {
      if (_manualDisconnect || _connectingFromQr || _authFailed || !_autoReconnectEnabled || state.isConnected) {
        return;
      }
      if (_lastHost != null && _lastHost!.isNotEmpty) {
        await _connectTcp(_lastHost!, _lastPort, _lastHost!);
      }
      if (!state.isConnected && !_authFailed) {
        unawaited(startDiscovery());
      }
    });
  }

  Future<void> disconnect() async {
    _manualDisconnect = true;
    final prevEpoch = _connectionEpoch;
    if (state.isConnected && _tcpSocket != null && _crypto.isReady) {
      try {
        await _sendEncrypted('BYE', prevEpoch);
        await _tcpSocket?.flush();
      } catch (_) {}
    }
    _connectionEpoch++;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _heartbeatTimer?.cancel();
    _discoveryTimer?.cancel();
    _discoveryTimer = null;
    _udpSocket?.close();
    _udpSocket = null;
    _closeActiveSocket();
    _handshakeComplete = false;
    _completeAuth(false);

    for (final c in _pendingQueries.values) {
      if (!c.isCompleted) c.complete(null);
    }
    _pendingQueries.clear();

    state = state.copyWith(
      isConnected: false,
      isDiscovering: false,
      clearConnectedIp: true,
      clearConnectedHost: true,
      latencyMs: 0,
      clearTelemetry: true,
    );
    _log('Disconnected.');
  }

  void _log(String msg) {
    final now = ref.read(clockProvider).now();
    final ts =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    final updated = ['[$ts] $msg', ...state.diagnosticsLog].take(80).toList(growable: false);
    state = state.copyWith(diagnosticsLog: updated);
  }
}

final networkServiceProvider =
    NotifierProvider<NetworkService, NetworkState>(NetworkService.new);
