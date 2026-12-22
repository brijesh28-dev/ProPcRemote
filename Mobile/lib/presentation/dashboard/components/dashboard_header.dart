import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../settings/settings_screen.dart';

class DashboardHeader extends StatelessWidget {
  final String pcName;
  final bool isConnected;

  const DashboardHeader({
    super.key,
    required this.pcName,
    this.isConnected = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Pro PC Remote',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                  letterSpacing: -0.4,
                ),
              ),
              if (isConnected)
                Text(
                  'Linked: $pcName',
                  style: TextStyle(fontSize: 11, color: p.textMuted),
                ),
            ],
          ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined, size: 22),
            color: p.textSecondary,
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const SettingsScreen()),
              );
            },
          ),
        ],
      ),
    );
  }
}
