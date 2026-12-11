import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';

class PerformanceCard extends StatelessWidget {
  final double cpuUsage;
  final double ramUsage;
  final double gpuUsage;
  final double batteryLevel;
  final bool hasBattery;
  final bool hasRealData;

  const PerformanceCard({
    super.key,
    required this.cpuUsage,
    required this.ramUsage,
    required this.gpuUsage,
    required this.batteryLevel,
    this.hasBattery = false,
    this.hasRealData = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'SYSTEM LOAD',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.8,
                  color: p.textMuted,
                ),
              ),
              Text(
                hasRealData ? 'Live' : 'Offline',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: hasRealData ? p.success : p.textDisabled,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.border, width: 1),
            ),
            child: hasRealData
                ? Column(
                    children: [
                      _buildMeter(context, 'CPU', cpuUsage, _loadColor(p, cpuUsage)),
                      const SizedBox(height: 10),
                      _buildMeter(context, 'RAM', ramUsage, _loadColor(p, ramUsage)),
                      const SizedBox(height: 10),
                      _buildMeter(context, 'GPU', gpuUsage, _loadColor(p, gpuUsage)),
                      if (hasBattery) ...[
                        const SizedBox(height: 10),
                        _buildMeter(
                          context,
                          'Battery',
                          batteryLevel,
                          batteryLevel < 0.2 ? p.error : p.success,
                        ),
                      ],
                    ],
                  )
                : Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Icon(Icons.monitor_heart_outlined, size: 16, color: p.textDisabled),
                        const SizedBox(width: 8),
                        Text(
                          'Connect to PC to inspect live telemetry',
                          style: TextStyle(fontSize: 12, color: p.textMuted),
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Color _loadColor(AppPalette p, double v) {
    if (v >= 0.85) return p.error;
    if (v >= 0.65) return p.secondary;
    return p.primary;
  }

  Widget _buildMeter(BuildContext context, String label, double value, Color barColor) {
    final p = context.palette;
    final clamped = value.clamp(0.0, 1.0);
    return Row(
      children: [
        SizedBox(
          width: 54,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: p.textSecondary,
            ),
          ),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: clamped,
              minHeight: 5,
              backgroundColor: p.surfaceInset,
              color: barColor,
            ),
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 38,
          child: Text(
            '${(clamped * 100).round()}%',
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: p.textPrimary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
