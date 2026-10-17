// Pro's gym profiles: each gym keeps its equipment and weight steps; a switch
// keeps today's with the gym in use and applies the other's. Settings ›
// Training shows them once Pro is on sale; without Pro, another gym opens to
// read, and switching to it opens Pro.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/gym_profile.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/state/training_profile.dart';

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

    test('a stored gym this build can\'t read is skipped; an unknown step falls back', () {
      expect(GymProfile.listFrom('nope'), isEmpty);
      final gyms = GymProfile.listFrom(
          '[{"id":"a","name":"A","dumbbellKg":3},{"id":"","name":"B"},{"id":"c","name":" "}]');
      expect(gyms.single.dumbbellKg, 2.5);
      final g = GymProfile(id: 'x', name: 'X', equipment: EquipmentAccess.none, machineKg: 2.5);
      expect(GymProfile.fromJson(g.toJson()), g);
    });
  });

  Future<void> openTraining(WidgetTester tester) async {
    tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.trainingSettings);
    await tester.pumpAndSettle();
  }

  testWidgets('before Pro is on sale, Training shows no gyms', (tester) async {
    await pumpApp(tester);
    await openTraining(tester);
    expect(find.text('Gyms', skipOffstage: false), findsNothing);
  });

  testWidgets('on sale, a free lifter\'s Add a gym opens Pro', (tester) async {
    await pumpApp(tester, proOnSale: true);
    await openTraining(tester);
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
    await openTraining(tester);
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
    expect(find.text("Club's equipment and steps."), findsOneWidget, reason: 'whose the rows below are');
    await tester.tap(find.text('My gym'));
    await tester.pumpAndSettle();
    expect(app.training.activeGymId, app.training.gyms.first.id);
    expect(find.text("My gym's equipment and steps."), findsOneWidget);
  });

  /// Manage gyms › [gym] › [action], as the lifter taps it.
  Future<void> manage(WidgetTester tester, String gym, String action) async {
    final chip = find.text('Manage gyms');
    await tester.scrollUntilVisible(chip, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(chip);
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
    await openTraining(tester);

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
    await openTraining(tester);
    final home = find.widgetWithText(ChoiceChip, 'Home');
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
    await openTraining(tester);
    await manage(tester, 'Home', 'Forget Home');
    expect(app.training.gyms, isEmpty, reason: 'Hotel, in use, is today\'s equipment again');
    expect(find.text('Deleted "Home".'), findsOneWidget);
    expect(find.byType(ProScreen), findsNothing);
  });
}
