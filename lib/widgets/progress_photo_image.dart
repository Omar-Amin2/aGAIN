import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/progress_photo.dart';
import '../state/progress_photo_store.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../l10n/l10n.dart';

/// A progress photo's image, or [MissingPhoto] when its file is gone
/// (restored from a backup without it, removed by hand) or can't be read.
/// [cacheWidth] decodes it at the size it is shown, not the camera's.
class ProgressPhotoImage extends StatelessWidget {
  const ProgressPhotoImage({
    super.key,
    required this.photo,
    this.fit = BoxFit.cover,
    this.cacheWidth,
    this.semanticLabel,
  });

  final ProgressPhoto photo;
  final BoxFit fit;
  final int? cacheWidth;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final file = context.read<ProgressPhotoStore>().fileOf(photo);
    if (file == null) return const MissingPhoto();
    // The fill shows the photo's frame while it decodes.
    return ColoredBox(
      color: context.palette.glassFillStrong,
      child: Image.file(
        file,
        fit: fit,
        cacheWidth: cacheWidth,
        semanticLabel: semanticLabel,
        excludeFromSemantics: semanticLabel == null,
        errorBuilder: (_, _, _) => const MissingPhoto(),
      ),
    );
  }
}

/// What stands in for a photo whose file is missing.
class MissingPhoto extends StatelessWidget {
  const MissingPhoto({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ColoredBox(
      color: p.glassFillStrong,
      child: Center(
        // A small tile at large text shrinks it rather than overflowing.
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xs),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.broken_image_outlined, color: p.textSecondary),
                const SizedBox(height: AppSpacing.xs),
                Text(tr('File missing'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: p.textSecondary, fontSize: 12)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A date over the bottom of a photo, on a shade that keeps it legible on
/// any picture.
class PhotoDateCaption extends StatelessWidget {
  const PhotoDateCaption(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x00000000), Color(0xB3000000)],
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 18, 8, 6),
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      );
}
