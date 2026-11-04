// The client's pending programs, live (coach-2 T5): they follow the signed-in
// uid while CoachGate is on, and say "nothing" before a listener loses its account.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/models/coach_program.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/services/cloud/coach_access.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/coach_programs.dart';
import 'package:workout_tracker/state/coach_gate.dart';
import 'package:workout_tracker/state/coach_streams.dart';

import '../support/harness.dart';
import '../support/sync_phone.dart' show drive;

const _bench = Exercise(id: 'seed-bench-press', name: 'Barbell Bench Press', muscleGroup: 'Chest', equipmentType: 'Barbell');

CoachProgramPayload _payload() => CoachProgramPayload.fromRoutines(
  name: 'Strength',
  daysPerWeek: 3,
  library: {_bench.id: _bench},
  days: [
    (
      Routine(id: 'r1', name: 'Push A', createdAt: DateTime(2026)),
      [
        const RoutineExercise(
          id: 'i1',
          routineId: 'r1',
          exerciseId: 'seed-bench-press',
          targetSets: 3,
          targetReps: 8,
          targetWeight: 60,
          orderInRoutine: 0,
        ),
      ],
    ),
  ],
);

PendingProgram _send(
  String id, {
  required DateTime at,
  String linkId = 'coach-1_me',
  PendingStatus status = PendingStatus.pending,
}) => PendingProgram(
  id: id,
  linkId: linkId,
  coachUid: 'coach-1',
  coachName: 'Karim',
  program: _payload(),
  status: status,
  update: false,
  sentAt: at,
);

class _Rig {
  _Rig(this.app, this.source, this.gate, this.programs, this.links);
  final AppHarness app;
  final FakeCoachAccessSource source;
  final CoachGate gate;
  final FakeCoachPrograms programs;

  /// Holds the one active link to coach-1 that the sends below belong to.
  final FakeCoachLinks links;
  String get me => app.account.user!.uid;
}

Future<_Rig> _rig(WidgetTester tester, {bool on = true}) async {
  final app = await pumpApp(tester);
  final source = FakeCoachAccessSource();
  final gate = CoachGate(account: app.account, source: source);
  addTearDown(gate.dispose);
  app.auth.addAccount(email: 'mona@example.com', password: 'secret123');
  app.auth.signInAs('mona@example.com');
  await tester.pumpAndSettle();
  final rig = _Rig(app, source, gate, FakeCoachPrograms(), FakeCoachLinks());
  rig.links.put(CoachLink(
    id: 'coach-1_${rig.me}',
    coachUid: 'coach-1',
    clientUid: rig.me,
    active: true,
    shareBody: false,
    createdAt: DateTime(2026, 10, 1),
  ));
  if (on) {
    source
      ..fleet = true
      ..allowed.add(rig.me);
    await gate.refresh();
    await tester.pumpAndSettle();
  }
  return rig;
}

extension on _Rig {
  /// A send of the active link.
  PendingProgram send(String id, {required DateTime at}) => _send(id, at: at, linkId: 'coach-1_$me');
}

List<String> _ids(List<PendingProgram> l) => [for (final p in l) p.id];

void main() {
  testWidgets('pending sends of the signed-in client, newest first', (tester) async {
    final r = await _rig(tester);
    r.programs
      ..put(r.me, r.send('old', at: DateTime(2026, 11, 1)))
      ..put(r.me, r.send('new', at: DateTime(2026, 11, 3)))
      ..put('someone-else', r.send('theirs', at: DateTime(2026, 11, 4)));
    final seen = <List<PendingProgram>>[];
    final sub = pendingProgramsStream(account: r.app.account, gate: r.gate, programs: r.programs, links: r.links).listen(seen.add);
    addTearDown(sub.cancel);
    await tester.pumpAndSettle();
    expect(_ids(seen.last), ['new', 'old']);
  });

  testWidgets('an accepted or replaced send leaves the list live', (tester) async {
    final r = await _rig(tester);
    r.programs
      ..put(r.me, r.send('a', at: DateTime(2026, 11, 1)))
      ..put(r.me, r.send('b', at: DateTime(2026, 11, 2)));
    final seen = <List<PendingProgram>>[];
    final sub = pendingProgramsStream(account: r.app.account, gate: r.gate, programs: r.programs, links: r.links).listen(seen.add);
    addTearDown(sub.cancel);
    await tester.pumpAndSettle();
    expect(_ids(seen.last), ['b', 'a']);
    r.programs.put(r.me, r.programs['b']!.copyWith(status: PendingStatus.accepted));
    await tester.pumpAndSettle();
    expect(_ids(seen.last), ['a']);
    r.programs.put(r.me, r.programs['a']!.copyWith(status: PendingStatus.replaced));
    await tester.pumpAndSettle();
    expect(seen.last, isEmpty);
  });

  testWidgets('gate off -> []', (tester) async {
    final r = await _rig(tester, on: false);
    r.programs.put(r.me, r.send('a', at: DateTime(2026, 11, 1)));
    final seen = <List<PendingProgram>>[];
    final sub = pendingProgramsStream(account: r.app.account, gate: r.gate, programs: r.programs, links: r.links).listen(seen.add);
    addTearDown(sub.cancel);
    await tester.pumpAndSettle();
    expect(seen.last, isEmpty);
    expect(r.programs.listeners, 0);
  });

  testWidgets('sign-out -> [] before the fake listener is cancelled', (tester) async {
    final r = await _rig(tester);
    r.programs.put(r.me, r.send('a', at: DateTime(2026, 11, 1)));
    int? listenersAtEmpty;
    final seen = <List<PendingProgram>>[];
    final sub = pendingProgramsStream(account: r.app.account, gate: r.gate, programs: r.programs, links: r.links).listen((l) {
      seen.add(l);
      if (l.isEmpty) listenersAtEmpty = r.programs.listeners;
    });
    addTearDown(sub.cancel);
    await tester.pumpAndSettle();
    expect(_ids(seen.last), ['a']);
    expect(r.programs.listeners, 1);
    await drive(tester, r.app.account.signOut());
    expect(seen.last, isEmpty);
    expect(listenersAtEmpty, 1, reason: 'the empty list came first');
    await tester.pumpAndSettle();
    expect(r.programs.listeners, 0);
  });

  testWidgets('a stream error recovers on the next event', (tester) async {
    final r = await _rig(tester);
    r.programs.put(r.me, r.send('a', at: DateTime(2026, 11, 1)));
    final seen = <List<PendingProgram>>[];
    final sub = pendingProgramsStream(account: r.app.account, gate: r.gate, programs: r.programs, links: r.links).listen(seen.add);
    addTearDown(sub.cancel);
    await tester.pumpAndSettle();
    r.programs.failWatchers(StateError('permission-denied'));
    await tester.pumpAndSettle();
    expect(_ids(seen.last), ['a'], reason: 'the last list stays');
    r.programs.put(r.me, r.send('b', at: DateTime(2026, 11, 2)));
    await tester.pumpAndSettle();
    expect(_ids(seen.last), ['b', 'a']);
    // The retry timer the error started is still pending until the stream ends.
    unawaited(sub.cancel());
  });

  testWidgets('a terminal error resubscribes after the backoff', (tester) async {
    final r = await _rig(tester);
    r.programs.put(r.me, r.send('a', at: DateTime(2026, 11, 1)));
    final seen = <List<PendingProgram>>[];
    final sub = pendingProgramsStream(account: r.app.account, gate: r.gate, programs: r.programs, links: r.links).listen(seen.add);
    addTearDown(sub.cancel);
    await tester.pumpAndSettle();
    r.programs.failWatchers(StateError('x'), terminal: true);
    await tester.pump();
    expect(r.programs.listeners, 0);
    await tester.pump(const Duration(seconds: 3));
    expect(r.programs.listeners, 1);
    expect(_ids(seen.last), ['a']);
  });

  group('with the links (Ruling P8)', () {
    testWidgets('keeps only sends of the active link made since it began', (tester) async {
      final r = await _rig(tester);
      final links = FakeCoachLinks();
      r.programs
        ..put(r.me, _send('current', at: DateTime(2026, 11, 3)))
        ..put(r.me, _send('before-relink', at: DateTime(2026, 10, 1)))
        ..put(r.me, _send('other-coach', at: DateTime(2026, 11, 3), linkId: 'coach-9_me'));
      final seen = <List<PendingProgram>>[];
      final sub = pendingProgramsStream(
        account: r.app.account,
        gate: r.gate,
        programs: r.programs,
        links: links,
      ).listen(seen.add);
      addTearDown(sub.cancel);
      await tester.pumpAndSettle();
      expect(seen.last, isEmpty, reason: 'no active link, no cards');
      links.put(CoachLink(
        id: 'coach-1_me',
        coachUid: 'coach-1',
        clientUid: r.me,
        active: true,
        shareBody: false,
        createdAt: DateTime(2026, 11, 1),
      ));
      await tester.pumpAndSettle();
      expect(_ids(seen.last), ['current']);
      links.put(links['coach-1_me']!.copyWith(active: false, endedAt: DateTime(2026, 11, 4)));
      await tester.pumpAndSettle();
      expect(seen.last, isEmpty);
    });
  });
}
