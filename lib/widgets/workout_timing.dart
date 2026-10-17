import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/workout_session.dart';
import '../services/health_exporter.dart';
import '../state/history_store.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/date_grouping.dart';
import 'buttons.dart';
import 'common.dart';
import '../l10n/l10n.dart';

/// A workout's length can be 1 minute to 24 hours, as the finish of a past
/// workout allows (`ActiveSessionController.maxLength`).
const kMaxWorkoutMinutes = 24 * 60;

/// [time] as the phone shows times: 24-hour where it is set so, in the
/// app's language.
String formatTimeOfDay(BuildContext context, TimeOfDay time) => MaterialLocalizations.of(context)
    .formatTimeOfDay(time, alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context));

/// One of a workout's timings ("Started at 18:00 ›"), a 48 dp row that opens
/// its picker: the Duration sheet's row, shared by the past workout's finish
/// and History's Date and time (F59). At large text ([isLargeText]) the
/// value goes under its label, as History's date line does.
class TimingRow extends StatelessWidget {
  const TimingRow({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.semanticLabel,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;

  /// "Started at 18:00. Change".
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final name = Text(label, style: const TextStyle(fontWeight: FontWeight.w600));
    final shown = Text(value,
        style: TextStyle(
          color: p.textPrimary,
          fontWeight: FontWeight.w700,
          fontFeatures: const [FontFeature.tabularFigures()],
        ));
    final large = isLargeText(context);
    return Semantics(
      button: true,
      label: semanticLabel,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Icon(icon, color: p.accent, size: 20),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: large
                    ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [name, shown])
                    : Row(children: [Expanded(child: name), shown]),
              ),
              Icon(Icons.chevron_right_rounded, color: p.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}

/// A workout's length in minutes (F59): − and + move it on a 5-minute grid,
/// within 5 and [maxMinutes], and the field between them takes one typed.
/// The past workout's finish and History's Date and time share it.
class WorkoutLengthField extends StatelessWidget {
  const WorkoutLengthField({
    super.key,
    required this.controller,
    this.maxMinutes = kMaxWorkoutMinutes,
    this.focusNode,
    this.error,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final int maxMinutes;
  final FocusNode? focusNode;
  final String? error;

  /// The minutes changed, typed or stepped.
  final VoidCallback? onChanged;
  final VoidCallback? onSubmitted;

  /// The minutes [controller] holds, or null for none.
  static int? minutesOf(TextEditingController controller) => int.tryParse(controller.text.trim());

  void _step(int by) {
    final now = minutesOf(controller) ?? 0;
    final next = ((now / 5).round() * 5 + by).clamp(5, maxMinutes);
    controller.text = '$next';
    onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          tooltip: tr('5 minutes less'),
          icon: const Icon(Icons.remove_rounded),
          onPressed: () => _step(-5),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
            textAlign: TextAlign.center,
            textInputAction: TextInputAction.done,
            onChanged: (_) => onChanged?.call(),
            onSubmitted: (_) => onSubmitted?.call(),
            decoration: InputDecoration(
              labelText: tr('Length'),
              suffixText: tr('min'),
              errorText: error,
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        IconButton(
          tooltip: tr('5 minutes more'),
          icon: const Icon(Icons.add_rounded),
          onPressed: () => _step(5),
        ),
      ],
    );
  }
}

/// History's "Date and time" for a finished workout (F59): its date, the
/// time it started and its length, each its own row, saved together. Only
/// what changed is written, so a date moved keeps a 47:23 length as it is
/// (Trends reads it). A date moved alone keeps the time of day, and moved to
/// today at an hour still to come it ends now ([movedSessionStart]); a time
/// or a length the lifter set that would end after now is turned down with
/// a message instead of changed for them.
Future<void> showWorkoutTimingSheet(BuildContext context, WorkoutSession session) => showGlassSheet<void>(
      context,
      builder: (_) => _WorkoutTimingSheet(session: session),
    );

class _WorkoutTimingSheet extends StatefulWidget {
  const _WorkoutTimingSheet({required this.session});

  final WorkoutSession session;

  @override
  State<_WorkoutTimingSheet> createState() => _WorkoutTimingSheetState();
}

class _WorkoutTimingSheetState extends State<_WorkoutTimingSheet> {
  WorkoutSession get _session => widget.session;
  late DateTime _day = DateUtils.dateOnly(_session.date);
  late TimeOfDay _time = TimeOfDay.fromDateTime(_session.date);
  late final int _storedMinutes = (_session.durationSeconds / 60).round();
  late final _minutes = TextEditingController(text: '$_storedMinutes');
  String? _lengthError;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _minutes.dispose();
    super.dispose();
  }

  Future<void> _pickDay() async {
    final now = clock.now();
    final today = DateUtils.dateOnly(now);
    // From 2000, so old logs brought in from elsewhere stay valid.
    final first = DateTime(2000);
    final picked = await showDatePicker(
      context: context,
      initialDate: _day.isAfter(today) ? today : (_day.isBefore(first) ? first : _day),
      firstDate: first,
      lastDate: today,
      currentDate: now,
      helpText: tr('Workout date'),
    );
    if (picked != null && mounted) {
      setState(() {
        _day = DateUtils.dateOnly(picked);
        _error = null;
      });
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time, helpText: tr('Workout started at'));
    if (picked != null && mounted) {
      setState(() {
        _time = picked;
        _error = null;
      });
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final minutes = WorkoutLengthField.minutesOf(_minutes);
    if (minutes == null || minutes < 1 || minutes > kMaxWorkoutMinutes) {
      setState(() => _lengthError = tr('Enter 1 to {0} minutes.', [kMaxWorkoutMinutes]));
      return;
    }
    final s = _session;
    final timeMoved = _time != TimeOfDay.fromDateTime(s.date);
    final dayMoved = !DateUtils.isSameDay(_day, s.date);
    // Unchanged minutes keep the stored seconds: 47:23 isn't made 47:00.
    final lengthMoved = minutes != _storedMinutes;
    final seconds = lengthMoved ? minutes * 60 : s.durationSeconds;
    final now = clock.now();
    DateTime start;
    if (timeMoved) {
      start = DateTime(_day.year, _day.month, _day.day, _time.hour, _time.minute);
    } else if (dayMoved) {
      start = movedSessionStart(s.copyWith(durationSeconds: seconds), _day, now: now);
    } else {
      start = s.date;
    }
    if ((timeMoved || lengthMoved) && start.add(Duration(seconds: seconds)).isAfter(now)) {
      setState(() => _error = tr('It would end after now. Pick an earlier time or a shorter length.'));
      return;
    }
    final history = context.read<HistoryStore>();
    final nav = Navigator.of(context);
    if (start == s.date && !lengthMoved) {
      nav.pop();
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await history.updateTiming(s.id,
          start: start == s.date ? null : start, durationSeconds: lengthMoved ? seconds : null);
      if (mounted) nav.pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = tr('Couldn\'t save that change. Please try again.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final health = context.read<HealthExport?>();
    final date = DateFormat.yMMMEd().format(_day);
    final time = formatTimeOfDay(context, _time);
    // Scrolls at large text; Save stays in view under it.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr('Date and time'), style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: AppSpacing.md),
                TimingRow(
                  icon: Icons.calendar_today_rounded,
                  label: tr('Date'),
                  value: date,
                  semanticLabel: tr('Date {0}. Change', [date]),
                  onTap: _pickDay,
                ),
                TimingRow(
                  icon: Icons.schedule_rounded,
                  label: tr('Started at'),
                  value: time,
                  semanticLabel: tr('Started at {0}. Change', [time]),
                  onTap: _pickTime,
                ),
                const SizedBox(height: AppSpacing.sm),
                WorkoutLengthField(
                  controller: _minutes,
                  error: _lengthError,
                  onChanged: () {
                    if (_lengthError != null || _error != null) {
                      setState(() {
                        _lengthError = null;
                        _error = null;
                      });
                    }
                  },
                  onSubmitted: _save,
                ),
                // Health has the workout as it was saved; a change here
                // isn't sent.
                if (health != null && health.enabled) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(tr('{0} keeps the time the workout was saved with.', [health.exporter.name]),
                      style: context.secondaryText),
                ],
                if (_error != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  InlineError(_error!),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        PrimaryButton(label: tr('Save'), loading: _saving, onPressed: _saving ? null : _save),
      ],
    );
  }
}
