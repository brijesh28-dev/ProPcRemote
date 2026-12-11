import 'dart:convert';
import 'package:flutter/foundation.dart';

@immutable
class DriveTelemetry {
  final String letter;
  final double totalGb;
  final double freeGb;

  const DriveTelemetry({
    required this.letter,
    required this.totalGb,
    required this.freeGb,
  });

  double get usedGb => (totalGb - freeGb).clamp(0.0, totalGb);
  double get usedPercent => totalGb > 0 ? (usedGb / totalGb).clamp(0.0, 1.0) : 0.0;

  factory DriveTelemetry.fromJson(Map<String, dynamic> json) => DriveTelemetry(
        letter: json['letter'] as String? ?? '?',
        totalGb: (json['totalGb'] as num?)?.toDouble() ?? 0.0,
        freeGb: (json['freeGb'] as num?)?.toDouble() ?? 0.0,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DriveTelemetry &&
          letter == other.letter &&
          totalGb == other.totalGb &&
          freeGb == other.freeGb;

  @override
  int get hashCode => Object.hash(letter, totalGb, freeGb);
}

@immutable
class TelemetryData {
  final double cpuPercent;
  final double ramPercent;
  final double ramUsedGb;
  final double ramTotalGb;
  final List<DriveTelemetry> drives;
  final List<String> ips;
  final String hostname;
  final double gpuPercent;
  final int batteryPercent;
  final bool isCharging;
  final bool hasBattery;
  final int brightness;
  final int volumePercent;
  final bool isMuted;
  final bool nightLight;
  final bool safeMode;
  final String activeWindowTitle;

  const TelemetryData({
    this.cpuPercent = 0,
    this.ramPercent = 0,
    this.ramUsedGb = 0,
    this.ramTotalGb = 0,
    this.drives = const [],
    this.ips = const [],
    this.hostname = '',
    this.gpuPercent = 0,
    this.batteryPercent = 0,
    this.isCharging = false,
    this.hasBattery = false,
    this.brightness = -1,
    this.volumePercent = -1,
    this.isMuted = false,
    this.nightLight = false,
    this.safeMode = false,
    this.activeWindowTitle = '',
  });

  factory TelemetryData.fromJson(Map<String, dynamic> json) {
    return TelemetryData(
      cpuPercent: (json['cpu'] as num?)?.toDouble() ?? 0,
      ramPercent: (json['ramPercent'] as num?)?.toDouble() ?? 0,
      ramUsedGb: (json['ramUsedGb'] as num?)?.toDouble() ?? 0,
      ramTotalGb: (json['ramTotalGb'] as num?)?.toDouble() ?? 0,
      drives: (json['drives'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(DriveTelemetry.fromJson)
          .toList(growable: false),
      ips: (json['ips'] as List<dynamic>? ?? const []).whereType<String>().toList(growable: false),
      hostname: json['hostname'] as String? ?? '',
      gpuPercent: (json['gpuPercent'] as num?)?.toDouble() ?? 0,
      batteryPercent: (json['batteryPercent'] as num?)?.toInt() ?? 0,
      isCharging: json['isCharging'] as bool? ?? false,
      hasBattery: json['hasBattery'] as bool? ?? false,
      brightness: (json['brightness'] as num?)?.toInt() ?? -1,
      volumePercent: (json['volumePercent'] as num?)?.toInt() ?? -1,
      isMuted: json['isMuted'] as bool? ?? false,
      nightLight: json['nightLight'] as bool? ?? false,
      safeMode: json['safeMode'] as bool? ?? false,
      activeWindowTitle: json['activeWindowTitle'] as String? ?? '',
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TelemetryData &&
          cpuPercent == other.cpuPercent &&
          ramPercent == other.ramPercent &&
          ramUsedGb == other.ramUsedGb &&
          ramTotalGb == other.ramTotalGb &&
          listEquals(drives, other.drives) &&
          listEquals(ips, other.ips) &&
          hostname == other.hostname &&
          gpuPercent == other.gpuPercent &&
          batteryPercent == other.batteryPercent &&
          isCharging == other.isCharging &&
          hasBattery == other.hasBattery &&
          brightness == other.brightness &&
          volumePercent == other.volumePercent &&
          isMuted == other.isMuted &&
          nightLight == other.nightLight &&
          safeMode == other.safeMode &&
          activeWindowTitle == other.activeWindowTitle;

  @override
  int get hashCode => Object.hash(
        cpuPercent,
        ramPercent,
        hostname,
        gpuPercent,
        batteryPercent,
        brightness,
        volumePercent,
        isMuted,
        nightLight,
        safeMode,
        activeWindowTitle,
        Object.hashAll(drives),
      );
}

@immutable
class RemoteAppInfo {
  final int pid;
  final String name;
  final String title;
  final double memoryMb;
  final bool responding;

  const RemoteAppInfo({
    required this.pid,
    required this.name,
    required this.title,
    required this.memoryMb,
    required this.responding,
  });

  factory RemoteAppInfo.fromJson(Map<String, dynamic> json) => RemoteAppInfo(
        pid: (json['pid'] as num?)?.toInt() ?? 0,
        name: json['name'] as String? ?? '',
        title: json['title'] as String? ?? '',
        memoryMb: (json['memoryMb'] as num?)?.toDouble() ?? 0,
        responding: json['responding'] as bool? ?? true,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RemoteAppInfo &&
          pid == other.pid &&
          name == other.name &&
          title == other.title &&
          memoryMb == other.memoryMb &&
          responding == other.responding;

  @override
  int get hashCode => Object.hash(pid, name, title, memoryMb, responding);
}

@immutable
class QrPairingPayload {
  final int version;
  final List<String> hosts;
  final int port;
  final String pin;
  final String? qrSecret;
  final String? pcIdentityPubB64;

  const QrPairingPayload({
    required this.version,
    required this.hosts,
    required this.port,
    required this.pin,
    this.qrSecret,
    this.pcIdentityPubB64,
  });

  static QrPairingPayload? tryParse(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final version = (decoded['v'] as num?)?.toInt() ?? 1;
      final port = (decoded['port'] as num?)?.toInt() ?? 45556;
      final pin = (decoded['pin'] as String?) ?? (decoded['key'] as String?) ?? '';
      final qrSecret = decoded['qrSecret'] as String?;
      final pcPub = decoded['pub'] as String?;
      final primary = (decoded['host'] as String?) ?? (decoded['ip'] as String?) ?? '';
      final hosts = <String>{
        if (decoded['hosts'] is List)
          ...(decoded['hosts'] as List).whereType<String>().where((h) => h.trim().isNotEmpty),
        if (primary.trim().isNotEmpty) primary.trim(),
      }.toList(growable: false);

      if (hosts.isEmpty || (pin.isEmpty && (qrSecret == null || qrSecret.isEmpty))) {
        return null;
      }
      return QrPairingPayload(
        version: version,
        hosts: hosts,
        port: port,
        pin: pin,
        qrSecret: qrSecret,
        pcIdentityPubB64: pcPub,
      );
    } catch (_) {
      return null;
    }
  }
}

@immutable
class IncomingFileOffer {
  final String id;
  final String fileName;
  final String pcPath;
  final int sizeBytes;
  final String sha256;

  const IncomingFileOffer({
    required this.id,
    required this.fileName,
    required this.pcPath,
    required this.sizeBytes,
    this.sha256 = '',
  });
}

@immutable
class PcQuickFolder {
  final String name;
  final String path;

  const PcQuickFolder({required this.name, required this.path});

  factory PcQuickFolder.fromJson(Map<String, dynamic> json) => PcQuickFolder(
        name: json['name'] as String? ?? 'Folder',
        path: json['path'] as String? ?? '',
      );
}

@immutable
class NetworkState {
  final bool isConnected;
  final bool isDiscovering;
  final String? connectedIp;
  final String? connectedHost;
  final int latencyMs;
  final String? statusMessage;
  final TelemetryData? telemetry;
  final String? deviceId;
  final String? mobilePubKeyB64;
  final String? trustedPcPubB64;
  final bool hasPairToken;
  final int txPacketCount;
  final int rxPacketCount;
  final List<String> diagnosticsLog;

  const NetworkState({
    this.isConnected = false,
    this.isDiscovering = false,
    this.connectedIp,
    this.connectedHost,
    this.latencyMs = 0,
    this.statusMessage,
    this.telemetry,
    this.deviceId,
    this.mobilePubKeyB64,
    this.trustedPcPubB64,
    this.hasPairToken = false,
    this.txPacketCount = 0,
    this.rxPacketCount = 0,
    this.diagnosticsLog = const [],
  });

  NetworkState copyWith({
    bool? isConnected,
    bool? isDiscovering,
    String? connectedIp,
    bool clearConnectedIp = false,
    String? connectedHost,
    bool clearConnectedHost = false,
    int? latencyMs,
    String? statusMessage,
    bool clearStatusMessage = false,
    TelemetryData? telemetry,
    bool clearTelemetry = false,
    String? deviceId,
    String? mobilePubKeyB64,
    String? trustedPcPubB64,
    bool clearTrustedPcPub = false,
    bool? hasPairToken,
    int? txPacketCount,
    int? rxPacketCount,
    List<String>? diagnosticsLog,
  }) {
    return NetworkState(
      isConnected: isConnected ?? this.isConnected,
      isDiscovering: isDiscovering ?? this.isDiscovering,
      connectedIp: clearConnectedIp ? null : (connectedIp ?? this.connectedIp),
      connectedHost: clearConnectedHost ? null : (connectedHost ?? this.connectedHost),
      latencyMs: latencyMs ?? this.latencyMs,
      statusMessage: clearStatusMessage ? null : (statusMessage ?? this.statusMessage),
      telemetry: clearTelemetry ? null : (telemetry ?? this.telemetry),
      deviceId: deviceId ?? this.deviceId,
      mobilePubKeyB64: mobilePubKeyB64 ?? this.mobilePubKeyB64,
      trustedPcPubB64: clearTrustedPcPub ? null : (trustedPcPubB64 ?? this.trustedPcPubB64),
      hasPairToken: hasPairToken ?? this.hasPairToken,
      txPacketCount: txPacketCount ?? this.txPacketCount,
      rxPacketCount: rxPacketCount ?? this.rxPacketCount,
      diagnosticsLog: diagnosticsLog ?? this.diagnosticsLog,
    );
  }
}
