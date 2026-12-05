import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import '../l10n/l10n.dart';

/// The text of a [HeightField], and the height it holds in cm (how it is
/// stored, on `user_profile`). Shown in Settings' unit: centimetres with kg,
/// feet and inches with lb (logging.md §16.4, as tape measurements follow
/// it). A height shown and not touched reads back exactly as stored, so a
/// round trip through 5 ft 10.9 in doesn't save 180 cm as 180.09 (the
/// measurement sheet's rule).
class HeightController extends ChangeNotifier {
  HeightController() {
    for (final c in [cm, feet, inches]) {
      c.addListener(notifyListeners);
    }
  }

  final cm = TextEditingController();
  final feet = TextEditingController();
  final inches = TextEditingController();

  double? _stored;
  (String, String, String) _shown = ('', '', '');

  /// Shows [heightCm], or nothing.
  void fill(double? heightCm) {
    _stored = heightCm;
    if (heightCm == null) {
      cm.clear();
      feet.clear();
      inches.clear();
    } else {
      final (ft, inch) = _feetInches(heightCm);
      cm.text = formatNumber(heightCm);
      feet.text = '$ft';
      inches.text = formatNumber(inch);
    }
    _shown = (cm.text, feet.text, inches.text);
  }

  bool _untouched(LengthUnit unit) => unit == LengthUnit.cm
      ? cm.text == _shown.$1
      : (feet.text, inches.text) == (_shown.$2, _shown.$3);

  /// The height typed, in cm, as shown in [unit]: null with no [error] when
  /// the field is empty, and null with one when it isn't a height.
  ({double? cm, String? error}) read(LengthUnit unit) {
    if (_untouched(unit)) return (cm: _stored, error: null);
    if (unit == LengthUnit.cm) {
      final text = cm.text.trim();
      if (text.isEmpty) return (cm: null, error: null);
      final n = Validators.parseDouble(text);
      return n == null ? (cm: null, error: tr('Enter a number')) : (cm: n, error: null);
    }
    final f = feet.text.trim(), i = inches.text.trim();
    if (f.isEmpty && i.isEmpty) return (cm: null, error: null);
    final ft = f.isEmpty ? 0 : int.tryParse(f);
    final inch = i.isEmpty ? 0.0 : Validators.parseDouble(i);
    if (ft == null || inch == null) return (cm: null, error: tr('Enter a number'));
    if (inch >= 12) return (cm: null, error: tr('Under 12 inches'));
    return (cm: (ft * 12 + inch) * _cmPerInch, error: null);
  }

  bool isEmpty(LengthUnit unit) {
    final h = read(unit);
    return h.cm == null && h.error == null;
  }

  /// [heightCm] as a limit in [unit]'s words: "120", or "4 ft 0 in" with inch,
  /// in whole inches rounded inward ([up] for a lower limit), so a height at
  /// the limit shown is inside it.
  static String limit(double heightCm, LengthUnit unit, {required bool up}) {
    if (unit == LengthUnit.cm) return formatNumber(heightCm);
    final total = heightCm / _cmPerInch;
    final whole = up ? total.ceil() : total.floor();
    return '${whole ~/ 12} ft ${whole % 12} in';
  }

  static const _cmPerInch = 2.54;

  /// Feet, and inches to one decimal (never 12).
  static (int, double) _feetInches(double heightCm) {
    final total = heightCm / _cmPerInch;
    var ft = total ~/ 12;
    var inch = ((total - ft * 12) * 10).round() / 10;
    if (inch >= 12) {
      ft += 1;
      inch = 0;
    }
    return (ft, inch);
  }

  @override
  void dispose() {
    for (final c in [cm, feet, inches]) {
      c.dispose();
    }
    super.dispose();
  }
}

/// The height, in Settings' unit ([HeightController]): one "Height (cm)"
/// field with kg; with lb, feet and inches side by side (a row mirrors in
/// Arabic, feet on the right) and one error under the pair. [validator]
/// says what is wrong with what is typed; it runs with the form's.
class HeightField extends StatelessWidget {
  const HeightField({
    super.key,
    required this.controller,
    required this.unit,
    required this.validator,
    this.enabled = true,
    this.onChanged,
    this.onFocusChange,
  });

  final HeightController controller;
  final LengthUnit unit;
  final String? Function() validator;
  final bool enabled;
  final VoidCallback? onChanged;

  /// When focus comes into the field, or leaves it (moving from feet to
  /// inches stays in it).
  final ValueChanged<bool>? onFocusChange;

  @override
  Widget build(BuildContext context) {
    final field = _field(context);
    if (onFocusChange == null) return field;
    return Focus(canRequestFocus: false, skipTraversal: true, onFocusChange: onFocusChange, child: field);
  }

  Widget _field(BuildContext context) {
    final decimal = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];
    const keyboard = TextInputType.numberWithOptions(decimal: true);
    if (unit == LengthUnit.cm) {
      return TextFormField(
        controller: controller.cm,
        enabled: enabled,
        keyboardType: keyboard,
        inputFormatters: decimal,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(labelText: tr('Height (cm)')),
        validator: (_) => validator(),
        onChanged: (_) => onChanged?.call(),
      );
    }
    return FormField<void>(
      validator: (_) => validator(),
      builder: (state) {
        void changed(String _) {
          state.didChange(null);
          onChanged?.call();
        }

        final theme = Theme.of(context);
        final error = state.errorText;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    controller: controller.feet,
                    enabled: enabled,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(1)],
                    // Units stay Latin in Arabic, as kg and lb do.
                    decoration: InputDecoration(labelText: tr('Height'), suffixText: 'ft'),
                    onChanged: changed,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: TextField(
                    controller: controller.inches,
                    enabled: enabled,
                    keyboardType: keyboard,
                    inputFormatters: decimal,
                    decoration: InputDecoration(labelText: tr('Inches'), suffixText: 'in'),
                    onChanged: changed,
                  ),
                ),
              ],
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: AppSpacing.md, top: AppSpacing.xs),
                child: Text(
                  error,
                  style: theme.inputDecorationTheme.errorStyle ??
                      theme.textTheme.bodySmall!.copyWith(color: theme.colorScheme.error),
                ),
              ),
          ],
        );
      },
    );
  }
}
