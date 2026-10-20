// The icon's wordmark (owner, 20 Oct): A in the text colour, GAIN in red,
// and on Welcome an intro that ends by itself, or none with Reduce Motion.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/app_info.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/app_wordmark.dart';

Future<void> _pump(WidgetTester tester, {bool animate = false, bool reduceMotion = false}) =>
    tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(AppPalettes.competition),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: Scaffold(body: Center(child: AppWordmark(size: 64, animate: animate))),
      ),
    ));

double _opacityOf(WidgetTester tester, String letter) => tester
    .widget<Opacity>(find.ancestor(of: find.text(letter), matching: find.byType(Opacity)).first)
    .opacity;

void main() {
  test('the name is AGAIN', () => expect(AppInfo.name, 'AGAIN'));

  testWidgets('A in the text colour, GAIN in the plate red, read as one name', (tester) async {
    await _pump(tester);
    final rich = tester.widget<RichText>(find.byType(RichText)).text;
    final spans = <TextSpan>[];
    rich.visitChildren((s) {
      if (s is TextSpan && s.text != null) spans.add(s);
      return true;
    });
    expect(spans.map((s) => s.text), ['A', 'GAIN']);
    expect(spans.last.style!.color, PlateColors.red);
    expect(find.bySemanticsLabel('AGAIN'), findsOneWidget);
  });

  testWidgets('the intro rises in and ends by itself', (tester) async {
    await _pump(tester, animate: true);
    expect(_opacityOf(tester, 'N'), 0, reason: 'the last letter waits its turn');
    await tester.pumpAndSettle();
    for (final letter in ['A', 'G', 'I', 'N']) {
      expect(_opacityOf(tester, letter), 1, reason: letter);
    }
  });

  testWidgets('with Reduce Motion it is simply there', (tester) async {
    await _pump(tester, animate: true, reduceMotion: true);
    expect(_opacityOf(tester, 'N'), 1);
    expect(tester.hasRunningAnimations, isFalse);
  });
}
