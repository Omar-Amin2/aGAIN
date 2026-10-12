import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/validators.dart';
import '../common.dart';
import '../keyboard_dismiss.dart';
import '../../l10n/l10n.dart';

/// How a routine exercise counts its reps: one number, or a range.
enum RepsMode { fixed, range }

/// The REPS header's sheet (hevy-reference H16, Hevy's "Rep Range" on the
/// REPS column): "Reps" or "Rep range", [current] checked. Null when
/// dismissed.
Future<RepsMode?> showRepsModeSheet(
  BuildContext context, {
  required RepsMode current,
  required String exerciseName,
}) {
  return showGlassSheet<RepsMode>(
    context,
    builder: (ctx) => _RepsModeSheet(current: current, exerciseName: exerciseName),
  );
}

class _RepsModeSheet extends StatelessWidget {
  const _RepsModeSheet({required this.current, required this.exerciseName});
  final RepsMode current;
  final String exerciseName;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget option(RepsMode mode, String title, String detail) {
      final checked = mode == current;
      void pick() => Navigator.pop(context, mode);
      // A radio: one way to count per exercise.
      return Semantics(
        inMutuallyExclusiveGroup: true,
        checked: checked,
        button: true,
        label: '$title. $detail',
        onTap: pick,
        excludeSemantics: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadii.sm),
            onTap: pick,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title,
                              style: TextStyle(
                                  fontSize: 16, fontWeight: checked ? FontWeight.w700 : FontWeight.w500)),
                          const SizedBox(height: 2),
                          Text(detail, style: TextStyle(color: p.textSecondary, fontSize: 13)),
                        ],
                      ),
                    ),
                    if (checked) Icon(Icons.check_rounded, color: p.selectionEdge),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Reps'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 2),
          Text(exerciseName, style: context.secondaryText),
          const SizedBox(height: AppSpacing.md),
          option(RepsMode.fixed, tr('Reps'), tr('One count for every set, like 8.')),
          option(RepsMode.range, tr('Rep range'),
              tr('A range like 8–12: add reps up to the top, then add weight.')),
        ],
      ),
    );
  }
}

/// What the REPS header opens on a card whose range the lifter can't edit
/// (no `builderAdvanced`, a Beginner's default; a starter program's days
/// all have ranges): what [from]–[to] means, that saving keeps it, what a
/// reps cell does to it, and "Change in Training settings" (roadmap §4.1
/// rule 3's link to the hidden control). True when the lifter chose the
/// link, so the caller opens Training settings on Advanced targets; null
/// when dismissed.
Future<bool?> showHiddenRangeSheet(
  BuildContext context, {
  required String exerciseName,
  required int from,
  required int to,
}) {
  return showGlassSheet<bool>(
    context,
    builder: (ctx) {
      final p = ctx.palette;
      final body = TextStyle(color: p.textSecondary, fontSize: 14);
      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Rep range'), style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 2),
            Text(exerciseName, style: ctx.secondaryText),
            const SizedBox(height: AppSpacing.md),
            Text(tr('Each set aims for {0}–{1} reps: add reps up to {2}, then add weight.', [from, to, to]),
                style: const TextStyle(fontSize: 15)),
            const SizedBox(height: AppSpacing.sm),
            Text(
              tr('It stays as it is when you save. Typing reps changes its bottom, and more than {0} makes it one count.', [to]),
              style: body,
            ),
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Semantics(
                button: true,
                label: tr('Change rep ranges in Training settings'),
                onTap: () => Navigator.pop(ctx, true),
                excludeSemantics: true,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(tr('Change in Training settings')),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Asks for a rep range in a dialog, "From" and "To", both whole numbers
/// with the top above the bottom. Opens with "To" selected (choosing a
/// range is choosing its top). Null when cancelled.
Future<({int from, int to})?> showRepRangeEntry(
  BuildContext context, {
  required String title,
  required int from,
  required int to,
}) {
  return showDialog<({int from, int to})>(
    context: context,
    builder: (_) => _RepRangeDialog(title: title, from: from, to: to),
  );
}

class _RepRangeDialog extends StatefulWidget {
  const _RepRangeDialog({required this.title, required this.from, required this.to});
  final String title;
  final int from;
  final int to;

  @override
  State<_RepRangeDialog> createState() => _RepRangeDialogState();
}

class _RepRangeDialogState extends State<_RepRangeDialog> {
  late final _from = TextEditingController(text: '${widget.from}');
  late final _to = TextEditingController.fromValue(TextEditingValue(
    text: '${widget.to}',
    selection: TextSelection(baseOffset: 0, extentOffset: '${widget.to}'.length),
  ));
  final _fromFocus = FocusNode();
  final _toFocus = FocusNode();
  String? _fromError;
  String? _toError;

  @override
  void initState() {
    super.initState();
    _fromFocus.addListener(_registerDoneAction);
    _toFocus.addListener(_registerDoneAction);
  }

  @override
  void dispose() {
    final done = KeyboardDismissScope.doneAction;
    if (done.value == _submit) {
      // The tree is locked while this dialog unmounts.
      scheduleMicrotask(() {
        if (done.value == _submit) done.value = null;
      });
    }
    _fromFocus.dispose();
    _toFocus.dispose();
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  /// While either field is focused, the iOS bar above the number pad
  /// submits.
  void _registerDoneAction() {
    final done = KeyboardDismissScope.doneAction;
    if (_fromFocus.hasFocus || _toFocus.hasFocus) {
      done.value = _submit;
    } else if (done.value == _submit) {
      done.value = null;
    }
  }

  static String? _count(String text) {
    final n = int.tryParse(text.trim());
    if (n == null) return tr('Whole number');
    if (n < 1) return tr('At least 1');
    if (n > Validators.maxCount) return tr('Too large');
    return null;
  }

  void _submit() {
    final fromError = _count(_from.text);
    var toError = _count(_to.text);
    final from = int.tryParse(_from.text.trim());
    final to = int.tryParse(_to.text.trim());
    if (fromError == null && toError == null && to! <= from!) toError = tr('More than {0}', [from]);
    setState(() {
      _fromError = fromError;
      _toError = toError;
    });
    if (fromError != null || toError != null) {
      final field = fromError != null ? _from : _to;
      field.selection = TextSelection(baseOffset: 0, extentOffset: field.text.length);
      (fromError != null ? _fromFocus : _toFocus).requestFocus();
      return;
    }
    Navigator.pop(context, (from: from!, to: to!));
  }

  @override
  Widget build(BuildContext context) {
    Widget field(String label, TextEditingController c, FocusNode focus, String? error,
            {bool autofocus = false, TextInputAction action = TextInputAction.next}) =>
        TextField(
          controller: c,
          focusNode: focus,
          autofocus: autofocus,
          keyboardType: TextInputType.number,
          textInputAction: action,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(labelText: label, errorText: error, errorMaxLines: 2),
          onChanged: (_) {
            if (_fromError != null || _toError != null) {
              setState(() => _fromError = _toError = null);
            }
          },
          onEditingComplete: action == TextInputAction.done ? _submit : () => _toFocus.requestFocus(),
        );
    return AlertDialog(
      title: Text(widget.title),
      content: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: field(tr('From'), _from, _fromFocus, _fromError)),
          const Padding(
            padding: EdgeInsets.fromLTRB(AppSpacing.sm, 20, AppSpacing.sm, 0),
            child: Text('–', style: TextStyle(fontSize: 18)),
          ),
          Expanded(
            child: field(tr('To'), _to, _toFocus, _toError,
                autofocus: true, action: TextInputAction.done),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
        TextButton(onPressed: _submit, child: Text(tr('Set'))),
      ],
    );
  }
}
