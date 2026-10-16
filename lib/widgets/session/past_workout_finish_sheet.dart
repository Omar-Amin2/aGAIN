import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../buttons.dart';
import '../common.dart';
import '../keyboard_dismiss.dart';
import '../../l10n/l10n.dart';

/// Finishing a past workout (History's "Log a past workout", H19): Finish
/// workout? with [message] (what was logged), and how long it took. It was
/// typed in after the fact, so the minutes spent typing it in are not its
/// length: [estimate] (from its sets and rests,
/// `ActiveSessionController.estimatedLength`) is offered, for the lifter to
/// change in 5-minute steps or by typing. Through [showGlassSheet], so the
/// X (or a drag) leaves the workout open, as the dialog's Cancel does.
/// Returns the length, or null.
Future<Duration?> showPastWorkoutFinishSheet(
  BuildContext context, {
  required String message,
  required Duration estimate,
  Duration max = const Duration(hours: 24),
}) =>
    showGlassSheet<Duration>(
      context,
      builder: (_) => _PastWorkoutFinishSheet(message: message, estimate: estimate, max: max),
    );

class _PastWorkoutFinishSheet extends StatefulWidget {
  const _PastWorkoutFinishSheet({required this.message, required this.estimate, required this.max});

  final String message;
  final Duration estimate;
  final Duration max;

  @override
  State<_PastWorkoutFinishSheet> createState() => _PastWorkoutFinishSheetState();
}

class _PastWorkoutFinishSheetState extends State<_PastWorkoutFinishSheet> {
  late final _minutes = TextEditingController(text: '${widget.estimate.inMinutes}');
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

  int? get _value => int.tryParse(_minutes.text.trim());

  /// The minutes moved by [by], on the 5-minute grid, within the limits.
  void _step(int by) {
    final now = _value ?? widget.estimate.inMinutes;
    final next = ((now / 5).round() * 5 + by).clamp(5, widget.max.inMinutes);
    setState(() {
      _minutes.text = '$next';
      _error = null;
    });
  }

  void _finish() {
    final minutes = _value;
    if (minutes == null || minutes < 1 || minutes > widget.max.inMinutes) {
      setState(() => _error = tr('Enter 1 to {0} minutes.', [widget.max.inMinutes]));
      // Kept up and reselected, to type it again.
      _focus.requestFocus();
      _minutes.selection = TextSelection(baseOffset: 0, extentOffset: _minutes.text.length);
      return;
    }
    Navigator.pop(context, Duration(minutes: minutes));
  }

  @override
  Widget build(BuildContext context) {
    // Scrolls with the keyboard up, or at large text.
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Finish workout?'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(widget.message, style: context.secondaryText),
          const SizedBox(height: AppSpacing.lg),
          Text(tr('How long did it take?'), style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(tr('Worked out from your sets and rests. Change it if you remember.'), style: context.secondaryText),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              IconButton(
                tooltip: tr('5 minutes less'),
                icon: const Icon(Icons.remove_rounded),
                onPressed: () => _step(-5),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: TextField(
                  controller: _minutes,
                  focusNode: _focus,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
                  textAlign: TextAlign.center,
                  textInputAction: TextInputAction.done,
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  onSubmitted: (_) => _finish(),
                  decoration: InputDecoration(
                    labelText: tr('Length'),
                    suffixText: tr('min'),
                    errorText: _error,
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
          ),
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(label: tr('Finish'), onPressed: _finish),
        ],
      ),
    );
  }
}
