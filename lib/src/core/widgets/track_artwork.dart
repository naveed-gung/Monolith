import 'dart:io';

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

  Widget _buildArtwork(int pixels) {
    if (track.artworkFilePath != null) {
      final artworkFile = File(track.artworkFilePath!);
      if (artworkFile.existsSync()) {
        return Image.file(
          artworkFile,
          cacheWidth: pixels,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallbackArtwork(),
        );
      }
    }

    if (track.artworkQueryId != null) {
      return QueryArtworkWidget(
        id: track.artworkQueryId!,
        type: ArtworkType.AUDIO,
        artworkBorder: BorderRadius.zero,
        artworkFit: BoxFit.cover,
        nullArtworkWidget: _fallbackArtwork(),
      );
    }

    if (track.artworkUrl != null && track.artworkUrl!.isNotEmpty) {
      return Image.network(
        track.artworkUrl!,
        cacheWidth: pixels,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _fallbackArtwork(),
      );
    }

    return _fallbackArtwork();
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
