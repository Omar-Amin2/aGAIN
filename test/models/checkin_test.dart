// A check-in the client answered (coach-4 T4): its row, its synced document
// and the coach's decoding of a pulled one.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';

void main() {
  final spec = SyncSchema.of(SyncEntity.checkin);
  final sent = DateTime.fromMillisecondsSinceEpoch(1790000000000);

  Checkin full() => Checkin(
        id: 'c1',
        linkId: 'coach_alice',
        requestId: 'req-1',
        submittedAt: sent,
        weightKg: 81.4,
        inbody: const {MeasurementKind.bodyFat: 18.5},
        note: 'slept badly',
        photoIds: const ['p1', 'p2'],
        measurementIds: const ['m1'],
      );

  test('the part names are the server\'s strings', () {
    expect(CheckinPart.values.map((p) => p.name), ['inbody', 'photos', 'weight', 'note']);
    expect(PhotoPose.values.map((p) => p.name), ['front', 'side', 'back']);
  });

  test('a check-in round-trips through rowToFields/fieldsToRow', () {
    final fields = SyncCodec.rowToFields(spec, full().toRow());
    expect(fields['inbody'], {'bodyFat': 18.5});
    expect(fields['photoIds'], ['p1', 'p2']);
    final back = Checkin.fromRow({...SyncCodec.fieldsToRow(spec, fields), 'id': 'c1'});
    expect(back.inbody, {MeasurementKind.bodyFat: 18.5});
    expect(back.toRow(), full().toRow());
    expect((back.linkId, back.requestId, back.submittedAt, back.weightKg, back.note),
        ('coach_alice', 'req-1', sent, 81.4, 'slept badly'));
    expect(back.photoIds, ['p1', 'p2']);
    expect(back.measurementIds, ['m1']);
  });

  test('a bare check-in has no inbody, weight or note, and empty id lists', () {
    final c = Checkin(id: 'c', linkId: 'a_b', submittedAt: sent);
    final row = c.toRow();
    expect((row['inbody'], row['weight_kg'], row['note'], row['request_id']), (null, null, null, null));
    expect((row['photo_ids'], row['measurement_ids']), ('[]', '[]'));
    expect(Checkin.fromRow(row).inbody, isEmpty);
  });

  test('Checkin.fromFields reads a pulled document; without submittedAt or linkId → null', () {
    final doc = <String, Object?>{
      ...SyncCodec.rowToFields(spec, full().toRow()),
      'updatedAt': 1,
      'deviceId': 'phone',
      'deleted': false,
      'serverUpdatedAt': 5,
    };
    final c = Checkin.fromFields('c1', doc)!;
    expect((c.id, c.linkId, c.submittedAt), ('c1', 'coach_alice', sent));
    expect(c.inbody, {MeasurementKind.bodyFat: 18.5});
    expect(c.photoIds, ['p1', 'p2']);
    expect(Checkin.fromFields('c1', {...doc}..remove('submittedAt')), isNull);
    expect(Checkin.fromFields('c1', {...doc, 'submittedAt': null}), isNull);
    expect(Checkin.fromFields('c1', {...doc}..remove('linkId')), isNull);
    // A newer app's kind and a malformed list are dropped, not fatal.
    final odd = Checkin.fromFields('c1', {
      ...doc,
      'inbody': {'bodyFat': 18.5, 'hydration': 3, 'bmi': 'x'},
      'photoIds': 'not a list',
    })!;
    expect(odd.inbody, {MeasurementKind.bodyFat: 18.5});
    expect(odd.photoIds, isEmpty);
  });

  test('isValid: at most 20 photo ids of at most 128 characters (Ruling R5)', () {
    Checkin with_(List<String> photos, {String id = 'c'}) =>
        Checkin(id: id, linkId: 'a_b', submittedAt: sent, photoIds: photos);
    expect(with_([for (var i = 0; i < 20; i++) 'p$i']).isValid, isTrue);
    expect(with_([for (var i = 0; i < 21; i++) 'p$i']).isValid, isFalse);
    expect(with_(['x' * 128]).isValid, isTrue);
    expect(with_(['x' * 129]).isValid, isFalse);
    expect(with_(['']).isValid, isFalse);
    expect(with_(const [], id: 'x' * 129).isValid, isFalse);
  });
}
