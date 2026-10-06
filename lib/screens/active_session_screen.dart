import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../config/rest_limits.dart';
import '../models/exercise.dart';
import '../models/set_entry.dart';
import '../state/active_session_controller.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/rest_timer_controller.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import '../widgets/barbell.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/exercise_details_sheet.dart';
import '../widgets/number_entry.dart';
import 'exercise_library_screen.dart';

/// Screen 7: log sets against a routine (or freeform) with a rest timer.
///
/// Each exercise card has a pre-filled "next set" (target or last values),
/// so logging an unchanged set is one tap; adjusting reps/weight is +1–2.
class ActiveSessionScreen extends StatefulWidget {
  const ActiveSessionScreen({super.key, required this.controller});
  final ActiveSessionController controller;

  @override
  State<ActiveSessionScreen> createState() => _ActiveSessionScreenState();
}

enum _ExitChoice { finish, discard }

class _ActiveSessionScreenState extends State<ActiveSessionScreen> {
  late final SettingsController _settings = context.read<SettingsController>();
  late final _rest = RestTimerController(
    // The rest panel's own Start, with no exercise to go by.
    defaultSeconds: context.read<TrainingProfile>().restFor(null),
    alerts: context.read<RestAlerts>(),
    // Read at each rest, so the switch applies without a restart.
    alertsEnabled: () => _settings.restAlerts,
  );

  /// Saving or discarding is under way; Finish shows a spinner meanwhile.
  bool _closing = false;

  ActiveSessionController get _c => widget.controller;

  @override
  void dispose() {
    _rest.dispose();
    _c.dispose();
    super.dispose();
  }

  Future<void> _addExercise() async {
    final picked = await Navigator.of(context).push<List<Exercise>>(
      MaterialPageRoute(
        builder: (_) => ExerciseLibraryScreen(
          pickMode: true,
          alreadyAdded: _c.exercises.map((e) => e.exercise.id).toSet(),
        ),
      ),
    );
    for (final e in picked ?? const <Exercise>[]) {
      _c.addExercise(e);
    }
  }

  /// [skipConfirm]: the leave sheet's "Finish & save" was the confirmation.
  Future<void> _finish({bool skipConfirm = false}) async {
    if (_closing) return;
    if (!_c.hasEntries) {
      final discard = await confirmDialog(
        context,
        title: 'Nothing logged yet',
        message: 'Finish without any sets? This workout won\'t be saved.',
        confirmLabel: 'Discard workout',
      );
      if (discard) await _close(save: false);
      return;
    }
    if (!skipConfirm) {
      final unit = context.read<SettingsController>().unit;
      final ok = await confirmDialog(
        context,
        title: 'Finish workout?',
        message:
            '${plural(_c.totalSets, 'set')}, ${formatCompact(unit.fromKg(_c.totalVolume))} ${unit.label} lifted in total.',
        confirmLabel: 'Finish',
        destructive: false,
      );
      if (!ok) return;
    }
    await _close(save: true);
  }

  /// Saves (or discards) the workout and leaves. If the write fails the
  /// screen stays, with Finish working again, so nothing is stuck.
  Future<void> _close({required bool save}) async {
    if (_closing || !mounted) return;
    setState(() => _closing = true);
    final history = context.read<HistoryStore>();
    final nav = Navigator.of(context);
    final route = ModalRoute.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final bool saved;
    try {
      if (save) {
        saved = await _c.finish();
      } else {
        await _c.discard();
        saved = false;
      }
    } catch (_) {
      if (mounted) {
        setState(() => _closing = false);
        showSnack(
          context,
          save
              ? 'Couldn\'t save. Your sets are safe, try again.'
              : 'Couldn\'t discard the workout. Please try again.',
        );
      }
      return;
    }
    try {
      await history.load();
    } catch (_) {
      // Saved already; History catches up the next time it loads.
    }
    // Close this screen, not whatever is on top of it: anything opened over
    // it meanwhile (a sheet, a dialog) goes too.
    if (route != null && route.isActive) {
      nav.popUntil((r) => r == route);
      nav.pop();
    }
    if (saved) {
      messenger.showSnackBar(const SnackBar(content: Text('Workout saved 💪')));
    }
  }

  Future<void> _onBack() async {
    if (_closing) return;
    final p = context.palette;
    final choice = await showGlassSheet<_ExitChoice>(
      context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Leave workout?', style: Theme.of(ctx).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text('Sets you\'ve logged are already saved.', style: ctx.secondaryText),
          const SizedBox(height: AppSpacing.xl),
          PrimaryButton(
            label: 'Finish & save',
            icon: Icons.check_rounded,
            onPressed: () => Navigator.pop(ctx, _ExitChoice.finish),
          ),
          const SizedBox(height: AppSpacing.md),
          GlassButton(
            label: 'Discard workout',
            icon: Icons.delete_outline_rounded,
            color: p.dangerText,
            expand: true,
            onPressed: () => Navigator.pop(ctx, _ExitChoice.discard),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Keep going', style: TextStyle(color: p.textSecondary)),
          ),
        ],
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case _ExitChoice.finish:
        await _finish(skipConfirm: true);
      case _ExitChoice.discard:
        final ok = await confirmDialog(
          context,
          title: 'Discard this workout?',
          message: 'All sets logged in this session will be deleted.',
          confirmLabel: 'Discard',
        );
        if (ok) await _close(save: false);
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: _c),
        ChangeNotifierProvider.value(value: _rest),
      ],
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_closing) _onBack();
        },
        child: GlassScaffold(
          // While the workout is being saved nothing else responds, so
          // nothing new opens over a screen that is about to close.
          body: AbsorbPointer(
            absorbing: _closing,
            child: Column(
              children: [
                _Header(
                  onClose: _closing ? null : _onBack,
                  onFinish: _finish,
                  finishing: _closing,
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                  child: _RestTimerPanel(),
                ),
                const SizedBox(height: AppSpacing.md),
                Expanded(child: _ExerciseList(onAddExercise: _addExercise)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.onClose, required this.onFinish, required this.finishing});

  /// Null while the workout is being saved.
  final VoidCallback? onClose;
  final VoidCallback onFinish;

  /// The workout is being saved: Finish shows a spinner and ignores taps.
  final bool finishing;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ActiveSessionController>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
      child: Row(
        children: [
          GlassIconButton(icon: Icons.close_rounded, tooltip: 'Leave workout', onPressed: onClose),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(c.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge),
                Row(
                  children: [
                    Icon(Icons.timer_outlined, size: 14, color: p.accent),
                    const SizedBox(width: 4),
                    _ElapsedText(start: c.session.date),
                    Flexible(
                      child: Text(
                        '   ${plural(c.totalSets, 'set')}, ${formatCompact(unit.fromKg(c.totalVolume))} ${unit.label}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.textSecondary, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          PrimaryButton(
            label: 'Finish',
            expand: false,
            height: 44,
            loading: finishing,
            onPressed: onFinish,
          ),
        ],
      ),
    );
  }
}

/// Self-ticking clock so the rest of the screen doesn't rebuild every second.
class _ElapsedText extends StatefulWidget {
  const _ElapsedText({required this.start});
  final DateTime start;

  @override
  State<_ElapsedText> createState() => _ElapsedTextState();
}

class _ElapsedTextState extends State<_ElapsedText> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = clock.now().difference(widget.start).inSeconds;
    return Text(
      formatDuration(s),
      style: TextStyle(
        color: context.palette.textSecondary,
        fontSize: 13,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

class _RestTimerPanel extends StatelessWidget {
  const _RestTimerPanel();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rest = context.watch<RestTimerController>();
    final running = rest.isRunning;

    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      child: GlassPanel(
        strong: running,
        radius: AppRadii.md,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
        child: Row(
          children: [
            SizedBox.square(
              dimension: running ? 52 : 36,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CustomPaint(
                    size: Size.square(running ? 52 : 36),
                    painter: _RingPainter(
                      progress: running ? rest.progress : 0,
                      track: p.glassBorder,
                      color: p.accent,
                    ),
                  ),
                  Icon(Icons.hourglass_bottom_rounded,
                      size: running ? 20 : 16, color: running ? p.textPrimary : p.textSecondary),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(running ? 'Resting' : 'Rest',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.textSecondary, fontSize: 13)),
                  const SizedBox(height: 2),
                  Text(
                    formatDuration(running ? rest.remainingSeconds : rest.defaultSeconds),
                    style: AppType.numeral(running ? 36 : 24,
                        color: running ? p.accent : p.textPrimary),
                  ),
                ],
              ),
            ),
            _TimerButton(
              label: '−${RestLimits.step}',
              semanticLabel: '${RestLimits.step} seconds less rest',
              onTap: () => rest.adjust(-RestLimits.step),
            ),
            const SizedBox(width: 6),
            _TimerButton(
              label: '+${RestLimits.step}',
              semanticLabel: '${RestLimits.step} seconds more rest',
              onTap: () => rest.adjust(RestLimits.step),
            ),
            const SizedBox(width: 6),
            running
                ? _TimerButton(
                    label: 'Skip', semanticLabel: 'Skip rest', onTap: rest.skip, emphasized: true)
                : _TimerButton(
                    label: 'Start', semanticLabel: 'Start rest', onTap: rest.start, emphasized: true),
          ],
        ),
      ),
    );
  }
}

class _TimerButton extends StatelessWidget {
  const _TimerButton({
    required this.label,
    required this.semanticLabel,
    required this.onTap,
    this.emphasized = false,
  });
  final String label;

  /// What a screen reader says instead of the terse [label].
  final String semanticLabel;
  final VoidCallback onTap;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      label: semanticLabel,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          child: Container(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              color: emphasized ? p.primary : p.glassFill,
              border: emphasized ? null : Border.all(color: p.controlBorder),
            ),
            child: Text(label,
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: emphasized ? p.onPrimary : p.textPrimary)),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.progress, required this.track, required this.color});
  final double progress;
  final Color track;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final stroke = size.width * 0.09;
    final r = rect.deflate(stroke / 2);
    canvas.drawArc(r, 0, math.pi * 2, false,
        Paint()
          ..color = track
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke);
    if (progress <= 0) return;
    canvas.drawArc(
      r,
      -math.pi / 2,
      math.pi * 2 * progress,
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = stroke,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.progress != progress || old.color != color;
}

class _ExerciseList extends StatelessWidget {
  const _ExerciseList({required this.onAddExercise});
  final VoidCallback onAddExercise;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ActiveSessionController>();
    return ListView(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.xxl),
      children: [
        if (c.exercises.isEmpty)
          EmptyState(
            icon: Icons.bolt_rounded,
            title: 'Freeform workout',
            message: 'Add the exercises you\'re doing as you go.',
            actionLabel: 'Add exercise',
            onAction: onAddExercise,
          )
        else ...[
          // Two exercise cards side by side on tablets.
          AdaptiveColumns(
            minItemWidth: 420,
            maxColumns: 2,
            runSpacing: 0,
            children: [
              for (final e in c.exercises)
                Padding(
                  key: ObjectKey(e),
                  padding: const EdgeInsets.only(bottom: AppSpacing.md),
                  child: _SessionExerciseCard(item: e),
                ),
            ],
          ),
          GlassButton(
            label: 'Add exercise',
            icon: Icons.add_rounded,
            expand: true,
            onPressed: onAddExercise,
          ),
        ],
      ],
    );
  }
}

class _SessionExerciseCard extends StatelessWidget {
  const _SessionExerciseCard({required this.item});
  final SessionExercise item;

  Future<void> _log(BuildContext context, Exercise exercise) async {
    final c = context.read<ActiveSessionController>();
    final rest = context.read<RestTimerController>();
    // Null while the previous set is still saving: a double tap logs once.
    final outcome = c.logNext(item, exercise: exercise);
    if (outcome == null) return;
    if (outcome.entry != null) HapticFeedback.lightImpact();
    // Single-side sets: go straight to the other side; rest after both.
    final restSeconds = outcome.restSeconds;
    if (restSeconds != null) rest.start(restSeconds, item.exercise.name);
    final error = await outcome.saved;
    if (error != null && context.mounted) {
      if (restSeconds != null) rest.skip();
      showSnack(context, error);
    }
  }

  Future<void> _rate(BuildContext context, double? rpe) async {
    final error = await context.read<ActiveSessionController>().rateLastSet(item, rpe);
    if (error != null && context.mounted) showSnack(context, error);
  }

  Future<void> _editRest(BuildContext context, SessionExercise item) {
    final c = context.read<ActiveSessionController>();
    return showGlassSheet<void>(
      context,
      builder: (ctx) => ChangeNotifierProvider.value(
        value: c,
        child: Consumer<ActiveSessionController>(
          builder: (ctx, c, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Rest for ${item.exercise.name}',
                  style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text('Starts automatically after each set you log.',
                  style: ctx.secondaryText),
              const SizedBox(height: AppSpacing.lg),
              Center(
                child: RestStepper(
                  seconds: item.restSeconds,
                  size: 40,
                  onChanged: (v) => c.setRest(item, v),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final preset in RestLimits.presets)
                    GlassChip(
                      label: formatDuration(preset),
                      selected: item.restSeconds == preset,
                      onTap: () => c.setRest(item, preset),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.xl),
              PrimaryButton(label: 'Done', onPressed: () => Navigator.pop(ctx)),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _editWeight(BuildContext context, WeightUnit unit) async {
    final c = context.read<ActiveSessionController>();
    final initial = unit.fromKg(item.draftWeight);
    final value = await showNumberEntry(
      context,
      title: 'Weight',
      initial: initial,
      kind: NumberKind.decimal,
      min: 0,
      max: Validators.maxWeight,
      suffix: unit.label,
    );
    // The untouched value comes back as is; converting it would drift in lb.
    if (value != null && value != initial) {
      c.updateDraft(item, weight: unit.toKg(value.toDouble()));
    }
  }

  Future<void> _editReps(BuildContext context) async {
    final c = context.read<ActiveSessionController>();
    final value = await showNumberEntry(
      context,
      title: 'Reps',
      initial: item.draftReps,
      kind: NumberKind.integer,
      min: 1,
      max: Validators.maxCount,
    );
    if (value != null) c.updateDraft(item, reps: value.toInt());
  }

  /// The weight stepper: one [WeightUnit.step] per tap, never below 0.
  Widget _weightStepper(BuildContext context, ActiveSessionController c, WeightUnit unit) {
    double heavier(double kg) => unit.toKg(unit.fromKg(kg) + unit.step);
    double lighter(double kg) {
      final next = unit.fromKg(kg) - unit.step;
      return next <= 0 ? 0 : unit.toKg(next);
    }

    final unitName = unit == WeightUnit.kg ? 'kilograms' : 'pounds';
    String spoken(double kg) => '${unit.format(kg, withUnit: false)} $unitName';
    final w = item.draftWeight;
    return _Stepper(
      label: 'Weight (${unit.label})',
      value: unit.format(w, withUnit: false),
      semanticLabel: 'Weight',
      semanticValue: spoken(w),
      increasedValue: spoken(heavier(w)),
      decreasedValue: w > 0 ? spoken(lighter(w)) : null,
      onTapValue: () => _editWeight(context, unit),
      // Read at the tap, so two taps before a rebuild step twice.
      onMinus: w > 0 ? () => c.updateDraft(item, weight: lighter(item.draftWeight)) : null,
      onPlus: () => c.updateDraft(item, weight: heavier(item.draftWeight)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = context.read<ActiveSessionController>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final t = item.target;
    // Read the live exercise so notes edited mid-workout show up at once.
    final exercise = context.watch<LibraryStore>().find(item.exercise.id) ?? item.exercise;
    final done = item.completedSets;
    final slot = item.nextSlot(
      unilateral: exercise.isUnilateral,
      weakerSide: exercise.weakerSide,
    );

    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsets.all(AppSpacing.cardInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Semantics(
                button: true,
                label: 'Details for ${item.exercise.name}',
                onTap: () => showExerciseDetails(context, item.exercise),
                excludeSemantics: true,
                child: GestureDetector(
                  onTap: () => showExerciseDetails(context, item.exercise),
                  // 48 dp, the minimum tap target.
                  child: ExerciseThumb(exercise: item.exercise, showCameraBadge: true),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.exercise.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                    Text(
                      t == null
                          ? item.exercise.muscleGroup
                          : 'Target ${t.targetSets} × ${t.targetReps} at ${unit.format(t.targetWeight)}',
                      style: TextStyle(color: p.textSecondary, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              if (t != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    color: item.targetMet ? p.success.withValues(alpha: 0.2) : p.glassFill,
                    border: Border.all(color: item.targetMet ? p.success : p.glassBorder),
                  ),
                  child: Text('$done/${t.targetSets}',
                      style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: item.targetMet ? p.successText : p.textPrimary)),
                )
              else if (item.sets.isEmpty)
                IconButton(
                  tooltip: 'Remove exercise',
                  icon: Icon(Icons.close_rounded, color: p.textTertiary),
                  onPressed: () => c.removeExercise(item),
                ),
            ],
          ),
          // No gap: the chip's 48 dp hit area pads it.
          Align(
            alignment: Alignment.centerLeft,
            child: _RestChip(
              seconds: item.restSeconds,
              onTap: () => _editRest(context, item),
            ),
          ),
          if (exercise.hasNotes) ...[
            const SizedBox(height: AppSpacing.sm),
            ExerciseNotesSummary(
              exercise: exercise,
              onTap: () => showExerciseDetails(context, exercise),
            ),
          ],
          if (item.sets.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            for (final g in item.groups) _LoggedSetRow(item: item, group: g, unit: unit),
          ],
          if (item.exercise.equipmentType == 'Barbell') ...[
            const SizedBox(height: AppSpacing.lg),
            BarbellLoadout(weightKg: item.draftWeight, unit: unit, height: 58),
          ],
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: _Stepper(
                  label: 'Reps',
                  value: '${item.draftReps}',
                  semanticLabel: 'Reps',
                  semanticValue: '${item.draftReps}',
                  increasedValue: '${item.draftReps + 1}',
                  decreasedValue: item.draftReps > 1 ? '${item.draftReps - 1}' : null,
                  onTapValue: () => _editReps(context),
                  onMinus: item.draftReps > 1
                      ? () => c.updateDraft(item, reps: item.draftReps - 1)
                      : null,
                  onPlus: () => c.updateDraft(item, reps: item.draftReps + 1),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: _weightStepper(context, c, unit)),
            ],
          ),
          // RPE rates the set just logged, so it appears after set 1.
          if (item.sets.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            _RpeRow(entry: item.sets.last, onRate: (rpe) => _rate(context, rpe)),
          ],
          const SizedBox(height: AppSpacing.md),
          PrimaryButton(
            label: slot.side == null
                ? 'Log set ${slot.setNumber}'
                : 'Log set ${slot.setNumber}, ${slot.side!.label.toLowerCase()} side',
            icon: Icons.check_rounded,
            height: 48,
            onPressed: () => _log(context, exercise),
          ),
        ],
      ),
    );
  }
}

/// Plain-language explanation of RPE, opened from the ⓘ next to the chips.
Future<void> _explainRpe(BuildContext context) {
  final p = context.palette;
  Widget row(String n, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            SizedBox(width: 44, child: Text(n, style: AppType.numeral(24, color: p.accent))),
            Expanded(child: Text(text, style: TextStyle(color: p.textSecondary, fontSize: 15))),
          ],
        ),
      );
  return showGlassSheet<void>(
    context,
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('RPE: how hard was that set?', style: Theme.of(ctx).textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(
          'Rate of Perceived Exertion, scored 1 to 10 by how many more reps '
          'you could have done. Optional. Tap a number right after a set to rate it.',
          style: TextStyle(color: p.textSecondary, fontSize: 15, height: 1.4),
        ),
        const SizedBox(height: AppSpacing.lg),
        row('10', 'Max effort. No reps left.'),
        row('9', 'One more rep was possible.'),
        row('8', 'Two more reps were possible.'),
        row('7', 'Three more reps; fast, solid set.'),
        row('6', 'Four or more left; a warm-up feel.'),
        const SizedBox(height: AppSpacing.lg),
        PrimaryButton(label: 'Got it', onPressed: () => Navigator.pop(ctx)),
      ],
    ),
  );
}

/// One set; single-side sets show left and right on their own lines.
class _LoggedSetRow extends StatelessWidget {
  const _LoggedSetRow({required this.item, required this.group, required this.unit});
  final SessionExercise item;
  final List<SetEntry> group;
  final WeightUnit unit;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final setNumber = group.first.setNumber;
    final sided = group.first.side != null;
    final ordered = [...group]..sort((a, b) => (a.side?.index ?? 0).compareTo(b.side?.index ?? 0));
    return Dismissible(
      key: ValueKey(group.map((s) => s.id).join()),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 12),
        decoration: BoxDecoration(
          color: p.danger.withValues(alpha: 0.25),
          borderRadius: BorderRadius.circular(AppRadii.sm),
        ),
        child: Icon(Icons.delete_outline_rounded, color: p.dangerText),
      ),
      onDismissed: (_) => context.read<ActiveSessionController>().deleteSet(item, setNumber),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              sided && group.length < 2 ? Icons.timelapse_rounded : Icons.check_circle_rounded,
              size: 18,
              color: sided && group.length < 2 ? p.accent : p.success,
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 44,
              child: Text('Set $setNumber',
                  style: TextStyle(color: p.textTertiary, fontSize: 13)),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final s in ordered)
                    Row(
                      children: [
                        if (s.side != null)
                          SizedBox(
                            width: 44,
                            child: Text(s.side!.label,
                                style: TextStyle(color: p.textSecondary, fontSize: 13)),
                          ),
                        Expanded(
                          child: Text('${s.actualReps} × ${unit.format(s.actualWeight)}',
                              style: const TextStyle(fontWeight: FontWeight.w600)),
                        ),
                        if (s.rpe != null)
                          Semantics(
                            label: 'RPE ${formatNumber(s.rpe!)}',
                            excludeSemantics: true,
                            child: Text('@${formatNumber(s.rpe!)}',
                                style: TextStyle(color: p.textSecondary, fontSize: 13)),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.label,
    required this.value,
    required this.semanticLabel,
    required this.semanticValue,
    required this.increasedValue,
    required this.decreasedValue,
    required this.onMinus,
    required this.onPlus,
    this.onTapValue,
  });

  final String label;
  final String value;

  /// What a screen reader calls the stepper ("Weight") and its value as
  /// spoken ("55 kilograms").
  final String semanticLabel;
  final String semanticValue;

  /// The value after [onPlus] / [onMinus], so a screen reader can announce
  /// it when the user swipes up or down; null when that step is disabled.
  final String? increasedValue;
  final String? decreasedValue;
  final VoidCallback? onMinus;
  final VoidCallback? onPlus;

  /// Opens the number dialog to type a value.
  final VoidCallback? onTapValue;

  /// ± hit area; taller than wide so a gloved thumb doesn't miss.
  static const _buttonSize = Size(48, 56);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget btn(IconData icon, VoidCallback? onTap, String tip) => Semantics(
          button: true,
          label: tip,
          child: InkResponse(
            onTap: onTap,
            radius: 26,
            child: SizedBox.fromSize(
              size: _buttonSize,
              child: Icon(icon, color: onTap == null ? p.textDisabled : p.textPrimary),
            ),
          ),
        );
    return Container(
      decoration: BoxDecoration(
        color: p.glassFill,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: p.controlBorder),
      ),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          ExcludeSemantics(
            child: Text(label, style: TextStyle(color: p.textTertiary, fontSize: 11)),
          ),
          Row(
            children: [
              btn(Icons.remove_rounded, onMinus, 'Decrease $label'),
              Expanded(
                // One adjustable node: swipe up or down to step, double tap
                // to type.
                child: Semantics(
                  container: true,
                  excludeSemantics: true,
                  label: semanticLabel,
                  value: semanticValue,
                  increasedValue: onPlus == null ? null : increasedValue,
                  decreasedValue: onMinus == null ? null : decreasedValue,
                  onTap: onTapValue,
                  onTapHint: onTapValue == null ? null : 'type a number',
                  onIncrease: onPlus,
                  onDecrease: onMinus,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onTapValue,
                    child: SizedBox(
                      height: _buttonSize.height,
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(value,
                              style: AppType.numeral(30, color: p.textPrimary).copyWith(
                                decoration:
                                    onTapValue != null ? TextDecoration.underline : null,
                                decorationColor: p.textTertiary,
                                decorationStyle: TextDecorationStyle.dotted,
                              )),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              btn(Icons.add_rounded, onPlus, 'Increase $label'),
            ],
          ),
        ],
      ),
    );
  }
}

/// "RPE for set 2" and the 6–10 chips. They show and change the rating of
/// [entry], the newest logged entry; tapping the selected chip clears it.
class _RpeRow extends StatelessWidget {
  const _RpeRow({required this.entry, required this.onRate});
  final SetEntry entry;
  final ValueChanged<double?> onRate;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final side = entry.side;
    final label = side == null
        ? 'RPE for set ${entry.setNumber}'
        : 'RPE for set ${entry.setNumber}, ${side.label.toLowerCase()} side';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: p.textSecondary, fontSize: 13, fontWeight: FontWeight.w700)),
        Row(
          children: [
            for (final r in const [6.0, 7.0, 8.0, 9.0, 10.0])
              Expanded(
                child: _RpeChip(
                  value: r,
                  setLabel: label,
                  selected: entry.rpe == r,
                  onTap: () => onRate(entry.rpe == r ? null : r),
                ),
              ),
            IconButton(
              tooltip: 'What is RPE?',
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: Icon(Icons.info_outline_rounded, size: 20, color: p.textTertiary),
              onPressed: () => _explainRpe(context),
            ),
          ],
        ),
      ],
    );
  }
}

class _RpeChip extends StatelessWidget {
  const _RpeChip({
    required this.value,
    required this.setLabel,
    required this.selected,
    required this.onTap,
  });
  final double value;

  /// "RPE for set 2", so a screen reader says which set the chip rates.
  final String setLabel;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      selected: selected,
      label: '$setLabel: ${formatNumber(value)}',
      onTap: onTap,
      excludeSemantics: true,
      // A 48 dp target around a compact pill.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: 48,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              height: 32,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadii.pill),
                color: selected ? p.accent.withValues(alpha: 0.25) : Colors.transparent,
                border: Border.all(color: selected ? p.accent : p.controlBorder),
              ),
              child: Text(formatNumber(value),
                  style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: selected ? p.textPrimary : p.textSecondary)),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Rest 1:30" pill on each exercise card; opens the per-exercise rest sheet.
class _RestChip extends StatelessWidget {
  const _RestChip({required this.seconds, required this.onTap});
  final int seconds;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final br = BorderRadius.circular(AppRadii.pill);
    return Semantics(
      button: true,
      label: 'Rest ${formatDuration(seconds)}, change',
      onTap: onTap,
      excludeSemantics: true,
      // The pill stays compact; taps in the padding around it count too, so
      // the target is 48 dp tall.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: onTap,
                borderRadius: br,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    borderRadius: br,
                    border: Border.all(color: p.controlBorder),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.hourglass_bottom_rounded, size: 15, color: p.accent),
                      const SizedBox(width: 4),
                      Text('Rest ${formatDuration(seconds)}',
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                      const SizedBox(width: 2),
                      Icon(Icons.chevron_right_rounded, size: 16, color: p.textTertiary),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
