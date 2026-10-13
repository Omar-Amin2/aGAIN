// The exercise text in Arabic (owner, 13 Oct: "the exercises tips are not
// translated"): every form cue and every translated how-to step has one
// Arabic line for each English line, the Arabic shows when the app is in
// Arabic, and a custom exercise keeps the lifter's own words.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/data/form_cues.dart';
import 'package:workout_tracker/l10n/ar_exercises.dart';
import 'package:workout_tracker/l10n/ar_form_cues.dart';
import 'package:workout_tracker/l10n/ar_instructions.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/exercise.dart';

/// The library's English steps by id (seeds and the dataset).
Map<String, List<String>> _englishSteps() {
  final d = jsonDecode(File('assets/data/exercises.json').readAsStringSync()) as Map<String, dynamic>;
  List<String> steps(Object? v) => [for (final s in (v as List?) ?? const []) s as String];
  return {
    for (final MapEntry(:key, :value) in (d['seeds'] as Map<String, dynamic>).entries)
      key: steps((value as Map)['instructions']),
    for (final e in d['exercises'] as List) (e as Map)['id'] as String: steps(e['instructions']),
  };
}

final _arabicLetter = RegExp(r'[؀-ۿ]');

void main() {
  tearDown(L10n.reset);

  test('every exercise with form cues has them in Arabic, line for line', () {
    expect(arFormCues.keys.toSet(), FormCues.byExercise.keys.toSet());
    for (final MapEntry(:key, :value) in FormCues.byExercise.entries) {
      expect(arFormCues[key], hasLength(value.length), reason: key);
      for (final line in arFormCues[key]!) {
        expect(line, matches(_arabicLetter), reason: key);
      }
    }
  });

  test('the translated how-to steps match the English ones, step for step', () {
    final english = _englishSteps();
    for (final MapEntry(:key, :value) in arInstructions.entries) {
      expect(english.containsKey(key), isTrue, reason: '$key is not in the library');
      expect(value, hasLength(english[key]!.length), reason: key);
      for (final step in value) {
        expect(step, matches(_arabicLetter), reason: key);
      }
    }
  });

  test('every exercise with an Arabic name has its steps in Arabic', () {
    final english = _englishSteps();
    for (final id in arExerciseNames.keys) {
      if (english[id]?.isNotEmpty ?? false) expect(arInstructions.containsKey(id), isTrue, reason: id);
    }
  });

  test('in Arabic, the tips and the steps show in Arabic; in English, as stored', () {
    const bench = Exercise(
      id: 'seed-bench-press',
      name: 'Barbell Bench Press',
      muscleGroup: 'Chest',
      equipmentType: 'Barbell',
      instructions: ['Lie back on a flat bench.'],
    );
    expect(FormCues.tipsFor(bench.id).first, startsWith('Lower the bar'));
    expect(bench.displayInstructions, bench.instructions);

    L10n.apply(AppLanguage.arabic);
    expect(FormCues.tipsFor(bench.id).first, matches(_arabicLetter));
    expect(FormCues.cueFor(bench.id), FormCues.tipsFor(bench.id).first);
    expect(bench.displayInstructions, arInstructions[bench.id]);
  });

  test('a custom exercise keeps the lifter\'s own steps in Arabic', () {
    L10n.apply(AppLanguage.arabic);
    const mine = Exercise(
      id: 'seed-bench-press',
      name: 'My press',
      muscleGroup: 'Chest',
      equipmentType: 'Barbell',
      isCustom: true,
      instructions: ['My own words'],
    );
    expect(mine.displayInstructions, ['My own words']);
  });
}
