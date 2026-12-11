import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../files_viewmodel.dart';

class TransferCard extends StatelessWidget {
  final MockTransfer transfer;
  final VoidCallback onPauseResume;
  final VoidCallback onCancel;

  const TransferCard({
    super.key,
    required this.transfer,
    required this.onPauseResume,
    required this.onCancel,
  });

  String _transferredText() {
    if (transfer.totalBytes > 0) {
      final doneBytes = (transfer.totalBytes * transfer.progress).round();
      if (doneBytes >= 1024 * 1024) {
        return '${(doneBytes / (1024 * 1024)).toStringAsFixed(1)} MB of ${transfer.totalSize}';
      }
      if (doneBytes >= 1024) {
        return '${(doneBytes / 1024).toStringAsFixed(1)} KB of ${transfer.totalSize}';
      }
      return '$doneBytes B of ${transfer.totalSize}';
    }
    return '${(transfer.progress * 100).round()}% · ${transfer.totalSize}';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isTransferring = transfer.state == TransferState.transferring;
    final isPaused = transfer.state == TransferState.paused;
    final isCompleted = transfer.state == TransferState.completed;
    final isFailed = transfer.state == TransferState.failed;
    final isCancelled = transfer.state == TransferState.cancelled;

    final Color accent = isCompleted
        ? p.success
        : (isFailed
            ? p.error
            : (isPaused || isCancelled ? Colors.amberAccent : p.primary));

    final hasPeak = transfer.peakBytesPerSec > 0 ||
        (transfer.peakSpeed.isNotEmpty && transfer.peakSpeed != '0 B/s');

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isTransferring
              ? const Color(0xFFFF3B30).withValues(alpha: 0.4)
              : p.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      transfer.isUpload
                          ? Icons.upload_rounded
                          : Icons.download_rounded,
                      color: accent,
                      size: 18,
                    ),
                  ),
                  if (isTransferring)
                    Positioned(
                      right: -2,
                      top: -2,
                      child: Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFF3B30),
                          shape: BoxShape.circle,
                          border: Border.all(color: p.surface, width: 1.5),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      transfer.fileName,
                      style: TextStyle(
                        color: p.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isCompleted
                          ? 'Completed (${transfer.totalSize}) · ${transfer.speed}'
                          : (isFailed
                              ? (transfer.errorMessage ?? 'Transfer failed')
                              : (isCancelled
                                  ? 'Cancelled'
                                  : (isPaused
                                      ? 'Paused · ${_transferredText()}'
                                      : '${transfer.speed} · ${(transfer.progress * 100).round()}%'))),
                      style: TextStyle(
                        color: isFailed
                            ? p.error
                            : (isTransferring ? p.primary : p.textMuted),
                        fontSize: 12,
                        fontWeight: isTransferring
                            ? FontWeight.w600
                            : FontWeight.normal,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (isTransferring || isPaused) ...[
                IconButton(
                  icon: Icon(
                    isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                    color: p.textPrimary,
                    size: 20,
                  ),
                  onPressed: onPauseResume,
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded, color: p.textMuted, size: 20),
                  onPressed: onCancel,
                ),
              ] else if (isCompleted)
                Icon(Icons.check_circle_rounded, color: p.success, size: 20)
              else if (isFailed)
                Icon(Icons.error_outline_rounded, color: p.error, size: 20),
            ],
          ),
          if (!isCompleted && !isCancelled) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: transfer.progress.clamp(0.0, 1.0),
                backgroundColor: p.borderStrong,
                valueColor: AlwaysStoppedAnimation<Color>(accent),
                minHeight: 4,
              ),
            ),
            const SizedBox(height: 8),
          ] else if (hasPeak)
            const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              if (!isCompleted && !isCancelled)
                Text(
                  _transferredText(),
                  style: TextStyle(color: p.textDisabled, fontSize: 11),
                )
              else
                Text(
                  transfer.isUpload ? 'Upload to PC' : 'Saved to Phone',
                  style: TextStyle(color: p.textDisabled, fontSize: 11),
                ),
              if (hasPeak)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: p.surfaceInset,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: p.border),
                  ),
                  child: Text(
                    'Max ${transfer.peakSpeed}',
                    style: TextStyle(
                      color: p.textSecondary,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
