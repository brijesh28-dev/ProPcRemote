import 'dart:convert';
import 'dart:math';
import '../../core/security/crypto_service.dart';
import '../../core/security/protocol_v2_codec.dart';

class HandshakeStepOutcome {
  final bool handled;
  final bool authenticated;
  final String? errorMessage;
  final String? outboundRawLine;
  final String? newPairTokenB64;
  final String? verifiedPcIdentityPubB64;
  final bool clearStoredPairToken;
  final int? rateLimitSeconds;
  final String? sasCode;
  final String? negotiatedCaps;
  final String? pcMacAddress;
  final String? protocolVersion;

  const HandshakeStepOutcome({
    this.handled = false,
    this.authenticated = false,
    this.errorMessage,
    this.outboundRawLine,
    this.newPairTokenB64,
    this.verifiedPcIdentityPubB64,
    this.clearStoredPairToken = false,
    this.rateLimitSeconds,
    this.sasCode,
    this.negotiatedCaps,
    this.pcMacAddress,
    this.protocolVersion,
  });
}

/// Manages Protocol v3 (and optional legacy v2) challenge and mutual proof verification.
class PairingHandshakeCoordinator {
  final CryptoService crypto;
  final String deviceId;
  final String deviceName;
  final String mobileIdPubB64;
  final String? expectedPcPubB64;
  final String? trustedPcPubB64;
  final bool allowNewPc;
  final bool allowLegacyV2;
  final String? qrSecretOverride;
  final String? pinOverride;
  final String? storedPairTokenB64;
  final String? storedPin;

  String? _pendingPcIdPubB64;
  String? _pendingTranscript;
  List<int>? _pendingAuthSecret;
  String? _pendingSasCode;
  String? _pendingCaps;

  PairingHandshakeCoordinator({
    required this.crypto,
    required this.deviceId,
    required this.deviceName,
    required this.mobileIdPubB64,
    this.expectedPcPubB64,
    this.trustedPcPubB64,
    this.allowNewPc = false,
    this.allowLegacyV2 = false,
    this.qrSecretOverride,
    this.pinOverride,
    this.storedPairTokenB64,
    this.storedPin,
  });

  Future<HandshakeStepOutcome> handlePreAuthOrReadyLine(
    String line, {
    required Future<void> Function(String) sendEncrypted,
  }) async {
    if (line.startsWith('WELCOME3:') || line.startsWith('WELCOME2:')) {
      final isV3 = line.startsWith('WELCOME3:');
      if (!isV3 && !allowLegacyV2) {
        return const HandshakeStepOutcome(
          handled: true,
          errorMessage: 'PC offered legacy Protocol v2 — update PC host for Protocol v3 security',
        );
      }

      late final String pcIdPubB64;
      late final String pcEphPubB64;
      late final String serverNonceB64;
      late final String caps;

      if (isV3) {
        final challenge = ProtocolV2Codec.parseWelcome3(line);
        if (challenge == null) {
          return const HandshakeStepOutcome(handled: true, errorMessage: 'Malformed server challenge');
        }
        pcIdPubB64 = challenge.pcIdentityPubB64;
        pcEphPubB64 = challenge.pcEphemeralPubB64;
        serverNonceB64 = challenge.serverNonceB64;
        caps = challenge.serverCaps;
      } else {
        final challenge = ProtocolV2Codec.parseWelcome2(line);
        if (challenge == null) {
          return const HandshakeStepOutcome(handled: true, errorMessage: 'Malformed server challenge');
        }
        pcIdPubB64 = challenge.pcIdentityPubB64;
        pcEphPubB64 = challenge.pcEphemeralPubB64;
        serverNonceB64 = challenge.serverNonceB64;
        caps = 'bin3';
      }

      if (expectedPcPubB64 != null &&
          expectedPcPubB64!.isNotEmpty &&
          expectedPcPubB64 != pcIdPubB64) {
        return const HandshakeStepOutcome(
          handled: true,
          errorMessage: 'PC key does not match scanned QR code',
        );
      }
      if (!allowNewPc &&
          trustedPcPubB64 != null &&
          trustedPcPubB64!.isNotEmpty &&
          trustedPcPubB64 != pcIdPubB64) {
        return const HandshakeStepOutcome(
          handled: true,
          errorMessage: 'PC identity changed — scan QR to re-pair',
        );
      }

      late final List<int> authSecret;
      late final AuthMode authMode;
      if (qrSecretOverride != null && qrSecretOverride!.isNotEmpty) {
        authSecret = utf8.encode(qrSecretOverride!);
        authMode = AuthMode.qrSecret;
      } else if (pinOverride != null && pinOverride!.isNotEmpty) {
        authSecret = utf8.encode(pinOverride!);
        authMode = AuthMode.pin;
      } else if (storedPairTokenB64 != null &&
          storedPairTokenB64!.isNotEmpty &&
          (trustedPcPubB64 == null || trustedPcPubB64 == pcIdPubB64)) {
        authSecret = base64Decode(storedPairTokenB64!);
        authMode = AuthMode.pairToken;
      } else if (storedPin != null && storedPin!.isNotEmpty) {
        authSecret = utf8.encode(storedPin!);
        authMode = AuthMode.pin;
      } else {
        return const HandshakeStepOutcome(
          handled: true,
          errorMessage: 'Enter PIN or scan QR to pair',
        );
      }

      try {
        final pcIdPub = base64Decode(pcIdPubB64);
        final pcEphPub = base64Decode(pcEphPubB64);
        final serverNonce = base64Decode(serverNonceB64);
        final mobileEphPub = await crypto.generateEphemeralKeyPair();
        final mobileEphPubB64 = base64Encode(mobileEphPub);

        final rnd = Random.secure();
        final clientNonce = List<int>.generate(16, (_) => rnd.nextInt(256));
        final clientNonceB64 = base64Encode(clientNonce);
        final salt = <int>[...serverNonce, ...clientNonce];
        final safeName = ProtocolV2Codec.sanitizeDeviceName(deviceName);

        late final String transcript;
        String? sasCode;
        if (isV3) {
          sasCode = await crypto.deriveSessionKeysV3(
            peerStaticPublicKeyBytes: pcIdPub,
            peerEphemeralPublicKeyBytes: pcEphPub,
            salt: salt,
            isServer: false,
          );
          transcript = ProtocolV2Codec.buildAuthTranscriptV3(
            negotiatedCaps: caps,
            authMode: authMode.wireCode,
            deviceId: deviceId,
            deviceName: safeName,
            pcIdPubB64: pcIdPubB64,
            mobileIdPubB64: mobileIdPubB64,
            pcEphPubB64: pcEphPubB64,
            mobileEphPubB64: mobileEphPubB64,
            serverNonceB64: serverNonceB64,
            clientNonceB64: clientNonceB64,
          );
        } else {
          await crypto.deriveSessionKeys(pcEphPub, salt, isServer: false);
          transcript = ProtocolV2Codec.buildAuthTranscript(
            deviceId: deviceId,
            mobileIdPubB64: mobileIdPubB64,
            pcIdPubB64: pcIdPubB64,
            pcEphPubB64: pcEphPubB64,
            mobileEphPubB64: mobileEphPubB64,
            serverNonceB64: serverNonceB64,
            clientNonceB64: clientNonceB64,
          );
        }

        final clientProof = await crypto.computeProof('C2S', transcript, authSecret);

        _pendingPcIdPubB64 = pcIdPubB64;
        _pendingTranscript = transcript;
        _pendingAuthSecret = authSecret;
        _pendingSasCode = sasCode;
        _pendingCaps = caps;

        final outbound = isV3
            ? ProtocolV2Codec.formatAuth3(
                deviceId: deviceId,
                deviceName: safeName,
                mobileIdPubB64: mobileIdPubB64,
                mobileEphPubB64: mobileEphPubB64,
                clientNonceB64: clientNonceB64,
                authMode: authMode,
                proofB64: base64Encode(clientProof),
                caps: caps,
              )
            : ProtocolV2Codec.formatAuth2(
                deviceId: deviceId,
                deviceName: safeName,
                mobileIdPubB64: mobileIdPubB64,
                mobileEphPubB64: mobileEphPubB64,
                clientNonceB64: clientNonceB64,
                authMode: authMode,
                proofB64: base64Encode(clientProof),
              );
        return HandshakeStepOutcome(handled: true, outboundRawLine: outbound, sasCode: sasCode);
      } catch (e) {
        return HandshakeStepOutcome(handled: true, errorMessage: 'Handshake crypto error: $e');
      }
    }

    if (line.startsWith('RATE_LIMIT:')) {
      final sec = int.tryParse(line.substring(11).trim()) ?? 15;
      return HandshakeStepOutcome(
        handled: true,
        errorMessage: 'Too many attempts — wait ${sec}s',
        rateLimitSeconds: sec,
      );
    }

    if (line == 'AUTH_DENIED') {
      return const HandshakeStepOutcome(handled: true, errorMessage: 'Pairing request declined on PC');
    }

    if (line == 'AUTH_FAIL') {
      // Do not wipe the stored pair token on an unauthenticated plain-text
      // AUTH_FAIL: a rogue server could force re-pairing and downgrade to PIN.
      return const HandshakeStepOutcome(
        handled: true,
        clearStoredPairToken: false,
        errorMessage: 'Authentication failed — keep existing pairing or scan QR to re-pair',
      );
    }

    if (line.startsWith('READY3:') || line.startsWith('READY2:')) {
      final isReady3 = line.startsWith('READY3:');
      final parts = line.substring(7).split(':');
      if (parts.isEmpty || _pendingTranscript == null || _pendingAuthSecret == null) {
        return const HandshakeStepOutcome(handled: true, errorMessage: 'Invalid server confirmation');
      }
      final ok = await crypto.verifyProof('S2C', _pendingTranscript!, _pendingAuthSecret!, base64Decode(parts[0]));
      if (!ok) {
        return const HandshakeStepOutcome(handled: true, errorMessage: 'Server key confirmation failed');
      }
      final newToken = parts.length > 1 ? parts[1].trim() : '';
      final serverSas = isReady3 && parts.length > 2 ? parts[2].trim() : _pendingSasCode;
      if (isReady3 &&
          _pendingSasCode != null &&
          serverSas != null &&
          serverSas.isNotEmpty &&
          serverSas != _pendingSasCode) {
        return const HandshakeStepOutcome(handled: true, errorMessage: 'Server SAS mismatch');
      }
      final caps = isReady3 && parts.length > 3 ? parts[3].trim() : _pendingCaps;
      final mac = isReady3 && parts.length > 4 ? parts.sublist(4).join(':').trim() : null;
      return HandshakeStepOutcome(
        handled: true,
        authenticated: true,
        newPairTokenB64: newToken.isNotEmpty ? newToken : null,
        verifiedPcIdentityPubB64: _pendingPcIdPubB64,
        sasCode: serverSas,
        negotiatedCaps: caps,
        pcMacAddress: (mac != null && mac.isNotEmpty) ? mac : null,
        protocolVersion: isReady3 ? 'v3' : 'v2',
      );
    }

    return const HandshakeStepOutcome(handled: false);
  }
}
