// The PR toast (H6) on its own: its words at large text and in Arabic
// (F265), two records logged back to back (F268), what a screen reader
// hears in Arabic (F270), and the order records are named in (F262).
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/pr_service.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/session/pr_toast.dart';

import '../support/fonts.dart';

const _squat =
    Exercise(id: 'seed-back-squat', name: 'Back Squat', muscleGroup: MuscleGroups.legs, equipmentType: 'Barbell');
const _row = Exercise(id: 'seed-seated-row', name: 'Seated Cable Row', muscleGroup: MuscleGroups.back, equipmentType: 'Cable');

const _three = [
  PrHit(PrKind.e1rm, value: 122.5, previous: 116.7),
  PrHit(PrKind.weight, value: 105, previous: 100),
  PrHit(PrKind.setVolume, value: 525, previous: 500),
];

void main() {
  setUpAll(loadAppFonts);

  /// A workout with no sets: no set of it is a record.
  late ActiveSessionController noRecords;
  late Database db;
  setUpAll(() async {
    sqfliteFfiInit();
    db = await databaseFactoryFfiNoIsolate.openDatabase(inMemoryDatabasePath);
    noRecords = ActiveSessionController.resume(
      repo: SessionRepository(db),
      session: WorkoutSession(id: 's1', date: DateTime(2026), durationSeconds: 0),
      sets: const [],
      library: const {},
    );
  });
  tearDownAll(() => db.close());
  tearDown(L10n.reset);

  /// A screen of [size] at [scale], in [direction]; returns a context
  /// under its overlay.
  Future<BuildContext> pumpScreen(WidgetTester tester,
      {Size size = const Size(360, 640), double scale = 1, TextDirection direction = TextDirection.ltr}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late BuildContext context;
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(AppPalettes.competition),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: Directionality(textDirection: direction, child: child!),
      ),
      home: Scaffold(body: Builder(builder: (c) {
        context = c;
        return const SizedBox.expand();
      })),
    ));
    return context;
  }

  void expectWhole(WidgetTester tester, String text) {
    final f = find.text(text);
    expect(f, findsOneWidget, reason: text);
    expect(tester.renderObject<RenderParagraph>(f).didExceedMaxLines, isFalse, reason: '"$text" is cut');
  }

  group('at 200% text on a 360 dp phone (F265)', () {
    for (final arabic in [false, true]) {
      testWidgets(arabic ? 'in Arabic' : 'in English', (tester) async {
        if (arabic) L10n.apply(AppLanguage.arabic);
        final context = await pumpScreen(tester, scale: 2, direction: arabic ? TextDirection.rtl : TextDirection.ltr);
        final toaster = PrToaster();
        addTearDown(toaster.dispose);
        toaster.show(context, exercise: _squat, records: _three, unit: WeightUnit.kg);
        await tester.pump(PrToast.slide);
        expectWhole(tester, prKindText(_three.first));
        expectWhole(tester, '122.5 kg');
        expectWhole(tester, tr('+{0} more', [2]));
        expect(find.byType(ClipOval), findsNothing, reason: 'no picture above 150%: the words get its width');
        await tester.pump(PrToast.hold + PrToast.slide);
      });
    }
  });

  testWidgets('a second exercise\'s record waits its turn, and the first holds for less (F268)', (tester) async {
    final context = await pumpScreen(tester, size: const Size(800, 1000));
    final toaster = PrToaster();
    addTearDown(toaster.dispose);
    toaster.show(context, exercise: _squat, records: _three, unit: WeightUnit.kg);
    await tester.pump();
    await tester.pump(PrToast.slide + const Duration(milliseconds: 100));
    toaster.show(context,
        exercise: _row, records: const [PrHit(PrKind.weight, value: 70, previous: 65)], unit: WeightUnit.kg);
    await tester.pump();
    expect(find.text('Back Squat'), findsOneWidget, reason: 'the first stays');
    expect(find.text('Seated Cable Row'), findsNothing, reason: 'the second waits');
    // The first goes after the short hold, then the second comes in.
    await tester.pump(PrToast.shortHold + PrToast.slide);
    await tester.pump();
    expect(find.text('Back Squat'), findsNothing);
    expect(find.text('Seated Cable Row'), findsOneWidget);
    expect(find.text('70 kg'), findsOneWidget, reason: 'its own number');
    await tester.pumpAndSettle();
    expect(find.byType(PrToast), findsNothing, reason: 'nothing waits after it');
  });

  testWidgets('one undone while it waits is dropped; the same exercise\'s other side is one pill', (tester) async {
    final context = await pumpScreen(tester, size: const Size(800, 1000));
    final toaster = PrToaster();
    addTearDown(toaster.dispose);
    toaster.show(context, exercise: _squat, records: _three, unit: WeightUnit.kg, side: Side.left);
    await tester.pump(PrToast.slide);
    toaster.show(context,
        exercise: _squat,
        records: const [PrHit(PrKind.weight, value: 107.5, previous: 100)],
        unit: WeightUnit.kg,
        side: Side.right);
    await tester.pump();
    expect(find.byType(PrToast), findsOneWidget);
    expect(find.text('New best e1RM, left and right'), findsOneWidget);
    toaster.show(context,
        exercise: _row,
        records: const [PrHit(PrKind.weight, value: 70, previous: 65)],
        unit: WeightUnit.kg,
        entryId: 'undone',
        session: noRecords);
    await tester.pump(PrToast.hold + PrToast.slide * 2);
    await tester.pump();
    expect(find.text('Seated Cable Row'), findsNothing, reason: 'no longer a record: never shown');
  });

  test('a screen reader hears the record in Arabic, its unit too (F270)', () {
    L10n.apply(AppLanguage.arabic);
    final spoken = spokenRecord(_three[1], WeightUnit.kg);
    expect(spoken, contains('كيلوجرام'));
    expect(spoken, isNot(contains('kilograms')));
    expect(spokenRecord(const PrHit(PrKind.distance, value: 5000, previous: 4000), WeightUnit.lb), contains('ميل'));
  });

  test("records are named in PrKind's order, or a Beginner's with the estimate last (F262)", () {
    expect(PrService.toName(_three, estimates: true).map((h) => h.kind), [PrKind.e1rm, PrKind.weight, PrKind.setVolume]);
    expect(PrService.toName(_three, estimates: false).map((h) => h.kind),
        [PrKind.weight, PrKind.setVolume, PrKind.e1rm]);
  });
}
