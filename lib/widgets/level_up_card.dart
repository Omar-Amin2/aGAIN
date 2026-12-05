/// Levelling up in words (roadmap §4.10): Training settings' readiness line
/// and the summary's one level-up card. The rule's numbers are
/// `LevelAdvisor`'s; every word about them is here.
library;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/experience_level.dart';
import '../screens/training_settings_screen.dart' show LevelChange, confirmLevelSwitch, openTrainingSettings;
import '../services/level_advisor.dart';
import '../services/nudge_queue.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'adaptive.dart';
import 'glass.dart';
import 'next_time_list.dart' show summaryActionStyle;
import '../l10n/l10n.dart';

/// "Leg Press", "Leg Press and Bench Press", "Squat, Row and Bench Press".
String _names(List<String> names) => listAnd(names);

/// "14 workouts in 7 weeks", a whole sentence in either language.
String _pace(LevelReadiness r) => tr('{0} in {1}', [plural(r.workouts, 'workout'), plural(r.weeks, 'week')]);

/// Why [r]'s lifter looks ready for the next level, as a sentence:
/// "14 workouts in 7 weeks, and Leg Press and Bench Press missed their
/// reps 3 workouts in a row." (or "…, and you turned on rest controls and
/// set types yourself."); "45 workouts in 18 weeks, with an RPE on 62% of
/// your sets." [nameOf] names a lift by id.
String levelUpEvidence(LevelReadiness r, {required String Function(String exerciseId) nameOf}) {
  if (r.from != ExperienceLevel.beginner) {
    return tr('{0}, with an RPE on {1}% of your sets.', [_pace(r), (r.rpeShare * 100).round()]);
  }
  if (r.stalledEnough) {
    final lifts = r.stalled.take(3).map(nameOf).toList();
    final more = r.stalled.length - lifts.length;
    final who = more > 0 ? listAnd([...lifts, plural(more, 'more lift')]) : _names(lifts);
    return tr('{0}, and {1} missed their reps {2} workouts in a row.', [_pace(r), who, LevelAdvisor.stallStreak]);
  }
  final controls = [
    for (final f in r.controls) f.title.toLowerCase(),
    if (r.ratesInRpe) tr('RPE ratings'),
  ];
  return tr('{0}, and you turned on {1} yourself.', [_pace(r), _names(controls)]);
}

/// Training settings' readiness line (§4.9, §4.10), for every level but
/// Advanced: "Ready for Intermediate: …" with [levelUpEvidence], or how
/// far there is to go, "Toward Intermediate: 3 of 6 weeks · 8 of 12
/// workouts · 1 of 2 lifts stalled".
String levelReadinessLine(LevelReadiness r, {required String Function(String exerciseId) nameOf}) {
  if (r.ready) return tr('Ready for {0}: {1}', [r.to.label, levelUpEvidence(r, nameOf: nameOf)]);
  final parts = [
    if (r.weeks < r.weeksNeeded) tr('{0} of {1}', [r.weeks, plural(r.weeksNeeded, 'week')]),
    if (r.workouts < r.workoutsNeeded) tr('{0} of {1}', [r.workouts, plural(r.workoutsNeeded, 'workout')]),
    if (!r.signalMet)
      r.from == ExperienceLevel.beginner
          ? tr('{0} of {1} lifts stalled', [r.stalled.length, LevelAdvisor.stalledLifts])
          : r.workingSets == 0
              ? tr('no sets in the last 4 weeks')
              : tr('RPE on {0} of {1} in 4 weeks (half needed)', [r.rpeSets, plural(r.workingSets, 'set')]),
  ];
  return tr('Toward {0}: {1}', [r.to.label, parts.join(' · ')]);
}

/// What the rule asks, under the line.
String levelRuleText(LevelReadiness r) => r.from == ExperienceLevel.beginner
    ? tr('{0} fits after {1} weeks and {2} workouts, once {3} lifts stall (short of their reps {4} workouts in a row) or you turn on {5} of its controls. You switch when you want; it never happens by itself.', [r.to.label, LevelAdvisor.beginnerWeeks, LevelAdvisor.beginnerWorkouts, LevelAdvisor.stalledLifts, LevelAdvisor.stallStreak, LevelAdvisor.manualControls])
    : tr('{0} fits after {1} weeks and {2} workouts, once half your sets in the last 4 weeks have an RPE. You switch when you want; it never happens by itself.', [r.to.label, LevelAdvisor.intermediateWeeks, LevelAdvisor.intermediateWorkouts]);

/// The summary's level-up card (`Nudge.levelUp`, §4.10): why the lifter
/// looks ready, what the next level shows, and [Not now] (no card for 28
/// days) or [Preview & switch] (Training settings' switch sheet, so
/// nothing changes before they confirm). The summary decides whether it
/// shows (`LevelAdvisor.mayPrompt` and NudgeQueue's caps); the card
/// records that it did.
class LevelUpCard extends StatefulWidget {
  const LevelUpCard({super.key, required this.readiness, required this.nameOf});

  final LevelReadiness readiness;
  final String Function(String exerciseId) nameOf;

  @override
  State<LevelUpCard> createState() => _LevelUpCardState();
}

enum _LevelUpState { open, switching, snoozed, switched }

class _LevelUpCardState extends State<LevelUpCard> {
  _LevelUpState _state = _LevelUpState.open;

  @override
  void initState() {
    super.initState();
    final training = context.read<TrainingProfile>();
    final nudges = context.read<SettingsController>().nudges;
    final from = widget.readiness.from;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await training.recordLevelUpShown(from, clock.now());
        await nudges.recordShown(NudgeScreen.workoutSummary, Nudge.levelUp);
      } catch (e) {
        debugPrint('Couldn\'t record the level-up card: $e');
      }
    });
  }

  Future<void> _notNow() async {
    setState(() => _state = _LevelUpState.snoozed);
    try {
      await context.read<TrainingProfile>().snoozeLevelUp(clock.now().add(LevelAdvisor.notNow));
    } catch (e) {
      debugPrint('Couldn\'t snooze the level-up card: $e');
    }
  }

  Future<void> _preview() async {
    setState(() => _state = _LevelUpState.switching);
    final switched = await confirmLevelSwitch(context, widget.readiness.to);
    if (!mounted) return;
    setState(() => _state = switched ? _LevelUpState.switched : _LevelUpState.open);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final r = widget.readiness;
    // Switched: the switch's own snackbar says so, and the card has done
    // its job.
    if (_state == _LevelUpState.switched) return const SizedBox.shrink();
    if (_state == _LevelUpState.snoozed) {
      // Training settings is one tap away, not a path to find (it sits
      // under Settings › Workout since the 13 Oct regroup).
      return GlassPanel(
        radius: AppRadii.md,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.schedule_rounded, color: p.textSecondary),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      tr('Not now, then. Turn {0} features on or off any time in Settings › Workout.', [r.to.label]),
                      style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: AdaptiveTextButton(
                label: tr('Open Workout settings'),
                onPressed: () => openTrainingSettings(context),
              ),
            ),
          ],
        ),
      );
    }
    final training = context.read<TrainingProfile>();
    final shown = LevelChange.between(r.from, r.to, overrides: training.overrides).shown;
    final adds = shown.isEmpty
        ? tr('See what changes before you switch.')
        : tr('{0} adds {1}.', [r.to.label, _names([for (final f in shown) f.shortName])]);
    final busy = _state == _LevelUpState.switching;
    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ExcludeSemantics(child: Icon(Icons.trending_up_rounded, color: p.accentText)),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    tr('Ready for {0}?', [r.to.label]),
                    style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700, fontSize: 17),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(levelUpEvidence(r, nameOf: widget.nameOf), style: TextStyle(color: p.textSecondary)),
          const SizedBox(height: AppSpacing.xs),
          Text(
            tr('{0} Your routines and history don\'t change.', [adds]),
            style: TextStyle(color: p.textSecondary),
          ),
          const SizedBox(height: AppSpacing.sm),
          OverflowBar(
            alignment: MainAxisAlignment.end,
            spacing: AppSpacing.sm,
            overflowSpacing: AppSpacing.sm,
            overflowAlignment: OverflowBarAlignment.end,
            children: [
              TextButton(
                onPressed: busy ? null : _notNow,
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: Text(tr('Not now'), style: TextStyle(color: p.textSecondary)),
              ),
              FilledButton.tonal(
                onPressed: busy ? null : _preview,
                style: summaryActionStyle(p),
                child: Text(tr('Preview & switch'), style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
