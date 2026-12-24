import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../../app/state/app_controller.dart';
import '../../../app/state/app_scope.dart';
import '../../../app/theme/design_tokens.dart';
import '../../../core/models/music_models.dart';
import '../../../core/widgets/pressable.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/track_artwork.dart';
import '../../../shared/widgets/app_download_indicator.dart';
import '../../nearby/presentation/nearby_page.dart';
import 'collection_page.dart';
import 'track_actions.dart';

enum _SortOrder { aToZ, zToA, newest, oldest }

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key, this.onOpenSettings, this.onSwipeToNextTab});
  final VoidCallback? onOpenSettings;
  final VoidCallback? onSwipeToNextTab;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  _SortOrder _sortOrder = _SortOrder.aToZ;
  // ── Sort helpers ────────────────────────────────────────────────────────

  List<Track> _sortedTracks(List<Track> src) {
    final list = [...src];
    switch (_sortOrder) {
      case _SortOrder.aToZ:
        list.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
      case _SortOrder.zToA:
        list.sort(
          (a, b) => b.title.toLowerCase().compareTo(a.title.toLowerCase()),
        );
      case _SortOrder.newest:
        return list.reversed.toList();
      case _SortOrder.oldest:
        break; // keep insertion order
    }
    return list;
  }

  List<String> _sortedStrings(List<String> src) {
    final list = [...src];
    switch (_sortOrder) {
      case _SortOrder.aToZ:
        list.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      case _SortOrder.zToA:
        list.sort((a, b) => b.toLowerCase().compareTo(a.toLowerCase()));
      case _SortOrder.newest:
        return list.reversed.toList();
      case _SortOrder.oldest:
        break;
    }
    return list;
  }

  // ── Track actions ────────────────────────────────────────────────────────

  void _showMsg(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  // ── Create playlist ───────────────────────────────────────────────────────

  Future<void> _createPlaylist(MonolithController controller) async {
    final name = await askPlaylistName(
      context,
      title: 'New playlist',
      action: 'Create',
    );
    if (name == null || !mounted) return;
    if (!controller.playlistNames.contains(name)) {
      controller.createEmptyPlaylist(name);
    }
    openCollection(context, CollectionKind.playlist, name);
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.watch(context);
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isLight = Theme.of(context).brightness == Brightness.light;

    final sortBtn = PopupMenuButton<_SortOrder>(
      tooltip: 'Sort',
      padding: EdgeInsets.zero,
      icon: PhosphorIcon(
        PhosphorIcons.arrowsDownUp(),
        size: 18,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      initialValue: _sortOrder,
      onSelected: (o) => setState(() => _sortOrder = o),
      itemBuilder: (_) => const [
        PopupMenuItem(value: _SortOrder.aToZ, child: Text('A → Z')),
        PopupMenuItem(value: _SortOrder.zToA, child: Text('Z → A')),
        PopupMenuItem(value: _SortOrder.newest, child: Text('Newest first')),
        PopupMenuItem(value: _SortOrder.oldest, child: Text('Oldest first')),
      ],
    );
    final contentSliver = switch (controller.selectedCategory) {
      LibraryCategory.tracks => _TracksSilver(
        controller: controller,
        sortedTracks: _sortedTracks(controller.tracks),
        sortButton: sortBtn,
      ),
      LibraryCategory.artists => _ArtistSliver(
        controller: controller,
        sortedArtists: _sortedStrings(controller.libraryArtists),
        onDrillIn: (name) =>
            openCollection(context, CollectionKind.artist, name),
        sortButton: sortBtn,
      ),
      LibraryCategory.albums => _AlbumSliver(
        controller: controller,
        sortedHighlights: _sortedTracks(controller.albumHighlights),
        onDrillIn: (name) =>
            openCollection(context, CollectionKind.album, name),
        sortButton: sortBtn,
      ),
      LibraryCategory.playlists => _PlaylistSliver(
        controller: controller,
        sortedPlaylists: _sortedStrings(controller.playlistNames),
        onDrillIn: (kind, name) => openCollection(context, kind, name),
        onCreatePlaylist: () => _createPlaylist(controller),
        sortButton: sortBtn,
      ),
    };

    final categories = LibraryCategory.values;

    // A first run shows one clear action instead of tabs over empty lists.
    final hasContent =
        controller.tracks.isNotEmpty ||
        controller.isLibraryLoading ||
        controller.playlistNames.isNotEmpty;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        if (velocity < -250) {
          // Swiped left -> advance sub-tab, or at end switch to next screen
          final curIndex = categories.indexOf(controller.selectedCategory);
          if (curIndex < categories.length - 1) {
            controller.hapticLight();
            controller.selectLibraryCategory(categories[curIndex + 1]);
          } else {
            widget.onSwipeToNextTab?.call();
          }
        } else if (velocity > 250) {
          // Swiped right -> previous sub-tab
          final curIndex = categories.indexOf(controller.selectedCategory);
          if (curIndex > 0) {
            controller.hapticLight();
            controller.selectLibraryCategory(categories[curIndex - 1]);
          }
        }
      },
      child: CustomScrollView(
        physics: const BouncingScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.screenInset,
                20,
                AppSpacing.sm,
                24,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'MONOLITH',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.labelSmall?.copyWith(
                            letterSpacing: 2.4,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Your library',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.headlineLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                            letterSpacing: -1,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          controller.isLibraryLoading
                              ? 'Finding your music…'
                              : '${controller.tracks.length} ${controller.tracks.length == 1 ? 'song' : 'songs'} · On this device',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const Key('nearby-button'),
                    onPressed: () {
                      controller.hapticSelection();
                      openNearbyPage(context);
                    },
                    tooltip: 'Share with nearby Monolith',
                    icon: PhosphorIcon(PhosphorIcons.broadcast(), size: 22),
                  ),
                  Theme(
                    data: Theme.of(context).copyWith(
                      popupMenuTheme: PopupMenuThemeData(
                        color: isLight ? Colors.white : const Color(0xFF161A24),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(
                            color: isLight
                                ? Colors.black.withValues(alpha: 0.08)
                                : Colors.white.withValues(alpha: 0.12),
                          ),
                        ),
                        elevation: 12,
                      ),
                    ),
                    child: PopupMenuButton<String>(
                      tooltip: 'Import music',
                      offset: const Offset(0, 42),
                      elevation: 8,
                      icon: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: isLight
                              ? Colors.black.withValues(alpha: 0.04)
                              : Colors.white.withValues(alpha: 0.06),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isLight
                                ? Colors.black.withValues(alpha: 0.06)
                                : Colors.white.withValues(alpha: 0.08),
                          ),
                        ),
                        child: Icon(
                          Icons.add_rounded,
                          size: 20,
                          color: scheme.onSurface,
                        ),
                      ),
                      onSelected: (source) async {
                        final String? message;
                        if (source == 'music_all') {
                          message = await controller
                              .importAllFromMusicLibrary();
                        } else if (source == 'music') {
                          message = await controller.importFromMusicLibrary();
                        } else {
                          message = await controller.importAudioFiles();
                        }
                        if (message != null) _showMsg(message);
                      },
                      itemBuilder: (_) => [
                        if (controller.supportsAppleMusicImportPrompt) ...[
                          PopupMenuItem(
                            value: 'music_all',
                            height: 44,
                            child: Row(
                              children: [
                                PhosphorIcon(
                                  PhosphorIcons.musicNotesSimple(),
                                  size: 18,
                                  color: scheme.primary,
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  'Import All from Music',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: scheme.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'music',
                            height: 44,
                            child: Row(
                              children: [
                                PhosphorIcon(
                                  PhosphorIcons.checkSquareOffset(),
                                  size: 18,
                                  color: scheme.primary,
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  'Select from Music…',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: scheme.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        PopupMenuItem(
                          value: 'files',
                          height: 44,
                          child: Row(
                            children: [
                              PhosphorIcon(
                                PhosphorIcons.folderSimple(),
                                size: 18,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 12),
                              Text(
                                'From Files',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.onSurface,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const Key('settings-button'),
                    onPressed: widget.onOpenSettings,
                    tooltip: 'Settings',
                    icon: PhosphorIcon(AppIcons.settings, size: 22),
                  ),
                ],
              ),
            ),
          ),
          const SliverToBoxAdapter(child: AppDownloadIndicator()),

          // ── Library error banner ─────────────────────────────────────
          if (controller.libraryError != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.screenInset,
                  AppSpacing.lg,
                  AppSpacing.screenInset,
                  0,
                ),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    AppSpacing.sm,
                    AppSpacing.sm,
                    AppSpacing.sm,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.errorContainer,
                    borderRadius: AppRadii.all(AppRadii.md),
                  ),
                  child: Row(
                    children: [
                      PhosphorIcon(
                        PhosphorIcons.warning(),
                        size: 18,
                        color: scheme.error,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          controller.libraryError!,
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onErrorContainer,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => controller.refreshLibrary(
                          retryPermissionRequest: true,
                        ),
                        child: const Text('Retry'),
                      ),
                      IconButton(
                        icon: PhosphorIcon(AppIcons.close, size: 16),
                        color: scheme.onErrorContainer,
                        tooltip: 'Dismiss',
                        onPressed: () => controller.clearLibraryError(),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          if (controller.tracks.isEmpty && !controller.isLibraryLoading)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.screenInset,
                  vertical: AppSpacing.xxl,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.library_music_outlined,
                      size: 40,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Make room for your favorites.',
                      style: textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Bring songs from Music or Files. Your collection stays on your phone.',
                      style: textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () async {
                        final message = await controller.importAudioFiles();
                        if (message != null) _showMsg(message);
                      },
                      icon: const Icon(Icons.add),
                      label: const Text('Import songs'),
                    ),
                  ],
                ),
              ),
            ),
          // ── Category selector ─────────────────────────────────────────
          if (hasContent)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.screenInset,
                  0,
                  AppSpacing.screenInset,
                  AppSpacing.sm,
                ),
                child: _CategoryTabs(
                  selected: controller.selectedCategory,
                  onSelected: controller.selectLibraryCategory,
                ),
              ),
            ),

          if (controller.tracks.isNotEmpty &&
              controller.selectedCategory == LibraryCategory.tracks)
            SliverToBoxAdapter(child: _HomeShelves(controller: controller)),

          // ── Content ───────────────────────────────────────────────────
          if (hasContent)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.screenInset,
                AppSpacing.md,
                AppSpacing.screenInset,
                180,
              ),
              sliver: contentSliver,
            ),
        ],
      ),
    );
  }
}

// ── Now Playing Hero ────────────────────────────────────────────────────────

class _HomeShelves extends StatelessWidget {
  const _HomeShelves({required this.controller});
  final MonolithController controller;

  @override
  Widget build(BuildContext context) {
    final favorites = controller.tracksForPlaylist(
      MonolithController.favoritesPlaylist,
    );
    final mixes = [
      for (final mix in SmartMix.values)
        if (mix.tracks(controller).isNotEmpty) mix,
    ];
    final hasFavorites = favorites.isNotEmpty;
    final artists = controller.libraryArtists;
    final albums = controller.albumHighlights;

    Widget songs(SmartMix mix) {
      final tracks = mix.tracks(controller);
      if (tracks.isEmpty) return const SizedBox.shrink();
      return Shelf(
        title: mix.title,
        itemCount: tracks.length.clamp(0, 12),
        onSeeAll: () =>
            openCollection(context, CollectionKind.smart, mix.title),
        itemBuilder: (context, i) => CollectionCard(
          cover: CollectionCover(tracks: [tracks[i]], icon: mix.icon),
          title: tracks[i].title,
          subtitle: tracks[i].artist,
          onTap: () => controller.selectTrack(
            tracks[i],
            openPlayer: true,
            queue: tracks,
          ),
          onLongPress: () => showTrackMenu(context, tracks[i]),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.screenInset,
            AppSpacing.sm,
            AppSpacing.screenInset,
            0,
          ),
          child: PlayShuffleButtons(
            onPlay: () => controller.playCollection(controller.tracks),
            onShuffle: () =>
                controller.playCollection(controller.tracks, shuffle: true),
          ),
        ),
        songs(SmartMix.recentlyPlayed),
        if (hasFavorites || mixes.isNotEmpty)
          Shelf(
            title: 'Made for you',
            itemCount: mixes.length + (hasFavorites ? 1 : 0),
            itemBuilder: (context, i) {
              if (hasFavorites && i == 0) {
                return CollectionCard(
                  cover: CollectionCover(
                    tracks: favorites,
                    icon: AppIcons.heartFill,
                  ),
                  title: MonolithController.favoritesPlaylist,
                  subtitle: songCount(favorites.length),
                  onTap: () => openCollection(
                    context,
                    CollectionKind.playlist,
                    MonolithController.favoritesPlaylist,
                  ),
                );
              }
              final mix = mixes[hasFavorites ? i - 1 : i];
              final tracks = mix.tracks(controller);
              return CollectionCard(
                cover: CollectionCover(tracks: tracks, icon: mix.icon),
                title: mix.title,
                subtitle: songCount(tracks.length),
                onTap: () =>
                    openCollection(context, CollectionKind.smart, mix.title),
              );
            },
          ),
        songs(SmartMix.recentlyAdded),
        if (artists.length > 1)
          Shelf(
            title: 'Artists',
            itemCount: artists.length.clamp(0, 12),
            onSeeAll: () =>
                controller.selectLibraryCategory(LibraryCategory.artists),
            itemBuilder: (context, i) {
              final tracks = controller.tracksForArtist(artists[i]);
              return CollectionCard(
                cover: CollectionCover(
                  tracks: tracks,
                  icon: AppIcons.person,
                  collage: false,
                  radius: AppRadii.pill,
                ),
                title: artists[i],
                subtitle: songCount(tracks.length),
                centered: true,
                onTap: () =>
                    openCollection(context, CollectionKind.artist, artists[i]),
              );
            },
          ),
        if (albums.length > 1)
          Shelf(
            title: 'Albums',
            itemCount: albums.length.clamp(0, 12),
            onSeeAll: () =>
                controller.selectLibraryCategory(LibraryCategory.albums),
            itemBuilder: (context, i) => CollectionCard(
              cover: CollectionCover(tracks: [albums[i]], icon: AppIcons.album),
              title: albums[i].album,
              subtitle: albums[i].artist,
              onTap: () => openCollection(
                context,
                CollectionKind.album,
                albums[i].album,
              ),
            ),
          ),
        const SizedBox(height: AppSpacing.lg),
      ],
    );
  }
}

class _CategoryTabs extends StatelessWidget {
  const _CategoryTabs({required this.selected, required this.onSelected});
  final LibraryCategory selected;
  final ValueChanged<LibraryCategory> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    const labels = {
      LibraryCategory.tracks: 'Tracks',
      LibraryCategory.artists: 'Artists',
      LibraryCategory.albums: 'Albums',
      LibraryCategory.playlists: 'Playlists',
    };

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final entry in labels.entries)
            Semantics(
              selected: entry.key == selected,
              child: InkWell(
                onTap: () => onSelected(entry.key),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 13,
                  ),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: entry.key == selected
                            ? scheme.onSurface
                            : Colors.transparent,
                        width: 2,
                      ),
                    ),
                  ),
                  child: Text(
                    entry.value,
                    style: textTheme.titleSmall?.copyWith(
                      color: entry.key == selected
                          ? scheme.onSurface
                          : scheme.onSurfaceVariant,
                      fontWeight: entry.key == selected
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ── Drill-down track list ────────────────────────────────────────────────────

class _TracksSilver extends StatelessWidget {
  const _TracksSilver({
    required this.controller,
    required this.sortedTracks,
    this.sortButton,
  });

  final MonolithController controller;
  final List<Track> sortedTracks;
  final Widget? sortButton;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    if (controller.isLibraryLoading) {
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.all(AppSpacing.xxxl),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    final totalCount = 1 + sortedTracks.length;

    return SliverList(
      delegate: SliverChildBuilderDelegate((context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: SectionHeader(
              title: 'All songs',
              actionLabel: '${sortedTracks.length} total',
              trailing: sortButton,
            ),
          );
        }
        if (index <= sortedTracks.length) {
          final track = sortedTracks[index - 1];
          final isLast = index == sortedTracks.length;
          return Column(
            children: [
              TrackRow(
                track: track,
                onTap: () => controller.selectTrack(
                  track,
                  openPlayer: true,
                  queue: sortedTracks,
                ),
              ),
              if (!isLast)
                Divider(
                  height: 1,
                  indent: 72,
                  color: scheme.outlineVariant.withValues(alpha: 0.35),
                ),
            ],
          );
        }
        return const SizedBox.shrink();
      }, childCount: totalCount),
    );
  }
}

class _AlbumCard extends StatelessWidget {
  const _AlbumCard({required this.track, required this.onTap});
  final Track track;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Pressable(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: AppRadii.all(AppRadii.lg),
            child: AspectRatio(
              aspectRatio: 1,
              child: TrackArtwork(
                track: track,
                borderRadius: AppRadii.all(AppRadii.lg),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            track.album,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelLarge,
          ),
          Text(
            track.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

// ── Artist sliver ─────────────────────────────────────────────────────────────

class _ArtistSliver extends StatelessWidget {
  const _ArtistSliver({
    required this.controller,
    required this.sortedArtists,
    required this.onDrillIn,
    this.sortButton,
  });

  final MonolithController controller;
  final List<String> sortedArtists;
  final ValueChanged<String> onDrillIn;
  final Widget? sortButton;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    final byArtist = <String, List<Track>>{};
    for (final t in controller.tracks) {
      (byArtist[t.artist.toLowerCase()] ??= []).add(t);
    }

    return SliverList(
      delegate: SliverChildBuilderDelegate((context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: SectionHeader(title: 'Artists', trailing: sortButton),
          );
        }
        final artist = sortedArtists[index - 1];
        final artistTracks = byArtist[artist.toLowerCase()] ?? const <Track>[];
        final trackCount = artistTracks.length;
        final isLast = index == sortedArtists.length;

        return Column(
          children: [
            InkWell(
              onTap: () => onDrillIn(artist),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                child: Row(
                  children: [
                    SizedBox(
                      width: 48,
                      child: CollectionCover(
                        tracks: artistTracks,
                        icon: AppIcons.person,
                        collage: false,
                        radius: AppRadii.pill,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            artist,
                            style: Theme.of(context).textTheme.bodyLarge
                                ?.copyWith(fontWeight: AppType.body),
                          ),
                          Text(
                            songCount(trackCount),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: scheme.onSurfaceVariant),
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
            ),
            if (!isLast)
              Divider(
                height: 1,
                indent: 60,
                color: scheme.outlineVariant.withValues(alpha: 0.35),
              ),
          ],
        );
      }, childCount: sortedArtists.length + 1),
    );
  }
}

// ── Albums sliver ─────────────────────────────────────────────────────────────

class _AlbumSliver extends StatelessWidget {
  const _AlbumSliver({
    required this.controller,
    required this.sortedHighlights,
    required this.onDrillIn,
    this.sortButton,
  });

  final MonolithController controller;
  final List<Track> sortedHighlights;
  final ValueChanged<String> onDrillIn;
  final Widget? sortButton;

  @override
  Widget build(BuildContext context) {
    final rows = (sortedHighlights.length / 2).ceil();

    return SliverList(
      delegate: SliverChildBuilderDelegate((context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.lg),
            child: SectionHeader(title: 'Albums', trailing: sortButton),
          );
        }
        final row = index - 1;
        if (row >= rows) return null;
        final a = sortedHighlights[row * 2];
        final b = row * 2 + 1 < sortedHighlights.length
            ? sortedHighlights[row * 2 + 1]
            : null;
        return Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.lg),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _AlbumCard(track: a, onTap: () => onDrillIn(a.album)),
              ),
              if (b != null) ...[
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: _AlbumCard(track: b, onTap: () => onDrillIn(b.album)),
                ),
              ] else
                const Expanded(child: SizedBox()),
            ],
          ),
        );
      }, childCount: rows + 1),
    );
  }
}

// ── Playlists sliver ─────────────────────────────────────────────────────────

class _PlaylistSliver extends StatelessWidget {
  const _PlaylistSliver({
    required this.controller,
    required this.sortedPlaylists,
    required this.onDrillIn,
    required this.onCreatePlaylist,
    this.sortButton,
  });

  final MonolithController controller;
  final List<String> sortedPlaylists;
  final void Function(CollectionKind kind, String name) onDrillIn;
  final VoidCallback onCreatePlaylist;
  final Widget? sortButton;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return SliverList(
      delegate: SliverChildBuilderDelegate((context, index) {
        // index 0: header + create button
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: Row(
              children: [
                const Expanded(child: SectionHeader(title: 'Playlists')),
                ?sortButton,
                FilledButton.icon(
                  onPressed: onCreatePlaylist,
                  icon: PhosphorIcon(AppIcons.plusCircle, size: 16),
                  label: const Text('New'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: AppSpacing.xs,
                    ),
                    minimumSize: const Size(0, 48),
                    textStyle: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
              ],
            ),
          );
        }
        // index 1: pinned Smart playlists group
        if (index == 1) {
          return Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                  child: Text(
                    'SMART',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: AppType.label,
                      letterSpacing: AppType.trackWide,
                    ),
                  ),
                ),
                for (final mix in SmartMix.values)
                  InkWell(
                    onTap: () => onDrillIn(CollectionKind.smart, mix.title),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: AppSpacing.sm,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: scheme.primaryContainer,
                              borderRadius: AppRadii.all(AppRadii.md),
                            ),
                            child: Center(
                              child: PhosphorIcon(
                                mix.icon,
                                size: 20,
                                color: scheme.onPrimaryContainer,
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  mix.title,
                                  style: Theme.of(context).textTheme.bodyLarge
                                      ?.copyWith(fontWeight: AppType.body),
                                ),
                                Text(
                                  songCount(mix.tracks(controller).length),
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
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
                  ),
              ],
            ),
          );
        }
        if (sortedPlaylists.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxl),
            child: Center(
              child: Text(
                'No playlists yet — tap New to create one',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          );
        }
        final name = sortedPlaylists[index - 2];
        final tracks = controller.tracksForPlaylist(name);
        final lead = controller.leadTrackForPlaylist(name);
        final isLast = index == sortedPlaylists.length + 1;

        return Column(
          children: [
            InkWell(
              onTap: () => onDrillIn(CollectionKind.playlist, name),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                child: Row(
                  children: [
                    SizedBox(
                      width: 48,
                      height: 48,
                      child: lead == null
                          ? Container(
                              decoration: BoxDecoration(
                                color: scheme.primaryContainer,
                                borderRadius: AppRadii.all(AppRadii.md),
                              ),
                              child: PhosphorIcon(
                                AppIcons.queue,
                                color: scheme.onPrimaryContainer,
                              ),
                            )
                          : TrackArtwork(
                              track: lead,
                              borderRadius: AppRadii.all(AppRadii.md),
                            ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            style: Theme.of(context).textTheme.bodyLarge
                                ?.copyWith(fontWeight: AppType.body),
                          ),
                          Text(
                            tracks.isEmpty ? 'Empty' : songCount(tracks.length),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: scheme.onSurfaceVariant),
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
            ),
            if (!isLast)
              Divider(
                height: 1,
                indent: 72,
                color: scheme.outlineVariant.withValues(alpha: 0.35),
              ),
          ],
        );
      }, childCount: sortedPlaylists.isEmpty ? 3 : sortedPlaylists.length + 2),
    );
  }
}
