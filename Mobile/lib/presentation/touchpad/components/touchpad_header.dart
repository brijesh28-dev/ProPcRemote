import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/theme/app_colors.dart';
import '../touchpad_viewmodel.dart';

class TouchpadHeader extends StatelessWidget {
  final TouchpadMode currentMode;
  final Function(TouchpadMode) onModeChanged;
  final String hostName;
  final bool isConnected;
  final int latencyMs;
  final bool hapticFeedback;

  const TouchpadHeader({
    super.key,
    required this.currentMode,
    required this.onModeChanged,
    required this.hostName,
    required this.isConnected,
    this.latencyMs = 0,
    this.hapticFeedback = true,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final latencyLabel = isConnected
        ? (latencyMs > 0 ? '$latencyMs ms' : 'Connected')
        : 'Offline';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Touchpad & Keys',
                  style: TextStyle(
                    color: p.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isConnected ? p.success : p.textDisabled,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '$hostName · $latencyLabel',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: isConnected ? p.textSecondary : p.textMuted,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Container(
            height: 36,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.border, width: 1),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildSegment(
                  context,
                  TouchpadMode.touchpad,
                  Icons.touch_app_rounded,
                  'Trackpad',
                ),
                _buildSegment(
                  context,
                  TouchpadMode.keyboard,
                  Icons.keyboard_rounded,
                  'Keyboard',
                ),
                _buildSegment(
                  context,
                  TouchpadMode.hybrid,
                  Icons.vertical_split_rounded,
                  'Split',
                ),
                _buildSegment(
                  context,
                  TouchpadMode.present,
                  Icons.slideshow_rounded,
                  'Present',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSegment(
    BuildContext context,
    TouchpadMode mode,
    IconData icon,
    String tooltip,
  ) {
    final p = context.palette;
    final isSelected = currentMode == mode;
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: () {
          if (hapticFeedback) HapticFeedback.selectionClick();
          onModeChanged(mode);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 40,
          height: 28,
          decoration: BoxDecoration(
            color: isSelected ? p.surfaceInset : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          alignment: Alignment.center,
          child: Icon(
            icon,
            size: 16,
            color: isSelected ? p.primary : p.textMuted,
          ),
        ),
      ),
    );
  }
}
