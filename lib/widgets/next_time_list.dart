/// The workout summary's "Next time" (roadmap §4.7 "UI", §4.4 "Targets at
/// finish"): each lift with what its next workout suggests and why, the
/// line that says which routine targets moved (never silently, hevy
/// §7.5), and the one-time question about suggestions on the lifter's own
/// routines. The words for a suggestion are the workout card's
/// (`suggestion_chip.dart`).
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/feature.dart';
import '../screens/training_settings_screen.dart' show openTrainingSettings;
import '../services/next_time.dart';
import '../services/progression_service.dart';
import '../state/library_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import 'adaptive.dart';
import 'common.dart';
import 'glass.dart';
import 'suggestion_chip.dart';
import '../l10n/l10n.dart';

/// The summary's action buttons: a tonal button on the glass, as the change
/// set's Update.
ButtonStyle summaryActionStyle(AppPalette p) => FilledButton.styleFrom(
      minimumSize: const Size(48, 48),
      backgroundColor: p.glassFillStrong,
      foregroundColor: p.textPrimary,
      side: BorderSide(color: p.controlBorder),
    );

/// "Next time": one row per lift ([entries]), then [footer] (the targets
/// line) when there is one.
///
/// The summary names each row by its exercise and words the reasons about
/// "Today". An exercise's page (the merge of main into p8ui) names each by
/// its routine ([titleOf]) and words them about "Last time" ([today]
/// false), since the workout read may be weeks old.
class NextTimeList extends StatelessWidget {
  const NextTimeList({super.key, required this.entries, this.footer, this.titleOf, this.today = true});

  final List<NextTimeEntry> entries;
  final Widget? footer;

  /// A row's title; the exercise's name without it.
  final String Function(NextTimeEntry entry)? titleOf;

  /// The workout the reasons read was today's (the summary).
  final bool today;

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    String name(String id) => library.find(id)?.displayName ?? tr('Exercise');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(tr('Next time')),
        GlassPanel(
          radius: AppRadii.md,
          padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, e) in entries.indexed) ...[
                if (i > 0) Divider(height: 1, color: context.palette.glassBorder),
                _NextTimeRow(entry: e, unit: unit, nameOf: name, title: titleOf?.call(e), today: today),
              ],
              if (footer != null) ...[
                Divider(height: 1, color: context.palette.glassBorder),
                footer!,
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// What [s] changes on the summary's line: "+5 kg", "−7.5 kg" ("−5 kg
/// help" for assisted work), "+1 rep a set", "Same weight". Signs, not the
/// chip's arrows: the row's icon points already, and the app's font has no
/// arrow glyph (P3's change set says "was" for the same reason).
String nextTimeChangeText(ProgressionSuggestion s, WeightUnit unit) {
  final delta = s.deltaKg;
  String help(String change) => s.assisted ? tr('{0} help', [change]) : change;
  if (s.raisesWeight) return help('+${unit.format(delta)}');
  if (delta < -NextTime.epsilonKg) return help('−${unit.format(-delta)}');
  return suggestionChangeText(s, unit);
}

/// One lift: its name, the plan and what changes ("45 kg × 8 · +5 kg"),
/// and the reason in words.
class _NextTimeRow extends StatelessWidget {
  const _NextTimeRow({required this.entry, required this.unit, required this.nameOf, this.title, this.today = true});

  final NextTimeEntry entry;
  final WeightUnit unit;
  final String Function(String exerciseId) nameOf;

  /// The row's title; the exercise's name without one.
  final String? title;
  final bool today;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final s = entry.suggestion;
    final name = title ?? nameOf(entry.exerciseId);
    final plan = suggestionPlanText(s, unit);
    final change = nextTimeChangeText(s, unit);
    final reason = progressionReasonText(s.reason, unit, nameOf: nameOf, today: today, assisted: s.assisted);
    // The reason says what changes, in words: "↑" isn't read well.
    return Semantics(
      label: tr('{0} next time: {1}. {2}', [name, plan, reason]),
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(suggestionIcon(s), size: 20, color: p.accentText),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700)),
                  Text(
                    '$plan · $change',
                    style: TextStyle(
                      color: p.accentText,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(reason, style: TextStyle(color: p.textSecondary, fontSize: 13)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Where the targets line stands.
enum TargetsLineState {
  /// Being written.
  saving,

  /// Written: "Targets updated: Leg Press 45 kg", with Undo.
  updated,

  /// Undone: the routine is as it was.
  undone,

  /// The write failed: nothing changed, with Try again.
  failed,
}

/// The line under "Next time" when progression applies itself: which
/// routine targets moved to the next workout's weight ([updates]), with
/// [onUndo]; after Undo, that they are back; after a failed write, that
/// nothing changed, with [onRetry].
class TargetsLine extends StatelessWidget {
  const TargetsLine({
    super.key,
    required this.state,
    required this.updates,
    this.onUndo,
    this.onRetry,
  });

  final TargetsLineState state;
  final List<TargetUpdate> updates;
  final VoidCallback? onUndo;
  final VoidCallback? onRetry;

  /// "Targets updated: Leg Press 45 kg, Lat Pulldown 30 kg".
  static String updatedText(List<TargetUpdate> updates, WeightUnit unit, String Function(String) nameOf) =>
      tr('Targets updated: {0}', [updates.map((u) => '${nameOf(u.exerciseId)} ${unit.format(u.toKg)}').join(listComma)]);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final library = context.watch<LibraryStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    String name(String id) => library.find(id)?.displayName ?? tr('Exercise');
    final (IconData icon, Color color, String text) = switch (state) {
      TargetsLineState.saving => (Icons.sync_rounded, p.textSecondary, tr('Updating the targets…')),
      TargetsLineState.updated => (Icons.check_circle_rounded, p.successText, updatedText(updates, unit, name)),
      TargetsLineState.undone => (Icons.undo_rounded, p.textSecondary, tr('Targets kept as they were')),
      TargetsLineState.failed => (Icons.error_outline_rounded, p.dangerText, tr('Couldn\'t update the targets')),
    };
    final (String? action, VoidCallback? onAction, String? spoken) = switch (state) {
      TargetsLineState.updated => (tr('Undo'), onUndo, tr('Undo the target updates')),
      TargetsLineState.failed => (tr('Try again'), onRetry, tr('Try updating the targets again')),
      _ => (null, null, null),
    };
    final button = action == null
        ? null
        : Semantics(
            button: true,
            label: spoken,
            excludeSemantics: true,
            onTap: onAction,
            child: TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              child: Text(action, style: TextStyle(color: p.accentText, fontWeight: FontWeight.w800)),
            ),
          );
    final line = Row(
      children: [
        ExcludeSemantics(child: Icon(icon, size: 20, color: color)),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Text(text, style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600)),
          ),
        ),
        if (button != null && !isLargeText(context)) button,
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      // At large text the button goes under the words, which keep the
      // card's width.
      child: button == null || !isLargeText(context)
          ? line
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [line, Align(alignment: AlignmentDirectional.centerEnd, child: button)],
            ),
    );
  }
}

/// "Want weight suggestions on your own routines?" (roadmap §4.7): asked
/// once, on an Intermediate or Advanced lifter's summary of a routine
/// whose exercises follow the level ([routineName]'s). [onAnswer] gets
/// Turn on (true) or No thanks (false); once [answer] is set the card says
/// what it means and where to change it.
class OwnRoutineSuggestionsCard extends StatelessWidget {
  const OwnRoutineSuggestionsCard({
    super.key,
    required this.routineName,
    required this.onAnswer,
    this.answer,
  });

  final String routineName;
  final ValueChanged<bool> onAnswer;
  final bool? answer;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final answer = this.answer;
    if (answer != null) {
      // Where to change it is one tap, not a path to find (Training sits
      // under Settings › Workout since the 13 Oct regroup). At large text
      // the link goes under the words.
      final link = AdaptiveTextButton(
        label: tr('Change in Training settings'),
        onPressed: () => openTrainingSettings(context),
      );
      final line = Row(
        children: [
          Icon(answer ? Icons.check_circle_rounded : Icons.do_not_disturb_on_outlined,
              color: answer ? p.successText : p.textSecondary),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                answer
                    ? tr('Suggestions are on for your own routines.')
                    : tr('No suggestions on your own routines.'),
                style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          if (!isLargeText(context)) link,
        ],
      );
      return GlassPanel(
        radius: AppRadii.md,
        child: isLargeText(context)
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [line, Align(alignment: AlignmentDirectional.centerEnd, child: link)],
              )
            : line,
      );
    }
    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              tr('Want weight suggestions on your own routines?'),
              style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700, fontSize: 17),
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            tr('After each workout of {0} and the other routines you build or import, the next weight for every lift is worked out from how it went, as programs do. Nothing changes until you use it.', [routineName]),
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
                onPressed: () => onAnswer(false),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: Text(tr('No thanks'), style: TextStyle(color: p.textSecondary)),
              ),
              FilledButton.tonal(
                onPressed: () => onAnswer(true),
                style: summaryActionStyle(p),
                child: Text(tr('Turn on'), style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Start workouts at the suggestions from now on?" (F234): offered once,
/// on the summary, to an Intermediate or Advanced lifter who took every
/// suggestion with Use in their last [workouts] workouts, since that lifter
/// seldom opens Why?, where the setting is linked. [onAnswer] gets Turn on
/// (true) or No thanks (false); once [answer] is set the card says what it
/// means and where to change it, as [OwnRoutineSuggestionsCard] does.
class AutoSuggestionsCard extends StatelessWidget {
  const AutoSuggestionsCard({super.key, required this.workouts, required this.onAnswer, this.answer});

  final int workouts;
  final ValueChanged<bool> onAnswer;
  final bool? answer;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final answer = this.answer;
    if (answer != null) {
      final link = AdaptiveTextButton(
        label: tr('Change in Training settings'),
        onPressed: () => openTrainingSettings(context, focus: Feature.autoApplyProgression),
      );
      final line = Row(
        children: [
          Icon(answer ? Icons.check_circle_rounded : Icons.do_not_disturb_on_outlined,
              color: answer ? p.successText : p.textSecondary),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                answer
                    ? tr('From your next workout, suggestions are used automatically.')
                    : tr('You\'ll keep choosing them with Use.'),
                style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          if (!isLargeText(context)) link,
        ],
      );
      return GlassPanel(
        radius: AppRadii.md,
        child: isLargeText(context)
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [line, Align(alignment: AlignmentDirectional.centerEnd, child: link)],
              )
            : line,
      );
    }
    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              tr('Start workouts at the suggestions from now on?'),
              style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700, fontSize: 17),
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            '${tr('You used every suggestion in your last {0}.', [plural(workouts, 'workout')])} '
            '${tr('Workouts start at the suggested weight and reps, with Undo, and finishing updates your routine\'s targets, with Undo.')}',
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
                onPressed: () => onAnswer(false),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: Text(tr('No thanks'), style: TextStyle(color: p.textSecondary)),
              ),
              FilledButton.tonal(
                onPressed: () => onAnswer(true),
                style: summaryActionStyle(p),
                child: Text(tr('Turn on'), style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
