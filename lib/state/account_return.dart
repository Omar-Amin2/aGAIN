import 'package:flutter/foundation.dart';

/// A lifter coming back to an account from Welcome (owner, 21 Oct): what
/// the phone held before they signed in, so Welcome back counts only what
/// the account brought down (a Strong import on Welcome isn't the
/// account's), and whether they chose to go on without it while offline.
class AccountReturn extends ChangeNotifier {
  int? _routines;
  int? _workouts;
  bool _continuedWithout = false;

  /// Remembers the phone's [routines] and [workouts] as the sign-in starts.
  /// A second call (back, then the account again) keeps the first counts.
  void begin({required int routines, required int workouts}) {
    _routines ??= routines;
    _workouts ??= workouts;
  }

  /// Whether the phone now has more routines or workouts than before the
  /// sign-in: the account brought them.
  bool accountBrought({required int routines, required int workouts}) =>
      routines > (_routines ?? 0) || workouts > (_workouts ?? 0);

  /// The lifter went on to the questions without the account's download.
  bool get continuedWithout => _continuedWithout;

  void continueWithout() {
    _continuedWithout = true;
    notifyListeners();
  }

  /// Nothing is held: no sign-in under way, nothing gone on without.
  bool get isClear => _routines == null && _workouts == null && !_continuedWithout;

  /// Onboarding ended, one way or the other, or the phone was erased.
  void clear() {
    if (isClear) return;
    _routines = null;
    _workouts = null;
    _continuedWithout = false;
    notifyListeners();
  }
}
