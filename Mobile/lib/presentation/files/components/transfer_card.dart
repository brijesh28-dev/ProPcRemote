import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../files_viewmodel.dart';

class TransferCard extends StatelessWidget {
  final FileTransferItem transfer;
  final VoidCallback onPauseResume;
  final VoidCallback onCancel;
  final VoidCallback? onAccept;
  final VoidCallback? onDecline;
  final VoidCallback? onRetry;

  const TransferCard({
    super.key,
    required this.transfer,
    required this.onPauseResume,
    required this.onCancel,
    this.onAccept,
    this.onDecline,
    this.onRetry,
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
    final preparing = isTransferring && transfer.isUpload &&
        transfer.progress == 0 && transfer.bytesPerSec == 0;
    final unknown = isTransferring && transfer.isUpload && transfer.totalBytes <= 0;
    final isVerifying = transfer.state == TransferState.verifying;
    final isAwaiting = transfer.state == TransferState.awaitingApproval;
    final isPaused = transfer.state == TransferState.paused;
    final isCompleted = transfer.state == TransferState.completed;
    final isDeclined = transfer.state == TransferState.declined;
    final isFailed = transfer.state == TransferState.failed;
    final isCancelled = transfer.state == TransferState.cancelled;

    final Color accent = isCompleted
        ? p.success
        : (isFailed || isDeclined
            ? p.error
            : (isAwaiting || isPaused || isCancelled
                ? Colors.amberAccent
                : p.primary));

    final hasPeak = transfer.peakBytesPerSec > 0 ||
        (transfer.peakSpeed.isNotEmpty && transfer.peakSpeed != '0 B/s');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      color: isAwaiting ? p.primaryTint : Colors.transparent,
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
                  if (isTransferring || isAwaiting)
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
                      preparing
                          ? 'Preparing file…'
                          : unknown
                              ? 'Sending · ${transfer.speed}'
                              : isCompleted
                          ? 'Completed (${transfer.totalSize}) · ${transfer.speed}'
                          : (transfer.state == TransferState.declined
                              ? 'Declined (${transfer.totalSize})'
                              : (isFailed
                                  ? (transfer.errorMessage ?? 'Transfer failed')
                                  : (isCancelled
                                      ? 'Cancelled'
                                      : (isAwaiting
                                          ? 'Incoming PC push (${transfer.totalSize})'
                                          : (isPaused
                                              ? 'Paused · ${_transferredText()}'
                                              : '${transfer.speed} · ${(transfer.progress * 100).round()}%'))))),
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
              if (isAwaiting) ...[
                TextButton(
                  onPressed: onDecline,
                  child: Text('Decline', style: TextStyle(color: p.error, fontSize: 12)),
                ),
                FilledButton(
                  onPressed: onAccept,
                  style: FilledButton.styleFrom(
                    backgroundColor: p.primary,
                    foregroundColor: p.onPrimary,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    minimumSize: const Size(0, 32),
                  ),
                  child: const Text('Accept', style: TextStyle(fontSize: 12)),
                ),
              ] else if (isVerifying) ...[
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: p.primary,
                    ),
                  ),
                ),
              ] else if (isTransferring || isPaused) ...[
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
              ] else if (isCompleted) ...[
                if (!transfer.checksumVerified && onRetry != null)
                  IconButton(
                    icon: Icon(Icons.refresh_rounded, color: p.primary, size: 18),
                    tooltip: 'Retry to verify checksum',
                    onPressed: onRetry,
                  ),
                Icon(
                  transfer.checksumVerified
                      ? Icons.check_circle_rounded
                      : Icons.verified_user_outlined,
                  color: transfer.checksumVerified ? p.success : Colors.amberAccent,
                  size: 20,
                ),
              ] else if (isDeclined)
                Icon(Icons.block_rounded, color: p.error, size: 20)
              else if (isFailed || isCancelled) ...[
                if (onRetry != null)
                  IconButton(
                    icon: Icon(Icons.refresh_rounded, color: p.primary, size: 20),
                    tooltip: 'Retry transfer',
                    onPressed: onRetry,
                  ),
                if (isFailed)
                  Icon(Icons.error_outline_rounded, color: p.error, size: 20),
              ],
            ],
          ),
          if (!isCompleted && !isCancelled && !isAwaiting) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: preparing || unknown || isVerifying ? null : transfer.progress.clamp(0.0, 1.0),
                backgroundColor: p.borderStrong,
                valueColor: AlwaysStoppedAnimation<Color>(accent),
                minHeight: 4,
              ),
            ),
            const SizedBox(height: 8),
          ] else if (hasPeak || transfer.checksumVerified)
            const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  preparing || unknown
                      ? (transfer.totalBytes > 0 ? transfer.totalSize : 'Reading from Android')
                      : !isCompleted && !isCancelled && !isAwaiting
                      ? _transferredText()
                      : (transfer.isUpload
                          ? 'Upload to PC'
                          : (transfer.savedDisplayPath != null
                              ? 'Saved to ${transfer.savedDisplayPath}'
                              : 'Saved to Phone')),
                  style: TextStyle(color: p.textDisabled, fontSize: 11),
                ),
              ),
              if (transfer.checksumVerified) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  margin: const EdgeInsets.only(right: 6),
                  decoration: BoxDecoration(
                    color: p.success.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.verified_user_outlined, size: 11, color: p.success),
                      const SizedBox(width: 4),
                      Text(
                        'SHA-256',
                        style: TextStyle(
                          color: p.success,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ] else if (isCompleted) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  margin: const EdgeInsets.only(right: 6),
                  decoration: BoxDecoration(
                    color: Colors.amberAccent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: const [
                      Icon(Icons.warning_amber_rounded, size: 11, color: Colors.amberAccent),
                      SizedBox(width: 4),
                      Text(
                        'Unverified',
                        style: TextStyle(
                          color: Colors.amberAccent,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (hasPeak)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: p.surfaceInset,
                    borderRadius: BorderRadius.circular(6),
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
