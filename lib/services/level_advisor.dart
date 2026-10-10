/// Levelling up (roadmap §4.10, P5b): a simple rule for when a lifter looks
/// ready for the next level, and when the workout summary may say so. Pure:
/// the history, the routines and the profile's state are passed in and
/// nothing is stored, so editing history recomputes it (§4.11).
///
/// - **Beginner → Intermediate:** at least 6 weeks at the level and 12
///   finished workouts, and either 2 lifts that missed their reps 3
///   workouts in a row in the last 6 weeks ([ProgressionService.missStreak],
///   the count that deloads) or 2 Intermediate controls turned on by hand.
/// - **Intermediate → Advanced:** at least 16 weeks and 40 workouts, and an
///   RPE on at least half the working sets of the last 4 weeks.
/// - **Advanced** has no next level: no readiness and no card.
///
/// Where the levels doc (§10) differs (a 0–100 score, 3 prompts), the
/// roadmap's simple rule and its 2 prompts per transition are followed.
/// The rule's numbers are typed here and worded in widgets
/// (`widgets/level_up_card.dart`).
library;

import 'dart:math' as math;

import '../config/level_presets.dart';
import '../models/experience_level.dart';
import '../models/feature.dart';
import '../models/routine_exercise.dart';
import '../models/set_entry.dart';
import '../models/workout_session.dart';
import '../state/training_profile.dart';
import 'progression_service.dart';

/// How close a lifter is to the next level, with the numbers the rule went
/// by ([LevelAdvisor.evaluate]).
class LevelReadiness {
  const LevelReadiness({
    required this.from,
    required this.to,
    required this.since,
    required this.weeks,
    required this.workouts,
    this.stalled = const [],
    this.controls = const [],
    this.ratesInRpe = false,
    this.workingSets = 0,
    this.rpeSets = 0,
  });

  /// The lifter's level, and the one after it.
  final ExperienceLevel from;
  final ExperienceLevel to;

  /// When the time at [from] is counted from: `levelSetAt`, else when the
  /// lifter was onboarded, else their first workout.
  final DateTime since;

  /// Whole weeks at [from], and finished workouts since [since].
  final int weeks;
  final int workouts;

  /// Beginner: the lifts (exercise ids, in routine order) that missed their
  /// reps [LevelAdvisor.stallStreak] workouts in a row within the last 6
  /// weeks.
  final List<String> stalled;

  /// Beginner: Intermediate's controls the lifter turned on by hand.
  final List<Feature> controls;

  /// Beginner: the lifter picked RPE or RIR to rate sets, Intermediate's
  /// scale (one more control turned on by hand).
  final bool ratesInRpe;

  /// Intermediate: working sets of the last 4 weeks, and how many had an
  /// RPE (RIR is stored as one).
  final int workingSets;
  final int rpeSets;

  int get weeksNeeded =>
      from == ExperienceLevel.beginner ? LevelAdvisor.beginnerWeeks : LevelAdvisor.intermediateWeeks;

  int get workoutsNeeded =>
      from == ExperienceLevel.beginner ? LevelAdvisor.beginnerWorkouts : LevelAdvisor.intermediateWorkouts;

  /// [controls] and [ratesInRpe] counted together.
  int get controlsOn => controls.length + (ratesInRpe ? 1 : 0);

  /// The share of [workingSets] with an RPE, 0 with none.
  double get rpeShare => workingSets == 0 ? 0 : rpeSets / workingSets;

  /// Long enough at the level, with enough workouts.
  bool get floorsMet => weeks >= weeksNeeded && workouts >= workoutsNeeded;

  /// Beginner: enough lifts stalled ([stalledEnough]) or enough controls
  /// on ([controlsEnough]). Intermediate: RPE on enough sets.
  bool get signalMet => from == ExperienceLevel.beginner
      ? stalledEnough || controlsEnough
      : rpeShare >= LevelAdvisor.rpeShareNeeded - 1e-9;

  bool get stalledEnough => stalled.length >= LevelAdvisor.stalledLifts;
  bool get controlsEnough => controlsOn >= LevelAdvisor.manualControls;

  /// The rule holds: the floors and the signal.
  bool get ready => floorsMet && signalMet;

  @override
  String toString() => 'LevelReadiness(${from.name} → ${to.name}${ready ? ', ready' : ''}: '
      '$weeks/$weeksNeeded wk, $workouts/$workoutsNeeded workouts, stalled $stalled, '
      'controls $controlsOn, RPE $rpeSets/$workingSets)';
}

/// What the level-up card has done so far (`TrainingProfile`'s
/// `levelUp.*`), for the level the lifter is at.
class LevelUpState {
  const LevelUpState({this.lastShownAt, this.snoozedUntil, this.shownCount = 0, this.switchedDownAt});

  final DateTime? lastShownAt;
  final DateTime? snoozedUntil;

  /// How many times the card offered to move up from this level.
  final int shownCount;

  /// The lifter's last switch down a level, if they haven't switched up
  /// since.
  final DateTime? switchedDownAt;
}

/// The level-up rule (roadmap §4.10) and when its card may show.
abstract final class LevelAdvisor {
  /// Beginner → Intermediate.
  static const beginnerWeeks = 6;
  static const beginnerWorkouts = 12;

  /// A lift is stalled after this many misses in a row
  /// ([ProgressionService.missesToDeload], the same count that deloads)...
  static const stallStreak = ProgressionService.missesToDeload;

  /// ...within this many days.
  static const stallWindowDays = 42;
  static const stalledLifts = 2;
  static const manualControls = 2;

  /// Intermediate → Advanced.
  static const intermediateWeeks = 16;
  static const intermediateWorkouts = 40;
  static const rpeWindowDays = 28;
  static const rpeShareNeeded = 0.5;

  /// The card (§4.10 "Where it shows"): not in the first week at a level,
  /// two weeks apart at least, "Not now" for four weeks, twice per level at
  /// most, and not for eight weeks after a switch down.
  static const firstPromptAfter = Duration(days: 7);
  static const promptSpacing = Duration(days: 14);
  static const notNow = Duration(days: 28);
  static const maxPrompts = 2;
  static const quietAfterSwitchDown = Duration(days: 56);

  /// How ready a lifter at [level] is for the next one, as of [now]; null
  /// for Advanced. [sessions] are the finished workouts, newest first
  /// (`HistoryStore.sessions`), with their sets in [setsBySession];
  /// [items] are the routines' exercises, whose targets say what a miss is.
  /// [since] is when the level was set (`levelSetAt`, or when onboarded);
  /// without one the time is counted from the first workout.
  /// [overrides] and [chosenEffortScale] are the lifter's own settings
  /// (`TrainingProfile.overrides`, `chosenEffortScale`).
  static LevelReadiness? evaluate({
    required ExperienceLevel level,
    required DateTime? since,
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    required Iterable<RoutineExercise> items,
    Map<Feature, bool> overrides = const {},
    EffortScale? chosenEffortScale,
    required DateTime now,
  }) {
    final to = switch (level) {
      ExperienceLevel.beginner => ExperienceLevel.intermediate,
      ExperienceLevel.intermediate => ExperienceLevel.advanced,
      ExperienceLevel.advanced => null,
    };
    if (to == null) return null;
    final start = since ?? (sessions.isEmpty ? now : sessions.last.date);
    final weeks = math.max(0, _days(start, now)) ~/ 7;
    final workouts = sessions.where((s) => !s.date.isBefore(start)).length;
    if (level == ExperienceLevel.beginner) {
      return LevelReadiness(
        from: level,
        to: to,
        since: start,
        weeks: weeks,
        workouts: workouts,
        stalled: stalledExercises(sessions: sessions, setsBySession: setsBySession, items: items, now: now),
        controls: intermediateControls(overrides),
        ratesInRpe: chosenEffortScale == EffortScale.rpe || chosenEffortScale == EffortScale.rir,
      );
    }
    final from = now.subtract(const Duration(days: rpeWindowDays));
    var working = 0;
    var rated = 0;
    for (final s in sessions) {
      if (s.date.isBefore(from)) break;
      for (final e in setsBySession[s.id] ?? const <SetEntry>[]) {
        if (!e.setType.countsTowardTarget) continue;
        working++;
        if (e.rpe != null) rated++;
      }
    }
    return LevelReadiness(
      from: level,
      to: to,
      since: start,
      weeks: weeks,
      workouts: workouts,
      workingSets: working,
      rpeSets: rated,
    );
  }

  /// Whether the summary may show the level-up card for [r] now (§4.10):
  /// the rule holds, a week has passed at the level, two since the last
  /// card, "Not now" has run out, the card has shown fewer than
  /// [maxPrompts] times for this level, and the lifter didn't switch down
  /// in the last eight weeks. NudgeQueue's caps still apply after this.
  static bool mayPrompt(LevelReadiness r, LevelUpState state, {required DateTime now}) {
    if (!r.ready) return false;
    if (now.isBefore(r.since.add(firstPromptAfter))) return false;
    if (state.lastShownAt case final last? when now.isBefore(last.add(promptSpacing))) return false;
    if (state.snoozedUntil case final until? when now.isBefore(until)) return false;
    if (state.shownCount >= maxPrompts) return false;
    if (state.switchedDownAt case final down? when now.isBefore(down.add(quietAfterSwitchDown))) {
      return false;
    }
    return true;
  }

  /// The controls Intermediate shows and Beginner doesn't that [overrides]
  /// turn on, in [Feature] order.
  static List<Feature> intermediateControls(Map<Feature, bool> overrides) => [
        for (final f in Feature.values)
          if (overrides[f] == true &&
              !LevelPresets.isOn(ExperienceLevel.beginner, f) &&
              LevelPresets.isOn(ExperienceLevel.intermediate, f))
            f,
      ];

  /// The routine lifts ([items], each exercise once, in their order) that
  /// missed their reps [stallStreak] or more workouts in a row in the last
  /// [stallWindowDays] days: a streak that ended in a deload counts too, as
  /// the stall it was. A lift in several routines is measured against each
  /// one's targets.
  static List<String> stalledExercises({
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    required Iterable<RoutineExercise> items,
    required DateTime now,
  }) {
    final from = now.subtract(const Duration(days: stallWindowDays));
    // Each exercise's sets in the window, newest workout first.
    final byExercise = <String, List<SetEntry>>{};
    for (final s in sessions) {
      if (s.date.isBefore(from)) break;
      for (final e in setsBySession[s.id] ?? const <SetEntry>[]) {
        byExercise.putIfAbsent(e.exerciseId, () => []).add(e);
      }
    }
    final read = <String, List<ProgressionSession>>{};
    final stalled = <String>{};
    for (final item in items) {
      if (stalled.contains(item.exerciseId) || item.targetSets <= 0 || item.targetReps <= 0) continue;
      final sets = byExercise[item.exerciseId];
      if (sets == null) continue;
      final workouts = read.putIfAbsent(item.exerciseId, () => ProgressionService.sessionsFrom(sets));
      if (longestMissStreak(workouts, sets: item.targetSets, reps: item.targetReps) >= stallStreak) {
        stalled.add(item.exerciseId);
      }
    }
    return stalled.toList();
  }

  /// The longest run of misses in [sessions] (newest first): the most
  /// [ProgressionService.missStreak] counts from any one of them back.
  static int longestMissStreak(List<ProgressionSession> sessions, {required int sets, required int reps}) {
    var longest = 0;
    for (var i = 0; i < sessions.length && sessions.length - i > longest; i++) {
      longest = math.max(longest, ProgressionService.missStreak(sessions.sublist(i), sets: sets, reps: reps));
    }
    return longest;
  }

  /// Calendar days from [a] to [b], so a clock change doesn't shorten one.
  static int _days(DateTime a, DateTime b) =>
      DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
}

/// [LevelAdvisor] over the lifter's [TrainingProfile].
extension TrainingProfileLevelUp on TrainingProfile {
  /// How ready they are for the next level ([LevelAdvisor.evaluate]), from
  /// their finished workouts ([sessions], newest first, sets in
  /// [setsBySession]) and their routines' [items]; null at Advanced.
  LevelReadiness? readiness({
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    required Iterable<RoutineExercise> items,
    required DateTime now,
  }) =>
      LevelAdvisor.evaluate(
        level: effectiveLevel,
        since: levelSetAt ?? onboardedAt,
        sessions: sessions,
        setsBySession: setsBySession,
        items: items,
        overrides: overrides,
        chosenEffortScale: chosenEffortScale,
        now: now,
      );

  /// What the level-up card has done at their level.
  LevelUpState get levelUpState => LevelUpState(
        lastShownAt: levelUpLastShownAt,
        snoozedUntil: levelUpSnoozedUntil,
        shownCount: levelUpCount(effectiveLevel),
        switchedDownAt: levelSwitchedDownAt,
      );
}
