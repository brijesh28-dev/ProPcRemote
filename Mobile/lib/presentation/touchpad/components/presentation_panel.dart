import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/theme/app_colors.dart';

class PresentationPanel extends StatefulWidget {
  final void Function(String command) onSendRaw;
  final void Function(double dx, double dy) onPointerMove;
  final bool hapticFeedback;

  const PresentationPanel({
    super.key,
    required this.onSendRaw,
    required this.onPointerMove,
    this.hapticFeedback = true,
  });

  @override
  State<PresentationPanel> createState() => _PresentationPanelState();
}

class _PresentationPanelState extends State<PresentationPanel> {
  final Stopwatch _stopwatch = Stopwatch();
  Timer? _tickTimer;
  String _elapsedText = '00:00';

  @override
  void dispose() {
    _tickTimer?.cancel();
    _stopwatch.stop();
    super.dispose();
  }

  void _toggleTimer() {
    setState(() {
      if (_stopwatch.isRunning) {
        _stopwatch.stop();
        _tickTimer?.cancel();
      } else {
        _stopwatch.start();
        _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!mounted) return;
          setState(_syncElapsed);
        });
      }
      _syncElapsed();
    });
  }

  void _resetTimer() {
    setState(() {
      _stopwatch.reset();
      _syncElapsed();
    });
  }

  void _syncElapsed() {
    final secs = _stopwatch.elapsed.inSeconds;
    final mins = (secs ~/ 60).toString().padLeft(2, '0');
    final rem = (secs % 60).toString().padLeft(2, '0');
    _elapsedText = '$mins:$rem';
  }

  void _fire(String cmd) {
    if (widget.hapticFeedback) HapticFeedback.lightImpact();
    widget.onSendRaw(cmd);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.border),
            ),
            child: Row(
              children: [
                Icon(Icons.timer_outlined, color: p.primary, size: 20),
                const SizedBox(width: 8),
                Text(
                  _elapsedText,
                  style: TextStyle(
                    color: p.textPrimary,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: _stopwatch.isRunning ? 'Pause timer' : 'Start timer',
                  onPressed: _toggleTimer,
                  icon: Icon(
                    _stopwatch.isRunning ? Icons.pause_circle_filled : Icons.play_circle_filled,
                    color: p.primary,
                  ),
                ),
                IconButton(
                  tooltip: 'Reset timer',
                  onPressed: _resetTimer,
                  icon: Icon(Icons.replay_rounded, color: p.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _DeckActionButton(
                  icon: Icons.play_arrow_rounded,
                  label: 'Start (F5)',
                  onTap: () => _fire('KEY:PRESS:F5'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _DeckActionButton(
                  icon: Icons.visibility_off_outlined,
                  label: 'Blackout (B)',
                  onTap: () => _fire('KEY:PRESS:B'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _DeckActionButton(
                  icon: Icons.stop_rounded,
                  label: 'End (Esc)',
                  onTap: () => _fire('KEY:ESCAPE'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            flex: 2,
            child: Row(
              children: [
                Expanded(
                  child: _SlideNavButton(
                    icon: Icons.arrow_back_rounded,
                    label: 'Previous',
                    onTap: () => _fire('KEY:ARROWLEFT'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: _SlideNavButton(
                    icon: Icons.arrow_forward_rounded,
                    label: 'Next Slide',
                    primary: true,
                    onTap: () => _fire('KEY:ARROWRIGHT'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: GestureDetector(
              onPanUpdate: (d) => widget.onPointerMove(d.delta.dx, d.delta.dy),
              child: Container(
                decoration: BoxDecoration(
                  color: p.surfaceInset,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: p.border),
                ),
                alignment: Alignment.center,
                child: Text(
                  'Slide Pointer Pad — drag to move cursor',
                  style: TextStyle(color: p.textMuted, fontSize: 12),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DeckActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _DeckActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: p.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: p.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: p.textPrimary, size: 18),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.textSecondary, fontSize: 11, fontWeight: FontWeight.w500),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SlideNavButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;

  const _SlideNavButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: primary ? p.primary : p.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: primary ? p.primary : p.border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: primary ? Colors.white : p.textPrimary, size: 32),
            const SizedBox(height: 6),
            Text(
              label,
              style: TextStyle(
                color: primary ? Colors.white : p.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
