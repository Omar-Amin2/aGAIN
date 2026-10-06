import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/experience_level.dart';
import '../models/set_entry.dart';
import '../models/workout_session.dart';
import '../screens/workout_launcher.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../services/stats_service.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/date_grouping.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import 'buttons.dart';
import 'common.dart';
import 'effort_picker.dart';
import 'glass.dart';
import 'save_as_routine.dart';

/// The routine's name now, else the name the workout was done under (a
/// repeated workout, a routine since deleted), else "Freeform workout".
String sessionTitle(BuildContext context, WorkoutSession s) {
  if (s.routineId == null) return s.name ?? 'Freeform workout';
  return context.read<RoutineStore>().find(s.routineId)?.name ?? s.name ?? 'Workout';
}

class SessionTile extends StatelessWidget {
  const SessionTile({super.key, required this.session, this.showDay = true});

  final WorkoutSession session;
  final bool showDay;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    context.watch<RoutineStore>();
    final sets = context.watch<HistoryStore>().setsFor(session.id);
    final volume = StatsService.totalVolume(sets);
    final when = showDay
        ? '${relativeDay(session.date)} · ${DateFormat.jm().format(session.date)}'
        : DateFormat.jm().format(session.date);

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: GlassPanel(
        radius: AppRadii.md,
        padding: const EdgeInsets.all(AppSpacing.cardInset),
        onTap: () => showSessionDetail(context, session),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: p.glassFillStrong,
                borderRadius: BorderRadius.circular(AppRadii.sm),
              ),
              child: Icon(
                session.routineId == null ? Icons.bolt_rounded : Icons.fitness_center_rounded,
                color: p.accent,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(sessionTitle(context, session),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  const SizedBox(height: 2),
                  Text(
                    '$when · ${formatWorkoutLength(session.durationSeconds)}',
                    style: TextStyle(color: p.textSecondary, fontSize: 12.5),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('${formatCompact(unit.fromKg(volume))} ${unit.label}',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(plural(StatsService.setCount(sets), 'set'),
                    style: TextStyle(color: p.textTertiary, fontSize: 12)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showSessionDetail(BuildContext context, WorkoutSession session) {
  return showGlassSheet<void>(
    context,
    builder: (ctx) => _SessionDetail(session: session),
  );
}

class _SessionDetail extends StatelessWidget {
  const _SessionDetail({required this.session});
  final WorkoutSession session;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final library = context.watch<LibraryStore>();
    final sets = context.watch<HistoryStore>().setsFor(session.id);
    final byExercise = <String, List<SetEntry>>{};
    for (final s in sets) {
      byExercise.putIfAbsent(s.exerciseId, () => []).add(s);
    }

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(sessionTitle(context, session),
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            '${DateFormat('EEEE, MMM d · h:mm a').format(session.date)} · '
            '${formatWorkoutLength(session.durationSeconds)}',
            style: context.secondaryText,
          ),
          const SizedBox(height: 2),
          Text('Tap a set to correct it.', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: AppSpacing.md),
          for (final entry in byExercise.entries) ...[
            const SizedBox(height: AppSpacing.md),
            Text(library.find(entry.key)?.name ?? 'Exercise',
                style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            for (final s in entry.value)
              InkWell(
                borderRadius: BorderRadius.circular(AppRadii.sm),
                onTap: () => _editSet(context, s, unit),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 48,
                        child: Text('Set ${s.setNumber}',
                            style: TextStyle(color: p.textTertiary, fontSize: 13)),
                      ),
                      if (s.side != null)
                        SizedBox(
                          width: 44,
                          child: Text(s.side!.label,
                              style: TextStyle(color: p.textSecondary, fontSize: 13)),
                        ),
                      Expanded(
                        child: Text('${s.actualReps} × ${unit.format(s.actualWeight)}'),
                      ),
                      if (s.rpe != null)
                        Text('RPE ${formatNumber(s.rpe!)}',
                            style: TextStyle(color: p.textSecondary, fontSize: 13))
                      else if (s.effort != null)
                        Text(s.effort!.label,
                            style: TextStyle(color: p.textSecondary, fontSize: 13)),
                      const SizedBox(width: 6),
                      Icon(Icons.edit_outlined, size: 16, color: p.textTertiary),
                    ],
                  ),
                ),
              ),
          ],
          const SizedBox(height: AppSpacing.xl),
          // Do it again, or keep it as a plan (roadmap P3 item 13).
          if (session.isFinished) ...[
            Row(
              children: [
                Expanded(
                  child: GlassButton(
                    label: 'Repeat workout',
                    icon: Icons.replay_rounded,
                    expand: true,
                    onPressed: () {
                      // The navigator outlives this sheet.
                      final host = Navigator.of(context).context;
                      Navigator.pop(context);
                      startWorkout(host, repeat: session);
                    },
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: GlassButton(
                    label: 'Save as routine',
                    icon: Icons.bookmark_add_outlined,
                    expand: true,
                    onPressed: () => showSaveAsRoutineSheet(context, session),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          GlassButton(
            label: 'Delete workout',
            icon: Icons.delete_outline_rounded,
            color: p.dangerText,
            expand: true,
            onPressed: () async {
              final ok = await confirmDialog(
                context,
                title: 'Delete workout?',
                message: 'This removes the session and all of its sets.',
              );
              if (!ok || !context.mounted) return;
              final history = context.read<HistoryStore>();
              Navigator.pop(context);
              await history.deleteSession(session.id);
            },
          ),
        ],
      ),
    );
  }
}

/// Correct or delete a set in a finished workout.
Future<void> _editSet(BuildContext context, SetEntry set, WeightUnit unit) {
  return showGlassSheet<void>(context, builder: (_) => _EditSetForm(set: set, unit: unit));
}

class _EditSetForm extends StatefulWidget {
  const _EditSetForm({required this.set, required this.unit});
  final SetEntry set;
  final WeightUnit unit;

  @override
  State<_EditSetForm> createState() => _EditSetFormState();
}

class _EditSetFormState extends State<_EditSetForm> {
  final _form = GlobalKey<FormState>();
  late final _reps = TextEditingController(text: '${widget.set.actualReps}');
  late final _weight =
      TextEditingController(text: formatNumber(widget.unit.fromKg(widget.set.actualWeight)));
  late double? _rpe = widget.set.rpe;
  late Effort? _effort = widget.set.effort;

  @override
  void dispose() {
    _reps.dispose();
    _weight.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final history = context.read<HistoryStore>();
    final nav = Navigator.of(context);
    await history.updateSet(widget.set.copyWith(
      actualReps: int.parse(_reps.text.trim()),
      actualWeight: widget.unit.toKg(Validators.parseDouble(_weight.text)!),
      rpe: () => _rpe,
      effort: () => _effort,
    ));
    nav.pop();
  }

  Future<void> _delete() async {
    final side = widget.set.side;
    final ok = await confirmDialog(
      context,
      title: 'Delete set ${widget.set.setNumber}?',
      message: side == null
          ? 'Later sets are renumbered.'
          : 'Both sides of this set are removed and later sets are renumbered.',
    );
    if (!ok || !mounted) return;
    final history = context.read<HistoryStore>();
    final nav = Navigator.of(context);
    await history.deleteSet(widget.set);
    nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final scale = context.select<SettingsController, EffortScale>((s) => s.effortScale);
    final digits = [FilteringTextInputFormatter.allow(RegExp(r'[0-9]'))];
    final decimal = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];
    return SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Set ${widget.set.setNumber}'
              '${widget.set.side == null ? '' : ', ${widget.set.side!.label.toLowerCase()} side'}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: AppSpacing.lg),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _reps,
                    keyboardType: TextInputType.number,
                    inputFormatters: digits,
                    decoration: const InputDecoration(labelText: 'Reps'),
                    validator: (v) => Validators.positiveInt(v),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: TextFormField(
                    controller: _weight,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: decimal,
                    decoration: InputDecoration(labelText: 'Weight (${widget.unit.label})'),
                    validator: Validators.nonNegativeDouble,
                  ),
                ),
              ],
            ),
            // The workout's effort picker, in the scale chosen in Settings.
            if (scale != EffortScale.off) ...[
              const SizedBox(height: AppSpacing.md),
              Text('Effort', style: TextStyle(color: p.textSecondary)),
              EffortPicker(
                scale: scale,
                rpe: _rpe,
                effort: _effort,
                setName: 'set ${widget.set.setNumber}',
                onInfo: () => showEffortGuide(context, scale),
                onChanged: (rpe, effort) => setState(() {
                  _rpe = rpe;
                  _effort = effort;
                }),
              ),
            ],
            const SizedBox(height: AppSpacing.xl),
            PrimaryButton(label: 'Save set', onPressed: _save),
            const SizedBox(height: AppSpacing.md),
            GlassButton(
              label: 'Delete set',
              icon: Icons.delete_outline_rounded,
              color: p.dangerText,
              expand: true,
              onPressed: _delete,
            ),
          ],
        ),
      ),
    );
  }
}
