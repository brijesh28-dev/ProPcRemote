import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../files/files_viewmodel.dart';
import '../../main_screen.dart';
import '../dashboard_viewmodel.dart';

class StorageCard extends ConsumerWidget {
  final List<DriveState> drives;

  const StorageCard({super.key, required this.drives});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (drives.isEmpty) return const SizedBox.shrink();
    final p = context.palette;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'STORAGE',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.8,
              color: p.textMuted,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.border, width: 1),
            ),
            child: Column(
              children: [
                for (int i = 0; i < drives.length; i++) ...[
                  if (i > 0) const SizedBox(height: 12),
                  _buildDriveUsage(context, ref, drives[i]),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDriveUsage(BuildContext context, WidgetRef ref, DriveState drive) {
    final p = context.palette;
    final totalStr = drive.totalGb >= 1000
        ? '${(drive.totalGb / 1000).toStringAsFixed(1)} TB'
        : '${drive.totalGb.toStringAsFixed(0)} GB';
    final pct = drive.usedPercent.clamp(0.0, 1.0);

    return InkWell(
      onTap: () {
        ref.read(filesViewModelProvider.notifier).openDrive(drive.letter);
        ref.read(mainTabProvider.notifier).setTab(3);
      },
      borderRadius: BorderRadius.circular(6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(Icons.storage_outlined, size: 15, color: p.textSecondary),
                  const SizedBox(width: 6),
                  Text(
                    drive.letter.endsWith(':') ? drive.letter : '${drive.letter}:',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                ],
              ),
              Text(
                '${drive.freeGb.toStringAsFixed(0)} GB free · $totalStr',
                style: TextStyle(
                  fontSize: 12,
                  color: p.textMuted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: pct,
              backgroundColor: p.surfaceInset,
              color: pct >= 0.9 ? p.error : p.primary,
              minHeight: 5,
            ),
          ),
        ],
      ),
    );
  }
}
