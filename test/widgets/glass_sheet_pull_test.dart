// A sheet whose content scrolls closes like any sheet (owner, 13 Oct):
// dragged down from the top of its list it follows the finger and closes
// past a short distance or on a flick; a small pull settles back; content
// that fits doesn't bounce, so the sheet's own drag closes it.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/widgets/glass_sheet.dart';

Future<void> _open(WidgetTester tester, Widget content) async {
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(platform: TargetPlatform.iOS),
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => showGlassSheet<void>(context, builder: (_) => content),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

Widget get _long => ListView(
      shrinkWrap: true,
      children: [for (var i = 0; i < 40; i++) SizedBox(height: 56, child: Text('Row $i'))],
    );

void main() {
  testWidgets('pulled down from the top of a long list, it closes', (tester) async {
    await _open(tester, _long);
    expect(find.text('Row 0'), findsOneWidget);
    await tester.timedDrag(find.text('Row 2'), const Offset(0, 220), const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.text('Row 0'), findsNothing);
  });

  testWidgets('a small pull settles back; scrolled down, a drag down just scrolls up', (tester) async {
    await _open(tester, _long);
    await tester.timedDrag(find.text('Row 2'), const Offset(0, 40), const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.text('Row 0'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Row 0')).dy, lessThan(tester.view.physicalSize.height));

    await tester.drag(find.text('Row 5'), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.text('Row 0'), findsNothing, reason: 'scrolled');
    await tester.timedDrag(find.text('Row 8'), const Offset(0, 150), const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.byType(ListView), findsOneWidget, reason: 'still open: it scrolled back first');
  });

  testWidgets('content that fits doesn\'t bounce: a drag down closes the sheet', (tester) async {
    await _open(tester, const SingleChildScrollView(child: Text('Short')));
    await tester.timedDrag(find.text('Short'), const Offset(0, 300), const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Short'), findsNothing);
  });
}
