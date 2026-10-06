import 'package:shared_preferences/shared_preferences.dart';

import 'nudge_queue.dart';

/// Where in the app something might mention Pro.
enum UpsellPlace {
  // Never: training, history and first-run flows (roadmap §5.3).
  appStart,
  onboarding,
  workoutStart,
  activeSession,
  finishSummary,
  routineBuilder,
  history,

  // Allowed, within the caps below.
  home,
  routines,
  programs,
  trends,
  library,
  settings,
}

/// The no-nagging rules for Pro (roadmap §5.3 items 1 and 6, money.md
/// §1.4), in one pure place so they can be tested:
///
/// - **Never** in [neverPlaces]: app start, onboarding, workout start, the
///   active session, the finish summary, the routine builder and History.
///   Not even a Pro badge ([allowsProGate]).
/// - **The user's own tap** (a Pro badge, Settings › Pro) always opens Pro
///   anywhere else, from the first launch.
/// - **Unsolicited** upsells (the app brings Pro up without being asked)
///   wait until after the first [quietLaunches] launches, never show to
///   someone who has Pro or is mid-workout, and at most one shows per
///   day ([mayShowUnsolicited]). That day's one is shared with the app's
///   other nudges ([NudgeQueue]): none after another nudge today.
/// - **The only unsolicited upsell** is one dismissible Insights+ tile in
///   Trends, after [trendsTileMinWorkouts] finished workouts, hidden for
///   [trendsTileSnooze] once dismissed ([mayShowTrendsTile]).
class UpsellPolicy {
  UpsellPolicy(this._prefs, {DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  static const quietLaunches = 3;
  static const trendsTileMinWorkouts = 10;
  static const trendsTileSnooze = Duration(days: 90);

  static const neverPlaces = {
    UpsellPlace.appStart,
    UpsellPlace.onboarding,
    UpsellPlace.workoutStart,
    UpsellPlace.activeSession,
    UpsellPlace.finishSummary,
    UpsellPlace.routineBuilder,
    UpsellPlace.history,
  };

  static const kLaunches = 'upsell.launches';
  static const kTrendsTileDismissedAt = 'upsell.trendsTileDismissedAt';
  static const kLastShownDay = 'upsell.lastShownDay';
  static const kLastShownPlace = 'upsell.lastShownPlace';

  final SharedPreferences _prefs;
  final DateTime Function() _now;

  /// Whether a Pro badge or locked panel ([ProGate]) may appear at [place]
  /// at all.
  static bool allowsProGate(UpsellPlace place) => !neverPlaces.contains(place);

  /// Whether the user's own tap at [place] may open the Pro screen.
  static bool mayOpenProScreen(UpsellPlace from) => allowsProGate(from);

  // ---- launches --------------------------------------------------------------------

  int get launches => _prefs.getInt(kLaunches) ?? 0;

  /// Call once per app launch.
  Future<void> recordLaunch() => _prefs.setInt(kLaunches, launches + 1);

  bool get inQuietLaunches => launches <= quietLaunches;

  // ---- unsolicited -----------------------------------------------------------------

  /// Whether the app may bring Pro up at [place] without being asked.
  bool mayShowUnsolicited(UpsellPlace place, {required bool isPro, bool inWorkout = false}) {
    if (isPro || inWorkout || neverPlaces.contains(place) || inQuietLaunches) return false;
    // One nudge a day across the app: another one has had today's.
    if (NudgeQueue.shownToday(_prefs, _now())) return false;
    // One per day; the one already shown today may stay on screen.
    final today = _dayKey(_now());
    return _prefs.getString(kLastShownDay) != today ||
        _prefs.getString(kLastShownPlace) == place.name;
  }

  /// Records that an unsolicited upsell was shown at [place] today.
  Future<void> recordShown(UpsellPlace place) async {
    await _prefs.setString(kLastShownDay, _dayKey(_now()));
    await _prefs.setString(kLastShownPlace, place.name);
  }

  // ---- the Trends tile -------------------------------------------------------------

  bool mayShowTrendsTile({
    required int finishedWorkouts,
    required bool isPro,
    bool inWorkout = false,
  }) {
    if (finishedWorkouts < trendsTileMinWorkouts) return false;
    final dismissed = trendsTileDismissedAt;
    if (dismissed != null && _now().difference(dismissed) < trendsTileSnooze) return false;
    return mayShowUnsolicited(UpsellPlace.trends, isPro: isPro, inWorkout: inWorkout);
  }

  DateTime? get trendsTileDismissedAt {
    final ms = _prefs.getInt(kTrendsTileDismissedAt);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> dismissTrendsTile() =>
      _prefs.setInt(kTrendsTileDismissedAt, _now().millisecondsSinceEpoch);

  static String _dayKey(DateTime t) =>
      '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
}
