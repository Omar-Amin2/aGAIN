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
    expect(settings.arguments, {'feature': 'insightsPlus', 'source': 'badge'});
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

  // D8: PRO marks what Pro adds for someone without it; the Pro screen's
  // status keeps its own.
  testWidgets('PRO badges hide for a lifter with Pro, except the one that says so', (tester) async {
    const badges = Column(children: [ProBadge(), EarlyAccessBadge(), ProBadge(alsoForPro: true)]);
    await pump(tester, badges);
    expect(find.text('PRO'), findsNWidgets(3), reason: 'free: all three');
    await pump(tester, badges, lifetime: true);
    expect(find.text('PRO'), findsOneWidget);
    expect(find.text('Free for now'), findsNothing);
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

    // D4: one way into Pro, which checks where it is.
    test('only ProGate.open opens the Pro screen: no ProScreen.push, route or ProScreen() elsewhere in lib/', () {
      final direct = RegExp(r'\bProScreen\s*\.\s*(?:push|route|routeName)\b|\bProScreen\s*\(');
      final found = [
        for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
          if (f.path.endsWith('.dart') &&
              !f.path.replaceAll(r'\', '/').endsWith('screens/pro_screen.dart') &&
              !f.path.replaceAll(r'\', '/').endsWith('widgets/pro_gate.dart'))
            for (final (i, line) in UpsellReach.code(f.readAsStringSync()).split('\n').indexed)
              if (direct.hasMatch(line)) '${f.path}:${i + 1}: ${line.trim()}',
      ];
      expect(found, isEmpty, reason: 'open Pro with ProGate.open(context, from: <its UpsellPlace>)');
      // And the helper itself is the only caller in its own file.
      final gate = UpsellReach.code(File('lib/widgets/pro_gate.dart').readAsStringSync());
      expect(RegExp(r'ProScreen\.push\(').allMatches(gate), hasLength(1));
    });

    testWidgets('ProGate.open from an allowed place opens /pro on the feature', (tester) async {
      final recorder = _Recorder();
      await pump(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => ProGate.open(context, from: UpsellPlace.settings, feature: ProFeature.gymProfiles),
            child: const Text('Gyms'),
          ),
        ),
        recorder: recorder,
      );
      await tester.tap(find.text('Gyms'));
      await tester.pumpAndSettle();
      expect(recorder.pushed.last.name, ProScreen.routeName);
      expect(recorder.pushed.last.arguments, {'feature': 'gymProfiles', 'source': 'badge'});
    });

    testWidgets('ProGate.open from a never-place, or inside a forbidden screen, asserts and opens nothing',
        (tester) async {
      for (final place in UpsellPolicy.neverPlaces) {
        final recorder = _Recorder();
        late BuildContext context;
        await pump(
          tester,
          Builder(builder: (c) {
            context = c;
            return Text(place.name);
          }),
          recorder: recorder,
        );
        expect(() => ProGate.open(context, from: place), throwsA(isA<FlutterError>()), reason: place.name);
        await tester.pumpAndSettle();
        expect(recorder.pushed.where((s) => s.name == ProScreen.routeName), isEmpty, reason: place.name);
      }
      late BuildContext inWorkout;
      await pump(tester, ActiveSessionScreen(child: Builder(builder: (c) {
        inWorkout = c;
        return const Text('set');
      })));
      expect(
        () => ProGate.open(inWorkout, from: UpsellPlace.home),
        throwsA(isA<FlutterError>().having((e) => '$e', 'message', contains('ActiveSessionScreen'))),
      );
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
      ]) {
        expect(ProGate.isForbiddenScreen(name), isTrue, reason: name);
      }
      // Its Add photos opens Pro: the photos moved to Pro (decisions.md, 12 Oct).
      expect(ProGate.isForbiddenScreen('$ProgressPhotosScreen'), isFalse);
      expect(ProGate.isForbiddenScreen('TrendsScreen'), isFalse);
      expect(ProGate.isForbiddenScreen('SettingsScreen'), isFalse);
    });

    test('ProGate never wraps a widget in active_session_screen, routine_builder_screen, '
        'onboarding or History (roadmap §5.3 item 1)', () {
      final forbidden = RegExp(
        r'(active_session|routine_builder|history|session_tile|onboarding|summary|'
        r'workout_launcher|welcome|(?:^|/)data_settings\.dart|backup_screen|recently_deleted|/import/|'
        // Comparing photos and showing them stay free; the progress photos
        // screen isn't here (its Add photos opens Pro once Pro is on sale:
        // the photos moved to Pro, owner 12 Oct).
        r'progress_photo_(?:compare|image))',
      );
      final files = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart') && forbidden.hasMatch(f.path.replaceAll(r'\', '/')))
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
      expect(names, isNot(contains('progress_photos_screen.dart')));
      final upsell = RegExp(
        r'\b(ProGate|ProScreen|ProLockedPanel|ProBadge|EarlyAccessBadge)\b|'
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
}
