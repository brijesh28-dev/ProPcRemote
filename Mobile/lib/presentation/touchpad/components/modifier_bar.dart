import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';

class ModifierBar extends StatelessWidget {
  final bool ctrlPressed;
  final bool altPressed;
  final bool shiftPressed;
  final bool winPressed;
  final VoidCallback onToggleCtrl;
  final VoidCallback onToggleAlt;
  final VoidCallback onToggleShift;
  final VoidCallback onToggleWin;
  final VoidCallback onReset;

  const ModifierBar({
    super.key,
    required this.ctrlPressed,
    required this.altPressed,
    required this.shiftPressed,
    required this.winPressed,
    required this.onToggleCtrl,
    required this.onToggleAlt,
    required this.onToggleShift,
    required this.onToggleWin,
    required this.onReset,
  });

  @override
  Widget build(BuildContext context) {
    final anyActive = ctrlPressed || altPressed || shiftPressed || winPressed;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 6.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              _buildModKey(context, 'Ctrl', ctrlPressed, onToggleCtrl),
              const SizedBox(width: 8),
              _buildModKey(context, 'Alt', altPressed, onToggleAlt),
              const SizedBox(width: 8),
              _buildModKey(context, 'Shift', shiftPressed, onToggleShift),
              const SizedBox(width: 8),
              _buildModKey(context, 'Win', winPressed, onToggleWin),
            ],
          ),
          if (anyActive)
            GestureDetector(
              onTap: onReset,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: context.palette.error.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: context.palette.error.withValues(alpha: 0.4),
                  ),
                ),
                child: Text(
                  'Clear',
                  style: TextStyle(
                    color: context.palette.error,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildModKey(
    BuildContext context,
    String label,
    bool isActive,
    VoidCallback onTap,
  ) {
    final p = context.palette;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isActive ? p.primaryTint : p.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isActive ? p.primary : p.border,
            width: 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isActive ? p.primary : p.textSecondary,
            fontSize: 12,
            fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
