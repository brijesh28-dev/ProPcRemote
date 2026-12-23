import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../common/offline_banner.dart';
import '../controls/components/hub_components.dart';
import '../controls/controls_viewmodel.dart';
import 'touchpad_viewmodel.dart';
import 'components/touchpad_header.dart';
import 'components/integrated_trackpad.dart';
import 'components/touchpad_utility_strip.dart';
import 'components/keyboard_panel.dart';
import 'components/modifier_bar.dart';
import 'components/presentation_panel.dart';
import 'components/quick_shortcut_strip.dart';

class TouchpadScreen extends ConsumerWidget {
  const TouchpadScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final state = ref.watch(touchpadViewModelProvider);
    final vm = ref.read(touchpadViewModelProvider.notifier);

    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        child: Column(
          children: [
            const OfflineConnectionBanner(),
            TouchpadHeader(
              currentMode: state.currentMode,
              onModeChanged: vm.setMode,
              hostName: state.connectedHost,
              isConnected: state.isConnected,
              latencyMs: state.latencyMs,
              hapticFeedback: state.hapticFeedback,
            ),
            const SizedBox(height: 6),
            Expanded(
              child: switch (state.currentMode) {
                TouchpadMode.touchpad => _buildTrackpadMode(context, ref, state, vm),
                TouchpadMode.keyboard => _buildKeyboardMode(context, ref, state, vm),
                TouchpadMode.hybrid => _buildSplitMode(context, ref, state, vm),
                TouchpadMode.present => PresentationPanel(
                    onSendRaw: vm.sendShortcut,
                    onPointerMove: vm.onPointerMoveOnly,
                    elapsedSeconds: state.presentationElapsedSeconds,
                    isRunning: state.isPresentationTimerRunning,
                    onToggleTimer: vm.togglePresentationTimer,
                    onResetTimer: vm.resetPresentationTimer,
                    hapticFeedback: state.hapticFeedback,
                  ),
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _confirmLock(BuildContext context, WidgetRef ref) {
    final lockCmd = ref
        .read(controlsViewModelProvider)
        .allCommands
        .where((c) => c.id == 'cmd_lock')
        .firstOrNull;
    if (lockCmd != null) {
      confirmAndExecuteCommand(context, ref, lockCmd);
    } else {
      ref.read(touchpadViewModelProvider.notifier).sendShortcut('CMD:Lock');
    }
  }

  Widget _buildTrackpadMode(
    BuildContext context,
    WidgetRef ref,
    TouchpadState state,
    TouchpadViewModel vm,
  ) {
    return Column(
      children: [
        TouchpadUtilityStrip(
          isDragLocked: state.isDragLocked,
          onToggleDragLock: vm.toggleDragLock,
          scrollMode: state.scrollMode,
          onToggleScrollMode: vm.toggleScrollMode,
          sensitivity: state.sensitivity,
          onSensitivityChanged: vm.setSensitivity,
        ),
        const SizedBox(height: 8),
        Expanded(
          child: IntegratedTrackpad(
            cursorX: state.cursorX,
            cursorY: state.cursorY,
            onPointerStart: vm.onPointerStart,
            onPointerEnd: vm.onPointerEnd,
            onPanUpdate: vm.onPanUpdate,
            onTwoFingerScroll: vm.onTwoFingerScroll,
            onTap: vm.onTap,
            onTwoFingerTap: vm.onTwoFingerTap,
            onDoubleTap: vm.onDoubleTap,
            onLeftClick: vm.onLeftClick,
            onMiddleClick: vm.onMiddleClick,
            onRightClick: vm.onRightClick,
            isDragLocked: state.isDragLocked,
            onToggleDragLock: vm.toggleDragLock,
            scrollMode: state.scrollMode,
            fastTapClick: state.fastTapClick,
            hapticFeedback: state.hapticFeedback,
          ),
        ),
        const SizedBox(height: 10),
        QuickShortcutStrip(
          shortcuts: state.quickShortcuts,
          onTap: (shortcut) {
            if (state.hapticFeedback) HapticFeedback.lightImpact();
            if (shortcut.rawCmd == 'CMD:Lock') {
              _confirmLock(context, ref);
              return;
            }
            vm.sendShortcut(
              shortcut.rawCmd.isNotEmpty ? shortcut.rawCmd : shortcut.keys,
            );
          },
        ),
      ],
    );
  }

  Widget _buildKeyboardMode(
    BuildContext context,
    WidgetRef ref,
    TouchpadState state,
    TouchpadViewModel vm,
  ) {
    return Column(
      children: [
        ModifierBar(
          ctrlPressed: state.ctrlPressed,
          altPressed: state.altPressed,
          shiftPressed: state.shiftPressed,
          winPressed: state.winPressed,
          onToggleCtrl: vm.toggleCtrl,
          onToggleAlt: vm.toggleAlt,
          onToggleShift: vm.toggleShift,
          onToggleWin: vm.toggleWin,
          onReset: vm.resetModifiers,
        ),
        const SizedBox(height: 6),
        Expanded(
          child: KeyboardPanel(
            onSendText: vm.sendKeyboardText,
            onSendTextConfirmed: vm.sendKeyboardTextConfirmed,
            onKeyCommand: vm.sendKeyCommand,
            onSendRaw: vm.sendShortcut,
            onLockRequested: () => _confirmLock(context, ref),
            hapticFeedback: state.hapticFeedback,
          ),
        ),
        const SizedBox(height: 10),
        QuickShortcutStrip(
          shortcuts: state.quickShortcuts,
          onTap: (shortcut) {
            if (state.hapticFeedback) HapticFeedback.lightImpact();
            if (shortcut.rawCmd == 'CMD:Lock') {
              _confirmLock(context, ref);
              return;
            }
            vm.sendShortcut(
              shortcut.rawCmd.isNotEmpty ? shortcut.rawCmd : shortcut.keys,
            );
          },
        ),
      ],
    );
  }

  Widget _buildSplitMode(
    BuildContext context,
    WidgetRef ref,
    TouchpadState state,
    TouchpadViewModel vm,
  ) {
    return Column(
      children: [
        Expanded(
          flex: 4,
          child: IntegratedTrackpad(
            cursorX: state.cursorX,
            cursorY: state.cursorY,
            onPointerStart: vm.onPointerStart,
            onPointerEnd: vm.onPointerEnd,
            onPanUpdate: vm.onPanUpdate,
            onTwoFingerScroll: vm.onTwoFingerScroll,
            onTap: vm.onTap,
            onTwoFingerTap: vm.onTwoFingerTap,
            onDoubleTap: vm.onDoubleTap,
            onLeftClick: vm.onLeftClick,
            onMiddleClick: vm.onMiddleClick,
            onRightClick: vm.onRightClick,
            isDragLocked: state.isDragLocked,
            onToggleDragLock: vm.toggleDragLock,
            scrollMode: state.scrollMode,
            fastTapClick: state.fastTapClick,
            hapticFeedback: state.hapticFeedback,
            showCursorHint: true,
          ),
        ),
        const SizedBox(height: 8),
        ModifierBar(
          ctrlPressed: state.ctrlPressed,
          altPressed: state.altPressed,
          shiftPressed: state.shiftPressed,
          winPressed: state.winPressed,
          onToggleCtrl: vm.toggleCtrl,
          onToggleAlt: vm.toggleAlt,
          onToggleShift: vm.toggleShift,
          onToggleWin: vm.toggleWin,
          onReset: vm.resetModifiers,
        ),
        Expanded(
          flex: 5,
          child: KeyboardPanel(
            onSendText: vm.sendKeyboardText,
            onSendTextConfirmed: vm.sendKeyboardTextConfirmed,
            onKeyCommand: vm.sendKeyCommand,
            onSendRaw: vm.sendShortcut,
            onLockRequested: () => _confirmLock(context, ref),
            hapticFeedback: state.hapticFeedback,
          ),
        ),
      ],
    );
  }
}
