/// A progress photo of the lifter: an image file in the app's documents
/// folder and when it was taken. Stored in Hive as a plain map (no
/// adapter): `{'imagePath': 'progress/1759750000000.jpg', 'takenAt':
/// epoch ms, 'note': String?}`. There is deliberately no body weight here; that
/// belongs to a body-weight history, not to a picture.
class ProgressPhoto {
  const ProgressPhoto({
    required this.id,
    required this.imagePath,
    required this.takenAt,
    this.note,
  });

  /// The Hive key.
  final String id;

  /// Relative to the documents folder: the folder's absolute path changes
  /// when iOS reinstalls or updates the app.
  final String imagePath;
  final DateTime takenAt;
  final String? note;

  Map<String, Object?> toMap() => {
        'imagePath': imagePath,
        'takenAt': takenAt.millisecondsSinceEpoch,
        'note': note,
      };

  /// The photo stored under [key], or null for a record this version can't
  /// read (it is skipped rather than breaking the grid).
  static ProgressPhoto? fromEntry(Object? key, Object? value) {
    if (key is! String || value is! Map) return null;
    final path = value['imagePath'];
    final takenAt = value['takenAt'];
    final note = value['note'];
    if (path is! String || path.isEmpty || takenAt is! int) return null;
    return ProgressPhoto(
      id: key,
      imagePath: path,
      takenAt: DateTime.fromMillisecondsSinceEpoch(takenAt),
      note: note is String && note.isNotEmpty ? note : null,
    );
  }
}
