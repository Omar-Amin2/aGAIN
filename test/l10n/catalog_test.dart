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
