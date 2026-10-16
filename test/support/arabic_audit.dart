// What the Arabic screen audits share: the English words that may stay on an
// Arabic screen (names, units, formats, the lifter's own data) and a reader
// for every text on screen that has any other English word.
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Words that stay as they are in Arabic: names, units and formats.
const keptInArabic = {
  'aGAIN', 'Pro', 'RPE', 'RIR', 'PR', 'PRs', 'kg', 'lb', 'lbs', 'km', 'mi', 'CSV', 'Strong', 'Hevy',
  'ChatGPT', 'Claude', 'Gemini', 'MCP', 'PHUL', 'GZCLP', 'Insights', 'EZ', 'iOS', 'Android',
  'Google', 'Apple', 'Dynamic', 'Island', 'Live', 'Activity', 'Health', 'Connect', 'iCloud',
  'Drive', 'Samsung', 'Xiaomi', 'Oppo', 'Realme', 'Tecno', 'Infinix', 'itel', 'Phone', 'Master',
  'Wear', 'Play', 'JSON', 'Firebase', 'Gmail', 'max', 'RM', 'PRO', 'wtroutine', 'wtbackup',
  // Settings › Language names each language in its own words.
  'English',
};

/// The lifter's own data in the seed, which stays as they typed it.
const liftersOwnWords = {'Push', 'Pull', 'Legs', 'Lifter', 'Test'};

/// Every text on screen with an English word outside [keptInArabic], [liftersOwnWords] and
/// [alsoKept] (a test's own data: an imported file's exercise names).
List<String> englishOnScreen(WidgetTester tester, {Set<String> alsoKept = const {}}) {
  final word = RegExp(r'[A-Za-z]{3,}');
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
  return found.toList()..sort();
}

/// What a screen reader hears with an English word outside [keptInArabic], [liftersOwnWords] and
/// [alsoKept]: every node's label, value, hint and custom actions, which [englishOnScreen] can't see.
/// Needs `tester.ensureSemantics()`.
List<String> englishSpoken({Set<String> alsoKept = const {}}) {
  final word = RegExp(r'[A-Za-z]{3,}');
  final found = <String>{};
  void check(String text) {
    if (word.allMatches(text).any((m) =>
        !keptInArabic.contains(m[0]) && !liftersOwnWords.contains(m[0]) && !alsoKept.contains(m[0]))) {
      found.add(text.replaceAll('\n', ' '));
    }
  }

  for (final node in find.semantics.byPredicate((_) => true).evaluate()) {
    final data = node.getSemanticsData();
    for (final text in [data.label, data.value, data.hint, data.tooltip]) {
      check(text);
    }
    for (final id in data.customSemanticsActionIds ?? const <int>[]) {
      check(CustomSemanticsAction.getAction(id)?.label ?? '');
    }
  }
  return found.toList()..sort();
}

