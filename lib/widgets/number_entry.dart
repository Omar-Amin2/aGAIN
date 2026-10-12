import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/set_format.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import 'keyboard_dismiss.dart';
import '../l10n/l10n.dart';

/// What a [showNumberEntry] field accepts. A [duration] is seconds, typed
/// as "90", "1:30" or "1:02:03" (logging.md B2), and shown as a clock.
enum NumberKind { integer, decimal, duration }

/// Asks for one number in a dialog. Returns it, or null when the dialog is
/// cancelled or submitted empty (both keep the old value).
///
/// The current value opens fully selected, so typing replaces it instead of
/// appending to it (55, then typing 60, gives 60 and not 5560). The
/// keyboard's Done key submits, and so does the iOS bar above the number
/// pad. A value outside [min]..[max] shows an error and keeps the dialog
/// open with the keyboard up and the value selected, ready to retype.
/// Submitting the untouched text returns [initial] exactly, so a value that
/// displays rounded (100 kg is 220.5 lb) doesn't drift.
Future<num?> showNumberEntry(
  BuildContext context, {
  required String title,
  required num initial,
  required NumberKind kind,
  required num min,
  required num max,
  String? suffix,
}) {
  return showDialog<num>(
    context: context,
    builder: (_) => _NumberEntryDialog(
      title: title,
      initial: initial,
      kind: kind,
      min: min,
      max: max,
      suffix: suffix,
    ),
  );
}

class _NumberEntryDialog extends StatefulWidget {
  const _NumberEntryDialog({
    required this.title,
    required this.initial,
    required this.kind,
    required this.min,
    required this.max,
    this.suffix,
  });

  final String title;
  final num initial;
  final NumberKind kind;
  final num min;
  final num max;
  final String? suffix;

  @override
  State<_NumberEntryDialog> createState() => _NumberEntryDialogState();
}

class _NumberEntryDialogState extends State<_NumberEntryDialog> {
  late final String _initialText = _format(widget.initial);
  late final _ctrl = TextEditingController.fromValue(TextEditingValue(
    text: _initialText,
    selection: TextSelection(baseOffset: 0, extentOffset: _initialText.length),
  ));
  final _focus = FocusNode();
  String? _error;

  bool get _integer => widget.kind == NumberKind.integer;
  bool get _duration => widget.kind == NumberKind.duration;

  String _format(num v) => _duration
      ? formatClock(v.round())
      : _integer
          ? '${v.round()}'
          : formatNumber(v.toDouble());

  /// "90", "1:30" or "1:02:03" as seconds; null when it isn't one.
  static int? parseDuration(String text) {
    final parts = text.trim().split(':');
    if (parts.length > 3 || parts.any((p) => int.tryParse(p) == null)) return null;
    return parts.fold<int>(0, (total, p) => total * 60 + int.parse(p));
  }

  @override
  void initState() {
    super.initState();
    _focus.addListener(_registerDoneAction);
  }

  @override
  void dispose() {
    final done = KeyboardDismissScope.doneAction;
    if (done.value == _submit) {
      // The tree is locked while this dialog unmounts, so the bar can't
      // rebuild yet.
      scheduleMicrotask(() {
        if (done.value == _submit) done.value = null;
      });
    }
    _focus.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  /// While the field is focused, the iOS bar above the number pad submits.
  void _registerDoneAction() {
    final done = KeyboardDismissScope.doneAction;
    if (_focus.hasFocus) {
      done.value = _submit;
    } else if (done.value == _submit) {
      done.value = null;
    }
  }

  void _submit() {
    final text = _ctrl.text.trim();
    if (text.isEmpty) {
      Navigator.pop(context);
      return;
    }
    if (text == _initialText) {
      Navigator.pop(context, widget.initial);
      return;
    }
    final num? value = _duration
        ? parseDuration(text)
        : _integer
            ? int.tryParse(text)
            : Validators.parseDouble(text);
    final error = switch (value) {
      null => _duration ? tr('Like 45, 1:30 or 1:02:03') : _integer ? tr('Whole number') : tr('Enter a number'),
      final v when v < widget.min => tr('At least {0}', [_format(widget.min)]),
      final v when v > widget.max => tr('Too large'),
      _ => null,
    };
    if (error != null) {
      setState(() => _error = error);
      _ctrl.selection = TextSelection(baseOffset: 0, extentOffset: _ctrl.text.length);
      _focus.requestFocus();
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _ctrl,
        focusNode: _focus,
        autofocus: true,
        keyboardType: _duration ? TextInputType.datetime : TextInputType.numberWithOptions(decimal: !_integer),
        textInputAction: TextInputAction.done,
        inputFormatters: [
          _duration
              ? FilteringTextInputFormatter.allow(RegExp(r'[0-9:]'))
              : _integer
                  ? FilteringTextInputFormatter.digitsOnly
                  : FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
        ],
        decoration: InputDecoration(errorText: _error, suffixText: widget.suffix),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        // Instead of onSubmitted, which closes the keyboard first even when
        // the value is rejected.
        onEditingComplete: _submit,
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
        TextButton(onPressed: _submit, child: Text(tr('Set'))),
      ],
    );
  }
}
