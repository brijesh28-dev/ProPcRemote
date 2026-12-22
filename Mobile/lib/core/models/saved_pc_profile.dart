import 'dart:convert';
import 'package:flutter/foundation.dart';

@immutable
class SavedPcProfile {
  final String pcIdPubB64;
  final String name;
  final List<String> hosts;
  final int port;
  final String? macAddress;
  final int lastSeenMs;

  const SavedPcProfile({
    required this.pcIdPubB64,
    required this.name,
    required this.hosts,
    this.port = 45556,
    this.macAddress,
    this.lastSeenMs = 0,
  });

  String get primaryHost => hosts.isNotEmpty ? hosts.first : '';

  SavedPcProfile copyWith({
    String? name,
    List<String>? hosts,
    int? port,
    String? macAddress,
    int? lastSeenMs,
  }) {
    return SavedPcProfile(
      pcIdPubB64: pcIdPubB64,
      name: name ?? this.name,
      hosts: hosts ?? this.hosts,
      port: port ?? this.port,
      macAddress: macAddress ?? this.macAddress,
      lastSeenMs: lastSeenMs ?? this.lastSeenMs,
    );
  }

  Map<String, dynamic> toJson() => {
        'pcIdPubB64': pcIdPubB64,
        'name': name,
        'hosts': hosts,
        'port': port,
        if (macAddress != null && macAddress!.isNotEmpty) 'macAddress': macAddress,
        'lastSeenMs': lastSeenMs,
      };

  static SavedPcProfile? fromJson(Map<String, dynamic> json) {
    final pub = json['pcIdPubB64'] as String?;
    final name = json['name'] as String?;
    final rawHosts = json['hosts'];
    if (pub == null || pub.isEmpty || name == null || rawHosts is! List) return null;
    final hosts = rawHosts.whereType<String>().where((h) => h.trim().isNotEmpty).toList(growable: false);
    if (hosts.isEmpty) return null;
    return SavedPcProfile(
      pcIdPubB64: pub,
      name: name,
      hosts: hosts,
      port: (json['port'] as num?)?.toInt() ?? 45556,
      macAddress: json['macAddress'] as String?,
      lastSeenMs: (json['lastSeenMs'] as num?)?.toInt() ?? 0,
    );
  }

  static List<SavedPcProfile> decodeList(String? rawJson) {
    if (rawJson == null || rawJson.isEmpty) return const [];
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(fromJson)
          .whereType<SavedPcProfile>()
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  static String encodeList(List<SavedPcProfile> list) =>
      jsonEncode(list.map((e) => e.toJson()).toList(growable: false));

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SavedPcProfile &&
          pcIdPubB64 == other.pcIdPubB64 &&
          name == other.name &&
          port == other.port &&
          macAddress == other.macAddress &&
          lastSeenMs == other.lastSeenMs &&
          listEquals(hosts, other.hosts);

  @override
  int get hashCode =>
      Object.hash(pcIdPubB64, name, port, macAddress, lastSeenMs, Object.hashAll(hosts));
}
