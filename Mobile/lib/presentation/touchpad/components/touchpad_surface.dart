import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';

class TouchpadSurface extends StatefulWidget {
  final double cursorX;
  final double cursorY;
  final Function(double, double) onPanUpdate;
  final VoidCallback onTap;
  final VoidCallback onTwoFingerTap;
  final VoidCallback onDoubleTap;

  const TouchpadSurface({
    super.key,
    required this.cursorX,
    required this.cursorY,
    required this.onPanUpdate,
    required this.onTap,
    required this.onTwoFingerTap,
    required this.onDoubleTap,
  });

  @override
  State<TouchpadSurface> createState() => _TouchpadSurfaceState();
}

class _TouchpadSurfaceState extends State<TouchpadSurface> {
  int _pointerCount = 0;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16.0),
        child: Listener(
          onPointerDown: (_) => setState(() => _pointerCount++),
          onPointerUp: (_) =>
              setState(() => _pointerCount = (_pointerCount - 1).clamp(0, 10)),
          onPointerCancel: (_) =>
              setState(() => _pointerCount = (_pointerCount - 1).clamp(0, 10)),
          child: GestureDetector(
            onPanUpdate: (details) {
              if (_pointerCount == 1) {
                widget.onPanUpdate(details.delta.dx, details.delta.dy);
              }
            },
            onTap: () {
              if (_pointerCount >= 2) {
                widget.onTwoFingerTap();
              } else {
                widget.onTap();
              }
            },
            onDoubleTap: widget.onDoubleTap,
            child: Container(
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: p.border, width: 1),
              ),
              child: Stack(
                children: [
                  Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.touch_app,
                          color: p.textDisabled.withValues(alpha: 0.4),
                          size: 48,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Move · Tap · Scroll',
                          style: TextStyle(color: p.textDisabled, fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final dx = widget.cursorX * constraints.maxWidth;
                          final dy = widget.cursorY * constraints.maxHeight;
                          return Stack(
                            children: [
                              Positioned(
                                left: dx - 8,
                                top: dy - 8,
                                child: Container(
                                  width: 16,
                                  height: 16,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: p.primary.withValues(alpha: 0.85),
                                    boxShadow: [
                                      BoxShadow(
                                        color: p.primary.withValues(alpha: 0.4),
                                        blurRadius: 10,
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
        ),
      ),
    );
  }
}
