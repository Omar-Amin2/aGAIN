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

  /// "Rest alerts were blocked on this phone": a rest ran out while away
  /// with notifications blocked, so its alert never came; after a workout.
  blockedRestAlerts,

  /// The level-up suggestion (P5), on the summary only.
  levelUp,

  /// "Pick your level" (P5), on Home, for an install from before levels
  /// that was put on Intermediate without being asked
  /// (`TrainingProfile.legacyIntroPending`). Until it is answered.
  levelPick,

  /// The store rating prompt, on the summary only.
  rating,

  /// "Back up your workouts" (P6), on Home.
  backup,

  /// "Nutrition targets", on Home after the first workout, for a lifter
  /// onboarding didn't offer them to: its Start paths go straight to the
  /// workout (roadmap §4.5), so only "I'll start at the gym" asks there.
  nutrition;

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

  /// Nudges asked for by something that noticed a reason for one at a time
  /// no card may show (mid-workout), waiting for a screen that may: the
  /// late-alert card, after the workout.
  static const kRequested = 'nudge.requested';

  /// `<nudge>@<screen>` of the nudge shown on [kLastShownDay].
  static const kLastShown = 'nudge.lastShown';

  /// Whether the workout-in-progress bar has shown its first-time line,
  /// "Your workout keeps going. Tap to return." (UX round 2): once per
  /// phone, the first time a workout is minimised. Not a card, so outside
  /// the caps: it says what the minimise just did.
  static const kWorkoutBarHint = 'nudge.workoutBarHint';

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

  /// Asks for [nudge] to be offered later, on a screen where it may show
  /// ([pick] still applies the caps). Asking again changes nothing.
  Future<void> request(Nudge nudge) async {
    final asked = _prefs.getStringList(kRequested) ?? const [];
    if (asked.contains(nudge.name)) return;
    await _prefs.setStringList(kRequested, [...asked, nudge.name]);
  }

  /// Whether [nudge] has been asked for and not yet [resolve]d.
  bool isRequested(Nudge nudge) => (_prefs.getStringList(kRequested) ?? const []).contains(nudge.name);

  /// [nudge] was shown (or no longer applies): nothing waits for it now.
  Future<void> resolve(Nudge nudge) async {
    final asked = _prefs.getStringList(kRequested) ?? const [];
    if (!asked.contains(nudge.name)) return;
    await _prefs.setStringList(kRequested, [for (final n in asked) if (n != nudge.name) n]);
  }

  /// Whether the workout bar's first-time line has shown ([kWorkoutBarHint]).
  bool get workoutBarHintShown => _prefs.getBool(kWorkoutBarHint) ?? false;
  Future<void> markWorkoutBarHintShown() => _prefs.setBool(kWorkoutBarHint, true);

  /// Whether one of the app's nudges has shown on [now]'s day; Pro's tile
  /// then waits for tomorrow ([UpsellPolicy.mayShowUnsolicited]).
  static bool shownToday(SharedPreferences prefs, DateTime now) =>
      prefs.getString(kLastShownDay) == dayKey(now);

  static String _key(Nudge nudge, NudgeScreen screen) => '${nudge.name}@${screen.name}';

  /// "2026-10-06": the app-day [t] falls on.
  static String dayKey(DateTime t) =>
      '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
}
