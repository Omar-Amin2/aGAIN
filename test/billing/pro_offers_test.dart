// The moments the app offers Pro by itself (ProOffers; decisions.md, "Pro
// offers", 18 Oct): the once-only onboarding sheet, each moment's cooldown,
// the 7-day gap between any two, the remote switch, and the source the
// store is told.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/config/pricing.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/services/billing/entitlement_cache.dart';
import 'package:workout_tracker/services/billing/fake_billing.dart';
import 'package:workout_tracker/services/nudge_queue.dart';
import 'package:workout_tracker/services/pro_offers.dart';
import 'package:workout_tracker/services/upsell_policy.dart';
import 'package:workout_tracker/state/pro_controller.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/charts.dart';
import 'package:workout_tracker/widgets/pro_gate.dart';

class _Recorder extends NavigatorObserver {
  final pushed = <RouteSettings>[];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => pushed.add(route.settings);
}

void main() {
  late SharedPreferences prefs;
  late DateTime now;
  late UpsellPolicy upsell;
  late ProOffers offers;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 10, 18, 9);
    upsell = UpsellPolicy(prefs, clock: () => now);
    offers = ProOffers(prefs, upsell, clock: () => now);
  });

  Future<void> pastQuietLaunches() async {
    for (var i = 0; i <= UpsellPolicy.quietLaunches; i++) {
      await upsell.recordLaunch();
    }
  }

  bool may(ProEntry e, {UpsellPlace place = UpsellPlace.home, bool isPro = false, bool salesOpen = true,
          bool inWorkout = false, DateTime? onboardedAt}) =>
      offers.mayOffer(e,
          place: place, isPro: isPro, salesOpen: salesOpen, inWorkout: inWorkout, onboardedAt: onboardedAt);

  group('the onboarding offer', () {
    test('once per install, right after onboarding, in the quiet launches too', () async {
      await upsell.recordLaunch();
      expect(upsell.inQuietLaunches, isTrue);
      expect(may(ProEntry.onboarding), isFalse, reason: 'not onboarded');
      final onboarded = now;
      expect(may(ProEntry.onboarding, onboardedAt: onboarded), isTrue);
      await offers.recordShown(ProEntry.onboarding, UpsellPlace.home);
      expect(may(ProEntry.onboarding, onboardedAt: onboarded), isFalse, reason: 'once');
      now = now.add(const Duration(days: 40));
      expect(may(ProEntry.onboarding, onboardedAt: onboarded), isFalse, reason: 'ever');
    });

    test('never with Pro, before sales, mid-workout, or once the week after onboarding is over', () {
      final onboarded = now;
      expect(may(ProEntry.onboarding, onboardedAt: onboarded, isPro: true), isFalse);
      expect(may(ProEntry.onboarding, onboardedAt: onboarded, salesOpen: false), isFalse);
      expect(may(ProEntry.onboarding, onboardedAt: onboarded, inWorkout: true), isFalse);
      // An install from before the offers, onboarded long ago.
      expect(may(ProEntry.onboarding, onboardedAt: now.subtract(const Duration(days: 8))), isFalse);
    });

    test("doesn't count toward the other moments' caps", () async {
      await pastQuietLaunches();
      await offers.recordShown(ProEntry.onboarding, UpsellPlace.home);
      expect(may(ProEntry.chartEdge, place: UpsellPlace.library), isTrue);
      expect(NudgeQueue.shownToday(prefs, now), isFalse);
    });

    // Two sheets in one week is one too many (owner, 20 Oct).
    test('the milestone sheet waits a week after it', () async {
      await pastQuietLaunches();
      await offers.recordShown(ProEntry.onboarding, UpsellPlace.home);
      expect(may(ProEntry.milestone), isFalse);
      now = now.add(ProOffers.globalGap);
      expect(may(ProEntry.milestone), isTrue);
    });
  });

  group('the other moments', () {
    test('wait out the quiet launches and another nudge today', () async {
      expect(may(ProEntry.milestone), isFalse, reason: 'quiet launches');
      await pastQuietLaunches();
      expect(may(ProEntry.milestone), isTrue);
      await NudgeQueue(prefs, clock: () => now).recordShown(NudgeScreen.home, Nudge.backup);
      expect(may(ProEntry.milestone), isFalse, reason: "today's one nudge went");
    });

    test('never with Pro, before sales, mid-workout, at a never-place or switched off', () async {
      await pastQuietLaunches();
      expect(may(ProEntry.chartEdge, place: UpsellPlace.library, isPro: true), isFalse);
      expect(may(ProEntry.chartEdge, place: UpsellPlace.library, salesOpen: false), isFalse);
      expect(may(ProEntry.chartEdge, place: UpsellPlace.library, inWorkout: true), isFalse);
      expect(may(ProEntry.chartEdge, place: UpsellPlace.history), isFalse);
      await offers.setRemoteOff({'chart_edge'});
      expect(may(ProEntry.chartEdge, place: UpsellPlace.library), isFalse);
      expect(may(ProEntry.plateau, place: UpsellPlace.trends), isTrue);
      await offers.setRemoteOff({'all'});
      expect(may(ProEntry.plateau, place: UpsellPlace.trends), isFalse);
      expect(may(ProEntry.onboarding, onboardedAt: now), isFalse);
    });

    test('one shown today stays on its screen; tomorrow the cooldown holds it', () async {
      await pastQuietLaunches();
      await offers.recordShown(ProEntry.chartEdge, UpsellPlace.library);
      now = now.add(const Duration(hours: 3));
      expect(may(ProEntry.chartEdge, place: UpsellPlace.library), isTrue, reason: 'same day');
      expect(may(ProEntry.plateau, place: UpsellPlace.trends), isFalse, reason: 'one a day');
      now = now.add(const Duration(days: 1));
      expect(may(ProEntry.chartEdge, place: UpsellPlace.library), isFalse, reason: '14-day cooldown');
    });

    test('at most one moment per 7 days, each within its own cooldown', () async {
      await pastQuietLaunches();
      await offers.recordShown(ProEntry.chartEdge, UpsellPlace.library);
      now = now.add(const Duration(days: 6));
      expect(may(ProEntry.plateau, place: UpsellPlace.trends), isFalse, reason: 'the 7-day gap');
      now = now.add(const Duration(days: 1));
      expect(may(ProEntry.plateau, place: UpsellPlace.trends), isTrue);
      expect(may(ProEntry.chartEdge, place: UpsellPlace.library), isFalse, reason: '7 of 14 days');
      now = now.add(const Duration(days: 7));
      expect(may(ProEntry.chartEdge, place: UpsellPlace.library), isTrue);
    });

    test('the 3rd-workout sheet is once ever', () async {
      await pastQuietLaunches();
      await offers.recordShown(ProEntry.milestone, UpsellPlace.home);
      now = now.add(const Duration(days: 365));
      expect(may(ProEntry.milestone), isFalse);
    });

    test("a card's × closes it until its cooldown is over", () async {
      await pastQuietLaunches();
      await offers.recordShown(ProEntry.plateau, UpsellPlace.trends);
      await offers.dismiss(ProEntry.plateau);
      expect(may(ProEntry.plateau, place: UpsellPlace.trends), isFalse, reason: 'closed today');
      now = now.add(const Duration(days: 30));
      expect(may(ProEntry.plateau, place: UpsellPlace.trends), isTrue);
    });

    test('a capped offer takes the day from the nudges', () async {
      await pastQuietLaunches();
      await offers.recordShown(ProEntry.plateau, UpsellPlace.trends);
      expect(NudgeQueue(prefs, clock: () => now).mayShow(NudgeScreen.home, Nudge.backup), isFalse);
    });
  });

  group('the store', () {
    late FakeBilling billing;
    late ProController pro;

    setUp(() {
      billing = FakeBilling(countryCode: 'EG', clock: () => now);
      pro = ProController(
        billing: billing,
        cache: EntitlementCache(prefs),
        upsell: upsell,
        clock: () => now,
      );
      addTearDown(pro.dispose);
    });

    test('the remote switch is read at start, and kept when the store can\'t say', () async {
      billing.remoteOffersOff = {'plateau'};
      await pro.start();
      expect(pro.proOffers.remoteOff, {'plateau'});
      expect(pro.proOffers.isOn(ProEntry.plateau), isFalse);
      expect(pro.proOffers.isOn(ProEntry.milestone), isTrue);
      // The next launch, offline: the last answer stands.
      final offline = ProController(
        billing: FakeBilling(countryCode: 'EG', clock: () => now)..remoteOffersOff = null,
        cache: EntitlementCache(prefs),
        upsell: upsell,
        clock: () => now,
      );
      addTearDown(offline.dispose);
      await offline.start();
      expect(offline.proOffers.remoteOff, {'plateau'});
    });

    test('the plans come from the moment\'s placement, and a purchase is tagged with it', () async {
      await pro.start();
      await pro.loadOffers(from: ProEntry.chartEdge);
      expect(billing.placements.last, 'chart_edge');
      expect(await pro.buy(pro.offerFor(ProPlan.yearly)!), isTrue);
      expect(billing.sources, ['chart_edge']);
    });
  });

  group('the chart at the free 4 months', () {
    testWidgets('offers all of the lift\'s months, and opens Pro on its chart from chart_edge', (tester) async {
      await pastQuietLaunches();
      final pro = ProController(
        billing: FakeBilling(countryCode: 'EG', clock: () => now),
        cache: EntitlementCache(prefs),
        upsell: upsell,
        clock: () => now,
      );
      addTearDown(pro.dispose);
      final recorder = _Recorder();
      final edge = ChartEdge.since(DateTime(2026, 2, 3),
          now: now, exerciseId: 'bench', exerciseName: 'Bench press');
      expect(edge.months, 9, reason: 'Feb to Oct');
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: pro,
        child: MaterialApp(
          theme: buildAppTheme(AppPalettes.competition),
          navigatorObservers: [recorder],
          home: Scaffold(
            body: ChartRangeControl(
              selected: ChartRange.fourMonths,
              onChanged: (_) {},
              place: UpsellPlace.library,
              edge: edge,
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(find.text('See all 9 months of your Bench press'), findsOneWidget);
      expect(pro.proOffers.shownAt(ProEntry.chartEdge), now);
      await tester.tap(find.text('See all 9 months of your Bench press'));
      await tester.pump();
      expect(recorder.pushed.last.name, ProScreen.routeName);
      expect(recorder.pushed.last.arguments, {
        'feature': 'insightsPlus',
        'source': 'chartEdge',
        'reason': 'See all 9 months of your Bench press',
        'exercise': 'bench',
      });
    });

    testWidgets('within the window, or capped, it keeps the plain line', (tester) async {
      await pastQuietLaunches();
      await offers.recordShown(ProEntry.plateau, UpsellPlace.library);
      now = now.add(const Duration(days: 1));
      final pro = ProController(
        billing: FakeBilling(countryCode: 'EG', clock: () => now),
        cache: EntitlementCache(prefs),
        upsell: upsell,
        clock: () => now,
      );
      addTearDown(pro.dispose);
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: pro,
        child: MaterialApp(
          theme: buildAppTheme(AppPalettes.competition),
          home: Scaffold(
            body: ChartRangeControl(
              selected: ChartRange.fourMonths,
              onChanged: (_) {},
              place: UpsellPlace.library,
              edge: ChartEdge.since(DateTime(2026, 1, 3),
                  now: now, exerciseId: 'bench', exerciseName: 'Bench press'),
            ),
          ),
        ),
      ));
      expect(find.textContaining('See all'), findsNothing, reason: 'the 7-day gap');
      expect(find.textContaining('A year and all time come with Pro.'), findsOneWidget);
    });
  });
}
