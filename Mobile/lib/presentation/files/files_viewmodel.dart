import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:cryptography/cryptography.dart' as crypto_pkg;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/network_service.dart';
import '../settings/settings_viewmodel.dart';

enum FilesTab { pc, phone, transfers }
enum FileType { folder, image, video, audio, document, archive, code, executable, unknown }
enum FileSortOption { nameAsc, sizeDesc, dateDesc, typeAsc }
enum FileFilterKind { all, folders, media, docs }

enum TransferState {
  queued,
  awaitingApproval,
  transferring,
  verifying,
  paused,
  completed,
  failed,
  cancelled,
  declined,
}

@immutable
class MockFile {
  final String id;
  final String name;
  final FileType type;
  final String size;
  final int sizeBytes;
  final String modified;
  final String path;
  final bool isFavorite;

  const MockFile({
    required this.id,
    required this.name,
    required this.type,
    required this.size,
    this.sizeBytes = 0,
    required this.modified,
    required this.path,
    this.isFavorite = false,
  });

  MockFile copyWith({String? name, String? path, bool? isFavorite}) {
    return MockFile(
      id: path ?? id,
      name: name ?? this.name,
      type: type,
      size: size,
      sizeBytes: sizeBytes,
      modified: modified,
      path: path ?? this.path,
      isFavorite: isFavorite ?? this.isFavorite,
    );
  }
}

@immutable
class MockDrive {
  final String letter;
  final String name;
  final String totalCapacity;
  final String freeCapacity;
  final double usagePercent;

  const MockDrive(this.letter, this.name, this.totalCapacity, this.freeCapacity, this.usagePercent);
}

@immutable
class MockTransfer {
  final String id;
  final String fileName;
  final bool isUpload;
  final String totalSize;
  final int totalBytes;
  final double progress;
  final String speed;
  final double bytesPerSec;
  final double peakBytesPerSec;
  final String peakSpeed;
  final TransferState state;
  final bool checksumVerified;
  final String? sourcePath;
  final String? expectedSha256;
  final String? offerId;
  final String? savedPath;
  final String? errorMessage;

  const MockTransfer({
    required this.id,
    required this.fileName,
    required this.isUpload,
    required this.totalSize,
    this.totalBytes = 0,
    this.progress = 0.0,
    this.speed = '0 MB/s',
    this.bytesPerSec = 0.0,
    this.peakBytesPerSec = 0.0,
    this.peakSpeed = '0 B/s',
    this.state = TransferState.queued,
    this.checksumVerified = false,
    this.sourcePath,
    this.expectedSha256,
    this.offerId,
    this.savedPath,
    this.errorMessage,
  });

  MockTransfer copyWith({
    double? progress,
    String? speed,
    double? bytesPerSec,
    double? peakBytesPerSec,
    String? peakSpeed,
    TransferState? state,
    bool? checksumVerified,
    String? savedPath,
    String? errorMessage,
    bool clearErrorMessage = false,
  }) {
    return MockTransfer(
      id: id,
      fileName: fileName,
      isUpload: isUpload,
      totalSize: totalSize,
      totalBytes: totalBytes,
      progress: progress ?? this.progress,
      speed: speed ?? this.speed,
      bytesPerSec: bytesPerSec ?? this.bytesPerSec,
      peakBytesPerSec: peakBytesPerSec ?? this.peakBytesPerSec,
      peakSpeed: peakSpeed ?? this.peakSpeed,
      state: state ?? this.state,
      checksumVerified: checksumVerified ?? this.checksumVerified,
      sourcePath: sourcePath,
      expectedSha256: expectedSha256,
      offerId: offerId,
      savedPath: savedPath ?? this.savedPath,
      errorMessage: clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

@immutable
class FilesState {
  final FilesTab currentTab;
  final bool isConnected;
  final String connectedHost;
  final String searchQuery;
  final FileSortOption sortOption;
  final FileFilterKind filterKind;
  final bool isMultiSelect;
  final bool isLoadingFolder;
  final Set<String> selectedFileIds;
  final List<String> breadcrumbs;
  final List<MockDrive> drives;
  final List<PcQuickFolder> quickFolders;
  final String? pcInboxPath;
  final List<MockFile> currentFolderFiles;
  final List<MockFile> phoneFiles;
  final List<MockFile> recentFiles;
  final Set<String> favoritePaths;
  final List<MockTransfer> transfers;

  const FilesState({
    required this.currentTab,
    required this.isConnected,
    this.connectedHost = 'Windows PC',
    required this.searchQuery,
    this.sortOption = FileSortOption.nameAsc,
    this.filterKind = FileFilterKind.all,
    required this.isMultiSelect,
    this.isLoadingFolder = false,
    required this.selectedFileIds,
    required this.breadcrumbs,
    required this.drives,
    this.quickFolders = const [],
    this.pcInboxPath,
    required this.currentFolderFiles,
    this.phoneFiles = const [],
    this.recentFiles = const [],
    this.favoritePaths = const {},
    required this.transfers,
  });

  List<MockFile> get filteredFiles {
    final source = currentTab == FilesTab.phone ? phoneFiles : currentFolderFiles;
    final q = searchQuery.trim().toLowerCase();

    final list = source.where((f) {
      if (q.isNotEmpty && !f.name.toLowerCase().contains(q)) return false;
      return switch (filterKind) {
        FileFilterKind.all => true,
        FileFilterKind.folders => f.type == FileType.folder,
        FileFilterKind.media =>
          f.type == FileType.image ||
              f.type == FileType.video ||
              f.type == FileType.audio,
        FileFilterKind.docs =>
          f.type == FileType.document ||
              f.type == FileType.code ||
              f.type == FileType.archive,
      };
    }).toList();

    list.sort((a, b) {
      return switch (sortOption) {
        FileSortOption.nameAsc => () {
            final aDir = a.type == FileType.folder ? 0 : 1;
            final bDir = b.type == FileType.folder ? 0 : 1;
            if (aDir != bDir) return aDir.compareTo(bDir);
            return a.name.toLowerCase().compareTo(b.name.toLowerCase());
          }(),
        FileSortOption.sizeDesc => b.sizeBytes.compareTo(a.sizeBytes),
        FileSortOption.dateDesc => b.modified.compareTo(a.modified),
        FileSortOption.typeAsc => () {
            final cmp = a.type.index.compareTo(b.type.index);
            return cmp != 0
                ? cmp
                : a.name.toLowerCase().compareTo(b.name.toLowerCase());
          }(),
      };
    });

    return List.unmodifiable(list);
  }

  bool get hasActiveTransfers => transfers.any(
        (t) =>
            t.state == TransferState.transferring ||
            t.state == TransferState.queued ||
            t.state == TransferState.verifying ||
            t.state == TransferState.awaitingApproval,
      );

  int get activeTransferCount => transfers
      .where(
        (t) =>
            t.state == TransferState.transferring ||
            t.state == TransferState.queued ||
            t.state == TransferState.verifying ||
            t.state == TransferState.awaitingApproval ||
            t.state == TransferState.paused,
      )
      .length;

  double get activeSpeedBytesPerSec => transfers
      .where((t) => t.state == TransferState.transferring)
      .fold<double>(0.0, (sum, t) => sum + t.bytesPerSec);

  double get maxAchievedSpeedBytesPerSec => transfers.fold<double>(
        0.0,
        (best, t) => t.peakBytesPerSec > best ? t.peakBytesPerSec : best,
      );

  String get liveSpeedLabel => formatSpeed(activeSpeedBytesPerSec);

  String get maxSpeedLabel => formatSpeed(maxAchievedSpeedBytesPerSec);

  static String formatSpeed(double bytesPerSec) {
    if (bytesPerSec <= 0) return '0 B/s';
    if (bytesPerSec >= 1024 * 1024) {
      return '${(bytesPerSec / (1024 * 1024)).toStringAsFixed(1)} MB/s';
    }
    if (bytesPerSec >= 1024) {
      return '${(bytesPerSec / 1024).toStringAsFixed(0)} KB/s';
    }
    return '${bytesPerSec.toStringAsFixed(0)} B/s';
  }

  FilesState copyWith({
    FilesTab? currentTab,
    bool? isConnected,
    String? connectedHost,
    String? searchQuery,
    FileSortOption? sortOption,
    FileFilterKind? filterKind,
    bool? isMultiSelect,
    bool? isLoadingFolder,
    Set<String>? selectedFileIds,
    List<String>? breadcrumbs,
    List<MockDrive>? drives,
    List<PcQuickFolder>? quickFolders,
    String? pcInboxPath,
    List<MockFile>? currentFolderFiles,
    List<MockFile>? phoneFiles,
    List<MockFile>? recentFiles,
    Set<String>? favoritePaths,
    List<MockTransfer>? transfers,
  }) {
    return FilesState(
      currentTab: currentTab ?? this.currentTab,
      isConnected: isConnected ?? this.isConnected,
      connectedHost: connectedHost ?? this.connectedHost,
      searchQuery: searchQuery ?? this.searchQuery,
      sortOption: sortOption ?? this.sortOption,
      filterKind: filterKind ?? this.filterKind,
      isMultiSelect: isMultiSelect ?? this.isMultiSelect,
      isLoadingFolder: isLoadingFolder ?? this.isLoadingFolder,
      selectedFileIds: selectedFileIds ?? this.selectedFileIds,
      breadcrumbs: breadcrumbs ?? this.breadcrumbs,
      drives: drives ?? this.drives,
      quickFolders: quickFolders ?? this.quickFolders,
      pcInboxPath: pcInboxPath ?? this.pcInboxPath,
      currentFolderFiles: currentFolderFiles ?? this.currentFolderFiles,
      phoneFiles: phoneFiles ?? this.phoneFiles,
      recentFiles: recentFiles ?? this.recentFiles,
      favoritePaths: favoritePaths ?? this.favoritePaths,
      transfers: transfers ?? this.transfers,
    );
  }
}

class FilesViewModel extends Notifier<FilesState> {
  static const _favPrefKey = 'files_favorite_paths';
  static const int _chunkSize = 1024 * 1024;
  static const int _pipelineDepth = 4;

  final Set<String> _cancelledTransfers = {};
  final Set<String> _pausedTransfers = {};
  final Map<String, IncomingFileOffer> _pendingOffers = {};
  StreamSubscription<IncomingFileOffer>? _offerSub;
  StreamSubscription<String>? _cancelOfferSub;
  Directory? _downloadsDirOverride;

  @visibleForTesting
  void setDownloadsDirOverrideForTest(Directory dir) =>
      _downloadsDirOverride = dir;

  @visibleForTesting
  void seedTransfersForTest(List<MockTransfer> list) =>
      state = state.copyWith(transfers: list);

  @visibleForTesting
  void seedFilesForTest(List<MockFile> files) =>
      state = state.copyWith(currentFolderFiles: files);

  @override
  FilesState build() {
    final netNotifier = ref.read(networkServiceProvider.notifier);
    unawaited(_offerSub?.cancel());
    unawaited(_cancelOfferSub?.cancel());
    _offerSub = netNotifier.incomingFileOffers.listen(_onIncomingFileOffer);
    _cancelOfferSub = netNotifier.cancelledOfferIds.listen((id) {
      _pendingOffers.remove(id);
      cancelTransfer(id);
    });
    ref.onDispose(() {
      unawaited(_offerSub?.cancel());
      unawaited(_cancelOfferSub?.cancel());
    });

    ref.listen(networkServiceProvider, (prev, next) {
      final connectionChanged = prev?.isConnected != next.isConnected;
      if (connectionChanged || prev?.connectedHost != next.connectedHost) {
        state = state.copyWith(
          isConnected: next.isConnected,
          connectedHost: next.connectedHost ?? 'Windows PC',
        );
      }
      if (next.isConnected && connectionChanged) {
        unawaited(_loadPcQuickAndInbox());
      }
      if (next.telemetry != null && next.telemetry!.drives.isNotEmpty) {
        final newDrives = next.telemetry!.drives
            .map((d) => MockDrive(
                  d.letter,
                  'Local Disk',
                  '${d.totalGb.toStringAsFixed(1)} GB',
                  '${d.freeGb.toStringAsFixed(1)} GB free',
                  d.usedPercent,
                ))
            .toList(growable: false);
        state = state.copyWith(drives: newDrives);
      }
    });

    final prefs = ref.read(sharedPreferencesProvider);
    final favs = prefs.getStringList(_favPrefKey)?.toSet() ?? <String>{};
    final netState = ref.read(networkServiceProvider);
    final initialDrives = netState.telemetry?.drives
            .map((d) => MockDrive(
                  d.letter,
                  'Local Disk',
                  '${d.totalGb.toStringAsFixed(1)} GB',
                  '${d.freeGb.toStringAsFixed(1)} GB free',
                  d.usedPercent,
                ))
            .toList(growable: false) ??
        const <MockDrive>[];

    unawaited(_loadPhoneDownloads());
    if (netState.isConnected) {
      unawaited(_loadPcQuickAndInbox());
    }

    return FilesState(
      currentTab: FilesTab.pc,
      isConnected: netState.isConnected,
      connectedHost: netState.connectedHost ?? 'Windows PC',
      searchQuery: '',
      isMultiSelect: false,
      selectedFileIds: const {},
      breadcrumbs: const ['PC'],
      drives: initialDrives,
      currentFolderFiles: const [],
      favoritePaths: favs,
      transfers: const [],
    );
  }

  Future<void> _loadPcQuickAndInbox() async {
    try {
      final net = ref.read(networkServiceProvider.notifier);
      final inboxRsp = await net.sendQuery('FILE:INBOX');
      final quickRsp = await net.sendQuery('FILE:QUICK');
      if (!ref.mounted) return;

      var quickList = const <PcQuickFolder>[];
      if (quickRsp != null && quickRsp.trim().startsWith('[')) {
        final raw = jsonDecode(quickRsp) as List<dynamic>;
        quickList = raw
            .whereType<Map<String, dynamic>>()
            .map(PcQuickFolder.fromJson)
            .where((q) => q.path.isNotEmpty)
            .toList(growable: false);
      }

      state = state.copyWith(
        pcInboxPath:
            (inboxRsp != null && inboxRsp.isNotEmpty) ? inboxRsp.trim() : null,
        quickFolders: quickList,
      );
    } catch (_) {}
  }

  void setTab(FilesTab tab) {
    state = state.copyWith(
      currentTab: tab,
      breadcrumbs: tab == FilesTab.pc
          ? const ['PC']
          : (tab == FilesTab.phone ? const ['Phone'] : state.breadcrumbs),
      currentFolderFiles: tab == FilesTab.pc ? const [] : state.currentFolderFiles,
      isMultiSelect: false,
      selectedFileIds: const {},
      searchQuery: '',
    );
    if (tab == FilesTab.phone) {
      unawaited(_loadPhoneDownloads());
    } else if (tab == FilesTab.pc && state.isConnected) {
      unawaited(_loadPcQuickAndInbox());
    }
  }

  void refreshCurrent() {
    if (state.currentTab == FilesTab.pc) {
      if (state.breadcrumbs.length > 1) {
        unawaited(_loadPcDirectory(state.breadcrumbs));
      } else if (state.isConnected) {
        unawaited(_loadPcQuickAndInbox());
      }
    } else if (state.currentTab == FilesTab.phone) {
      unawaited(_loadPhoneDownloads());
    }
  }

  void updateSearch(String query) => state = state.copyWith(searchQuery: query);
  void setSortOption(FileSortOption opt) => state = state.copyWith(sortOption: opt);
  void setFilterKind(FileFilterKind kind) => state = state.copyWith(filterKind: kind);

  String? get currentPcDirectoryPath {
    if (state.breadcrumbs.length <= 1) return null;
    final segments = state.breadcrumbs.sublist(1);
    return segments.length == 1 ? '${segments.first}\\' : segments.join('\\');
  }

  // ── Navigation ─────────────────────────────────────────────────────────────

  void openDrive(String letter) {
    final normalized = letter.endsWith(':') ? letter : '$letter:';
    state = state.copyWith(
      currentTab: FilesTab.pc,
      breadcrumbs: ['PC', normalized],
      isMultiSelect: false,
      selectedFileIds: const {},
    );
    unawaited(_loadPcDirectory(['PC', normalized]));
  }

  void openQuickFolder(PcQuickFolder folder) {
    final cleaned = folder.path.replaceAll('/', '\\').trim();
    if (cleaned.isEmpty) return;
    final segments = cleaned.split('\\').where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return;
    final crumbs = ['PC', ...segments];
    state = state.copyWith(
      currentTab: FilesTab.pc,
      breadcrumbs: crumbs,
      isMultiSelect: false,
      selectedFileIds: const {},
    );
    unawaited(_loadPcDirectory(crumbs));
  }

  void openFolder(String folderName) {
    final nextCrumbs = [...state.breadcrumbs, folderName];
    state = state.copyWith(
      breadcrumbs: nextCrumbs,
      isMultiSelect: false,
      selectedFileIds: const {},
    );
    unawaited(_loadPcDirectory(nextCrumbs));
  }

  void navigateToBreadcrumb(int index) {
    if (index <= 0) {
      state = state.copyWith(
        breadcrumbs: const ['PC'],
        currentFolderFiles: const [],
        isMultiSelect: false,
        selectedFileIds: const {},
      );
      return;
    }
    final nextCrumbs = state.breadcrumbs.sublist(0, index + 1);
    state = state.copyWith(
      breadcrumbs: nextCrumbs,
      isMultiSelect: false,
      selectedFileIds: const {},
    );
    unawaited(_loadPcDirectory(nextCrumbs));
  }

  void navigateBack() {
    if (state.breadcrumbs.length > 1) {
      navigateToBreadcrumb(state.breadcrumbs.length - 2);
    }
  }

  Future<void> _loadPcDirectory(List<String> crumbs) async {
    if (crumbs.length <= 1) return;
    final segments = crumbs.sublist(1);
    final pcPath = segments.length == 1 ? '${segments.first}\\' : segments.join('\\');
    state = state.copyWith(isLoadingFolder: true);

    try {
      final jsonStr = await ref
          .read(networkServiceProvider.notifier)
          .sendQuery('FILE:LIST:$pcPath');
      if (!ref.mounted) return;
      if (jsonStr == null || jsonStr.isEmpty || jsonStr == '[]') {
        state = state.copyWith(currentFolderFiles: const [], isLoadingFolder: false);
        return;
      }

      final decoded = jsonDecode(jsonStr) as List<dynamic>;
      final files = decoded.whereType<Map<String, dynamic>>().map((item) {
        final name = item['name'] as String? ?? 'Unknown';
        final typeStr = item['type'] as String? ?? 'file';
        final sizeBytes = (item['sizeBytes'] as num?)?.toInt() ?? 0;
        final modified = item['modified'] as String? ?? '';
        final fullPath = item['path'] as String? ?? '$pcPath\\$name';
        final fileType = typeStr == 'folder' ? FileType.folder : inferFileType(name);
        return MockFile(
          id: fullPath,
          name: name,
          type: fileType,
          size: typeStr == 'folder' ? '--' : formatBytes(sizeBytes),
          sizeBytes: sizeBytes,
          modified: modified,
          path: fullPath,
          isFavorite: state.favoritePaths.contains(fullPath),
        );
      }).toList(growable: false);

      state = state.copyWith(currentFolderFiles: files, isLoadingFolder: false);
    } catch (_) {
      state = state.copyWith(isLoadingFolder: false);
    }
  }

  Future<Directory> _resolveLocalDownloadsDir() async {
    if (_downloadsDirOverride != null) return _downloadsDirOverride!;
    try {
      final dl = await getDownloadsDirectory();
      if (dl != null) {
        final sub = Directory('${dl.path}/ProPcRemote');
        await sub.create(recursive: true);
        return sub;
      }
    } catch (_) {}
    final docs = await getApplicationDocumentsDirectory();
    final sub = Directory('${docs.path}/ProPcRemote');
    await sub.create(recursive: true);
    return sub;
  }

  Future<File> _uniqueLocalFile(Directory dir, String fileName) async {
    final base = File('${dir.path}/$fileName');
    if (!await base.exists()) return base;
    final dot = fileName.lastIndexOf('.');
    final stem = dot > 0 ? fileName.substring(0, dot) : fileName;
    final ext = dot > 0 ? fileName.substring(dot) : '';
    for (int i = 1; i < 1000; i++) {
      final candidate = File('${dir.path}/$stem ($i)$ext');
      if (!await candidate.exists()) return candidate;
    }
    return base;
  }

  Future<void> _loadPhoneDownloads() async {
    try {
      final dir = await _resolveLocalDownloadsDir();
      final entities = await dir.list().toList();
      final files = <MockFile>[];
      for (final e in entities) {
        if (e is File) {
          final stat = await e.stat();
          final name = e.uri.pathSegments.isNotEmpty ? e.uri.pathSegments.last : e.path;
          files.add(MockFile(
            id: e.path,
            name: name,
            type: inferFileType(name),
            size: formatBytes(stat.size),
            sizeBytes: stat.size,
            modified: stat.modified.toString().substring(0, 16),
            path: e.path,
          ));
        }
      }
      if (ref.mounted) {
        state = state.copyWith(phoneFiles: files);
      }
    } catch (_) {}
  }

  static FileType inferFileType(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg') || lower.endsWith('.png') || lower.endsWith('.gif') || lower.endsWith('.webp')) return FileType.image;
    if (lower.endsWith('.mp4') || lower.endsWith('.mkv') || lower.endsWith('.avi') || lower.endsWith('.mov')) return FileType.video;
    if (lower.endsWith('.mp3') || lower.endsWith('.wav') || lower.endsWith('.flac') || lower.endsWith('.aac')) return FileType.audio;
    if (lower.endsWith('.zip') || lower.endsWith('.rar') || lower.endsWith('.7z') || lower.endsWith('.tar')) return FileType.archive;
    if (lower.endsWith('.dart') || lower.endsWith('.cs') || lower.endsWith('.py') || lower.endsWith('.js') || lower.endsWith('.json')) return FileType.code;
    if (lower.endsWith('.exe') || lower.endsWith('.msi')) return FileType.executable;
    if (lower.endsWith('.pdf') || lower.endsWith('.doc') || lower.endsWith('.docx') || lower.endsWith('.txt')) return FileType.document;
    return FileType.unknown;
  }

  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  // ── Actions ────────────────────────────────────────────────────────────────

  void toggleMultiSelect(String fileId) {
    final newSelected = Set<String>.from(state.selectedFileIds);
    if (!newSelected.remove(fileId)) newSelected.add(fileId);
    state = state.copyWith(selectedFileIds: newSelected, isMultiSelect: newSelected.isNotEmpty);
  }

  void selectAll() {
    final newSelected = state.filteredFiles.map((f) => f.id).toSet();
    state = state.copyWith(selectedFileIds: newSelected, isMultiSelect: true);
  }

  void cancelSelection() =>
      state = state.copyWith(isMultiSelect: false, selectedFileIds: const {});

  Future<void> downloadSelected() async {
    final selected = state.currentFolderFiles
        .where((f) => state.selectedFileIds.contains(f.id) && f.type != FileType.folder)
        .toList(growable: false);
    cancelSelection();
    if (selected.isEmpty) return;
    setTab(FilesTab.transfers);
    for (final file in selected) {
      unawaited(downloadPcFile(file));
    }
  }

  Future<void> deleteSelected() async {
    if (state.currentTab == FilesTab.phone) {
      for (final p in state.selectedFileIds) {
        try {
          final f = File(p);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
      cancelSelection();
      unawaited(_loadPhoneDownloads());
      return;
    }

    final net = ref.read(networkServiceProvider.notifier);
    final toDelete = state.currentFolderFiles
        .where((f) => state.selectedFileIds.contains(f.id))
        .toList();
    for (final f in toDelete) {
      await net.sendQuery('FILE:DELETE:${f.path}');
    }
    if (!ref.mounted) return;
    final remaining = state.currentFolderFiles
        .where((f) => !state.selectedFileIds.contains(f.id))
        .toList(growable: false);
    state = state.copyWith(
      currentFolderFiles: remaining,
      isMultiSelect: false,
      selectedFileIds: const {},
    );
  }

  Future<bool> renameFile(String id, String newName) async {
    final cleanName = newName.trim();
    if (cleanName.isEmpty) return false;
    final idx = state.currentFolderFiles.indexWhere((e) => e.id == id);
    if (idx < 0) return false;
    final f = state.currentFolderFiles[idx];
    final dir = f.path.contains('\\') ? f.path.substring(0, f.path.lastIndexOf('\\')) : f.path;
    final newPath = '$dir\\$cleanName';

    final rsp = await ref
        .read(networkServiceProvider.notifier)
        .sendQuery('FILE:RENAME:${f.path}|$newPath');
    if (rsp == 'OK' && ref.mounted) {
      final updated = state.currentFolderFiles
          .map((file) => file.id == id ? file.copyWith(name: cleanName, path: newPath) : file)
          .toList(growable: false);
      state = state.copyWith(currentFolderFiles: updated);
      return true;
    }
    return false;
  }

  Future<bool> createNewFolder(String name) async {
    final cleanName = name.trim();
    final base = currentPcDirectoryPath;
    if (cleanName.isEmpty || base == null) return false;
    final joined = base.endsWith('\\') ? '$base$cleanName' : '$base\\$cleanName';
    final rsp = await ref.read(networkServiceProvider.notifier).sendQuery('FILE:MKDIR:$joined');
    if (rsp == 'OK' && ref.mounted) {
      final newFolder = MockFile(
        id: joined,
        name: cleanName,
        type: FileType.folder,
        size: '--',
        modified: 'Just now',
        path: joined,
      );
      state = state.copyWith(currentFolderFiles: [newFolder, ...state.currentFolderFiles]);
      return true;
    }
    return false;
  }

  void openFile(String fileId) {
    final f = state.currentFolderFiles.where((e) => e.id == fileId).firstOrNull;
    if (f == null) return;
    ref.read(networkServiceProvider.notifier).sendRaw('FILE:OPEN:${f.path}');
    state = state.copyWith(
      recentFiles: [f, ...state.recentFiles.where((r) => r.id != f.id)].take(8).toList(),
    );
  }

  void toggleFavorite(String id) {
    final nextFavs = Set<String>.from(state.favoritePaths);
    if (!nextFavs.remove(id)) nextFavs.add(id);
    ref.read(sharedPreferencesProvider).setStringList(_favPrefKey, nextFavs.toList());

    final updated = state.currentFolderFiles
        .map((f) => f.id == id ? f.copyWith(isFavorite: nextFavs.contains(f.id)) : f)
        .toList(growable: false);
    state = state.copyWith(currentFolderFiles: updated, favoritePaths: nextFavs);
  }

  // ── PC -> Mobile Push Offer Lifecycle ─────────────────────────────────────

  void _onIncomingFileOffer(IncomingFileOffer offer) {
    _pendingOffers[offer.id] = offer;
    final autoReceive = ref.read(settingsViewModelProvider).autoReceivePcFiles;

    if (autoReceive) {
      unawaited(acceptIncomingOffer(offer.id));
    } else {
      final card = MockTransfer(
        id: offer.id,
        fileName: offer.fileName,
        isUpload: false,
        totalSize: formatBytes(offer.sizeBytes),
        totalBytes: offer.sizeBytes,
        progress: 0.0,
        speed: 'Incoming from PC',
        state: TransferState.awaitingApproval,
        sourcePath: offer.pcPath,
        expectedSha256: offer.sha256,
        offerId: offer.id,
      );
      state = state.copyWith(transfers: [card, ...state.transfers]);
    }
  }

  Future<void> acceptIncomingOffer(String offerId) async {
    final offer = _pendingOffers.remove(offerId);
    if (offer == null) return;

    final net = ref.read(networkServiceProvider.notifier);
    unawaited(net.sendQuery('FILE:TRANSFER_ACK:${offer.id}|ACCEPTED|0|0|0'));

    final file = MockFile(
      id: offer.pcPath,
      name: offer.fileName,
      type: inferFileType(offer.fileName),
      size: formatBytes(offer.sizeBytes),
      sizeBytes: offer.sizeBytes,
      modified: 'Now',
      path: offer.pcPath,
    );
    await downloadPcFile(
      file,
      transferIdOverride: offer.id,
      expectedSha256: offer.sha256,
      offerId: offer.id,
    );
  }

  void declineIncomingOffer(String offerId) {
    _pendingOffers.remove(offerId);
    _updateTransfer(
      offerId,
      speed: 'Declined',
      bytesPerSec: 0,
      state: TransferState.declined,
    );
    unawaited(
      ref
          .read(networkServiceProvider.notifier)
          .sendQuery('FILE:TRANSFER_ACK:$offerId|DECLINED|0|0|0'),
    );
  }

  void clearCompletedTransfers() {
    final remaining = state.transfers
        .where((t) =>
            t.state == TransferState.transferring ||
            t.state == TransferState.queued ||
            t.state == TransferState.verifying ||
            t.state == TransferState.awaitingApproval ||
            t.state == TransferState.paused)
        .toList(growable: false);
    state = state.copyWith(transfers: remaining);
  }

  Future<void> retryTransfer(String id) async {
    final target = state.transfers.where((t) => t.id == id).firstOrNull;
    if (target == null || target.sourcePath == null) return;
    if (target.isUpload) {
      await uploadLocalFileToPc(File(target.sourcePath!), target.fileName);
    } else {
      await downloadPcFile(
        MockFile(
          id: target.sourcePath!,
          name: target.fileName,
          type: inferFileType(target.fileName),
          size: target.totalSize,
          sizeBytes: target.totalBytes,
          modified: 'Now',
          path: target.sourcePath!,
        ),
        expectedSha256: target.expectedSha256,
        offerId: target.offerId,
      );
    }
  }

  // ── Pipelined Chunked Transfer Engine (PC <-> Phone + SHA-256) ────────────

  Future<bool> _waitWhilePausedOrCheckCancelled(String id) async {
    if (_cancelledTransfers.remove(id)) return true;
    while (_pausedTransfers.contains(id)) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (_cancelledTransfers.remove(id)) return true;
    }
    return false;
  }

  Future<String> _computeLocalFileSha256Hex(File file) async {
    final bytes = await file.readAsBytes();
    final digest = await crypto_pkg.Sha256().hash(bytes);
    return digest.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<String?> downloadPcFile(
    MockFile file, {
    String? transferIdOverride,
    String? expectedSha256,
    String? offerId,
  }) async {
    final id = transferIdOverride ??
        'dl_${ref.read(clockProvider).now().millisecondsSinceEpoch}';
    final total = file.sizeBytes;
    final initial = MockTransfer(
      id: id,
      fileName: file.name,
      isUpload: false,
      totalSize: file.size,
      totalBytes: total,
      progress: 0.0,
      speed: 'Starting…',
      state: TransferState.transferring,
      sourcePath: file.path,
      expectedSha256: expectedSha256,
      offerId: offerId,
    );

    final existingIdx = state.transfers.indexWhere((t) => t.id == id);
    if (existingIdx >= 0) {
      _updateTransfer(
        id,
        progress: 0.0,
        speed: 'Starting…',
        bytesPerSec: 0,
        state: TransferState.transferring,
        clearErrorMessage: true,
      );
    } else {
      state = state.copyWith(transfers: [initial, ...state.transfers]);
    }

    try {
      final dir = await _resolveLocalDownloadsDir();
      final outFile = await _uniqueLocalFile(dir, file.name);
      final sink = outFile.openWrite();
      final net = ref.read(networkServiceProvider.notifier);
      final meter = _SpeedMeter();
      var transferredBytes = 0;

      if (total == 0) {
        final b64 = await net.sendQuery(
          'FILE:GET:${file.path}',
          timeout: const Duration(seconds: 20),
        );
        if (b64 != null && b64.isNotEmpty) {
          final raw = base64Decode(b64);
          sink.add(raw);
          transferredBytes = raw.length;
          meter.record(raw.length);
        }
      } else {
        final chunkCount = (total + _chunkSize - 1) ~/ _chunkSize;
        final readyChunks = <int, Uint8List>{};
        var nextDispatchIdx = 0;
        var nextWriteIdx = 0;
        var failed = false;
        var cancelled = false;
        String? failureMsg;

        Future<void> worker() async {
          while (!failed && !cancelled) {
            if (await _waitWhilePausedOrCheckCancelled(id)) {
              cancelled = true;
              return;
            }
            if (nextDispatchIdx >= chunkCount) return;
            final idx = nextDispatchIdx++;
            final offset = idx * _chunkSize;
            final len = math.min(_chunkSize, total - offset);

            final b64 = await net.sendQuery(
              'FILE:GETCHUNK:${file.path}|$offset|$len',
              timeout: const Duration(seconds: 20),
            );
            if (b64 == null || b64.isEmpty) {
              failed = true;
              failureMsg ??= 'Chunk $idx read failed';
              return;
            }

            final bytes = base64Decode(b64);
            if (bytes.isEmpty) {
              failed = true;
              failureMsg ??= 'Empty chunk $idx received';
              return;
            }

            readyChunks[idx] = bytes;
            transferredBytes += bytes.length;
            final sample = meter.record(bytes.length);

            while (readyChunks.containsKey(nextWriteIdx)) {
              sink.add(readyChunks.remove(nextWriteIdx)!);
              nextWriteIdx++;
            }

            _updateTransfer(
              id,
              progress: (transferredBytes / total).clamp(0.0, 1.0),
              speed: FilesState.formatSpeed(sample.liveBps),
              bytesPerSec: sample.liveBps,
              peakBytesPerSec: sample.peakBps,
              peakSpeed: FilesState.formatSpeed(sample.peakBps),
            );
          }
        }

        final workers = List.generate(
          math.min(_pipelineDepth, chunkCount),
          (_) => worker(),
        );
        await Future.wait(workers);

        if (cancelled) {
          await sink.close();
          if (await outFile.exists()) await outFile.delete();
          _updateTransfer(
            id,
            speed: 'Cancelled',
            bytesPerSec: 0,
            state: TransferState.cancelled,
          );
          if (offerId != null) {
            unawaited(net.sendQuery('FILE:TRANSFER_ACK:$offerId|CANCELLED|0|0|0'));
          }
          return null;
        }
        if (failed) {
          await sink.close();
          if (await outFile.exists()) await outFile.delete();
          _updateTransfer(
            id,
            bytesPerSec: 0,
            state: TransferState.failed,
            errorMessage: failureMsg ?? 'Download failed',
          );
          if (offerId != null) {
            unawaited(net.sendQuery('FILE:TRANSFER_ACK:$offerId|FAILED|0|0|0'));
          }
          return null;
        }
      }

      await sink.flush();
      await sink.close();

      // End-to-end SHA-256 verification
      var verified = false;
      final expectedHex = (expectedSha256 != null && expectedSha256.length == 64)
          ? expectedSha256.toLowerCase()
          : (await net.sendQuery('FILE:HASH:${file.path}'))?.trim().toLowerCase();

      if (expectedHex != null && expectedHex.length == 64) {
        _updateTransfer(id, speed: 'Verifying SHA-256…', state: TransferState.verifying);
        final actualHex = await _computeLocalFileSha256Hex(outFile);
        if (actualHex != expectedHex) {
          if (await outFile.exists()) await outFile.delete();
          _updateTransfer(
            id,
            bytesPerSec: 0,
            state: TransferState.failed,
            errorMessage: 'SHA-256 checksum mismatch',
          );
          if (offerId != null) {
            unawaited(net.sendQuery('FILE:TRANSFER_ACK:$offerId|FAILED|0|0|0'));
          }
          return null;
        }
        verified = true;
      }

      final finalStats = meter.finish(math.max(transferredBytes, total));
      _updateTransfer(
        id,
        progress: 1.0,
        speed: 'Avg ${FilesState.formatSpeed(finalStats.avgBps)}',
        bytesPerSec: 0,
        peakBytesPerSec: finalStats.peakBps,
        peakSpeed: FilesState.formatSpeed(finalStats.peakBps),
        checksumVerified: verified,
        state: TransferState.completed,
        savedPath: outFile.path,
      );
      if (offerId != null) {
        unawaited(
          net.sendQuery(
            'FILE:TRANSFER_ACK:$offerId|COMPLETED|${math.max(transferredBytes, total)}|${finalStats.avgBps.toStringAsFixed(0)}|${finalStats.peakBps.toStringAsFixed(0)}',
          ),
        );
      }
      unawaited(_loadPhoneDownloads());
      return outFile.path;
    } catch (e) {
      _updateTransfer(
        id,
        bytesPerSec: 0,
        state: TransferState.failed,
        errorMessage: '$e',
      );
      if (offerId != null) {
        unawaited(
          ref
              .read(networkServiceProvider.notifier)
              .sendQuery('FILE:TRANSFER_ACK:$offerId|FAILED|0|0|0'),
        );
      }
      return null;
    }
  }

  Future<bool> uploadLocalFileToPc(File localFile, String fileName) async {
    final net = ref.read(networkServiceProvider.notifier);
    var targetDir = currentPcDirectoryPath ?? state.pcInboxPath;
    if (targetDir == null || targetDir.isEmpty) {
      final inboxRsp = await net.sendQuery('FILE:INBOX');
      if (inboxRsp != null && inboxRsp.trim().isNotEmpty) {
        targetDir = inboxRsp.trim();
        state = state.copyWith(pcInboxPath: targetDir);
      }
    }
    if (targetDir == null || targetDir.isEmpty) return false;

    final destPath = targetDir.endsWith('\\') ? '$targetDir$fileName' : '$targetDir\\$fileName';
    final total = await localFile.length();
    final id = 'ul_${ref.read(clockProvider).now().millisecondsSinceEpoch}';

    final initial = MockTransfer(
      id: id,
      fileName: fileName,
      isUpload: true,
      totalSize: formatBytes(total),
      totalBytes: total,
      progress: 0.0,
      speed: 'Hashing & Starting…',
      state: TransferState.transferring,
      sourcePath: localFile.path,
    );
    state = state.copyWith(transfers: [initial, ...state.transfers]);

    try {
      final localShaHex = await _computeLocalFileSha256Hex(localFile);
      final raf = await localFile.open(mode: FileMode.read);
      final meter = _SpeedMeter();
      var uploadedBytes = 0;

      Future<Uint8List> readSlice(int offset, int len) async {
        await raf.setPosition(offset);
        return await raf.read(len);
      }

      if (total == 0) {
        final rsp = await net.sendQuery(
          'FILE:PUTCHUNK:$destPath|0|1|',
          timeout: const Duration(seconds: 20),
        );
        await raf.close();
        if (rsp != 'OK') {
          _updateTransfer(
            id,
            bytesPerSec: 0,
            state: TransferState.failed,
            errorMessage: rsp ?? 'Upload failed',
          );
          return false;
        }
      } else {
        final chunkCount = (total + _chunkSize - 1) ~/ _chunkSize;
        var resumeStartIdx = 0;

        if (ref.read(settingsViewModelProvider).autoResumeTransfers && chunkCount > 1) {
          final partRsp = await net.sendQuery('FILE:PARTSIZE:$destPath');
          final partBytes = int.tryParse(partRsp?.trim() ?? '0') ?? 0;
          if (partBytes >= _chunkSize && partBytes < total) {
            resumeStartIdx = partBytes ~/ _chunkSize;
            uploadedBytes = resumeStartIdx * _chunkSize;
          }
        }

        if (resumeStartIdx == 0) {
          final firstLen = math.min(_chunkSize, total);
          final firstBytes = await readSlice(0, firstLen);
          final firstRsp = await net.sendQuery(
            'FILE:PUTCHUNK:$destPath|0|0|${base64Encode(firstBytes)}',
            timeout: const Duration(seconds: 20),
          );
          if (firstRsp != 'OK') {
            await raf.close();
            _updateTransfer(
              id,
              bytesPerSec: 0,
              state: TransferState.failed,
              errorMessage: firstRsp ?? 'Upload failed',
            );
            return false;
          }
          uploadedBytes += firstBytes.length;
          final firstSample = meter.record(firstBytes.length);
          _updateTransfer(
            id,
            progress: (uploadedBytes / total).clamp(0.0, 1.0),
            speed: FilesState.formatSpeed(firstSample.liveBps),
            bytesPerSec: firstSample.liveBps,
            peakBytesPerSec: firstSample.peakBps,
            peakSpeed: FilesState.formatSpeed(firstSample.peakBps),
          );
          resumeStartIdx = 1;
        }

        if (resumeStartIdx < chunkCount) {
          var nextIdx = resumeStartIdx;
          var failed = false;
          var cancelled = false;
          String? errMsg;
          Future<Uint8List> readQueue = Future.value(Uint8List(0));

          Future<Uint8List> readQueued(int off, int len) {
            final next = readQueue.then((_) => readSlice(off, len));
            readQueue = next;
            return next;
          }

          Future<void> worker() async {
            while (!failed && !cancelled) {
              if (await _waitWhilePausedOrCheckCancelled(id)) {
                cancelled = true;
                return;
              }
              if (nextIdx >= chunkCount) return;
              final idx = nextIdx++;
              final off = idx * _chunkSize;
              final len = math.min(_chunkSize, total - off);
              final bytes = await readQueued(off, len);
              final rsp = await net.sendQuery(
                'FILE:PUTCHUNK:$destPath|$off|0|${base64Encode(bytes)}',
                timeout: const Duration(seconds: 20),
              );
              if (rsp != 'OK') {
                failed = true;
                errMsg ??= rsp ?? 'Chunk $idx upload failed';
                return;
              }
              uploadedBytes += bytes.length;
              final sample = meter.record(bytes.length);
              _updateTransfer(
                id,
                progress: (uploadedBytes / total).clamp(0.0, 1.0),
                speed: FilesState.formatSpeed(sample.liveBps),
                bytesPerSec: sample.liveBps,
                peakBytesPerSec: sample.peakBps,
                peakSpeed: FilesState.formatSpeed(sample.peakBps),
              );
            }
          }

          final remainingChunks = chunkCount - resumeStartIdx;
          final workers = List.generate(
            math.min(_pipelineDepth, remainingChunks),
            (_) => worker(),
          );
          await Future.wait(workers);

          if (cancelled) {
            await raf.close();
            _updateTransfer(
              id,
              speed: 'Cancelled',
              bytesPerSec: 0,
              state: TransferState.cancelled,
            );
            return false;
          }
          if (failed) {
            await raf.close();
            _updateTransfer(
              id,
              bytesPerSec: 0,
              state: TransferState.failed,
              errorMessage: errMsg ?? 'Upload failed',
            );
            return false;
          }
        }

        await raf.close();

        // Commit atomically on PC with SHA-256 verification
        _updateTransfer(id, speed: 'Verifying SHA-256…', state: TransferState.verifying);
        final commitRsp = await net.sendQuery(
          'FILE:PUTDONE:$destPath|$localShaHex',
          timeout: const Duration(seconds: 20),
        );
        if (commitRsp != 'OK') {
          _updateTransfer(
            id,
            bytesPerSec: 0,
            state: TransferState.failed,
            errorMessage: commitRsp ?? 'SHA-256 verification failed',
          );
          return false;
        }
      }

      final finalStats = meter.finish(math.max(uploadedBytes, total));
      _updateTransfer(
        id,
        progress: 1.0,
        speed: 'Avg ${FilesState.formatSpeed(finalStats.avgBps)}',
        bytesPerSec: 0,
        peakBytesPerSec: finalStats.peakBps,
        peakSpeed: FilesState.formatSpeed(finalStats.peakBps),
        checksumVerified: true,
        state: TransferState.completed,
      );
      if (state.breadcrumbs.length > 1) {
        unawaited(_loadPcDirectory(state.breadcrumbs));
      }
      return true;
    } catch (e) {
      _updateTransfer(
        id,
        bytesPerSec: 0,
        state: TransferState.failed,
        errorMessage: '$e',
      );
      return false;
    }
  }

  void pauseTransfer(String id) {
    _pausedTransfers.add(id);
    _updateTransfer(id, bytesPerSec: 0, speed: 'Paused', state: TransferState.paused);
  }

  void resumeTransfer(String id) {
    _pausedTransfers.remove(id);
    _updateTransfer(id, speed: 'Resuming…', state: TransferState.transferring);
  }

  void cancelTransfer(String id) {
    _pausedTransfers.remove(id);
    _cancelledTransfers.add(id);
    _updateTransfer(id, bytesPerSec: 0, speed: 'Cancelled', state: TransferState.cancelled);
  }

  void _updateTransfer(
    String id, {
    double? progress,
    String? speed,
    double? bytesPerSec,
    double? peakBytesPerSec,
    String? peakSpeed,
    TransferState? state,
    bool? checksumVerified,
    String? savedPath,
    String? errorMessage,
    bool clearErrorMessage = false,
  }) {
    final updated = this.state.transfers
        .map((t) => t.id == id
            ? t.copyWith(
                progress: progress,
                speed: speed,
                bytesPerSec: bytesPerSec,
                peakBytesPerSec: peakBytesPerSec,
                peakSpeed: peakSpeed,
                state: state,
                checksumVerified: checksumVerified,
                savedPath: savedPath,
                errorMessage: errorMessage,
                clearErrorMessage: clearErrorMessage,
              )
            : t)
        .toList(growable: false);
    this.state = this.state.copyWith(transfers: updated);
  }
}

class _SpeedMeter {
  final Stopwatch _totalSw = Stopwatch()..start();
  final Stopwatch _windowSw = Stopwatch()..start();
  int _windowBytes = 0;
  double _emaBps = 0;
  double _peakBps = 0;

  ({double liveBps, double peakBps}) record(int addedBytes) {
    _windowBytes += addedBytes;
    final totalMs = math.max(1, _totalSw.elapsedMilliseconds);
    final winMs = _windowSw.elapsedMilliseconds;

    if (winMs >= 120) {
      final instant = (_windowBytes * 1000.0) / winMs;
      _emaBps = _emaBps == 0 ? instant : (_emaBps * 0.45 + instant * 0.55);
      _windowBytes = 0;
      _windowSw.reset();
    } else if (_emaBps == 0) {
      _emaBps = (_windowBytes * 1000.0) / totalMs;
    }

    if (_emaBps > _peakBps) {
      _peakBps = _emaBps;
    }
    return (liveBps: _emaBps, peakBps: _peakBps);
  }

  ({double avgBps, double peakBps}) finish(int totalBytes) {
    _totalSw.stop();
    final sec = math.max(0.001, _totalSw.elapsedMilliseconds / 1000.0);
    final avgBps = totalBytes / sec;
    if (avgBps > _peakBps) _peakBps = avgBps;
    return (avgBps: avgBps, peakBps: _peakBps);
  }
}

final filesViewModelProvider =
    NotifierProvider<FilesViewModel, FilesState>(FilesViewModel.new);
