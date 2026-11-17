// The check-in requests (coach-4 T7): what the client's phone and the coach read.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/services/cloud/checkin_requests.dart';

PendingCheckin _req(String id, {String linkId = 'coach-1_u1', DateTime? at, String status = 'open'}) => PendingCheckin(
  id: id,
  linkId: linkId,
  coachName: 'Karim',
  parts: {CheckinPart.photos},
  createdAt: at ?? DateTime(2026, 11, 3),
  dueAt: at ?? DateTime(2026, 11, 3),
  status: status,
);

void main() {
  test("the coach sees only his link's", () async {
    final fake = FakeCheckinRequests()
      ..put('u1', _req('mine', at: DateTime(2026, 11, 1)))
      ..put('u1', _req('mine-2', at: DateTime(2026, 11, 2)))
      ..put('u1', _req('other', linkId: 'coach-9_u1'))
      ..put('u2', _req('elsewhere', linkId: 'coach-1_u2'));
    final seen = await fake.ofLink('u1', 'coach-1_u1').first;
    expect([for (final r in seen) r.id], ['mine-2', 'mine']);
    expect([for (final r in await fake.ofLink('u1', 'coach-1_u1', limit: 1).first) r.id], ['mine-2']);
  });

  test('the client reads only open requests of his own account, live', () async {
    final fake = FakeCheckinRequests()
      ..put('u1', _req('a'))
      ..put('u2', _req('b', linkId: 'coach-1_u2'));
    final seen = <List<String>>[];
    final sub = fake.openFor('u1').listen((l) => seen.add([for (final r in l) r.id]));
    await Future<void>.delayed(Duration.zero);
    fake.answer('a', 'ck1');
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(seen, [['a'], <String>[]]);
    expect(fake['a']!.status, 'answered');
    expect(fake['a']!.checkinId, 'ck1');
    expect(fake.listeners, 0);
  });

  test('parseRequests skips what is not a request and reads Timestamps as given', () {
    final out = FirestoreCheckinRequests.parseRequests([
      ('x', const {}),
      (
        'r1',
        {
          'linkId': 'c_u',
          'coachName': 'Karim',
          'parts': ['weight', 'bogus', 'note'],
          'createdAt': DateTime(2026, 11, 2),
          'dueAt': 1793577600000,
          'repeat': true,
          'status': 'open',
        },
      ),
      ('r2', {'linkId': 'c_u', 'createdAt': DateTime(2026, 11, 4)}),
    ]);
    expect([for (final r in out) r.id], ['r2', 'r1'], reason: 'newest first');
    expect(out.last.parts, {CheckinPart.weight, CheckinPart.note});
    expect(out.last.createdAt, DateTime(2026, 11, 2));
    expect(out.last.dueAt, DateTime.fromMillisecondsSinceEpoch(1793577600000));
    expect(out.last.repeat, isTrue);
  });

  test('CoachLink parses checkinRepeat with its next due time', () {
    final l = CoachLink.fromJson('c_u', {
      'coachUid': 'c',
      'clientUid': 'u',
      'status': 'active',
      'checkinRepeat': {'parts': ['photos', 'weight'], 'weekday': 7, 'minute': 540, 'tz': 'Africa/Cairo'},
      'checkinNextAt': 1800000000000,
    });
    expect(l.checkinRepeat?.parts, {CheckinPart.photos, CheckinPart.weight});
    expect((l.checkinRepeat?.weekday, l.checkinRepeat?.minute, l.checkinRepeat?.tz), (7, 540, 'Africa/Cairo'));
    expect(l.checkinRepeat?.nextAt, DateTime.fromMillisecondsSinceEpoch(1800000000000));
    // Without a next due time, or with a weekday out of range, there is no repeat.
    expect(
      CoachLink.fromJson('c_u', {
        'coachUid': 'c',
        'clientUid': 'u',
        'checkinRepeat': {'parts': ['note'], 'weekday': 5, 'minute': 0, 'tz': 'UTC'},
      }).checkinRepeat,
      isNull,
    );
    expect(
      CoachLink.fromJson('c_u', {
        'coachUid': 'c',
        'clientUid': 'u',
        'checkinRepeat': {'parts': ['note'], 'weekday': 8, 'minute': 0, 'tz': 'UTC'},
        'checkinNextAt': 1,
      }).checkinRepeat,
      isNull,
    );
  });
}
