import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/exercise.dart';
import '../services/demo_media.dart';
import '../services/demo_service.dart';
import '../services/photo_service.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'first_frame_image.dart';
import 'muscle_pictogram.dart';

/// What an exercise's thumbnail shows ([resolveThumbnail]).
@immutable
sealed class ThumbnailChoice {
  const ThumbnailChoice();
}

/// The lifter's own photo of the machine: it always wins.
final class MachinePhotoThumbnail extends ThumbnailChoice {
  const MachinePhotoThumbnail(this.file);
  final File file;
}

/// A demo's still on the phone: a licensed pack's, or the exercise's first
/// demo photo, bundled with the app or downloaded already.
final class DemoThumbnail extends ThumbnailChoice {
  const DemoThumbnail(this.still);
  final DemoStill still;
}

/// No picture on the phone: the [MusclePictogram].
final class PictogramThumbnail extends ThumbnailChoice {
  const PictogramThumbnail();
}

/// [e]'s thumbnail, the first of: its machine photo, the demo pack's still,
/// its first demo frame bundled with the app, the same frame downloaded
/// before, and the pictogram. Only what is on the phone counts: a list never
/// waits for the network.
ThumbnailChoice resolveThumbnail(Exercise e, {PhotoService? photos, DemoService? demos}) {
  if (photos?.resolve(e.machinePhotoUrl) case final file?) return MachinePhotoThumbnail(file);
  if (demos?.thumbnailOnPhone(e) case final still?) return DemoThumbnail(still);
  return const PictogramThumbnail();
}

/// An exercise's square thumbnail, everywhere exercises are listed: its
/// machine photo, else its demo's first frame cropped to the figure, else a
/// pictogram of the muscles it trains with its equipment
/// ([resolveThumbnail]). Rimmed in the muscle group's plate colour.
///
/// With no picture on the phone it asks [DemoService.fetchThumbnail] for
/// one in the background and shows it when it lands. To a screen reader it
/// is an image named after the exercise, unless [excludeFromSemantics]
/// (where the exercise's name is read beside it already).
class ExerciseThumb extends StatefulWidget {
  const ExerciseThumb({
    super.key,
    required this.exercise,
    this.size = 48,
    this.showCameraBadge = false,
    this.excludeFromSemantics = false,
    this.width,
  });

  final Exercise exercise;

  /// Its height, and its width unless [width] is given.
  final double size;

  /// A banner rather than a tile (workout-ui's overview rows): [width]
  /// wide, [size] tall, the picture alone with no rim or rounding.
  final double? width;

  /// Small camera badge hinting that tapping attaches a machine photo.
  final bool showCameraBadge;

  /// Leaves the image out of the semantics tree: the row it sits in names
  /// the exercise already.
  final bool excludeFromSemantics;

  @override
  State<ExerciseThumb> createState() => _ExerciseThumbState();
}

class _ExerciseThumbState extends State<ExerciseThumb> {
  /// The exercise whose picture was asked for, so a rebuild doesn't ask
  /// again.
  String? _asked;

  @override
  Widget build(BuildContext context) {
    final photos = Provider.of<PhotoService?>(context, listen: false);
    final demos = Provider.of<DemoService?>(context, listen: false);
    ThumbnailChoice choose() => resolveThumbnail(widget.exercise, photos: photos, demos: demos);
    final choice = choose();
    if (choice is! PictogramThumbnail || demos == null) return _thumb(context, choice, demos);
    _ask(demos);
    // Until a picture lands (this one's download, or its demo opened).
    return ValueListenableBuilder<int>(
      valueListenable: demos.downloads,
      builder: (context, _, _) => _thumb(context, choose(), demos),
    );
  }

  void _ask(DemoService demos) {
    final e = widget.exercise;
    if (_asked == e.id || !demos.fetchThumbnails) return;
    _asked = e.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) demos.fetchThumbnail(e);
    });
  }

  Widget _thumb(BuildContext context, ThumbnailChoice choice, DemoService? demos) {
    final e = widget.exercise;
    final size = widget.size;
    final width = widget.width ?? size;
    final banner = widget.width != null;
    final p = context.palette;
    final px = (size * MediaQuery.devicePixelRatioOf(context)).round();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    Widget pictogram() => banner
        ? Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: EdgeInsetsDirectional.only(start: size * 0.1),
              child: MusclePictogram(exercise: e, size: size * 0.8),
            ),
          )
        : MusclePictogram(exercise: e, size: size);
    Widget picture(ImageProvider image, {Alignment alignment = Alignment.center}) => Image(
      image: image,
      width: width,
      height: size,
      fit: BoxFit.cover,
      alignment: alignment,
      gaplessPlayback: true,
      excludeFromSemantics: true,
      // A file that won't decode shows the pictogram rather than a hole.
      errorBuilder: (_, _, _) => pictogram(),
      // Fades in the first time it decodes; at once from the cache.
      frameBuilder: (context, child, frame, sync) => sync
          ? child
          : AnimatedOpacity(
              opacity: frame == null ? 0 : 1,
              duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 160),
              curve: Curves.easeOut,
              child: child,
            ),
    );
    final content = switch (choice) {
      MachinePhotoThumbnail(:final file) => picture(ResizeImage(FileImage(file), width: px)),
      DemoThumbnail(:final still) => picture(_image(still, demos!, px), alignment: still.focus),
      PictogramThumbnail() => pictogram(),
    };
    final tile = banner
        ? ClipRect(
            child: SizedBox(width: width, height: size, child: content),
          )
        : Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.sm),
              color: p.glassFillStrong,
              // Rounded borders must be uniform, so the plate color rings it.
              border: Border.all(color: p.muscle(e.muscleGroup).withValues(alpha: 0.85), width: 1.5),
            ),
            clipBehavior: Clip.antiAlias,
            child: content,
          );
    final Widget thumb = widget.showCameraBadge ? _withBadge(tile, p, hasPhoto: choice is MachinePhotoThumbnail) : tile;
    if (widget.excludeFromSemantics) return ExcludeSemantics(child: thumb);
    return Semantics(image: true, label: e.displayName, excludeSemantics: true, child: thumb);
  }

  /// [still] decoded at the thumbnail's height: an animation's first frame
  /// only, a photo as it is.
  static ImageProvider _image(DemoStill still, DemoService demos, int px) {
    final source = still.source;
    if (still.animated) {
      return switch (source) {
        DemoAsset(:final name) => FirstFrameImage.asset(name, height: px),
        DemoDownload() => FirstFrameImage.file(demos.fileOf(source), height: px),
      };
    }
    // On the phone: resolveThumbnail only picks a still that is.
    return ResizeImage(demos.imageOf(source)!, height: px);
  }

  static Widget _withBadge(Widget tile, AppPalette p, {required bool hasPhoto}) => Stack(
    clipBehavior: Clip.none,
    children: [
      tile,
      // The end corner, mirrored in Arabic (money.md §4.1, F224).
      PositionedDirectional(
        end: -4,
        bottom: -4,
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: p.primary,
            border: Border.all(color: p.base, width: 1.5),
          ),
          child: Icon(hasPhoto ? Icons.photo_rounded : Icons.photo_camera_rounded, size: 11, color: p.onPrimary),
        ),
      ),
    ],
  );
}
