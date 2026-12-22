import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../files_viewmodel.dart';

class FileListItem extends StatelessWidget {
  final RemoteFileEntry file;
  final bool isSelected;
  final bool isMultiSelect;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onMoreTap;

  const FileListItem({
    super.key,
    required this.file,
    required this.isSelected,
    required this.isMultiSelect,
    required this.onTap,
    required this.onLongPress,
    required this.onMoreTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: isSelected ? p.primaryTint : p.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: isSelected ? p.primary.withValues(alpha: 0.45) : p.border,
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              if (isMultiSelect) ...[
                Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isSelected ? p.primary : Colors.transparent,
                    border: Border.all(
                      color: isSelected ? p.primary : p.textDisabled,
                      width: 1.5,
                    ),
                  ),
                  child: isSelected
                      ? const Icon(Icons.check, color: Colors.white, size: 12)
                      : null,
                ),
                const SizedBox(width: 12),
              ] else ...[
                _buildFileIcon(context, file.type),
                const SizedBox(width: 14),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            file.name,
                            style: TextStyle(
                              color: p.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (file.isFavorite) ...[
                          const SizedBox(width: 6),
                          const Icon(
                            Icons.star_rounded,
                            color: Colors.amberAccent,
                            size: 14,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${file.size} · ${file.modified}',
                      style: TextStyle(color: p.textMuted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              if (!isMultiSelect)
                IconButton(
                  icon: Icon(
                    Icons.more_horiz_rounded,
                    color: p.textMuted,
                    size: 20,
                  ),
                  onPressed: onMoreTap,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFileIcon(BuildContext context, FileType type) {
    final (IconData icon, Color tint) = switch (type) {
      FileType.folder => (Icons.folder_rounded, Colors.amberAccent),
      FileType.image => (Icons.image_outlined, Colors.purpleAccent),
      FileType.video => (Icons.videocam_outlined, Colors.pinkAccent),
      FileType.audio => (Icons.audiotrack_outlined, Colors.tealAccent),
      FileType.document => (Icons.description_outlined, context.palette.primary),
      FileType.archive => (Icons.folder_zip_outlined, Colors.orangeAccent),
      FileType.code => (Icons.code_rounded, Colors.greenAccent),
      FileType.executable => (Icons.apps_rounded, Colors.cyanAccent),
      FileType.unknown => (
        Icons.insert_drive_file_outlined,
        context.palette.textSecondary,
      ),
    };

    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, color: tint, size: 22),
    );
  }
}
