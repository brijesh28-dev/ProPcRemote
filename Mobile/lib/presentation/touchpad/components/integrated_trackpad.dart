import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/theme/app_colors.dart';

class IntegratedTrackpad extends StatefulWidget {
  final double cursorX;
  final double cursorY;
  final VoidCallback? onPointerStart;
  final VoidCallback? onPointerEnd;
  final Function(double, double) onPanUpdate;
  final Function(double) onTwoFingerScroll;
  final VoidCallback onTap;
  final VoidCallback onTwoFingerTap;
  final VoidCallback onDoubleTap;
  final VoidCallback onLeftClick;
  final VoidCallback onMiddleClick;
  final VoidCallback onRightClick;
  final bool isDragLocked;
  final VoidCallback onToggleDragLock;
  final bool scrollMode;
  final bool fastTapClick;
  final bool hapticFeedback;
  final bool showCursorHint;

  const IntegratedTrackpad({
    super.key,
    required this.cursorX,
    required this.cursorY,
    this.onPointerStart,
    this.onPointerEnd,
    required this.onPanUpdate,
    required this.onTwoFingerScroll,
    required this.onTap,
    required this.onTwoFingerTap,
    required this.onDoubleTap,
    required this.onLeftClick,
    required this.onMiddleClick,
    required this.onRightClick,
    required this.isDragLocked,
    required this.onToggleDragLock,
    this.scrollMode = false,
    this.fastTapClick = false,
    this.hapticFeedback = true,
    this.showCursorHint = true,
  });

  @override
  State<IntegratedTrackpad> createState() => _IntegratedTrackpadState();
}

class _IntegratedTrackpadState extends State<IntegratedTrackpad> {
  final Map<int, Offset> _activePointers = <int, Offset>{};
  bool _isTouching = false;
  bool _movedSignificantly = false;
  bool _inMultiTouchGesture = false;
  double _totalPointerTravel = 0.0;
  int _maxPointersInGesture = 0;
  Timer? _pendingSingleTapTimer;
  Offset? _lastSingleTapPosition;

  @override
  void dispose() {
    _pendingSingleTapTimer?.cancel();
    super.dispose();
  }

  void _hapticClick() {
    if (widget.hapticFeedback) HapticFeedback.lightImpact();
  }

  void _flushPendingSingleTap() {
    if (_pendingSingleTapTimer != null) {
      _pendingSingleTapTimer!.cancel();
      _pendingSingleTapTimer = null;
      _lastSingleTapPosition = null;
      widget.onTap();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Container(
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: _isTouching
                ? p.primary.withValues(alpha: 0.45)
                : (widget.isDragLocked
                    ? p.primary.withValues(alpha: 0.5)
                    : p.borderStrong),
            width: 1,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Column(
            children: [
              // Touch Surface
              Expanded(
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (event) {
                    final wasIdle = _activePointers.isEmpty;
                    _activePointers[event.pointer] = event.localPosition;
                    if (_activePointers.length > _maxPointersInGesture) {
                      _maxPointersInGesture = _activePointers.length;
                    }
                    if (_activePointers.length >= 2) {
                      _inMultiTouchGesture = true;
                    }
                    if (wasIdle) {
                      _movedSignificantly = false;
                      _inMultiTouchGesture = false;
                      _totalPointerTravel = 0.0;
                      widget.onPointerStart?.call();
                    }
                    setState(() => _isTouching = true);
                  },
                  onPointerMove: (event) {
                    final prev = _activePointers[event.pointer];
                    _activePointers[event.pointer] = event.localPosition;
                    if (prev == null) return;
                    final delta = event.localPosition - prev;
                    _totalPointerTravel += delta.distance;
                    if (delta.distance > 1.5 || _totalPointerTravel > 6.0) {
                      _movedSignificantly = true;
                      _flushPendingSingleTap();
                    }

                    if (_activePointers.length >= 2) {
                      // Use only the primary active pointer so 2-finger scroll runs at 1x speed.
                      if (event.pointer == _activePointers.keys.first && delta.dy.abs() > 0.25) {
                        widget.onTwoFingerScroll(delta.dy);
                      }
                    } else if (_inMultiTouchGesture) {
                      // M32: keep the gesture classified as multi-touch until all fingers lift.
                      return;
                    } else if (widget.scrollMode) {
                      if (delta.dy.abs() > 0.25) {
                        widget.onTwoFingerScroll(delta.dy);
                      }
                    } else if (_activePointers.length == 1) {
                      widget.onPanUpdate(delta.dx, delta.dy);
                    }
                  },
                  onPointerUp: (event) {
                    _activePointers.remove(event.pointer);
                    if (_activePointers.isEmpty) {
                      if (!_movedSignificantly) {
                        if (_maxPointersInGesture >= 2) {
                          _pendingSingleTapTimer?.cancel();
                          _pendingSingleTapTimer = null;
                          _lastSingleTapPosition = null;
                          _hapticClick();
                          widget.onTwoFingerTap();
                        } else if (widget.fastTapClick) {
                          // M49: optional instant single-tap with zero double-tap delay.
                          _pendingSingleTapTimer?.cancel();
                          _pendingSingleTapTimer = null;
                          _lastSingleTapPosition = null;
                          _hapticClick();
                          widget.onTap();
                        } else if (_pendingSingleTapTimer != null &&
                            _lastSingleTapPosition != null &&
                            (event.localPosition - _lastSingleTapPosition!).distance <= 28.0) {
                          _pendingSingleTapTimer!.cancel();
                          _pendingSingleTapTimer = null;
                          _lastSingleTapPosition = null;
                          _hapticClick();
                          widget.onDoubleTap();
                        } else {
                          _flushPendingSingleTap();
                          _lastSingleTapPosition = event.localPosition;
                          _pendingSingleTapTimer = Timer(
                            const Duration(milliseconds: 210),
                            () {
                              _pendingSingleTapTimer = null;
                              _lastSingleTapPosition = null;
                              if (mounted) widget.onTap();
                            },
                          );
                        }
                      }
                      _maxPointersInGesture = 0;
                      _movedSignificantly = false;
                      _inMultiTouchGesture = false;
                      _totalPointerTravel = 0.0;
                      widget.onPointerEnd?.call();
                      setState(() => _isTouching = false);
                    }
                  },
                  onPointerCancel: (event) {
                    _activePointers.remove(event.pointer);
                    if (_activePointers.isEmpty) {
                      _maxPointersInGesture = 0;
                      _movedSignificantly = false;
                      _inMultiTouchGesture = false;
                      _totalPointerTravel = 0.0;
                      widget.onPointerEnd?.call();
                      setState(() => _isTouching = false);
                    }
                  },
                  child: Stack(
                      children: [
                        // Subtle painted grid pattern
                        Positioned.fill(
                          child: CustomPaint(
                            painter: _DotGridPainter(
                              color: p.textPrimary.withValues(alpha: 0.06),
                            ),
                          ),
                        ),
                        // Interactive right-edge scroll strip
                        Positioned(
                          right: 0,
                          top: 16,
                          bottom: 16,
                          width: 28,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onVerticalDragUpdate: (d) =>
                                widget.onTwoFingerScroll(d.delta.dy),
                            child: Center(
                              child: Container(
                                width: 4,
                                margin: const EdgeInsets.symmetric(vertical: 8),
                                decoration: BoxDecoration(
                                  color: widget.scrollMode
                                      ? p.primary.withValues(alpha: 0.55)
                                      : p.borderStrong,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          ),
                        ),
                        // Status hint
                        Center(
                          child: AnimatedOpacity(
                            duration: const Duration(milliseconds: 180),
                            opacity: _isTouching ? 0.35 : 0.75,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  widget.scrollMode
                                      ? Icons.swap_vert_rounded
                                      : Icons.touch_app_outlined,
                                  color: p.textDisabled,
                                  size: 28,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  widget.scrollMode
                                      ? 'Drag vertically to scroll'
                                      : '1-finger Move · 2-finger Scroll / Right-Click',
                                  style: TextStyle(
                                    color: p.textMuted,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                if (widget.isDragLocked) ...[
                                  const SizedBox(height: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: p.primaryTint,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      'DRAG LOCKED',
                                      style: TextStyle(
                                        color: p.primary,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 0.6,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        // Cursor indicator
                        if (widget.showCursorHint)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  final dx =
                                      widget.cursorX * constraints.maxWidth;
                                  final dy =
                                      widget.cursorY * constraints.maxHeight;
                                  return Stack(
                                    children: [
                                      Positioned(
                                        left: (dx - 6).clamp(
                                          0.0,
                                          (constraints.maxWidth - 12)
                                              .clamp(0.0, double.infinity),
                                        ),
                                        top: (dy - 6).clamp(
                                          0.0,
                                          (constraints.maxHeight - 12)
                                              .clamp(0.0, double.infinity),
                                        ),
                                        child: Container(
                                          key: const ValueKey('trackpad_cursor_dot'),
                                          width: 12,
                                          height: 12,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color:
                                                p.primary.withValues(alpha: 0.9),
                                            boxShadow: [
                                              BoxShadow(
                                                color: p.primary
                                                    .withValues(alpha: 0.5),
                                                blurRadius: 8,
                                                spreadRadius: 2,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                          ),
                      ],
                    ),
                ),
              ),

              // Integrated Hardware Click Strip
              Container(
                height: 48,
                decoration: BoxDecoration(
                  color: p.surfaceInset,
                  border: Border(top: BorderSide(color: p.border, width: 1)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      flex: 4,
                      child: _buildHardwareButton(
                        context,
                        label: 'Left',
                        onTap: () {
                          _hapticClick();
                          widget.onLeftClick();
                        },
                      ),
                    ),
                    _buildDivider(p),
                    Expanded(
                      flex: 2,
                      child: _buildHardwareButton(
                        context,
                        label: 'Mid',
                        isIconOnly: true,
                        icon: Icons.unfold_more_rounded,
                        onTap: () {
                          _hapticClick();
                          widget.onMiddleClick();
                        },
                      ),
                    ),
                    _buildDivider(p),
                    Expanded(
                      flex: 4,
                      child: _buildHardwareButton(
                        context,
                        label: 'Right',
                        onTap: () {
                          _hapticClick();
                          widget.onRightClick();
                        },
                      ),
                    ),
                    _buildDivider(p),
                    Expanded(
                      flex: 2,
                      child: _buildHardwareButton(
                        context,
                        label: 'Drag',
                        isActive: widget.isDragLocked,
                        icon: Icons.pan_tool_alt_rounded,
                        isIconOnly: true,
                        onTap: () {
                          _hapticClick();
                          widget.onToggleDragLock();
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDivider(AppPalette p) =>
      Container(width: 1, height: 24, color: p.border);

  Widget _buildHardwareButton(
    BuildContext context, {
    required String label,
    IconData? icon,
    bool isIconOnly = false,
    bool isActive = false,
    required VoidCallback onTap,
  }) {
    final p = context.palette;
    return Tooltip(
      message: label,
      child: Material(
        color: isActive ? p.primaryTint : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Center(
            child: isIconOnly && icon != null
                ? Icon(
                    icon,
                    size: 16,
                    color: isActive ? p.primary : p.textSecondary,
                  )
                : Text(
                    label,
                    style: TextStyle(
                      color: isActive ? p.primary : p.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _DotGridPainter extends CustomPainter {
  final Color color;
  const _DotGridPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    const step = 18.0;
    for (double y = step / 2; y < size.height; y += step) {
      for (double x = step / 2; x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), 1.0, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotGridPainter oldDelegate) =>
      oldDelegate.color != color;
}
