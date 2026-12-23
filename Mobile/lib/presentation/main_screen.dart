import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/providers/app_providers.dart';
import '../core/services/network_service.dart';
import '../core/theme/app_colors.dart';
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
  final List<Map<String, String>> _pendingShares = [];
  final List<Map<String, String>> _failedShares = [];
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
      // M28: drain all queued native share payloads in FIFO order without blocking on existing items.
      for (var i = 0; i < 64; i++) {
        final raw = await _shareChannel.invokeMapMethod<String, String>('consumePendingShare');
        if (!mounted || raw == null) break;
        _pendingShares.add(raw);
        _shownWaitNoticeForShare = false;
      }
      await _deliverPendingShareIfReady();
    } catch (_) {
      // Share channel is Android-only; ignore MissingPluginException in tests/iOS.
    }
  }

  Future<void> _deliverPendingShareIfReady() async {
    if (!mounted || _pendingShares.isEmpty || _deliveringShare || _isLocked) return;
    final net = ref.read(networkServiceProvider);
    if (!net.isConnected) {
      if (!_shownWaitNoticeForShare) {
        _shownWaitNoticeForShare = true;
        final count = _pendingShares.length;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              count == 1
                  ? 'Connect to your PC to deliver shared item'
                  : 'Connect to your PC to deliver $count shared items',
            ),
          ),
        );
      }
      return;
    }

    _deliveringShare = true;
    try {
      while (mounted && _pendingShares.isNotEmpty && !_isLocked) {
        if (!ref.read(networkServiceProvider).isConnected) break;
        final raw = _pendingShares.first;
        final kind = raw['type'];
        bool delivered = false;

        try {
          if (kind == 'text') {
            // M29: preserve newlines, indentation, and whitespace verbatim.
            final text = raw['text'] ?? '';
            if (text.isEmpty) {
              delivered = true;
            } else {
              final rsp = await ref
                  .read(networkServiceProvider.notifier)
                  .sendQuery('SET:CLIPBOARD:$text');
              delivered = rsp == 'OK';
              if (mounted && delivered) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Shared text sent to PC clipboard')),
                );
              }
            }
          } else if (kind == 'file') {
            final uri = raw['uri'] ?? '';
            final fileName = raw['fileName'] ?? 'shared_file';
            if (uri.isEmpty) {
              delivered = true;
            } else {
              final filesVm = ref.read(filesViewModelProvider.notifier);
              ref.read(mainTabProvider.notifier).setTab(3);
              filesVm.setTab(FilesTab.transfers);
              delivered = await filesVm.uploadLocalFileToPc(uri, fileName);
            }
          } else {
            delivered = true;
          }
        } catch (_) {
          delivered = false;
        }

        if (delivered) {
          _pendingShares.removeAt(0);
          _shownWaitNoticeForShare = false;
        } else {
          // M30: retain failed item in _failedShares with explicit Retry and Discard actions.
          _failedShares.add(_pendingShares.removeAt(0));
          if (mounted) {
            setState(() {});
          }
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
      body: Column(
        children: [
          if (_failedShares.isNotEmpty)
            Material(
              color: p.error.withValues(alpha: 0.14),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Row(
                    children: [
                      Icon(Icons.error_outline_rounded, color: p.error, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _failedShares.length == 1
                              ? 'Failed share: ${_failedShares.first['fileName'] ?? 'shared text'}'
                              : '${_failedShares.length} shared items failed to deliver',
                          style: TextStyle(color: p.textPrimary, fontSize: 12),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          final batch = List<Map<String, String>>.from(_failedShares);
                          setState(() => _failedShares.clear());
                          _pendingShares.insertAll(0, batch);
                          unawaited(_deliverPendingShareIfReady());
                        },
                        child: const Text('Retry', style: TextStyle(fontSize: 12)),
                      ),
                      TextButton(
                        onPressed: () => setState(() => _failedShares.clear()),
                        child: Text('Discard', style: TextStyle(fontSize: 12, color: p.textMuted)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Expanded(
            child: IndexedStack(
              index: currentIndex,
              children: _screens,
            ),
          ),
        ],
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
