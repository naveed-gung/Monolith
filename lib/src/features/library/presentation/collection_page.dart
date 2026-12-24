import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../../app/state/app_controller.dart';
import '../../../app/state/app_scope.dart';
import '../../../app/theme/design_tokens.dart';
import '../../../core/models/music_models.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/atmosphere.dart';
import '../../../core/widgets/pressable.dart';
import '../../../core/widgets/track_artwork.dart';
import 'track_actions.dart';

enum CollectionKind { artist, album, playlist, smart }

/// Automatic playlists, worked out from the library and listening history.
enum SmartMix {
  recentlyPlayed('Recently played', 'What you listened to last'),
  recentlyAdded('Recently added', 'New in your library'),
  mostPlayed('Most played', 'Your heavy rotation'),
  neverPlayed('Never played', 'Songs still waiting for you');

  const SmartMix(this.title, this.description);
  final String title;
  final String description;

  PhosphorIconData get icon => switch (this) {
    recentlyPlayed => PhosphorIcons.clockCounterClockwise(),
    recentlyAdded => PhosphorIcons.clock(),
    mostPlayed => PhosphorIcons.chartBar(),
    neverPlayed => PhosphorIcons.sparkle(),
  };

  List<Track> tracks(MonolithController c) => switch (this) {
    recentlyPlayed => c.recentlyPlayed,
    recentlyAdded => c.recentlyAdded,
    mostPlayed => c.mostPlayed,
    neverPlayed => c.neverPlayed,
  };
}

/// The shell's inner navigator: pages pushed here keep the mini player and the
/// bottom bar on screen.
final shellNavigatorKey = GlobalKey<NavigatorState>();

typedef _CollectionArgs = ({CollectionKind kind, String name, bool fromPlayer});

/// Opens an artist, album, playlist or mix page.
///
/// From the player, the page is put in place first and the player then closes
/// over it, so only one thing moves. [closeCollection] plays that backwards.
void openCollection(BuildContext context, CollectionKind kind, String name) {
  final controller = AppScope.read(context);
  final navigator = shellNavigatorKey.currentState ?? Navigator.of(context);
  final fromPlayer = controller.isPlayerOpen;
  final top = _topRoute(navigator)?.settings.arguments;
  controller.closePlayer();
  // A double tap, or a player link to the page already underneath.
  if (top is _CollectionArgs && top.kind == kind && top.name == name) return;
  final still = MediaQuery.disableAnimationsOf(context);
  navigator.push(
    PageRouteBuilder<void>(
      settings: RouteSettings(
        arguments: (kind: kind, name: name, fromPlayer: fromPlayer),
      ),
      transitionDuration: still || fromPlayer
          ? Duration.zero
          : AppMotion.durMedium,
      reverseTransitionDuration: still ? Duration.zero : AppMotion.durPageBack,
      pageBuilder: (_, _, _) => CollectionPage(kind: kind, name: name),
      transitionsBuilder: collectionTransition,
    ),
  );
}

/// Leaves the top collection page: back to the player when it was opened from
/// there, otherwise to the page before it.
void closeCollection(BuildContext context) {
  final navigator = shellNavigatorKey.currentState ?? Navigator.of(context);
  final route = _topRoute(navigator);
  final args = route?.settings.arguments;
  final controller = AppScope.read(context);
  if (route == null ||
      args is! _CollectionArgs ||
      !args.fromPlayer ||
      controller.currentTrack == null) {
    navigator.maybePop();
    return;
  }
  controller.openPlayer();
  // Drop the page once the player covers it, so nothing jumps in view.
  Future<void>.delayed(AppMotion.durSlow + AppMotion.durFast, () {
    if (route.isActive && controller.isPlayerOpen) navigator.removeRoute(route);
  });
}

Route<dynamic>? _topRoute(NavigatorState navigator) {
  Route<dynamic>? top;
  navigator.popUntil((route) {
    top = route;
    return true;
  });
  return top;
}

Widget collectionTransition(
  BuildContext context,
  Animation<double> animation,
  Animation<double> secondary,
  Widget child,
) => _PageMotion(animation: animation, secondary: secondary, child: child);

/// Shared-axis motion: the new page slides in from the right while the old one
/// drifts left and fades. Back plays it in reverse.
///
/// Stateful so each [CurvedAnimation] lives as long as the route: it keeps its
/// curve when back is pressed halfway, where a rebuilt one would jump.
class _PageMotion extends StatefulWidget {
  const _PageMotion({
    required this.animation,
    required this.secondary,
    required this.child,
  });
  final Animation<double> animation;
  final Animation<double> secondary;
  final Widget child;

  @override
  State<_PageMotion> createState() => _PageMotionState();
}

class _PageMotionState extends State<_PageMotion> {
  late final _enter = _curved(widget.animation);
  late final _leave = _curved(widget.secondary);

  CurvedAnimation _curved(Animation<double> parent) => CurvedAnimation(
    parent: parent,
    curve: AppMotion.emphasized,
    reverseCurve: AppMotion.emphasized.flipped,
  );

  @override
  void dispose() {
    _enter.dispose();
    _leave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SlideTransition(
    position: Tween(
      begin: Offset.zero,
      end: const Offset(-0.25, 0),
    ).animate(_leave),
    child: FadeTransition(
      opacity: ReverseAnimation(_leave),
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0.3, 0),
          end: Offset.zero,
        ).animate(_enter),
        child: FadeTransition(opacity: _enter, child: widget.child),
      ),
    ),
  );
}

String songCount(int n) => n == 1 ? '1 song' : '$n songs';

String _totalTime(Iterable<Track> tracks) {
  final minutes = tracks
      .fold(Duration.zero, (sum, t) => sum + t.duration)
      .inMinutes;
  if (minutes == 0) return '';
  final hours = minutes ~/ 60;
  return hours == 0 ? ' • $minutes min' : ' • $hours hr ${minutes % 60} min';
}

/// Square cover: four covers for a mix, one for a short list, an icon when
/// there is nothing to show yet.
class CollectionCover extends StatelessWidget {
  const CollectionCover({
    super.key,
    required this.tracks,
    required this.icon,
    this.collage = true,
    this.radius = AppRadii.md,
  });
  final List<Track> tracks;
  final PhosphorIconData icon;
  final bool collage;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget art(int i) => Expanded(
      child: TrackArtwork(track: tracks[i], borderRadius: BorderRadius.zero),
    );
    return AspectRatio(
      aspectRatio: 1,
      child: ClipRRect(
        borderRadius: AppRadii.all(radius),
        child: switch (tracks.length) {
          0 => ColoredBox(
            color: scheme.primaryContainer,
            child: Center(
              child: PhosphorIcon(icon, color: scheme.onPrimaryContainer),
            ),
          ),
          >= 4 when collage => Column(
            children: [
              for (final row in const [0, 2])
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [art(row), art(row + 1)],
                  ),
                ),
            ],
          ),
          _ => TrackArtwork(
            track: tracks.first,
            borderRadius: BorderRadius.zero,
          ),
        },
      ),
    );
  }
}

/// Cover, title and subtitle, for shelves and grids.
class CollectionCard extends StatelessWidget {
  const CollectionCard({
    super.key,
    required this.cover,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.onLongPress,
    this.centered = false,
  });
  final Widget cover;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: centered
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          cover,
          const SizedBox(height: AppSpacing.sm),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: AppType.label,
            ),
          ),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// Titled horizontal row of [CollectionCard]s.
class Shelf extends StatelessWidget {
  const Shelf({
    super.key,
    required this.title,
    required this.itemCount,
    required this.itemBuilder,
    this.onSeeAll,
  });
  final String title;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final VoidCallback? onSeeAll;

  static const _cardWidth = 136.0;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(
              left: AppSpacing.screenInset,
              right: AppSpacing.sm,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: AppType.title,
                          letterSpacing: AppType.trackSnug,
                        ),
                      ),
                    ),
                  ),
                  if (onSeeAll != null)
                    TextButton(
                      onPressed: onSeeAll,
                      child: Text('See all', semanticsLabel: 'See all, $title'),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          SizedBox(
            height:
                _cardWidth +
                AppSpacing.lg +
                MediaQuery.textScalerOf(context).scale(44),
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.screenInset,
              ),
              scrollDirection: Axis.horizontal,
              itemCount: itemCount,
              separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.lg),
              itemBuilder: (context, i) =>
                  SizedBox(width: _cardWidth, child: itemBuilder(context, i)),
            ),
          ),
        ],
      ),
    );
  }
}

class CollectionPage extends StatefulWidget {
  const CollectionPage({super.key, required this.kind, required this.name});
  final CollectionKind kind;
  final String name;

  @override
  State<CollectionPage> createState() => _CollectionPageState();
}

enum _CollectionAction { playNext, playLast, rename, delete }

class _CollectionPageState extends State<CollectionPage> {
  // Changes when the playlist is renamed from this page.
  late String _name = widget.name;
  final _scroll = ScrollController();
  final _showTitle = ValueNotifier(false);

  bool get _isPlaylist => widget.kind == CollectionKind.playlist;

  SmartMix get _mix => SmartMix.values.firstWhere((m) => m.title == _name);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() => _showTitle.value = _scroll.offset > 260);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _showTitle.dispose();
    super.dispose();
  }

  Future<void> _onAction(
    _CollectionAction action,
    MonolithController controller,
    List<Track> tracks,
  ) async {
    switch (action) {
      case _CollectionAction.playNext:
        controller.playNext(tracks);
        showAppMessage(context, 'Playing next.');
      case _CollectionAction.playLast:
        controller.playLast(tracks);
        showAppMessage(context, 'Added to the queue.');
      case _CollectionAction.rename:
        final to = await askPlaylistName(
          context,
          title: 'Rename playlist',
          action: 'Rename',
          initial: _name,
        );
        if (to == null || to == _name || !mounted) return;
        if (controller.renamePlaylist(_name, to)) {
          setState(() => _name = to);
        } else {
          showAppMessage(context, 'You already have a playlist named "$to".');
        }
      case _CollectionAction.delete:
        final ok = await confirmDestructive(
          context,
          title: 'Delete playlist',
          message: 'Delete "$_name"? The songs stay in your library.',
        );
        if (!ok || !mounted) return;
        Navigator.of(context).pop();
        controller.deletePlaylist(_name);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.watch(context);
    final scheme = Theme.of(context).colorScheme;
    final tracks = switch (widget.kind) {
      CollectionKind.artist => controller.tracksForArtist(_name),
      CollectionKind.album => controller.tracksForAlbum(_name),
      CollectionKind.playlist => controller.tracksForPlaylist(_name),
      CollectionKind.smart => _mix.tracks(controller),
    };
    final canPlay = tracks.any((t) => t.canPlay);
    final canEdit =
        _isPlaylist && _name != MonolithController.favoritesPlaylist;

    // One lead song per album, for the artist page.
    final albums = <String, Track>{};
    if (widget.kind == CollectionKind.artist) {
      for (final t in tracks) {
        if (t.album.isNotEmpty) albums.putIfAbsent(t.album, () => t);
      }
    }

    return Material(
      color: scheme.surface,
      child: Stack(
        children: [
          const Positioned.fill(child: Atmosphere()),
          CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverAppBar(
                pinned: true,
                backgroundColor: scheme.surface,
                surfaceTintColor: Colors.transparent,
                leading: IconButton(
                  tooltip: 'Back',
                  icon: PhosphorIcon(AppIcons.back),
                  onPressed: () => closeCollection(context),
                ),
                title: ValueListenableBuilder(
                  valueListenable: _showTitle,
                  builder: (_, show, child) => ExcludeSemantics(
                    excluding: !show,
                    child: AnimatedOpacity(
                      opacity: show ? 1 : 0,
                      duration: AppMotion.durFast,
                      child: child,
                    ),
                  ),
                  child: Text(_name, overflow: TextOverflow.ellipsis),
                ),
                actions: [
                  if (canPlay || canEdit)
                    PopupMenuButton<_CollectionAction>(
                      tooltip: 'More options',
                      icon: PhosphorIcon(AppIcons.more),
                      onSelected: (a) => _onAction(a, controller, tracks),
                      itemBuilder: (_) => [
                        if (canPlay) ...const [
                          PopupMenuItem(
                            value: _CollectionAction.playNext,
                            child: Text('Play next'),
                          ),
                          PopupMenuItem(
                            value: _CollectionAction.playLast,
                            child: Text('Add to queue'),
                          ),
                        ],
                        if (canEdit) ...[
                          const PopupMenuItem(
                            value: _CollectionAction.rename,
                            child: Text('Rename'),
                          ),
                          const PopupMenuDivider(),
                          PopupMenuItem(
                            value: _CollectionAction.delete,
                            child: Text(
                              'Delete playlist',
                              style: TextStyle(color: scheme.error),
                            ),
                          ),
                        ],
                      ],
                    ),
                ],
              ),
              SliverToBoxAdapter(child: _header(controller, tracks, canPlay)),
              if (albums.length > 1)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.lg),
                    child: Shelf(
                      title: 'Albums',
                      itemCount: albums.length,
                      itemBuilder: (context, i) {
                        final lead = albums.values.elementAt(i);
                        return CollectionCard(
                          cover: CollectionCover(
                            tracks: [lead],
                            icon: AppIcons.album,
                          ),
                          title: lead.album,
                          subtitle: songCount(
                            tracks.where((t) => t.album == lead.album).length,
                          ),
                          onTap: () => openCollection(
                            context,
                            CollectionKind.album,
                            lead.album,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              if (tracks.isEmpty)
                SliverToBoxAdapter(child: _empty(controller))
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.screenInset,
                    0,
                    AppSpacing.sm,
                    120,
                  ),
                  sliver: SliverList.builder(
                    itemCount: tracks.length,
                    itemBuilder: (_, i) => TrackRow(
                      key: ValueKey(tracks[i].id),
                      track: tracks[i],
                      playlistName: _isPlaylist ? _name : null,
                      onTap: () =>
                          controller.selectTrack(tracks[i], queue: tracks),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _header(
    MonolithController controller,
    List<Track> tracks,
    bool canPlay,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isArtist = widget.kind == CollectionKind.artist;
    final artists = {for (final t in tracks) t.artist};
    final cover = CollectionCover(
      tracks: tracks,
      icon: switch (widget.kind) {
        CollectionKind.artist => AppIcons.person,
        CollectionKind.album => AppIcons.album,
        CollectionKind.playlist => AppIcons.queue,
        CollectionKind.smart => _mix.icon,
      },
      collage: widget.kind.index >= CollectionKind.playlist.index,
      radius: isArtist ? AppRadii.pill : AppRadii.lg,
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.screenInset,
        AppSpacing.sm,
        AppSpacing.screenInset,
        AppSpacing.lg,
      ),
      child: Column(
        children: [
          SizedBox(width: 208, child: cover),
          const SizedBox(height: AppSpacing.xl),
          Semantics(
            header: true,
            child: Text(
              _name,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: AppType.title,
                letterSpacing: AppType.trackTight,
              ),
            ),
          ),
          if (widget.kind == CollectionKind.album && artists.length == 1)
            TextButton(
              onPressed: () => openCollection(
                context,
                CollectionKind.artist,
                artists.single,
              ),
              child: Text(artists.single, overflow: TextOverflow.ellipsis),
            )
          else
            const SizedBox(height: AppSpacing.xs),
          Text(
            [
              if (widget.kind == CollectionKind.smart) '${_mix.description}\n',
              songCount(tracks.length),
              _totalTime(tracks),
            ].join(),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          if (tracks.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.lg),
            PlayShuffleButtons(
              onPlay: canPlay ? () => controller.playCollection(tracks) : null,
              onShuffle: canPlay
                  ? () => controller.playCollection(tracks, shuffle: true)
                  : null,
            ),
          ],
        ],
      ),
    );
  }

  Widget _empty(MonolithController controller) => Padding(
    padding: const EdgeInsets.all(AppSpacing.xl),
    child: Column(
      children: [
        Text(
          _isPlaylist
              ? 'Open the menu on any song and choose "Add to playlist".'
              : 'No songs here right now.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: AppSpacing.lg),
        FilledButton(
          onPressed: () {
            Navigator.of(context).popUntil((r) => r.isFirst);
            controller.selectTab(AppTab.songs);
          },
          child: const Text('Browse songs'),
        ),
      ],
    ),
  );
}

class PlayShuffleButtons extends StatelessWidget {
  const PlayShuffleButtons({
    super.key,
    required this.onPlay,
    required this.onShuffle,
  });
  final VoidCallback? onPlay;
  final VoidCallback? onShuffle;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: FilledButton.icon(
          key: const Key('collection-play'),
          onPressed: onPlay,
          icon: PhosphorIcon(AppIcons.play, size: 18),
          label: const Text('Play'),
        ),
      ),
      const SizedBox(width: AppSpacing.md),
      Expanded(
        child: FilledButton.tonalIcon(
          key: const Key('collection-shuffle'),
          // The theme paints every filled button in the accent colour; Play is
          // the one primary action here.
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(
              context,
            ).colorScheme.surfaceContainerHighest,
            foregroundColor: Theme.of(context).colorScheme.onSurface,
          ),
          onPressed: onShuffle,
          icon: PhosphorIcon(AppIcons.shuffle, size: 18),
          label: const Text('Shuffle'),
        ),
      ),
    ],
  );
}

/// Asks for a playlist name. Null when cancelled or left empty.
Future<String?> askPlaylistName(
  BuildContext context, {
  required String title,
  required String action,
  String initial = '',
}) async {
  final field = TextEditingController(text: initial);
  final name = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: field,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Playlist name'),
        textCapitalization: TextCapitalization.words,
        onSubmitted: (value) => Navigator.pop(ctx, value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, field.text),
          child: Text(action),
        ),
      ],
    ),
  );
  final trimmed = name?.trim() ?? '';
  return trimmed.isEmpty ? null : trimmed;
}
