import 'package:flutter/material.dart';
import '../../../core/models/protocol_models.dart';
import '../../../core/theme/app_colors.dart';

class DisplaySection extends StatelessWidget {
  final double brightness;
  final String selectedDisplay;
  final List<DisplayInfo> availableDisplays;
  final ValueChanged<double> onBrightnessChanged;
  final ValueChanged<double> onBrightnessChangeEnd;
  final ValueChanged<String> onDisplayChanged;
  final VoidCallback? onRefreshDisplays;
  final VoidCallback onTurnOffDisplay;

  const DisplaySection({
    super.key,
    required this.brightness,
    required this.selectedDisplay,
    required this.availableDisplays,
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
          border: Border.all(color: p.border, width: 1),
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
                  '${(brightness * 100).round()}%',
                  style: TextStyle(
                    color: p.primary,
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
                thumbColor: p.textPrimary,
                trackHeight: 4,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              ),
              child: Slider(
                value: brightness.clamp(0.0, 1.0),
                onChanged: onBrightnessChanged,
                onChangeEnd: onBrightnessChangeEnd,
              ),
            ),
            const SizedBox(height: 14),
            Divider(color: p.border, height: 1),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: p.surfaceInset,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: p.border),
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
