import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/services/nudge_queue.dart';
import 'package:workout_tracker/services/upsell_policy.dart';

/// The no-nagging caps (roadmap P3 item 10): nothing in the workout but
/// critical cards, one card per screen, one nudge per app-day, the
/// permission card exempt.
void main() {
  late SharedPreferences prefs;
  late DateTime now;
  late NudgeQueue queue;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 10, 6, 9);
    queue = NudgeQueue(prefs, clock: () => now);
  });

  test('nothing in the active workout but the critical permission card', () {
    expect(queue.pick(NudgeScreen.activeSession, Nudge.values), [Nudge.restPermission]);
    for (final n in Nudge.values.where((n) => !n.critical)) {
      expect(queue.mayShow(NudgeScreen.activeSession, n), isFalse, reason: n.name);
    }
  });

  test('at most one non-critical card per screen, the first allowed in priority order', () {
    expect(queue.pick(NudgeScreen.workoutSummary, [Nudge.levelUp, Nudge.rating]), [Nudge.levelUp]);
    expect(queue.pick(NudgeScreen.workoutSummary, [Nudge.rating, Nudge.levelUp]), [Nudge.rating]);
    expect(
      queue.pick(NudgeScreen.home, [Nudge.backup, Nudge.restPermission, Nudge.lateRestAlerts]),
      [Nudge.restPermission, Nudge.backup],
      reason: 'critical ones come first and are not counted',
    );
  });

  test('one nudge per app-day; the one shown may stay on its screen; the next day is free', () async {
    await queue.recordShown(NudgeScreen.workoutSummary, Nudge.levelUp);
    expect(queue.mayShow(NudgeScreen.workoutSummary, Nudge.levelUp), isTrue, reason: 'it stays');
    expect(queue.mayShow(NudgeScreen.workoutSummary, Nudge.rating), isFalse,
        reason: 'one of level-up and rating on the summary');
    expect(queue.mayShow(NudgeScreen.home, Nudge.backup), isFalse);
    expect(queue.mayShow(NudgeScreen.home, Nudge.levelUp), isFalse, reason: 'not on another screen');
    expect(queue.pick(NudgeScreen.home, [Nudge.backup, Nudge.lateRestAlerts]), isEmpty);
    expect(queue.mayShow(NudgeScreen.activeSession, Nudge.restPermission), isTrue,
        reason: 'critical is exempt');

    now = DateTime(2026, 10, 6, 23, 59);
    expect(queue.mayShow(NudgeScreen.home, Nudge.backup), isFalse, reason: 'still the same day');
    now = DateTime(2026, 10, 7, 0, 1);
    expect(queue.mayShow(NudgeScreen.home, Nudge.backup), isTrue);
    expect(queue.pick(NudgeScreen.workoutSummary, [Nudge.rating, Nudge.levelUp]), [Nudge.rating]);
  });

  test('critical nudges never use up the day', () async {
    await queue.recordShown(NudgeScreen.activeSession, Nudge.restPermission);
    expect(NudgeQueue.shownToday(prefs, now), isFalse);
    expect(queue.mayShow(NudgeScreen.home, Nudge.backup), isTrue);
  });

  test("an unsolicited Pro upsell shares the day's one with the app's nudges", () async {
    final upsell = UpsellPolicy(prefs, clock: () => now);
    for (var i = 0; i <= UpsellPolicy.quietLaunches; i++) {
      await upsell.recordLaunch();
    }
    expect(upsell.mayShowUnsolicited(UpsellPlace.trends, isPro: false), isTrue);

    // A nudge first: the upsell waits for tomorrow.
    await queue.recordShown(NudgeScreen.home, Nudge.backup);
    expect(upsell.mayShowUnsolicited(UpsellPlace.trends, isPro: false), isFalse);
    now = now.add(const Duration(days: 1));
    expect(upsell.mayShowUnsolicited(UpsellPlace.trends, isPro: false), isTrue);

    // The upsell first: no nudge that day.
    await upsell.recordShown(UpsellPlace.trends);
    expect(queue.mayShow(NudgeScreen.workoutSummary, Nudge.rating), isFalse);
    expect(upsell.mayShowUnsolicited(UpsellPlace.trends, isPro: false), isTrue,
        reason: 'the one already shown may stay');
    expect(queue.pick(NudgeScreen.activeSession, [Nudge.restPermission]), [Nudge.restPermission]);
  });

  test('a nudge asked for mid-workout waits, once, for a screen that may show it', () async {
    expect(queue.isRequested(Nudge.lateRestAlerts), isFalse);
    await queue.request(Nudge.lateRestAlerts);
    await queue.request(Nudge.lateRestAlerts);
    expect(prefs.getStringList(NudgeQueue.kRequested), ['lateRestAlerts'], reason: 'asking again changes nothing');
    expect(queue.isRequested(Nudge.lateRestAlerts), isTrue);
    expect(queue.pick(NudgeScreen.activeSession, [Nudge.lateRestAlerts]), isEmpty, reason: 'never mid-set');
    expect(queue.pick(NudgeScreen.workoutSummary, [Nudge.lateRestAlerts]), [Nudge.lateRestAlerts]);

    await queue.resolve(Nudge.lateRestAlerts);
    expect(queue.isRequested(Nudge.lateRestAlerts), isFalse);
  });
}
