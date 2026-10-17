import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/config/pro_features.dart';
import 'package:workout_tracker/screens/backup_screen.dart';
import 'package:workout_tracker/screens/data_settings.dart';
import 'package:workout_tracker/screens/import/workout_import_screen.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/screens/progress_photos_screen.dart';
import 'package:workout_tracker/screens/recently_deleted_screen.dart';
import 'package:workout_tracker/screens/welcome_screen.dart' as welcome;
import 'package:workout_tracker/services/billing/entitlement_cache.dart';
import 'package:workout_tracker/services/billing/entitlements.dart';
import 'package:workout_tracker/services/billing/fake_billing.dart';
import 'package:workout_tracker/services/upsell_policy.dart';
import 'package:workout_tracker/state/pro_controller.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/pro_gate.dart';

import '../support/upsell_reach.dart';

/// Stand-ins named like the real screens, for the ancestor check.
class ActiveSessionScreen extends StatelessWidget {
  const ActiveSessionScreen({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => child;
}

class OnboardingLevelPage extends StatelessWidget {
  const OnboardingLevelPage({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => child;
}

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => child;
}

class _Recorder extends NavigatorObserver {
  final pushed = <RouteSettings>[];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushed.add(route.settings);
  }
}

void main() {
  late SharedPreferences prefs;
  late DateTime now;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 10, 6, 12);
  });

  Future<ProController> pump(
    WidgetTester tester,
    Widget child, {
    bool lifetime = false,
    _Recorder? recorder,
  }) async {
    if (lifetime) {
      await EntitlementCache(prefs).write(
        Entitlements(
          store: StoreEntitlement(source: ProSource.lifetime, verifiedAt: now, customerId: 'x'),
        ),
      );
    }
    final pro = ProController(
      billing: FakeBilling(countryCode: 'EG', clock: () => now),
      cache: EntitlementCache(prefs),
      upsell: UpsellPolicy(prefs, clock: () => now),
      clock: () => now,
    );
    addTearDown(pro.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: pro,
        child: MaterialApp(
          theme: buildAppTheme(AppPalettes.competition),
          navigatorObservers: [?recorder],
          home: Scaffold(body: Center(child: child)),
        ),
      ),
    );
    return pro;
  }

  Widget control(VoidCallback onPressed) =>
      FilledButton(onPressed: onPressed, child: const Text('Custom chart'));

  testWidgets('a free tap opens /pro with the feature, not the control', (tester) async {
    var pressed = 0;
    final recorder = _Recorder();
    await pump(
      tester,
      ProGate(
        feature: ProFeature.insightsPlus,
        place: UpsellPlace.trends,
        child: control(() => pressed++),
      ),
      recorder: recorder,
    );
    expect(find.byType(ProBadge), findsOneWidget);
    // The gate's own ink covers the control; the control never sees the tap.
    await tester.tap(find.byType(ProGate));
    await tester.pumpAndSettle();
    expect(pressed, 0);
    final settings = recorder.pushed.last;
    expect(settings.name, ProScreen.routeName);
    expect(settings.arguments, {'feature': 'insightsPlus'});
    expect(find.text('Insights+ is part of Pro'), findsOneWidget);
  });

  testWidgets('with Pro the control is just the control', (tester) async {
    var pressed = 0;
    await pump(
      tester,
      ProGate(
        feature: ProFeature.insightsPlus,
        place: UpsellPlace.trends,
        child: control(() => pressed++),
      ),
      lifetime: true,
    );
    expect(find.byType(ProBadge), findsNothing);
    await tester.tap(find.text('Custom chart'));
    expect(pressed, 1);
  });

  testWidgets('the locked panel lists what the feature does, never the user data', (tester) async {
    await pump(
      tester,
      ProGate.panel(
        feature: ProFeature.insightsPlus,
        place: UpsellPlace.trends,
        child: const Text('Your bench press chart'),
      ),
    );
    expect(find.text('Your bench press chart'), findsNothing);
    for (final point in ProFeature.insightsPlus.points) {
      expect(find.text(point), findsOneWidget);
    }
    expect(find.byType(ImageFiltered), findsNothing);
  });

  testWidgets('a locked control is one labelled button for screen readers', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(
      tester,
      ProGate(feature: ProFeature.gymProfiles, place: UpsellPlace.settings, child: control(() {})),
    );
    expect(
      tester.getSemantics(find.byType(ProGate)),
      matchesSemantics(
        label: 'Gym profiles, Pro',
        isButton: true,
        hasTapAction: true,
        onTapHint: 'see Pro',
      ),
    );
    handle.dispose();
  });

  group('allowed places', () {
    testWidgets('every never-place asserts in debug', (tester) async {
      for (final place in UpsellPolicy.neverPlaces) {
        await pump(
          tester,
          ProGate(feature: ProFeature.themes, place: place, child: const Text('x')),
        );
        final error = tester.takeException();
        expect(error, isA<FlutterError>(), reason: place.name);
        expect('$error', contains('never appears there'));
      }
    });

    testWidgets('a gate inside the workout or onboarding screens asserts', (tester) async {
      for (final screen in [
        (Widget c) => ActiveSessionScreen(child: c),
        (Widget c) => OnboardingLevelPage(child: c),
        (Widget c) => WelcomeScreen(child: c),
      ]) {
        await pump(
          tester,
          screen(
            ProGate(feature: ProFeature.themes, place: UpsellPlace.home, child: const Text('x')),
          ),
        );
        expect(tester.takeException(), isA<FlutterError>());
      }
    });

    test('the forbidden screens cover the workout, builder, History and onboarding', () {
      for (final name in [
        'ActiveSessionScreen',
        'RoutineBuilderScreen',
        'HistoryScreen',
        'SessionTile',
        'OnboardingFlow',
        'OnboardingQuestionPage',
        // The onboarding there is today, by the real class's name.
        '${welcome.WelcomeScreen}',
        // The lifter's data (the free promise), by the real classes' names.
        '$DataSettingsSection',
        '$BackupScreen',
        '$WorkoutImportScreen',
        '$RecentlyDeletedScreen',
        '$ProgressPhotosScreen',
      ]) {
        expect(ProGate.isForbiddenScreen(name), isTrue, reason: name);
      }
      expect(ProGate.isForbiddenScreen('TrendsScreen'), isFalse);
      expect(ProGate.isForbiddenScreen('SettingsScreen'), isFalse);
    });

    test('ProGate never wraps a widget in active_session_screen, routine_builder_screen, '
        'onboarding or History (roadmap §5.3 item 1)', () {
      final forbidden = RegExp(
        r'(active_session|routine_builder|history|session_tile|onboarding|summary|'
        r'workout_launcher|welcome|data_settings|backup_screen|recently_deleted|/import/|'
        r'progress_photo)',
      );
      final files = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart') && forbidden.hasMatch(f.path))
          // Progress photos moved to Pro before launch (owner, 12 Oct): once Pro
          // is on sale, Add photos opens Pro there; the photos taken stay free.
          .where((f) => !f.path.endsWith('progress_photos_screen.dart'))
          .toList();
      final names = files.map((f) => f.uri.pathSegments.last).toSet();
      expect(
        names,
        containsAll([
          'active_session_screen.dart',
          'routine_builder_screen.dart',
          'history_screen.dart',
          'session_tile.dart',
          'data_settings.dart',
          'backup_screen.dart',
          'recently_deleted_screen.dart',
          'workout_import_screen.dart',
          'progress_photo_compare_screen.dart',
        ]),
      );
      final upsell = RegExp(
        r'\b(ProGate|ProScreen|ProLockedPanel|ProTrendsTile|ProPreviewBanner|ProBadge)\b|'
        r'pro_gate\.dart|pro_screen\.dart',
      );
      for (final f in files) {
        expect(upsell.hasMatch(f.readAsStringSync()), isFalse, reason: f.path);
      }
      // Nor by way of what they call (D1: the summary's Cycle done line
      // opened Pro two calls away, through the raise sheet's helpers).
      final reach = UpsellReach.of(Directory('lib'));
      for (final f in files) {
        expect(reach.upsellsIn(f.path), isEmpty, reason: f.path);
      }
    });
  });

  group('Trends tile', () {
    Future<void> launches(int n) async {
      final policy = UpsellPolicy(prefs, clock: () => now);
      for (var i = 0; i < n; i++) {
        await policy.recordLaunch();
      }
    }

    testWidgets('waits for 10 workouts and the 4th launch, then can be dismissed', (tester) async {
      await launches(3);
      await pump(tester, const ProTrendsTile(finishedWorkouts: 12));
      expect(find.text('Insights+'), findsNothing, reason: 'first 3 launches');

      await launches(1);
      await pump(tester, const ProTrendsTile(finishedWorkouts: 9));
      expect(find.text('Insights+'), findsNothing, reason: 'fewer than 10 workouts');

      await pump(tester, const ProTrendsTile(finishedWorkouts: 10));
      await tester.pump();
      expect(find.text('Insights+'), findsOneWidget);
      expect(prefs.getString(UpsellPolicy.kLastShownPlace), 'trends');

      await tester.tap(find.byTooltip('Not now'));
      await tester.pump();
      expect(find.text('Insights+'), findsNothing);
      expect(UpsellPolicy(prefs, clock: () => now).trendsTileDismissedAt, now);
    });

    testWidgets('never for Pro users', (tester) async {
      await launches(10);
      await pump(tester, const ProTrendsTile(finishedWorkouts: 50), lifetime: true);
      expect(find.text('Insights+'), findsNothing);
    });
  });

  testWidgets('the preview banner shows in the last two days only', (tester) async {
    final cache = EntitlementCache(prefs);
    await cache.write(Entitlements(previewStartedAt: now.subtract(const Duration(days: 11))));
    await pump(tester, const ProPreviewBanner());
    expect(find.textContaining('Your Pro preview ends'), findsNothing);

    await cache.write(
      Entitlements(previewStartedAt: now.subtract(const Duration(days: 12, hours: 1))),
    );
    await pump(tester, const ProPreviewBanner());
    expect(find.textContaining('Your Pro preview ends'), findsOneWidget);
    expect(find.textContaining('Nothing you made will be locked'), findsOneWidget);
  });
}
