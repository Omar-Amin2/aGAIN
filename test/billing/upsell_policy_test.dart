import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/services/upsell_policy.dart';

void main() {
  late SharedPreferences prefs;
  late DateTime now;
  late UpsellPolicy policy;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 10, 6, 9);
    policy = UpsellPolicy(prefs, clock: () => now);
  });

  Future<void> launches(int n) async {
    for (var i = 0; i < n; i++) {
      await policy.recordLaunch();
    }
  }

  test('never at app start, onboarding, workout start, in the session, on the summary, '
      'in the routine builder or in History', () async {
    await launches(50);
    const never = [
      UpsellPlace.appStart,
      UpsellPlace.onboarding,
      UpsellPlace.workoutStart,
      UpsellPlace.activeSession,
      UpsellPlace.finishSummary,
      UpsellPlace.routineBuilder,
      UpsellPlace.history,
    ];
    expect(UpsellPolicy.neverPlaces, never.toSet());
    for (final place in never) {
      expect(UpsellPolicy.allowsProGate(place), isFalse, reason: place.name);
      expect(UpsellPolicy.mayOpenProScreen(place), isFalse, reason: place.name);
      expect(policy.mayShowUnsolicited(place, isPro: false), isFalse, reason: place.name);
    }
  });

  test('a Pro badge and the user opening Pro work from the first launch', () async {
    await launches(1);
    for (final place in [
      UpsellPlace.home,
      UpsellPlace.routines,
      UpsellPlace.programs,
      UpsellPlace.trends,
      UpsellPlace.library,
      UpsellPlace.settings,
    ]) {
      expect(UpsellPolicy.allowsProGate(place), isTrue, reason: place.name);
      expect(UpsellPolicy.mayOpenProScreen(place), isTrue, reason: place.name);
    }
  });

  test('nothing unsolicited in the first 3 launches', () async {
    for (var launch = 1; launch <= 3; launch++) {
      await policy.recordLaunch();
      expect(policy.mayShowUnsolicited(UpsellPlace.trends, isPro: false), isFalse);
      expect(policy.mayShowTrendsTile(finishedWorkouts: 50, isPro: false), isFalse);
    }
    await policy.recordLaunch();
    expect(policy.launches, 4);
    expect(policy.mayShowUnsolicited(UpsellPlace.trends, isPro: false), isTrue);
  });

  test('never to someone with Pro, and never mid-workout', () async {
    await launches(10);
    expect(policy.mayShowUnsolicited(UpsellPlace.trends, isPro: true), isFalse);
    expect(policy.mayShowUnsolicited(UpsellPlace.home, isPro: false, inWorkout: true), isFalse);
    expect(policy.mayShowTrendsTile(finishedWorkouts: 50, isPro: true), isFalse);
  });

  test('the Trends tile needs 10 finished workouts', () async {
    await launches(10);
    expect(policy.mayShowTrendsTile(finishedWorkouts: 9, isPro: false), isFalse);
    expect(policy.mayShowTrendsTile(finishedWorkouts: 10, isPro: false), isTrue);
  });

  test('a dismissed tile stays hidden for 90 days', () async {
    await launches(10);
    await policy.dismissTrendsTile();
    now = now.add(const Duration(days: 89, hours: 23));
    expect(policy.mayShowTrendsTile(finishedWorkouts: 30, isPro: false), isFalse);
    now = now.add(const Duration(hours: 1));
    expect(policy.mayShowTrendsTile(finishedWorkouts: 30, isPro: false), isTrue);
  });

  test('at most one unsolicited upsell a day; the one shown may stay', () async {
    await launches(10);
    await policy.recordShown(UpsellPlace.trends);
    expect(policy.mayShowUnsolicited(UpsellPlace.trends, isPro: false), isTrue);
    expect(policy.mayShowUnsolicited(UpsellPlace.home, isPro: false), isFalse);
    expect(policy.mayShowUnsolicited(UpsellPlace.library, isPro: false), isFalse);
    now = DateTime(2026, 10, 7, 0, 1);
    expect(policy.mayShowUnsolicited(UpsellPlace.home, isPro: false), isTrue);
  });

  test('the counters live in prefs, so they survive a restart', () async {
    await launches(5);
    await policy.dismissTrendsTile();
    final again = UpsellPolicy(prefs, clock: () => now);
    expect(again.launches, 5);
    expect(again.trendsTileDismissedAt, now);
  });
}
