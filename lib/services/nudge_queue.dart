import 'package:shared_preferences/shared_preferences.dart';

import 'upsell_policy.dart';

/// Where a nudge card could appear.
enum NudgeScreen { home, routines, history, trends, settings, workoutSummary, activeSession }

/// A card the app shows without being asked: a tip or a prompt. [critical]
/// ones (without them the app can't do what the lifter asked for) are
/// exempt from the caps.
enum Nudge {
  /// "Hear when rest is over, even with your phone locked": P4's
  /// `RestPermissionCard`, at the top of the first workout.
  restPermission(critical: true),

  /// "Rest alerts were late on this phone" (P4), after a workout.
  lateRestAlerts,

  /// The level-up suggestion (P5), on the summary only.
  levelUp,

  /// The store rating prompt, on the summary only.
  rating,

  /// "Back up your workouts" (P6), on Home.
  backup;

  const Nudge({this.critical = false});

  final bool critical;
}

/// The no-nagging caps for every nudge (roadmap P3 item 10), in one pure
/// place so they can be tested:
///
/// - **Nothing in the active workout** but critical nudges.
/// - **At most one non-critical card per screen** ([pick]).
/// - **At most one non-critical nudge per app-day** (a calendar day on the
///   phone): once one has shown, no other may that day. The one already
///   shown may stay on its screen, so a rebuild or a return to it doesn't
///   make it vanish.
/// - **Critical nudges** (the rest-alert permission card) are exempt.
///
/// So the summary shows at most one of the level-up card and the rating
/// prompt. Pro's unsolicited tile ([UpsellPolicy]) shares the day's one:
/// after it no nudge shows that day, and after a nudge it waits a day.
class NudgeQueue {
  NudgeQueue(this._prefs, {DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  static const kLastShownDay = 'nudge.lastShownDay';

  /// `<nudge>@<screen>` of the nudge shown on [kLastShownDay].
  static const kLastShown = 'nudge.lastShown';

  final SharedPreferences _prefs;
  final DateTime Function() _now;

  /// Of [candidates] (in priority order), the ones [screen] may show now,
  /// in order: every critical one, then at most one other, the first the
  /// caps allow.
  List<Nudge> pick(NudgeScreen screen, Iterable<Nudge> candidates) {
    final out = <Nudge>[
      for (final n in candidates)
        if (n.critical) n,
    ];
    for (final n in candidates) {
      if (!n.critical && mayShow(screen, n)) {
        out.add(n);
        break;
      }
    }
    return out;
  }

  /// Whether [nudge] alone may show on [screen] now ([pick] also keeps a
  /// screen to one).
  bool mayShow(NudgeScreen screen, Nudge nudge) {
    if (nudge.critical) return true;
    if (screen == NudgeScreen.activeSession) return false;
    final today = dayKey(_now());
    if (_prefs.getString(UpsellPolicy.kLastShownDay) == today) return false;
    if (_prefs.getString(kLastShownDay) != today) return true;
    return _prefs.getString(kLastShown) == _key(nudge, screen);
  }

  /// Records that [nudge] showed on [screen]: today's one non-critical
  /// nudge. Critical nudges aren't counted.
  Future<void> recordShown(NudgeScreen screen, Nudge nudge) async {
    if (nudge.critical) return;
    await _prefs.setString(kLastShownDay, dayKey(_now()));
    await _prefs.setString(kLastShown, _key(nudge, screen));
  }

  /// Whether one of the app's nudges has shown on [now]'s day; Pro's tile
  /// then waits for tomorrow ([UpsellPolicy.mayShowUnsolicited]).
  static bool shownToday(SharedPreferences prefs, DateTime now) =>
      prefs.getString(kLastShownDay) == dayKey(now);

  static String _key(Nudge nudge, NudgeScreen screen) => '${nudge.name}@${screen.name}';

  /// "2026-10-06": the app-day [t] falls on.
  static String dayKey(DateTime t) =>
      '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
}
