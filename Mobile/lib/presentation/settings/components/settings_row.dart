import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';

class SettingsRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? description;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? iconColor;

  const SettingsRow({
    super.key,
    required this.icon,
    required this.title,
    this.description,
    this.trailing,
    this.onTap,
    this.iconColor,
  });

  factory SettingsRow.toggle({
    Key? key,
    required IconData icon,
    required String title,
    String? description,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SettingsRow(
      key: key,
      icon: icon,
      title: title,
      description: description,
      trailing: Builder(
        builder: (context) {
          final p = context.palette;
          return Switch.adaptive(
            value: value,
            onChanged: onChanged,
            activeThumbColor: p.primary,
          );
        },
      ),
      onTap: () => onChanged(!value),
    );
  }

  factory SettingsRow.navigation({
    Key? key,
    required IconData icon,
    required String title,
    String? description,
    String? value,
    required VoidCallback onTap,
  }) {
    return SettingsRow(
      key: key,
      icon: icon,
      title: title,
      description: description,
      trailing: Builder(
        builder: (context) {
          final p = context.palette;
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (value != null) ...[
                Text(
                  value,
                  style: TextStyle(fontSize: 13, color: p.textSecondary),
                ),
                const SizedBox(width: 6),
              ],
              Icon(Icons.chevron_right_rounded, color: p.textDisabled, size: 20),
            ],
          );
        },
      ),
      onTap: onTap,
    );
  }

  factory SettingsRow.slider({
    Key? key,
    required IconData icon,
    required String title,
    required double value,
    required double min,
    required double max,
    int? divisions,
    required ValueChanged<double> onChanged,
  }) {
    return SettingsRow(
      key: key,
      icon: icon,
      title: title,
      trailing: SizedBox(
        width: 140,
        child: Builder(
          builder: (context) {
            final p = context.palette;
            return Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: divisions,
              activeColor: p.primary,
              inactiveColor: p.borderStrong,
              onChanged: onChanged,
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: p.surface,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 14.0),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: p.surfaceInset,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  icon,
                  color: iconColor ?? p.textSecondary,
                  size: 19,
                ),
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
                        color: p.textPrimary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (description != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        description!,
                        style: TextStyle(fontSize: 12, color: p.textMuted),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 10), trailing!],
            ],
          ),
        ),
      ),
    );
  }
}
