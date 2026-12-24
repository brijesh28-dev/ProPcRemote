import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/repositories/phone_file_repository.dart';
import '../../data/transport/pairing_handshake.dart';
import '../../data/transport/remote_socket_transport.dart';
import '../../data/transport/udp_discovery_client.dart';
import '../../data/transport/wol_service.dart';
import '../models/protocol_models.dart';
import '../protocol/remote_result.dart';
import '../providers/app_providers.dart';
import '../security/crypto_service.dart';
import 'android_bulk_cipher.dart';

export '../models/protocol_models.dart';

/// Thin Riverpod connection orchestrator delegating UDP discovery, TCP binary/text framing,
/// cryptography, and Protocol v2 handshake mechanics to focused data/transport modules.
class NetworkService extends Notifier<NetworkState> {
  final RemoteSocketTransport _transport = RemoteSocketTransport(
    crypto: CryptoService(bulkCipher: Platform.isAndroid ? androidBulkCipher : null),
  );
  final UdpDiscoveryClient _discovery = UdpDiscoveryClient(discoveryPort: 45555);

  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;
  Timer? _handshakeTimer;

  String? _pairingPin;
  String? _pairTokenB64;
  String? _trustedPcPubB64;
  Map<String, String> _pairTokensByPc = {};
  String? _deviceId;
  String? _pubKeyB64;
  String? _lastHost;
  int _lastPort = 45556;
  int _connectingPort = 45556;
  bool _autoConnectEnabled = true;
  bool _autoReconnectEnabled = true;
  bool _developerMode = false;
  String? _deviceNameOverride;

  bool _manualDisconnect = false;
  bool _connectingFromQr = false;
  bool _isConnecting = false;
  bool _authFailed = false;
  bool _supportsBin3 = false;
  bool _supportsGet3 = false;
  int _connectionEpoch = 0;
  int _reconnectAttempts = 0;
  int _pingsSinceLastRx = 0;
  DateTime? _lastPingSentAt;
  DateTime? _lastRxAt;

  PairingHandshakeCoordinator? _handshake;
  Completer<bool>? _authCompleter;

  final StreamController<IncomingFileOffer> _offerController =
      StreamController<IncomingFileOffer>.broadcast();
  final StreamController<String> _cancelledOfferController =
      StreamController<String>.broadcast();

  Stream<IncomingFileOffer> get incomingFileOffers => _offerController.stream;
  Stream<String> get cancelledOfferIds => _cancelledOfferController.stream;
  bool get supportsBin3 => _supportsBin3;
  bool get supportsGet3 => _supportsGet3;

  static const Duration handshakeTimeout = Duration(seconds: 8);
  static const String _lastHostPrefKey = 'last_pc_host';
  static const String _lastPortPrefKey = 'last_pc_port';
  static const String _savedPcsPrefKey = 'saved_pc_profiles_v1';

  @override
  NetworkState build() {
    ref.onDispose(_disposeResources);
    _wireTransportCallbacks();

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

  Timer? _packetTimer;
  int _pendingTx = 0;
  int _pendingRx = 0;

  // Publish counters at most four times a second. Keep heartbeat timing live.
  void _scheduleCounters() {
    _packetTimer ??= Timer(const Duration(milliseconds: 250), () {
      _packetTimer = null;
      if (!ref.mounted) return;
      final tx = _pendingTx;
      final rx = _pendingRx;
      _pendingTx = _pendingRx = 0;
      state = state.copyWith(
        txPacketCount: state.txPacketCount + tx,
        rxPacketCount: state.rxPacketCount + rx,
      );
    });
  }

  void _wireTransportCallbacks() {
    _transport.onTxPacket = (count) {
      _pendingTx += count;
      _scheduleCounters();
    };
    _transport.onRxPacket = () {
      _lastRxAt = ref.read(clockProvider).now();
      _pingsSinceLastRx = 0;
      _pendingRx++;
      _scheduleCounters();
    };
    _transport.onLog = _log;
    _transport.onDisconnected = () => _handleDisconnect(_connectionEpoch);
    _transport.onTextLine = (line) => _handleServerLine(line, _connectionEpoch);
  }

  void _disposeResources() {
    _transport.onTxPacket = null;
    _transport.onRxPacket = null;
    _packetTimer?.cancel();
    _packetTimer = null;
    _connectionEpoch++;
    _reconnectTimer?.cancel();
    _heartbeatTimer?.cancel();
    _handshakeTimer?.cancel();
    _discovery.stop();
    unawaited(_transport.dispose());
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
    _developerMode = prefs.getBool('set_developerMode') ?? false;
    final savedDevName = prefs.getString('set_deviceName');
    _deviceNameOverride =
        (savedDevName != null && savedDevName.trim().isNotEmpty) ? savedDevName.trim() : null;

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

    final pubBytes = await _transport.crypto.generateKeyPair(savedPrivateKey: savedPriv);
    _pubKeyB64 = base64Encode(pubBytes);

    var privB64 = creds.privateKeyB64;
    if (savedPriv == null) {
      final privBytes = await _transport.crypto.extractPrivateKey();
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
    _pairTokensByPc = Map<String, String>.from(creds.pairTokensByPc);
    if (_trustedPcPubB64 != null &&
        _trustedPcPubB64!.isNotEmpty &&
        _pairTokenB64 != null &&
        _pairTokenB64!.isNotEmpty) {
      _pairTokensByPc[_trustedPcPubB64!] = _pairTokenB64!;
    }

    final savedPcs = SavedPcProfile.decodeList(prefs.getString(_savedPcsPrefKey));

    state = state.copyWith(
      deviceId: _deviceId,
      mobilePubKeyB64: _pubKeyB64,
      trustedPcPubB64: _trustedPcPubB64,
      hasPairToken: _pairTokenB64 != null && _pairTokenB64!.isNotEmpty,
      savedPcs: savedPcs,
    );
    _log('Identity initialized in encrypted store');
  }

  void setConnectionPreferences({bool? autoConnect, bool? autoReconnect}) {
    if (autoConnect != null) _autoConnectEnabled = autoConnect;
    if (autoReconnect != null) _autoReconnectEnabled = autoReconnect;
  }

  void setDeveloperMode(bool enabled) {
    _developerMode = enabled;
    _log('Verbose developer logging ${enabled ? 'enabled' : 'disabled'}');
  }

  void setDeviceName(String name) {
    final trimmed = name.trim();
    _deviceNameOverride = trimmed.isEmpty ? null : trimmed;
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

  Future<void> clearPairingPin({bool forgetActivePc = true}) async {
    final store = ref.read(credentialStoreProvider);
    final prefs = ref.read(sharedPreferencesProvider);
    final forgottenPub = _trustedPcPubB64;
    if (forgetActivePc && forgottenPub != null && forgottenPub.isNotEmpty) {
      _pairTokensByPc.remove(forgottenPub);
      final remainingPcs = state.savedPcs
          .where((p) => p.pcIdPubB64 != forgottenPub)
          .toList(growable: false);
      if (remainingPcs.isEmpty) {
        await prefs.remove(_savedPcsPrefKey);
      } else {
        await prefs.setString(_savedPcsPrefKey, SavedPcProfile.encodeList(remainingPcs));
      }
      await prefs.remove(_lastHostPrefKey);
      await prefs.remove(_lastPortPrefKey);
      _lastHost = null;
      _lastPort = 45556;
      final current = await store.readCredentials();
      await store.writeCredentials(
        current.copyWith(
          clearPin: true,
          clearPairToken: true,
          clearTrustedPcPub: true,
          pairTokensByPc: Map<String, String>.unmodifiable(_pairTokensByPc),
        ),
      );
      _pairingPin = null;
      _pairTokenB64 = null;
      _trustedPcPubB64 = null;
      _authFailed = false;
      state = state.copyWith(
        clearTrustedPcPub: true,
        hasPairToken: false,
        savedPcs: remainingPcs,
      );
      _log('Trusted PC forgotten and pairing credentials cleared.');
      return;
    }

    await store.clearPairingSecrets();
    if (forgetActivePc) {
      await prefs.remove(_lastHostPrefKey);
      await prefs.remove(_lastPortPrefKey);
      await prefs.remove(_savedPcsPrefKey);
      _lastHost = null;
      _lastPort = 45556;
      _pairTokensByPc.clear();
    }
    _pairingPin = null;
    _pairTokenB64 = null;
    _trustedPcPubB64 = null;
    _authFailed = false;
    state = state.copyWith(
      clearTrustedPcPub: true,
      hasPairToken: false,
      savedPcs: forgetActivePc ? const [] : state.savedPcs,
    );
    _log('Pairing credentials cleared.');
  }

  Future<void> resetAll() async {
    await disconnect();
    final prefs = ref.read(sharedPreferencesProvider);
    final store = ref.read(credentialStoreProvider);
    await store.clearAll();
    // Only remove pairing/connection preferences — preserve user theme, macros, favorites, etc.
    await prefs.remove(_lastHostPrefKey);
    await prefs.remove(_lastPortPrefKey);
    await prefs.remove(_savedPcsPrefKey);
    _pairingPin = null;
    _pairTokenB64 = null;
    _trustedPcPubB64 = null;
    _pairTokensByPc.clear();
    _lastHost = null;
    _lastPort = 45556;
    _connectingPort = 45556;
    _authFailed = false;
    await _initIdentityAndPrefs();
  }

  // ───────────────────────────────────────────────────────────────────────────
  // Discovery & Pairing Flows
  // ───────────────────────────────────────────────────────────────────────────

  Future<void> startDiscovery() async {
    if (state.isConnected || state.isDiscovering) return;
    _manualDisconnect = false;
    _authFailed = false;
    _reconnectTimer?.cancel();

    _log('Starting LAN UDP discovery…');
    state = state.copyWith(isDiscovering: true, clearStatusMessage: true);

    await _discovery.start(
      onHostDiscovered: (ip, port, host) {
        if (!state.isConnected && !_isConnecting && !_authFailed) {
          _log('Discovered PC "$host" at $ip:$port');
          unawaited(_connectTcp(ip, port, host));
        }
      },
      onError: (e) {
        _log('Discovery error: $e');
        state = state.copyWith(isDiscovering: false);
      },
    );
  }

  Future<bool> connectToIp(String ip, {int port = 45556, String? pin}) async {
    await disconnect();
    _manualDisconnect = false;
    _authFailed = false;
    _reconnectAttempts = 0;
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
      _transport.closeSocketOnlySync();
      state = state.copyWith(
        isDiscovering: false,
        statusMessage: state.statusMessage ?? 'Authentication timed out',
      );
    } else if (pin != null && pin.isNotEmpty) {
      // Ephemeral PIN cleared automatically once pairTokenB64 is issued in READY2
      if (_pairTokenB64 == null || _pairTokenB64!.isEmpty) {
        _pairingPin = pin;
        final store = ref.read(credentialStoreProvider);
        final current = await store.readCredentials();
        await store.writeCredentials(current.copyWith(pairingPin: pin));
      }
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

      await disconnect();
      _manualDisconnect = false;
      _authFailed = false;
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
        if (authed) {
          return true;
        }
        _transport.closeSocketOnlySync();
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

  Future<bool> _connectTcp(
    String ip,
    int port,
    String host, {
    String? overridePin,
    String? overrideQrSecret,
    String? overridePairToken,
    String? overrideTrustedPcPub,
    String? expectedPcPub,
    bool allowNewPc = false,
  }) async {
    if (state.isConnected || _isConnecting) return state.isConnected;
    _isConnecting = true;
    final epoch = ++_connectionEpoch;
    _connectingPort = port;
    _supportsBin3 = false;
    _supportsGet3 = false;
    _handshakeTimer?.cancel();

    try {
      if (_deviceId == null || _pubKeyB64 == null) {
        await _initIdentityAndPrefs();
      }

      final effectiveAllowNew = allowNewPc ||
          (overridePin != null && overridePin.isNotEmpty) ||
          (overrideQrSecret != null && overrideQrSecret.isNotEmpty);
      final effectiveTrustedPub = overrideTrustedPcPub ?? _trustedPcPubB64;
      final effectivePairToken = overridePairToken ??
          (expectedPcPub != null ? _pairTokensByPc[expectedPcPub] : null) ??
          _pairTokenB64;

      _handshake = PairingHandshakeCoordinator(
        crypto: _transport.crypto,
        deviceId: _deviceId!,
        deviceName: resolveDeviceDisplayName(
          overrideName: _deviceNameOverride,
          rawHostname: PhoneFileRepository.resolveDefaultDeviceHostname(),
          isAndroid: false,
          isIOS: false,
        ),
        mobileIdPubB64: _pubKeyB64!,
        expectedPcPubB64: expectedPcPub,
        trustedPcPubB64: effectiveTrustedPub,
        allowNewPc: effectiveAllowNew,
        qrSecretOverride: overrideQrSecret,
        pinOverride: overridePin,
        storedPairTokenB64: effectivePairToken,
        storedPin: _pairingPin,
      );

      await _transport.connect(ip, port);
      if (epoch != _connectionEpoch || _manualDisconnect) {
        _transport.closeSocketOnlySync();
        return false;
      }

      _lastRxAt = ref.read(clockProvider).now();
      _pingsSinceLastRx = 0;

      // Bound the pre-auth handshake so a silent server returns to discovery.
      _handshakeTimer?.cancel();
      _handshakeTimer = Timer(handshakeTimeout, () {
        if (epoch != _connectionEpoch || _transport.handshakeComplete || _manualDisconnect) return;
        _log('Handshake timed out after ${handshakeTimeout.inSeconds}s — returning to discovery.');
        state = state.copyWith(statusMessage: 'Handshake timed out');
        _handleDisconnect(epoch);
      });

      state = state.copyWith(
        isDiscovering: true,
        connectedIp: ip,
        connectedHost: host,
      );
      _log('TCP connected to $host ($ip:$port) — awaiting WELCOME…');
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

  Future<void> _handleServerLine(String line, int epoch) async {
    if (epoch != _connectionEpoch) return;

    if (!_transport.handshakeComplete && _handshake != null) {
      final step = await _handshake!.handlePreAuthOrReadyLine(
        line,
        sendEncrypted: _transport.sendEncryptedLine,
      );
      if (step.handled) {
        if (step.outboundRawLine != null) {
          _transport.writeRaw(step.outboundRawLine!);
          return;
        }
        if (step.clearStoredPairToken) {
          final store = ref.read(credentialStoreProvider);
          final current = await store.readCredentials();
          await store.writeCredentials(current.copyWith(clearPairToken: true));
          _pairTokenB64 = null;
          state = state.copyWith(hasPairToken: false);
        }
        if (step.rateLimitSeconds != null) {
          final sec = step.rateLimitSeconds!;
          state = state.copyWith(statusMessage: step.errorMessage);
          _completeAuth(false);
          _transport.closeSocketOnlySync();
          if (_autoReconnectEnabled && !_manualDisconnect && !_connectingFromQr) {
            _reconnectTimer?.cancel();
            _reconnectTimer = Timer(Duration(seconds: sec), () {
              if (!_manualDisconnect && !state.isConnected && !_authFailed) {
                unawaited(startDiscovery());
              }
            });
          }
          return;
        }
        if (step.errorMessage != null) {
          _failAuth(step.errorMessage!, epoch);
          return;
        }
        if (step.authenticated) {
          _handshakeTimer?.cancel();
          final store = ref.read(credentialStoreProvider);
          var creds = await store.readCredentials();
          final verifiedPub = step.verifiedPcIdentityPubB64 ?? _trustedPcPubB64;
          if (step.verifiedPcIdentityPubB64 != null) {
            _trustedPcPubB64 = step.verifiedPcIdentityPubB64;
            creds = creds.copyWith(trustedPcPubB64: _trustedPcPubB64);
          }
          if (step.newPairTokenB64 != null) {
            _pairTokenB64 = step.newPairTokenB64;
            _pairingPin = null;
            if (verifiedPub != null && verifiedPub.isNotEmpty) {
              _pairTokensByPc[verifiedPub] = _pairTokenB64!;
            }
            creds = creds.copyWith(
              pairTokenB64: _pairTokenB64,
              clearPin: true,
              pairTokensByPc: Map<String, String>.unmodifiable(_pairTokensByPc),
            );
          } else if (verifiedPub != null && _pairTokensByPc.containsKey(verifiedPub)) {
            _pairTokenB64 = _pairTokensByPc[verifiedPub];
            creds = creds.copyWith(pairTokenB64: _pairTokenB64);
          }
          await store.writeCredentials(creds);

          final prefs = ref.read(sharedPreferencesProvider);
          final ip = state.connectedIp ?? '';
          final host = state.connectedHost ?? '';
          _lastHost = ip;
          _lastPort = _connectingPort;
          await prefs.setString(_lastHostPrefKey, ip);
          await prefs.setInt(_lastPortPrefKey, _lastPort);

          final updatedPcs = _upsertSavedPc(
            pcIdPubB64: _trustedPcPubB64 ?? '',
            name: host.isNotEmpty ? host : ip,
            hosts: [if (ip.isNotEmpty) ip],
            port: _lastPort,
            macAddress: step.pcMacAddress,
          );
          if (updatedPcs != null) {
            await prefs.setString(_savedPcsPrefKey, SavedPcProfile.encodeList(updatedPcs));
          }

          _transport.markHandshakeComplete();
          _handshake = null;
          _reconnectAttempts = 0;
          _authFailed = false;
          _discovery.stop();
          _reconnectTimer?.cancel();

          final proto = step.protocolVersion ?? 'v3';
          state = state.copyWith(
            isConnected: true,
            isDiscovering: false,
            connectedIp: ip,
            connectedHost: host,
            trustedPcPubB64: _trustedPcPubB64,
            hasPairToken: _pairTokenB64 != null && _pairTokenB64!.isNotEmpty,
            sasCode: step.sasCode,
            protocolVersion: proto,
            pcMacAddress: step.pcMacAddress,
            savedPcs: updatedPcs ?? state.savedPcs,
            clearStatusMessage: true,
          );
          _completeAuth(true);
          _startHeartbeat(epoch);
          _log('READY ($proto) — Encrypted bridge active with $host ($ip:$_lastPort)');
          unawaited(sendQuery('CAPS:BIN3').then((rsp) {
            if (epoch == _connectionEpoch && rsp != null && rsp.contains('BIN3')) {
              _supportsBin3 = true;
              _supportsGet3 = rsp.contains('GET3');
              _log('Negotiated BIN3 framing (get3=$_supportsGet3).');
            }
          }));
          return;
        }
      }
    }

    if (!_transport.handshakeComplete) return;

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
      if (rest == 'BLOCKED:SAFE_MODE') {
        state = state.copyWith(statusMessage: 'Action blocked by PC Safe Mode');
      } else if (rest.startsWith('BLOCKED:')) {
        state = state.copyWith(statusMessage: 'Action blocked by PC policy');
      } else if (rest.startsWith('ERROR:')) {
        state = state.copyWith(statusMessage: 'PC error: ${rest.substring(6)}');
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

  /// Extracts only the command prefix/name so typed text, clipboard data, and file paths
  /// are never written to the copyable diagnostics log.
  static String redactWireMessage(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 'EMPTY';
    final parts = trimmed.split(':');
    if (parts.length == 1) return parts[0];
    final prefix = parts[0].toUpperCase();
    if (prefix == 'CMD') {
      final cmdName = parts[1].split('|').first;
      return 'CMD:$cmdName';
    }
    return '${parts[0]}:${parts[1]}';
  }

  void sendRaw(String raw) {
    if (!state.isConnected || !_transport.handshakeComplete) return;
    if (_developerMode && raw != 'PING') {
      _log('[DEV] TX ${redactWireMessage(raw)}');
    }
    unawaited(_transport.sendEncryptedLine(raw));
  }

  Future<String?> sendQuery(String query, {Duration timeout = const Duration(seconds: 8)}) async {
    if (!state.isConnected || !_transport.handshakeComplete) return null;
    if (_developerMode) {
      _log('[DEV] TX REQ ${redactWireMessage(query)}');
    }
    return _transport.sendTextQuery(query, timeout: timeout);
  }

  Future<RemoteResult<String>> sendTypedQuery(
    String query, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (!state.isConnected || !_transport.handshakeComplete) {
      return const RemoteFailureResult<String>(DisconnectedFailure());
    }
    return _transport.sendTypedTextQuery(query, timeout: timeout);
  }

  Future<RemoteResult<void>> sendBinaryPutChunk({
    required String path,
    required int offset,
    required bool isFinal,
    required Uint8List data,
  }) =>
      _transport.sendBinaryPutChunk(
        path: path,
        offset: offset,
        isFinal: isFinal,
        data: data,
      );

  Future<RemoteResult<Uint8List>> sendBinaryGetChunk({
    required String path,
    required int offset,
    required int length,
  }) =>
      _transport.sendBinaryGetChunk(
        path: path,
        offset: offset,
        length: length,
      );

  static bool shouldTriggerDeadPeerWatchdog({
    required Duration elapsedSinceRx,
    required int pingsSinceLastRx,
  }) {
    return elapsedSinceRx > const Duration(seconds: 12) && pingsSinceLastRx >= 2;
  }

  static String resolveDeviceDisplayName({
    String? overrideName,
    required String rawHostname,
    required bool isAndroid,
    required bool isIOS,
  }) {
    final trimmedOverride = overrideName?.trim() ?? '';
    if (trimmedOverride.isNotEmpty) return trimmedOverride;
    final trimmedHost = rawHostname.trim();
    final lower = trimmedHost.toLowerCase();
    if (trimmedHost.isEmpty || lower == 'localhost' || trimmedHost == '127.0.0.1' || trimmedHost == '::1') {
      if (isAndroid) return 'Android Device';
      if (isIOS) return 'iPhone';
      return 'Mobile Device';
    }
    return trimmedHost;
  }

  void _startHeartbeat(int epoch) {
    _heartbeatTimer?.cancel();
    final clock = ref.read(clockProvider);
    _lastRxAt = clock.now();
    _pingsSinceLastRx = 0;
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (epoch != _connectionEpoch || !state.isConnected) return;
      final now = clock.now();
      final lastRx = _lastRxAt;
      final elapsed = lastRx != null ? now.difference(lastRx) : Duration.zero;
      if (shouldTriggerDeadPeerWatchdog(
        elapsedSinceRx: elapsed,
        pingsSinceLastRx: _pingsSinceLastRx,
      )) {
        _log('Dead-peer watchdog triggered (12s silent, $_pingsSinceLastRx missed pings) — reconnecting…');
        _handleDisconnect(epoch);
        return;
      }
      _pingsSinceLastRx++;
      _lastPingSentAt = now;
      unawaited(_transport.sendEncryptedLine('PING'));
    });
  }

  void _handleDisconnect(int epoch) {
    if (epoch != _connectionEpoch) return;
    _heartbeatTimer?.cancel();
    _handshakeTimer?.cancel();
    _transport.closeSocketOnlySync();
    _supportsBin3 = false;
    _supportsGet3 = false;
    _completeAuth(false);

    state = state.copyWith(
      isConnected: false,
      isDiscovering: _connectingFromQr,
      clearConnectedIp: true,
      clearConnectedHost: true,
      clearProtocolVersion: true,
      clearSasCode: true,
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
    _connectionEpoch++;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _heartbeatTimer?.cancel();
    _handshakeTimer?.cancel();
    _discovery.stop();
    _supportsBin3 = false;
    _supportsGet3 = false;
    await _transport.dispose();
    _completeAuth(false);

    state = state.copyWith(
      isConnected: false,
      isDiscovering: false,
      clearConnectedIp: true,
      clearConnectedHost: true,
      clearProtocolVersion: true,
      clearSasCode: true,
      latencyMs: 0,
      clearTelemetry: true,
    );
    _log('Disconnected.');
  }

  List<SavedPcProfile>? _upsertSavedPc({
    required String pcIdPubB64,
    required String name,
    required List<String> hosts,
    required int port,
    String? macAddress,
  }) {
    if (pcIdPubB64.isEmpty || hosts.isEmpty) return null;
    final nowMs = ref.read(clockProvider).now().millisecondsSinceEpoch;
    final existing = state.savedPcs.where((p) => p.pcIdPubB64 == pcIdPubB64).firstOrNull;
    final mergedHosts = <String>{
      ...hosts.where((h) => h.trim().isNotEmpty),
      ...?existing?.hosts,
    }.take(4).toList(growable: false);
    final updated = SavedPcProfile(
      pcIdPubB64: pcIdPubB64,
      name: (name.isNotEmpty && name != hosts.first) ? name : (existing?.name ?? name),
      hosts: mergedHosts,
      port: port,
      macAddress: (macAddress != null && macAddress.isNotEmpty) ? macAddress : existing?.macAddress,
      lastSeenMs: nowMs,
    );
    final rest = state.savedPcs.where((p) => p.pcIdPubB64 != pcIdPubB64).take(4);
    return [updated, ...rest];
  }

  Future<bool> switchSavedPc(String pcIdPubB64) async {
    final target = state.savedPcs.where((p) => p.pcIdPubB64 == pcIdPubB64).firstOrNull;
    if (target == null || target.hosts.isEmpty) return false;
    final tokenForTarget = _pairTokensByPc[pcIdPubB64];
    if (tokenForTarget == null || tokenForTarget.isEmpty) {
      state = state.copyWith(
        statusMessage: 'Saved credentials missing for ${target.name} — scan QR or enter PIN to re-pair',
      );
      return false;
    }
    await disconnect();
    _manualDisconnect = false;
    _authFailed = false;
    _reconnectAttempts = 0;
    state = state.copyWith(isDiscovering: true, clearStatusMessage: true);
    for (final host in target.hosts) {
      final completer = Completer<bool>();
      _authCompleter = completer;
      final ok = await _connectTcp(
        host.trim(),
        target.port,
        target.name,
        overridePairToken: tokenForTarget,
        overrideTrustedPcPub: pcIdPubB64,
        expectedPcPub: pcIdPubB64,
        allowNewPc: false,
      );
      if (!ok) {
        _authCompleter = null;
        continue;
      }
      final authed = await completer.future.timeout(
        handshakeTimeout,
        onTimeout: () => false,
      );
      _authCompleter = null;
      if (authed) return true;
      _transport.closeSocketOnlySync();
    }
    state = state.copyWith(
      isDiscovering: false,
      statusMessage: state.statusMessage ??
          'Could not reconnect to ${target.name} — scan QR or enter PIN to re-pair',
    );
    return false;
  }

  Future<bool> wakeSavedPc(String pcIdPubB64) async {
    final target = state.savedPcs.where((p) => p.pcIdPubB64 == pcIdPubB64).firstOrNull;
    final mac = target?.macAddress;
    if (target == null || mac == null || mac.isEmpty) {
      state = state.copyWith(statusMessage: 'No MAC address saved for Wake-on-LAN');
      return false;
    }
    final sent = await WolService.sendMagicPacket(mac, extraTargets: target.hosts);
    state = state.copyWith(
      statusMessage: sent
          ? 'Sent Wake-on-LAN magic packet to ${target.name} ($mac)'
          : 'Failed to send Wake-on-LAN packet',
    );
    return sent;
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
