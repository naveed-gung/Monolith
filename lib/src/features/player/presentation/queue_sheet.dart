import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../../app/state/app_scope.dart';
import '../../../app/theme/design_tokens.dart';
import '../../../core/models/music_models.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/track_artwork.dart';

/// The whole upcoming queue: tap to jump, drag to reorder, remove or clear.
/// Screen readers get move up / move down actions from [SliverReorderableList].
Future<void> showQueueSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: 0.75,
    maxChildSize: 0.95,
    builder: (_, scroll) => _QueueSheet(scroll: scroll),
  ),
);

class _QueueSheet extends StatelessWidget {
  const _QueueSheet({required this.scroll});
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.watch(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final queue = controller.queueTracks;
    final current = controller.currentTrack;

    return CustomScrollView(
      controller: scroll,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.screenInset,
          ),
          sliver: SliverList.list(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Queue', style: theme.textTheme.titleLarge),
                  ),
                  IconButton(
                    tooltip: controller.shuffleEnabled
                        ? 'Turn shuffle off'
                        : 'Turn shuffle on',
                    isSelected: controller.shuffleEnabled,
                    onPressed: controller.toggleShuffle,
                    icon: PhosphorIcon(
                      controller.shuffleEnabled
                          ? AppIcons.shuffleFill
                          : AppIcons.shuffle,
                      color: controller.shuffleEnabled ? scheme.primary : null,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  TextButton(
                    onPressed: queue.isEmpty ? null : controller.clearQueue,
                    child: const Text('Clear'),
                  ),
                ],
              ),
              if (current != null) ...[
                const _Label('Now playing'),
                _QueueRow(track: current, isCurrent: true),
              ],
              _Label(
                queue.isEmpty ? 'Nothing up next' : 'Up next • ${queue.length}',
              ),
            ],
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.screenInset,
            0,
            AppSpacing.sm,
            AppSpacing.xl + MediaQuery.paddingOf(context).bottom,
          ),
          sliver: SliverReorderableList(
            itemCount: queue.length,
            onReorderItem: (from, to) {
              controller.hapticSelection();
              controller.moveInQueue(from, to);
            },
            itemBuilder: (context, i) => Material(
              key: ValueKey(queue[i].id),
              color: Colors.transparent,
              child: _QueueRow(
                track: queue[i],
                onTap: () => controller.selectQueuedTrack(queue[i]),
                onRemove: () => controller.removeFromQueue(queue[i]),
                index: i,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.md, bottom: AppSpacing.xs),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class _QueueRow extends StatelessWidget {
  const _QueueRow({
    required this.track,
    this.isCurrent = false,
    this.onTap,
    this.onRemove,
    this.index,
  });
  final Track track;
  final bool isCurrent;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;
  final int? index;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 48,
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
                      color: isCurrent ? scheme.primary : null,
                      fontWeight: isCurrent ? AppType.title : AppType.body,
                    ),
                  ),
                  Text(
                    track.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (onRemove != null)
              IconButton(
                tooltip: 'Remove from queue',
                onPressed: onRemove,
                icon: PhosphorIcon(
                  AppIcons.remove,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            if (index != null)
              ReorderableDragStartListener(
                index: index!,
                child: SizedBox.square(
                  dimension: 48,
                  child: Center(
                    child: PhosphorIcon(
                      AppIcons.dragHandle,
                      semanticLabel: 'Drag to reorder',
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
