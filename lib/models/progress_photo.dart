/// A progress photo of the lifter: an image file in the app's documents
/// folder and when it was taken. Stored in Hive as a plain map (no
/// adapter): `{'imagePath': 'progress/1759750000000.jpg', 'takenAt':
/// epoch ms, 'note': String?}`, plus `'measurementIds': [String]` once the
/// lifter links it to measurements (H21). There is deliberately no body
/// weight here: that belongs to the body measurements (SQLite), which a
/// photo only points at, so a corrected weigh-in shows on its photo too.
class ProgressPhoto {
  const ProgressPhoto({
    required this.id,
    required this.imagePath,
    required this.takenAt,
    this.note,
    this.measurementIds = const [],
  });

  /// The Hive key.
  final String id;

  /// Relative to the documents folder: the folder's absolute path changes
  /// when iOS reinstalls or updates the app.
  final String imagePath;
  final DateTime takenAt;
  final String? note;

  /// The body measurements (`body_measurements.id`) logged with this photo,
  /// e.g. the weigh-in of the morning it was taken. An id whose measurement
  /// was deleted stays until the link is changed, so Undo of a delete links
  /// it again; readers skip ids they can't find.
  final List<String> measurementIds;

  ProgressPhoto copyWith({DateTime? takenAt, String? Function()? note, List<String>? measurementIds}) =>
      ProgressPhoto(
        id: id,
        imagePath: imagePath,
        takenAt: takenAt ?? this.takenAt,
        note: note != null ? note() : this.note,
        measurementIds: measurementIds ?? this.measurementIds,
      );

  /// A photo with no links is stored as before links existed.
  Map<String, Object?> toMap() => {
        'imagePath': imagePath,
        'takenAt': takenAt.millisecondsSinceEpoch,
        'note': note,
        if (measurementIds.isNotEmpty) 'measurementIds': measurementIds,
      };

  /// The photo stored under [key], or null for a record this version can't
  /// read (it is skipped rather than breaking the grid). Links that aren't
  /// a list of ids are read as none: the photo matters more than its links.
  static ProgressPhoto? fromEntry(Object? key, Object? value) {
    if (key is! String || value is! Map) return null;
    final path = value['imagePath'];
    final takenAt = value['takenAt'];
    final note = value['note'];
    final links = value['measurementIds'];
    if (path is! String || path.isEmpty || takenAt is! int) return null;
    return ProgressPhoto(
      id: key,
      imagePath: path,
      takenAt: DateTime.fromMillisecondsSinceEpoch(takenAt),
      note: note is String && note.isNotEmpty ? note : null,
      measurementIds: links is List
          ? List.unmodifiable({for (final id in links) if (id is String && id.isNotEmpty) id})
          : const [],
    );
  }
}
