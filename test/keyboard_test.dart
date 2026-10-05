import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/keyboard_dismiss.dart';

void main() {
  Widget app(double keyboardHeight, FocusNode focus) => MaterialApp(
        theme: buildAppTheme(AppPalettes.competition),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            viewInsets: EdgeInsets.only(bottom: keyboardHeight),
          ),
          child: KeyboardDismissScope(child: child!),
        ),
        home: Scaffold(
          body: Column(
            children: [
              TextField(focusNode: focus, keyboardType: TextInputType.number),
              const SizedBox(height: 80, width: double.infinity),
            ],
          ),
        ),
      );

  testWidgets('iOS shows a Done bar above the number pad that closes it', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final focus = FocusNode();
    await tester.pumpWidget(app(300, focus));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    expect(find.text('Done'), findsOneWidget);

    await tester.tap(find.text('Done'));
    await tester.pump();
    expect(focus.hasFocus, isFalse);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('tapping outside a field closes the keyboard; Android has no bar', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final focus = FocusNode();
    await tester.pumpWidget(app(300, focus));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    expect(find.text('Done'), findsNothing, reason: 'Android keypads have their own Done key');

    await tester.tapAt(const Offset(400, 120)); // empty background
    await tester.pump();
    expect(focus.hasFocus, isFalse);
    debugDefaultTargetPlatformOverride = null;
  });
}
