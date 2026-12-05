import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../config/level_presets.dart';
import '../data/starter_programs.dart';
import '../l10n/l10n.dart';
import '../models/experience_level.dart';
import '../models/feature.dart';
import '../services/demo_service.dart';
import '../services/program_installer.dart';
import '../state/library_store.dart';
import '../state/pro_controller.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/program_sheets.dart' show startPlan;
import '../widgets/settings_primitives.dart' show SettingsPageScaffold;
import 'settings/workout_settings_page.dart';

export 'settings/workout_settings_page.dart' show FeatureSwitchTile, effortScaleLabel;

/// Opens Workout settings (`'/settings/training'`), scrolled to [focus]'s
/// switch and marking it when one is given: a "Show" link on a hidden
/// control comes here.
Future<void> openTrainingSettings(BuildContext context, {Feature? focus}) =>
    Navigator.of(context).pushNamed(AppRoutes.trainingSettings, arguments: {'focus': ?focus});

/// The [Feature] a `{'focus': …}` argument names: the feature itself or its
/// name; null for anything else.
Feature? focusFrom(Object? value) => value is Feature ? value : Feature.fromName(value);

/// Switching to [to]: the switch sheet first ([LevelSwitchSheet], what
/// appears and what is hidden, with an optional "Also start" a program),
/// and only on Switch the new level, then the program when ticked.
Future<bool> confirmLevelSwitch(BuildContext context, ExperienceLevel to) async {
  final training = context.read<TrainingProfile>();
  final settings = context.read<SettingsController>();
  final from = training.effectiveLevel;
  if (to == from) return false;
  final messenger = ScaffoldMessenger.of(context);
  final nav = Navigator.of(context);
  final reader = MediaQuery.accessibleNavigationOf(context);
  final change = LevelChange.between(from, to,
      overrides: training.overrides,
      effortPicked: settings.effortScalePicked,
      ownRest: training.ownRest);
  final routines = context.read<RoutineStore>();
  final offer = StarterPrograms.recommend(to, training.daysPerWeek, training.equipment,
          withPro: context.read<ProController>().earlyAccessUsable)
      .first;
  final choice = await showGlassSheet<LevelSwitchChoice>(context,
      builder: (_) => LevelSwitchSheet(
            change: change,
            program: routines.activeProgram?.templateId == offer.id ? null : offer,
          ));
  if (choice == null || !context.mounted) return false;
  await training.setLevel(to);
  if (!context.mounted) return true;
  final program = choice.alsoStart;
  if (program == null) {
    showSnack(context, tr('You\'re on {0} now.', [to.label]));
    return true;
  }
  final installer = ProgramInstaller(
    routines: routines,
    findExercise: context.read<LibraryStore>().find,
    prefetch: context.read<DemoService>().prefetch,
  );
  try {
    await installer.install(program, settings.workoutUnit);
    if (!context.mounted) return true;
    showSnack(context, tr('You\'re on {0} now, with {1} in your routines.', [to.label, program.name]));
  } catch (e) {
    debugPrint('${program.id} not started: $e');
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(tr('You\'re on {0} now. {1} couldn\'t be set up. Or add it from Routines › Create › Starter plan.',
            [to.label, program.name])),
        duration: const Duration(seconds: 10),
        persist: reader,
        action: SnackBarAction(
          label: tr('Try again'),
          onPressed: () {
            final at = context.mounted ? context : nav.context;
            if (at.mounted) unawaited(startPlan(at, program));
          },
        ),
      ));
  }
  return true;
}

/// Deep-link entry (`'/settings/training'`) delegating directly to the unified
/// [WorkoutSettingsPage] scrolled to [focus].
class TrainingSettingsScreen extends StatelessWidget {
  const TrainingSettingsScreen({super.key, this.focus});

  /// The switch to scroll to and mark when the screen opens.
  final Feature? focus;

  @override
  Widget build(BuildContext context) => SettingsPageScaffold(
        title: tr('Workout'),
        child: WorkoutSettingsPage(focus: focus),
      );
}

/// What switching from one level to another changes, worked out from the
/// two presets and what the lifter set by hand: [LevelSwitchSheet]'s copy.
class LevelChange {
  LevelChange._({
    required this.from,
    required this.to,
    required this.shown,
    required this.hidden,
    required this.effortFrom,
    required this.effortTo,
    required this.newItemTargets,
    required this.restTo,
    required this.summaryScoreTo,
    required this.customCount,
  });

  factory LevelChange.between(
    ExperienceLevel from,
    ExperienceLevel to, {
    Map<Feature, bool> overrides = const {},
    bool effortPicked = false,
    ({int? compound, int? other}) ownRest = (compound: null, other: null),
  }) {
    bool on(ExperienceLevel l, Feature f) => overrides[f] ?? LevelPresets.isOn(l, f);
    final before = LevelPresets.defaultsFor(from);
    final after = LevelPresets.defaultsFor(to);
    String targets(ExperienceLevel l, LevelDefaults d) {
      final advanced = on(l, Feature.builderAdvanced);
      final big = d.newItemLabel(bigLift: true, advancedTargets: advanced);
      final other = d.newItemLabel(bigLift: false, advancedTargets: advanced);
      return big == other ? big : tr('{0} for big lifts and {1} for the rest', [big, other]);
    }

    (int, int) rest(LevelDefaults d) =>
        (ownRest.compound ?? d.restCompoundSeconds, ownRest.other ?? d.restOtherSeconds);
    return LevelChange._(
      from: from,
      to: to,
      shown: [for (final f in diffOrder) if (!on(from, f) && on(to, f)) f],
      hidden: [for (final f in diffOrder) if (on(from, f) && !on(to, f)) f],
      effortFrom: effortPicked ? null : before.effortScale,
      effortTo: effortPicked || before.effortScale == after.effortScale ? null : after.effortScale,
      newItemTargets: targets(from, before) == targets(to, after) ? null : targets(to, after),
      restTo: rest(before) == rest(after) ? null : rest(after),
      summaryScoreTo: before.summaryScore == after.summaryScore ? null : after.summaryScore,
      customCount: overrides.length + (effortPicked ? 1 : 0),
    );
  }

  static const diffOrder = [
    Feature.builderAdvanced,
    Feature.restControls,
    Feature.setTypePicker,
    Feature.strengthCharts,
    Feature.formCues,
    Feature.autoApplyProgression,
  ];

  final ExperienceLevel from;
  final ExperienceLevel to;
  final List<Feature> shown;
  final List<Feature> hidden;
  final EffortScale? effortFrom;
  final EffortScale? effortTo;
  final String? newItemTargets;
  final (int compound, int other)? restTo;
  final bool? summaryScoreTo;
  final int customCount;

  static String _list(List<Feature> features) => features.map((f) => f.shortName).join(listComma);

  String? get shownLine => shown.isEmpty ? null : tr('You\'ll see: {0}.', [_list(shown)]);
  String? get hiddenLine => hidden.isEmpty ? null : tr('Hidden, not deleted: {0}.', [_list(hidden)]);

  String? get effortLine {
    final to = effortTo;
    if (to == null) return null;
    if (to == EffortScale.off) return tr('Sets aren\'t rated.');
    final from = effortFrom!;
    final rate = tr('Rate sets {0}', [effortScaleWords(to)]);
    return from == EffortScale.off ? '$rate.' : tr('{0} instead of {1}.', [rate, effortScaleName(from)]);
  }

  String? get newItemLine =>
      newItemTargets == null ? null : tr('New routine exercises start at {0}.', [newItemTargets]);

  String? get restLine => switch (restTo) {
        null => null,
        (final big, final other) when big == other =>
          tr('Rest for new exercises: {0}.', [formatDuration(big)]),
        (final big, final other) =>
          tr('Rest for new exercises: {0} after big lifts, {1} after the rest.', [formatDuration(big), formatDuration(other)]),
      };

  String? get summaryLine => switch (summaryScoreTo) {
        null => null,
        false => tr('Workout summaries leave out the score.'),
        true => tr('Workout summaries show the score again.'),
      };

  String get keptLine => switch (customCount) {
        0 => tr('Routines and history don\'t change.'),
        1 => tr('Your 1 custom setting stays; routines and history don\'t change.'),
        final n => tr('Your {0} custom settings stay; routines and history don\'t change.', [n]),
      };
}

String effortScaleWords(EffortScale scale) => switch (scale) {
      EffortScale.rpe => tr('in RPE'),
      EffortScale.rir => tr('by reps in reserve'),
      EffortScale.simple => tr('as Easy / Good / Hard'),
      EffortScale.off => tr('not at all'),
    };

String effortScaleName(EffortScale scale) => switch (scale) {
      EffortScale.rpe => tr('RPE'),
      EffortScale.rir => tr('reps in reserve'),
      EffortScale.simple => tr('Easy / Good / Hard'),
      EffortScale.off => tr('no rating'),
    };

typedef LevelSwitchChoice = ({ProgramTemplate? alsoStart});

WidgetStateBorderSide offerSide(AppPalette p, TargetPlatform platform) =>
    WidgetStateBorderSide.resolveWith((states) => states.contains(WidgetState.selected)
        ? const BorderSide(width: 0, color: Colors.transparent)
        : BorderSide(
            color: p.controlBorder,
            width: platform == TargetPlatform.iOS || platform == TargetPlatform.macOS ? 1.5 : 2,
          ));

class LevelSwitchSheet extends StatefulWidget {
  const LevelSwitchSheet({super.key, required this.change, this.program});

  final LevelChange change;
  final ProgramTemplate? program;

  @override
  State<LevelSwitchSheet> createState() => _LevelSwitchSheetState();
}

class _LevelSwitchSheetState extends State<LevelSwitchSheet> {
  bool _alsoStart = false;

  Widget? _programOffer(BuildContext context) {
    final program = widget.program;
    if (program == null) return null;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: GlassPanel(
        padding: EdgeInsets.zero,
        child: Material(
          type: MaterialType.transparency,
          child: CheckboxListTile.adaptive(
            value: _alsoStart,
            onChanged: (on) => setState(() => _alsoStart = on ?? false),
            side: offerSide(context.palette, Theme.of(context).platform),
            title: Text(tr('Also start {0}', [program.name]),
                style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
              tr('Its {0} are added; yours stay.', [plural(program.days.length, 'routine')]),
              style: context.secondaryText,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final change = widget.change;
    final to = change.to;
    Widget line(IconData icon, String text, {Color? color}) => Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(child: Icon(icon, size: 20, color: color ?? p.textSecondary)),
              const SizedBox(width: AppSpacing.md),
              Expanded(child: Text(text)),
            ],
          ),
        );
    final offer = _programOffer(context);
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(tr('Switch to {0}?', [to.label]), style: AppType.title(24, color: p.textPrimary)),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(to.blurb, style: context.secondaryText),
          const SizedBox(height: AppSpacing.lg),
          if (change.shownLine case final shown?)
            line(Icons.visibility_outlined, shown, color: p.accentText),
          if (change.hiddenLine case final hidden?) line(Icons.visibility_off_outlined, hidden),
          if (change.effortLine case final effort?) line(Icons.speed_rounded, effort),
          if (change.newItemLine case final items?) line(Icons.playlist_add_rounded, items),
          if (change.restLine case final rest?) line(Icons.timer_outlined, rest),
          if (change.summaryLine case final summary?) line(Icons.flag_outlined, summary),
          line(Icons.lock_outline_rounded, change.keptLine),
          ?offer,
          const SizedBox(height: AppSpacing.md),
          PrimaryButton(
            label: tr('Switch to {0}', [to.label]),
            height: 48,
            onPressed: () => Navigator.of(context)
                .pop<LevelSwitchChoice>((alsoStart: _alsoStart ? widget.program : null)),
          ),
          const SizedBox(height: AppSpacing.xs),
          Center(
            child: AdaptiveTextButton(
              label: tr('Cancel'),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
        ],
      ),
    );
  }
}
