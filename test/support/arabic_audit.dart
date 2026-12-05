// What the Arabic screen audits share: the English words that may stay on an
// Arabic screen (names, units, formats, the lifter's own data) and a reader
// for every text on screen that has any other English word.
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Words that stay as they are in Arabic: names, units and formats.
const keptInArabic = {
  'AGAIN', 'Pro', 'RPE', 'RIR', 'PR', 'PRs', 'kg', 'lb', 'lbs', 'km', 'mi', 'cm', 'ft', 'in', 'CSV', 'Strong', 'Hevy',
  'ChatGPT', 'Claude', 'Gemini', 'MCP', 'PHUL', 'GZCLP', 'Insights', 'EZ', 'iOS', 'Android',
  'Google', 'Apple', 'Dynamic', 'Island', 'Live', 'Activity', 'Health', 'Connect', 'iCloud',
  'Drive', 'Samsung', 'Xiaomi', 'Oppo', 'Realme', 'Tecno', 'Infinix', 'itel', 'Phone', 'Master',
  'Wear', 'Play', 'JSON', 'Firebase', 'Gmail', 'max', 'RM', 'PRO', 'wtroutine', 'wtbackup',
  // The body-composition scanner's name, and BMR's unit (decisions, 18 Oct).
  'InBody', 'kcal',
  // The set table's unit columns.
  'KG', 'LB', 'KM', 'MI',
  // Settings › Language names each language in its own words.
  'English',
};

/// The lifter's own data in the seed, which stays as they typed it.
const liftersOwnWords = {'Push', 'Pull', 'Legs', 'Lifter', 'Test', 'TL'};

/// Every text on screen with an English word outside [keptInArabic], [liftersOwnWords] and
/// [alsoKept] (a test's own data: an imported file's exercise names). Two letters
/// count ("3 of 6 weeks" glued into an Arabic line is English, and so are "of"
/// and "up"), and what a screen reader says counts as text (a [Semantics]
/// label, value or hint, and its custom actions).
List<String> englishOnScreen(WidgetTester tester, {Set<String> alsoKept = const {}}) {
  final word = RegExp(r'[A-Za-z]{2,}');
  final found = <String>{};
  void check(String? text) {
    if (text == null) return;
    for (final m in word.allMatches(text)) {
      if (!keptInArabic.contains(m[0]) && !liftersOwnWords.contains(m[0]) && !alsoKept.contains(m[0])) {
        found.add(text.replaceAll('\n', ' '));
        return;
      }
    }
  }

  for (final e in find.byType(RichText).evaluate()) {
    check((e.widget as RichText).text.toPlainText());
  }
  for (final e in find.byType(EditableText).evaluate()) {
    check((e.widget as EditableText).controller.text);
  }
  for (final e in find.byType(Semantics).evaluate()) {
    final p = (e.widget as Semantics).properties;
    check(p.label);
    check(p.value);
    check(p.hint);
    for (final a in p.customSemanticsActions?.keys ?? const <CustomSemanticsAction>[]) {
      check(a.label);
    }
  }
  return found.toList()..sort();
}

/// Every label, value, hint, tooltip and custom action a screen reader
/// reads with an English word outside [keptInArabic] and [liftersOwnWords]
/// (F219): from two letters, so "of" and "to" in a built phrase are found
/// too. The audit above reads only what is drawn. Needs
/// `tester.ensureSemantics()`.
List<String> englishInSemantics(WidgetTester tester, {Set<String> alsoKept = const {}}) {
  final word = RegExp(r'[A-Za-z]{2,}');
  final found = <String>{};
  void check(String? text) {
    if (text == null || text.isEmpty) return;
    for (final m in word.allMatches(text)) {
      if (!keptInArabic.contains(m[0]) && !liftersOwnWords.contains(m[0]) && !alsoKept.contains(m[0])) {
        found.add(text.replaceAll('\n', ' '));
        return;
      }
    }
  }

  void visit(SemanticsNode node) {
    final d = node.getSemanticsData();
    for (final text in [
      d.label, d.value, d.hint, d.tooltip, d.increasedValue, d.decreasedValue,
      node.hintOverrides?.onTapHint, node.hintOverrides?.onLongPressHint,
    ]) {
      check(text);
    }
    for (final id in d.customSemanticsActionIds ?? const <int>[]) {
      check(CustomSemanticsAction.getAction(id)?.label);
    }
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  final root = tester.binding.renderViews.first.owner?.semanticsOwner?.rootSemanticsNode;
  if (root != null) visit(root);
  return found.toList()..sort();
}
