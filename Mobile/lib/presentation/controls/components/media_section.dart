import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';

class MediaSection extends StatelessWidget {
  final bool isPlaying;
  final double volume;
  final bool isMuted;
  final String? songName;
  final String? artistName;
  final VoidCallback onPlayPause;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final ValueChanged<double> onVolumeChanged;
  final ValueChanged<double> onVolumeChangeEnd;
  final VoidCallback onMuteToggle;

  const MediaSection({
    super.key,
    required this.isPlaying,
    required this.volume,
    required this.isMuted,
    this.songName,
    this.artistName,
    required this.onPlayPause,
    required this.onPrevious,
    required this.onNext,
    required this.onVolumeChanged,
    required this.onVolumeChangeEnd,
    required this.onMuteToggle,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: p.border, width: 1),
        ),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: p.primaryTint,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.music_note_rounded,
                    color: p.primary,
                    size: 26,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        songName ?? 'Media Playback',
                        style: TextStyle(
                          color: p.textPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        artistName ?? 'PC System Audio',
                        style: TextStyle(color: p.textMuted, fontSize: 13),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                Text(
                  isMuted ? 'Muted' : '${(volume * 100).round()}%',
                  style: TextStyle(
                    color: isMuted ? p.error : p.primary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                IconButton(
                  icon: Icon(
                    Icons.skip_previous_rounded,
                    color: p.textPrimary,
                    size: 28,
                  ),
                  onPressed: onPrevious,
                ),
                Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    color: p.primary,
                    shape: BoxShape.circle,
                  ),
                  child: IconButton(
                    icon: Icon(
                      isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 30,
                    ),
                    onPressed: onPlayPause,
                  ),
                ),
                IconButton(
                  icon: Icon(
                    Icons.skip_next_rounded,
                    color: p.textPrimary,
                    size: 28,
                  ),
                  onPressed: onNext,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                  icon: Icon(
                    isMuted || volume == 0
                        ? Icons.volume_off_rounded
                        : Icons.volume_down_rounded,
                    color: isMuted ? p.error : p.textSecondary,
                    size: 22,
                  ),
                  tooltip: isMuted ? 'Unmute' : 'Mute',
                  onPressed: onMuteToggle,
                ),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: isMuted ? p.textDisabled : p.primary,
                      inactiveTrackColor: p.borderStrong,
                      thumbColor: isMuted ? p.textMuted : p.textPrimary,
                      overlayColor: p.primaryTint,
                      trackHeight: 4,
                      thumbShape:
                          const RoundSliderThumbShape(enabledThumbRadius: 7),
                    ),
                    child: Slider(
                      value: volume.clamp(0.0, 1.0),
                      onChanged: onVolumeChanged,
                      onChangeEnd: onVolumeChangeEnd,
                    ),
                  ),
                ),
                Icon(Icons.volume_up_rounded, color: p.textSecondary, size: 20),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
