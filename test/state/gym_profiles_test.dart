// Pro's gym profiles: each gym keeps its equipment and weight steps; a switch
// keeps today's with the gym in use and applies the other's. Settings ›
// Training shows them once Pro is on sale; without Pro, another gym opens to
// read, and switching to it opens Pro.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/gym_profile.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/state/training_profile.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/harness.dart';

void main() {
  group('TrainingProfile gyms', () {
    late TrainingProfile training;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      training = TrainingProfile(await SharedPreferences.getInstance());
    });

    test('one gym is simply today\'s equipment: no list, nothing active', () {
      expect(training.gyms, isEmpty);
      expect(training.activeGymId, isNull);
    });

    test('adding a gym keeps today\'s as the first, switches to the new one with defaults', () async {
      await training.setEquipment(EquipmentAccess.dumbbells);
      await training.setDumbbellStepKg(2.0);
      final id = await training.addGym('Club', firstName: 'Home');
      expect(training.gyms.map((g) => g.name), ['Home', 'Club']);
      expect(training.activeGymId, id);
      expect(training.equipment, EquipmentAccess.gym, reason: "a new gym starts with a gym's defaults");
      expect(training.dumbbellStepKg, 2.5);
      final home = training.gyms.first;
      expect(home.equipment, EquipmentAccess.dumbbells);
      expect(home.dumbbellKg, 2.0);
    });

    test('a switch keeps what changed with the gym in use and applies the other', () async {
      await training.addGym('Club', firstName: 'Home');
      await training.setMachineStepKg(2.5);
      final home = training.gyms.first.id;
      final club = training.activeGymId!;
      await training.switchGym(home);
      expect(training.machineStepKg, 5.0);
      expect(training.gyms.firstWhere((g) => g.id == club).machineKg, 2.5);
      await training.switchGym(club);
      expect(training.machineStepKg, 2.5);
    });

    test('rename; forget another; with one left the list goes', () async {
      final club = await training.addGym('Club', firstName: 'Home');
      await training.renameGym(club, '  Gold\'s  ');
      expect(training.gyms.last.name, "Gold's");
      await training.removeGym(club);
      expect(training.gyms.map((g) => g.id), contains(club), reason: 'never the gym in use');
      final home = training.gyms.first.id;
      await training.removeGym(home);
      expect(training.gyms, isEmpty);
      expect(training.activeGymId, isNull);
    });

    test('a stored gym this build can\'t read is skipped; an unknown step or unit falls back', () {
      expect(GymProfile.listFrom('nope'), isEmpty);
      final gyms = GymProfile.listFrom(
          '[{"id":"a","name":"A","dumbbellKg":3,"unit":"stone"},{"id":"","name":"B"},{"id":"c","name":" "}]');
      expect(gyms.single.dumbbellKg, 2.5);
      expect(gyms.single.unit, isNull);
      final g = GymProfile(
        id: 'x',
        name: 'X',
        equipment: EquipmentAccess.none,
        machineKg: 2.5,
        unit: WeightUnit.lb,
      );
      expect(GymProfile.fromJson(g.toJson()), g);
      expect(g.copyWith(unit: null).unit, isNull);
    });

    test('gym unit override persists per gym and drives SettingsController.workoutUnit', () async {
      final prefs = await SharedPreferences.getInstance();
      final t = TrainingProfile(prefs);
      final s = SettingsController(prefs, training: t);
      expect(s.unit, WeightUnit.kg);
      expect(s.workoutUnit, WeightUnit.kg);

      await t.setGymUnit(WeightUnit.lb);
      expect(s.unit, WeightUnit.kg, reason: 'app-native unit unchanged');
      expect(s.workoutUnit, WeightUnit.lb);

      final club = await t.addGym('Club', firstName: 'Home');
      final home = t.gyms.first.id;
      expect(t.gyms.first.unit, WeightUnit.lb);
      expect(t.gymUnit, isNull, reason: 'new gym follows app default');
      expect(s.workoutUnit, WeightUnit.kg);

      await t.switchGym(home);
      expect(t.gymUnit, WeightUnit.lb);
      expect(s.workoutUnit, WeightUnit.lb);

      await t.switchGym(club);
      expect(s.workoutUnit, WeightUnit.kg);
    });

    test('gyms getter memoizes decoded list and invalidates on direct prefs writes', () async {
      final prefs = await SharedPreferences.getInstance();
      final t = TrainingProfile(prefs);
      final empty1 = t.gyms;
      final empty2 = t.gyms;
      expect(identical(empty1, empty2), isTrue);

      await t.addGym('Club', firstName: 'Home');
      final loaded1 = t.gyms;
      final loaded2 = t.gyms;
      expect(identical(loaded1, loaded2), isTrue);
      expect(() => loaded1.add(const GymProfile(id: 'z', name: 'Z')), throwsUnsupportedError);

      // Direct external write (e.g. restore / fixture) invalidates the cache.
      await prefs.setString(
        'training.gyms',
        GymProfile.encodeList([const GymProfile(id: 'ext', name: 'Garage')]),
      );
      expect(t.gyms.map((g) => g.name), ['Garage']);
    });
  });

  Future<void> openGyms(WidgetTester tester) async {
    tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.gymSettings);
    await tester.pumpAndSettle();
  }

  testWidgets('before Pro is on sale, Gyms & equipment shows no gyms', (tester) async {
    await pumpApp(tester);
    await openGyms(tester);
    expect(find.text('Your gyms', skipOffstage: false), findsNothing);
  });

  testWidgets('on sale, a free lifter\'s Add a gym opens Pro', (tester) async {
    await pumpApp(tester, proOnSale: true);
    await openGyms(tester);
    final add = find.text('Add a gym');
    await tester.scrollUntilVisible(add, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.byType(ProScreen), findsOneWidget);
  });

  testWidgets('with Pro: add a gym by name, then switch back in one tap',
      (tester) async {
    final app = await pumpApp(tester, proOnSale: true);
    app.billing.grantLifetime();
    await app.pro.refresh();
    await openGyms(tester);
    final add = find.text('Add a gym');
    await tester.scrollUntilVisible(add, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Club');
    // Save turns on once the sheet has redrawn with a name.
    await tester.pump();
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
    expect(app.training.gyms.map((g) => g.name), ['My gym', 'Club']);
    expect(find.text('For: Club'), findsOneWidget, reason: 'whose the setup card is');
    await tester.tap(find.text('My gym · kg'));
    await tester.pumpAndSettle();
    expect(app.training.activeGymId, app.training.gyms.first.id);
    expect(find.text('For: My gym'), findsOneWidget);
  });

  testWidgets('per-gym weight unit updates Weight steps without changing app unit and launches workout in gym unit',
      (tester) async {
    final app = await pumpApp(tester);
    await openGyms(tester);
    expect(find.text('2.5 kg'), findsWidgets);
    await tester.tap(find.text('lb'));
    await tester.pumpAndSettle();
    expect(app.training.gymUnit, WeightUnit.lb);
    expect(app.settings.unit, WeightUnit.kg);
    expect(app.settings.workoutUnit, WeightUnit.lb);
    expect(find.textContaining('In pounds, dumbbells move 5 lb'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await app.routines.save(testRoutine, testRoutineItems);
    unawaited(startWorkout(tester.element(find.byType(MainShell)), routine: testRoutine));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect(find.text('LB'), findsWidgets);
  });

  /// Manage gyms › [gym] › [action], as the lifter taps it.
  Future<void> manage(WidgetTester tester, String gym, String action) async {
    final btn = find.text('Manage gyms');
    await tester.scrollUntilVisible(btn, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(btn);
    await tester.pumpAndSettle();
    await tester.tap(find.text(gym).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(action));
    await tester.pumpAndSettle();
  }

  // Forgetting down to one gym drops the list and the last one's name: the
  // Undo puts back exactly what went.
  testWidgets('Manage gyms forgets the gym picked, with an Undo that puts back the list, ids and gym in use',
      (tester) async {
    final app = await pumpApp(tester, proOnSale: true);
    app.billing.grantLifetime();
    await app.pro.refresh();
    final hotel = await app.training.addGym('Hotel', firstName: 'Home');
    final home = app.training.gyms.first.id;
    await app.training.switchGym(home);
    final before = app.training.gyms;
    await openGyms(tester);

    await manage(tester, 'Hotel', 'Forget Hotel');
    expect(app.training.gyms, isEmpty, reason: 'one gym left is no list');
    expect(find.text('Deleted "Hotel".'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(app.training.gyms, before, reason: 'the same gyms, ids and order');
    expect(app.training.gyms.map((g) => g.id), [home, hotel]);
    expect(app.training.activeGymId, home);
    expect(app.training.gyms.first.name, 'Home', reason: 'the gym in use keeps its name');

    // The gym in use can be renamed from its own menu, never forgotten.
    await manage(tester, 'Home', 'Rename Home');
    expect(find.text('Rename gym'), findsOneWidget);
    expect(find.text('Forget Home'), findsNothing);
  });

  testWidgets("after Pro ends, another gym's equipment can be read, not switched to; the gym in use keeps working",
      (tester) async {
    final app = await pumpApp(tester, proOnSale: true);
    await app.training.setEquipment(EquipmentAccess.none);
    await app.training.setDumbbellStepKg(2.0);
    await app.training.addGym('Hotel', firstName: 'Home');
    final hotel = app.training.activeGymId;
    expect(app.pro.isPro, isFalse);
    await openGyms(tester);
    final home = find.widgetWithText(ChoiceChip, 'Home · kg');
    await tester.scrollUntilVisible(home, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(home);
    await tester.pumpAndSettle();
    expect(find.byType(ProScreen), findsNothing, reason: 'nothing the lifter made is locked');
    Finder inSheet(String text) => find.descendant(of: find.byType(BottomSheet), matching: find.text(text));
    expect(inSheet('Home'), findsOneWidget);
    expect(inSheet('No equipment'), findsOneWidget);
    expect(inSheet('2 kg'), findsOneWidget, reason: "Home's dumbbell step");
    expect(inSheet('5 kg'), findsOneWidget, reason: 'and its machine step');
    expect(find.text('Switching to Home is Pro. Its equipment stays as you set it.'), findsOneWidget);
    expect(app.training.activeGymId, hotel, reason: 'still in Hotel');

    await tester.tap(find.text('See what Pro adds'));
    await tester.pumpAndSettle();
    expect(find.byType(ProScreen), findsOneWidget);
    expect(find.text('Switching to Home is Pro. Its equipment stays as you set it.', skipOffstage: false), findsNothing,
        reason: 'the sheet closed on the way');
    expect(app.training.activeGymId, hotel);
  });

  testWidgets('without Pro, Manage gyms still renames and forgets (gyms stay readable after Pro)',
      (tester) async {
    final app = await pumpApp(tester, proOnSale: true);
    await app.training.addGym('Hotel', firstName: 'Home');
    expect(app.pro.isPro, isFalse);
    await openGyms(tester);
    await manage(tester, 'Home', 'Forget Home');
    expect(app.training.gyms, isEmpty, reason: 'Hotel, in use, is today\'s equipment again');
    expect(find.text('Deleted "Home".'), findsOneWidget);
    expect(find.byType(ProScreen), findsNothing);
  });
}
