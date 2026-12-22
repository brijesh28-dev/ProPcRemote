import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';

class DisplaySoundCard extends StatelessWidget {
  final double volume;
  final bool isMuted;
  final double brightness;
  final bool brightnessSupported;
  final bool isConnected;
  final ValueChanged<double>? onVolumeChangeStart;
  final ValueChanged<double> onVolumeChanged;
  final ValueChanged<double>? onVolumeChangeEnd;
  final VoidCallback? onMuteToggle;
  final ValueChanged<double>? onBrightnessChangeStart;
  final ValueChanged<double> onBrightnessChanged;
  final ValueChanged<double>? onBrightnessChangeEnd;

  const DisplaySoundCard({
    super.key,
    required this.volume,
    this.isMuted = false,
    required this.brightness,
    this.brightnessSupported = true,
    this.isConnected = false,
    this.onVolumeChangeStart,
    required this.onVolumeChanged,
    this.onVolumeChangeEnd,
    this.onMuteToggle,
    this.onBrightnessChangeStart,
    required this.onBrightnessChanged,
    this.onBrightnessChangeEnd,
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
            'OUTPUT',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.8,
              color: p.textMuted,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                _buildSliderRow(
                  context,
                  icon: (isMuted || volume == 0) ? Icons.volume_off : Icons.volume_up,
                  value: volume,
                  onIconTap: isConnected ? onMuteToggle : null,
                  onChangeStart: isConnected ? onVolumeChangeStart : null,
                  onChanged: isConnected ? onVolumeChanged : null,
                  onChangeEnd: isConnected ? onVolumeChangeEnd : null,
                ),
                Divider(height: 8, color: p.border),
                _buildSliderRow(
                  context,
                  icon: Icons.brightness_6_outlined,
                  value: brightnessSupported ? brightness : 0.0,
                  valueLabel: (isConnected && !brightnessSupported) ? 'N/A' : null,
                  onChangeStart: (isConnected && brightnessSupported) ? onBrightnessChangeStart : null,
                  onChanged: (isConnected && brightnessSupported) ? onBrightnessChanged : null,
                  onChangeEnd: (isConnected && brightnessSupported) ? onBrightnessChangeEnd : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSliderRow(
    BuildContext context, {
    required IconData icon,
    required double value,
    String? valueLabel,
    VoidCallback? onIconTap,
    ValueChanged<double>? onChangeStart,
    required ValueChanged<double>? onChanged,
    ValueChanged<double>? onChangeEnd,
  }) {
    final p = context.palette;
    final active = onChanged != null;
    return Row(
      children: [
        IconButton(
          onPressed: onIconTap,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          icon: Icon(
            icon,
            color: active ? p.textSecondary : p.textDisabled,
            size: 18,
          ),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: SliderTheme(
            data: SliderThemeData(
              activeTrackColor: active ? p.primary : p.textDisabled,
              inactiveTrackColor: p.surfaceInset,
              disabledActiveTrackColor: p.textDisabled,
              disabledInactiveTrackColor: p.surfaceInset,
              thumbColor: active ? p.textPrimary : p.textMuted,
              disabledThumbColor: p.textDisabled,
              overlayColor: p.overlay,
              trackHeight: 3.5,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.0),
            ),
            child: Slider(
              value: value.clamp(0.0, 1.0),
              onChangeStart: onChangeStart,
              onChanged: onChanged,
              onChangeEnd: onChangeEnd,
            ),
          ),
        ),
        SizedBox(
          width: 38,
          child: Text(
            valueLabel ?? '${(value * 100).round()}%',
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: active ? p.textSecondary : p.textDisabled,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
