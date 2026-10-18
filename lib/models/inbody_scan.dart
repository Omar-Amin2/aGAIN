import 'body_measurement.dart';

/// One InBody result (decisions, 18 Oct): the measurements logged together
/// from one sheet, read from its photo or typed in. Not a table of its own:
/// the rows that share a [BodyMeasurement.scanId] are the scan, so each
/// value also charts as its kind and syncs as any measurement does.
class InBodyScan {
  InBodyScan(this.id, List<BodyMeasurement> rows)
      : assert(rows.isNotEmpty && rows.every((m) => m.scanId == id)),
        values = {for (final m in rows) m.kind: m},
        measuredAt = rows.first.measuredAt;

  final String id;

  /// Its value of each kind it has, as saved.
  final Map<MeasurementKind, BodyMeasurement> values;

  /// When the scan was taken: its rows share the moment.
  final DateTime measuredAt;

  /// Its [kind] value in stored units; null when it has none.
  double? valueOf(MeasurementKind kind) => values[kind]?.value;

  /// The note saved with it (each row carries the same one).
  String? get note => values.values.first.note;

  /// The scans in [newestFirst] (measurements in `BodyStore`'s order), in
  /// the same order: newest first, the later saved first on a tie.
  static List<InBodyScan> group(List<BodyMeasurement> newestFirst) {
    final byId = <String, List<BodyMeasurement>>{};
    for (final m in newestFirst) {
      final id = m.scanId;
      if (id != null) byId.putIfAbsent(id, () => []).add(m);
    }
    return [for (final MapEntry(:key, :value) in byId.entries) InBodyScan(key, value)];
  }
}
