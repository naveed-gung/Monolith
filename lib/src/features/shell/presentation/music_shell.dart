import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../../app/state/app_controller.dart';
import '../../../app/state/app_scope.dart';
import '../../../app/theme/design_tokens.dart';
import '../../../core/models/music_models.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/atmosphere.dart';
import '../../../core/widgets/glass_panel.dart';
import '../../../core/widgets/pressable.dart';
import '../../../core/widgets/track_artwork.dart';
import '../../downloads/presentation/downloads_page.dart';
import '../../library/presentation/collection_page.dart';
import '../../library/presentation/library_page.dart';
import '../../player/presentation/player_page.dart';
import '../../search/presentation/search_page.dart';
import '../../settings/presentation/settings_page.dart';
import '../../songs/presentation/songs_page.dart';

const _kNavBarHeight = 84.0;
const _kMiniPlayerGap = AppSpacing.sm;

class MusicShell extends StatefulWidget {
  const MusicShell({super.key});

  @override
  State<MusicShell> createState() => _MusicShellState();
}

class _MusicShellState extends State<MusicShell>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _visualizerController;
  late final AnimationController _artworkController;
  // Created once the controller is known so it can open on the correct tab
  // (default is Downloads) with no first-frame flash.
  PageController? _pageController;
  int? _lastSyncedTabIndex;
  MonolithController? _controller;
  bool _isMiniPlayerDismissed = false;
  String? _lastTrackId;
  // The full player is a real route so its artwork shares a Hero flight with
  // the mini player (container-transform open/close).
  Route<void>? _playerRoute;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _visualizerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1300),
    );
    _artworkController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 20),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = AppScope.watch(context);
    _pageController ??= PageController(
      initialPage: AppTab.values.indexOf(controller.currentTab),
    );
    if (controller != _controller) {
      _controller?.removeListener(_handleControllerChanged);
      _controller = controller;
      _controller?.addListener(_handleControllerChanged);
      _handleControllerChanged();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.removeListener(_handleControllerChanged);
    _visualizerController.dispose();
    _artworkController.dispose();
    _pageController?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _handleControllerChanged();

  void _handleControllerChanged() {
    final controller = _controller;
    if (controller == null || !mounted) return;
    // Artwork tint is static. Keep compatibility animations idle, including
    // when reduced effects is disabled, instead of spending frames on a glow.
    _visualizerController.stop();
    _artworkController.stop();
    _syncPlayerRoute();
  }

  /// Keeps the player route in lockstep with `controller.isPlayerOpen`.
  /// Open → push (Hero flies the artwork up, page fades/scales in); any pop
  /// cause clears the flag via the route's PopScope. Programmatic close →
  /// pop the route so the shared-element transition reverses — no instant pop.
  void _syncPlayerRoute() {
    final controller = _controller;
    if (controller == null) return;
    if (controller.isPlayerOpen) {
      if (_playerRoute != null) return;
      final duration = MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : AppMotion.durSlow;
      _playerRoute = PageRouteBuilder<void>(
        // Transparent: the shell (and mini player, the Hero destination)
        // stays painted beneath during open/close — no black flash.
        opaque: false,
        transitionDuration: duration,
        reverseTransitionDuration: duration == Duration.zero
            ? duration
            : AppMotion.durMedium,
        pageBuilder: (_, _, _) => PopScope(
          canPop: true,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) {
              _playerRoute = null;
              _controller?.closePlayer();
            }
          },
          child: _PlayerOverlay(
            controller: controller,
            animation: _visualizerController,
            artworkAnimation: _artworkController,
          ),
        ),
        transitionsBuilder: (_, animation, _, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: AppMotion.emphasized,
            reverseCurve: AppMotion.exit,
          );
          return FadeTransition(
            opacity: curved,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
              child: child,
            ),
          );
        },
      );
      final route = _playerRoute!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(
          Navigator.of(context).push(route).then((_) {
            if (!mounted) return;
            _playerRoute = null;
            final c = _controller;
            if (c != null && c.isPlayerOpen) c.closePlayer();
          }),
        );
      });
      return;
    }
    final route = _playerRoute;
    if (route == null) return;
    _playerRoute = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !route.isActive) return;
      final navigator = Navigator.of(context);
      // Dismiss anything stacked above the player (e.g. the lyrics sheet),
      // then pop the player itself so the transition reverses.
      navigator.popUntil((candidate) => candidate == route);
      navigator.pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.watch(context);

    final tabIndex = AppTab.values.indexOf(controller.currentTab);
    if (tabIndex != _lastSyncedTabIndex) {
      _lastSyncedTabIndex = tabIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        shellNavigatorKey.currentState?.popUntil((r) => r.isFirst);
        final pc = _pageController;
        if (!mounted || pc == null || !pc.hasClients) return;
        if (pc.page?.round() == tabIndex) return;
        if (pc.position.isScrollingNotifier.value) return;
        pc.animateToPage(
          tabIndex,
          duration: AppMotion.durMedium,
          curve: AppMotion.emphasized,
        );
      });
    }

    final miniTrack = controller.currentTrack;
    if (miniTrack?.id != _lastTrackId) {
      _lastTrackId = miniTrack?.id;
      _isMiniPlayerDismissed = false;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        return PopScope(
          canPop: !controller.isPlayerOpen,
          onPopInvokedWithResult: (didPop, result) {
            if (!didPop && controller.isPlayerOpen) controller.closePlayer();
          },
          child: Scaffold(
            extendBody: false,
            resizeToAvoidBottomInset: false,
            body: Stack(
              children: [
                const Positioned.fill(child: Atmosphere()),
                // Tabs are the root of an inner navigator, so artist, album
                // and playlist pages open under the mini player and tab bar.
                NavigatorPopHandler(
                  onPopWithResult: (_) => closeCollection(context),
                  child: Navigator(
                    key: shellNavigatorKey,
                    onGenerateRoute: (settings) => PageRouteBuilder<void>(
                      settings: settings,
                      pageBuilder: (context, _, _) =>
                          _buildPage(AppScope.watch(context)),
                      transitionsBuilder: collectionTransition,
                    ),
                  ),
                ),
                // Mini player — above page content, below the player route.
                // Stays mounted while the player is open: it is the Hero
                // flight endpoint for the artwork morph in both directions.
                // Gesture down hides it; gesture up opens full player.
                if (miniTrack != null && !_isMiniPlayerDismissed)
                  Positioned(
                    left: AppSpacing.lg,
                    right: AppSpacing.lg,
                    bottom: _kMiniPlayerGap,
                    child: _MiniPlayerGestures(
                      controller: controller,
                      onDismiss: () =>
                          setState(() => _isMiniPlayerDismissed = true),
                      child: _MiniPlayer(
                        controller: controller,
                        track: miniTrack,
                      ),
                    ),
                  ),
                // If mini player was dismissed, show subtle floating pill to reshow
                if (!controller.isPlayerOpen &&
                    miniTrack != null &&
                    _isMiniPlayerDismissed)
                  Positioned(
                    bottom: 4,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: GestureDetector(
                        onTap: () {
                          controller.hapticLight();
                          setState(() => _isMiniPlayerDismissed = false);
                        },
                        onVerticalDragEnd: (details) {
                          if ((details.primaryVelocity ?? 0) < -150) {
                            controller.hapticLight();
                            setState(() => _isMiniPlayerDismissed = false);
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest
                                .withValues(alpha: 0.92),
                            borderRadius: BorderRadius.circular(AppRadii.pill),
                            border: Border.all(
                              color: Theme.of(context)
                                  .colorScheme
                                  .outlineVariant
                                  .withValues(alpha: 0.5),
                              width: 0.5,
                            ),
                            boxShadow: const [
                              BoxShadow(
                                color: Colors.black26,
                                blurRadius: 8,
                                offset: Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              PhosphorIcon(
                                PhosphorIcons.caretUp(),
                                size: 14,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                miniTrack.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      fontWeight: FontWeight.bold,
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurface,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            // Stays put under the player: hiding it made the mini player drop
            // just as the artwork took off.
            bottomNavigationBar: _BottomNav(
              controller: controller,
              onSwipeUp: () {
                if (_isMiniPlayerDismissed) {
                  controller.hapticLight();
                  setState(() => _isMiniPlayerDismissed = false);
                }
              },
            ),
          ),
        );
      },
    );
  }

  Widget _buildPage(MonolithController controller) {
    final isKeyboardOpen = MediaQuery.of(context).viewInsets.bottom > 0;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: (details) {
        if (isKeyboardOpen ||
            FocusManager.instance.primaryFocus?.hasFocus == true) {
          final velocity = details.primaryVelocity ?? 0;
          if (velocity.abs() > 80) {
            FocusScope.of(context).unfocus();
          }
        }
      },
      child: PageView(
        controller: _pageController,
        physics: isKeyboardOpen
            ? const NeverScrollableScrollPhysics()
            : const BouncingScrollPhysics(),
        onPageChanged: (index) => controller.selectTab(AppTab.values[index]),
        children: [
          SafeArea(
            bottom: false,
            child: LibraryPage(
              key: const ValueKey('library'),
              onOpenSettings: _openSettings,
              onSwipeToNextTab: () => _pageController?.animateToPage(
                1,
                duration: AppMotion.durMedium,
                curve: AppMotion.emphasized,
              ),
            ),
          ),
          const SafeArea(
            bottom: false,
            child: DownloadsPage(key: ValueKey('downloads'), embedded: true),
          ),
          const SafeArea(
            bottom: false,
            child: SongsPage(key: ValueKey('songs')),
          ),
          const SafeArea(
            bottom: false,
            child: SearchPage(key: ValueKey('search')),
          ),
        ],
      ),
    );
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => const SettingsPage(),
        transitionDuration: AppMotion.durMedium,
        reverseTransitionDuration: AppMotion.durMedium,
        // Horizontal page slide: enters from the right, and on pop the whole
        // screen swipes back off to the right (iOS-style). "Open player" relies
        // on this reverse to glide Settings away as the player rises.
        transitionsBuilder: (_, animation, _, child) => SlideTransition(
          position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
              .animate(
                CurvedAnimation(
                  parent: animation,
                  curve: AppMotion.emphasized,
                  reverseCurve: AppMotion.exit,
                ),
              ),
          child: child,
        ),
      ),
    );
  }
}

// ── Bottom navigation bar ──────────────────────────────────────────────────

class _BottomNav extends StatelessWidget {
  const _BottomNav({required this.controller, this.onSwipeUp});
  final MonolithController controller;
  final VoidCallback? onSwipeUp;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selected = AppTab.values.indexOf(controller.currentTab);

    final bar = DecoratedBox(
      decoration: BoxDecoration(
        // Same surface as the mini player, and nearly opaque: nothing blurs
        // the content scrolling underneath.
        color: scheme.surfaceContainerLow.withValues(alpha: 0.97),
        border: Border(
          top: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.4),
            width: 0.5,
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height:
              _kNavBarHeight +
              (MediaQuery.textScalerOf(context).scale(12) - 12).clamp(0, 48) *
                  2,
          child: Row(
            children: [
              for (final tab in AppTab.values)
                Expanded(
                  child: _NavItem(
                    tab: tab,
                    isSelected: AppTab.values.indexOf(tab) == selected,
                    onTap: () {
                      controller.hapticSelection();
                      shellNavigatorKey.currentState?.popUntil(
                        (r) => r.isFirst,
                      );
                      controller.selectTab(tab);
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    return RepaintBoundary(
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0) < -150) {
            onSwipeUp?.call();
          }
        },
        child: ClipRect(key: const Key('bottom-nav'), child: bar),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.tab,
    required this.isSelected,
    required this.onTap,
  });

  final AppTab tab;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final label = switch (tab) {
      AppTab.library => 'Library',
      AppTab.downloads => 'Downloads',
      AppTab.songs => 'Songs',
      AppTab.search => 'Search',
    };
    final icon = switch (tab) {
      AppTab.library => AppIcons.navLibrary(isSelected),
      AppTab.downloads => AppIcons.navDownloads(isSelected),
      AppTab.songs => AppIcons.navSongs(isSelected),
      AppTab.search => AppIcons.navSearch(isSelected),
    };

    final color = isSelected ? scheme.primary : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      child: Pressable(
        onTap: onTap,
        button: false,
        scale: 0.9,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: ExcludeSemantics(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Selected tab gets a soft accent pill behind the icon that
                // grows in from the centre, and the icon pops slightly.
                Stack(
                  alignment: Alignment.center,
                  children: [
                    AnimatedScale(
                      scale: isSelected ? 1 : 0.4,
                      duration: AppMotion.durMedium,
                      curve: isSelected ? AppMotion.release : AppMotion.exit,
                      child: AnimatedOpacity(
                        opacity: isSelected ? 1 : 0,
                        duration: AppMotion.durFast,
                        child: Container(
                          width: 56,
                          height: 30,
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.14),
                            borderRadius: AppRadii.all(AppRadii.pill),
                          ),
                        ),
                      ),
                    ),
                    AnimatedScale(
                      scale: isSelected ? 1.06 : 1.0,
                      duration: AppMotion.durMedium,
                      curve: AppMotion.release,
                      child: PhosphorIcon(
                        key: Key('nav-${tab.name}-icon'),
                        icon,
                        size: 24,
                        color: color,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                AnimatedDefaultTextStyle(
                  duration: AppMotion.durFast,
                  style: Theme.of(context).textTheme.labelSmall!.copyWith(
                    color: color,
                    fontWeight: isSelected ? AppType.label : AppType.body,
                  ),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Mini player ────────────────────────────────────────────────────────────

class _MiniPlayer extends StatelessWidget {
  const _MiniPlayer({required this.controller, required this.track});
  final MonolithController controller;
  final Track track;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return GlassPanel(
      key: const Key('mini-player'),
      borderRadius: AppRadii.all(AppRadii.md),
      padding: EdgeInsets.zero,
      reduceEffects: controller.reduceVisualEffects,
      tint: track.colors.first,
      child: Material(
        color: Colors.transparent,
        child: ClipRRect(
          borderRadius: AppRadii.all(AppRadii.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Main row
              InkWell(
                onTap: () {
                  controller.hapticLight();
                  controller.openPlayer();
                },
                borderRadius: AppRadii.all(AppRadii.md),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.sm,
                    AppSpacing.sm,
                    AppSpacing.sm,
                    AppSpacing.sm,
                  ),
                  child: Row(
                    children: [
                      // Artwork
                      SizedBox(
                        width: 44,
                        height: 44,
                        child: Hero(
                          tag: 'player-artwork-${track.id}',
                          child: TrackArtwork(
                            track: track,
                            borderRadius: AppRadii.all(AppRadii.md),
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      // Title + artist
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: AppType.label,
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
                      // Controls
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _MiniButton(
                            icon: AppIcons.skipBack,
                            onPressed: () {
                              controller.hapticLight();
                              controller.previousTrack();
                            },
                            size: 22,
                            tooltip: 'Previous',
                          ),
                          _MiniButton(
                            icon: AppIcons.playCircle,
                            playing: controller.isPlaying,
                            onPressed: track.canPlay
                                ? () {
                                    controller.hapticMedium();
                                    controller.togglePlayback();
                                  }
                                : null,
                            size: 32,
                            color: scheme.primary,
                            tooltip: controller.isPlaying ? 'Pause' : 'Play',
                          ),
                          _MiniButton(
                            icon: AppIcons.skipForward,
                            onPressed: () {
                              controller.hapticLight();
                              controller.nextTrack(openPlayer: false);
                            },
                            size: 22,
                            tooltip: 'Next',
                          ),
                        ],
                      ),
                      const SizedBox(width: AppSpacing.xs),
                    ],
                  ),
                ),
              ),
              // Thin progress bar — repaints in isolation off the progress
              // notifier so a position tick never rebuilds the whole shell.
              SizedBox(
                height: 3,
                child: ClipRRect(
                  borderRadius: AppRadii.all(AppRadii.pill),
                  child: RepaintBoundary(
                    child: ValueListenableBuilder<double>(
                      valueListenable: controller.progress,
                      builder: (_, value, _) => LinearProgressIndicator(
                        value: value,
                        backgroundColor: scheme.outlineVariant.withValues(
                          alpha: 0.3,
                        ),
                        valueColor: AlwaysStoppedAnimation<Color>(
                          scheme.primary,
                        ),
                        minHeight: 3,
                      ),
                    ),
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

class _MiniButton extends StatelessWidget {
  const _MiniButton({
    required this.icon,
    required this.onPressed,
    required this.size,
    this.color,
    this.tooltip,
    this.playing,
  });

  final PhosphorIconData icon;
  final VoidCallback? onPressed;
  final double size;
  final Color? color;
  final String? tooltip;

  /// Non-null = this is the play/pause toggle; the glyph animates between
  /// the two states.
  final bool? playing;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.onSurface;
    final glyph = playing == null
        ? PhosphorIcon(icon, size: size, color: c)
        : PlayPauseGlyph(
            playing: playing!,
            color: c,
            size: size,
            circled: true,
          );
    final button = Pressable(
      onTap: onPressed,
      scale: 0.84,
      semanticLabel: tooltip,
      minSize: 44,
      child: glyph,
    );
    return tooltip == null ? button : Tooltip(message: tooltip, child: button);
  }
}

/// The mini player is a physical object: it follows the finger on both axes,
/// resists with a rubber band, and commits on distance or a flick.
///
/// - Up: opens the full player (haptic when the pull is far enough).
/// - Down: tucks the mini player away into the reveal pill.
/// - Sideways: skips to the next / previous track, the panel sliding out and
///   springing back like a card.
/// Released short of a threshold, it springs home carrying the velocity.
class _MiniPlayerGestures extends StatefulWidget {
  const _MiniPlayerGestures({
    required this.controller,
    required this.onDismiss,
    required this.child,
  });

  final MonolithController controller;
  final VoidCallback onDismiss;
  final Widget child;

  @override
  State<_MiniPlayerGestures> createState() => _MiniPlayerGesturesState();
}

class _MiniPlayerGesturesState extends State<_MiniPlayerGestures>
    with TickerProviderStateMixin {
  static const _commitY = 56.0;
  static const _commitX = 88.0;
  static const _flick = 500.0;

  late final AnimationController _dx;
  late final AnimationController _dy;
  double _rawX = 0;
  double _rawY = 0;
  bool _armed = false;

  @override
  void initState() {
    super.initState();
    _dx = AnimationController.unbounded(vsync: this);
    _dy = AnimationController.unbounded(vsync: this);
  }

  @override
  void dispose() {
    _dx.dispose();
    _dy.dispose();
    super.dispose();
  }

  bool get _still => MediaQuery.disableAnimationsOf(context);

  void _arm(bool armed) {
    if (armed == _armed) return;
    _armed = armed;
    if (armed) widget.controller.hapticSelection();
  }

  void _settle(AnimationController c, double velocity) {
    if (_still) {
      c.value = 0;
      return;
    }
    c.animateWith(SpringSimulation(AppMotion.spring, c.value, 0, velocity));
  }

  // ── Vertical ──
  void _vStart(DragStartDetails _) {
    _dy.stop();
    _rawY = _dy.value;
    _armed = false;
  }

  void _vUpdate(DragUpdateDetails d) {
    _rawY += d.primaryDelta ?? 0;
    // Upward travel is damped (it's a "pull"); downward follows 1:1.
    _dy.value = _rawY < 0 ? -AppMotion.rubberBand(-_rawY, 240) : _rawY;
    _arm(_rawY.abs() > _commitY);
  }

  void _vEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    final up = _rawY < -_commitY || v < -_flick;
    final down = _rawY > _commitY || v > _flick;
    _armed = false;
    if (up) {
      widget.controller.hapticMedium();
      _dy.value = 0;
      widget.controller.openPlayer();
    } else if (down) {
      widget.controller.hapticLight();
      widget.onDismiss();
    } else {
      _settle(_dy, v);
    }
  }

  // ── Horizontal ──
  void _hStart(DragStartDetails _) {
    _dx.stop();
    _rawX = _dx.value;
    _armed = false;
  }

  void _hUpdate(DragUpdateDetails d) {
    _rawX += d.primaryDelta ?? 0;
    _dx.value = _rawX;
    _arm(_rawX.abs() > _commitX);
  }

  Future<void> _hEnd(DragEndDetails d) async {
    final v = d.primaryVelocity ?? 0;
    final next = _rawX < 0;
    final commit =
        _rawX.abs() > _commitX || (v.abs() > _flick && (v < 0) == next);
    _armed = false;
    if (!commit || _rawX == 0) {
      _settle(_dx, v);
      return;
    }
    widget.controller.hapticLight();
    final width = MediaQuery.sizeOf(context).width;
    if (!_still) {
      await _dx.animateTo(
        next ? -width : width,
        duration: AppMotion.durFast,
        curve: AppMotion.exit,
      );
    }
    if (!mounted) return;
    if (next) {
      widget.controller.nextTrack(openPlayer: false);
    } else {
      widget.controller.previousTrack();
    }
    _dx.value = _still ? 0 : (next ? width : -width) * 0.35;
    _settle(_dx, 0);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      onScrollUp: widget.controller.openPlayer,
      child: GestureDetector(
        onVerticalDragStart: _vStart,
        onVerticalDragUpdate: _vUpdate,
        onVerticalDragEnd: _vEnd,
        onVerticalDragCancel: () => _settle(_dy, 0),
        onHorizontalDragStart: _hStart,
        onHorizontalDragUpdate: _hUpdate,
        onHorizontalDragEnd: _hEnd,
        onHorizontalDragCancel: () => _settle(_dx, 0),
        child: AnimatedBuilder(
          animation: Listenable.merge([_dx, _dy]),
          builder: (context, child) {
            final width = MediaQuery.sizeOf(context).width;
            final fade = (1 - (_dx.value.abs() / width) * 1.4).clamp(0.0, 1.0);
            final sink = (1 - (_dy.value.clamp(0.0, 200.0) / 200)).clamp(
              0.0,
              1.0,
            );
            return Opacity(
              opacity: (fade * sink).clamp(0.0, 1.0),
              child: Transform.translate(
                offset: Offset(_dx.value, _dy.value),
                child: child,
              ),
            );
          },
          child: widget.child,
        ),
      ),
    );
  }
}

// ── Player overlay (full sheet) ────────────────────────────────────────────

class _PlayerOverlay extends StatefulWidget {
  const _PlayerOverlay({
    required this.controller,
    required this.animation,
    required this.artworkAnimation,
  });

  final MonolithController controller;
  final Animation<double> animation;
  final Animation<double> artworkAnimation;

  @override
  State<_PlayerOverlay> createState() => _PlayerOverlayState();
}

class _PlayerOverlayState extends State<_PlayerOverlay>
    with SingleTickerProviderStateMixin {
  static const _closeDistance = 120.0;
  static const _closeVelocity = 650.0;

  // Unbounded: the value *is* the sheet's vertical offset in px, so a drag
  // writes it directly and a release hands the finger's velocity to a spring.
  late final AnimationController _offset;
  double _raw = 0;
  bool _armed = false;
  bool _closing = false;
  double _dragOffset = 0;

  @override
  void initState() {
    super.initState();
    _offset = AnimationController.unbounded(vsync: this)
      ..addListener(_onOffset);
  }

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  void _onOffset() {
    if (mounted) setState(() => _dragOffset = _offset.value);
  }

  void _handleDragStart(DragStartDetails _) {
    _offset.stop();
    _raw = _offset.value;
    _armed = false;
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (_closing) return;
    final dy = details.primaryDelta ?? details.delta.dy;
    if (dy == 0) return;
    _raw += dy;
    // Down follows the finger; up past rest resists like iOS overscroll.
    _offset.value = _raw >= 0 ? _raw : -AppMotion.rubberBand(-_raw, 400);
    final armed = _raw > _closeDistance;
    if (armed != _armed) {
      _armed = armed;
      widget.controller.hapticSelection();
    }
  }

  void _handleDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    _armed = false;
    if (velocity > _closeVelocity ||
        (_raw > _closeDistance && velocity > -_closeVelocity)) {
      _close(velocity);
      return;
    }
    _springHome(velocity);
  }

  void _springHome(double velocity) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _offset.value = 0;
      return;
    }
    _offset.animateWith(
      SpringSimulation(AppMotion.spring, _offset.value, 0, velocity),
    );
  }

  /// Slide the sheet off along the drag (at least as fast as the flick),
  /// then pop — the route's reverse transition runs while it's off-screen.
  Future<void> _close(double velocity) async {
    if (_closing) return;
    _closing = true;
    widget.controller.hapticLight();
    final screenH = MediaQuery.sizeOf(context).height;
    if (MediaQuery.disableAnimationsOf(context)) {
      _offset.value = screenH;
    } else {
      final remaining = screenH - _offset.value;
      final ms = velocity > 0
          ? (remaining / velocity * 1000).clamp(120.0, 260.0)
          : 260.0;
      await _offset.animateTo(
        screenH,
        duration: Duration(milliseconds: ms.round()),
        curve: AppMotion.exit,
      );
    }
    if (!mounted) return;
    final popped = await Navigator.of(context).maybePop();
    if (!popped && mounted) {
      // Something vetoed the pop: bring the sheet back rather than strand it.
      _closing = false;
      _springHome(0);
    }
  }

  /// Pull-down-to-close from anywhere on the player: when the content is at
  /// its top and the user keeps pulling, the bounce overscroll past
  /// [_closeDistance] closes the sheet (Apple Music behaviour).
  bool _onContentScroll(ScrollNotification n) {
    if (_closing || n.metrics.axis != Axis.vertical) return false;
    if (n is ScrollUpdateNotification &&
        n.dragDetails != null &&
        n.metrics.pixels < n.metrics.minScrollExtent - _closeDistance * 0.75) {
      _close(0);
    }
    return false;
  }

  /// Artwork colour fading out behind the player, strongest beside the cover
  /// and gone before the text and controls.
  Gradient? _ambientGradient(ColorScheme scheme) {
    final track = widget.controller.currentTrack;
    if (!widget.controller.immersiveCanvas || track == null) return null;
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: const [0, 0.65],
      colors: [
        Color.alphaBlend(
          track.colors.first.withValues(alpha: 0.28),
          scheme.surface,
        ),
        scheme.surface,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return RepaintBoundary(
      child: Transform.translate(
        offset: Offset(0, _dragOffset),
        child: Material(
          key: const Key('player-overlay-sheet'),
          color: scheme.surface,
          child: DecoratedBox(
            decoration: BoxDecoration(gradient: _ambientGradient(scheme)),
            child: SafeArea(
              child: Column(
                children: [
                  // Drag handle — follows your finger, then settles or closes.
                  Semantics(
                    button: true,
                    label: 'Close player',
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () => _close(0),
                      onVerticalDragStart: _handleDragStart,
                      onVerticalDragUpdate: _handleDragUpdate,
                      onVerticalDragEnd: _handleDragEnd,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.screenInset,
                          AppSpacing.lg,
                          AppSpacing.screenInset,
                          AppSpacing.md,
                        ),
                        child: Center(
                          child: Container(
                            width: 40,
                            height: 4,
                            decoration: BoxDecoration(
                              color: scheme.outlineVariant,
                              borderRadius: AppRadii.all(AppRadii.pill),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Player content
                  Expanded(
                    child: NotificationListener<ScrollNotification>(
                      onNotification: _onContentScroll,
                      child: PlayerPage(
                        key: const Key('player-deck'),
                        animation: widget.animation,
                        artworkAnimation: widget.artworkAnimation,
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.screenInset,
                          AppSpacing.sm,
                          AppSpacing.screenInset,
                          AppSpacing.xl,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
