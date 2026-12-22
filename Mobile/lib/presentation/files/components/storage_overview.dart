import 'package:flutter/material.dart';
import '../../../core/models/protocol_models.dart';
import '../../../core/theme/app_colors.dart';
import '../files_viewmodel.dart';

class StorageOverview extends StatelessWidget {
  final List<DriveVolume> drives;
  final List<PcQuickFolder> quickFolders;
  final List<RemoteFileEntry> recentFiles;
  final bool isConnected;
  final Function(String driveLetter) onDriveTap;
  final Function(PcQuickFolder folder) onQuickFolderTap;
  final Function(RemoteFileEntry file) onRecentTap;
  final VoidCallback? onSendFilesToInbox;

  const StorageOverview({
    super.key,
    required this.drives,
    this.quickFolders = const [],
    required this.recentFiles,
    this.isConnected = false,
    required this.onDriveTap,
    required this.onQuickFolderTap,
    required this.onRecentTap,
    this.onSendFilesToInbox,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isConnected && onSendFilesToInbox != null) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Material(
              color: p.primaryTint,
              shape: RoundedRectangleBorder(
                side: BorderSide(color: p.primary.withValues(alpha: 0.35)),
                borderRadius: BorderRadius.circular(14),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: onSendFilesToInbox,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  child: Row(
                    children: [
                      Icon(Icons.upload_file_rounded, color: p.primary, size: 22),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Send Files to PC Inbox',
                              style: TextStyle(
                                color: p.textPrimary,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              'Pick single or multiple phone files · SHA-256 verified',
                              style: TextStyle(color: p.textSecondary, fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, color: p.primary, size: 20),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],

        if (quickFolders.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            child: Text(
              'QUICK ACCESS',
              style: TextStyle(
                color: p.textMuted,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.0,
              ),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 40,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              scrollDirection: Axis.horizontal,
              itemCount: quickFolders.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final folder = quickFolders[index];
                final icon = switch (folder.name.toLowerCase()) {
                  'pc inbox' => Icons.inbox_rounded,
                  'downloads' => Icons.download_rounded,
                  'desktop' => Icons.desktop_windows_rounded,
                  'pictures' => Icons.photo_library_outlined,
                  _ => Icons.folder_special_rounded,
                };
                return Material(
                  color: p.surface,
                  shape: RoundedRectangleBorder(
                    side: BorderSide(color: p.border),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => onQuickFolderTap(folder),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          Icon(icon, size: 16, color: p.primary),
                          const SizedBox(width: 7),
                          Text(
                            folder.name,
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
                );
              },
            ),
          ),
          const SizedBox(height: 20),
        ],

        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0),
          child: Text(
            'PC DRIVES',
            style: TextStyle(
              color: p.textMuted,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.0,
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (drives.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: p.border),
              ),
              child: Text(
                'Connect to PC to inspect mounted drives.',
                style: TextStyle(color: p.textMuted, fontSize: 12),
              ),
            ),
          )
        else
          SizedBox(
            height: 112,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              scrollDirection: Axis.horizontal,
              itemCount: drives.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final drive = drives[index];
                return Material(
                  color: p.surface,
                  shape: RoundedRectangleBorder(
                    side: BorderSide(color: p.border, width: 1),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => onDriveTap(drive.letter),
                    child: Container(
                      width: 196,
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: p.primaryTint,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Icon(
                                  Icons.storage_rounded,
                                  color: p.primary,
                                  size: 16,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      drive.name,
                                      style: TextStyle(
                                        color: p.textPrimary,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Text(
                                      '${drive.letter}:\\ Drive',
                                      style: TextStyle(
                                        color: p.textMuted,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    '${drive.freeCapacity} free',
                                    style: TextStyle(
                                      color: p.textSecondary,
                                      fontSize: 11,
                                    ),
                                  ),
                                  Text(
                                    drive.totalCapacity,
                                    style: TextStyle(
                                      color: p.textDisabled,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(2),
                                child: LinearProgressIndicator(
                                  value: drive.usagePercent.clamp(0.0, 1.0),
                                  backgroundColor: p.borderStrong,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    drive.usagePercent > 0.85
                                        ? p.error
                                        : p.primary,
                                  ),
                                  minHeight: 4,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),

        if (recentFiles.isNotEmpty) ...[
          const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            child: Text(
              'RECENTLY OPENED',
              style: TextStyle(
                color: p.textMuted,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.0,
              ),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 40,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              scrollDirection: Axis.horizontal,
              itemCount: recentFiles.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final file = recentFiles[index];
                return Material(
                  color: p.surface,
                  shape: RoundedRectangleBorder(
                    side: BorderSide(color: p.border),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => onRecentTap(file),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          Icon(
                            file.type == FileType.folder
                                ? Icons.folder_rounded
                                : Icons.insert_drive_file_rounded,
                            size: 16,
                            color: p.textSecondary,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            file.name,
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
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}
