import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/cloud/sync_models.dart';

void main() {
  const now = 1790000000000;
  final ceiling = HybridClock.ceiling.inMilliseconds;

  group('HybridClock', () {
    test('ticks to the device time when the clock is behind it', () {
      expect(HybridClock.tick(now - 5000, now), now);
    });

    test('with the device clock behind the last value, the next value is one past it', () {
      expect(HybridClock.tick(now + 500, now), now + 501);
      expect(HybridClock.tick(now + 501, now), now + 502);
    });

    test('never runs more than the ceiling ahead of the device clock', () {
      expect(HybridClock.tick(now + 3 * ceiling, now), now + ceiling);
    });

    test('an edit always beats the version it replaces, even one from the future', () {
      final remote = now + ceiling + 1000; // a far-ahead device wrote this
      expect(HybridClock.stamp(now, now, previous: remote), remote + 1);
      expect(HybridClock.stamp(now - 10, now, previous: now - 100), now);
    });

    test('pulled values raise the clock, but never past the ceiling', () {
      expect(HybridClock.observe(now, now + 1000, now), now + 1000);
      expect(HybridClock.observe(now, now + 10 * ceiling, now), now + ceiling);
      expect(HybridClock.observe(now + 5, now - 1000, now), now + 5);
    });

    test('only a value the server would refuse counts as from the future', () {
      final window = HybridClock.serverWindow.inMilliseconds;
      // Past the local ceiling but inside the server window: another device's
      // accepted value plus one, which must not be lowered.
      expect(HybridClock.isFromTheFuture(now + ceiling + 1, now), isFalse);
      expect(HybridClock.isFromTheFuture(now + window, now), isFalse);
      expect(HybridClock.isFromTheFuture(now + window + 1, now), isTrue);
    });

    test('the ceiling leaves room under the server rule of one day', () {
      expect(HybridClock.ceiling, lessThan(HybridClock.serverWindow));
      expect(HybridClock.serverWindow, const Duration(days: 1), reason: 'notFromTheFuture() in firestore.rules');
    });
  });

  group('SyncLimits.backoff', () {
    test('doubles from 2 s and stops at 15 minutes', () {
      const limits = SyncLimits();
      expect(limits.backoff(1), const Duration(seconds: 2));
      expect(limits.backoff(2), const Duration(seconds: 4));
      expect(limits.backoff(5), const Duration(seconds: 32));
      expect(limits.backoff(10), const Duration(minutes: 15));
      expect(limits.backoff(1000), const Duration(minutes: 15));
    });
  });
}
