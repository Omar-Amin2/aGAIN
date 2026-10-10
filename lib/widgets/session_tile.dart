import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../db/repositories/session_repository.dart';
import '../models/experience_level.dart';
import '../models/set_entry.dart';
import '../models/workout_session.dart';
import '../screens/workout_launcher.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/live_workout.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../services/stats_service.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/date_grouping.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import 'adaptive.dart';
import 'buttons.dart';
import 'common.dart';
import 'effort_picker.dart';
import 'glass.dart';
import 'save_as_routine.dart';
import 'volume_context.dart';

/// An imported workout's own title (the other app's); else the routine's
/// name now, else the name the workout was done under (a repeated workout,
/// a routine since deleted), else "Freeform workout".
String sessionTitle(BuildContext context, WorkoutSession s) {
  if (s.isImported && s.name != null) return s.name!;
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
    final volume = StatsService.totalVolume(sets, rules: context.watchVolumeRules(), on: session.date);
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

/// Where [session] starts once moved to [day]: the same time of day, so
/// the move changes only the date (its length is kept by the caller). A
/// workout can't end in the future, so moved to today at a time still to
/// come it ends [now] instead.
DateTime movedSessionStart(WorkoutSession session, DateTime day, {required DateTime now}) {
  final d = session.date;
  final start =
      DateTime(day.year, day.month, day.day, d.hour, d.minute, d.second, d.millisecond);
  final latest = now.subtract(Duration(seconds: session.durationSeconds));
  return start.isAfter(latest) ? latest : start;
}

class _SessionDetail extends StatefulWidget {
  const _SessionDetail({required this.session});

  /// The workout as it was when the sheet opened; the sheet follows the
  /// stored one (a changed date) while it is open.
  final WorkoutSession session;

  @override
  State<_SessionDetail> createState() => _SessionDetailState();
}

class _SessionDetailState extends State<_SessionDetail> {
  String? _dateError;

  /// "Change date": the slide's `showDatePicker(...).then(...)`, with
  /// null for a cancelled picker. The workout keeps its time of day and
  /// its length; its sets move with it.
  void _changeDate(WorkoutSession session) {
    final history = context.read<HistoryStore>();
    final now = clock.now();
    final today = DateUtils.dateOnly(now);
    // From 2000, so old logs brought in from elsewhere stay valid.
    final first = DateTime(2000);
    final day = DateUtils.dateOnly(session.date);
    setState(() => _dateError = null);
    showDatePicker(
      context: context,
      initialDate: day.isAfter(today) ? today : (day.isBefore(first) ? first : day),
      firstDate: first,
      lastDate: today,
      currentDate: now,
      helpText: 'Workout date',
    ).then((picked) async {
      if (picked == null || DateUtils.isSameDay(picked, session.date)) return;
      try {
        await history.updateTiming(session.id,
            start: movedSessionStart(session, picked, now: clock.now()));
      } catch (_) {
        if (mounted) setState(() => _dateError = 'Couldn\'t change the date. Try again.');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final library = context.watch<LibraryStore>();
    final history = context.watch<HistoryStore>();
    final session = history.find(widget.session.id) ?? widget.session;
    final sets = history.setsFor(session.id);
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
          _DateLine(
            text: '${DateFormat('EEEE, MMM d · h:mm a').format(session.date)} · '
                '${formatWorkoutLength(session.durationSeconds)}',
            // Logged on the wrong day (a late finish, a backfill).
            action: session.isFinished
                ? AdaptiveTextButton(label: 'Change date', onPressed: () => _changeDate(session))
                : null,
          ),
          if (_dateError != null) InlineError(_dateError!),
          const SizedBox(height: 2),
          Text('Tap a set to correct it.', style: Theme.of(context).textTheme.bodySmall),
          if (session.notes?.trim() case final notes? when notes.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            _WorkoutNotes(notes),
          ],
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
          // Do it again, or keep it as a plan (roadmap P3 item 13). Not
          // again while a workout's screen is up under this sheet (opened
          // from an exercise's History in a workout): a second workout
          // screen would stack on the first, and the lock screen's
          // actions follow one at a time (`LiveWorkout`).
          if (session.isFinished) ...[
            Row(
              children: [
                if (!(context.read<LiveWorkout?>()?.onScreen ?? false)) ...[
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
                ],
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
                message: 'It moves to Recently deleted, where you can restore it for '
                    '${SessionRepository.deletedRetention.inDays} days.',
              );
              if (!ok || !context.mounted) return;
              final history = context.read<HistoryStore>();
              final messenger = ScaffoldMessenger.of(context);
              Navigator.pop(context);
              await history.deleteSession(session.id);
              messenger
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(
                  content: const Text('Workout moved to Recently deleted.'),
                  // Recently deleted also restores it, so the bar can go.
                  persist: false,
                  action: SnackBarAction(
                    label: 'Undo',
                    onPressed: () => history.restoreSession(session.id),
                  ),
                ));
            },
          ),
        ],
      ),
    );
  }
}

/// The detail's date and length, with Change date beside it, or under it
/// at large text ([isLargeText]).
class _DateLine extends StatelessWidget {
  const _DateLine({required this.text, this.action});
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final line = Text(text, style: context.secondaryText);
    if (action == null) return line;
    if (isLargeText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [line, action!],
      );
    }
    return Row(children: [Expanded(child: line), action!]);
  }
}

/// The workout's notes, read-only and selectable: the lifter's, and for an
/// imported workout the other app's workout and exercise notes and the
/// sets this version can't store (timed or distance ones).
class _WorkoutNotes extends StatelessWidget {
  const _WorkoutNotes(this.notes);
  final String notes;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: p.glassFill,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: p.glassBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.notes_rounded, size: 16, color: p.textSecondary),
              const SizedBox(width: 6),
              Text('Notes',
                  style: TextStyle(
                      color: p.textSecondary, fontSize: 13, fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 6),
          SelectableText(notes, style: TextStyle(color: p.textPrimary, fontSize: 14)),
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
    final history = context.read<HistoryStore>();
    final e = widget.set;
    // The workout's only set: deleting it deletes the workout.
    final last = history
        .setsFor(e.sessionId)
        .every((s) => s.exerciseId == e.exerciseId && s.setNumber == e.setNumber);
    final ok = await confirmDialog(
      context,
      title: 'Delete set ${widget.set.setNumber}?',
      message: last
          ? 'It\'s the workout\'s only set, so the workout moves to Recently deleted.'
          : side == null
              ? 'Later sets are renumbered.'
              : 'Both sides of this set are removed and later sets are renumbered.',
    );
    if (!ok || !mounted) return;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    await history.deleteSet(widget.set);
    nav.pop();
    if (last) {
      nav.pop(); // the workout's sheet
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: const Text('Workout moved to Recently deleted.'),
          persist: false,
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => history.restoreSession(e.sessionId),
          ),
        ));
    }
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
