import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../buttons.dart';
import '../common.dart';
import '../keyboard_dismiss.dart';
import '../workout_timing.dart';
import '../../l10n/l10n.dart';

/// Finishing a past workout (History's "Log a past workout", H19): Finish
/// workout? with [message] (what was logged), and how long it took. It was
/// typed in after the fact, so the minutes spent typing it in are not its
/// length: [estimate] (from its sets and rests,
/// `ActiveSessionController.estimatedLength`) is offered, for the lifter to
/// change in 5-minute steps or by typing. Nor is the time logging began
/// the time it started: [start] (the time of day the workout began) is
/// offered to change too (F59), before it is saved, as Apple Health gets
/// it once, at the finish. Through [showGlassSheet], so the X (or a drag)
/// leaves the workout open, as the dialog's Cancel does. Returns the time
/// it started and its length, or null.
Future<({TimeOfDay start, Duration length})?> showPastWorkoutFinishSheet(
  BuildContext context, {
  required String message,
  required Duration estimate,
  required TimeOfDay start,
  Duration max = const Duration(hours: 24),
}) =>
    showGlassSheet<({TimeOfDay start, Duration length})>(
      context,
      builder: (_) => _PastWorkoutFinishSheet(message: message, estimate: estimate, start: start, max: max),
    );

class _PastWorkoutFinishSheet extends StatefulWidget {
  const _PastWorkoutFinishSheet(
      {required this.message, required this.estimate, required this.start, required this.max});

  final String message;
  final Duration estimate;
  final TimeOfDay start;
  final Duration max;

  @override
  State<_PastWorkoutFinishSheet> createState() => _PastWorkoutFinishSheetState();
}

class _PastWorkoutFinishSheetState extends State<_PastWorkoutFinishSheet> {
  late final _minutes = TextEditingController(text: '${widget.estimate.inMinutes}');
  late TimeOfDay _start = widget.start;
  String? _error;

  /// While the minutes are focused, iOS's bar over the number pad (no
  /// return key) says Finish and finishes, as Android's done key does.
  final _focus = FocusNode();
  late final VoidCallback _unbindDone;

  @override
  void initState() {
    super.initState();
    _unbindDone = bindKeyboardDone([_focus], KeyboardDoneAction(tr('Finish'), _finish));
  }

  @override
  void dispose() {
    _unbindDone();
    _focus.dispose();
    _minutes.dispose();
    super.dispose();
  }

  Future<void> _pickStart() async {
    final picked = await showTimePicker(context: context, initialTime: _start, helpText: tr('Workout started at'));
    if (picked != null && mounted) setState(() => _start = picked);
  }

  void _finish() {
    final minutes = WorkoutLengthField.minutesOf(_minutes);
    if (minutes == null || minutes < 1 || minutes > widget.max.inMinutes) {
      setState(() => _error = tr('Enter 1 to {0} minutes.', [widget.max.inMinutes]));
      // Kept up and reselected, to type it again.
      _focus.requestFocus();
      _minutes.selection = TextSelection(baseOffset: 0, extentOffset: _minutes.text.length);
      return;
    }
    Navigator.pop(context, (start: _start, length: Duration(minutes: minutes)));
  }

  @override
  Widget build(BuildContext context) {
    final time = formatTimeOfDay(context, _start);
    // Scrolls with the keyboard up, or at large text; Finish stays in view
    // under it.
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
                Text(tr('Finish workout?'), style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 4),
                Text(widget.message, style: context.secondaryText),
                const SizedBox(height: AppSpacing.md),
                TimingRow(
                  icon: Icons.schedule_rounded,
                  label: tr('Started at'),
                  value: time,
                  semanticLabel: tr('Started at {0}. Change', [time]),
                  onTap: _pickStart,
                ),
                const SizedBox(height: AppSpacing.md),
                Text(tr('How long did it take?'), style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(tr('Worked out from your sets and rests. Change it if you remember.'),
                    style: context.secondaryText),
                const SizedBox(height: AppSpacing.sm),
                WorkoutLengthField(
                  controller: _minutes,
                  maxMinutes: widget.max.inMinutes,
                  focusNode: _focus,
                  error: _error,
                  onChanged: () => setState(() => _error = null),
                  onSubmitted: _finish,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        PrimaryButton(label: tr('Finish'), onPressed: _finish),
      ],
    );
  }
}
