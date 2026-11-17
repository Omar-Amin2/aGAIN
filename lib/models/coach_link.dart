import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'checkin.dart';

/// `coachLinks/{coachUid}_{clientUid}`: who coaches whom (spec §4). The server
/// creates and reactivates it; the client may switch [shareBody] and end it.
@immutable
class CoachLink {
  const CoachLink({
    required this.id,
    required this.coachUid,
    required this.clientUid,
    required this.active,
    required this.shareBody,
    required this.createdAt,
    this.endedAt,
    this.notifyWorkouts = false,
    this.notifyPRs = false,
    this.checkinRepeat,
  });

  final String id;
  final String coachUid;
  final String clientUid;
  final bool active;

  /// Whether the coach may see body measurements (`scopes.body`).
  final bool shareBody;
  final DateTime createdAt;
  final DateTime? endedAt;

  /// The coach's push switches (`notifyWorkouts`, `notifyPRs`): off until the
  /// coach turns them on, per client.
  final bool notifyWorkouts;
  final bool notifyPRs;

  /// The weekly check-in the coach set, if any.
  final CheckinRepeatInfo? checkinRepeat;

  /// [json] as the Firestore layer hands it over, with timestamps already
  /// converted to [DateTime] (or epoch milliseconds). A missing [createdAt]
  /// is a server timestamp not yet resolved in a local snapshot, so it is now.
  /// Throws [FormatException] when the document isn't a link at all.
  factory CoachLink.fromJson(String id, Map<String, Object?> json) {
    final coach = json['coachUid'], client = json['clientUid'];
    if (coach is! String || coach.isEmpty || client is! String || client.isEmpty) {
      throw FormatException('Not a coach link: $id');
    }
    final scopes = json['scopes'];
    return CoachLink(
      id: id,
      coachUid: coach,
      clientUid: client,
      active: json['status'] == 'active',
      shareBody: scopes is Map && scopes['body'] == true,
      createdAt: _time(json['createdAt']) ?? clock.now(),
      endedAt: _time(json['endedAt']),
      notifyWorkouts: json['notifyWorkouts'] == true,
      notifyPRs: json['notifyPRs'] == true,
      checkinRepeat: CheckinRepeatInfo.tryParse(json['checkinRepeat'], nextAt: json['checkinNextAt']),
    );
  }

  static DateTime? _time(Object? v) => switch (v) {
    DateTime d => d,
    num n => DateTime.fromMillisecondsSinceEpoch(n.toInt()),
    _ => null,
  };

  CoachLink copyWith({
    bool? active,
    bool? shareBody,
    DateTime? endedAt,
    bool? notifyWorkouts,
    bool? notifyPRs,
    CheckinRepeatInfo? checkinRepeat,
    bool clearCheckinRepeat = false,
  }) => CoachLink(
    id: id,
    coachUid: coachUid,
    clientUid: clientUid,
    active: active ?? this.active,
    shareBody: shareBody ?? this.shareBody,
    createdAt: createdAt,
    endedAt: endedAt ?? this.endedAt,
    notifyWorkouts: notifyWorkouts ?? this.notifyWorkouts,
    notifyPRs: notifyPRs ?? this.notifyPRs,
    checkinRepeat: clearCheckinRepeat ? null : checkinRepeat ?? this.checkinRepeat,
  );

  @override
  bool operator ==(Object other) =>
      other is CoachLink &&
      other.id == id &&
      other.coachUid == coachUid &&
      other.clientUid == clientUid &&
      other.active == active &&
      other.shareBody == shareBody &&
      other.createdAt == createdAt &&
      other.endedAt == endedAt &&
      other.notifyWorkouts == notifyWorkouts &&
      other.notifyPRs == notifyPRs &&
      other.checkinRepeat == checkinRepeat;

  @override
  int get hashCode => Object.hash(id, coachUid, clientUid, active, shareBody, createdAt, endedAt, notifyWorkouts, notifyPRs, checkinRepeat);
}
