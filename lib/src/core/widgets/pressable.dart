import 'package:flutter/material.dart';

import '../../app/theme/design_tokens.dart';

/// The app's one tactile primitive: the child dips to [scale] the instant a
/// finger lands and springs back on release, so every control answers touch
/// within a frame instead of waiting for a ripple to bloom.
///
/// - Scale only (transform, no layout change), so neighbours never shift.
/// - [onTap] null = disabled: no scale, dimmed, announced as disabled.
/// - Honours `MediaQuery.disableAnimations` (no scale, still tappable).
/// - Haptics stay with the caller: each control knows its own weight.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.scale = AppMotion.pressScale,
    this.semanticLabel,
    this.button = true,
    this.minSize = 48,
    this.dimWhenDisabled = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;

  /// Label for screen readers when the child is icon-only.
  final String? semanticLabel;
  final bool button;

  /// Hit area floor (Material 48 dp); the visual child may be smaller.
  final double minSize;
  final bool dimWhenDisabled;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  bool get _enabled => widget.onTap != null || widget.onLongPress != null;

  void _set(bool down) {
    if (_down == down || !mounted) return;
    setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final pressed = _down && _enabled && !still;
    Widget child = AnimatedScale(
      scale: pressed ? widget.scale : 1,
      duration: pressed ? AppMotion.durPress : AppMotion.durRelease,
      curve: pressed ? AppMotion.standard : AppMotion.release,
      child: widget.child,
    );
    if (!_enabled && widget.dimWhenDisabled) {
      child = Opacity(opacity: 0.38, child: child);
    }
    return Semantics(
      button: widget.button,
      enabled: _enabled,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: _enabled ? (_) => _set(true) : null,
        onTapUp: _enabled ? (_) => _set(false) : null,
        onTapCancel: () => _set(false),
        onTap: widget.onTap,
        onLongPress: widget.onLongPress == null
            ? null
            : () {
                _set(false);
                widget.onLongPress!();
              },
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: widget.minSize,
            minHeight: widget.minSize,
          ),
          child: Center(widthFactor: 1, heightFactor: 1, child: child),
        ),
      ),
    );
  }
}
