import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';

class MouseButtonBar extends StatelessWidget {
  final VoidCallback onLeftClick;
  final VoidCallback onMiddleClick;
  final VoidCallback onRightClick;
  final bool isDragLocked;
  final VoidCallback onToggleDragLock;

  const MouseButtonBar({
    super.key,
    required this.onLeftClick,
    required this.onMiddleClick,
    required this.onRightClick,
    required this.isDragLocked,
    required this.onToggleDragLock,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: _buildMouseButton(
              context,
              'Left',
              Icons.mouse,
              onLeftClick,
              false,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: _buildMouseButton(
              context,
              'Mid',
              Icons.swap_vert,
              onMiddleClick,
              false,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: _buildMouseButton(
              context,
              'Right',
              Icons.mouse_outlined,
              onRightClick,
              false,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: _buildMouseButton(
              context,
              'Drag',
              Icons.drag_indicator,
              onToggleDragLock,
              isDragLocked,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMouseButton(
    BuildContext context,
    String label,
    IconData icon,
    VoidCallback onTap,
    bool isActive,
  ) {
    final p = context.palette;
    return Material(
      color: isActive ? p.primaryTint : p.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: isActive ? p.primary.withValues(alpha: 0.5) : p.border,
          width: 1,
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          height: 48,
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                color: isActive ? p.primary : p.textSecondary,
                size: 16,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  color: isActive ? p.primary : p.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
