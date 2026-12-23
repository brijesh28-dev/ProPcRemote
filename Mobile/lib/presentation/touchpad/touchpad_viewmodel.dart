import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/network_service.dart';
import '../settings/settings_viewmodel.dart';

enum TouchpadMode { touchpad, keyboard, hybrid, present }

class QuickShortcut {
  final String label;
  final String keys;
  final IconData icon;
  final String rawCmd;

  const QuickShortcut(this.label, this.keys, this.icon, {this.rawCmd = ''});
}

@immutable
class TouchpadState {
  final TouchpadMode currentMode;
  final bool isConnected;
  final String connectedHost;
  final int latencyMs;
  final double cursorX;
  final double cursorY;
  final bool isDragLocked;
  final double sensitivity;
  final bool scrollMode;
  final bool naturalScrolling;
  final bool fastTapClick;
  final bool hapticFeedback;
  final bool ctrlPressed;
  final bool altPressed;
  final bool shiftPressed;
  final bool winPressed;
  final int presentationElapsedSeconds;
  final bool isPresentationTimerRunning;
  final List<QuickShortcut> quickShortcuts;

  const TouchpadState({
    required this.currentMode,
    required this.isConnected,
    this.connectedHost = 'Windows PC',
    this.latencyMs = 0,
    required this.cursorX,
    required this.cursorY,
    required this.isDragLocked,
    this.sensitivity = 0.5,
    this.scrollMode = false,
    this.naturalScrolling = true,
    this.fastTapClick = false,
    this.hapticFeedback = true,
    required this.ctrlPressed,
    required this.altPressed,
    required this.shiftPressed,
    required this.winPressed,
    this.presentationElapsedSeconds = 0,
    this.isPresentationTimerRunning = false,
    required this.quickShortcuts,
  });

  TouchpadState copyWith({
    TouchpadMode? currentMode,
    bool? isConnected,
    String? connectedHost,
    int? latencyMs,
    double? cursorX,
    double? cursorY,
    bool? isDragLocked,
    double? sensitivity,
    bool? scrollMode,
    bool? naturalScrolling,
    bool? fastTapClick,
    bool? hapticFeedback,
    bool? ctrlPressed,
    bool? altPressed,
    bool? shiftPressed,
    bool? winPressed,
    int? presentationElapsedSeconds,
    bool? isPresentationTimerRunning,
    List<QuickShortcut>? quickShortcuts,
  }) {
    return TouchpadState(
      currentMode: currentMode ?? this.currentMode,
      isConnected: isConnected ?? this.isConnected,
      connectedHost: connectedHost ?? this.connectedHost,
      latencyMs: latencyMs ?? this.latencyMs,
      cursorX: cursorX ?? this.cursorX,
      cursorY: cursorY ?? this.cursorY,
      isDragLocked: isDragLocked ?? this.isDragLocked,
      sensitivity: sensitivity ?? this.sensitivity,
      scrollMode: scrollMode ?? this.scrollMode,
      naturalScrolling: naturalScrolling ?? this.naturalScrolling,
      fastTapClick: fastTapClick ?? this.fastTapClick,
      hapticFeedback: hapticFeedback ?? this.hapticFeedback,
      ctrlPressed: ctrlPressed ?? this.ctrlPressed,
      altPressed: altPressed ?? this.altPressed,
      shiftPressed: shiftPressed ?? this.shiftPressed,
      winPressed: winPressed ?? this.winPressed,
      presentationElapsedSeconds: presentationElapsedSeconds ?? this.presentationElapsedSeconds,
      isPresentationTimerRunning: isPresentationTimerRunning ?? this.isPresentationTimerRunning,
      quickShortcuts: quickShortcuts ?? this.quickShortcuts,
    );
  }
}

class TouchpadViewModel extends Notifier<TouchpadState> {
  static const Duration _telemetryCursorSettleWindow = Duration(milliseconds: 500);

  double _pendingDx = 0;
  double _pendingDy = 0;
  Timer? _coalesceTimer;
  Timer? _presentationTickTimer;
  final Stopwatch _presentationStopwatch = Stopwatch();
  bool _isPointerActive = false;
  DateTime? _lastLocalMoveAt;

  @override
  TouchpadState build() {
    ref.onDispose(() {
      _coalesceTimer?.cancel();
      _presentationTickTimer?.cancel();
      _presentationStopwatch.stop();
    });

    ref.listen(networkServiceProvider, (prev, next) {
      final t = next.telemetry;
      final telemetryChanged = t != null && t != prev?.telemetry;
      final now = ref.read(clockProvider).now();
      final inLocalMoveHold = _isPointerActive ||
          (_lastLocalMoveAt != null &&
              now.difference(_lastLocalMoveAt!) < _telemetryCursorSettleWindow);
      final shouldSyncCursor = telemetryChanged && !inLocalMoveHold;
      // M31: clear local drag lock state whenever connection drops.
      final nextDragLocked = next.isConnected ? state.isDragLocked : false;

      state = state.copyWith(
        isConnected: next.isConnected,
        connectedHost: next.connectedHost ?? 'Windows PC',
        latencyMs: next.latencyMs,
        isDragLocked: nextDragLocked,
        cursorX: shouldSyncCursor ? t.cursorX.clamp(0.0, 1.0) : state.cursorX,
        cursorY: shouldSyncCursor ? t.cursorY.clamp(0.0, 1.0) : state.cursorY,
      );
    });

    ref.listen(settingsViewModelProvider, (_, next) {
      state = state.copyWith(
        sensitivity: next.pointerSpeed,
        naturalScrolling: next.naturalScrolling,
        fastTapClick: next.fastTapClick,
        hapticFeedback: next.hapticFeedback,
      );
    });

    final net = ref.read(networkServiceProvider);
    final settings = ref.read(settingsViewModelProvider);

    return TouchpadState(
      currentMode: TouchpadMode.touchpad,
      isConnected: net.isConnected,
      connectedHost: net.connectedHost ?? 'Windows PC',
      latencyMs: net.latencyMs,
      cursorX: net.telemetry?.cursorX.clamp(0.0, 1.0) ?? 0.5,
      cursorY: net.telemetry?.cursorY.clamp(0.0, 1.0) ?? 0.5,
      isDragLocked: false,
      sensitivity: settings.pointerSpeed,
      naturalScrolling: settings.naturalScrolling,
      fastTapClick: settings.fastTapClick,
      hapticFeedback: settings.hapticFeedback,
      ctrlPressed: false,
      altPressed: false,
      shiftPressed: false,
      winPressed: false,
      quickShortcuts: const [
        QuickShortcut('Copy', 'Ctrl+C', Icons.copy, rawCmd: 'KEY:COPY'),
        QuickShortcut('Paste', 'Ctrl+V', Icons.paste, rawCmd: 'KEY:PASTE'),
        QuickShortcut('Switch', 'Alt+Tab', Icons.flip_to_front, rawCmd: 'KEY:ALTTAB'),
        QuickShortcut('Desktop', 'Win+D', Icons.desktop_windows, rawCmd: 'KEY:SHOWDESKTOP'),
        QuickShortcut('Task Mgr', 'Ctrl+Shift+Esc', Icons.monitor_heart, rawCmd: 'KEY:TASKMANAGER'),
        QuickShortcut('Lock', 'Win+L', Icons.lock_outline, rawCmd: 'CMD:Lock'),
      ],
    );
  }

  NetworkService get _net => ref.read(networkServiceProvider.notifier);

  void setMode(TouchpadMode mode) {
    // M31: release Drag Lock when leaving pointer-capable modes.
    if (state.isDragLocked && mode != TouchpadMode.touchpad && mode != TouchpadMode.hybrid) {
      if (state.isConnected) _net.sendRaw('MOUSE:LUP');
      state = state.copyWith(currentMode: mode, isDragLocked: false);
      return;
    }
    state = state.copyWith(currentMode: mode);
  }

  // M50: Presentation timer persists across mode switches inside TouchpadViewModel.
  void togglePresentationTimer() {
    if (_presentationStopwatch.isRunning) {
      _presentationStopwatch.stop();
      _presentationTickTimer?.cancel();
      _presentationTickTimer = null;
      state = state.copyWith(
        isPresentationTimerRunning: false,
        presentationElapsedSeconds: _presentationStopwatch.elapsed.inSeconds,
      );
    } else {
      _presentationStopwatch.start();
      _presentationTickTimer?.cancel();
      _presentationTickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!ref.mounted) return;
        state = state.copyWith(
          presentationElapsedSeconds: _presentationStopwatch.elapsed.inSeconds,
        );
      });
      state = state.copyWith(
        isPresentationTimerRunning: true,
        presentationElapsedSeconds: _presentationStopwatch.elapsed.inSeconds,
      );
    }
  }

  void resetPresentationTimer() {
    _presentationStopwatch.reset();
    state = state.copyWith(presentationElapsedSeconds: 0);
  }

  void onPointerStart() {
    _isPointerActive = true;
  }

  void onPointerEnd() {
    _isPointerActive = false;
    if (_coalesceTimer != null) {
      _coalesceTimer!.cancel();
      _flushPendingMove();
    }
  }

  void onPanUpdate(double dx, double dy) {
    final sens = 1.0 + state.sensitivity * 3.0;
    if (state.scrollMode) {
      final dir = state.naturalScrolling ? 1 : -1;
      final delta = (dy * sens * 25 * dir).round();
      if (delta != 0) _net.sendRaw('MOUSE:SCROLL:$delta');
      return;
    }

    onPointerMoveOnly(dx, dy);
  }

  /// Always moves the PC cursor regardless of [TouchpadState.scrollMode] (used by Presentation mode).
  void onPointerMoveOnly(double dx, double dy) {
    final sens = 1.0 + state.sensitivity * 3.0;
    _lastLocalMoveAt = ref.read(clockProvider).now();
    _pendingDx += dx * sens;
    _pendingDy += dy * sens;
    _coalesceTimer ??= Timer(const Duration(milliseconds: 16), _flushPendingMove);

    final newX = (state.cursorX + dx * sens * 0.0012).clamp(0.0, 1.0);
    final newY = (state.cursorY + dy * sens * 0.0012).clamp(0.0, 1.0);
    state = state.copyWith(cursorX: newX, cursorY: newY);
  }

  void onTwoFingerScroll(double dy) {
    final sens = 1.0 + state.sensitivity * 2.5;
    final dir = state.naturalScrolling ? 1 : -1;
    final delta = (dy * sens * 25 * dir).round();
    if (delta != 0) _net.sendRaw('MOUSE:SCROLL:$delta');
  }

  void _flushPendingMove() {
    _coalesceTimer = null;
    final rdx = _pendingDx.round();
    final rdy = _pendingDy.round();
    _pendingDx -= rdx;
    _pendingDy -= rdy;
    if (rdx != 0 || rdy != 0) {
      _lastLocalMoveAt = ref.read(clockProvider).now();
      _net.sendRaw('MOUSE:MOVE:$rdx:$rdy');
    }
  }

  void onLeftClick() {
    if (state.isDragLocked) {
      _net.sendRaw('MOUSE:LUP');
      state = state.copyWith(isDragLocked: false);
    } else {
      _net.sendRaw('MOUSE:LCLICK');
    }
  }

  void onRightClick() => _net.sendRaw('MOUSE:RCLICK');
  void onMiddleClick() => _net.sendRaw('MOUSE:MCLICK');
  void onDoubleTap() => _net.sendRaw('MOUSE:DCLICK');
  void onTap() => onLeftClick();
  void onTwoFingerTap() => _net.sendRaw('MOUSE:RCLICK');

  void sendKeyboardText(String text) {
    if (text.isEmpty) return;
    if (text.length == 1 && _hasActiveModifiers()) {
      sendKeyCommand(text.toUpperCase());
      return;
    }
    // M34: submitting multi-character plain text consumes/clears armed modifiers explicitly.
    if (_hasActiveModifiers()) {
      resetModifiers();
    }
    _net.sendRaw('KEY:TYPE:$text');
  }

  /// M14: sends keyboard text with acknowledgement so callers keep the draft on failure.
  Future<String?> sendKeyboardTextConfirmed(String text) async {
    if (text.isEmpty) return null;
    if (!state.isConnected) {
      return 'Connect to PC before sending text.';
    }
    if (text.length == 1 && _hasActiveModifiers()) {
      final mods = _activeModifierList();
      final rsp = await _net.sendQuery('KEY:CHORD:${mods.join('+')}|${text.toUpperCase()}');
      if (rsp == 'OK') {
        resetModifiers();
        return null;
      }
      if (rsp == null) return 'No response from PC.';
      return rsp;
    }
    final rsp = await _net.sendQuery('KEY:TYPE:$text');
    if (rsp == 'OK') {
      if (_hasActiveModifiers()) resetModifiers();
      return null;
    }
    if (rsp == null) return 'No response from PC.';
    if (rsp == 'BLOCKED:SAFE_MODE') return 'Blocked by PC Safe Mode.';
    if (rsp == 'BLOCKED:INPUT_DISABLED') return 'Remote input is disabled on PC.';
    return rsp;
  }

  void sendKeyCommand(String keyName) {
    final mods = _activeModifierList();
    if (mods.isNotEmpty) {
      _net.sendRaw('KEY:CHORD:${mods.join('+')}|$keyName');
      resetModifiers();
    } else {
      _net.sendRaw('KEY:PRESS:$keyName');
    }
  }

  void sendShortcut(String cmd) => _net.sendRaw(cmd);

  bool _hasActiveModifiers() =>
      state.ctrlPressed || state.altPressed || state.shiftPressed || state.winPressed;

  List<String> _activeModifierList() => [
        if (state.ctrlPressed) 'CTRL',
        if (state.altPressed) 'ALT',
        if (state.shiftPressed) 'SHIFT',
        if (state.winPressed) 'WIN',
      ];

  void toggleDragLock() {
    if (!state.isConnected) return;
    final next = !state.isDragLocked;
    _net.sendRaw(next ? 'MOUSE:LDOWN' : 'MOUSE:LUP');
    state = state.copyWith(isDragLocked: next);
  }

  void toggleScrollMode() => state = state.copyWith(scrollMode: !state.scrollMode);

  void setSensitivity(double v) {
    state = state.copyWith(sensitivity: v);
    ref.read(settingsViewModelProvider.notifier).setPointerSpeed(v);
  }

  void toggleCtrl() => state = state.copyWith(ctrlPressed: !state.ctrlPressed);
  void toggleAlt() => state = state.copyWith(altPressed: !state.altPressed);
  void toggleShift() => state = state.copyWith(shiftPressed: !state.shiftPressed);
  void toggleWin() => state = state.copyWith(winPressed: !state.winPressed);

  void resetModifiers() => state = state.copyWith(
        ctrlPressed: false,
        altPressed: false,
        shiftPressed: false,
        winPressed: false,
      );
}

final touchpadViewModelProvider =
    NotifierProvider<TouchpadViewModel, TouchpadState>(TouchpadViewModel.new);
