import 'dart:convert';
import 'package:flutter/foundation.dart';

@immutable
class CustomMacro {
  final String id;
  final String label;
  final List<String> steps;
  final String iconName;
  final bool requiresConfirmation;

  const CustomMacro({
    required this.id,
    required this.label,
    required this.steps,
    this.iconName = 'bolt',
    this.requiresConfirmation = false,
  });

  static bool isValidStep(String raw) {
    final s = raw.trim();
    if (s.isEmpty || s.contains('\n') || s.contains('\r')) return false;
    return s.startsWith('CMD:') ||
        s.startsWith('KEY:') ||
        s.startsWith('SET:') ||
        s.startsWith('APP:') ||
        s.startsWith('MOUSE:');
  }

  static const List<CustomMacro> defaultPresets = [
    CustomMacro(
      id: 'preset_movie_night',
      label: 'Movie Night',
      steps: ['APP:LAUNCH:vlc', 'SET:VOLUME:65', 'CMD:PlayPause'],
      iconName: 'movie',
    ),
    CustomMacro(
      id: 'preset_snip',
      label: 'Screen Snip',
      steps: ['KEY:CHORD:WIN+SHIFT|S'],
      iconName: 'crop',
    ),
    CustomMacro(
      id: 'preset_lock_mute',
      label: 'Lock & Mute',
      steps: ['SET:MUTE:1', 'CMD:Lock'],
      iconName: 'lock',
    ),
    CustomMacro(
      id: 'preset_new_tab',
      label: 'New Tab',
      steps: ['KEY:CHORD:CTRL|T'],
      iconName: 'tab',
    ),
  ];

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'steps': steps,
        'iconName': iconName,
        'requiresConfirmation': requiresConfirmation,
      };

  static CustomMacro? fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String?;
    final label = json['label'] as String?;
    final rawSteps = json['steps'];
    if (id == null || id.isEmpty || label == null || label.isEmpty || rawSteps is! List) {
      return null;
    }
    final steps = rawSteps
        .whereType<String>()
        .map((s) => s.trim())
        .where(isValidStep)
        .toList(growable: false);
    if (steps.isEmpty) return null;
    return CustomMacro(
      id: id,
      label: label,
      steps: steps,
      iconName: json['iconName'] as String? ?? 'bolt',
      requiresConfirmation: json['requiresConfirmation'] as bool? ?? false,
    );
  }

  static List<CustomMacro> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return defaultPresets;
    try {
      final list = jsonDecode(raw);
      if (list is! List) return defaultPresets;
      final parsed = list
          .whereType<Map<String, dynamic>>()
          .map(fromJson)
          .whereType<CustomMacro>()
          .toList(growable: false);
      return parsed.isEmpty ? defaultPresets : parsed;
    } catch (_) {
      return defaultPresets;
    }
  }

  static String encodeList(List<CustomMacro> macros) =>
      jsonEncode(macros.map((m) => m.toJson()).toList(growable: false));

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CustomMacro &&
          id == other.id &&
          label == other.label &&
          iconName == other.iconName &&
          requiresConfirmation == other.requiresConfirmation &&
          listEquals(steps, other.steps);

  @override
  int get hashCode =>
      Object.hash(id, label, iconName, requiresConfirmation, Object.hashAll(steps));
}
