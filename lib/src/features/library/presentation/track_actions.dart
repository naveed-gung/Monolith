import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../../app/state/app_controller.dart';
import '../../../app/state/app_scope.dart';
import '../../../app/theme/design_tokens.dart';
import '../../../core/models/music_models.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/track_artwork.dart';
import '../../nearby/presentation/nearby_share_sheet.dart';
import 'collection_page.dart';

enum _TrackAction {
  playNext,
  playLast,
  addToPlaylist,
  goToArtist,
  goToAlbum,
  share,
  edit,
  removeFromPlaylist,
  delete,
}

void showAppMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// The song menu used by every list and by the player. [playlistName] is the
/// playlist the song is shown in, when there is one.
Future<void> showTrackMenu(
  BuildContext context,
  Track track, {
  String? playlistName,
}) async {
  final controller = AppScope.read(context);
  final action = await showModalBottomSheet<_TrackAction>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => _TrackMenu(track: track, playlistName: playlistName),
  );
  if (action == null || !context.mounted) return;
  switch (action) {
    case _TrackAction.playNext:
      controller.playNext([track]);
      showAppMessage(context, 'Playing next.');
    case _TrackAction.playLast:
      controller.playLast([track]);
      showAppMessage(context, 'Added to the queue.');
    case _TrackAction.addToPlaylist:
      await _addToPlaylist(context, controller, track);
    case _TrackAction.goToArtist:
      openCollection(context, CollectionKind.artist, track.artist);
    case _TrackAction.goToAlbum:
      openCollection(context, CollectionKind.album, track.album);
    case _TrackAction.share:
      try {
        await showTrackShareSheet(context, track);
      } catch (e) {
        if (context.mounted) showAppMessage(context, 'Sharing failed: $e');
      }
    case _TrackAction.edit:
      await _editTrack(context, controller, track);
    case _TrackAction.removeFromPlaylist:
      showAppMessage(
        context,
        controller.removeTrackFromPlaylist(
          track: track,
          playlistName: playlistName!,
        ),
      );
    case _TrackAction.delete:
      await _deleteTrack(context, controller, track);
  }
}

class _TrackMenu extends StatelessWidget {
  const _TrackMenu({required this.track, this.playlistName});
  final Track track;
  final String? playlistName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isCurrent = AppScope.watch(context).currentTrack?.id == track.id;

    Widget item(
      _TrackAction action,
      PhosphorIconData icon,
      String label, {
      Color? color,
    }) => ListTile(
      leading: PhosphorIcon(icon, color: color),
      title: Text(label, style: color == null ? null : TextStyle(color: color)),
      onTap: () => Navigator.pop(context, action),
    );

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          AppSpacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: SizedBox.square(
                dimension: 48,
                child: TrackArtwork(
                  track: track,
                  borderRadius: AppRadii.all(AppRadii.sm),
                ),
              ),
              title: Text(
                track.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium,
              ),
              subtitle: Text(
                track.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: FavoriteButton(track: track),
            ),
            const Divider(height: AppSpacing.lg),
            if (track.canPlay && !isCurrent) ...[
              item(_TrackAction.playNext, AppIcons.playNext, 'Play next'),
              item(_TrackAction.playLast, AppIcons.queue, 'Add to queue'),
            ],
            item(
              _TrackAction.addToPlaylist,
              AppIcons.addToPlaylist,
              'Add to playlist',
            ),
            if (track.artist.isNotEmpty)
              item(_TrackAction.goToArtist, AppIcons.person, 'Go to artist'),
            if (track.album.isNotEmpty)
              item(_TrackAction.goToAlbum, AppIcons.album, 'Go to album'),
            item(_TrackAction.share, AppIcons.share, 'Share'),
            item(_TrackAction.edit, AppIcons.edit, 'Edit details'),
            if (playlistName != null)
              item(
                _TrackAction.removeFromPlaylist,
                AppIcons.remove,
                'Remove from playlist',
              ),
            const Divider(height: AppSpacing.lg),
            item(
              _TrackAction.delete,
              AppIcons.delete,
              'Delete',
              color: scheme.error,
            ),
          ],
        ),
      ),
    );
  }
}

/// Heart toggle backed by the Favorites playlist.
class FavoriteButton extends StatelessWidget {
  const FavoriteButton({super.key, required this.track});
  final Track track;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.watch(context);
    final scheme = Theme.of(context).colorScheme;
    final liked = controller.isFavorite(track);
    return IconButton(
      tooltip: liked ? 'Remove from Favorites' : 'Add to Favorites',
      isSelected: liked,
      onPressed: () {
        controller.hapticLight();
        controller.toggleFavorite(track);
      },
      icon: PhosphorIcon(
        liked ? AppIcons.heartFill : AppIcons.heart,
        color: liked ? scheme.primary : scheme.onSurfaceVariant,
      ),
    );
  }
}

/// One song in a list.
class TrackRow extends StatelessWidget {
  const TrackRow({
    super.key,
    required this.track,
    required this.onTap,
    this.playlistName,
  });
  final Track track;
  final VoidCallback onTap;
  final String? playlistName;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isActive = AppScope.watch(context).currentTrack?.id == track.id;
    final d = track.duration;
    void openMenu() =>
        showTrackMenu(context, track, playlistName: playlistName);

    return InkWell(
      onTap: onTap,
      onLongPress: openMenu,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          vertical: AppSpacing.sm + AppSpacing.xs,
        ),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 52,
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
                    style: textTheme.bodyLarge?.copyWith(
                      color: isActive ? scheme.primary : null,
                      fontWeight: isActive ? AppType.title : AppType.body,
                    ),
                  ),
                  Text(
                    '${track.artist} • ${track.album}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Text(
              d == Duration.zero
                  ? '—'
                  : '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}',
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            IconButton(
              tooltip: 'More actions',
              icon: PhosphorIcon(AppIcons.more),
              onPressed: openMenu,
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _editTrack(
  BuildContext context,
  MonolithController controller,
  Track track,
) async {
  final title = TextEditingController(text: track.title);
  final artist = TextEditingController(text: track.artist);
  final album = TextEditingController(text: track.album);
  final save = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Edit song details'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (field, label) in [
            (title, 'Title'),
            (artist, 'Artist'),
            (album, 'Album'),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: TextField(
                controller: field,
                decoration: InputDecoration(labelText: label),
                textCapitalization: TextCapitalization.words,
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  if (save != true) return;
  final message = await controller.renameTrackMetadata(
    track: track,
    title: title.text,
    artist: artist.text,
    album: album.text,
  );
  if (context.mounted) showAppMessage(context, message);
}

Future<void> _deleteTrack(
  BuildContext context,
  MonolithController controller,
  Track track,
) async {
  // The row is gone once the song is, so keep the messenger.
  final messenger = ScaffoldMessenger.of(context);
  final ok = await confirmDestructive(
    context,
    title: 'Delete song',
    message: 'Delete "${track.title}" from your library?',
  );
  if (!ok) return;
  final message = await controller.deleteTrack(track);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

Future<bool> confirmDestructive(
  BuildContext context, {
  required String title,
  required String message,
}) async {
  final scheme = Theme.of(context).colorScheme;
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Keep'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete'),
            ),
          ],
        ),
      ) ??
      false;
}

Future<void> _addToPlaylist(
  BuildContext context,
  MonolithController controller,
  Track track,
) async {
  final field = TextEditingController();
  final name = await showModalBottomSheet<String>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => AnimatedPadding(
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.screenInset,
          AppSpacing.sm,
          AppSpacing.screenInset,
          AppSpacing.xxl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Add to playlist', style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final name in controller.playlistNames)
                  ActionChip(
                    label: Text(name),
                    onPressed: () => Navigator.pop(ctx, name),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: field,
              decoration: const InputDecoration(labelText: 'New playlist name'),
              textCapitalization: TextCapitalization.words,
            ),
            const SizedBox(height: AppSpacing.lg),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => Navigator.pop(ctx, field.text.trim()),
                    icon: PhosphorIcon(AppIcons.plusCircle, size: 18),
                    label: const Text('Create & add'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  if (name == null || name.isEmpty || !context.mounted) return;
  showAppMessage(
    context,
    controller.addTrackToPlaylist(track: track, playlistName: name),
  );
}
