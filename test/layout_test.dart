import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/demo_seeder.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/theme/layout.dart';

void main() {
  test('window size classes follow Material breakpoints', () {
    expect(WindowSize.of(375), WindowSize.compact); // iPhone SE
    expect(WindowSize.of(440), WindowSize.compact); // iPhone Pro Max
    expect(WindowSize.of(600), WindowSize.medium);
    expect(WindowSize.of(834), WindowSize.medium); // iPad portrait
    expect(WindowSize.of(1032), WindowSize.expanded); // iPad Pro 13 portrait
    expect(WindowSize.of(1280), WindowSize.expanded); // Android tablet landscape
  });

  Future<int> columnsAt(WidgetTester tester, double width) async {
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          child: AdaptiveColumns(
            minItemWidth: 340,
            children: List.generate(6, (i) => SizedBox(key: ValueKey(i), height: 10)),
          ),
        ),
      ),
    ));
    final xs = List.generate(6, (i) => tester.getTopLeft(find.byKey(ValueKey(i))).dx);
    return xs.toSet().length;
  }

  testWidgets('AdaptiveColumns: 1 column on phones, more on tablets', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    expect(await columnsAt(tester, 375), 1);
    expect(await columnsAt(tester, 760), 2);
    expect(await columnsAt(tester, 1100), 3);
  });

  test('demo data seeds once, with finished workouts', () async {
    sqfliteFfiInit();
    final h = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    expect(await DemoSeeder(h.db).seedIfEmpty(now: DateTime(2026, 9, 30)), isTrue);
    expect(await DemoSeeder(h.db).seedIfEmpty(), isFalse, reason: 'never twice');
    final sessions = await SessionRepository(h.db).getSessions();
    expect(sessions, hasLength(24));
    expect(sessions.every((s) => s.isFinished), isTrue);
    await h.close();
  });
}
