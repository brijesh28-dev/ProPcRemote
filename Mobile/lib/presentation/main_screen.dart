import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/providers/app_providers.dart';
import '../core/services/network_service.dart';
import '../core/theme/app_colors.dart';
import 'common/large_upload_dialog.dart';
import 'controls/system_controls_screen.dart';
import 'dashboard/dashboard_screen.dart';
import 'files/file_browser_screen.dart';
import 'files/files_viewmodel.dart';
import 'settings/settings_viewmodel.dart';
import 'touchpad/touchpad_screen.dart';

class MainTabNotifier extends Notifier<int> {
  @override
  int build() => 0;
  void setTab(int index) => state = index;
}

final mainTabProvider = NotifierProvider<MainTabNotifier, int>(MainTabNotifier.new);

class MainScreen extends ConsumerStatefulWidget {
  const MainScreen({super.key});

  @override
  ConsumerState<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends ConsumerState<MainScreen> with WidgetsBindingObserver {
  final List<Widget> _screens = const [
    DashboardScreen(),
    SystemControlsScreen(),
    TouchpadScreen(),
    FileBrowserScreen(),
  ];

  static const MethodChannel _shareChannel = MethodChannel('com.propc.remote/share');
  bool _isLocked = false;
  bool _authenticating = false;
  Map<String, String>? _pendingShare;
  bool _deliveringShare = false;
  bool _shownWaitNoticeForShare = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ref.read(settingsViewModelProvider).biometricEnabled) {
        setState(() => _isLocked = true);
        unawaited(_promptUnlock());
      }
      unawaited(_checkPendingAndroidShare());
    });
  }

  Future<void> _checkPendingAndroidShare() async {
    try {
      if (_pendingShare == null) {
        final raw = await _shareChannel.invokeMapMethod<String, String>('consumePendingShare');
        if (!mounted || raw == null) return;
        _pendingShare = raw;
        _shownWaitNoticeForShare = false;
      }
      await _deliverPendingShareIfReady();
    } catch (_) {
      // Share channel is Android-only; ignore MissingPluginException in tests/iOS.
    }
  }

  Future<void> _deliverPendingShareIfReady() async {
    if (!mounted || _pendingShare == null || _deliveringShare || _isLocked) return;
    final net = ref.read(networkServiceProvider);
    if (!net.isConnected) {
      if (!_shownWaitNoticeForShare) {
        _shownWaitNoticeForShare = true;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Connect to your PC to deliver shared item')),
        );
      }
      return;
    }

    _deliveringShare = true;
    final raw = _pendingShare!;
    _pendingShare = null;
    _shownWaitNoticeForShare = false;

    try {
      final kind = raw['type'];
      if (kind == 'text') {
        final text = (raw['text'] ?? '').replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
        if (text.isNotEmpty) {
          final rsp = await ref.read(networkServiceProvider.notifier).sendQuery('SET:CLIPBOARD:$text');
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(rsp == 'OK' ? 'Shared text sent to PC clipboard' : 'Clipboard send failed')),
            );
          }
        }
      } else if (kind == 'file') {
        final uri = raw['uri'] ?? '';
        final fileName = raw['fileName'] ?? 'shared_file';
        if (uri.isNotEmpty) {
          final filesVm = ref.read(filesViewModelProvider.notifier);
          await filesVm.uploadLocalFileToPc(
            uri,
            fileName,
            confirmLargeUpload: (bytes) async {
              if (!mounted || !ref.read(settingsViewModelProvider).confirmLargeFiles) {
                ref.read(mainTabProvider.notifier).setTab(3);
                filesVm.setTab(FilesTab.transfers);
                return true;
              }
              final approved = await showLargeUploadApprovalDialog(
                context,
                fileCount: 1,
                totalBytes: bytes,
                fileName: fileName,
              );
              if (approved && mounted) {
                ref.read(mainTabProvider.notifier).setTab(3);
                filesVm.setTab(FilesTab.transfers);
              }
              return approved;
            },
          );
        }
      }
    } finally {
      _deliveringShare = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused &&
        ref.read(settingsViewModelProvider).biometricEnabled) {
      setState(() => _isLocked = true);
    } else if (state == AppLifecycleState.resumed) {
      if (_isLocked && !_authenticating) {
        unawaited(_promptUnlock());
      }
      unawaited(_checkPendingAndroidShare());
    }
  }

  Future<void> _promptUnlock() async {
    if (_authenticating) return;
    _authenticating = true;
    try {
      final ok = await ref
          .read(biometricAuthProvider)
          .authenticate(reason: 'Unlock Pro PC Remote');
      if (mounted && ok) {
        setState(() => _isLocked = false);
        unawaited(_deliverPendingShareIfReady());
      }
    } finally {
      _authenticating = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentIndex = ref.watch(mainTabProvider);
    final hasActiveTransfers = ref.watch(
      filesViewModelProvider.select((s) => s.hasActiveTransfers),
    );
    final p = context.palette;

    ref.listen<NetworkState>(networkServiceProvider, (prev, next) {
      if (prev == null || !mounted) return;
      if (next.isConnected &&
          next.statusMessage != null &&
          next.statusMessage != prev.statusMessage) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(next.statusMessage!)),
        );
      }
      if (!prev.isConnected && next.isConnected) {
        unawaited(_deliverPendingShareIfReady());
      }
      final settings = ref.read(settingsViewModelProvider);
      if (!settings.connectionAlerts) return;
      if (!prev.isConnected && next.isConnected) {
        if (settings.hapticFeedback) HapticFeedback.mediumImpact();
        final label = next.connectedHost ?? next.connectedIp ?? 'PC';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Connected to $label')),
        );
      } else if (prev.isConnected && !next.isConnected) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Disconnected from PC')),
        );
      }
    });

    if (_isLocked) {
      return Scaffold(
        backgroundColor: p.background,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.fingerprint, size: 72, color: p.primary),
                const SizedBox(height: 20),
                Text(
                  'Pro PC Remote Locked',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Authenticate to control your Windows PC.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: p.textSecondary),
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: _promptUnlock,
                  icon: const Icon(Icons.lock_open),
                  label: const Text('Unlock'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      body: IndexedStack(
        index: currentIndex,
        children: _screens,
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: p.surface,
        indicatorColor: p.primaryTint,
        selectedIndex: currentIndex,
        onDestinationSelected: (index) {
          ref.read(mainTabProvider.notifier).setTab(index);
        },
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard),
            label: 'Dashboard',
          ),
          const NavigationDestination(
            icon: Icon(Icons.tune_outlined),
            selectedIcon: Icon(Icons.tune),
            label: 'Controls',
          ),
          const NavigationDestination(
            icon: Icon(Icons.mouse_outlined),
            selectedIcon: Icon(Icons.mouse),
            label: 'Touchpad',
          ),
          NavigationDestination(
            icon: _filesTabIcon(Icons.folder_outlined, hasActiveTransfers, p),
            selectedIcon: _filesTabIcon(Icons.folder, hasActiveTransfers, p),
            label: 'Files',
          ),
        ],
      ),
    );
  }

  Widget _filesTabIcon(IconData icon, bool showLiveDot, AppPalette p) {
    if (!showLiveDot) return Icon(icon);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(icon),
        Positioned(
          right: -4,
          top: -3,
          child: Container(
            key: const ValueKey('files_nav_live_dot'),
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: const Color(0xFFFF3B30),
              shape: BoxShape.circle,
              border: Border.all(color: p.surface, width: 1.5),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFFFF3B30).withValues(alpha: 0.55),
                  blurRadius: 6,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
