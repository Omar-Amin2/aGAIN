import 'dart:math' as math;

import 'package:clock/clock.dart';

/// How long to wait before listening again after a stream ended or failed:
/// FlutterFire's `snapshots()` delivers its error and then closes, so without
/// this a failed listener stays dead until something else restarts it. Doubles
/// from 2 s to 5 min, and starts over after a listen that lived [healthyFor].
class Backoff {
  static const first = Duration(seconds: 2);
  static const cap = Duration(minutes: 5);

  /// A subscription that lived this long was healthy: the next failure starts
  /// the backoff over. (A first event alone proves nothing: a second watch
  /// behind it may be what keeps failing.)
  static const healthyFor = Duration(minutes: 1);

  var _delay = first;

  /// The wait before the next listen, for one that began at [since].
  Duration next(DateTime? since) {
    if (since != null && clock.now().difference(since) >= healthyFor) _delay = first;
    final wait = _delay;
    _delay = Duration(milliseconds: math.min(_delay.inMilliseconds * 2, cap.inMilliseconds));
    return wait;
  }

  void reset() => _delay = first;
}
