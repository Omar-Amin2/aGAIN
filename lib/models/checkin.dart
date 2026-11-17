import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../services/cloud/sync_schema.dart';
import 'body_measurement.dart';

/// What a coach can ask a client to include in a check-in. The names are the
/// server's strings (`checkinRequests.parts`).
enum CheckinPart { inbody, photos, weight, note }

/// [v] as check-in parts: names this build doesn't know are left out.
Set<CheckinPart> _parts(Object? v) => v is List
    ? {
        for (final n in v)
          for (final p in CheckinPart.values)
            if (p.name == n) p,
      }
    : const {};

DateTime? _instant(Object? v) => switch (v) {
  DateTime d => d,
  num n => DateTime.fromMillisecondsSinceEpoch(n.toInt()),
  _ => null,
};

/// A request from a coach for a check-in (`users/{client}/checkinRequests`),
/// written by the server. [status] is the server's string (`open`,
/// `answered`, `replaced`); [checkinId] is the check-in that answered it.
@immutable
class PendingCheckin {
  const PendingCheckin({
    required this.id,
    required this.linkId,
    required this.coachName,
    required this.parts,
    required this.createdAt,
    required this.dueAt,
    this.repeat = false,
    this.status = 'open',
    this.checkinId,
  });

  final String id, linkId, coachName;
  final Set<CheckinPart> parts;
  final DateTime createdAt, dueAt;

  /// Whether the weekly repeat made it (rather than the coach asking now).
  final bool repeat;
  final String status;
  final String? checkinId;

  bool get isOpen => status == 'open';

  /// [json] as the Firestore layer hands it over, Timestamps already
  /// DateTimes (or epoch milliseconds, P20). A missing `createdAt` is a
  /// server timestamp not yet resolved in a local snapshot, so it is now.
  /// Throws [FormatException] when it isn't a request.
  factory PendingCheckin.fromJson(String id, Map<String, Object?> json) {
    final link = json['linkId'];
    if (link is! String || link.isEmpty) throw FormatException('Not a check-in request: $id');
    final created = _instant(json['createdAt']) ?? clock.now();
    return PendingCheckin(
      id: id,
      linkId: link,
      coachName: json['coachName'] as String? ?? '',
      parts: _parts(json['parts']),
      createdAt: created,
      dueAt: _instant(json['dueAt']) ?? created,
      repeat: json['repeat'] == true,
      status: json['status'] as String? ?? 'open',
      checkinId: json['checkinId'] as String?,
    );
  }

  PendingCheckin copyWith({String? status, String? checkinId}) => PendingCheckin(
    id: id,
    linkId: linkId,
    coachName: coachName,
    parts: parts,
    createdAt: createdAt,
    dueAt: dueAt,
    repeat: repeat,
    status: status ?? this.status,
    checkinId: checkinId ?? this.checkinId,
  );

  @override
  bool operator ==(Object other) =>
      other is PendingCheckin &&
      other.id == id &&
      other.linkId == linkId &&
      other.coachName == coachName &&
      setEquals(other.parts, parts) &&
      other.createdAt == createdAt &&
      other.dueAt == dueAt &&
      other.repeat == repeat &&
      other.status == status &&
      other.checkinId == checkinId;

  @override
  int get hashCode =>
      Object.hash(id, linkId, coachName, Object.hashAllUnordered(parts), createdAt, dueAt, repeat, status, checkinId);
}

/// The weekly repeat a coach set on a link (`coachLinks.checkinRepeat` with
/// `checkinNextAt`): [weekday] 1 = Monday … 7 = Sunday as `DateTime.weekday`,
/// [minute] of the local day in [tz], and when it is next due.
@immutable
class CheckinRepeatInfo {
  const CheckinRepeatInfo({
    required this.parts,
    required this.weekday,
    required this.minute,
    required this.tz,
    required this.nextAt,
  });

  final Set<CheckinPart> parts;
  final int weekday, minute;
  final String tz;
  final DateTime nextAt;

  /// [json] (`parts`, `weekday`, `minute`, `tz`, and `nextAt` unless
  /// [nextAt] gives it, as the link keeps it apart) as a repeat; null when
  /// it isn't one.
  static CheckinRepeatInfo? tryParse(Object? json, {Object? nextAt}) {
    if (json is! Map) return null;
    final weekday = json['weekday'], minute = json['minute'], tz = json['tz'];
    final next = _instant(nextAt ?? json['nextAt']);
    final parts = _parts(json['parts']);
    if (weekday is! int || weekday < 1 || weekday > 7) return null;
    if (minute is! int || minute < 0 || minute > 1439) return null;
    if (tz is! String || tz.isEmpty || next == null || parts.isEmpty) return null;
    return CheckinRepeatInfo(parts: parts, weekday: weekday, minute: minute, tz: tz, nextAt: next);
  }

  @override
  bool operator ==(Object other) =>
      other is CheckinRepeatInfo &&
      setEquals(other.parts, parts) &&
      other.weekday == weekday &&
      other.minute == minute &&
      other.tz == tz &&
      other.nextAt == nextAt;

  @override
  int get hashCode => Object.hash(Object.hashAllUnordered(parts), weekday, minute, tz, nextAt);
}

/// The side a shared progress photo shows (`photos.pose`).
enum PhotoPose { front, side, back }

/// A check-in the client answered for their coach (`checkins`, schema v9):
/// synced, created once. [linkId] is the coach link it was sent for
/// (`{coach}_{client}`), [requestId] the coach's request it answers (null for
/// one the client started), [submittedAt] when it was sent.
///
/// [weightKg] and [inbody] (values by kind, stored units) are body data the
/// client chose to include; [photoIds] are the progress photos shared with it
/// and [measurementIds] the measurements logged with it. A synced check-in
/// holds at most [maxPhotos] photo ids of at most [maxIdLength] characters
/// each (Ruling R5; the coach's photo events check the same).
class Checkin {
  Checkin({
    required this.id,
    required this.linkId,
    this.requestId,
    required this.submittedAt,
    this.weightKg,
    Map<MeasurementKind, double> inbody = const {},
    this.note,
    List<String> photoIds = const [],
    List<String> measurementIds = const [],
  })  : inbody = Map.unmodifiable(inbody),
        photoIds = List.unmodifiable(photoIds),
        measurementIds = List.unmodifiable(measurementIds);

  /// Most photos a check-in shares.
  static const maxPhotos = 20;

  /// Longest id a check-in names (a photo's, a measurement's, its own).
  static const maxIdLength = 128;

  final String id;
  final String linkId;
  final String? requestId;
  final DateTime submittedAt;
  final double? weightKg;
  final Map<MeasurementKind, double> inbody;
  final String? note;
  final List<String> photoIds;
  final List<String> measurementIds;

  static final _spec = SyncSchema.of(SyncEntity.checkin);

  /// Whether the shape is one a document may have: every id at most
  /// [maxIdLength] characters, at most [maxPhotos] photos.
  bool get isValid =>
      id.isNotEmpty &&
      id.length <= maxIdLength &&
      linkId.isNotEmpty &&
      photoIds.length <= maxPhotos &&
      photoIds.every((p) => p.isNotEmpty && p.length <= maxIdLength) &&
      measurementIds.every((m) => m.length <= maxIdLength);

  /// The table's row.
  Map<String, Object?> toRow() => {
        'id': id,
        'link_id': linkId,
        'request_id': requestId,
        'submitted_at': submittedAt.millisecondsSinceEpoch,
        'weight_kg': weightKg,
        'inbody': inbody.isEmpty
            ? null
            : jsonEncode({for (final e in inbody.entries) e.key.dbName: e.value}),
        'note': note,
        'photo_ids': jsonEncode(photoIds),
        'measurement_ids': jsonEncode(measurementIds),
      };

  /// Reads a row (the table's, or a pulled document through
  /// `SyncCodec.fieldsToRow`). Lists and maps that don't parse read as empty;
  /// an InBody kind this build doesn't know is left out.
  static Checkin fromRow(Map<String, Object?> row) => Checkin(
        id: row['id'] as String,
        linkId: row['link_id'] as String,
        requestId: row['request_id'] as String?,
        submittedAt: DateTime.fromMillisecondsSinceEpoch(row['submitted_at'] as int),
        weightKg: (row['weight_kg'] as num?)?.toDouble(),
        inbody: _inbody(_json(row['inbody'])),
        note: row['note'] as String?,
        photoIds: _strings(_json(row['photo_ids'])),
        measurementIds: _strings(_json(row['measurement_ids'])),
      );

  /// A coach-read document's [fields] (`SyncCodec.fromRemote`'s shape) as a
  /// check-in with [id]; null when `linkId` or `submittedAt` is missing, or
  /// the document doesn't decode.
  static Checkin? fromFields(String id, Map<String, Object?> fields) {
    try {
      final row = SyncCodec.fieldsToRow(_spec, SyncCodec.fromRemote(_spec, fields));
      if (row['link_id'] == null || row['submitted_at'] == null) return null;
      return fromRow({...row, 'id': id});
    } catch (_) {
      return null;
    }
  }

  static Object? _json(Object? v) {
    if (v is! String) return v;
    try {
      return jsonDecode(v);
    } catch (_) {
      return null;
    }
  }

  static List<String> _strings(Object? v) => v is List ? [for (final e in v) if (e is String) e] : const [];

  static Map<MeasurementKind, double> _inbody(Object? v) {
    if (v is! Map) return const {};
    return {
      for (final e in v.entries)
        if (MeasurementKind.fromDbName(e.key) case final kind?)
          if (e.value is num) kind: (e.value as num).toDouble(),
    };
  }

  @override
  String toString() => 'Checkin($id for $linkId at $submittedAt)';
}
