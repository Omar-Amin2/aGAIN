import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/exercise.dart';
import '../models/set_entry.dart';
import '../services/rest_alert_service.dart';
import '../state/active_session_controller.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/rest_timer_controller.dart';
import '../state/settings_controller.dart';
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
  late final _rest = RestTimerController(
    defaultSeconds: context.read<SettingsController>().defaultRestSeconds,
    alerts: context.read<SettingsController>().restAlerts
        ? context.read<RestAlertService>()
        : null,
  );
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

  Future<void> _finish() async {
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
    final unit = context.read<SettingsController>().unit;
    final ok = await confirmDialog(
      context,
      title: 'Finish workout?',
      message:
          '${plural(_c.totalSets, 'set')}, ${formatCompact(unit.fromKg(_c.totalVolume))} ${unit.label} lifted in total.',
      confirmLabel: 'Finish',
      destructive: false,
    );
    if (ok) await _close(save: true);
  }

  Future<void> _close({required bool save}) async {
    _closing = true;
    final history = context.read<HistoryStore>();
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final saved = save ? await _c.finish() : false;
    if (!save) await _c.discard();
    await history.load();
    nav.pop();
    if (saved) {
      messenger.showSnackBar(const SnackBar(content: Text('Workout saved 💪')));
    }
  }

  Future<void> _onBack() async {
    final p = context.palette;
    final choice = await showGlassSheet<_ExitChoice>(
      context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Leave workout?', style: Theme.of(ctx).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text('Sets you\'ve logged are already saved.',
              style: Theme.of(ctx).textTheme.bodyMedium),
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
            color: p.danger,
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
        await _finish();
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
          body: Column(
            children: [
              _Header(onClose: _onBack, onFinish: _finish),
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
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.onClose, required this.onFinish});
  final VoidCallback onClose;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ActiveSessionController>();
    final unit = context.watch<SettingsController>().unit;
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
          PrimaryButton(label: 'Finish', expand: false, height: 44, onPressed: onFinish),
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
    final s = DateTime.now().difference(widget.start).inSeconds;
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
            _TimerButton(label: '−15', onTap: () => rest.adjust(-15)),
            const SizedBox(width: 6),
            _TimerButton(label: '+15', onTap: () => rest.adjust(15)),
            const SizedBox(width: 6),
            running
                ? _TimerButton(label: 'Skip', onTap: rest.skip, emphasized: true)
                : _TimerButton(label: 'Start', onTap: rest.start, emphasized: true),
          ],
        ),
      ),
    );
  }
}

class _TimerButton extends StatelessWidget {
  const _TimerButton({required this.label, required this.onTap, this.emphasized = false});
  final String label;
  final VoidCallback onTap;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: Container(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.pill),
            color: emphasized ? p.primary : p.glassFill,
            border: emphasized ? null : Border.all(color: p.glassBorder),
          ),
          child: Text(label,
              style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                  color: emphasized ? p.onPrimary : p.textPrimary)),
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

  Future<void> _log(BuildContext context, ({int setNumber, Side? side}) slot) async {
    final c = context.read<ActiveSessionController>();
    final rest = context.read<RestTimerController>();
    HapticFeedback.lightImpact();
    // Single-side sets: go straight to the other side; rest after both.
    final firstSide =
        slot.side != null && !item.sets.any((s) => s.setNumber == slot.setNumber);
    if (!firstSide) rest.start(item.restSeconds, item.exercise.name);
    final error = await c.logSet(item, setNumber: slot.setNumber, side: slot.side);
    if (error != null && context.mounted) {
      if (!firstSide) rest.skip();
      showSnack(context, error);
    }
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
                  style: Theme.of(ctx).textTheme.bodyMedium),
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
                  for (final preset in const [60, 90, 120, 180, 300])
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
    final ctrl = TextEditingController(text: formatNumber(unit.fromKg(item.draftWeight)));
    final formKey = GlobalKey<FormState>();
    final value = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Weight (${unit.label})'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: ctrl,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            validator: Validators.nonNegativeDouble,
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(ctx, Validators.parseDouble(ctrl.text));
              }
            },
            child: const Text('Set'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (value != null) c.updateDraft(item, weight: unit.toKg(value));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = context.read<ActiveSessionController>();
    final unit = context.watch<SettingsController>().unit;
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
              GestureDetector(
                onTap: () => showExerciseDetails(context, item.exercise),
                child: ExerciseThumb(exercise: item.exercise, size: 44, showCameraBadge: true),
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
                          color: item.targetMet ? p.success : p.textPrimary)),
                )
              else if (item.sets.isEmpty)
                IconButton(
                  tooltip: 'Remove exercise',
                  icon: Icon(Icons.close_rounded, color: p.textTertiary),
                  onPressed: () => c.removeExercise(item),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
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
                  onMinus: item.draftReps > 1
                      ? () => c.updateDraft(item, reps: item.draftReps - 1)
                      : null,
                  onPlus: () => c.updateDraft(item, reps: item.draftReps + 1),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: _Stepper(
                  label: 'Weight (${unit.label})',
                  value: unit.format(item.draftWeight, withUnit: false),
                  onTapValue: () => _editWeight(context, unit),
                  onMinus: item.draftWeight > 0
                      ? () {
                          final next = unit.fromKg(item.draftWeight) - unit.step;
                          c.updateDraft(item, weight: next <= 0 ? 0 : unit.toKg(next));
                        }
                      : null,
                  onPlus: () => c.updateDraft(item,
                      weight: unit.toKg(unit.fromKg(item.draftWeight) + unit.step)),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Semantics(
                button: true,
                label: 'What is RPE?',
                child: GestureDetector(
                  onTap: () => _explainRpe(context),
                  child: Row(
                    children: [
                      Text('RPE',
                          style: TextStyle(
                              color: p.textSecondary, fontSize: 13, fontWeight: FontWeight.w700)),
                      const SizedBox(width: 2),
                      Icon(Icons.info_outline_rounded, size: 15, color: p.textTertiary),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              for (final r in const [6.0, 7.0, 8.0, 9.0, 10.0])
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: _RpeChip(
                      value: r,
                      selected: item.draftRpe == r,
                      onTap: () => item.draftRpe == r
                          ? c.updateDraft(item, clearRpe: true)
                          : c.updateDraft(item, rpe: r),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          PrimaryButton(
            label: slot.side == null
                ? 'Log set ${slot.setNumber}'
                : 'Log set ${slot.setNumber}, ${slot.side!.label.toLowerCase()} side',
            icon: Icons.check_rounded,
            height: 48,
            onPressed: () => _log(context, slot),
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
          'you could have done. It\'s optional; tap a number after a set to record it.',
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
        child: Icon(Icons.delete_outline_rounded, color: p.danger),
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
                          Text('RPE ${formatNumber(s.rpe!)}',
                              style: TextStyle(color: p.textSecondary, fontSize: 13)),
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
    required this.onMinus,
    required this.onPlus,
    this.onTapValue,
  });

  final String label;
  final String value;
  final VoidCallback? onMinus;
  final VoidCallback? onPlus;
  final VoidCallback? onTapValue;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget btn(IconData icon, VoidCallback? onTap, String tip) => Semantics(
          button: true,
          label: tip,
          child: InkResponse(
            onTap: onTap,
            radius: 22,
            child: SizedBox.square(
              dimension: 40,
              child: Icon(icon, color: onTap == null ? p.textTertiary : p.textPrimary),
            ),
          ),
        );
    return Container(
      decoration: BoxDecoration(
        color: p.glassFill,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: p.glassBorder),
      ),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          Text(label, style: TextStyle(color: p.textTertiary, fontSize: 11)),
          Row(
            children: [
              btn(Icons.remove_rounded, onMinus, 'Decrease $label'),
              Expanded(
                child: GestureDetector(
                  onTap: onTapValue,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(value,
                        style: AppType.numeral(30, color: p.textPrimary).copyWith(
                          decoration: onTapValue != null ? TextDecoration.underline : null,
                          decorationColor: p.textTertiary,
                          decorationStyle: TextDecorationStyle.dotted,
                        )),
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

class _RpeChip extends StatelessWidget {
  const _RpeChip({required this.value, required this.selected, required this.onTap});
  final double value;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: 32,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadii.pill),
          color: selected ? p.accent.withValues(alpha: 0.25) : Colors.transparent,
          border: Border.all(color: selected ? p.accent : p.glassBorder),
        ),
        child: Text(formatNumber(value),
            style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 13,
                color: selected ? p.textPrimary : p.textSecondary)),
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
    return Semantics(
      button: true,
      label: 'Rest ${formatDuration(seconds)}, change',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.pill),
            border: Border.all(color: p.glassBorder),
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
    );
  }
}
