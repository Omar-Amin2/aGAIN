import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/keyboard_dismiss.dart';
import 'package:workout_tracker/widgets/number_entry.dart';

import '../support/typing.dart';

/// An app with one button that opens [showNumberEntry]. A non-zero
/// [keyboard] simulates an open keyboard of that height.
class _Host {
  num? result;
  bool closed = false;

  Widget app({
    required num initial,
    NumberKind kind = NumberKind.decimal,
    num min = 0,
    num max = 2000,
    double keyboard = 0,
  }) =>
      MaterialApp(
        theme: buildAppTheme(AppPalettes.competition),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(viewInsets: EdgeInsets.only(bottom: keyboard)),
          child: KeyboardDismissScope(child: child!),
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                closed = false;
                result = await showNumberEntry(context,
                    title: 'Weight', initial: initial, kind: kind, min: min, max: max, suffix: 'kg');
                closed = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
}

Future<_Host> _openEntry(
  WidgetTester tester, {
  required num initial,
  NumberKind kind = NumberKind.decimal,
  num min = 0,
  num max = 2000,
  double keyboard = 0,
}) async {
  final host = _Host();
  await tester.pumpWidget(
      host.app(initial: initial, kind: kind, min: min, max: max, keyboard: keyboard));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  expect(find.byType(AlertDialog), findsOneWidget);
  return host;
}

void main() {
  testWidgets('opens with the whole value selected, so typing replaces it', (tester) async {
    final host = await _openEntry(tester, initial: 55);
    expect(fieldValue(tester).text, '55');
    expect(fieldValue(tester).selection, const TextSelection(baseOffset: 0, extentOffset: 2));

    await typeKeys(tester, '60');
    expect(fieldValue(tester).text, '60', reason: 'not 5560');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(host.closed, isTrue);
    expect(host.result, 60);
  });

  testWidgets("the keyboard's Done key submits", (tester) async {
    final host = await _openEntry(tester, initial: 55);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.textInputAction, TextInputAction.done);
    expect(field.keyboardType, const TextInputType.numberWithOptions(decimal: true));

    await typeKeys(tester, '62,5');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(host.result, 62.5, reason: 'a comma decimal parses');
  });

  testWidgets('an empty submit or Cancel keeps the old value', (tester) async {
    var host = await _openEntry(tester, initial: 55);
    tester.testTextInput.updateEditingValue(TextEditingValue.empty);
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect((host.closed, host.result), (true, null));

    host = await _openEntry(tester, initial: 55);
    await typeKeys(tester, '9');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect((host.closed, host.result), (true, null));
  });

  testWidgets('out-of-range values show an error and keep the dialog open', (tester) async {
    final host =
        await _openEntry(tester, initial: 8, kind: NumberKind.integer, min: 1, max: 999);
    expect(tester.widget<TextField>(find.byType(TextField)).keyboardType,
        const TextInputType.numberWithOptions(decimal: false));

    await typeKeys(tester, '0');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('At least 1'), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(host.closed, isFalse);
    expect(tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus, isTrue,
        reason: 'the keyboard stays up to retype');

    // The rejected value is selected, so typing replaces it; only digits go
    // in, and typing clears the error.
    await typeKeys(tester, '1.000');
    expect(fieldValue(tester).text, '1000');
    expect(find.text('At least 1'), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('Too large'), findsOneWidget);

    await typeKeys(tester, '12');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(host.result, 12);
    expect(host.result, isA<int>());
  });

  testWidgets("in Arabic its button is a verb, not the noun 'Set' (a set of reps)", (tester) async {
    L10n.apply(AppLanguage.arabic);
    addTearDown(L10n.reset);
    await _openEntry(tester, initial: 55);
    expect(find.text('حفظ'), findsOneWidget);
    expect(find.text('مجموعة'), findsNothing);
  });

  testWidgets('an untouched value comes back exactly, not rounded', (tester) async {
    // 100 kg in pounds: shown as 220.5.
    const pounds = 220.46226218;
    final host = await _openEntry(tester, initial: pounds);
    expect(fieldValue(tester).text, '220.5');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(host.result, pounds);
  });

  testWidgets('on iOS, the bar above the number pad submits the value', (tester) async {
    final host = await _openEntry(tester, initial: 55, keyboard: 300);
    final barSet = find.byElementPredicate((e) =>
        e.widget is Text &&
        (e.widget as Text).data == 'Save' &&
        e.findAncestorWidgetOfExactType<AlertDialog>() == null);
    expect(barSet, findsOneWidget, reason: 'the bar offers Save while the dialog is focused');

    await typeKeys(tester, '70');
    await tester.tap(barSet);
    await tester.pumpAndSettle();
    expect(host.result, 70);
    expect(find.byType(AlertDialog), findsNothing);

    // With the dialog gone, the bar goes back to just closing the keyboard.
    expect(KeyboardDismissScope.doneAction.value, isNull);
    expect(find.text('Done'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
