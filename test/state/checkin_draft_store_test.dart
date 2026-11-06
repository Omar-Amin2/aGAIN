// The check-in being filled in (coach-4 T9): kept per account in the phone's
// preferences, read back as it was, dropped when unreadable.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/state/checkin_draft_store.dart';

void main() {
  late SharedPreferences prefs;
  late CheckinDraftStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    store = CheckinDraftStore(prefs);
  });

  test('a saved draft reads back whole, under coach.checkin.draft.<uid>', () async {
    final d = CheckinDraft.start('req-1').copyWith(
      photoIds: {PhotoPose.front: 'p1', PhotoPose.back: 'p3'},
      scanId: () => 'scan-1',
      weightKg: () => 80.5,
      note: () => 'Slept badly',
    );
    await store.save('mona', d);

    expect(prefs.getString('coach.checkin.draft.mona'), isNotNull);
    final back = store.of('mona')!;
    expect(back.requestId, 'req-1');
    expect(back.checkinId, d.checkinId);
    expect(back.photoIds, {PhotoPose.front: 'p1', PhotoPose.back: 'p3'});
    expect(back.scanId, 'scan-1');
    expect(back.weightKg, 80.5);
    expect(back.note, 'Slept badly');
  });

  test("each account has its own; clear takes only that one's", () async {
    await store.save('mona', CheckinDraft.start('req-1'));
    await store.save('sara', CheckinDraft.start('req-2'));
    await store.clear('mona');
    expect(store.of('mona'), isNull);
    expect(store.of('sara')!.requestId, 'req-2');
  });

  test('a new draft has its own checkinId', () {
    final a = CheckinDraft.start('req-1'), b = CheckinDraft.start('req-1');
    expect(a.checkinId, isNot(b.checkinId));
    expect(a.checkinId.length, lessThanOrEqualTo(Checkin.maxIdLength));
  });

  test("one that can't be read is none", () async {
    await prefs.setString(CheckinDraftStore.keyFor('mona'), '{"requestId": 3}');
    expect(store.of('mona'), isNull);
    await prefs.setString(CheckinDraftStore.keyFor('mona'), 'not json');
    expect(store.of('mona'), isNull);
  });

  test('a pose this build does not know is left out', () async {
    await prefs.setString(CheckinDraftStore.keyFor('mona'),
        '{"requestId":"r","checkinId":"c","photos":{"front":"p1","top":"p9"}}');
    expect(store.of('mona')!.photoIds, {PhotoPose.front: 'p1'});
  });
}
