import 'package:shared_preferences/shared_preferences.dart';

import 'upsell_policy.dart';

/// How the lifter got to the Pro screen: one of the moments the app offers
/// Pro ([ProOffers]), or their own tap. Passed to the store as the
/// RevenueCat placement and the `pro_source` attribute ([id]), so trial
/// starts can be counted per moment (decisions.md, "Pro offers").
enum ProEntry {
  /// Once per install, on Home right after onboarding.
  onboarding('onboarding'),

  /// An exercise's chart at the free 4 months, its history longer.
  chartEdge('chart_edge'),

  /// A Pro program (a periodized block) tapped in the picker.
  block('block'),

  /// A plateau Insights+ found in the lifter's log, on Trends.
  plateau('plateau'),

  /// Once, on Home after the 3rd workout.
  milestone('milestone'),

  /// A Pro badge or locked panel.
  badge('badge'),

  /// Settings › Pro.
  settings('settings');

  const ProEntry(this.id);

  /// The RevenueCat placement id and `pro_source` value.
  final String id;

  /// The moments the app brings Pro up by itself ([ProOffers.mayOffer]);
  /// the rest are the lifter's own tap.
  bool get isOffer => const {onboarding, chartEdge, plateau, milestone}.contains(this);
}

/// The caps on the moments the app offers Pro by itself (owner, 18 Oct:
/// "do all you suggest"), on top of [UpsellPolicy]'s rules, in one pure
/// place so they can be tested:
///
/// - Never with Pro, before sales open, mid-workout, or for a moment
///   switched off remotely ([remoteOff], the RevenueCat offering's
///   `pro_offers_off` metadata).
/// - **Onboarding** ([ProEntry.onboarding]): once per install, only in the
///   [onboardingWindow] after onboarding, and outside the other caps (the
///   first launch is in the quiet launches). The owner overrode roadmap
///   §5.3 item 6 for this one sheet.
/// - **The others**: [UpsellPolicy.mayShowUnsolicited] (no quiet launches,
///   one a day shared with every nudge), each at most once per its
///   [cooldowns] (once ever without one), and at most one of them per
///   [globalGap]. One already shown today stays on its screen.
class ProOffers {
  ProOffers(this._prefs, this._upsell, {DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  final SharedPreferences _prefs;
  final UpsellPolicy _upsell;
  final DateTime Function() _now;

  static const kShownPrefix = 'proOffer.shown.';

  /// When the lifter closed a moment's card (×), in ms.
  static const kDismissedPrefix = 'proOffer.dismissed.';

  /// `<entry id>@<ms>` of the last capped offer (not onboarding's).
  static const kLast = 'proOffer.last';

  /// The moments switched off remotely, as last heard.
  static const kOff = 'proOffer.off';

  static const globalGap = Duration(days: 7);
  static const onboardingWindow = Duration(days: 7);

  /// How long before a moment may come back. Missing: once ever.
  static const cooldowns = {ProEntry.chartEdge: Duration(days: 14), ProEntry.plateau: Duration(days: 30)};

  /// The 3rd workout ([ProEntry.milestone]; owner, 20 Oct: the sheet comes
  /// once the lifter is hooked, while a trial still means something. It was
  /// the 10th, as a card).
  static const milestoneWorkouts = 3;

  // ---- the remote switch ---------------------------------------------------------

  Set<String> get remoteOff => (_prefs.getStringList(kOff) ?? const []).toSet();

  /// The store's last word on which moments are off; `all` turns off every one.
  Future<void> setRemoteOff(Set<String> ids) => _prefs.setStringList(kOff, ids.toList()..sort());

  bool isOn(ProEntry e) => !remoteOff.contains(e.id) && !remoteOff.contains('all');

  // ---- the caps ------------------------------------------------------------------

  DateTime? shownAt(ProEntry e) {
    final ms = _prefs.getInt('$kShownPrefix${e.id}');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// Whether the app may offer Pro at [e] now, from [place]. [onboardedAt]
  /// (`TrainingProfile.planChosenAt`) matters only to [ProEntry.onboarding].
  bool mayOffer(
    ProEntry e, {
    required UpsellPlace place,
    required bool isPro,
    required bool salesOpen,
    bool inWorkout = false,
    DateTime? onboardedAt,
  }) {
    assert(e.isOffer, '${e.name} is the lifter\'s own tap, not an offer');
    if (!salesOpen || isPro || inWorkout || !isOn(e)) return false;
    if (UpsellPolicy.neverPlaces.contains(place)) return false;
    final now = _now();
    final shown = shownAt(e);
    if (e == ProEntry.onboarding) {
      return shown == null && onboardedAt != null && now.difference(onboardedAt) < onboardingWindow;
    }
    if (!_upsell.mayShowUnsolicited(place, isPro: isPro, inWorkout: inWorkout)) return false;
    // Closed since it last showed: gone until its cooldown is over.
    final dismissed = _prefs.getInt('$kDismissedPrefix${e.id}');
    final closed = shown != null && dismissed != null && dismissed >= shown.millisecondsSinceEpoch;
    // Shown today: it stays where it is.
    if (shown != null && _sameDay(shown, now) && !closed) return true;
    final cooldown = cooldowns[e];
    if (shown != null && (cooldown == null || now.difference(shown) < cooldown)) return false;
    final last = _last;
    if (last != null && now.difference(last.$2) < globalGap) return false;
    // Two sheets in one week is one too many: the milestone's waits out
    // the gap after onboarding's.
    final welcomed = shownAt(ProEntry.onboarding);
    if (e == ProEntry.milestone && welcomed != null && now.difference(welcomed) < globalGap) return false;
    return true;
  }

  /// Records that [e] showed at [place] now (once a day is enough).
  Future<void> recordShown(ProEntry e, UpsellPlace place) async {
    final now = _now();
    final shown = shownAt(e);
    if (shown != null && _sameDay(shown, now)) return;
    await _prefs.setInt('$kShownPrefix${e.id}', now.millisecondsSinceEpoch);
    if (e == ProEntry.onboarding) return;
    await _prefs.setString(kLast, '${e.id}@${now.millisecondsSinceEpoch}');
    await _upsell.recordShown(place);
  }

  /// The lifter closed [e]'s card: it goes, and comes back no sooner than
  /// its cooldown.
  Future<void> dismiss(ProEntry e) => _prefs.setInt('$kDismissedPrefix${e.id}', _now().millisecondsSinceEpoch);

  (String, DateTime)? get _last {
    final raw = _prefs.getString(kLast);
    final at = raw?.lastIndexOf('@') ?? -1;
    if (raw == null || at < 0) return null;
    final ms = int.tryParse(raw.substring(at + 1));
    return ms == null ? null : (raw.substring(0, at), DateTime.fromMillisecondsSinceEpoch(ms));
  }

  static bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
}
