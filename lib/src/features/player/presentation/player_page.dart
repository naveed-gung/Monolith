import 'dart:math' as math;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/physics.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../../app/state/app_controller.dart';
import '../../../app/state/app_scope.dart';
import '../../../app/theme/design_tokens.dart';
import '../../../core/models/music_models.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/pressable.dart';
import '../../../core/widgets/track_artwork.dart';
import 'lyrics_sheet.dart';
import '../../library/presentation/collection_page.dart';
import '../../library/presentation/track_actions.dart';
import 'queue_sheet.dart';

class PlayerPage extends StatelessWidget {
  const PlayerPage({
    super.key,
    required this.animation,
    required this.artworkAnimation,
    this.padding = const EdgeInsets.fromLTRB(
      AppSpacing.screenInset,
      AppSpacing.sm,
      AppSpacing.screenInset,
      AppSpacing.xxxl,
    ),
  });

  final Animation<double> animation;
  final Animation<double> artworkAnimation;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.watch(context);

    if (controller.currentTrack == null) {
      return Center(
        child: Padding(
          padding: padding,
          child: Text(
            'Nothing playing',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    if (MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenInset),
        child: Row(
          children: [
            Flexible(
              flex: 2,
              child: _ArtworkSection(
                controller: controller,
                animation: animation,
                artworkAnimation: artworkAnimation,
              ),
            ),
            const SizedBox(width: AppSpacing.xl),
            Expanded(
              flex: 3,
              child: ListView(
                children: [
                  _TrackInfo(controller: controller),
                  const SizedBox(height: AppSpacing.md),
                  _ProgressSection(controller: controller),
                  _TransportControls(controller: controller),
                  const SizedBox(height: AppSpacing.md),
                  _UpNextSection(controller: controller),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return ListView(
      padding: padding,
      physics: const BouncingScrollPhysics(),
      children: [
        _ArtworkSection(
          controller: controller,
          animation: animation,
          artworkAnimation: artworkAnimation,
        ),
        const SizedBox(height: AppSpacing.xxl),
        _TrackInfo(controller: controller),
        const SizedBox(height: AppSpacing.xl),
        _ProgressSection(controller: controller),
        const SizedBox(height: AppSpacing.xl),
        _TransportControls(controller: controller),
        const SizedBox(height: AppSpacing.xxxl),
        _UpNextSection(controller: controller),
      ],
    );
  }

  static String formatDuration(Duration duration) {
    final m = duration.inMinutes;
    final s = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}

// ── Artwork ────────────────────────────────────────────────────────────────

class _ArtworkSection extends StatefulWidget {
  const _ArtworkSection({
    required this.controller,
    required this.animation,
    required this.artworkAnimation,
  });

  final MonolithController controller;
  final Animation<double> animation; // visualizer (fast) — drives bass glow
  final Animation<double> artworkAnimation; // slow rotation (unused now)

  @override
  State<_ArtworkSection> createState() => _ArtworkSectionState();
}

/// Artwork you can throw: drag sideways and it follows the finger; past the
/// commit point (a third of its width, or a flick) a haptic tick marks the
/// point of no return, the cover flies off and the next/previous track slides
/// in from the other side. Released early, it springs home with the finger's
/// velocity. The transport buttons stay the accessible path.
class _ArtworkSectionState extends State<_ArtworkSection>
    with SingleTickerProviderStateMixin {
  late final AnimationController _x;
  bool _armed = false;
  double _width = 1;

  @override
  void initState() {
    super.initState();
    _x = AnimationController.unbounded(vsync: this);
  }

  @override
  void dispose() {
    _x.dispose();
    super.dispose();
  }

  bool get _still => MediaQuery.disableAnimationsOf(context);

  void _onDragUpdate(DragUpdateDetails d) {
    _x.stop();
    _x.value += d.primaryDelta ?? 0;
    final armed = _x.value.abs() > _width / 3;
    if (armed != _armed) {
      _armed = armed;
      widget.controller.hapticSelection();
    }
  }

  Future<void> _onDragEnd(DragEndDetails d) async {
    final v = d.primaryVelocity ?? 0;
    final next = _x.value < 0;
    final commit =
        _armed || (v.abs() > 700 && (v < 0) == next && _x.value.abs() > 12);
    _armed = false;
    if (!commit) {
      _springTo(0, v);
      return;
    }
    widget.controller.hapticLight();
    final out = next ? -_width * 1.2 : _width * 1.2;
    if (_still) {
      _x.value = 0;
    } else {
      await _x.animateTo(
        out,
        duration: AppMotion.durFast,
        curve: AppMotion.exit,
      );
    }
    if (!mounted) return;
    if (next) {
      widget.controller.nextTrack(openPlayer: true);
    } else {
      widget.controller.previousTrack();
    }
    // Enter from the opposite side, then settle with the spring.
    _x.value = _still ? 0 : -out * 0.4;
    _springTo(0, 0);
  }

  void _springTo(double target, double velocity) {
    if (_still) {
      _x.value = target;
      return;
    }
    _x.animateWith(
      SpringSimulation(AppMotion.spring, _x.value, target, velocity),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final track = controller.currentTrack!;
    final size = math.min(MediaQuery.sizeOf(context).width - 64, 320.0);
    _width = size;
    // Paused covers sit back a little and come forward when music starts —
    // the state is felt at a glance, not just read off the play icon.
    final playing = controller.isPlaying || !track.canPlay;
    return Center(
      child: Padding(
        padding: const EdgeInsets.only(top: AppSpacing.xl),
        child: GestureDetector(
          onHorizontalDragUpdate: _onDragUpdate,
          onHorizontalDragEnd: _onDragEnd,
          onHorizontalDragCancel: () => _springTo(0, 0),
          child: AnimatedBuilder(
            animation: _x,
            builder: (context, child) {
              final t = (_x.value / size).clamp(-1.5, 1.5);
              return Opacity(
                opacity: (1 - t.abs() * 0.6).clamp(0.0, 1.0),
                child: Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..translateByDouble(_x.value, 0, 0, 1)
                    ..rotateZ(t * 0.06),
                  child: child,
                ),
              );
            },
            child: AnimatedScale(
              scale: playing || _still ? 1 : 0.86,
              duration: AppMotion.durSlow,
              curve: playing ? AppMotion.release : AppMotion.emphasized,
              child: SizedBox.square(
                dimension: size,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: AppRadii.all(AppRadii.md),
                    boxShadow: playing
                        ? AppElevation.card(Theme.of(context).brightness)
                        : null,
                  ),
                  child: Hero(
                    tag: 'player-artwork-${track.id}',
                    child: TrackArtwork(
                      track: track,
                      borderRadius: AppRadii.all(AppRadii.md),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Track info ─────────────────────────────────────────────────────────────

class _TrackInfo extends StatelessWidget {
  const _TrackInfo({required this.controller});
  final MonolithController controller;

  @override
  Widget build(BuildContext context) {
    final track = controller.currentTrack!;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.headlineMedium?.copyWith(
                      fontWeight: AppType.title,
                      letterSpacing: AppType.trackTight,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  _TrackLink(
                    label: track.artist,
                    hint: 'Open artist',
                    style: textTheme.titleMedium?.copyWith(
                      color: scheme.primary,
                      fontWeight: AppType.body,
                    ),
                    onTap: () => openCollection(
                      context,
                      CollectionKind.artist,
                      track.artist,
                    ),
                  ),
                  if (track.album.isNotEmpty)
                    _TrackLink(
                      label: track.album,
                      hint: 'Open album',
                      style: textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                      onTap: () => openCollection(
                        context,
                        CollectionKind.album,
                        track.album,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FavoriteButton(track: track),
                    IconButton(
                      tooltip: 'More actions',
                      icon: PhosphorIcon(AppIcons.more),
                      onPressed: () => showTrackMenu(context, track),
                    ),
                  ],
                ),
                _SourceBadge(source: track.source),
                if (track.canPlay) ...[
                  const SizedBox(height: AppSpacing.sm),
                  _LyricsButton(controller: controller, track: track),
                ],
              ],
            ),
          ],
        ),
      ],
    );
  }
}

class _LyricsButton extends StatelessWidget {
  const _LyricsButton({required this.controller, required this.track});
  final MonolithController controller;
  final Track track;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TextButton.icon(
      onPressed: () {
        controller.hapticLight();
        showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (_) => LyricsSheet(
            track: track,
            position: controller.positionListenable,
          ),
        );
      },
      icon: Icon(
        Icons.lyrics_outlined,
        size: 16,
        color: scheme.onSurfaceVariant,
      ),
      label: Text(
        'Lyrics',
        style: Theme.of(
          context,
        ).textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
      ),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: 2,
        ),
        minimumSize: const Size(0, 0),
        // Visual stays compact; the hit area is padded to 48 dp.
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
    );
  }
}

class _SourceBadge extends StatelessWidget {
  const _SourceBadge({required this.source});
  final TrackSource source;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final label = switch (source) {
      TrackSource.mock => 'Demo',
      TrackSource.device => 'Library',
      TrackSource.downloaded => 'Downloaded',
      TrackSource.imported => 'Imported',
    };

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: AppRadii.all(AppRadii.pill),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.5),
          width: 0.5,
        ),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: scheme.onSurfaceVariant,
          fontWeight: AppType.label,
          letterSpacing: AppType.trackWide,
        ),
      ),
    );
  }
}

// ── Progress ───────────────────────────────────────────────────────────────

class _ProgressSection extends StatefulWidget {
  const _ProgressSection({required this.controller});
  final MonolithController controller;

  @override
  State<_ProgressSection> createState() => _ProgressSectionState();
}

/// Scrub locally, seek once. The thumb and the elapsed label follow the finger
/// at 60 fps; the audio seeks only on release (seeking every frame stuttered
/// playback and left the label lagging). The track thickens while held so the
/// finger can feel what it grabbed.
class _ProgressSectionState extends State<_ProgressSection> {
  double? _scrub;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final totalDuration = controller.currentTrackDuration;
    final total = PlayerPage.formatDuration(totalDuration);
    final scrubbing = _scrub != null;
    final timeStyle = textTheme.labelSmall?.copyWith(
      color: scheme.onSurfaceVariant,
      fontWeight: AppType.body,
      // Fixed-width digits: 1:11 → 1:12 must not make the label wobble.
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Column(
      children: [
        RepaintBoundary(
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: scrubbing ? 1 : 0),
            duration: scrubbing ? AppMotion.durPress : AppMotion.durRelease,
            curve: AppMotion.standard,
            builder: (context, t, child) => SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4 + 3 * t,
                thumbShape: RoundSliderThumbShape(
                  enabledThumbRadius: 7 + 3 * t,
                  pressedElevation: 2,
                ),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 22),
                activeTrackColor: scheme.primary,
                inactiveTrackColor: scheme.outlineVariant.withValues(
                  alpha: 0.5,
                ),
                thumbColor: Colors.white,
                overlayColor: scheme.primary.withValues(alpha: 0.12),
              ),
              child: child!,
            ),
            child: ValueListenableBuilder<double>(
              valueListenable: controller.progress,
              builder: (_, value, _) => Slider(
                value: (_scrub ?? value).clamp(0.0, 1.0),
                semanticFormatterCallback: (v) =>
                    '${PlayerPage.formatDuration(totalDuration * v)} of $total',
                onChangeStart: (v) {
                  controller.hapticSelection();
                  setState(() => _scrub = v);
                },
                onChanged: (v) => setState(() => _scrub = v),
                onChangeEnd: (v) {
                  controller.hapticLight();
                  setState(() => _scrub = null);
                  controller.setPlaybackProgress(v);
                },
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              RepaintBoundary(
                child: ValueListenableBuilder<Duration>(
                  valueListenable: controller.positionListenable,
                  builder: (_, pos, _) => Text(
                    PlayerPage.formatDuration(
                      _scrub == null ? pos : totalDuration * _scrub!,
                    ),
                    style: scrubbing
                        ? timeStyle?.copyWith(color: scheme.onSurface)
                        : timeStyle,
                  ),
                ),
              ),
              Text(total, style: timeStyle),
            ],
          ),
        ),
      ],
    );
  }
}

// ── Transport ──────────────────────────────────────────────────────────────

class _TransportControls extends StatelessWidget {
  const _TransportControls({required this.controller});
  final MonolithController controller;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final track = controller.currentTrack!;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Shuffle
          _ToggleButton(
            key: const Key('player-shuffle'),
            icon: controller.shuffleEnabled
                ? AppIcons.shuffleFill
                : AppIcons.shuffle,
            active: controller.shuffleEnabled,
            onPressed: () {
              controller.hapticSelection();
              controller.toggleShuffle();
            },
            tooltip: 'Shuffle',
          ),
          // Previous
          _TransportButton(
            key: const Key('player-prev'),
            icon: AppIcons.skipBack,
            onPressed: () {
              controller.hapticLight();
              controller.previousTrack();
            },
            size: 28,
            tooltip: 'Previous',
          ),
          // Play / pause (large)
          Pressable(
            key: const Key('player-play-toggle'),
            scale: 0.9,
            semanticLabel: controller.isPlaying ? 'Pause' : 'Play',
            onTap: track.canPlay
                ? () {
                    controller.hapticMedium();
                    controller.togglePlayback();
                  }
                : null,
            child: Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: scheme.primary,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: scheme.primary.withValues(alpha: 0.36),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Center(
                child: PlayPauseGlyph(
                  playing: controller.isPlaying,
                  color: scheme.onPrimary,
                  size: 30,
                ),
              ),
            ),
          ),
          // Next
          _TransportButton(
            key: const Key('playback-next'),
            icon: AppIcons.skipForward,
            onPressed: () {
              controller.hapticLight();
              controller.nextTrack(openPlayer: true);
            },
            size: 28,
            tooltip: 'Next',
          ),
          // Repeat
          _ToggleButton(
            key: const Key('player-repeat'),
            icon: _repeatIcon(controller.repeatMode),
            active: controller.repeatMode != RepeatMode.off,
            onPressed: () {
              controller.hapticSelection();
              controller.cycleRepeatMode();
            },
            tooltip: 'Repeat',
          ),
        ],
      ),
    );
  }

  static PhosphorIconData _repeatIcon(RepeatMode mode) => switch (mode) {
    RepeatMode.off => AppIcons.repeat,
    RepeatMode.all => AppIcons.repeatFill,
    RepeatMode.one => AppIcons.repeatOne,
  };
}

class _TransportButton extends StatelessWidget {
  const _TransportButton({
    super.key,
    required this.icon,
    required this.onPressed,
    required this.size,
    required this.tooltip,
  });

  final PhosphorIconData icon;
  final VoidCallback? onPressed;
  final double size;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Pressable(
        onTap: onPressed,
        scale: 0.86,
        semanticLabel: tooltip,
        child: PhosphorIcon(
          icon,
          size: size,
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
    );
  }
}

/// Shuffle / repeat. "On" is shown three ways — accent colour, filled glyph
/// and a dot underneath — so it never relies on colour alone.
class _ToggleButton extends StatelessWidget {
  const _ToggleButton({
    super.key,
    required this.icon,
    required this.active,
    required this.onPressed,
    required this.tooltip,
  });

  final PhosphorIconData icon;
  final bool active;
  final VoidCallback onPressed;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = active ? scheme.primary : scheme.onSurfaceVariant;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        toggled: active,
        child: Pressable(
          onTap: onPressed,
          scale: 0.86,
          semanticLabel: tooltip,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 6),
              PhosphorIcon(icon, size: 22, color: color),
              const SizedBox(height: 2),
              AnimatedScale(
                scale: active ? 1 : 0,
                duration: AppMotion.durFast,
                curve: active ? AppMotion.release : AppMotion.exit,
                child: Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Play ⇄ pause as a quick scale-and-fade swap instead of an instant glyph
/// jump. Shared by the full player and the mini player.
class PlayPauseGlyph extends StatelessWidget {
  const PlayPauseGlyph({
    super.key,
    required this.playing,
    required this.color,
    required this.size,
    this.circled = false,
  });

  final bool playing;
  final Color color;
  final double size;
  final bool circled;

  @override
  Widget build(BuildContext context) {
    final icon = circled
        ? (playing ? AppIcons.pauseCircle : AppIcons.playCircle)
        : (playing ? AppIcons.pause : AppIcons.play);
    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : AppMotion.durFast,
      switchInCurve: AppMotion.release,
      switchOutCurve: AppMotion.exit,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.6, end: 1).animate(animation),
          child: child,
        ),
      ),
      child: PhosphorIcon(
        icon,
        key: ValueKey(playing),
        color: color,
        size: size,
      ),
    );
  }
}

// ── Up Next ────────────────────────────────────────────────────────────────

/// Artist or album name that opens its page.
class _TrackLink extends StatelessWidget {
  const _TrackLink({
    required this.label,
    required this.hint,
    required this.style,
    required this.onTap,
  });
  final String label;
  final String hint;
  final TextStyle? style;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    hint: hint,
    child: InkWell(
      onTap: onTap,
      borderRadius: AppRadii.all(AppRadii.sm),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Align(
          alignment: Alignment.centerLeft,
          widthFactor: 1,
          heightFactor: 1,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
      ),
    ),
  );
}

class _UpNextSection extends StatelessWidget {
  const _UpNextSection({required this.controller});
  final MonolithController controller;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Up Next',
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: AppType.title,
                  letterSpacing: AppType.trackSnug,
                ),
              ),
            ),
            TextButton.icon(
              key: const Key('player-queue'),
              onPressed: () => showQueueSheet(context),
              icon: PhosphorIcon(AppIcons.queue, size: 18),
              label: const Text('Queue'),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        if (controller.upNextTracks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
            child: Text(
              'End of queue',
              style: textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          )
        else
          for (final track in controller.upNextTracks) ...[
            _QueueTile(track: track),
            Divider(
              height: 1,
              color: scheme.outlineVariant.withValues(alpha: 0.4),
            ),
          ],
      ],
    );
  }
}

class _QueueTile extends StatelessWidget {
  const _QueueTile({required this.track});
  final Track track;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.read(context);
    final scheme = Theme.of(context).colorScheme;

    return InkWell(
      onTap: () {
        controller.hapticSelection();
        controller.selectQueuedTrack(track);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
        child: Row(
          children: [
            SizedBox(
              width: 48,
              height: 48,
              child: TrackArtwork(
                track: track,
                borderRadius: AppRadii.all(AppRadii.sm),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(
                      context,
                    ).textTheme.bodyMedium?.copyWith(fontWeight: AppType.label),
                  ),
                  Text(
                    track.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            PhosphorIcon(
              AppIcons.caretRight,
              size: 18,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}
