// What the Arabic screen audits share: the English words that may stay on an
// Arabic screen (names, units, formats, the lifter's own data) and a reader
// for every text on screen that has any other English word.
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Words that stay as they are in Arabic: names, units and formats.
const keptInArabic = {
  'aGAIN', 'Pro', 'RPE', 'RIR', 'PR', 'PRs', 'kg', 'lb', 'lbs', 'km', 'mi', 'CSV', 'Strong', 'Hevy',
  'ChatGPT', 'Claude', 'Gemini', 'MCP', 'PHUL', 'GZCLP', 'Insights', 'EZ', 'iOS', 'Android',
  'Google', 'Apple', 'Dynamic', 'Island', 'Live', 'Activity', 'Health', 'Connect', 'iCloud',
  'Drive', 'Samsung', 'Xiaomi', 'Oppo', 'Realme', 'Tecno', 'Infinix', 'itel', 'Phone', 'Master',
  'Wear', 'Play', 'JSON', 'Firebase', 'Gmail', 'max', 'RM', 'PRO', 'wtroutine',
  // The set table's unit columns.
  'KG', 'LB', 'KM', 'MI',
  // Settings › Language names each language in its own words.
  'English',
};

/// The lifter's own data in the seed, which stays as they typed it.
const liftersOwnWords = {'Push', 'Pull', 'Legs', 'Lifter', 'Test', 'TL'};

/// Every text on screen with an English word outside [keptInArabic] and [liftersOwnWords]:
/// two letters are a word too ("of", "up"), and what a screen reader says
/// counts as text (a [Semantics] label, value or hint, and its custom
/// actions).
List<String> englishOnScreen(WidgetTester tester) {
  final word = RegExp(r'[A-Za-z]{2,}');
  final found = <String>{};
  void check(String? text) {
    if (text == null) return;
    for (final m in word.allMatches(text)) {
      if (!keptInArabic.contains(m[0]) && !liftersOwnWords.contains(m[0])) {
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

