import 'package:flutter/material.dart';

import '../../app/theme/design_tokens.dart';

/// Tappable cards dip to [AppMotion.pressScaleCard] while held (driven by
/// the InkWell's own highlight, so semantics and focus are unchanged).
class AppCard extends StatefulWidget {
  const AppCard({
    super.key,
    required this.child,
    this.padding,
    this.color,
    this.borderRadius,
    this.onTap,
    this.elevated = false,
    this.clip = false,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final Color? color;
  final BorderRadius? borderRadius;
  final VoidCallback? onTap;
  final bool elevated;
  final bool clip;

  @override
  State<AppCard> createState() => _AppCardState();
}

class _AppCardState extends State<AppCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final AppCard(
      :child,
      :padding,
      :color,
      :borderRadius,
      :onTap,
      :elevated,
      :clip,
    ) = widget;
    final scheme = Theme.of(context).colorScheme;
    final brightness = Theme.of(context).brightness;
    final r = borderRadius ?? AppRadii.all(AppRadii.lg);
    final bg =
        color ??
        (elevated ? scheme.surfaceContainerHigh : scheme.surfaceContainerLow);

    final card = ClipRRect(
      borderRadius: r,
      clipBehavior: clip || onTap != null ? Clip.antiAlias : Clip.none,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: r,
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.5),
            width: 0.5,
          ),
          boxShadow: elevated ? AppElevation.card(brightness) : null,
        ),
        child: onTap != null
            ? Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: onTap,
                  onHighlightChanged: (v) => setState(() => _pressed = v),
                  borderRadius: r,
                  child: Padding(
                    padding: padding ?? const EdgeInsets.all(AppSpacing.lg),
                    child: child,
                  ),
                ),
              )
            : Padding(
                padding: padding ?? const EdgeInsets.all(AppSpacing.lg),
                child: child,
              ),
      ),
    );
    if (onTap == null || MediaQuery.disableAnimationsOf(context)) return card;
    return AnimatedScale(
      scale: _pressed ? AppMotion.pressScaleCard : 1,
      duration: _pressed ? AppMotion.durPress : AppMotion.durRelease,
      curve: _pressed ? AppMotion.standard : AppMotion.release,
      child: card,
    );
  }
}
