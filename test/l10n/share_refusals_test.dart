// Why a shared routine can't be added (RoutineShareException.message) is a
// const the catalog test can't see as a tr('literal'); Add a shared routine
// and Ask your AI show it through tr(message). Each refusal has its Arabic.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/ar_catalog.dart';
import 'package:workout_tracker/services/routine_share.dart';

void main() {
  const f = SharedRoutine.format;
  final refusals = {
    'no routine at all': 'I need to know your goal first. How many days a week?',
    'not JSON': '{not json',
    'JSON, but no routine': '{"a": 1}',
    'cut short': '${SharedRoutine.textPrefix}abc.',
    'damaged': '{"format": "$f", "version": 0, "name": "Push", "exercises": []}',
    'newer': '{"format": "$f", "version": 999, "name": "Push", "exercises": []}',
    'too many': List.filled(SharedRoutine.maxRoutines + 1, '${SharedRoutine.textPrefix}abc.').join('\n'),
  };

  for (final MapEntry(:key, :value) in refusals.entries) {
    test('$key: the refusal has its Arabic', () {
      try {
        SharedRoutine.decodeAll(value);
        fail('read as a routine');
      } on RoutineShareException catch (e) {
        expect(arCatalog.containsKey(e.message), isTrue, reason: e.message);
        expect(e.noRoutine, key == 'no routine at all');
      }
    });
  }
}
