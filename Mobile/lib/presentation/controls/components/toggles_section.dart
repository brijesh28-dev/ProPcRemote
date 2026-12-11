import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';

class TogglesSection extends StatelessWidget {
  final bool nightLight;
  final String powerMode;
  final VoidCallback onToggleBluetooth;
  final VoidCallback onToggleWifi;
  final VoidCallback onToggleNightLight;
  final ValueChanged<String> onPowerModeChanged;

  const TogglesSection({
    super.key,
    required this.nightLight,
    required this.powerMode,
    required this.onToggleBluetooth,
    required this.onToggleWifi,
    required this.onToggleNightLight,
    required this.onPowerModeChanged,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'NETWORK & QUICK TOGGLES',
            style: TextStyle(
              color: p.textMuted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _buildActionChip(
                  context,
                  'Bluetooth Settings',
                  Icons.bluetooth_rounded,
                  p.primary,
                  onToggleBluetooth,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildActionChip(
                  context,
                  'Wi-Fi Settings',
                  Icons.wifi_rounded,
                  p.secondary,
                  onToggleWifi,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _buildToggleTile(
            context,
            'Night Light Filter',
            nightLight ? 'Active on PC' : 'Disabled on PC',
            Icons.nightlight_outlined,
            nightLight,
            onToggleNightLight,
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.border),
            ),
            child: Row(
              children: ['Saver', 'Balanced', 'Performance'].map((mode) {
                final isSelected = powerMode == mode;
                return Expanded(
                  child: GestureDetector(
                    onTap: () => onPowerModeChanged(mode),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: isSelected ? p.primaryTint : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isSelected
                              ? p.primary.withValues(alpha: 0.45)
                              : Colors.transparent,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        mode,
                        style: TextStyle(
                          color: isSelected ? p.primary : p.textSecondary,
                          fontSize: 12,
                          fontWeight:
                              isSelected ? FontWeight.w600 : FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionChip(
    BuildContext context,
    String title,
    IconData icon,
    Color tint,
    VoidCallback onTap,
  ) {
    final p = context.palette;
    return Material(
      color: p.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: p.border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Icon(icon, color: tint, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: p.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildToggleTile(
    BuildContext context,
    String title,
    String subtitle,
    IconData icon,
    bool isActive,
    VoidCallback onTap,
  ) {
    final p = context.palette;
    return Material(
      color: isActive ? p.primaryTint : p.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: isActive ? p.primary.withValues(alpha: 0.45) : p.border,
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Icon(
                icon,
                color: isActive ? p.primary : p.textSecondary,
                size: 20,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: p.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(color: p.textMuted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              Switch.adaptive(
                value: isActive,
                activeThumbColor: p.primary,
                onChanged: (_) => onTap(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
