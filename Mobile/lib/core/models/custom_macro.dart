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

  static const Set<String> _knownKeyNames = {
    'ESC', 'ESCAPE', 'TAB', 'ENTER', 'RETURN', 'SPACE',
    'BACK', 'BACKSPACE', 'DEL', 'DELETE', 'INS', 'INSERT',
    'HOME', 'END', 'PGUP', 'PAGEUP', 'PGDN', 'PAGEDOWN',
    'PRTSC', 'PRINTSCREEN', 'UP', 'ARROWUP', 'DOWN', 'ARROWDOWN',
    'LEFT', 'ARROWLEFT', 'RIGHT', 'ARROWRIGHT',
    'F1', 'F2', 'F3', 'F4', 'F5', 'F6', 'F7', 'F8', 'F9', 'F10', 'F11', 'F12',
  };

  static const Set<String> _knownKeyActions = {
    'TYPE', 'CHORD', 'PRESS', 'COPY', 'PASTE', 'CUT', 'UNDO', 'REDO',
    'SELECTALL', 'ESCAPE', 'ENTER', 'TAB', 'BACKSPACE', 'DELETE',
    'HOME', 'END', 'PAGEUP', 'PAGEDOWN', 'PRINTSCREEN',
    'ARROWUP', 'ARROWDOWN', 'ARROWLEFT', 'ARROWRIGHT',
    'ALTF4', 'TASKVIEW', 'ALTTAB', 'SHOWDESKTOP', 'TASKMANAGER',
  };

  static const Set<String> _knownModifiers = {'CTRL', 'CONTROL', 'ALT', 'SHIFT', 'WIN', 'LWIN'};

  static const Set<String> _knownCommands = {
    'lock', 'sleep', 'shutdown', 'restart', 'minimizeall', 'minimizewindow',
    'maximizewindow', 'taskmanager', 'commandprompt', 'powershell',
    'killunresponsive', 'flushdns', 'opencdrive', 'emptyrecyclebin',
    'screenshot', 'turnoffdisplay', 'brightnessup', 'brightnessdown',
    'togglewifi', 'togglebluetooth', 'togglenightlight', 'setpowermode',
    'volumeup', 'volumedown', 'volumemute', 'playpause', 'nexttrack', 'prevtrack',
    'launchchrome', 'launchedge', 'launchcalculator', 'launchnotepad', 'launchexplorer',
    'copy', 'paste', 'escape', 'taskview', 'alttab', 'closewindow',
    'leftclick', 'rightclick', 'doubleclick', 'middleclick',
  };

  static const Set<String> _dangerousCommands = {
    'lock', 'sleep', 'shutdown', 'restart', 'emptyrecyclebin',
    'killunresponsive', 'commandprompt', 'powershell', 'togglewifi',
  };

  static bool _isValidKeyName(String raw) {
    final key = raw.trim();
    if (key.isEmpty) return false;
    if (_knownKeyNames.contains(key.toUpperCase())) return true;
    return key.length == 1 && key.codeUnitAt(0) >= 0x20;
  }

  /// Returns a descriptive error string when [raw] is invalid, or null when valid.
  static String? validateStep(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return 'Step cannot be empty.';
    if (s.contains('\n') || s.contains('\r')) return 'Step cannot contain newlines.';
    final parts = s.split(':');
    final prefix = parts[0].toUpperCase();
    switch (prefix) {
      case 'CMD':
        if (parts.length < 2 || parts[1].trim().isEmpty) return 'Missing command name.';
        final cmdName = parts[1].split('|').first.trim().toLowerCase();
        if (!_knownCommands.contains(cmdName)) return 'Unknown command "$cmdName".';
        return null;
      case 'KEY':
        if (parts.length < 2) return 'Missing key action.';
        final action = parts[1].toUpperCase();
        if (!_knownKeyActions.contains(action)) return 'Unknown key action "$action".';
        if (action == 'PRESS') {
          if (parts.length < 3 || !_isValidKeyName(parts.sublist(2).join(':'))) {
            return 'Invalid key name in "$s".';
          }
        } else if (action == 'CHORD') {
          if (parts.length < 3) return 'Missing chord specification.';
          final cp = parts.sublist(2).join(':').split('|');
          if (cp.length != 2) return 'Chord must be MOD+MOD|KEY.';
          final mods = cp[0].split('+').map((m) => m.trim().toUpperCase()).where((m) => m.isNotEmpty).toList();
          if (mods.isEmpty || !mods.every(_knownModifiers.contains)) {
            return 'Invalid modifier in chord "${cp[0]}".';
          }
          if (!_isValidKeyName(cp[1])) return 'Invalid key name "${cp[1]}" in chord.';
        } else if (action == 'TYPE') {
          if (parts.length < 3 || parts.sublist(2).join(':').isEmpty) {
            return 'KEY:TYPE requires non-empty text.';
          }
        }
        return null;
      case 'SET':
        if (parts.length < 3) return 'SET requires SET:<TARGET>:<VALUE>.';
        final target = parts[1].toUpperCase();
        const allowedTargets = {'VOLUME', 'MUTE', 'BRIGHTNESS', 'CLIPBOARD', 'DISPLAY'};
        if (!allowedTargets.contains(target)) return 'Unknown SET target "$target".';
        return null;
      case 'APP':
        if (parts.length < 3 || parts[2].trim().isEmpty) return 'APP requires APP:<OP>:<ARG>.';
        final op = parts[1].toUpperCase();
        const allowedOps = {'LAUNCH', 'FOCUS', 'MINIMIZE', 'MAXIMIZE', 'CLOSE', 'KILL'};
        if (!allowedOps.contains(op)) return 'Unknown APP action "$op".';
        return null;
      case 'MOUSE':
        if (parts.length < 2) return 'Missing mouse action.';
        final op = parts[1].toUpperCase();
        const allowedOps = {'MOVE', 'LDOWN', 'LUP', 'LCLICK', 'RCLICK', 'DCLICK', 'MCLICK', 'SCROLL'};
        if (!allowedOps.contains(op)) return 'Unknown MOUSE action "$op".';
        return null;
      default:
        return 'Step must start with CMD:, KEY:, SET:, APP:, or MOUSE:.';
    }
  }

  static bool isValidStep(String raw) => validateStep(raw) == null;

  static ({int index, String step, String error})? validateAllSteps(List<String> steps) {
    if (steps.isEmpty) {
      return (index: 0, step: '', error: 'Macro has no steps.');
    }
    for (var i = 0; i < steps.length; i++) {
      final err = validateStep(steps[i]);
      if (err != null) return (index: i, step: steps[i], error: err);
    }
    return null;
  }

  bool get hasDangerousStep {
    for (final raw in steps) {
      final s = raw.trim();
      final upper = s.toUpperCase();
      if (upper.startsWith('APP:KILL:')) return true;
      if (upper.startsWith('CMD:')) {
        final name = s.substring(4).split('|').first.trim().toLowerCase();
        if (_dangerousCommands.contains(name)) return true;
      }
    }
    return false;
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
