// Stored and matched values stay English in Arabic (P8 l10n): equipment and
// muscle groups are keys, and only what is shown is translated.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/training_limits.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/utils/units.dart';

void main() {
  tearDown(L10n.reset);

  test('the bar weighs the same in Arabic', () {
    final kg = TrainingLimits.barWeight(WeightUnit.kg);
    final lb = TrainingLimits.barWeight(WeightUnit.lb);
    L10n.apply(AppLanguage.arabic);
    expect(TrainingLimits.barWeight(WeightUnit.kg), kg);
    expect(TrainingLimits.barWeight(WeightUnit.lb), lb);
    expect(kg, 20);
  });

  test('no stored key is passed through tr() in data, state or config code', () {
    // Anything matched against the database (equipment, muscle groups) must
    // be the English key; tr() belongs where it is shown.
    final key = RegExp(r"tr\('(Barbell|Dumbbell|Machine|Cable|Kettlebell|Band|EZ bar|Other|Chest|Legs|"
        r"Shoulders|Arms|Core)'\)");
    for (final dir in ['lib/config', 'lib/services', 'lib/state', 'lib/models', 'lib/db', 'lib/data']) {
      for (final f in Directory(dir).listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart')) continue;
        expect(key.hasMatch(f.readAsStringSync()), isFalse, reason: f.path);
      }
    }
  });

  test("no shown word is compared with English: relativeDay() is Arabic in Arabic (F176)", () {
    // "day == 'Today'" was never true in Arabic, so every workout read
    // "started today"; compare dates (calendarDaysBetween) instead.
    final compare = RegExp(r"==\s*'(Today|Yesterday|Tomorrow)'|'(Today|Yesterday|Tomorrow)'\s*==");
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart') || f.path.contains('lib/l10n/')) continue;
      expect(compare.hasMatch(f.readAsStringSync()), isFalse, reason: f.path);
    }
  });
}
