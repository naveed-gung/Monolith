import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../../app/state/app_controller.dart';
import '../../../app/state/app_scope.dart';
import '../../../app/theme/design_tokens.dart';
import '../../../core/models/music_models.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/track_artwork.dart';
import '../../../shared/widgets/app_download_indicator.dart';

// ── Formatters ─────────────────────────────────────────────────────────────

String _fmtDuration(Duration d) {
  final m = d.inMinutes;
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '$m:$s';
}

String _fmtEta(Duration d) =>
    d.inMinutes >= 1 ? _fmtDuration(d) : '${d.inSeconds}s';

String _fmtBytes(int b) {
  const u = ['B', 'KB', 'MB', 'GB'];
  var v = b.toDouble();
  var i = 0;
  while (v >= 1024 && i < u.length - 1) {
    v /= 1024;
    i++;
  }
  final p = v >= 100
      ? 0
      : v >= 10
      ? 1
      : 2;
  return '${v.toStringAsFixed(p)} ${u[i]}';
}

String _fmtSpeed(int bps) {
  if (bps <= 0) return '0 KB/s';
  if (bps >= 1024 * 1024) {
    return '${(bps / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  }
  return '${(bps / 1024).toStringAsFixed(0)} KB/s';
}

// ── Page ────────────────────────────────────────────────────────────────────

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key, this.embedded = false});
  final bool embedded;

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage>
    with AutomaticKeepAliveClientMixin {
  final _urlC = TextEditingController();
  final _nameC = TextEditingController();
  final _filterC = TextEditingController();

  DownloadPreview? _preview;
  bool _inspecting = false;
  bool _submitting = false;
  String? _error;
  bool _showAdder = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _urlC.dispose();
    _nameC.dispose();
    _filterC.dispose();
    super.dispose();
  }

  List<Track> _filtered(MonolithController controller) {
    final q = _filterC.text.trim().toLowerCase();
    final list = q.isEmpty
        ? List<Track>.of(controller.downloadedTracks)
        : controller.downloadedTracks
              .where(
                (t) => '${t.title} ${t.artist} ${t.album}'
                    .toLowerCase()
                    .contains(q),
              )
              .toList(growable: false);
    return list;
  }

  Future<void> _importFiles(MonolithController controller) async {
    final message = await controller.importAudioFiles();
    if (!mounted || message == null) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final controller = AppScope.watch(context);
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final filtered = _filtered(controller);
    final activeTasks = controller.downloadTasks
        .where((t) => t.isActive || t.status == DownloadTaskStatus.paused)
        .toList();
    final recentTasks = controller.downloadTasks
        .where((t) => !t.isActive && t.status != DownloadTaskStatus.paused)
        .take(5)
        .toList();

    final body = CustomScrollView(
      physics: const BouncingScrollPhysics(),
      slivers: [
        // ── Header ────────────────────────────────────────────────────
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.screenInset,
              AppSpacing.xl,
              AppSpacing.screenInset,
              0,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Downloads',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.displaySmall?.copyWith(
                          fontWeight: AppType.display,
                          letterSpacing: AppType.trackTight,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        '${controller.downloadedTracks.length} ${controller.downloadedTracks.length == 1 ? 'download' : 'downloads'}',
                        style: textTheme.bodyLarge?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                // App morphing download indicator & Add button
                const SizedBox(width: AppSpacing.xs),
                FilledButton.icon(
                  onPressed: () => setState(() => _showAdder = !_showAdder),
                  icon: PhosphorIcon(
                    _showAdder ? AppIcons.close : AppIcons.add,
                    size: 18,
                  ),
                  label: Text(_showAdder ? 'Cancel' : 'Add'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: AppSpacing.sm,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        const SliverToBoxAdapter(child: AppDownloadIndicator()),

        // ── Adder panel (inline, animated expand) ─────────────────────
        SliverToBoxAdapter(
          child: ClipRect(
            child: AnimatedSize(
              duration: AppMotion.durMedium,
              curve: AppMotion.emphasized,
              alignment: Alignment.topCenter,
              child: AnimatedOpacity(
                duration: AppMotion.durFast,
                opacity: _showAdder ? 1.0 : 0.0,
                child: _showAdder
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.screenInset,
                          AppSpacing.lg,
                          AppSpacing.screenInset,
                          0,
                        ),
                        child: _AdderCard(
                          urlController: _urlC,
                          nameController: _nameC,
                          preview: _preview,
                          inspecting: _inspecting,
                          submitting: _submitting,
                          error: _error,
                          downloaderError: controller.downloaderError,
                          isOnline: controller.isOnline,
                          onInspect: () => _inspect(controller),
                          onDownload: () => _download(controller),
                          onClearPreview: _clearPreview,
                          onUrlChanged: _onUrlChanged,
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        ),

        // ── Active jobs ────────────────────────────────────────────────
        if (activeTasks.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.screenInset,
                AppSpacing.xxl,
                AppSpacing.screenInset,
                AppSpacing.md,
              ),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    margin: const EdgeInsets.only(right: AppSpacing.sm),
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
                  Text(
                    'Active',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: AppType.label,
                      letterSpacing: AppType.trackSnug,
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.screenInset,
            ),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, i) => Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.md),
                  child: _ActiveTaskCard(
                    task: activeTasks[i],
                    onPause: activeTasks[i].canPause
                        ? () =>
                              controller.pauseDownload(activeTasks[i].processId)
                        : null,
                    onResume: activeTasks[i].canResume
                        ? () => controller.resumeDownload(
                            activeTasks[i].processId,
                          )
                        : null,
                    onCancel: () =>
                        controller.cancelDownload(activeTasks[i].processId),
                  ),
                ),
                childCount: activeTasks.length,
              ),
            ),
          ),
        ],

        // ── Offline library ────────────────────────────────────────────
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.screenInset,
              AppSpacing.xxl,
              AppSpacing.screenInset,
              AppSpacing.md,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Downloaded songs',
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: AppType.label,
                    letterSpacing: AppType.trackSnug,
                  ),
                ),
                if (controller.downloadedTracks.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.md),
                  TextField(
                    key: const Key('downloads-search-field'),
                    controller: _filterC,
                    onChanged: (_) => setState(() {}),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: 'Search downloads',
                      prefixIcon: Center(
                        widthFactor: 1,
                        child: PhosphorIcon(
                          AppIcons.navSearch(false),
                          size: 18,
                        ),
                      ),
                      suffixIcon: _filterC.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear search',
                              onPressed: () => setState(_filterC.clear),
                              icon: PhosphorIcon(AppIcons.close, size: 18),
                            ),
                      filled: true,
                      fillColor: scheme.surfaceContainerLow,
                      border: OutlineInputBorder(
                        borderSide: BorderSide.none,
                        borderRadius: AppRadii.all(AppRadii.md),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderSide: BorderSide.none,
                        borderRadius: AppRadii.all(AppRadii.md),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderSide: BorderSide(color: scheme.primary),
                        borderRadius: AppRadii.all(AppRadii.md),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),

        if (filtered.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.screenInset,
                vertical: AppSpacing.xxxl,
              ),
              child: Column(
                children: [
                  PhosphorIcon(
                    AppIcons.downloadFill,
                    size: 40,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    controller.downloadedTracks.isEmpty
                        ? 'Nothing saved yet'
                        : 'No matches',
                    style: textTheme.titleMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    controller.downloadedTracks.isEmpty
                        ? 'Save a song from a link. Music and Files imports live in your library.'
                        : 'Try a different search term',
                    style: textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  if (controller.downloadedTracks.isEmpty) ...[
                    const SizedBox(height: AppSpacing.lg),
                    OutlinedButton.icon(
                      onPressed: () => _importFiles(controller),
                      icon: PhosphorIcon(AppIcons.fileAudio, size: 18),
                      label: const Text('Import from Files'),
                    ),
                  ],
                ],
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.screenInset,
            ),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate((context, i) {
                final track = filtered[i];
                final isLast = i == filtered.length - 1;
                return Column(
                  children: [
                    _OfflineTrackRow(
                      track: track,
                      onTap: () => controller.selectTrack(
                        track,
                        openPlayer: true,
                        queue: filtered,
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
              }, childCount: filtered.length),
            ),
          ),

        // ── Recent completed ────────────────────────────────────────────
        if (recentTasks.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.screenInset,
                AppSpacing.xxl,
                AppSpacing.screenInset,
                AppSpacing.sm,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Recent activity',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: AppType.label,
                      letterSpacing: AppType.trackSnug,
                    ),
                  ),
                  TextButton(
                    onPressed: () => controller.clearRecentDownloadTasks(),
                    child: const Text('Clear'),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.screenInset,
              0,
              AppSpacing.screenInset,
              0,
            ),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate((context, i) {
                final task = recentTasks[i];
                return _RecentTaskRow(
                  task: task,
                  onRetry: task.canRetry
                      ? () => controller.retryDownload(task.processId)
                      : null,
                  onDismiss: () =>
                      controller.dismissDownloadTask(task.processId),
                  onImport: task.status == DownloadTaskStatus.failed
                      ? () => _importFiles(controller)
                      : null,
                );
              }, childCount: recentTasks.length),
            ),
          ),
        ],

        const SliverToBoxAdapter(child: SizedBox(height: 180)),
      ],
    );

    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(title: const Text('Downloads')),
      body: body,
    );
  }

  Future<void> _inspect(MonolithController controller) async {
    setState(() {
      _inspecting = true;
      _error = null;
    });
    try {
      final p = await controller.inspectDownload(_urlC.text);
      if (!mounted) return;
      setState(() {
        _preview = p;
        _nameC.text = p.suggestedFileName;
      });
    } catch (e) {
      if (mounted) setState(() => _error = _friendlyError(e));
    } finally {
      if (mounted) setState(() => _inspecting = false);
    }
  }

  static String _friendlyError(Object e) {
    final msg = e.toString();
    if (msg.contains('TimeoutException')) {
      return 'YouTube took too long to respond. Check your connection and try again.';
    }
    if (msg.contains('SocketException') ||
        msg.contains('Failed host lookup') ||
        msg.contains('ClientException')) {
      return 'Could not reach YouTube — check your internet connection and try again.';
    }
    if (msg.contains('VideoUnplayableException') ||
        msg.contains('VideoRequiresPayment') ||
        msg.contains('VideoUnavailable')) {
      return 'This video is unavailable or age-restricted.';
    }
    if (msg.contains('No downloadable audio stream')) {
      return 'No audio stream found for this video. Try a different link.';
    }
    return msg.replaceFirst('Bad state: ', '');
  }

  Future<void> _download(MonolithController controller) async {
    if (_preview == null) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await controller.startAudioDownload(
        preview: _preview!,
        fileName: _nameC.text,
      );
      if (!mounted) return;
      setState(() => _showAdder = false);
      _clearPreview();
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Bad state: ', ''));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _clearPreview() {
    setState(() {
      _preview = null;
      _error = null;
      _nameC.clear();
    });
  }

  void _onUrlChanged(String v) {
    final url = v.trim();
    setState(() {
      _error = null;
      if (_preview != null && _preview!.url != url) {
        _preview = null;
        _nameC.clear();
      }
    });
  }
}

// ── Adder card ──────────────────────────────────────────────────────────────

class _AdderCard extends StatelessWidget {
  const _AdderCard({
    required this.urlController,
    required this.nameController,
    required this.preview,
    required this.inspecting,
    required this.submitting,
    required this.error,
    required this.downloaderError,
    required this.isOnline,
    required this.onInspect,
    required this.onDownload,
    required this.onClearPreview,
    required this.onUrlChanged,
  });

  final TextEditingController urlController;
  final TextEditingController nameController;
  final DownloadPreview? preview;
  final bool inspecting;
  final bool submitting;
  final String? error;
  final String? downloaderError;
  final bool isOnline;
  final VoidCallback onInspect;
  final VoidCallback onDownload;
  final VoidCallback onClearPreview;
  final ValueChanged<String> onUrlChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hasUrl = urlController.text.trim().isNotEmpty;
    final hasName = nameController.text.trim().isNotEmpty;

    return AppCard(
      elevated: true,
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PhosphorIcon(
                AppIcons.downloadFill,
                size: 20,
                color: isOnline ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  'Download audio',
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: AppType.title,
                  ),
                ),
              ),
              if (!isOnline)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.errorContainer,
                    borderRadius: AppRadii.all(AppRadii.sm),
                  ),
                  child: Text(
                    'Offline',
                    style: textTheme.labelSmall?.copyWith(
                      color: scheme.onErrorContainer,
                      fontWeight: AppType.label,
                    ),
                  ),
                ),
            ],
          ),
          if (!isOnline) ...[
            const SizedBox(height: AppSpacing.md),
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                borderRadius: AppRadii.all(AppRadii.sm),
              ),
              child: Text(
                'No internet connection. Connect to download music.',
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
          if (downloaderError != null) ...[
            const SizedBox(height: AppSpacing.md),
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: scheme.errorContainer,
                borderRadius: AppRadii.all(AppRadii.sm),
              ),
              child: Text(
                downloaderError!,
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onErrorContainer,
                ),
              ),
            ),
          ],
          ...[
            const SizedBox(height: AppSpacing.lg),
            TextField(
              controller: urlController,
              keyboardType: TextInputType.url,
              onChanged: onUrlChanged,
              enabled: isOnline,
              decoration: const InputDecoration(
                labelText: 'Media URL',
                hintText: 'https://youtube.com/watch?v=…',
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            if (preview == null)
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: isOnline && hasUrl && !inspecting
                      ? onInspect
                      : null,
                  icon: inspecting
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: scheme.onPrimary,
                          ),
                        )
                      : PhosphorIcon(AppIcons.inspect, size: 18),
                  label: Text(inspecting ? 'Inspecting…' : 'Inspect link'),
                ),
              )
            else ...[
              _PreviewRow(preview: preview!),
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: nameController,
                decoration: const InputDecoration(
                  labelText: 'Save as',
                  hintText: 'filename (no extension)',
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: onClearPreview,
                      child: const Text('Clear'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      onPressed: isOnline && hasUrl && hasName && !submitting
                          ? onDownload
                          : null,
                      icon: submitting
                          ? SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: scheme.onPrimary,
                              ),
                            )
                          : PhosphorIcon(AppIcons.downloadFill, size: 18),
                      label: Text(submitting ? 'Starting…' : 'Download'),
                    ),
                  ),
                ],
              ),
            ],
            if (error != null) ...[
              const SizedBox(height: AppSpacing.md),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: scheme.errorContainer,
                  borderRadius: AppRadii.all(AppRadii.sm),
                ),
                child: Text(
                  error!,
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onErrorContainer,
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _PreviewRow extends StatelessWidget {
  const _PreviewRow({required this.preview});
  final DownloadPreview preview;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Row(
      children: [
        ClipRRect(
          borderRadius: AppRadii.all(AppRadii.sm),
          child: SizedBox(
            width: 56,
            height: 56,
            child: preview.thumbnailUrl == null
                ? Container(
                    color: scheme.surfaceContainerHigh,
                    child: PhosphorIcon(
                      AppIcons.musicNote,
                      color: scheme.primary,
                    ),
                  )
                : Image.network(
                    preview.thumbnailUrl!,
                    fit: BoxFit.cover,
                    loadingBuilder: (context, child, progress) {
                      if (progress == null) return child;
                      return Container(
                        color: scheme.surfaceContainerHigh,
                        child: const Center(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      );
                    },
                    errorBuilder: (_, _, _) => Container(
                      color: scheme.surfaceContainerHigh,
                      child: PhosphorIcon(
                        AppIcons.musicNote,
                        color: scheme.primary,
                      ),
                    ),
                  ),
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                preview.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: AppType.label,
                ),
              ),
              Text(
                [
                  if (preview.uploader != null) preview.uploader!,
                  if (preview.duration != null) _fmtDuration(preview.duration!),
                  if (preview.estimatedSizeBytes != null)
                    _fmtBytes(preview.estimatedSizeBytes!),
                ].join(' · '),
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ── Active task card ────────────────────────────────────────────────────────

class _ActiveTaskCard extends StatelessWidget {
  const _ActiveTaskCard({
    required this.task,
    this.onPause,
    this.onResume,
    this.onCancel,
  });

  final DownloadTaskInfo task;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final pct = task.progress;
    final isPaused = task.status == DownloadTaskStatus.paused;

    return AppCard(
      elevated: true,
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyLarge?.copyWith(
                        fontWeight: AppType.body,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      task.fileName,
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
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (onPause != null)
                    _SmallAction(
                      icon: AppIcons.pause,
                      onPressed: onPause!,
                      tooltip: 'Pause',
                    ),
                  if (onResume != null)
                    _SmallAction(
                      icon: AppIcons.play,
                      onPressed: onResume!,
                      tooltip: 'Resume',
                    ),
                  if (onCancel != null)
                    _SmallAction(
                      icon: AppIcons.close,
                      onPressed: onCancel!,
                      tooltip: 'Cancel',
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          ClipRRect(
            borderRadius: AppRadii.all(AppRadii.pill),
            child: LinearProgressIndicator(
              value: pct == 0 && !isPaused ? null : pct,
              minHeight: 5,
              backgroundColor: scheme.outlineVariant.withValues(alpha: 0.3),
              valueColor: AlwaysStoppedAnimation<Color>(
                isPaused ? scheme.onSurfaceVariant : scheme.primary,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              _StatusDot(status: task.status),
              const SizedBox(width: AppSpacing.xs),
              Text(
                task.isActive && pct == 0 ? 'Connecting' : task.statusLabel,
                style: textTheme.labelSmall?.copyWith(
                  color: _statusColor(scheme, task.status),
                  fontWeight: AppType.label,
                ),
              ),
              if (task.status == DownloadTaskStatus.downloading && pct > 0) ...[
                const SizedBox(width: AppSpacing.xs),
                Text(
                  '· ${(pct * 100).round()}%',
                  style: textTheme.labelSmall?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
              const Spacer(),
              if (task.downloadedBytes != null &&
                  task.totalBytes != null &&
                  task.totalBytes! > 0)
                Text(
                  '${_fmtBytes(task.downloadedBytes!)} / ${_fmtBytes(task.totalBytes!)}',
                  style: textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                  ),
                )
              else if (task.totalBytes != null && task.totalBytes! > 0)
                Text(
                  _fmtBytes(task.totalBytes!),
                  style: textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          if (task.status == DownloadTaskStatus.downloading) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                if (task.downloadSpeedBytesPerSecond != null &&
                    task.downloadSpeedBytesPerSecond! > 0) ...[
                  PhosphorIcon(
                    PhosphorIcons.lightning(),
                    size: 13,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    _fmtSpeed(task.downloadSpeedBytesPerSecond!),
                    style: textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const Spacer(),
                if (task.eta > Duration.zero) ...[
                  PhosphorIcon(
                    PhosphorIcons.timer(),
                    size: 13,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${_fmtEta(task.eta)} left',
                    style: textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ],
          if (task.errorMessage != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              task.errorMessage!,
              style: textTheme.bodySmall?.copyWith(color: scheme.error),
            ),
          ],
        ],
      ),
    );
  }

  static Color _statusColor(ColorScheme s, DownloadTaskStatus st) =>
      switch (st) {
        DownloadTaskStatus.completed => s.primary,
        DownloadTaskStatus.failed => s.error,
        DownloadTaskStatus.paused => s.onSurfaceVariant,
        DownloadTaskStatus.cancelled => s.onSurfaceVariant,
        _ => s.primary,
      };
}

class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.status});
  final DownloadTaskStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = switch (status) {
      DownloadTaskStatus.completed => scheme.primary,
      DownloadTaskStatus.failed => scheme.error,
      DownloadTaskStatus.paused ||
      DownloadTaskStatus.cancelled => scheme.onSurfaceVariant,
      _ => scheme.primary,
    };
    return Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

// ── Recent task row ─────────────────────────────────────────────────────────

class _RecentTaskRow extends StatelessWidget {
  const _RecentTaskRow({
    required this.task,
    this.onRetry,
    this.onDismiss,
    this.onImport,
  });
  final DownloadTaskInfo task;
  final VoidCallback? onRetry;
  final VoidCallback? onDismiss;
  final VoidCallback? onImport;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isOk = task.status == DownloadTaskStatus.completed;
    final reason = task.errorMessage?.trim() ?? '';
    final failure =
        task.status == DownloadTaskStatus.failed && reason.isNotEmpty
        ? reason
        : null;

    return Dismissible(
      key: ValueKey('recent-task-${task.processId}'),
      direction: DismissDirection.horizontal,
      onDismissed: (_) => onDismiss?.call(),
      background: _dismissBackground(scheme, Alignment.centerLeft),
      secondaryBackground: _dismissBackground(scheme, Alignment.centerRight),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm + 2),
        child: Row(
          children: [
            InkWell(
              onTap: isOk ? null : onDismiss,
              borderRadius: AppRadii.all(AppRadii.sm),
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: isOk ? scheme.primaryContainer : scheme.errorContainer,
                  borderRadius: AppRadii.all(AppRadii.sm),
                ),
                child: Center(
                  child: PhosphorIcon(
                    isOk ? AppIcons.downloadFill : AppIcons.close,
                    size: 18,
                    color: isOk
                        ? scheme.onPrimaryContainer
                        : scheme.onErrorContainer,
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: AppType.body,
                    ),
                  ),
                  Text(
                    failure ?? task.statusLabel,
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  if (failure != null && onImport != null)
                    TextButton.icon(
                      onPressed: onImport,
                      style: TextButton.styleFrom(padding: EdgeInsets.zero),
                      icon: PhosphorIcon(AppIcons.fileAudio, size: 18),
                      label: const Text('Import from Files'),
                    ),
                ],
              ),
            ),
            if (onRetry != null)
              IconButton(
                onPressed: onRetry,
                icon: PhosphorIcon(AppIcons.refresh, size: 18),
                color: scheme.onSurfaceVariant,
                tooltip: 'Retry',
                padding: const EdgeInsets.all(AppSpacing.xs),
              ),
            if (onDismiss != null)
              IconButton(
                onPressed: onDismiss,
                icon: PhosphorIcon(AppIcons.close, size: 18),
                color: scheme.onSurfaceVariant,
                tooltip: 'Dismiss',
                padding: const EdgeInsets.all(AppSpacing.xs),
              ),
          ],
        ),
      ),
    );
  }

  Widget _dismissBackground(ColorScheme scheme, Alignment alignment) =>
      Container(
        alignment: alignment,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        decoration: BoxDecoration(
          color: scheme.errorContainer,
          borderRadius: AppRadii.all(AppRadii.sm),
        ),
        child: PhosphorIcon(AppIcons.close, color: scheme.onErrorContainer),
      );
}

// ── Offline track row ───────────────────────────────────────────────────────

class _OfflineTrackRow extends StatelessWidget {
  const _OfflineTrackRow({required this.track, required this.onTap});
  final Track track;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isImported = track.source == TrackSource.imported;

    return InkWell(
      key: Key('downloaded-track-${track.id}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm + 2),
        child: Row(
          children: [
            SizedBox(
              width: 52,
              height: 52,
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
                      fontWeight: AppType.body,
                    ),
                  ),
                  const SizedBox(height: 2),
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
            // Everything here is downloaded; only the exception needs a label.
            if (isImported)
              Padding(
                padding: const EdgeInsets.only(left: AppSpacing.sm),
                child: Text(
                  'Imported',
                  style: textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (track.duration > Duration.zero)
              Padding(
                padding: const EdgeInsets.only(left: AppSpacing.md),
                child: Text(
                  '${track.duration.inMinutes}:${track.duration.inSeconds.remainder(60).toString().padLeft(2, '0')}',
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ── Small action button ─────────────────────────────────────────────────────

class _SmallAction extends StatelessWidget {
  const _SmallAction({
    required this.icon,
    required this.onPressed,
    required this.tooltip,
  });
  final PhosphorIconData icon;
  final VoidCallback onPressed;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      icon: PhosphorIcon(icon, size: 18),
      tooltip: tooltip,
    );
  }
}
