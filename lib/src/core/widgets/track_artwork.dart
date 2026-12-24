import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:on_audio_query/on_audio_query.dart';

import '../../app/theme/design_tokens.dart';
import '../models/music_models.dart';

class TrackArtwork extends StatelessWidget {
  const TrackArtwork({super.key, required this.track, this.borderRadius});

  final Track track;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    final r = borderRadius ?? AppRadii.all(AppRadii.lg);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : 256.0;
        final pixels = (width * MediaQuery.devicePixelRatioOf(context))
            .round()
            .clamp(64, 1200);
        return RepaintBoundary(
          child: ClipRRect(borderRadius: r, child: _buildArtwork(pixels)),
        );
      },
    );
  }

  // Every tile decodes at one of these widths, so a cover seen once is already
  // in the image cache when the next page or the player opens.
  static const _thumb = 256;
  static const _medium = 600;
  static const _full = 1200;

  Widget _buildArtwork(int pixels) {
    final thumb = _provider(_thumb);
    if (thumb == null) return _fallbackArtwork();
    final base = Image(
      image: thumb,
      fit: BoxFit.cover,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => _fallbackArtwork(),
    );
    if (pixels <= _thumb) return SizedBox.expand(child: base);
    return Stack(
      fit: StackFit.expand,
      children: [
        base,
        Image(
          image: _provider(pixels <= _medium ? _medium : _full)!,
          fit: BoxFit.cover,
          excludeFromSemantics: true,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
          frameBuilder: (_, child, frame, sync) => sync
              ? child
              : AnimatedOpacity(
                  opacity: frame == null ? 0 : 1,
                  duration: AppMotion.durFast,
                  child: child,
                ),
        ),
      ],
    );
  }

  ImageProvider? _provider(int width) {
    final path = track.artworkFilePath;
    if (path != null && File(path).existsSync()) {
      return ResizeImage(FileImage(File(path)), width: width);
    }
    final id = track.artworkQueryId;
    if (id != null) {
      return _DeviceArtwork.missing.contains(id)
          ? null
          : _DeviceArtwork(id, width);
    }
    final url = track.artworkUrl;
    if (url != null && url.isNotEmpty) {
      return ResizeImage(NetworkImage(url), width: width);
    }
    return null;
  }

  Widget _fallbackArtwork() {
    final start = track.colors.first;
    final end = Color.lerp(
      track.colors.last,
      AppSurfaces.dark.canvas,
      track.colors.length > 1 ? 0.25 : 0.45,
    )!;
    final ink =
        ThemeData.estimateBrightnessForColor(Color.lerp(start, end, 0.5)!) ==
            Brightness.dark
        ? AppSurfaces.dark.textPrimary
        : AppSurfaces.light.textPrimary;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [start, end],
        ),
      ),
      // Scales with the tile, so the glyph reads the same in a row and full
      // screen.
      child: FractionallySizedBox(
        widthFactor: 0.42,
        heightFactor: 0.42,
        child: FittedBox(
          child: Icon(
            Icons.music_note_rounded,
            color: ink.withValues(alpha: 0.85),
          ),
        ),
      ),
    );
  }
}

/// Embedded cover of a song in the device library, held by Flutter's image
/// cache so it is only queried once per size.
@immutable
class _DeviceArtwork extends ImageProvider<_DeviceArtwork> {
  const _DeviceArtwork(this.id, this.width);

  final int id;
  final int width;

  /// Songs known to have no cover, so they go straight to the fallback.
  static final missing = <int>{};

  @override
  Future<_DeviceArtwork> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _DeviceArtwork key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final bytes = await OnAudioQuery().queryArtwork(
      id,
      ArtworkType.AUDIO,
      size: width,
      quality: 90,
    );
    if (bytes == null || bytes.isEmpty) {
      missing.add(id);
      throw StateError('Song $id has no artwork');
    }
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) =>
      other is _DeviceArtwork && other.id == id && other.width == width;

  @override
  int get hashCode => Object.hash(id, width);
}
