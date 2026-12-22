import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../files_viewmodel.dart';

class FileActionSheet extends StatelessWidget {
  final RemoteFileEntry file;
  final bool isPhoneFile;
  final VoidCallback onOpen;
  final VoidCallback? onDownload;
  final VoidCallback? onUploadToPc;
  final VoidCallback onFavorite;
  final VoidCallback onRename;
  final VoidCallback onDetails;
  final VoidCallback onDelete;

  const FileActionSheet({
    super.key,
    required this.file,
    this.isPhoneFile = false,
    required this.onOpen,
    this.onDownload,
    this.onUploadToPc,
    required this.onFavorite,
    required this.onRename,
    required this.onDetails,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: p.border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: p.borderStrong,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Icon(
                file.type == FileType.folder
                    ? Icons.folder_rounded
                    : Icons.insert_drive_file_outlined,
                color: p.primary,
                size: 24,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      file.name,
                      style: TextStyle(
                        color: p.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      '${file.size} · ${file.modified}',
                      style: TextStyle(color: p.textMuted, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Divider(color: p.border, height: 1),
          const SizedBox(height: 8),

          _buildOption(
            context,
            isPhoneFile
                ? 'Open on Phone'
                : (file.type == FileType.folder ? 'Open Folder' : 'Open on PC'),
            Icons.open_in_new_rounded,
            () {
              Navigator.pop(context);
              onOpen();
            },
          ),
          if (!isPhoneFile && file.type != FileType.folder && onDownload != null)
            _buildOption(
              context,
              'Download to Phone',
              Icons.download_rounded,
              () {
                Navigator.pop(context);
                onDownload!();
              },
            ),
          if (isPhoneFile && onUploadToPc != null)
            _buildOption(
              context,
              'Upload to PC Folder',
              Icons.upload_rounded,
              () {
                Navigator.pop(context);
                onUploadToPc!();
              },
            ),
          if (!isPhoneFile)
            _buildOption(
              context,
              file.isFavorite ? 'Remove from Favorites' : 'Add to Favorites',
              file.isFavorite ? Icons.star_rounded : Icons.star_outline_rounded,
              () {
                Navigator.pop(context);
                onFavorite();
              },
            ),
          if (!isPhoneFile)
            _buildOption(context, 'Rename', Icons.edit_outlined, () {
              Navigator.pop(context);
              onRename();
            }),
          _buildOption(context, 'Details', Icons.info_outline_rounded, () {
            Navigator.pop(context);
            onDetails();
          }),
          Divider(color: p.border, height: 16),
          _buildOption(
            context,
            isPhoneFile ? 'Delete Phone Copy' : 'Delete on PC',
            Icons.delete_outline_rounded,
            () {
              Navigator.pop(context);
              onDelete();
            },
            isDestructive: true,
          ),
        ],
      ),
    );
  }

  Widget _buildOption(
    BuildContext context,
    String title,
    IconData icon,
    VoidCallback onTap, {
    bool isDestructive = false,
  }) {
    final p = context.palette;
    return ListTile(
      leading: Icon(
        icon,
        color: isDestructive ? p.error : p.textSecondary,
        size: 20,
      ),
      title: Text(
        title,
        style: TextStyle(
          color: isDestructive ? p.error : p.textPrimary,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
      ),
      dense: true,
      contentPadding: EdgeInsets.zero,
      onTap: onTap,
    );
  }
}
