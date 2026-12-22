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
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 14.0),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: p.surfaceInset,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: p.textPrimary, size: 20),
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
                        letterSpacing: 0.1,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      description,
                      style: TextStyle(fontSize: 12, color: p.textMuted),
                    ),
                    if (value != null && value!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        value!,
                        style: TextStyle(
                          fontSize: 12,
                          color: p.textSecondary,
                          fontWeight: FontWeight.w500,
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
