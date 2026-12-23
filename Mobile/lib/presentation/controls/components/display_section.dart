import 'package:flutter/material.dart';
import '../../../core/models/protocol_models.dart';
import '../../../core/theme/app_colors.dart';

class DisplaySection extends StatelessWidget {
  final double brightness;
  final bool brightnessSupported;
  final bool isConnected;
  final String selectedDisplay;
  final List<DisplayInfo> availableDisplays;
  final String? displaysError;
  final ValueChanged<double>? onBrightnessChangeStart;
  final ValueChanged<double> onBrightnessChanged;
  final ValueChanged<double> onBrightnessChangeEnd;
  final ValueChanged<String> onDisplayChanged;
  final VoidCallback? onRefreshDisplays;
  final VoidCallback onTurnOffDisplay;

  const DisplaySection({
    super.key,
    required this.brightness,
    this.brightnessSupported = true,
    this.isConnected = true,
    required this.selectedDisplay,
    required this.availableDisplays,
    this.displaysError,
    this.onBrightnessChangeStart,
    required this.onBrightnessChanged,
    required this.onBrightnessChangeEnd,
    required this.onDisplayChanged,
    this.onRefreshDisplays,
    required this.onTurnOffDisplay,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.brightness_6_rounded,
                      color: Colors.amberAccent,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'Display Brightness',
                      style: TextStyle(
                        color: p.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
                Text(
                  !isConnected
                      ? 'Offline'
                      : (brightnessSupported ? '${(brightness * 100).round()}%' : 'N/A'),
                  style: TextStyle(
                    color: (isConnected && brightnessSupported) ? p.primary : p.textMuted,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: Colors.amberAccent,
                inactiveTrackColor: p.borderStrong,
                disabledActiveTrackColor: p.textDisabled,
                disabledInactiveTrackColor: p.surfaceInset,
                thumbColor: p.textPrimary,
                disabledThumbColor: p.textDisabled,
                trackHeight: 4,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              ),
              child: Slider(
                value: brightnessSupported ? brightness.clamp(0.0, 1.0) : 0.0,
                onChangeStart: (isConnected && brightnessSupported) ? onBrightnessChangeStart : null,
                onChanged: (isConnected && brightnessSupported) ? onBrightnessChanged : null,
                onChangeEnd: (isConnected && brightnessSupported) ? onBrightnessChangeEnd : null,
              ),
            ),
            if (isConnected && !brightnessSupported)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Monitor does not expose WMI or DDC/CI brightness control.',
                  style: TextStyle(color: p.textMuted, fontSize: 11),
                ),
              ),
            const SizedBox(height: 14),
            Divider(color: p.border, height: 1),
            if (displaysError != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(Icons.error_outline_rounded, size: 14, color: p.error),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      displaysError!,
                      style: TextStyle(color: p.error, fontSize: 11),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            Text(
              'Screenshot Display',
              style: TextStyle(color: p.textMuted, fontSize: 11, fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: p.surfaceInset,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              isExpanded: true,
                              value: availableDisplays.any((d) => d.id == selectedDisplay)
                                  ? selectedDisplay
                                  : (availableDisplays.isNotEmpty
                                      ? availableDisplays.first.id
                                      : null),
                              dropdownColor: p.surface,
                              icon: Icon(
                                Icons.keyboard_arrow_down_rounded,
                                color: p.textSecondary,
                              ),
                              style: TextStyle(color: p.textPrimary, fontSize: 13),
                              items: availableDisplays
                                  .map(
                                    (d) => DropdownMenuItem<String>(
                                      value: d.id,
                                      child: Text(
                                        d.name,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (val) {
                                if (val != null) onDisplayChanged(val);
                              },
                            ),
                          ),
                        ),
                        if (onRefreshDisplays != null)
                          IconButton(
                            icon: Icon(
                              Icons.refresh_rounded,
                              size: 16,
                              color: p.textMuted,
                            ),
                            tooltip: 'Refresh Displays',
                            onPressed: onRefreshDisplays,
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Material(
                  color: p.surfaceInset,
                  shape: RoundedRectangleBorder(
                    side: BorderSide(color: p.border),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: onTurnOffDisplay,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 13,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.monitor_outlined,
                            color: p.textSecondary,
                            size: 18,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Screen Off',
                            style: TextStyle(
                              color: p.textPrimary,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
