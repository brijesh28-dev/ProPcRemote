import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';

class SettingsCategoryCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final String? value;
  final VoidCallback onTap;

  const SettingsCategoryCard({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: p.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: p.border, width: 1),
        borderRadius: BorderRadius.circular(16),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: p.primaryTint,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: p.primary, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary,
                        letterSpacing: 0.2,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      description,
                      style: TextStyle(fontSize: 12, color: p.textMuted),
                    ),
                    if (value != null && value!.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        value!,
                        style: TextStyle(
                          fontSize: 12,
                          color: p.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right_rounded, color: p.textDisabled, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}
