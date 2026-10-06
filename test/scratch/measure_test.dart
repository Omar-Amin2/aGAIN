import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

void main() {
  setUpAll(loadAppFonts);
  const small = Size(360, 640);
  testWidgets('measure', (tester) async {
    tester.view.padding = const FakeViewPadding(top: 24 * 3, bottom: 16 * 3);
    addTearDown(tester.view.resetPadding);
    await pumpSession(tester, size: small, items: [
      testRoutineItems.single.copyWith(targetSets: 8),
      const RoutineExercise(id: 'item-leg-press', routineId: 'routine-legs', exerciseId: 'seed-leg-press', targetSets: 3, targetReps: 10, targetWeight: 160, orderInRoutine: 1, restSeconds: 90),
    ]);
    void dump(String what) {
      final dock = tester.getRect(find.byType(DockSurface));
      debugPrint('$what dock=$dock');
      for (final cell in find.bySemanticsLabel(RegExp(r'^Set \d+, normal\. Change set type$')).evaluate()) {
        final box = cell.renderObject! as RenderBox;
        final rect = box.localToGlobal(Offset.zero) & box.size;
        debugPrint('  row $rect');
      }
    }
    dump('idle');
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    dump('resting');
  });
}
