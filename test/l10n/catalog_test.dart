// The Arabic catalog (P8 l10n): every English string the code passes to tr()
// as a literal, and every noun it counts with plural(), has its Arabic; tr()
// fills its slots in either language; Arabic counts with its dual and its
// 3–10 plural; and the Language setting follows the phone when asked to.
import 'dart:io';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/ar_catalog.dart';
import 'package:workout_tracker/l10n/ar_plurals.dart';
import 'package:workout_tracker/l10n/l10n.dart';

/// Every Dart file under lib/ but the catalog itself.
Iterable<(String, String)> _sources() sync* {
  for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
    final path = f.path.replaceAll(r'\', '/');
    if (!path.endsWith('.dart') || path.contains('lib/l10n/')) continue;
    yield (path, f.readAsStringSync());
  }
}

/// A Dart single-quoted literal's text: escapes undone.
String _unquote(String body) => body.replaceAllMapped(RegExp(r'\\(.)'), (m) => switch (m[1]) {
      'n' => '\n',
      final c => c!,
    });

void main() {
  tearDown(L10n.reset);

  test('every tr() literal has its Arabic', () {
    // In either quotes (tr("Couldn't …")), and a text split over lines in
    // adjacent literals as one.
    final literal = RegExp(r"""\btr\(\s*((?:(?:'(?:[^'\\\n]|\\.)*'|"(?:[^"\\\n]|\\.)*")\s*)+)[,)]""");
    final missing = <String>{};
    for (final (path, source) in _sources()) {
      for (final m in literal.allMatches(source)) {
        final key = _literal.allMatches(m[1]!).map((l) => _unquote(l[1] ?? l[2]!)).join();
        if (!arCatalog.containsKey(key)) missing.add('$path: $key');
      }
    }
    expect(missing, isEmpty,
        reason: 'translate into tool/l10n/ar/extra.json, then python3 tool/l10n/build_catalog.py');
  });

  // English passed into a tr() slot, or shown as a snackbar without tr(),
  // stays English in Arabic ("المجموعة 2 deleted"): the literal check above
  // can't see either. What was there when this check came in is listed in
  // _englishBaseline, which may only shrink.
  test('no English words go into a tr() slot or a snackbar untranslated', () {
    final found = <String>{};
    for (final (path, source) in _sources()) {
      for (final literal in _englishArguments(source)) {
        found.add('$path: $literal');
      }
    }
    final added = found.difference(_englishBaseline);
    expect(added, isEmpty,
        reason: 'pass whole sentences to tr() (or tr() the words), and tr() what a snackbar shows; '
            'add the keys to tool/l10n/ar/extra.json');
    expect(_englishBaseline.difference(found), isEmpty, reason: 'fixed: take it off _englishBaseline');
  });

  // "Discard" is إلغاء in Arabic, as "Cancel" is: a confirm dialog with
  // both would show two buttons alike, so its button names what goes
  // ("Discard changes").
  test("a confirm dialog's button isn't Cancel's Arabic", () {
    final label = RegExp(r"""\btr\(\s*'((?:[^'\\\n]|\\.)*)'""");
    final alike = <String>{};
    for (final (path, source) in _sources()) {
      for (final m in RegExp(r'\bconfirmDialog\(').allMatches(source)) {
        final body = _call(source, m.end - 1);
        final at = body.indexOf('confirmLabel:');
        if (at < 0) continue;
        for (final l in label.allMatches(body.substring(at))) {
          final key = _unquote(l[1]!);
          if (arCatalog[key] == arCatalog['Cancel']) alike.add('$path: $key');
        }
      }
      // A dialog's destructive action too (the library's Keep picking /
      // Discard / Add N): إلغاء there reads as staying.
      for (final m in RegExp(r'\bdialogAction\(').allMatches(source)) {
        final body = _call(source, m.end - 1);
        if (!body.contains('isDestructiveAction: true')) continue;
        for (final l in label.allMatches(body)) {
          final key = _unquote(l[1]!);
          if (arCatalog[key] == arCatalog['Cancel']) alike.add('$path: $key');
        }
      }
    }
    expect(alike, isEmpty, reason: 'give the button its own key, with Arabic other than إلغاء');
  });

  test('every counted noun has its Arabic forms', () {
    final counted = RegExp(r"""\bplural\([^,()]+(?:\([^()]*\))?[^,()]*,\s*'([^']+)'\)""");
    final missing = <String>{
      for (final (path, source) in _sources())
        for (final m in counted.allMatches(source))
          if (!arNouns.containsKey(m[1])) '$path: ${m[1]}',
    };
    expect(missing, isEmpty, reason: 'add them to arNouns in lib/l10n/ar_plurals.dart');
  });

  test('tr() fills its slots, in English and in Arabic', () {
    expect(tr('Rest {0} left', ['1:30']), 'Rest 1:30 left');
    L10n.apply(AppLanguage.arabic);
    expect(tr('Added {0} to your routines.', ['Push']), 'أُضيف Push إلى روتيناتك.');
    expect(tr('Not in the catalog yet'), 'Not in the catalog yet', reason: 'English, never a key');
  });

  test('Arabic counts: one, the dual, 3 to 10, then the singular again', () {
    L10n.apply(AppLanguage.arabic);
    expect(plural(1, 'set'), 'مجموعة واحدة');
    expect(plural(1, 'workout'), 'تمرين واحد');
    expect(plural(2, 'set'), 'مجموعتان');
    expect(plural(3, 'set'), '3 مجموعات');
    expect(plural(10, 'set'), '10 مجموعات');
    expect(plural(11, 'set'), '11 مجموعة');
    expect(plural(103, 'set'), '103 مجموعات');
    L10n.reset();
    expect(plural(1, 'set'), '1 set');
    expect(plural(3, 'set'), '3 sets');
  });

  test("Language: the phone's, English or Arabic", () {
    L10n.apply(AppLanguage.system, device: const Locale('ar', 'EG'));
    expect(L10n.isArabic, isTrue);
    expect(L10n.locale, const Locale('ar'));
    L10n.apply(AppLanguage.system, device: const Locale('en', 'US'));
    expect(L10n.isArabic, isFalse);
    L10n.apply(AppLanguage.english, device: const Locale('ar'));
    expect(L10n.isArabic, isFalse);
    L10n.apply(AppLanguage.arabic, device: const Locale('en'));
    expect(L10n.isArabic, isTrue);
    expect(AppLanguage.fromName('nope'), AppLanguage.system);
  });

  test("lists join with Arabic's comma and و; the Back muscle isn't the Back button", () {
    expect(listAnd(['Squat', 'Row', 'Bench']), 'Squat, Row and Bench');
    expect(trMuscle('Back'), 'Back');
    L10n.apply(AppLanguage.arabic);
    expect(listAnd(['أ', 'ب', 'ج']), 'أ، ب وج');
    expect(listAnd(['أ']), 'أ');
    expect(trMuscle('Back'), 'الظهر');
    expect(trMuscle('Chest'), 'الصدر');
  });
}

/// Words that stay English in Arabic: names, units, the stores'.
const _keptWords = {
  'AGAIN', 'Pro', 'RPE', 'RIR', 'PR', 'PRs', 'kg', 'lb', 'lbs', 'km', 'mi', 'CSV', 'Strong', 'Hevy', 'Apple',
  'Google', 'Play', 'Store', 'App', 'iCloud', 'Drive', 'Health', 'Connect',
};

/// A string literal in either quotes: its text is group 1 or 2.
final _literal = RegExp(r"'((?:[^'\\\n]|\\.)*)'" '|' r'"((?:[^"\\\n]|\\.)*)"');

/// The English string literals in [source] that reach the screen without
/// tr(): in a tr() call's arguments after its text (not themselves a tr(),
/// plural() or DateFormat() argument, nor a map's key: `o['label']`), or
/// as what showSnack, showUndoSnack or an UndoBanner says.
Iterable<String> _englishArguments(String source) sync* {
  final word = RegExp(r'[A-Za-z]{3,}');
  bool english(String text) => word
      .allMatches(text.replaceAll(RegExp(r'\$\{[^}]*\}|\$\w+'), ''))
      .any((m) => !_keptWords.contains(m[0]));
  // The text, split over lines in adjacent literals or not.
  final text = RegExp('(?:(?:${_literal.pattern})\\s*)+');
  for (final m in RegExp(r'\btr\(').allMatches(source)) {
    final body = _call(source, m.end - 1).trimLeft();
    final first = text.matchAsPrefix(body);
    if (first == null) continue;
    final rest = body.substring(first.end);
    for (final l in _literal.allMatches(rest)) {
      final before = rest.substring(0, l.start).trimRight();
      if (before.endsWith('tr(') ||
          before.endsWith('DateFormat(') ||
          RegExp(r'plural\([^,()]+(?:\([^()]*\))?[^,()]*,\s*$').hasMatch(before) ||
          RegExp(r'[\w\])]\[$').hasMatch(before)) {
        continue;
      }
      if (english(l[1] ?? l[2]!)) yield l[0]!;
    }
  }
  for (final m in RegExp(r"\b(?:showUndoSnack|showSnack)\(\s*[A-Za-z_.]+,\s*'((?:[^'\\\n]|\\.)*)'").allMatches(source)) {
    if (english(m[1]!)) yield "'${m[1]}'";
  }
  for (final m in RegExp(r"UndoBanner\([^)]*message:\s*'((?:[^'\\\n]|\\.)*)'").allMatches(source)) {
    if (english(m[1]!)) yield "'${m[1]}'";
  }
}

/// The text inside the brackets that open at [open] in [source]. A quote
/// inside the other kind ("don't") or in a // comment opens no string.
String _call(String source, int open) {
  var depth = 0;
  String? quoted;
  for (var j = open; j < source.length; j++) {
    final c = source[j];
    if (quoted != null) {
      if (c == r'\') {
        j++;
      } else if (c == quoted) {
        quoted = null;
      }
    } else if (c == "'" || c == '"') {
      quoted = c;
    } else if (source.startsWith('//', j)) {
      final end = source.indexOf('\n', j);
      if (end < 0) break;
      j = end;
    } else if ('([{'.contains(c)) {
      depth++;
    } else if (')]}'.contains(c)) {
      depth--;
      if (depth == 0) return source.substring(open + 1, j);
    }
  }
  return '';
}

/// English arguments there when the check came in (F192); fix one, and
/// take it off.
const _englishBaseline = <String>{
  // Keys a backup's counts are looked up by (count('workouts')), never shown.
  r"""lib/screens/backup_screen.dart: 'workouts'""",
  r"""lib/screens/backup_screen.dart: 'routines'""",
};
