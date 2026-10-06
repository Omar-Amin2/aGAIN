import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Types [keys] into the one text field on screen the way an on-screen
/// keyboard does: each key replaces the current selection, or goes in at the
/// cursor. (`enterText` replaces the whole field, which would hide a field
/// that appends to its old value instead of replacing it.)
Future<void> typeKeys(WidgetTester tester, String keys) async {
  for (final key in keys.split('')) {
    final value = fieldValue(tester);
    final sel = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    tester.testTextInput.updateEditingValue(TextEditingValue(
      text: value.text.replaceRange(sel.start, sel.end, key),
      selection: TextSelection.collapsed(offset: sel.start + key.length),
    ));
    await tester.pump();
  }
}

/// The text and selection of the one text field on screen.
TextEditingValue fieldValue(WidgetTester tester) =>
    tester.state<EditableTextState>(find.byType(EditableText)).textEditingValue;
