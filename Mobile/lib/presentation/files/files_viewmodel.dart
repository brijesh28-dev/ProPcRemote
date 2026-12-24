import 'dart:async';
import 'dart:convert';
import '../../core/services/android_upload.dart';
import '../../data/repositories/upload_stream.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/protocol/remote_result.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/network_service.dart';
import '../../data/repositories/pc_file_repository.dart';
import '../../data/repositories/phone_file_repository.dart';
import '../../data/repositories/transfer_queue_service.dart';
import '../settings/settings_viewmodel.dart';

export '../../data/repositories/phone_file_repository.dart' show computeFileSha256Hex;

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
class RemoteFileEntry {
  final String id;
  final String name;
  final FileType type;
  final String size;
  final int sizeBytes;
  final String modified;
  final String path;
  final String? displayPath;
  final bool isFavorite;

  const RemoteFileEntry({
    required this.id,
    required this.name,
    required this.type,
    required this.size,
    this.sizeBytes = 0,
    required this.modified,
    required this.path,
    this.displayPath,
    this.isFavorite = false,
  });

  RemoteFileEntry copyWith({
    String? name,
    FileType? type,
    String? path,
    String? displayPath,
    bool? isFavorite,
  }) {
    return RemoteFileEntry(
      id: path ?? id,
      name: name ?? this.name,
      type: type ?? this.type,
      size: size,
      sizeBytes: sizeBytes,
      modified: modified,
      path: path ?? this.path,
      displayPath: displayPath ?? this.displayPath,
      isFavorite: isFavorite ?? this.isFavorite,
    );
  }
}

@immutable
class DriveVolume {
  final String letter;
  final String name;
  final String totalCapacity;
  final String freeCapacity;
  final double usagePercent;

  const DriveVolume(this.letter, this.name, this.totalCapacity, this.freeCapacity, this.usagePercent);
}

@immutable
class FileTransferItem {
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
  final String? destPath;
  final String? pcId;
  final String? expectedSha256;
  final String? offerId;
  final String? savedPath;
  final String? savedDisplayPath;
  final String? partialPath;
  final String? errorMessage;

  const FileTransferItem({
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
    this.destPath,
    this.pcId,
    this.expectedSha256,
    this.offerId,
    this.savedPath,
    this.savedDisplayPath,
    this.partialPath,
    this.errorMessage,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'fileName': fileName,
        'isUpload': isUpload,
        'totalSize': totalSize,
        'totalBytes': totalBytes,
        'progress': progress,
        'sourcePath': sourcePath,
        'destPath': destPath,
        'pcId': pcId,
        'expectedSha256': expectedSha256,
        'offerId': offerId,
        'partialPath': partialPath,
        'state': state.name,
      };

  static FileTransferItem? fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String?;
    final fileName = json['fileName'] as String?;
    if (id == null || fileName == null) return null;
    final stateName = json['state'] as String? ?? 'failed';
    final parsedState = TransferState.values.where((s) => s.name == stateName).firstOrNull ??
        TransferState.failed;
    return FileTransferItem(
      id: id,
      fileName: fileName,
      isUpload: json['isUpload'] as bool? ?? false,
      totalSize: json['totalSize'] as String? ?? '--',
      totalBytes: (json['totalBytes'] as num?)?.toInt() ?? 0,
      progress: (json['progress'] as num?)?.toDouble() ?? 0.0,
      speed: 'Interrupted — tap Retry',
      state: parsedState == TransferState.transferring || parsedState == TransferState.verifying
          ? TransferState.failed
          : parsedState,
      sourcePath: json['sourcePath'] as String?,
      destPath: json['destPath'] as String?,
      pcId: json['pcId'] as String?,
      expectedSha256: json['expectedSha256'] as String?,
      offerId: json['offerId'] as String?,
      partialPath: json['partialPath'] as String?,
      errorMessage: 'Interrupted',
    );
  }

  FileTransferItem copyWith({
    String? fileName,
    String? totalSize,
    int? totalBytes,
    double? progress,
    String? speed,
    double? bytesPerSec,
    double? peakBytesPerSec,
    String? peakSpeed,
    TransferState? state,
    bool? checksumVerified,
    String? destPath,
    String? pcId,
    String? savedPath,
    String? savedDisplayPath,
    String? partialPath,
    bool clearPartialPath = false,
    String? errorMessage,
    bool clearErrorMessage = false,
  }) {
    return FileTransferItem(
      id: id,
      fileName: fileName ?? this.fileName,
      isUpload: isUpload,
      totalSize: totalSize ?? this.totalSize,
      totalBytes: totalBytes ?? this.totalBytes,
      progress: progress ?? this.progress,
      speed: speed ?? this.speed,
      bytesPerSec: bytesPerSec ?? this.bytesPerSec,
      peakBytesPerSec: peakBytesPerSec ?? this.peakBytesPerSec,
      peakSpeed: peakSpeed ?? this.peakSpeed,
      state: state ?? this.state,
      checksumVerified: checksumVerified ?? this.checksumVerified,
      sourcePath: sourcePath,
      destPath: destPath ?? this.destPath,
      pcId: pcId ?? this.pcId,
      expectedSha256: expectedSha256,
      offerId: offerId,
      savedPath: savedPath ?? this.savedPath,
      savedDisplayPath: savedDisplayPath ?? this.savedDisplayPath,
      partialPath: clearPartialPath ? null : (partialPath ?? this.partialPath),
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
  final List<DriveVolume> drives;
  final List<PcQuickFolder> quickFolders;
  final String? pcInboxPath;
  final List<RemoteFileEntry> currentFolderFiles;
  final List<RemoteFileEntry> phoneFiles;
  final List<RemoteFileEntry> recentFiles;
  final Set<String> favoritePaths;
  final List<FileTransferItem> transfers;
  final String? directoryError;
  final String? phoneError;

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
    this.directoryError,
    this.phoneError,
  });

  List<RemoteFileEntry> get filteredFiles {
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
    List<DriveVolume>? drives,
    List<PcQuickFolder>? quickFolders,
    String? pcInboxPath,
    bool clearPcInboxPath = false,
    List<RemoteFileEntry>? currentFolderFiles,
    List<RemoteFileEntry>? phoneFiles,
    List<RemoteFileEntry>? recentFiles,
    Set<String>? favoritePaths,
    List<FileTransferItem>? transfers,
    String? directoryError,
    bool clearDirectoryError = false,
    String? phoneError,
    bool clearPhoneError = false,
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
      pcInboxPath: clearPcInboxPath ? null : (pcInboxPath ?? this.pcInboxPath),
      currentFolderFiles: currentFolderFiles ?? this.currentFolderFiles,
      phoneFiles: phoneFiles ?? this.phoneFiles,
      recentFiles: recentFiles ?? this.recentFiles,
      favoritePaths: favoritePaths ?? this.favoritePaths,
      transfers: transfers ?? this.transfers,
      directoryError: clearDirectoryError ? null : (directoryError ?? this.directoryError),
      phoneError: clearPhoneError ? null : (phoneError ?? this.phoneError),
    );
  }
}

/// Thin ViewModel managing file browser & transfer UI state, delegating I/O
/// to [PcFileRepository], [PhoneFileRepository], and [TransferQueueService].
class FilesViewModel extends Notifier<FilesState> {
  static const _favPrefKey = 'files_favorite_paths';
  static const _resumablePrefKey = 'files_resumable_transfers';

  PhoneFileRepository? _phoneRepoInstance;
  PhoneFileRepository get _phoneRepo =>
      _phoneRepoInstance ??= PhoneFileRepository(
        publicDownloadsPort: ref.read(publicDownloadsPortProvider),
      );
  TransferQueueService? _transferEngineInstance;
  TransferQueueService get _transferEngine =>
      _transferEngineInstance ??= TransferQueueService(phoneRepo: _phoneRepo);

  final Set<String> _pausedTransfers = {};
  final Map<String, IncomingFileOffer> _pendingOffers = {};
  final Map<String, int> _lastProgressEmitMs = {};
  StreamSubscription<IncomingFileOffer>? _offerSub;
  StreamSubscription<String>? _cancelOfferSub;
  List<String> _lastPcBreadcrumbs = const ['PC'];
  int _transferSeq = 0;
  int _dirRequestToken = 0;
  String? _lastConnectedPcId;

  String? _currentPcIdentity([NetworkState? net]) {
    final s = net ?? ref.read<NetworkState>(networkServiceProvider);
    final pub = s.trustedPcPubB64;
    if (pub != null && pub.isNotEmpty) return pub;
    final host = s.connectedHost;
    if (host != null && host.isNotEmpty) return host;
    return s.connectedIp;
  }

  String _nextTransferId(String prefix) {
    final ms = ref.read(clockProvider).now().millisecondsSinceEpoch;
    return '${prefix}_${ms}_${++_transferSeq}';
  }

  PcFileRepository get _pcRepo => PcFileRepository(
        sendQuery: ref.read(networkServiceProvider.notifier).sendQuery,
      );

  @visibleForTesting
  void setDownloadsDirOverrideForTest(Object dirOrPath) =>
      _phoneRepo.setDownloadsDirOverride(dirOrPath);

  @visibleForTesting
  void setStagingDirOverrideForTest(Object dirOrPath) =>
      _phoneRepo.setStagingDirOverride(dirOrPath);

  @visibleForTesting
  void seedTransfersForTest(List<FileTransferItem> list) =>
      state = state.copyWith(transfers: list);

  @visibleForTesting
  void seedFilesForTest(List<RemoteFileEntry> files) =>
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

    ref.listen(settingsViewModelProvider.select((s) => s.autoResumeTransfers), (prev, next) {
      if (prev == true && !next) {
        _persistResumableTransfers();
      }
    });

    ref.listen(networkServiceProvider, (prev, next) {
      final connectionChanged = prev?.isConnected != next.isConnected;
      final nextPcId = next.isConnected ? _currentPcIdentity(next) : null;
      final switchedPc = next.isConnected &&
          _lastConnectedPcId != null &&
          nextPcId != null &&
          nextPcId != _lastConnectedPcId;

      if (switchedPc) {
        // M03: clear PC-specific state immediately when switching hosts.
        _dirRequestToken++;
        _lastPcBreadcrumbs = const ['PC'];
        state = state.copyWith(
          isConnected: true,
          connectedHost: next.connectedHost ?? 'Windows PC',
          breadcrumbs: const ['PC'],
          currentFolderFiles: const [],
          drives: const [],
          quickFolders: const [],
          recentFiles: const [],
          clearPcInboxPath: true,
          clearDirectoryError: true,
          isLoadingFolder: false,
          isMultiSelect: false,
          selectedFileIds: const {},
        );
      } else if (connectionChanged || prev?.connectedHost != next.connectedHost) {
        if (!next.isConnected) {
          _dirRequestToken++;
          state = state.copyWith(
            isConnected: false,
            connectedHost: next.connectedHost ?? 'Windows PC',
            isLoadingFolder: false,
            isMultiSelect: false,
            selectedFileIds: const {},
          );
        } else {
          state = state.copyWith(
            isConnected: next.isConnected,
            connectedHost: next.connectedHost ?? 'Windows PC',
          );
        }
      }
      if (next.isConnected && (connectionChanged || switchedPc)) {
        _lastConnectedPcId = nextPcId;
        unawaited(_loadPcQuickAndInbox());
        if (ref.read(settingsViewModelProvider).autoResumeTransfers) {
          unawaited(_autoResumeInterruptedTransfers());
        }
      }
      if (!identical(prev?.telemetry, next.telemetry) &&
          next.telemetry != null && next.telemetry!.drives.isNotEmpty) {
        final newDrives = next.telemetry!.drives
            .map((d) => DriveVolume(
                  d.letter,
                  d.label,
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
    final autoResume = ref.read(settingsViewModelProvider).autoResumeTransfers;
    final restoredTransfers = autoResume ? _readPersistedTransfers(prefs) : const <FileTransferItem>[];
    if (AndroidUpload.available) {
      final keep = restoredTransfers.map((t) => t.sourcePath).whereType<String>().toList();
      unawaited(AndroidUpload.clearCache(keep).then<void>((_) {}, onError: (_) {}));
    }
    if (!autoResume) {
      unawaited(prefs.remove(_resumablePrefKey));
    }
    final netState = ref.read(networkServiceProvider);
    _lastConnectedPcId = netState.isConnected ? _currentPcIdentity(netState) : null;
    final initialDrives = netState.telemetry?.drives
            .map((d) => DriveVolume(
                  d.letter,
                  d.label,
                  '${d.totalGb.toStringAsFixed(1)} GB',
                  '${d.freeGb.toStringAsFixed(1)} GB free',
                  d.usedPercent,
                ))
            .toList(growable: false) ??
        const <DriveVolume>[];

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
      transfers: restoredTransfers,
    );
  }

  List<FileTransferItem> _readPersistedTransfers(dynamic prefs) {
    try {
      final raw = prefs.getString(_resumablePrefKey) as String?;
      if (raw == null || raw.isEmpty) return const [];
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(FileTransferItem.fromJson)
          .whereType<FileTransferItem>()
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  void _persistResumableTransfers() {
    if (!ref.mounted) return;
    final prefs = ref.read(sharedPreferencesProvider);
    if (!ref.read(settingsViewModelProvider).autoResumeTransfers) {
      unawaited(prefs.remove(_resumablePrefKey));
      return;
    }
    final keep = state.transfers
        .where((t) =>
            t.state == TransferState.failed ||
            t.state == TransferState.paused ||
            t.state == TransferState.transferring)
        .map((t) => t.toJson())
        .toList(growable: false);
    if (keep.isEmpty) {
      unawaited(prefs.remove(_resumablePrefKey));
    } else {
      unawaited(prefs.setString(_resumablePrefKey, jsonEncode(keep)));
    }
  }

  Future<void> _autoResumeInterruptedTransfers() async {
    final activePcId = _currentPcIdentity();
    final interrupted = state.transfers
        .where((t) =>
            t.state == TransferState.failed &&
            t.sourcePath != null &&
            (t.partialPath != null || t.isUpload) &&
            (t.pcId == null || t.pcId == activePcId))
        .toList(growable: false);
    for (final item in interrupted) {
      if (!ref.mounted || !state.isConnected) break;
      await retryTransfer(item.id);
    }
  }

  Future<void> _loadPcQuickAndInbox() async {
    try {
      final inboxRes = await _pcRepo.fetchInboxPath();
      final quickList = await _pcRepo.fetchQuickFolders();
      if (!ref.mounted) return;

      state = state.copyWith(
        pcInboxPath: inboxRes is RemoteSuccess<String> ? inboxRes.value : null,
        quickFolders: quickList,
      );
    } catch (_) {}
  }

  void setTab(FilesTab tab) {
    final targetCrumbs = switch (tab) {
      FilesTab.pc => _lastPcBreadcrumbs,
      FilesTab.phone => const ['Phone'],
      FilesTab.transfers => state.breadcrumbs,
    };
    state = state.copyWith(
      currentTab: tab,
      breadcrumbs: targetCrumbs,
      currentFolderFiles: (tab == FilesTab.pc && targetCrumbs.length <= 1)
          ? const []
          : state.currentFolderFiles,
      isMultiSelect: false,
      selectedFileIds: const {},
      searchQuery: '',
    );
    if (tab == FilesTab.phone) {
      unawaited(_loadPhoneDownloads());
    } else if (tab == FilesTab.pc && state.isConnected) {
      if (targetCrumbs.length > 1) {
        unawaited(_loadPcDirectory(targetCrumbs));
      } else {
        unawaited(_loadPcQuickAndInbox());
      }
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
    final crumbs = state.breadcrumbs.firstOrNull == 'PC'
        ? state.breadcrumbs
        : (state.currentTab == FilesTab.transfers ? _lastPcBreadcrumbs : const ['PC']);
    if (crumbs.length <= 1) return null;
    final segments = crumbs.sublist(1);
    return segments.length == 1 ? '${segments.first}\\' : segments.join('\\');
  }

  void openDrive(String letter) {
    final normalized = letter.endsWith(':') ? letter : '$letter:';
    final crumbs = ['PC', normalized];
    _lastPcBreadcrumbs = crumbs;
    state = state.copyWith(
      currentTab: FilesTab.pc,
      breadcrumbs: crumbs,
      isMultiSelect: false,
      selectedFileIds: const {},
    );
    unawaited(_loadPcDirectory(crumbs));
  }

  void openQuickFolder(PcQuickFolder folder) {
    final cleaned = folder.path.replaceAll('/', '\\').trim();
    if (cleaned.isEmpty) return;
    final segments = cleaned.split('\\').where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return;
    final crumbs = ['PC', ...segments];
    _lastPcBreadcrumbs = crumbs;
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
    _lastPcBreadcrumbs = nextCrumbs;
    state = state.copyWith(
      breadcrumbs: nextCrumbs,
      isMultiSelect: false,
      selectedFileIds: const {},
    );
    unawaited(_loadPcDirectory(nextCrumbs));
  }

  void navigateToBreadcrumb(int index) {
    if (index <= 0) {
      _dirRequestToken++;
      _lastPcBreadcrumbs = const ['PC'];
      state = state.copyWith(
        breadcrumbs: const ['PC'],
        currentFolderFiles: const [],
        clearDirectoryError: true,
        isLoadingFolder: false,
        isMultiSelect: false,
        selectedFileIds: const {},
      );
      return;
    }
    final nextCrumbs = state.breadcrumbs.sublist(0, index + 1);
    _lastPcBreadcrumbs = nextCrumbs;
    state = state.copyWith(
      breadcrumbs: nextCrumbs,
      clearDirectoryError: true,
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
    final token = ++_dirRequestToken;
    final segments = crumbs.sublist(1);
    final pcPath = segments.length == 1 ? '${segments.first}\\' : segments.join('\\');
    state = state.copyWith(isLoadingFolder: true, clearDirectoryError: true);

    final res = await _pcRepo.listDirectory(pcPath, favoritePaths: state.favoritePaths);
    if (!ref.mounted || token != _dirRequestToken) return;
    if (res is RemoteSuccess<List<RemoteFileDto>>) {
      final entries = res.value
          .map((d) => RemoteFileEntry(
                id: d.path,
                name: d.name,
                type: d.isFolder ? FileType.folder : inferFileType(d.name),
                size: d.isFolder ? '--' : formatBytes(d.sizeBytes),
                sizeBytes: d.sizeBytes,
                modified: d.modified,
                path: d.path,
                isFavorite: d.isFavorite,
              ))
          .toList(growable: false);
      state = state.copyWith(
        currentFolderFiles: entries,
        isLoadingFolder: false,
        clearDirectoryError: true,
      );
    } else {
      final code = res.failureOrNull?.wireCode ?? 'Directory unavailable';
      state = state.copyWith(
        currentFolderFiles: const [],
        isLoadingFolder: false,
        directoryError: code,
      );
    }
  }

  Future<void> _loadPhoneDownloads() async {
    try {
      final list = await _phoneRepo.listDownloads();
      if (!ref.mounted) return;
      final entries = list
          .map((d) => RemoteFileEntry(
                id: d.path,
                name: d.name,
                type: inferFileType(d.name),
                size: formatBytes(d.sizeBytes),
                sizeBytes: d.sizeBytes,
                modified: d.modified,
                path: d.path,
                displayPath: d.displayPath,
              ))
          .toList(growable: false);
      state = state.copyWith(phoneFiles: entries, clearPhoneError: true);
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(phoneError: 'Failed to refresh phone Downloads: $e');
    }
  }

  Future<bool> localFileExists(String path) => _phoneRepo.fileExists(path);
  Future<int> localFileLength(String path) => _phoneRepo.fileLength(path);
  Future<Uint8List> readLocalFileBytes(String path) => _phoneRepo.readBytes(path);
  Future<String> readLocalFileText(String path) => _phoneRepo.readText(path);

  Future<bool> openLocalFileWithSystem(String path) =>
      ref.read(localFileOpenerProvider).openFile(path);

  Future<bool> openPublicDownloadsFolder() =>
      _phoneRepo.openPublicDownloadsFolder();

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

  Future<String?> deleteSelected() async {
    if (state.currentTab == FilesTab.phone) {
      final selectedSet = Set<String>.from(state.selectedFileIds);
      final nameById = {for (final f in state.phoneFiles) f.id: f.name};
      final failedPaths = await _phoneRepo.deleteFiles(selectedSet);
      if (!ref.mounted) return null;
      cancelSelection();
      if (failedPaths.isNotEmpty) {
        final failedNames = failedPaths
            .map((p) => nameById[p] ?? p.split(RegExp(r'[/\\]')).last)
            .toList(growable: false);
        final succeeded = selectedSet.difference(failedPaths.toSet());
        if (succeeded.isNotEmpty) {
          state = state.copyWith(
            phoneFiles: state.phoneFiles
                .where((f) => !succeeded.contains(f.id))
                .toList(growable: false),
          );
        }
        unawaited(_loadPhoneDownloads());
        return 'Failed to delete: ${failedNames.join(', ')}';
      }
      unawaited(_loadPhoneDownloads());
      return null;
    }

    final toDelete = state.currentFolderFiles
        .where((f) => state.selectedFileIds.contains(f.id))
        .toList();
    final deletedIds = <String>{};
    String? firstError;
    for (final f in toDelete) {
      final res = await _pcRepo.deleteFile(f.path);
      if (res is RemoteSuccess<void>) {
        deletedIds.add(f.id);
      } else {
        firstError ??= res.failureOrNull?.wireCode ?? 'Delete failed';
      }
    }
    if (!ref.mounted) return firstError;
    final remaining = state.currentFolderFiles
        .where((f) => !deletedIds.contains(f.id))
        .toList(growable: false);
    state = state.copyWith(
      currentFolderFiles: remaining,
      isMultiSelect: false,
      selectedFileIds: const {},
    );
    return firstError;
  }

  Future<bool> renameFile(String id, String newName) async {
    final cleanName = newName.trim();
    if (cleanName.isEmpty ||
        cleanName.contains('\\') ||
        cleanName.contains('/') ||
        cleanName.contains('|')) {
      return false;
    }
    final idx = state.currentFolderFiles.indexWhere((e) => e.id == id);
    if (idx < 0) return false;
    final f = state.currentFolderFiles[idx];
    final dir = f.path.contains('\\') ? f.path.substring(0, f.path.lastIndexOf('\\')) : f.path;
    final newPath = '$dir\\$cleanName';

    final res = await _pcRepo.renameFile(f.path, newPath);
    if (res is RemoteSuccess<void> && ref.mounted) {
      final nextType = f.type == FileType.folder ? FileType.folder : inferFileType(cleanName);
      var nextFavs = state.favoritePaths;
      if (state.favoritePaths.contains(f.path) || state.favoritePaths.contains(f.id)) {
        nextFavs = Set<String>.from(state.favoritePaths)
          ..remove(f.path)
          ..remove(f.id)
          ..add(newPath);
        unawaited(ref.read(sharedPreferencesProvider).setStringList(_favPrefKey, nextFavs.toList()));
      }
      final updated = state.currentFolderFiles
          .map((file) => file.id == id
              ? file.copyWith(
                  name: cleanName,
                  type: nextType,
                  path: newPath,
                  isFavorite: nextFavs.contains(newPath),
                )
              : file)
          .toList(growable: false);
      state = state.copyWith(currentFolderFiles: updated, favoritePaths: nextFavs);
      return true;
    }
    return false;
  }

  Future<bool> createNewFolder(String name) async {
    final cleanName = name.trim();
    final base = currentPcDirectoryPath;
    if (cleanName.isEmpty || base == null) return false;
    final joined = base.endsWith('\\') ? '$base$cleanName' : '$base\\$cleanName';
    final res = await _pcRepo.createFolder(joined);
    if (res is RemoteSuccess<void> && ref.mounted) {
      final newFolder = RemoteFileEntry(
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

  Future<String?> openFile(String fileId) async {
    final f = state.currentFolderFiles.where((e) => e.id == fileId).firstOrNull;
    if (f == null) return 'File not found';
    final res = await _pcRepo.openFile(f.path);
    if (!ref.mounted) return null;
    if (res is RemoteFailureResult<void>) {
      return res.failure.wireCode;
    }
    state = state.copyWith(
      recentFiles: [f, ...state.recentFiles.where((r) => r.id != f.id)].take(8).toList(),
    );
    return null;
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

  void _onIncomingFileOffer(IncomingFileOffer offer) {
    _pendingOffers[offer.id] = offer;
    final autoReceive = ref.read(settingsViewModelProvider).autoReceivePcFiles;

    if (autoReceive) {
      unawaited(acceptIncomingOffer(offer.id));
    } else {
      final card = FileTransferItem(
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
    if (offer == null) {
      // Offer metadata does not survive app restarts; remove stale card instead of doing nothing.
      _removeTransfer(offerId);
      _persistResumableTransfers();
      return;
    }

    final net = ref.read(networkServiceProvider.notifier);
    unawaited(net.sendQuery('FILE:TRANSFER_ACK:${offer.id}|ACCEPTED|0|0|0'));

    final file = RemoteFileEntry(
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
    _updateTransfer(offerId, speed: 'Declined', bytesPerSec: 0, state: TransferState.declined);
    unawaited(
      ref.read(networkServiceProvider.notifier).sendQuery('FILE:TRANSFER_ACK:$offerId|DECLINED|0|0|0'),
    );
  }

  void clearCompletedTransfers() {
    // M07: preserve failed jobs so users can still retry them.
    final remaining = state.transfers
        .where((t) =>
            t.state == TransferState.transferring ||
            t.state == TransferState.queued ||
            t.state == TransferState.verifying ||
            t.state == TransferState.awaitingApproval ||
            t.state == TransferState.paused ||
            t.state == TransferState.failed)
        .toList(growable: false);
    state = state.copyWith(transfers: remaining);
    _persistResumableTransfers();
  }

  Future<void> retryTransfer(String id) async {
    final target = state.transfers.where((t) => t.id == id).firstOrNull;
    if (target == null || target.sourcePath == null) return;
    final activePcId = _currentPcIdentity();
    if (target.pcId != null && activePcId != null && target.pcId != activePcId) {
      _updateTransfer(
        id,
        errorMessage: 'Original PC not connected — reconnect to retry',
      );
      return;
    }
    if (target.isUpload) {
      await uploadLocalFileToPc(
        target.sourcePath!,
        target.fileName,
        transferIdOverride: target.id,
        destPathOverride: target.destPath,
        pcIdOverride: target.pcId,
      );
    } else {
      await downloadPcFile(
        RemoteFileEntry(
          id: target.sourcePath!,
          name: target.fileName,
          type: inferFileType(target.fileName),
          size: target.totalSize,
          sizeBytes: target.totalBytes,
          modified: 'Now',
          path: target.sourcePath!,
        ),
        transferIdOverride: target.id,
        expectedSha256: target.expectedSha256,
        offerId: target.offerId,
        resumePartialPath: target.partialPath,
        pcIdOverride: target.pcId,
      );
    }
  }

  // All workers must observe cancellation, even after another worker exits.
  bool _isCancelled(String id) =>
      !ref.mounted || !state.transfers.any((item) => item.id == id);

  void _cleanUploadCache() {
    if (!AndroidUpload.available || !ref.mounted) return;
    final keep = state.transfers
        .where((item) => item.isUpload && item.state != TransferState.completed)
        .map((item) => item.sourcePath)
        .whereType<String>()
        .toList();
    unawaited(AndroidUpload.clearCache(keep).then<void>((_) {}, onError: (_) {}));
  }

  Future<bool> _waitWhilePausedOrCheckCancelled(String id) async {
    if (_isCancelled(id)) return true;
    while (_pausedTransfers.contains(id)) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (_isCancelled(id)) return true;
    }
    return false;
  }

  void _applyEngineUpdate(
    String id, {
    double? progress,
    String? speed,
    double? bytesPerSec,
    double? peakBytesPerSec,
    bool? checksumVerified,
    String? partialPath,
    bool clearPartialPath = false,
    String? savedPath,
    String? savedDisplayPath,
    String? errorMessage,
    String? terminalState,
  }) {
    if (_isCancelled(id)) return;
    TransferState? nextState;
    String? resolvedSpeed = speed;
    if (terminalState != null) {
      if (terminalState == 'failed') {
        nextState = TransferState.failed;
        _lastProgressEmitMs.remove(id);
      } else if (terminalState == 'cancelled') {
        _lastProgressEmitMs.remove(id);
        _removeTransfer(id);
        _persistResumableTransfers();
        return;
      } else if (terminalState == 'verifying') {
        nextState = TransferState.verifying;
      } else if (terminalState.startsWith('completed:')) {
        nextState = TransferState.completed;
        _lastProgressEmitMs.remove(id);
        final avgBps = double.tryParse(terminalState.substring(10)) ?? 0;
        resolvedSpeed = 'Avg ${FilesState.formatSpeed(avgBps)}';
      }
    } else if (bytesPerSec != null && bytesPerSec > 0 && resolvedSpeed == null) {
      resolvedSpeed = FilesState.formatSpeed(bytesPerSec);
    }

    if (nextState == null && (progress == null || progress < 1.0) && partialPath == null) {
      final nowMs = ref.read(clockProvider).now().millisecondsSinceEpoch;
      final lastMs = _lastProgressEmitMs[id] ?? 0;
      if (nowMs - lastMs < 100 && bytesPerSec != 0) {
        return;
      }
      _lastProgressEmitMs[id] = nowMs;
    }

    _updateTransfer(
      id,
      progress: progress,
      speed: resolvedSpeed,
      bytesPerSec: bytesPerSec,
      peakBytesPerSec: peakBytesPerSec,
      peakSpeed: peakBytesPerSec != null ? FilesState.formatSpeed(peakBytesPerSec) : null,
      state: nextState,
      checksumVerified: checksumVerified,
      partialPath: partialPath,
      clearPartialPath: clearPartialPath,
      savedPath: savedPath,
      savedDisplayPath: savedDisplayPath,
      errorMessage: errorMessage,
    );
    if (nextState != null || partialPath != null) _persistResumableTransfers();
  }

  Future<String?> downloadPcFile(
    RemoteFileEntry file, {
    String? transferIdOverride,
    String? expectedSha256,
    String? offerId,
    String? resumePartialPath,
    String? pcIdOverride,
  }) async {
    final id = transferIdOverride ?? _nextTransferId('dl');
    final pcId = pcIdOverride ?? _currentPcIdentity();
    final existingIdx = state.transfers.indexWhere((t) => t.id == id);
    if (existingIdx >= 0) {
      _updateTransfer(
        id,
        progress: 0.0,
        speed: 'Starting…',
        bytesPerSec: 0,
        state: TransferState.transferring,
        partialPath: resumePartialPath,
        pcId: pcId,
        clearErrorMessage: true,
      );
    } else {
      state = state.copyWith(transfers: [
        FileTransferItem(
          id: id,
          fileName: file.name,
          isUpload: false,
          totalSize: file.size,
          totalBytes: file.sizeBytes,
          progress: 0.0,
          speed: 'Starting…',
          state: TransferState.transferring,
          sourcePath: file.path,
          pcId: pcId,
          expectedSha256: expectedSha256,
          offerId: offerId,
          partialPath: resumePartialPath,
        ),
        ...state.transfers,
      ]);
    }
    // M06: persist the transfer immediately before moving any bytes.
    _persistResumableTransfers();

    final net = ref.read(networkServiceProvider.notifier);
    final autoResume = ref.read(settingsViewModelProvider).autoResumeTransfers;
    final saved = await _transferEngine.runDownload(
      transferId: id,
      remotePath: file.path,
      fileName: file.name,
      totalBytes: file.sizeBytes,
      autoResume: autoResume,
      expectedSha256: expectedSha256,
      offerId: offerId,
      resumePartialPath: resumePartialPath,
      sendQuery: net.sendQuery,
      sendBinaryGetChunk: net.supportsGet3 ? net.sendBinaryGetChunk : null,
      waitWhilePausedOrCheckCancelled: _waitWhilePausedOrCheckCancelled,
      onProgress: ({
        double? progress,
        String? speed,
        double? bytesPerSec,
        double? peakBytesPerSec,
        bool? checksumVerified,
        String? partialPath,
        bool clearPartialPath = false,
        String? savedPath,
        String? savedDisplayPath,
        String? errorMessage,
        String? terminalState,
      }) =>
          _applyEngineUpdate(
        id,
        progress: progress,
        speed: speed,
        bytesPerSec: bytesPerSec,
        peakBytesPerSec: peakBytesPerSec,
        checksumVerified: checksumVerified,
        partialPath: partialPath,
        clearPartialPath: clearPartialPath,
        savedPath: savedPath,
        savedDisplayPath: savedDisplayPath,
        errorMessage: errorMessage,
        terminalState: terminalState,
      ),
    );
    if (saved != null) unawaited(_loadPhoneDownloads());
    return saved;
  }

  Future<bool> uploadLocalFileToPc(
    Object localFileOrPath,
    String fileName, {
    String? transferIdOverride,
    String? destPathOverride,
    String? pcIdOverride,
  }) async {
    final localPath = PhoneFileRepository.resolvePath(localFileOrPath);
    final id = transferIdOverride ?? _nextTransferId('ul');
    final pcId = pcIdOverride ?? _currentPcIdentity();

    final existingIdx = state.transfers.indexWhere((t) => t.id == id);
    if (existingIdx >= 0) {
      _updateTransfer(
        id,
        progress: 0.0,
        speed: 'Preparing file…',
        bytesPerSec: 0,
        state: TransferState.transferring,
        destPath: destPathOverride,
        pcId: pcId,
        clearErrorMessage: true,
      );
    } else {
      state = state.copyWith(transfers: [
        FileTransferItem(
          id: id,
          fileName: fileName.isEmpty ? 'Shared file' : fileName,
          isUpload: true,
          totalSize: '--',
          totalBytes: 0,
          progress: 0.0,
          speed: 'Preparing file…',
          state: TransferState.transferring,
          sourcePath: localPath,
          destPath: destPathOverride,
          pcId: pcId,
        ),
        ...state.transfers,
      ]);
    }
    // M06: persist immediately so an app kill doesn't lose the job.
    _persistResumableTransfers();

    final direct = AndroidUpload.supports(localPath);
    if (direct && (fileName.isEmpty || fileName == 'Shared file')) {
      try {
        fileName = await AndroidUpload.name(localPath);
        if (_isCancelled(id)) return true;
        _updateTransfer(id, fileName: fileName);
      } catch (_) {
        if (ref.mounted) {
          _updateTransfer(id, state: TransferState.failed, errorMessage: 'Cannot read shared file');
          _persistResumableTransfers();
        }
        return false;
      }
    }

    // M21: resolve destination inside card lifecycle so missing inbox creates a visible failed card.
    String destPath;
    if (destPathOverride != null && destPathOverride.isNotEmpty) {
      destPath = destPathOverride;
    } else {
      var targetDir = currentPcDirectoryPath ?? state.pcInboxPath;
      if (targetDir == null || targetDir.isEmpty) {
        try {
          final inboxRes = await _pcRepo.fetchInboxPath();
          if (inboxRes is RemoteSuccess<String>) {
            targetDir = inboxRes.value;
            if (ref.mounted) state = state.copyWith(pcInboxPath: targetDir);
          }
        } catch (_) {}
      }
      if (targetDir == null || targetDir.isEmpty) {
        if (ref.mounted) {
          _updateTransfer(
            id,
            bytesPerSec: 0,
            errorMessage: 'PC inbox unavailable — reconnect and retry',
            state: TransferState.failed,
          );
          _persistResumableTransfers();
        }
        return false;
      }
      destPath = targetDir.endsWith('\\') ? '$targetDir$fileName' : '$targetDir\\$fileName';
    }
    _updateTransfer(id, destPath: destPath);
    _persistResumableTransfers();

    // M22: read length and materialize inside a single protected block so missing files fail cleanly.
    final ({String path, Future<void> Function() cleanup}) materialized;
    int total = 0;
    try {
      total = await _phoneRepo.fileLength(localPath);
      if (total > 0 && ref.mounted) {
        _updateTransfer(id, totalBytes: total, totalSize: formatBytes(total));
      }
      if (_isCancelled(id)) return true;
      if (total > maxPcUploadBytes) {
        throw StateError('PC supports files up to 16 GiB');
      }
      materialized = direct
          ? (path: localPath, cleanup: () async {})
          : await _phoneRepo.materializeReadablePath(localPath);
    } catch (e) {
      if (ref.mounted) {
        _updateTransfer(
          id,
          bytesPerSec: 0,
          errorMessage: 'Unable to read file: $e',
          state: TransferState.failed,
        );
        _persistResumableTransfers();
      }
      return false;
    }

    try {
      if (!direct && PhoneFileRepository.isContentUri(localPath)) {
        final actualLen = await _phoneRepo.fileLength(materialized.path);
        if (actualLen > 0) {
          total = actualLen;
          _updateTransfer(
            id,
            totalBytes: total,
            totalSize: formatBytes(total),
          );
        }
      }

      final net = ref.read(networkServiceProvider.notifier);
      final ok = await _transferEngine.runUpload(
        transferId: id,
        localPath: materialized.path,
        destPath: destPath,
        totalBytes: total,
        autoResume: ref.read(settingsViewModelProvider).autoResumeTransfers,
        sendQuery: net.sendQuery,
        sendBinaryPutChunk: net.supportsBin3 ? net.sendBinaryPutChunk : null,
        waitWhilePausedOrCheckCancelled: _waitWhilePausedOrCheckCancelled,
        onProgress: ({
          double? progress,
          String? speed,
          double? bytesPerSec,
          double? peakBytesPerSec,
          bool? checksumVerified,
          String? errorMessage,
          String? terminalState,
        }) =>
            _applyEngineUpdate(
          id,
          progress: progress,
          speed: speed,
          bytesPerSec: bytesPerSec,
          peakBytesPerSec: peakBytesPerSec,
          checksumVerified: checksumVerified,
          errorMessage: errorMessage,
          terminalState: terminalState,
        ),
      );
      if (!ref.mounted || !state.transfers.any((t) => t.id == id)) return true;
      if (ok && state.breadcrumbs.length > 1) {
        unawaited(_loadPcDirectory(state.breadcrumbs));
      }
      return ok;
    } finally {
      await materialized.cleanup();
      if (ref.mounted && (_isCancelled(id) ||
          state.transfers.any((t) => t.id == id && t.state == TransferState.completed))) {
        _cleanUploadCache();
      }
    }
  }

  void pauseTransfer(String id) {
    _pausedTransfers.add(id);
    _updateTransfer(id, bytesPerSec: 0, speed: 'Paused', state: TransferState.paused);
    _persistResumableTransfers();
  }

  void resumeTransfer(String id) {
    final wasActiveInSession = _pausedTransfers.remove(id);
    if (!wasActiveInSession) {
      // Restored from disk after restart — no live worker loop exists; restart via retry.
      unawaited(retryTransfer(id));
      return;
    }
    _updateTransfer(id, speed: 'Resuming…', state: TransferState.transferring);
  }

  void cancelTransfer(String id) {
    _pausedTransfers.remove(id);
    _lastProgressEmitMs.remove(id);
    _pendingOffers.remove(id);
    final item = state.transfers.where((t) => t.id == id).firstOrNull;
    _removeTransfer(id);
    if (item?.isUpload == true) {
      _cleanUploadCache();
    } else if (item?.partialPath != null) {
      unawaited(_phoneRepo.discardPartial(item!.partialPath!, id));
    }
    _persistResumableTransfers();
  }

  void _removeTransfer(String id) {
    final remaining = state.transfers
        .where((t) => t.id != id)
        .toList(growable: false);
    if (remaining.length != state.transfers.length) {
      state = state.copyWith(transfers: remaining);
    }
  }

  void _updateTransfer(
    String id, {
    String? fileName,
    String? totalSize,
    int? totalBytes,
    double? progress,
    String? speed,
    double? bytesPerSec,
    double? peakBytesPerSec,
    String? peakSpeed,
    TransferState? state,
    bool? checksumVerified,
    String? destPath,
    String? pcId,
    String? savedPath,
    String? savedDisplayPath,
    String? partialPath,
    bool clearPartialPath = false,
    String? errorMessage,
    bool clearErrorMessage = false,
  }) {
    final updated = this.state.transfers
        .map((t) => t.id == id
            ? t.copyWith(
                fileName: fileName,
                totalSize: totalSize,
                totalBytes: totalBytes,
                progress: progress,
                speed: speed,
                bytesPerSec: bytesPerSec,
                peakBytesPerSec: peakBytesPerSec,
                peakSpeed: peakSpeed,
                state: state,
                checksumVerified: checksumVerified,
                destPath: destPath,
                pcId: pcId,
                savedPath: savedPath,
                savedDisplayPath: savedDisplayPath,
                partialPath: partialPath,
                clearPartialPath: clearPartialPath,
                errorMessage: errorMessage,
                clearErrorMessage: clearErrorMessage,
              )
            : t)
        .toList(growable: false);
    this.state = this.state.copyWith(transfers: updated);
  }
}

final filesViewModelProvider =
    NotifierProvider<FilesViewModel, FilesState>(FilesViewModel.new);
