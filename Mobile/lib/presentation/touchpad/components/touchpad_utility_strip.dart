import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';

class TouchpadUtilityStrip extends StatelessWidget {
  final bool isDragLocked;
  final VoidCallback onToggleDragLock;
  final bool scrollMode;
  final VoidCallback onToggleScrollMode;
  final double sensitivity;
  final ValueChanged<double> onSensitivityChanged;

  const TouchpadUtilityStrip({
    super.key,
    required this.isDragLocked,
    required this.onToggleDragLock,
    required this.scrollMode,
    required this.onToggleScrollMode,
    required this.sensitivity,
    required this.onSensitivityChanged,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
      child: Row(
        children: [
          _buildChip(
            context,
            icon: Icons.pan_tool_alt_outlined,
            label: isDragLocked ? 'Drag: Locked' : 'Drag Lock',
            isActive: isDragLocked,
            onTap: onToggleDragLock,
          ),
          const SizedBox(width: 8),
          _buildChip(
            context,
            icon: Icons.swap_vert_rounded,
            label: scrollMode ? 'Scroll: ON' : 'Scroll',
            isActive: scrollMode,
            onTap: onToggleScrollMode,
          ),
          const Spacer(),
          GestureDetector(
            onTap: () {
              var sheetSensitivity = sensitivity.clamp(0.0, 1.0);
              showModalBottomSheet(
                context: context,
                backgroundColor: p.surface,
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                ),
                builder: (_) => StatefulBuilder(
                  builder: (ctx, setSheetState) => Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Pointer Sensitivity',
                          style: TextStyle(
                            color: p.textPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Text(
                              'Slow',
                              style: TextStyle(
                                color: p.textMuted,
                                fontSize: 12,
                              ),
                            ),
                            Expanded(
                              child: Slider(
                                value: sheetSensitivity,
                                min: 0.0,
                                max: 1.0,
                                divisions: 10,
                                activeColor: p.primary,
                                inactiveColor: p.borderStrong,
                                onChanged: (val) {
                                  sheetSensitivity = val;
                                  onSensitivityChanged(val);
                                  setSheetState(() {});
                                },
                              ),
                            ),
                            Text(
                              'Fast (${(1.0 + sheetSensitivity * 3.0).toStringAsFixed(1)}x)',
                              style: TextStyle(
                                color: p.textMuted,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: p.border),
              ),
              child: Row(
                children: [
                  Icon(Icons.speed_rounded, color: p.textSecondary, size: 14),
                  const SizedBox(width: 4),
                  Text(
                    '${(1.0 + sensitivity * 3.0).toStringAsFixed(1)}x',
                    style: TextStyle(
                      color: p.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChip(
    BuildContext context, {
    required IconData icon,
    required String label,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    final p = context.palette;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: isActive ? p.primaryTint : p.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isActive ? p.primary : p.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: isActive ? p.primary : p.textSecondary, size: 14),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: isActive ? p.primary : p.textSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
