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
    if (!f.path.endsWith('.dart') || f.path.contains('lib/l10n/')) continue;
    yield (f.path, f.readAsStringSync());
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
    final literal = RegExp(r"""\btr\(\s*'((?:[^'\\\n]|\\.)*)'\s*[,)]""");
    final missing = <String>{};
    for (final (path, source) in _sources()) {
      for (final m in literal.allMatches(source)) {
        final key = _unquote(m[1]!);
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
  'aGAIN', 'Pro', 'RPE', 'RIR', 'PR', 'PRs', 'kg', 'lb', 'lbs', 'km', 'mi', 'CSV', 'Strong', 'Hevy', 'Apple',
  'Google', 'Play', 'Store', 'App', 'iCloud', 'Drive', 'Health', 'Connect',
};

final _literal = RegExp(r"'((?:[^'\\\n]|\\.)*)'");

/// The English string literals in [source] that reach the screen without
/// tr(): in a tr() call's arguments after its text (not themselves a tr(),
/// plural() or DateFormat() argument), or as what showSnack, showUndoSnack
/// or an UndoBanner says.
Iterable<String> _englishArguments(String source) sync* {
  final word = RegExp(r'[A-Za-z]{3,}');
  bool english(String text) => word
      .allMatches(text.replaceAll(RegExp(r'\$\{[^}]*\}|\$\w+'), ''))
      .any((m) => !_keptWords.contains(m[0]));
  for (final m in RegExp(r'\btr\(').allMatches(source)) {
    final body = _call(source, m.end - 1).trimLeft();
    final first = _literal.matchAsPrefix(body);
    if (first == null) continue;
    final rest = body.substring(first.end);
    for (final l in _literal.allMatches(rest)) {
      final before = rest.substring(0, l.start).trimRight();
      if (before.endsWith('tr(') ||
          before.endsWith('DateFormat(') ||
          RegExp(r'plural\([^,()]+,\s*$').hasMatch(before)) {
        continue;
      }
      if (english(l[1]!)) yield l[0]!;
    }
  }
  for (final m in RegExp(r"\b(?:showUndoSnack|showSnack)\(\s*[A-Za-z_.]+,\s*'((?:[^'\\\n]|\\.)*)'").allMatches(source)) {
    if (english(m[1]!)) yield "'${m[1]}'";
  }
  for (final m in RegExp(r"UndoBanner\([^)]*message:\s*'((?:[^'\\\n]|\\.)*)'").allMatches(source)) {
    if (english(m[1]!)) yield "'${m[1]}'";
  }
}

/// The text inside the brackets that open at [open] in [source].
String _call(String source, int open) {
  var depth = 0;
  var quoted = false;
  for (var j = open; j < source.length; j++) {
    final c = source[j];
    if (quoted) {
      if (c == r'\') {
        j++;
      } else if (c == "'") {
        quoted = false;
      }
    } else if (c == "'") {
      quoted = true;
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
  r"""lib/state/live_workout.dart: '1 set'""",
  r"""lib/state/live_workout.dart: '$logged sets'""",
  r"""lib/state/account_controller.dart: 'This email'""",
  r"""lib/utils/date_grouping.dart: 'MMM d'""",
  r"""lib/utils/date_grouping.dart: 'MMM d, y'""",
  r"""lib/screens/insights_plus_screen.dart: 'while you keep training it.'""",
  r"""lib/screens/insights_plus_screen.dart: 'an RPE count as logged.'""",
  r"""lib/screens/home_screen.dart: ', goal met'""",
  r"""lib/screens/account_screen.dart: 'the App Store'""",
  r"""lib/screens/account_screen.dart: 't" : "haven'""",
  r"""lib/screens/account_screen.dart: 'it has'""",
  r"""lib/screens/account_screen.dart: 'they have'""",
  r"""lib/screens/active_session_screen.dart: ', paused'""",
  r"""lib/screens/program_editor_screen.dart: ' Up next: $first.'""",
  r"""lib/screens/progress_photos_screen.dart: ', file missing'""",
  r"""lib/screens/training_settings_screen.dart: 'workout'""",
  // A plural() noun (Arabic forms in arNouns) the scan can't tell apart.
  r"""lib/screens/trends_screen.dart: 'workout'""",
  r"""lib/screens/pro_screen.dart: 'Google account'""",
  r"""lib/screens/backup_screen.dart: 'workouts'""",
  r"""lib/screens/backup_screen.dart: 'workout'""",
  r"""lib/screens/backup_screen.dart: 'routines'""",
  r"""lib/screens/backup_screen.dart: 'routine'""",
  r"""lib/screens/import/workout_import_screen.dart: 'the file'""",
  r"""lib/screens/import/workout_import_screen.dart: 'matched'""",
  r"""lib/screens/import/workout_import_screen.dart: 'needs a check'""",
  r"""lib/screens/import/workout_import_screen.dart: 'new exercise'""",
  r"""lib/screens/onboarding/onboarding_question_page.dart: 'label'""",
  r"""lib/widgets/measurement_sheet.dart: ', the same day'""",
  r"""lib/widgets/barbell.dart: ', plus ${formatPlateWeight(load.unloadable)} ${unit.label} in micro plates'""",
  r"""lib/widgets/sync_widgets.dart: 'Nothing waiting'""",
  r"""lib/widgets/routine_share_sheets.dart: 'them'""",
  r"""lib/widgets/effort_picker.dart: '4 or more'""",
  r"""lib/widgets/workout_bar.dart: 'Yesterday'""",
  r"""lib/widgets/workout_bar.dart: 'yesterday'""",
  r"""lib/widgets/workout_bar.dart: ', paused'""",
  r"""lib/widgets/suggestion_chip.dart: 'a week'""",
  r"""lib/widgets/suggestion_chip.dart: '$weeks weeks'""",
  r"""lib/widgets/suggestion_chip.dart: 'with more help'""",
  r"""lib/widgets/suggestion_chip.dart: 'to finish all $target.'""",
  r"""lib/widgets/suggestion_chip.dart: 'less help'""",
  r"""lib/widgets/suggestion_chip.dart: 'to try again.'""",
  r"""lib/widgets/suggestion_chip.dart: 'Down'""",
  r"""lib/widgets/suggestion_chip.dart: 'the next move'""",
  r"""lib/widgets/suggestion_chip.dart: 'you get $step more help'""",
  r"""lib/widgets/suggestion_chip.dart: 'it comes down about 10%'""",
  r"""lib/widgets/suggestion_chip.dart: 'help'""",
  r"""lib/widgets/suggestion_chip.dart: 'weight'""",
  r"""lib/widgets/suggestion_chip.dart: 'takes help off'""",
  r"""lib/widgets/suggestion_chip.dart: 'adds weight'""",
  r"""lib/widgets/suggestion_chip.dart: 'adds $step of help'""",
  r"""lib/widgets/suggestion_chip.dart: 'takes $step off'""",
  r"""lib/widgets/session/exercise_card.dart: 'another exercise'""",
  r"""lib/widgets/session/pr_toast.dart: 'miles'""",
  r"""lib/widgets/session/pr_toast.dart: 'kilometers'""",
  r"""lib/widgets/session/duration_sheet.dart: ', paused'""",
  r"""lib/widgets/session/set_labels.dart: '4 or more'""",
  r"""lib/widgets/routine_builder/routine_exercise_card.dart: 'Hide'""",
  r"""lib/widgets/routine_builder/routine_exercise_card.dart: 'Show'""",
  r"""lib/widgets/routine_builder/routine_exercise_card.dart: '$name, normal'""",
  r"""lib/widgets/routine_builder/routine_rest.dart: 'Same as sets'""",
};
