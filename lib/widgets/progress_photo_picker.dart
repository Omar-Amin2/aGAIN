import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/progress_photo.dart';
import '../state/progress_photo_store.dart';
import '../theme/app_palette.dart';
import 'glass_sheet.dart';
import 'progress_photo_image.dart';

/// One photo from the app's own Progress photos gallery, newest first, in a
/// sheet (spec §6: a check-in photo is "picked from the Progress photos
/// gallery", not the phone's library). Null when the sheet is closed.
Future<ProgressPhoto?> pickProgressPhoto(BuildContext context) async {
  final store = context.read<ProgressPhotoStore>();
  final photos = store.photos;
  final id = await showGlassSheet<String>(
    context,
    builder: (context) => ProgressPhotoPicker(
      photos: photos,
      header: photos.isEmpty
          ? Text(tr('No progress photos yet. Take one instead.'), style: TextStyle(color: context.palette.textSecondary))
          : null,
    ),
  );
  return id == null ? null : store.find(id);
}
