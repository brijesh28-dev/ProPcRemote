import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';

/// Threshold above which large uploads ask for explicit user confirmation (10 MB).
const int largeUploadThresholdBytes = 10 * 1024 * 1024;

/// Prompts the user to approve uploading one or more files larger than 10 MB.
Future<bool> showLargeUploadApprovalDialog(
  BuildContext context, {
  required int fileCount,
  required int totalBytes,
  String? fileName,
}) async {
  final p = context.palette;
  final mb = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
  final label = (fileCount == 1 && fileName != null && fileName.isNotEmpty)
      ? '"$fileName" ($mb MB)'
      : '$fileCount file(s) totaling $mb MB';

  final proceed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: p.surface,
      title: Text(
        'Upload Large File(s)?',
        style: TextStyle(color: p.textPrimary, fontSize: 16),
      ),
      content: Text(
        '$label will upload with SHA-256 verification.',
        style: TextStyle(color: p.textSecondary, fontSize: 13),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text('Cancel', style: TextStyle(color: p.textMuted)),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: p.primary,
            foregroundColor: p.onPrimary,
          ),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Upload'),
        ),
      ],
    ),
  );
  return proceed == true;
}
