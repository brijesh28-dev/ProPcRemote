import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/network_service.dart';

enum FilesTab { pc, phone, transfers }
enum FileType { folder, image, video, audio, document, archive, code, executable, unknown }
enum TransferState { queued, transferring, paused, completed, failed, cancelled }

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
  final TransferState state;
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
    this.state = TransferState.queued,
    this.savedPath,
    this.errorMessage,
  });

  MockTransfer copyWith({
    double? progress,
    String? speed,
    TransferState? state,
    String? savedPath,
    String? errorMessage,
  }) {
    return MockTransfer(
      id: id,
      fileName: fileName,
      isUpload: isUpload,
      totalSize: totalSize,
      totalBytes: totalBytes,
      progress: progress ?? this.progress,
      speed: speed ?? this.speed,
      state: state ?? this.state,
      savedPath: savedPath ?? this.savedPath,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

@immutable
class FilesState {
  final FilesTab currentTab;
  final bool isConnected;
  final String connectedHost;
  final String searchQuery;
  final bool isMultiSelect;
  final bool isLoadingFolder;
  final Set<String> selectedFileIds;
  final List<String> breadcrumbs;
  final List<MockDrive> drives;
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
    required this.isMultiSelect,
    this.isLoadingFolder = false,
    required this.selectedFileIds,
    required this.breadcrumbs,
    required this.drives,
    required this.currentFolderFiles,
    this.phoneFiles = const [],
    this.recentFiles = const [],
    this.favoritePaths = const {},
    required this.transfers,
  });

  List<MockFile> get filteredFiles {
    final source = currentTab == FilesTab.phone ? phoneFiles : currentFolderFiles;
    if (searchQuery.trim().isEmpty) return source;
    final q = searchQuery.trim().toLowerCase();
    return source.where((f) => f.name.toLowerCase().contains(q)).toList(growable: false);
  }

  FilesState copyWith({
    FilesTab? currentTab,
    bool? isConnected,
    String? connectedHost,
    String? searchQuery,
    bool? isMultiSelect,
    bool? isLoadingFolder,
    Set<String>? selectedFileIds,
    List<String>? breadcrumbs,
    List<MockDrive>? drives,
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
      isMultiSelect: isMultiSelect ?? this.isMultiSelect,
      isLoadingFolder: isLoadingFolder ?? this.isLoadingFolder,
      selectedFileIds: selectedFileIds ?? this.selectedFileIds,
      breadcrumbs: breadcrumbs ?? this.breadcrumbs,
      drives: drives ?? this.drives,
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
  static const int _chunkSize = 256 * 1024;
  final Set<String> _cancelledTransfers = {};
  final Set<String> _pausedTransfers = {};

  @override
  FilesState build() {
    ref.listen(networkServiceProvider, (prev, next) {
      if (prev?.isConnected != next.isConnected || prev?.connectedHost != next.connectedHost) {
        state = state.copyWith(
          isConnected: next.isConnected,
          connectedHost: next.connectedHost ?? 'Windows PC',
        );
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

  @visibleForTesting
  void seedFilesForTest(List<MockFile> files) {
    state = state.copyWith(currentFolderFiles: files);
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
    }
  }

  void refreshCurrent() {
    if (state.currentTab == FilesTab.pc && state.breadcrumbs.length > 1) {
      unawaited(_loadPcDirectory(state.breadcrumbs));
    } else if (state.currentTab == FilesTab.phone) {
      unawaited(_loadPhoneDownloads());
    }
  }

  void updateSearch(String query) => state = state.copyWith(searchQuery: query);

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
      breadcrumbs: const ['PC'],
      currentFolderFiles: const [],
      isMultiSelect: false,
      selectedFileIds: const {},
    );
    openFolder(normalized);
  }

  void openFolder(String folderName) {
    final newBreadcrumbs = [...state.breadcrumbs, folderName];
    state = state.copyWith(breadcrumbs: newBreadcrumbs, currentFolderFiles: const []);
    unawaited(_loadPcDirectory(newBreadcrumbs));
  }

  void navigateToBreadcrumb(int index) {
    final newBreadcrumbs = state.breadcrumbs.sublist(0, index + 1);
    state = state.copyWith(
      breadcrumbs: newBreadcrumbs,
      currentFolderFiles: const [],
      isMultiSelect: false,
      selectedFileIds: const {},
    );
    if (newBreadcrumbs.length > 1) {
      unawaited(_loadPcDirectory(newBreadcrumbs));
    }
  }

  void navigateBack() {
    if (state.breadcrumbs.length > 1) {
      navigateToBreadcrumb(state.breadcrumbs.length - 2);
    }
  }

  Future<void> _loadPcDirectory(List<String> breadcrumbs) async {
    if (breadcrumbs.length <= 1) return;
    final segments = breadcrumbs.sublist(1);
    final pcPath = segments.length == 1 ? '${segments.first}\\' : segments.join('\\');

    state = state.copyWith(isLoadingFolder: true);
    final rawJson =
        await ref.read(networkServiceProvider.notifier).sendQuery('FILE:LIST:$pcPath');
    if (!ref.mounted) return;
    if (rawJson == null || rawJson.isEmpty) {
      state = state.copyWith(isLoadingFolder: false);
      return;
    }

    try {
      final list = jsonDecode(rawJson) as List<dynamic>;
      final files = list.map((item) {
        final m = item as Map<String, dynamic>;
        final name = m['name'] as String? ?? '';
        final isFolder = m['type'] == 'folder';
        final sizeBytes = (m['sizeBytes'] as num?)?.toInt() ?? 0;
        final modified = m['modified'] as String? ?? '';
        final fullPath = m['path'] as String? ?? '$pcPath\\$name';
        return MockFile(
          id: fullPath,
          name: name,
          type: isFolder ? FileType.folder : inferFileType(name),
          size: isFolder ? '--' : formatBytes(sizeBytes),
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

  Future<void> deleteSelected() async {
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

  // ── Chunked Transfer Engine (PC <-> Phone) ─────────────────────────────────

  Future<String?> downloadPcFile(MockFile file) async {
    final id = 'dl_${ref.read(clockProvider).now().millisecondsSinceEpoch}';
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
    );
    state = state.copyWith(transfers: [initial, ...state.transfers]);

    try {
      final dir = await _resolveLocalDownloadsDir();
      final outFile = File('${dir.path}/${file.name}');
      final sink = outFile.openWrite();
      final net = ref.read(networkServiceProvider.notifier);
      final sw = Stopwatch()..start();

      var offset = 0;
      if (total == 0) {
        final b64 = await net.sendQuery('FILE:GET:${file.path}');
        if (b64 != null && b64.isNotEmpty) {
          sink.add(base64Decode(b64));
        }
      } else {
        while (offset < total) {
          if (_cancelledTransfers.remove(id)) {
            await sink.close();
            if (await outFile.exists()) await outFile.delete();
            _updateTransfer(id, state: TransferState.cancelled, speed: 'Cancelled');
            return null;
          }
          while (_pausedTransfers.contains(id)) {
            await Future<void>.delayed(const Duration(milliseconds: 200));
            if (_cancelledTransfers.remove(id)) {
              await sink.close();
              _updateTransfer(id, state: TransferState.cancelled, speed: 'Cancelled');
              return null;
            }
          }

          final len = (total - offset) > _chunkSize ? _chunkSize : (total - offset);
          final b64 = await net.sendQuery('FILE:GETCHUNK:${file.path}|$offset|$len');
          if (b64 == null || b64.isEmpty) {
            await sink.close();
            _updateTransfer(id, state: TransferState.failed, errorMessage: 'Chunk read failed');
            return null;
          }
          final bytes = base64Decode(b64);
          if (bytes.isEmpty) break;
          sink.add(bytes);
          offset += bytes.length;

          final elapsedSec = sw.elapsedMilliseconds / 1000.0;
          final mbps = elapsedSec > 0
              ? ((offset / (1024 * 1024)) / elapsedSec).toStringAsFixed(1)
              : '0.0';
          _updateTransfer(
            id,
            progress: (offset / total).clamp(0.0, 1.0),
            speed: '$mbps MB/s',
          );
        }
      }

      await sink.flush();
      await sink.close();
      sw.stop();

      _updateTransfer(
        id,
        progress: 1.0,
        speed: 'Saved',
        state: TransferState.completed,
        savedPath: outFile.path,
      );
      unawaited(_loadPhoneDownloads());
      return outFile.path;
    } catch (e) {
      _updateTransfer(id, state: TransferState.failed, errorMessage: '$e');
      return null;
    }
  }

  Future<bool> uploadLocalFileToPc(File localFile, String fileName) async {
    final targetDir = currentPcDirectoryPath;
    if (targetDir == null) return false;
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
      speed: 'Uploading…',
      state: TransferState.transferring,
    );
    state = state.copyWith(transfers: [initial, ...state.transfers]);

    try {
      final net = ref.read(networkServiceProvider.notifier);
      final raf = await localFile.open(mode: FileMode.read);
      final sw = Stopwatch()..start();
      var offset = 0;

      while (offset < total || total == 0) {
        if (_cancelledTransfers.remove(id)) {
          await raf.close();
          _updateTransfer(id, state: TransferState.cancelled, speed: 'Cancelled');
          return false;
        }
        final bytes = await raf.read(_chunkSize);
        final isFinal = total == 0 || (offset + bytes.length >= total);
        final b64 = base64Encode(bytes);
        final rsp = await net.sendQuery(
          'FILE:PUTCHUNK:$destPath|$offset|${isFinal ? '1' : '0'}|$b64',
        );
        if (rsp != 'OK') {
          await raf.close();
          _updateTransfer(id, state: TransferState.failed, errorMessage: rsp ?? 'Upload failed');
          return false;
        }
        offset += bytes.length;
        final elapsedSec = sw.elapsedMilliseconds / 1000.0;
        final mbps = elapsedSec > 0
            ? ((offset / (1024 * 1024)) / elapsedSec).toStringAsFixed(1)
            : '0.0';
        _updateTransfer(
          id,
          progress: total == 0 ? 1.0 : (offset / total).clamp(0.0, 1.0),
          speed: '$mbps MB/s',
        );
        if (total == 0 || isFinal) break;
      }

      await raf.close();
      _updateTransfer(id, progress: 1.0, speed: 'Uploaded', state: TransferState.completed);
      unawaited(_loadPcDirectory(state.breadcrumbs));
      return true;
    } catch (e) {
      _updateTransfer(id, state: TransferState.failed, errorMessage: '$e');
      return false;
    }
  }

  void pauseTransfer(String id) {
    _pausedTransfers.add(id);
    _updateTransfer(id, state: TransferState.paused);
  }

  void resumeTransfer(String id) {
    _pausedTransfers.remove(id);
    _updateTransfer(id, state: TransferState.transferring);
  }

  void cancelTransfer(String id) {
    _pausedTransfers.remove(id);
    _cancelledTransfers.add(id);
    _updateTransfer(id, state: TransferState.cancelled);
  }

  void _updateTransfer(
    String id, {
    double? progress,
    String? speed,
    TransferState? state,
    String? savedPath,
    String? errorMessage,
  }) {
    final updated = this.state.transfers
        .map((t) => t.id == id
            ? t.copyWith(
                progress: progress,
                speed: speed,
                state: state,
                savedPath: savedPath,
                errorMessage: errorMessage,
              )
            : t)
        .toList(growable: false);
    this.state = this.state.copyWith(transfers: updated);
  }
}

final filesViewModelProvider =
    NotifierProvider<FilesViewModel, FilesState>(FilesViewModel.new);
