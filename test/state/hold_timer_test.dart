import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/state/hold_timer.dart';

/// logging.md §14.2 and §14.7: the hold timer counts on the wall clock,
/// pauses with the workout, fires its target once and logs what was held.
void main() {
  test('counts held seconds, fires the target once, and keeps going past it', () {
    fakeAsync((async) {
      withClock(async.getClock(DateTime(2026, 10, 12, 9)), () {
        final reached = <String>[];
        final holds = HoldTimer<String, int>(onTargetReached: (run) => reached.add(run.card));
        var ticks = 0;
        holds.addListener(() => ticks++);
        final run = holds.start('plank', 1, 45);
        expect(holds.isRunning('plank', 1), isTrue);
        expect(holds.isRunning('plank', 2), isFalse);
        async.elapse(const Duration(seconds: 23));
        expect(run.elapsedSeconds(clock.now()), 23);
        expect(ticks, greaterThanOrEqualTo(23), reason: 'a tick a second, for the card and the dock');
        expect(reached, isEmpty);
        async.elapse(const Duration(seconds: 22));
        expect(reached, ['plank'], reason: 'at 0:45');
        async.elapse(const Duration(seconds: 10));
        expect(reached, ['plank'], reason: 'once');
        expect(holds.stop('plank'), 55, reason: 'the time held, past the target');
        expect(holds.isEmpty, isTrue);
        holds.dispose();
      });
    });
  });

  test("pauses with the workout: the paused time isn't held", () {
    fakeAsync((async) {
      withClock(async.getClock(DateTime(2026, 10, 12, 9)), () {
        final holds = HoldTimer<String, int>();
        holds.start('plank', 1, 60);
        async.elapse(const Duration(seconds: 10));
        holds.pause(clock.now());
        async.elapse(const Duration(minutes: 3));
        expect(holds.runOf('plank')!.elapsedSeconds(clock.now()), 10, reason: 'stands still');
        holds.resume(clock.now());
        async.elapse(const Duration(seconds: 5));
        expect(holds.stop('plank'), 15);
        holds.dispose();
      });
    });
  });

  test('a hold started paused counts from the resume; Done at once still logs a second', () {
    fakeAsync((async) {
      withClock(async.getClock(DateTime(2026, 10, 12, 9)), () {
        final holds = HoldTimer<String, int>();
        holds.start('plank', 1, 30, paused: true);
        async.elapse(const Duration(seconds: 20));
        expect(holds.runOf('plank')!.elapsedSeconds(clock.now()), 0);
        expect(holds.stop('plank'), 1, reason: 'a set needs a time above 0');
        holds.dispose();
      });
    });
  });

  test('one hold per card: another card runs alongside, cancel and cancelAll drop them', () {
    fakeAsync((async) {
      withClock(async.getClock(DateTime(2026, 10, 12, 9)), () {
        final holds = HoldTimer<String, int>();
        holds.start('plank', 1, 30);
        holds.start('wall sit', 2, 45);
        holds.start('plank', 2, 30);
        expect(holds.runOf('plank')!.row, 2, reason: 'replaced on its card');
        expect(holds.isRunning('wall sit'), isTrue, reason: 'its own card keeps it (§14.6)');
        holds.cancel('plank');
        expect(holds.stop('plank'), isNull);
        holds.cancelAll();
        expect(holds.isEmpty, isTrue);
        holds.dispose();
      });
    });
  });
}
