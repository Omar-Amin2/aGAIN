import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/widgets/press_scale.dart';

void main() {
  // A finger stays down for several frames, which tester.tap never does: the
  // child must keep its place in the tree while it shrinks, or the first tap
  // on Log set and the Start sheet's rows is lost.
  testWidgets('a tap held over several frames lands the first time', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: PressScale(
          child: Material(
            child: InkWell(onTap: () => taps++, child: const SizedBox(width: 200, height: 60)),
          ),
        ),
      ),
    ));

    final gesture = await tester.startGesture(tester.getCenter(find.byType(InkWell)));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect(taps, 1);
  });
}
