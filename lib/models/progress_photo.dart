import 'checkin.dart' show PhotoPose;

/// A progress photo of the lifter: an image file in the app's documents
/// folder and when it was taken. Stored in Hive as a plain map (no
/// adapter): `{'imagePath': 'progress/1759750000000.jpg', 'takenAt':
/// epoch ms, 'note': String?}`, plus `'measurementIds': [String]` once the
/// lifter links it to measurements (H21). There is deliberately no body
/// weight here: that belongs to the body measurements (SQLite), which a
/// photo only points at, so a corrected weigh-in shows on its photo too.
///
/// `'sharedWith'` (a coach link id), `'checkinId'` and `'pose'` (a
/// [PhotoPose] name) are stored only when set.
class ProgressPhoto {
  const ProgressPhoto({
    required this.id,
    required this.imagePath,
    required this.takenAt,
    this.note,
    this.measurementIds = const [],
    this.sharedWith,
    this.checkinId,
    this.pose,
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

  /// The coach link (`{coach}_{client}`) this one photo is shared with, or
  /// null. Written on the phone by photo sharing and by photo backup from
  /// the pulled record (the server clears it when a link ends); never
  /// uploaded by the backup itself.
  final String? sharedWith;

  /// The check-in this photo was taken or picked for, and the side it shows.
  final String? checkinId;
  final PhotoPose? pose;

  ProgressPhoto copyWith({
    DateTime? takenAt,
    String? Function()? note,
    List<String>? measurementIds,
    String? Function()? sharedWith,
    String? Function()? checkinId,
    PhotoPose? Function()? pose,
  }) =>
      ProgressPhoto(
        id: id,
        imagePath: imagePath,
        takenAt: takenAt ?? this.takenAt,
        note: note != null ? note() : this.note,
        measurementIds: measurementIds ?? this.measurementIds,
        sharedWith: sharedWith != null ? sharedWith() : this.sharedWith,
        checkinId: checkinId != null ? checkinId() : this.checkinId,
        pose: pose != null ? pose() : this.pose,
      );

  /// A photo with no links is stored as before links existed.
  Map<String, Object?> toMap() => {
        'imagePath': imagePath,
        'takenAt': takenAt.millisecondsSinceEpoch,
        'note': note,
        if (measurementIds.isNotEmpty) 'measurementIds': measurementIds,
        if (sharedWith != null) 'sharedWith': sharedWith,
        if (checkinId != null) 'checkinId': checkinId,
        if (pose != null) 'pose': pose!.name,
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
    final shared = value['sharedWith'];
    final checkin = value['checkinId'];
    final pose = value['pose'];
    if (path is! String || path.isEmpty || takenAt is! int) return null;
    return ProgressPhoto(
      id: key,
      imagePath: path,
      takenAt: DateTime.fromMillisecondsSinceEpoch(takenAt),
      note: note is String && note.isNotEmpty ? note : null,
      measurementIds: links is List
          ? List.unmodifiable({for (final id in links) if (id is String && id.isNotEmpty) id})
          : const [],
      sharedWith: shared is String && shared.isNotEmpty ? shared : null,
      checkinId: checkin is String && checkin.isNotEmpty ? checkin : null,
      pose: poseNamed(pose),
    );
  }

  /// The [PhotoPose] called [name], or null.
  static PhotoPose? poseNamed(Object? name) {
    for (final pose in PhotoPose.values) {
      if (pose.name == name) return pose;
    }
    return null;
  }
}
