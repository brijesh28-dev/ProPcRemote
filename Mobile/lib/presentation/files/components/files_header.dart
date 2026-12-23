import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../files_viewmodel.dart';

class FilesHeader extends StatefulWidget {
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
  State<FilesHeader> createState() => _FilesHeaderState();
}

class _FilesHeaderState extends State<FilesHeader> {
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(text: widget.searchQuery);
  }

  @override
  void didUpdateWidget(covariant FilesHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.searchQuery != _searchController.text) {
      _searchController.value = TextEditingValue(
        text: widget.searchQuery,
        selection: TextSelection.collapsed(offset: widget.searchQuery.length),
      );
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    if (widget.isMultiSelect) {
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
              onPressed: widget.onCancelMultiSelect,
            ),
            const SizedBox(width: 8),
            Text(
              '${widget.selectedCount} Selected',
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
              onPressed: widget.onSelectAll,
            ),
            if (widget.currentTab == FilesTab.pc && widget.onDownloadSelected != null)
              IconButton(
                icon: Icon(Icons.download_rounded, color: p.primary),
                tooltip: 'Download Selected',
                onPressed: widget.selectedCount > 0 ? widget.onDownloadSelected : null,
              ),
            IconButton(
              icon: Icon(Icons.delete_outline_rounded, color: p.error),
              tooltip: 'Delete Selected',
              onPressed: widget.selectedCount > 0 ? widget.onDeleteSelected : null,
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
                      widget.isConnected ? widget.connectedHost : 'Disconnected',
                      style: TextStyle(
                        color: widget.isConnected ? p.success : p.textMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.currentTab == FilesTab.pc &&
                  widget.isConnected &&
                  widget.onCreateFolder != null)
                IconButton(
                  icon: Icon(
                    Icons.create_new_folder_outlined,
                    color: p.textSecondary,
                    size: 20,
                  ),
                  tooltip: 'New Folder',
                  onPressed: widget.onCreateFolder,
                ),
              if (widget.currentTab == FilesTab.pc &&
                  widget.isConnected &&
                  widget.onUploadFile != null)
                IconButton(
                  icon: Icon(Icons.upload_file_rounded, color: p.primary, size: 20),
                  tooltip: 'Upload File to PC',
                  onPressed: widget.onUploadFile,
                ),
              IconButton(
                icon: Icon(Icons.refresh_rounded, color: p.textSecondary, size: 20),
                tooltip: 'Refresh',
                onPressed: widget.onRefresh,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(Icons.search_rounded, color: p.textMuted, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    onChanged: widget.onSearchChanged,
                    style: TextStyle(color: p.textPrimary, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: switch (widget.currentTab) {
                        FilesTab.pc => 'Filter current folder (not recursive)...',
                        FilesTab.phone => 'Filter phone downloads...',
                        FilesTab.transfers => 'Filter transfers...',
                      },
                      hintStyle: TextStyle(color: p.textDisabled, fontSize: 13),
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
                if (widget.searchQuery.isNotEmpty)
                  GestureDetector(
                    onTap: () {
                      _searchController.clear();
                      widget.onSearchChanged('');
                    },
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
    final isSelected = widget.currentTab == FilesTab.transfers;
    final baseLabel = widget.activeTransferCount > 0
        ? 'Transfers (${widget.activeTransferCount})'
        : 'Transfers';
    final label = widget.hasActiveTransfers &&
            widget.liveSpeedLabel.isNotEmpty &&
            widget.liveSpeedLabel != '0 B/s'
        ? '$baseLabel · ${widget.liveSpeedLabel}'
        : baseLabel;

    return Expanded(
      child: GestureDetector(
        onTap: () => widget.onTabChanged(FilesTab.transfers),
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
              if (widget.hasActiveTransfers) ...[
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
    final isSelected = widget.currentTab == tab;
    return Expanded(
      child: GestureDetector(
        onTap: () => widget.onTabChanged(tab),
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
