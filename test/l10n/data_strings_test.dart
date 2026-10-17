// The words that live in lib/data and reach the screen through tr(value),
// not a tr('literal') the catalog test can see: onboarding's questions, the
// effort guide, the set types, the summary's bands and the reps sheet's
// schemes. Each has its Arabic (owner, 13 Oct: onboarding showed in English
// to an Arabic lifter).
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/data/onboarding_questions.dart';
import 'package:workout_tracker/data/rep_presets.dart';
import 'package:workout_tracker/data/rpe_guide.dart';
import 'package:workout_tracker/data/set_type_guide.dart';
import 'package:workout_tracker/data/summary_bands.dart';
import 'package:workout_tracker/l10n/ar_catalog.dart';
import 'package:workout_tracker/services/live_activity_service.dart';
import 'package:workout_tracker/services/rest_action_bridge.dart';

void main() {
  final shown = <String, List<String>>{
    'onboarding': [
      for (final q in onboardingQuestions) ...[
        q['title']! as String,
        q['detail']! as String,
        for (final a in (q['answers']! as List).cast<Map<String, Object>>())
          if (q['kind'] != 'chips') ...[a['label']! as String, ?a['detail'] as String?],
      ],
      kBeginnerRotationNote,
    ],
    'effort guide': [
      for (final r in rpeGuide) r['meaning']! as String,
      for (final r in simpleEffortGuide) ...[r['label']! as String, r['meaning']! as String],
      ...effortGuideIntro.values,
    ],
    'set types': [
      for (final r in setTypeGuide) ...[r['title']! as String, r['help']! as String],
    ],
    'summary bands': [for (final b in summaryBands) b['label']! as String],
    // The lock screen's buttons (±15 read the same in either language) and
    // the iOS card's own words, shown through tr(label).
    'lock screen': [
      for (final k in RestActionKind.values)
        if (!k.label.contains('15')) k.label,
      ...WorkoutCardWords.english.values,
    ],
    "the reps sheet's schemes": [for (final s in repSchemes) s.detail],
  };

  for (final MapEntry(:key, :value) in shown.entries) {
    test('$key: every line has its Arabic', () {
      expect([for (final s in value) if (!arCatalog.containsKey(s)) s], isEmpty);
    });
  }
}
