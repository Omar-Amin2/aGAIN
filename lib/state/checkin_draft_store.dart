import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../models/checkin.dart';

/// A check-in being filled in (coach-4): what the Check-in screen had when
/// it was last changed, so closing the screen or the app loses nothing.
///
/// [checkinId] is made with the draft: its photos are tagged with it, and it
/// becomes the sent [Checkin.id]. [photoIds] are progress photos by the pose
/// they show; [scanId] is an InBody scan saved for it (`BodyStore.scan`).
@immutable
class CheckinDraft {
  const CheckinDraft({
    required this.requestId,
    required this.checkinId,
    this.photoIds = const {},
    this.scanId,
    this.weightKg,
    this.note,
  });

  /// An empty draft for request [requestId], with a new [checkinId].
  factory CheckinDraft.start(String requestId) =>
      CheckinDraft(requestId: requestId, checkinId: const Uuid().v4());

  /// Throws when [json] isn't a draft.
  factory CheckinDraft.fromJson(Map<String, Object?> json) {
    final photos = json['photos'];
    return CheckinDraft(
      requestId: json['requestId'] as String,
      checkinId: json['checkinId'] as String,
      photoIds: {
        if (photos is Map)
          for (final e in photos.entries)
            for (final pose in PhotoPose.values)
              if (pose.name == e.key && e.value is String) pose: e.value as String,
      },
      scanId: json['scanId'] as String?,
      weightKg: (json['weightKg'] as num?)?.toDouble(),
      note: json['note'] as String?,
    );
  }

  final String requestId, checkinId;
  final Map<PhotoPose, String> photoIds;
  final String? scanId;
  final double? weightKg;
  final String? note;

  CheckinDraft copyWith({
    Map<PhotoPose, String>? photoIds,
    String? Function()? scanId,
    double? Function()? weightKg,
    String? Function()? note,
  }) =>
      CheckinDraft(
        requestId: requestId,
        checkinId: checkinId,
        photoIds: photoIds ?? this.photoIds,
        scanId: scanId != null ? scanId() : this.scanId,
        weightKg: weightKg != null ? weightKg() : this.weightKg,
        note: note != null ? note() : this.note,
      );

  Map<String, Object?> toJson() => {
        'requestId': requestId,
        'checkinId': checkinId,
        'photos': {for (final e in photoIds.entries) e.key.name: e.value},
        'scanId': scanId,
        'weightKg': weightKg,
        'note': note,
      };
}

/// The check-in draft of each account on this phone
/// (`coach.checkin.draft.<uid>`), one at a time: a draft for another request
/// is replaced, with a new `checkinId` (the screen starts it). On this phone
/// only: a backup leaves `coach.*` out (`PreferencePolicy`).
class CheckinDraftStore {
  CheckinDraftStore(this._prefs);

  final SharedPreferences _prefs;

  static String keyFor(String uid) => 'coach.checkin.draft.$uid';

  /// [uid]'s draft; null when there is none, or it can't be read.
  CheckinDraft? of(String uid) {
    final raw = _prefs.getString(keyFor(uid));
    if (raw == null) return null;
    try {
      return CheckinDraft.fromJson((jsonDecode(raw) as Map).cast<String, Object?>());
    } catch (e) {
      debugPrint('Check-in draft unreadable, dropped: $e');
      return null;
    }
  }

  Future<void> save(String uid, CheckinDraft d) => _prefs.setString(keyFor(uid), jsonEncode(d.toJson()));

  Future<void> clear(String uid) => _prefs.remove(keyFor(uid));
}
