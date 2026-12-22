import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../touchpad_viewmodel.dart';

class QuickShortcutStrip extends StatelessWidget {
  final List<QuickShortcut> shortcuts;
  final Function(QuickShortcut) onTap;

  const QuickShortcutStrip({
    super.key,
    required this.shortcuts,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SizedBox(
      height: 38,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 16.0),
        scrollDirection: Axis.horizontal,
        itemCount: shortcuts.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final shortcut = shortcuts[index];
          return Material(
            color: p.surface,
            shape: RoundedRectangleBorder(
              side: BorderSide(color: p.border, width: 1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => onTap(shortcut),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(shortcut.icon, color: p.textSecondary, size: 14),
                    const SizedBox(width: 6),
                    Text(
                      shortcut.label,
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
          );
        },
      ),
    );
  }
}
