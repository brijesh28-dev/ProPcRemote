import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/services/network_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../common/grouped_surface.dart';
import '../../settings/settings_viewmodel.dart';
import '../controls_viewmodel.dart';

class ApplicationsSection extends ConsumerStatefulWidget {
  final bool showAllProcesses;

  const ApplicationsSection({super.key, this.showAllProcesses = false});

  @override
  ConsumerState<ApplicationsSection> createState() =>
      _ApplicationsSectionState();
}

class _ApplicationsSectionState extends ConsumerState<ApplicationsSection> {
  static const _quickApps = [
    ('chrome', 'Chrome', Icons.public_rounded),
    ('edge', 'Edge', Icons.language_rounded),
    ('vscode', 'VS Code', Icons.code_rounded),
    ('terminal', 'Terminal', Icons.terminal_rounded),
    ('explorer', 'Explorer', Icons.folder_open_rounded),
    ('calc', 'Calc', Icons.calculate_rounded),
    ('notepad', 'Notepad', Icons.note_alt_outlined),
    ('taskmgr', 'Task Mgr', Icons.monitor_heart_outlined),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        final vm = ref.read(controlsViewModelProvider.notifier);
        if (widget.showAllProcesses) {
          vm.refreshRunningProcesses();
        } else {
          vm.refreshRunningApps();
        }
      }
    });
  }

  Future<void> _confirmKill(RemoteAppInfo app) async {
    final settings = ref.read(settingsViewModelProvider);
    final p = context.palette;
    if (settings.confirmDangerousActions) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: p.surface,
          title: Text(
            'Terminate ${app.name}?',
            style: TextStyle(color: p.textPrimary, fontSize: 16),
          ),
          content: Text(
            'Force-killing PID ${app.pid} may cause unsaved data loss.',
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
              child: const Text('Force Kill'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    if (settings.biometricEnabled) {
      final authed = await ref
          .read(biometricAuthProvider)
          .authenticate(reason: 'Force-kill ${app.name}');
      if (!authed) return;
    }
    final err = await ref
        .read(controlsViewModelProvider.notifier)
        .killApp(app.pid, isProcessView: widget.showAllProcesses);
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  Future<void> _runAndNotify(Future<String?> action) async {
    final err = await action;
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(controlsViewModelProvider);
    final vm = ref.read(controlsViewModelProvider.notifier);
    final list = widget.showAllProcesses ? state.runningProcesses : state.runningApps;
    final isLoading = widget.showAllProcesses ? state.isLoadingProcesses : state.isLoadingApps;
    final errorMsg = widget.showAllProcesses ? state.processesError : state.appsError;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!widget.showAllProcesses) ...[
            Text(
              'QUICK LAUNCH',
              style: TextStyle(
                color: p.textMuted,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _quickApps
                  .map(
                    (item) => ActionChip(
                      backgroundColor: p.surface,
                      side: BorderSide.none,
                      avatar: Icon(item.$3, size: 16, color: p.primary),
                      label: Text(
                        item.$2,
                        style: TextStyle(color: p.textPrimary, fontSize: 12),
                      ),
                      onPressed: () => _runAndNotify(vm.launchApp(item.$1)),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 20),
          ],
          Row(
            children: [
              Text(
                widget.showAllProcesses
                    ? 'RUNNING PROCESSES (${list.length})'
                    : 'RUNNING WINDOWS (${list.length})',
                style: TextStyle(
                  color: p.textMuted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.2,
                ),
              ),
              const Spacer(),
              IconButton(
                icon: isLoading
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: p.primary,
                        ),
                      )
                    : Icon(
                        Icons.refresh_rounded,
                        size: 18,
                        color: p.textSecondary,
                      ),
                onPressed: isLoading
                    ? null
                    : (widget.showAllProcesses
                        ? vm.refreshRunningProcesses
                        : vm.refreshRunningApps),
              ),
            ],
          ),
          if (errorMsg != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 10),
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
                      errorMsg,
                      style: TextStyle(color: p.error, fontSize: 12),
                    ),
                  ),
                  TextButton(
                    onPressed: isLoading
                        ? null
                        : (widget.showAllProcesses
                            ? vm.refreshRunningProcesses
                            : vm.refreshRunningApps),
                    child: const Text('Retry', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ),
          if (list.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                state.isConnected
                    ? (widget.showAllProcesses
                        ? 'No processes loaded yet. Tap refresh to query PC.'
                        : 'No windowed apps returned. Tap refresh to query PC.')
                    : 'Connect to PC to inspect and manage running tasks.',
                style: TextStyle(color: p.textMuted, fontSize: 13),
              ),
            )
          else
            GroupedSurface(
              dividerIndent: 32,
              children: [
                for (final app in list)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: app.responding ? p.success : p.error,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                app.title.isNotEmpty ? app.title : app.name,
                                style: TextStyle(
                                  color: p.textPrimary,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                '${app.name} · PID ${app.pid} · ${app.memoryMb} MB',
                                style: TextStyle(color: p.textMuted, fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                        if (!widget.showAllProcesses) ...[
                          IconButton(
                            icon: Icon(
                              Icons.minimize_rounded,
                              size: 18,
                              color: p.textSecondary,
                            ),
                            tooltip: 'Minimize window',
                            onPressed: () => _runAndNotify(vm.minimizeApp(app.pid)),
                          ),
                          IconButton(
                            icon: Icon(
                              Icons.crop_square_rounded,
                              size: 17,
                              color: p.textSecondary,
                            ),
                            tooltip: 'Maximize / restore window',
                            onPressed: () => _runAndNotify(vm.maximizeApp(app.pid)),
                          ),
                        ],
                        if (!widget.showAllProcesses) ...[
                          IconButton(
                            icon: Icon(
                              Icons.open_in_new_rounded,
                              size: 18,
                              color: p.primary,
                            ),
                            tooltip: 'Focus window',
                            onPressed: () => _runAndNotify(vm.focusApp(app.pid)),
                          ),
                          IconButton(
                            icon: Icon(
                              Icons.close_rounded,
                              size: 18,
                              color: p.textSecondary,
                            ),
                            tooltip: 'Close gracefully',
                            onPressed: () => _runAndNotify(
                              vm.closeApp(app.pid, isProcessView: widget.showAllProcesses),
                            ),
                          ),
                        ],
                        IconButton(
                          icon: Icon(
                            Icons.cancel_outlined,
                            size: 18,
                            color: p.error,
                          ),
                          tooltip: 'Force kill',
                          onPressed: () => _confirmKill(app),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
