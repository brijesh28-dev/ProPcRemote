import 'dart:async';
import '../../core/services/android_upload.dart';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart' as fp;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_colors.dart';
import '../common/offline_banner.dart';
import '../settings/settings_viewmodel.dart';
import 'files_viewmodel.dart';
import 'components/files_header.dart';
import 'components/storage_overview.dart';
import 'components/breadcrumb_bar.dart';
import 'components/file_list_item.dart';
import 'components/transfer_card.dart';
import 'components/file_action_sheet.dart';

class FileBrowserScreen extends ConsumerWidget {
  const FileBrowserScreen({super.key});

  Future<void> _showCreateFolderDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final p = context.palette;
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(
          'Create Folder',
          style: TextStyle(color: p.textPrimary, fontSize: 16),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: TextStyle(color: p.textPrimary),
          decoration: InputDecoration(
            hintText: 'Folder name',
            hintStyle: TextStyle(color: p.textDisabled),
            filled: true,
            fillColor: p.surfaceInset,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: p.border),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Cancel', style: TextStyle(color: p.textMuted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: p.primary,
              foregroundColor: p.onPrimary,
            ),
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty) return;
    final ok = await ref.read(filesViewModelProvider.notifier).createNewFolder(name);
    if (context.mounted && !ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not create folder on PC.')),
      );
    }
  }

  Future<void> _pickAndUploadFile(BuildContext context, WidgetRef ref) async {
    if (AndroidUpload.available) {
      try {
        final uri = await AndroidUpload.pick();
        if (uri == null || !context.mounted) return;
        final vm = ref.read(filesViewModelProvider.notifier);
        vm.setTab(FilesTab.transfers);
        await vm.uploadLocalFileToPc(uri, '');
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Cannot open file: $e')));
        }
      }
      return;
    }
    final picked = await fp.FilePicker.pickFiles();
    if (picked.isEmpty) return;

    final filesToUpload = <(String, String)>[];
    for (final pf in picked) {
      final path = pf.path;
      if (path == null) continue;
      filesToUpload.add((path, pf.name));
    }
    if (filesToUpload.isEmpty) return;

    if (context.mounted) {
      final vm = ref.read(filesViewModelProvider.notifier);
      vm.setTab(FilesTab.transfers);
      for (final item in filesToUpload) {
        unawaited(vm.uploadLocalFileToPc(item.$1, item.$2));
      }
    }
  }

  Future<void> _showRenameDialog(
    BuildContext context,
    WidgetRef ref,
    RemoteFileEntry file,
  ) async {
    final p = context.palette;
    final controller = TextEditingController(text: file.name);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(
          'Rename',
          style: TextStyle(color: p.textPrimary, fontSize: 16),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: TextStyle(color: p.textPrimary),
          decoration: InputDecoration(
            filled: true,
            fillColor: p.surfaceInset,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: p.border),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Cancel', style: TextStyle(color: p.textMuted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: p.primary,
              foregroundColor: p.onPrimary,
            ),
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Rename'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (newName == null || newName.isEmpty || newName == file.name) return;
    final ok = await ref.read(filesViewModelProvider.notifier).renameFile(file.id, newName);
    if (context.mounted && !ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not rename item on PC.')),
      );
    }
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref, {
    RemoteFileEntry? singleFile,
  }) async {
    final p = context.palette;
    final settings = ref.read(settingsViewModelProvider);
    final vm = ref.read(filesViewModelProvider.notifier);
    final state = ref.read(filesViewModelProvider);

    final count = singleFile != null ? 1 : state.selectedFileIds.length;
    if (count == 0) return;

    if (settings.confirmDangerousActions) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: p.surface,
          title: Text(
            singleFile != null
                ? 'Delete ${singleFile.name}?'
                : 'Delete $count item(s)?',
            style: TextStyle(color: p.textPrimary, fontSize: 16),
          ),
          content: Text(
            state.currentTab == FilesTab.pc
                ? 'This will move the selected item(s) to the PC Recycle Bin.'
                : 'This will permanently remove the selected phone item(s).',
            style: TextStyle(color: p.textSecondary, fontSize: 13),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text('Cancel', style: TextStyle(color: p.textMuted)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: p.error,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }

    // M11: biometric verification runs independently of the confirmation dialog toggle.
    if (settings.biometricEnabled) {
      final authed = await ref
          .read(biometricAuthProvider)
          .authenticate(reason: 'Confirm file deletion');
      if (!authed) return;
    }

    if (singleFile != null && !state.selectedFileIds.contains(singleFile.id)) {
      vm.toggleMultiSelect(singleFile.id);
    }
    final err = await vm.deleteSelected();
    if (context.mounted && err != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(err)),
      );
    }
  }

  void _showFileDetails(BuildContext context, RemoteFileEntry file) {
    final p = context.palette;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(
          'File Details',
          style: TextStyle(color: p.textPrimary, fontSize: 16),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _detailRow(p, 'Name', file.name),
            _detailRow(p, 'Type', file.type.name.toUpperCase()),
            _detailRow(p, 'Size', '${file.size} (${file.sizeBytes} bytes)'),
            _detailRow(p, 'Modified', file.modified),
            _detailRow(p, 'Path', file.displayPath ?? file.path),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Close', style: TextStyle(color: p.primary)),
          ),
        ],
      ),
    );
  }

  Widget _detailRow(AppPalette p, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(color: p.textMuted, fontSize: 11)),
          SelectableText(
            value,
            style: TextStyle(color: p.textPrimary, fontSize: 13),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final state = ref.watch(filesViewModelProvider);
    final vm = ref.read(filesViewModelProvider.notifier);

    final activeTransfers = state.activeTransferCount;

    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        child: Column(
          children: [
            const OfflineConnectionBanner(),
            FilesHeader(
              currentTab: state.currentTab,
              onTabChanged: vm.setTab,
              searchQuery: state.searchQuery,
              onSearchChanged: vm.updateSearch,
              isMultiSelect: state.isMultiSelect,
              selectedCount: state.selectedFileIds.length,
              activeTransferCount: activeTransfers,
              hasActiveTransfers: state.hasActiveTransfers,
              liveSpeedLabel: state.liveSpeedLabel,
              onCancelMultiSelect: vm.cancelSelection,
              onSelectAll: vm.selectAll,
              onDownloadSelected: vm.downloadSelected,
              onDeleteSelected: () => _confirmDelete(context, ref),
              onRefresh: vm.refreshCurrent,
              onCreateFolder: state.breadcrumbs.length > 1
                  ? () => _showCreateFolderDialog(context, ref)
                  : null,
              onUploadFile: state.isConnected
                  ? () => _pickAndUploadFile(context, ref)
                  : null,
              isConnected: state.isConnected,
              connectedHost: state.connectedHost,
            ),
            if (state.isLoadingFolder)
              LinearProgressIndicator(
                minHeight: 2,
                backgroundColor: p.surface,
                color: p.primary,
              ),
            Expanded(
              child: switch (state.currentTab) {
                FilesTab.pc => _buildPcView(context, ref, state, vm),
                FilesTab.phone => _buildPhoneView(context, ref, state, vm),
                FilesTab.transfers => _buildTransfersView(context, state, vm),
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPcView(
    BuildContext context,
    WidgetRef ref,
    FilesState state,
    FilesViewModel vm,
  ) {
    final p = context.palette;
    if (state.breadcrumbs.length <= 1) {
      return SingleChildScrollView(
        padding: const EdgeInsets.only(top: 12, bottom: 24),
        child: StorageOverview(
          drives: state.drives,
          quickFolders: state.quickFolders,
          recentFiles: state.recentFiles,
          isConnected: state.isConnected,
          onDriveTap: vm.openDrive,
          onQuickFolderTap: vm.openQuickFolder,
          onSendFilesToInbox: () => _pickAndUploadFile(context, ref),
          onRecentTap: (file) {
            if (file.type == FileType.folder) {
              vm.openDrive(file.path);
            } else {
              vm.downloadPcFile(file);
            }
          },
        ),
      );
    }

    final files = state.filteredFiles;
    return Column(
      children: [
        BreadcrumbBar(
          breadcrumbs: state.breadcrumbs,
          onTapBreadcrumb: vm.navigateToBreadcrumb,
          onBack: vm.navigateBack,
        ),
        _buildFilterAndSortBar(context, state, vm),
        Expanded(
          child: state.directoryError != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.error_outline_rounded, color: p.error, size: 44),
                        const SizedBox(height: 10),
                        Text(
                          'Could not open folder',
                          style: TextStyle(
                            color: p.textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          state.directoryError!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: p.textMuted, fontSize: 12),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            OutlinedButton.icon(
                              onPressed: vm.navigateBack,
                              icon: const Icon(Icons.arrow_back_rounded, size: 16),
                              label: const Text('Back'),
                            ),
                            const SizedBox(width: 10),
                            FilledButton.icon(
                              onPressed: vm.refreshCurrent,
                              icon: const Icon(Icons.refresh_rounded, size: 16),
                              label: const Text('Retry'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                )
              : files.isEmpty
                  ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.folder_open_rounded,
                        color: p.textDisabled,
                        size: 46,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        state.searchQuery.isNotEmpty
                            ? 'No files match "${state.searchQuery}"'
                            : 'This folder is empty',
                        style: TextStyle(color: p.textMuted, fontSize: 13),
                      ),
                    ],
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Material(
                    color: p.surface,
                    borderRadius: BorderRadius.circular(16),
                    clipBehavior: Clip.antiAlias,
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      itemCount: files.length,
                      separatorBuilder: (_, _) => Divider(
                        height: 1,
                        thickness: 1,
                        indent: 68,
                        endIndent: 16,
                        color: p.border,
                      ),
                      itemBuilder: (context, index) {
                        final file = files[index];
                        final isSelected = state.selectedFileIds.contains(file.id);
                        return FileListItem(
                          file: file,
                          isSelected: isSelected,
                          isMultiSelect: state.isMultiSelect,
                          onTap: () {
                            if (state.isMultiSelect) {
                              vm.toggleMultiSelect(file.id);
                            } else if (file.type == FileType.folder) {
                              vm.openFolder(file.name);
                            } else {
                              _showActionSheet(context, ref, vm, file, false);
                            }
                          },
                          onLongPress: () => vm.toggleMultiSelect(file.id),
                          onMoreTap: () =>
                              _showActionSheet(context, ref, vm, file, false),
                        );
                      },
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildPhoneView(
    BuildContext context,
    WidgetRef ref,
    FilesState state,
    FilesViewModel vm,
  ) {
    final p = context.palette;
    final platform = Theme.of(context).platform;
    final isAndroid = platform == TargetPlatform.android;
    final isIos = platform == TargetPlatform.iOS;
    final folderLabel = isIos
        ? 'Files App · On My iPhone / ProPcRemote'
        : 'Downloads/ProPcRemote';

    final locationBanner = Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(Icons.folder_shared_outlined, color: p.primary, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Saved in File Explorer',
                  style: TextStyle(
                    color: p.textMuted,
                    fontSize: 11,
                  ),
                ),
                Text(
                  folderLabel,
                  style: TextStyle(
                    color: p.textPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (isAndroid)
            TextButton.icon(
              onPressed: () async {
                final opened = await vm.openPublicDownloadsFolder();
                if (!opened && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Files are saved in Downloads/ProPcRemote'),
                    ),
                  );
                }
              },
              icon: const Icon(Icons.open_in_new_rounded, size: 15),
              label: const Text('Open', style: TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );

    final errorBanner = state.phoneError != null
        ? Container(
            margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: p.error.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(Icons.error_outline_rounded, color: p.error, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    state.phoneError!,
                    style: TextStyle(color: p.error, fontSize: 12),
                  ),
                ),
                TextButton(
                  onPressed: vm.refreshCurrent,
                  child: const Text('Retry', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
          )
        : null;

    final files = state.filteredFiles;
    if (files.isEmpty) {
      return Column(
        children: [
          locationBanner,
          ?errorBanner,
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.phone_android_rounded,
                      color: p.textDisabled,
                      size: 46,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'No downloaded files yet.\nFiles transferred from PC are saved to $folderLabel.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: p.textMuted, fontSize: 13),
                    ),
                    const SizedBox(height: 16),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.upload_file_rounded, size: 18),
                      label: const Text('Pick & Upload Any Phone File'),
                      onPressed: state.isConnected && state.breadcrumbs.isNotEmpty
                          ? () => _pickAndUploadFile(context, ref)
                          : null,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        locationBanner,
        ?errorBanner,
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Material(
              color: p.surface,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: files.length,
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  thickness: 1,
                  indent: 68,
                  endIndent: 16,
                  color: p.border,
                ),
                itemBuilder: (context, index) {
                  final file = files[index];
                  return FileListItem(
                    file: file,
                    isSelected: false,
                    isMultiSelect: false,
                    onTap: () => _showActionSheet(context, ref, vm, file, true),
                    onLongPress: () => _showActionSheet(context, ref, vm, file, true),
                    onMoreTap: () => _showActionSheet(context, ref, vm, file, true),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTransfersView(
    BuildContext context,
    FilesState state,
    FilesViewModel vm,
  ) {
    final p = context.palette;
    if (state.transfers.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.swap_horiz_rounded, color: p.textDisabled, size: 46),
            const SizedBox(height: 10),
            Text(
              'No file transfers yet',
              style: TextStyle(color: p.textMuted, fontSize: 14),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        Container(
          margin: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: state.hasActiveTransfers
                      ? const Color(0xFFFF3B30)
                      : p.success,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      state.hasActiveTransfers ? 'Live Speed' : 'Transfer Engine',
                      style: TextStyle(color: p.textMuted, fontSize: 11),
                    ),
                    Text(
                      state.hasActiveTransfers
                          ? state.liveSpeedLabel
                          : '4x Pipelined 1 MB',
                      style: TextStyle(
                        color: state.hasActiveTransfers
                            ? p.primary
                            : p.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    'Max Speed',
                    style: TextStyle(color: p.textMuted, fontSize: 11),
                  ),
                  Text(
                    state.maxSpeedLabel,
                    style: TextStyle(
                      color: p.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 8),
              IconButton(
                icon: Icon(Icons.cleaning_services_outlined, color: p.textMuted, size: 18),
                tooltip: 'Clear completed',
                onPressed: vm.clearCompletedTransfers,
              ),
            ],
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Material(
              color: p.surface,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: state.transfers.length,
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  thickness: 1,
                  indent: 58,
                  endIndent: 16,
                  color: p.border,
                ),
                itemBuilder: (context, index) {
                  final transfer = state.transfers[index];
                  return TransferCard(
                    transfer: transfer,
                    onPauseResume: () {
                      if (transfer.state == TransferState.paused) {
                        vm.resumeTransfer(transfer.id);
                      } else {
                        vm.pauseTransfer(transfer.id);
                      }
                    },
                    onCancel: () => vm.cancelTransfer(transfer.id),
                    onAccept: transfer.state == TransferState.awaitingApproval
                        ? () => vm.acceptIncomingOffer(transfer.id)
                        : null,
                    onDecline: transfer.state == TransferState.awaitingApproval
                        ? () => vm.declineIncomingOffer(transfer.id)
                        : null,
                    onRetry: transfer.sourcePath != null
                        ? () => vm.retryTransfer(transfer.id)
                        : null,
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFilterAndSortBar(
    BuildContext context,
    FilesState state,
    FilesViewModel vm,
  ) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: FileFilterKind.values.map((kind) {
                  final selected = state.filterKind == kind;
                  final label = switch (kind) {
                    FileFilterKind.all => 'All',
                    FileFilterKind.folders => 'Folders',
                    FileFilterKind.media => 'Media',
                    FileFilterKind.docs => 'Docs',
                  };
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(
                        label,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                          color: selected ? p.primary : p.textSecondary,
                        ),
                      ),
                      selected: selected,
                      selectedColor: p.primaryTint,
                      backgroundColor: p.surface,
                      side: BorderSide.none,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => vm.setFilterKind(kind),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
          PopupMenuButton<FileSortOption>(
            color: p.surface,
            icon: Icon(Icons.sort_rounded, color: p.textSecondary, size: 20),
            tooltip: 'Sort files',
            onSelected: vm.setSortOption,
            itemBuilder: (_) => const [
              PopupMenuItem(value: FileSortOption.nameAsc, child: Text('Name (A-Z)')),
              PopupMenuItem(value: FileSortOption.sizeDesc, child: Text('Largest first')),
              PopupMenuItem(value: FileSortOption.dateDesc, child: Text('Newest first')),
              PopupMenuItem(value: FileSortOption.typeAsc, child: Text('Type')),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _openLocalPhoneFile(
    BuildContext context,
    WidgetRef ref,
    RemoteFileEntry file,
  ) async {
    final p = context.palette;
    final vm = ref.read(filesViewModelProvider.notifier);
    if (!await vm.localFileExists(file.path)) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('File no longer exists on phone.')),
        );
      }
      return;
    }

    if (file.type == FileType.image && context.mounted) {
      final bytes = await vm.readLocalFileBytes(file.path);
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          backgroundColor: p.surface,
          insetPadding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        file.name,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600),
                      ),
                    ),
                    IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close)),
                  ],
                ),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 420),
                child: InteractiveViewer(child: Image.memory(Uint8List.fromList(bytes), fit: BoxFit.contain)),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      );
      return;
    }

    final lower = file.name.toLowerCase();
    final isText = lower.endsWith('.txt') ||
        lower.endsWith('.md') ||
        lower.endsWith('.json') ||
        lower.endsWith('.log') ||
        lower.endsWith('.csv') ||
        lower.endsWith('.xml') ||
        lower.endsWith('.dart') ||
        lower.endsWith('.cs') ||
        lower.endsWith('.py') ||
        lower.endsWith('.js');
    if (isText && file.sizeBytes <= 256 * 1024 && context.mounted) {
      final content = await vm.readLocalFileText(file.path);
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: p.surface,
          title: Text(file.name, style: TextStyle(color: p.textPrimary, fontSize: 15)),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: SelectableText(
                content,
                style: TextStyle(color: p.textSecondary, fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ],
        ),
      );
      return;
    }

    final opened = await ref.read(filesViewModelProvider.notifier).openLocalFileWithSystem(file.path);
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No app found to open ${file.name}')),
      );
    }
  }

  void _showActionSheet(
    BuildContext context,
    WidgetRef ref,
    FilesViewModel vm,
    RemoteFileEntry file,
    bool isPhoneFile,
  ) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => FileActionSheet(
        file: file,
        isPhoneFile: isPhoneFile,
        onOpen: isPhoneFile
            ? () => unawaited(_openLocalPhoneFile(context, ref, file))
            : () async {
                if (file.type == FileType.folder) {
                  vm.openFolder(file.name);
                } else {
                  final err = await vm.openFile(file.id);
                  if (context.mounted && err != null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(err)),
                    );
                  }
                }
              },
        onDownload: isPhoneFile
            ? null
            : () {
                vm.downloadPcFile(file);
                vm.setTab(FilesTab.transfers);
              },
        onUploadToPc: isPhoneFile
            ? () {
                vm.setTab(FilesTab.transfers);
                unawaited(vm.uploadLocalFileToPc(file.path, file.name));
              }
            : null,
        onFavorite: () => vm.toggleFavorite(file.id),
        onRename: () => _showRenameDialog(context, ref, file),
        onDetails: () => _showFileDetails(context, file),
        onDelete: () => _confirmDelete(context, ref, singleFile: file),
      ),
    );
  }
}
