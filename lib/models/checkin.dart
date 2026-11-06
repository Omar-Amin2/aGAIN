import 'dart:convert';

import '../services/cloud/sync_schema.dart';
import 'body_measurement.dart';

/// What a coach can ask a client to include in a check-in. The names are the
/// server's strings (`checkinRequests.parts`).
enum CheckinPart { inbody, photos, weight, note }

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
