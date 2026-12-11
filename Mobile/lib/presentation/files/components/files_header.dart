import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../files_viewmodel.dart';

class FilesHeader extends StatelessWidget {
  final FilesTab currentTab;
  final Function(FilesTab) onTabChanged;
  final String searchQuery;
  final ValueChanged<String> onSearchChanged;
  final bool isMultiSelect;
  final int selectedCount;
  final int activeTransferCount;
  final bool hasActiveTransfers;
  final String liveSpeedLabel;
  final VoidCallback onCancelMultiSelect;
  final VoidCallback onSelectAll;
  final VoidCallback? onDownloadSelected;
  final VoidCallback onDeleteSelected;
  final VoidCallback onRefresh;
  final VoidCallback? onCreateFolder;
  final VoidCallback? onUploadFile;
  final bool isConnected;
  final String connectedHost;

  const FilesHeader({
    super.key,
    required this.currentTab,
    required this.onTabChanged,
    required this.searchQuery,
    required this.onSearchChanged,
    required this.isMultiSelect,
    this.selectedCount = 0,
    this.activeTransferCount = 0,
    this.hasActiveTransfers = false,
    this.liveSpeedLabel = '',
    required this.onCancelMultiSelect,
    required this.onSelectAll,
    this.onDownloadSelected,
    required this.onDeleteSelected,
    required this.onRefresh,
    this.onCreateFolder,
    this.onUploadFile,
    required this.isConnected,
    this.connectedHost = 'Windows PC',
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    if (isMultiSelect) {
      return Container(
        height: 60,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: p.primaryTint,
          border: Border(
            bottom: BorderSide(color: p.primary.withValues(alpha: 0.35)),
          ),
        ),
        child: Row(
          children: [
            IconButton(
              icon: Icon(Icons.close_rounded, color: p.textPrimary),
              onPressed: onCancelMultiSelect,
            ),
            const SizedBox(width: 8),
            Text(
              '$selectedCount Selected',
              style: TextStyle(
                color: p.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Spacer(),
            IconButton(
              icon: Icon(Icons.select_all_rounded, color: p.textPrimary),
              tooltip: 'Select All',
              onPressed: onSelectAll,
            ),
            if (currentTab == FilesTab.pc && onDownloadSelected != null)
              IconButton(
                icon: Icon(Icons.download_rounded, color: p.primary),
                tooltip: 'Download Selected',
                onPressed: selectedCount > 0 ? onDownloadSelected : null,
              ),
            IconButton(
              icon: Icon(Icons.delete_outline_rounded, color: p.error),
              tooltip: 'Delete Selected',
              onPressed: selectedCount > 0 ? onDeleteSelected : null,
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Files & Drives',
                      style: TextStyle(
                        color: p.textPrimary,
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isConnected ? connectedHost : 'Disconnected',
                      style: TextStyle(
                        color: isConnected ? p.success : p.textMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              if (currentTab == FilesTab.pc && isConnected && onCreateFolder != null)
                IconButton(
                  icon: Icon(
                    Icons.create_new_folder_outlined,
                    color: p.textSecondary,
                    size: 20,
                  ),
                  tooltip: 'New Folder',
                  onPressed: onCreateFolder,
                ),
              if (currentTab == FilesTab.pc && isConnected && onUploadFile != null)
                IconButton(
                  icon: Icon(Icons.upload_file_rounded, color: p.primary, size: 20),
                  tooltip: 'Upload File to PC',
                  onPressed: onUploadFile,
                ),
              IconButton(
                icon: Icon(Icons.refresh_rounded, color: p.textSecondary, size: 20),
                tooltip: 'Refresh',
                onPressed: onRefresh,
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Search Bar + Tab Switcher
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.border),
            ),
            child: Row(
              children: [
                Icon(Icons.search_rounded, color: p.textMuted, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    onChanged: onSearchChanged,
                    style: TextStyle(color: p.textPrimary, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: 'Filter current view...',
                      hintStyle: TextStyle(color: p.textDisabled, fontSize: 13),
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
                if (searchQuery.isNotEmpty)
                  GestureDetector(
                    onTap: () => onSearchChanged(''),
                    child: Icon(Icons.close_rounded, color: p.textMuted, size: 16),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Container(
            height: 36,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.border),
            ),
            child: Row(
              children: [
                _buildTab(context, FilesTab.pc, 'PC Drives'),
                _buildTab(context, FilesTab.phone, 'Phone Saved'),
                _buildTransfersTab(context),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTransfersTab(BuildContext context) {
    final p = context.palette;
    final isSelected = currentTab == FilesTab.transfers;
    final baseLabel = activeTransferCount > 0
        ? 'Transfers ($activeTransferCount)'
        : 'Transfers';
    final label = hasActiveTransfers &&
            liveSpeedLabel.isNotEmpty &&
            liveSpeedLabel != '0 B/s'
        ? '$baseLabel · $liveSpeedLabel'
        : baseLabel;

    return Expanded(
      child: GestureDetector(
        onTap: () => onTabChanged(FilesTab.transfers),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          decoration: BoxDecoration(
            color: isSelected ? p.surfaceInset : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hasActiveTransfers) ...[
                Container(
                  key: const ValueKey('transfers_tab_live_dot'),
                  width: 7,
                  height: 7,
                  decoration: const BoxDecoration(
                    color: Color(0xFFFF3B30),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isSelected ? p.primary : p.textMuted,
                    fontSize: 12,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTab(BuildContext context, FilesTab tab, String label) {
    final p = context.palette;
    final isSelected = currentTab == tab;
    return Expanded(
      child: GestureDetector(
        onTap: () => onTabChanged(tab),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          decoration: BoxDecoration(
            color: isSelected ? p.surfaceInset : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              color: isSelected ? p.primary : p.textMuted,
              fontSize: 12,
              fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
