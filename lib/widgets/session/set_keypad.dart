import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../config/training_limits.dart';
import '../../models/exercise.dart';
import '../../models/exercise_tracking.dart';
import '../../models/experience_level.dart';
import '../../models/set_entry.dart';
import '../../state/active_session_controller.dart';
import '../../state/library_store.dart';
import '../../state/settings_controller.dart';
import '../../state/training_profile.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/set_format.dart';
import '../../utils/units.dart';
import '../../utils/validators.dart';
import '../barbell.dart';
import '../common.dart';
import '../effort_picker.dart';
import 'set_labels.dart';
import 'set_table.dart';
import '../../l10n/l10n.dart';

/// The workout's keypad (roadmap P8, hevy-reference §2.19: Strong's custom
/// keypad beats Hevy's system one): digits, ".", ⌫, −/+ the field's step,
/// Next (weight → reps → the next row) and Hide, with the plates of a
/// barbell weight above the keys, and on a logged set an RPE key.
///
/// It opens on [field] of [row] of [item] and edits rows in place: a row
/// not logged yet keeps the values as its draft
/// ([ActiveSessionController.updateDraft]); a logged one is corrected
/// ([ActiveSessionController.correctSet]). The first key typed replaces
/// the value (55, then 6 0, gives 60, never 5560); a value out of range
/// stays with a message, and Next and Hide keep the last good one.
Future<void> showSetKeypad(
  BuildContext context, {
  required SessionExercise item,
  required SetRowKey row,
  required SetField field,
}) {
  final c = context.read<ActiveSessionController>();
  Widget keypad(BuildContext _) => ChangeNotifierProvider.value(
        value: c,
        child: SetKeypad(key: ValueKey((item, row, field)), item: item, row: row, field: field),
      );
  // In the workout it sits over the screen without blocking it (owner, 12
  // Oct): the list still scrolls, and a tap on another value moves the
  // keypad there. Where there is no Scaffold (tests of the keypad alone) it
  // is a sheet.
  if (Scaffold.maybeOf(context) != null) {
    return showBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      elevation: 0,
      builder: keypad,
    ).closed;
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // The row stays readable above it: the sheet dims nothing.
    barrierColor: Colors.black.withValues(alpha: 0.08),
    backgroundColor: Colors.transparent,
    builder: keypad,
  );
}

/// The keypad's body ([showSetKeypad]), public for tests.
class SetKeypad extends StatefulWidget {
  const SetKeypad({super.key, required this.item, required this.row, required this.field});

  final SessionExercise item;
  final SetRowKey row;
  final SetField field;

  /// Each key's least height: a 48 dp target with room to spare.
  static const keyHeight = 52.0;

  /// Whether a keypad is up. Counted, since the next keypad opens before the
  /// one it replaces is gone.
  static bool get isOpen => _open > 0;
  static int _open = 0;

  @override
  State<SetKeypad> createState() => _SetKeypadState();
}

class _SetKeypadState extends State<SetKeypad> {
  late SetRowKey _row = widget.row;
  late SetField _field = widget.field;

  /// What has been typed into [_field]; null shows the stored value.
  String? _typed;
  String? _error;

  // Held from the tree so a sheet closing can still save (dispose).
  late ActiveSessionController _c;
  late LibraryStore _library;
  late SettingsController _settings;

  @override
  void initState() {
    super.initState();
    SetKeypad._open++;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _c = context.read<ActiveSessionController>();
    _library = context.read<LibraryStore>();
    _settings = context.read<SettingsController>();
  }

  /// A keypad swiped down or closed by a tap elsewhere keeps what was typed,
  /// as Next and Hide do (owner, 12 Oct: "writing weights doesn't save
  /// automatically"). A value out of range is dropped, as Hide would refuse it.
  @override
  void dispose() {
    final t = _typed;
    if (t != null) {
      final (value, problem) = _parse(t);
      final field = _field;
      // After this frame: the controller notifies, and the tree is locked now.
      if (value != null && problem == null) Future.microtask(() => _write(field, value));
    }
    SetKeypad._open--;
    super.dispose();
  }

  Exercise get _exercise => _library.find(widget.item.exercise.id) ?? widget.item.exercise;

  WeightUnit get _unit => _exercise.unitOverride ?? _settings.unit;

  SetEntry? get _entry => widget.item.entryFor(_row);

  /// The fields of a row of this exercise, in Next's order.
  List<SetField> get _fields {
    final ex = _exercise;
    final columns = SetTable.columnsFor(ex.tracking, _unit, (weight: 64, reps: 52),
        showWeight: !ex.tracking.weightIsOptional || widget.item.addedWeightShown || _values.weightKg > 0);
    return [for (final col in columns) col.field];
  }

  RowValues get _values {
    final e = _entry;
    if (e != null) {
      return (
        reps: e.actualReps,
        weightKg: e.actualWeight,
        seconds: e.durationSeconds ?? 0,
        metres: e.distanceM ?? 0,
      );
    }
    final seed = _c.rowValues(widget.item, _row, exercise: _exercise);
    return (reps: seed.reps, weightKg: seed.weightKg, seconds: seed.seconds, metres: seed.metres);
  }

  // ---- Values as typed text ----

  String _shown(SetField f) {
    final v = _values;
    return switch (f) {
      SetField.weight => formatNumber(_unit.fromKg(v.weightKg)),
      SetField.reps => '${v.reps}',
      SetField.time => formatClock(v.seconds),
      SetField.distance => formatDistanceValue(v.metres, _unit),
    };
  }

  /// [_typed] as [_field] reads it; for a time, digits fill the clock from
  /// the right ("130" is 1:30).
  String get _display {
    final t = _typed;
    if (t == null) return _shown(_field);
    if (_field != SetField.time) return t.isEmpty ? '0' : t;
    return formatClock(_secondsOf(t));
  }

  static int _secondsOf(String digits) {
    if (digits.isEmpty) return 0;
    final d = digits.padLeft(6, '0');
    final h = int.parse(d.substring(0, d.length - 4));
    final m = int.parse(d.substring(d.length - 4, d.length - 2));
    final s = int.parse(d.substring(d.length - 2));
    return h * 3600 + m * 60 + s;
  }

  bool get _decimal => _field == SetField.weight || _field == SetField.distance;

  int get _maxHold => _exercise.tracking == ExerciseTracking.cardio
      ? ExerciseTracking.maxDurationSeconds
      : ActiveSessionController.maxHoldSeconds;

  void _key(String k) {
    HapticFeedback.selectionClick();
    setState(() {
      _error = null;
      var t = _typed ?? '';
      if (k == '.') {
        if (!_decimal || t.contains('.')) return;
        t = t.isEmpty ? '0.' : '$t.';
      } else if (_field == SetField.time) {
        if (t.length >= 6 || (t.isEmpty && k == '0')) {
          _typed = t;
          return;
        }
        t = '$t$k';
      } else {
        final limit = _field == SetField.reps ? 3 : 7;
        if (t.replaceAll('.', '').length >= limit) return;
        final dot = t.indexOf('.');
        if (dot >= 0 && t.length - dot > 2) return;
        t = t == '0' ? k : '$t$k';
      }
      _typed = t;
    });
  }

  void _backspace() {
    HapticFeedback.selectionClick();
    setState(() {
      _error = null;
      final t = _typed ?? _rawOf(_field);
      _typed = t.isEmpty ? '' : t.substring(0, t.length - 1);
    });
  }

  /// The stored value as keys would have typed it, for ⌫ on it.
  String _rawOf(SetField f) {
    if (f != SetField.time) return _shown(f);
    final s = _values.seconds;
    final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
    final text = '${h > 0 ? '$h' : ''}${h > 0 ? m.toString().padLeft(2, '0') : (m > 0 ? '$m' : '')}'
        '${sec.toString().padLeft(m > 0 || h > 0 ? 2 : 1, '0')}';
    return text == '0' ? '' : text;
  }

  /// The field's −/+ step: the weight's, as the dock's
  /// ([TrainingLimits.nudge]: a 2 kg rack, a 5 kg pin, a bar's 2.5 kg), a
  /// rep, 5 s for a hold and a minute for a run, 0.1 km or mi.
  void _step(int direction) {
    HapticFeedback.selectionClick();
    final v = _values;
    final num next = switch (_field) {
      SetField.weight => _unit.fromKg(TrainingLimits.nudge(_exercise, _unit, v.weightKg, direction,
          prefs: context.read<TrainingProfile>().steps)),
      SetField.reps => math.max(1, v.reps + direction),
      SetField.time => math.max(
          1, v.seconds + direction * (_exercise.tracking == ExerciseTracking.cardio ? 60 : 5)),
      SetField.distance => math.max(0.0, ((distanceIn(v.metres, _unit) + direction * 0.1) * 10).round() / 10),
    };
    setState(() {
      _typed = null;
      _error = null;
    });
    _write(_field, next);
  }

  /// Saves what was typed in [_field]; false (with a message) when it is
  /// out of range.
  Future<bool> _commit() async {
    final t = _typed;
    if (t == null) return true;
    final (value, problem) = _parse(t);
    if (problem != null) {
      setState(() => _error = problem);
      SemanticsService.sendAnnouncement(View.of(context), problem, TextDirection.ltr);
      return false;
    }
    setState(() => _typed = null);
    // Nothing typed keeps the old value.
    return value == null ? true : _write(_field, value);
  }

  /// [t] typed into [_field]: its value (null when nothing was typed) or
  /// why it is out of range.
  (num?, String?) _parse(String t) {
    if (t.isEmpty || t == '.') return (null, null);
    final num value;
    String? problem;
    switch (_field) {
      case SetField.weight:
        value = Validators.parseDouble(t) ?? -1;
        if (value < 0) problem = tr('Enter a number');
        if (value > Validators.maxWeight) problem = tr('Too large');
      case SetField.reps:
        value = int.tryParse(t) ?? 0;
        if (value < 1) problem = tr('At least 1 rep');
        if (value > Validators.maxCount) problem = tr('At most {0} reps', [Validators.maxCount]);
      case SetField.time:
        value = _secondsOf(t);
        if (value < 1) problem = tr('At least 1 second');
        if (value > _maxHold) problem = _maxHold > 10800 ? tr('At most 24 hours') : tr('At most 3 hours');
      case SetField.distance:
        value = Validators.parseDouble(t) ?? -1;
        if (value < 0) problem = tr('Enter a number');
        if (metersFrom(value.toDouble(), _unit) > ExerciseTracking.maxDistanceM) problem = tr('At most 1,000 km');
    }
    return (value, problem);
  }

  /// Writes [value] (in the field's display unit) to the row.
  Future<bool> _write(SetField f, num value) async {
    final item = widget.item;
    final unit = _unit;
    final double? kg = f == SetField.weight ? unit.toKg(value.toDouble()) : null;
    // The value as stored, untouched, comes back as it was: converting it
    // would drift in lb.
    if (f == SetField.weight && value == unit.fromKg(_values.weightKg)) return true;
    final reps = f == SetField.reps ? value.toInt() : null;
    final seconds = f == SetField.time ? value.toInt() : null;
    final metres = f == SetField.distance ? metersFrom(value.toDouble(), unit) : null;
    final entry = _entry;
    if (entry == null) {
      _c.updateDraft(item,
          reps: reps, weight: kg, seconds: seconds, metres: metres, exercise: _exercise, row: _row);
      return true;
    }
    final error = await _c.correctSet(item, entry.id, reps: reps, weightKg: kg, seconds: seconds, metres: metres);
    if (!mounted) return error == null;
    if (error != null) {
      setState(() => _error = error);
      return false;
    }
    setState(() {});
    return true;
  }

  /// Next: the row's next field, else the first field of the card's next
  /// row (made current while it is to do), else Hide. On the first side of
  /// a set still to do it is Done ([_beforeOtherSide]).
  Future<void> _next() async {
    if (!await _commit() || !mounted) return;
    final fields = _fields;
    final i = fields.indexOf(_field);
    if (i >= 0 && i < fields.length - 1) {
      setState(() => _field = fields[i + 1]);
      return;
    }
    final ex = _exercise;
    final rows = widget.item.rowKeys(unilateral: ex.isUnilateral, weakerSide: ex.weakerSide);
    if (_beforeOtherSide(rows)) {
      _hide();
      return;
    }
    final at = rows.indexOf(_row);
    final after = at < 0 ? const <SetRowKey>[] : rows.skip(at + 1);
    final nextRow = after.where((r) => !widget.item.isLogged(r)).firstOrNull ?? after.firstOrNull;
    if (nextRow == null) {
      _hide();
      return;
    }
    if (!widget.item.isLogged(nextRow)) _c.focusRow(widget.item, nextRow, exercise: ex);
    setState(() {
      _row = nextRow;
      _field = _fields.first;
    });
  }

  /// [_row] is the first side of its set, still to do, with the other side
  /// next in [rows]. Next would make that side current, still showing its
  /// own numbers, and the dock's Log would log it in place of the side just
  /// typed (F243). So the last field's key is Done there: the dock stays on
  /// the side typed, and the other side copies it once it is logged.
  bool _beforeOtherSide(List<SetRowKey> rows) {
    if (_row.side == null || widget.item.isLogged(_row)) return false;
    final i = rows.indexOf(_row);
    if (i < 0 || i + 1 >= rows.length) return false;
    final next = rows[i + 1];
    return next.setNumber == _row.setNumber && next.side != _row.side && !widget.item.isLogged(next);
  }

  Future<void> _hide() async {
    if (!await _commit() || !mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _rate() async {
    final entry = _entry;
    if (entry == null) return;
    final scale = _settings.effortScale;
    final item = widget.item;
    final name = rowName(item, _row);
    final c = _c;
    await showGlassSheet<void>(
      context,
      builder: (ctx) => _RateSheet(controller: c, item: item, entryId: entry.id, scale: scale, setName: name),
    );
    if (mounted) setState(() {});
  }

  Future<void> _select(SetField f) async {
    if (f == _field) return;
    if (!await _commit() || !mounted) return;
    setState(() => _field = f);
  }

  @override
  Widget build(BuildContext context) {
    // Rebuild with the row's values as they change.
    context.watch<ActiveSessionController>();
    final p = context.palette;
    final ex = _exercise;
    final unit = _unit;
    final entry = _entry;
    final scale = context.select<SettingsController, EffortScale>((s) => s.effortScale);
    final name = capitalized(rowName(widget.item, _row));
    final barbell = ex.equipmentType == 'Barbell' && _field == SetField.weight && ex.tracking.usesWeight;
    final typedKg = _field == SetField.weight && _typed != null
        ? unit.toKg(Validators.parseDouble(_typed!) ?? 0)
        : _values.weightKg;
    final fields = _fields;
    final last = fields.indexOf(_field) == fields.length - 1;
    final rows = widget.item.rowKeys(unilateral: ex.isUnilateral, weakerSide: ex.weakerSide);
    final lastRow = rows.isEmpty || rows.last == _row || _beforeOtherSide(rows);

    String label(SetField f) => switch (f) {
          SetField.weight => switch (ex.tracking) {
              ExerciseTracking.assisted => tr('Assistance ({0})', [unit.label]),
              ExerciseTracking.weightReps => tr('Weight ({0})', [unit.label]),
              _ => tr('Added ({0})', [unit.label]),
            },
          SetField.reps => tr('Reps'),
          SetField.time => tr('Time'),
          SetField.distance => tr('Distance ({0})', [distanceUnitLabel(unit)]),
        };

    Widget key(String text, {VoidCallback? onTap, String? semantic, IconData? icon, bool accent = false}) {
      final enabled = onTap != null;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Semantics(
            button: true,
            enabled: enabled,
            label: semantic ?? text,
            excludeSemantics: true,
            onTap: onTap,
            child: Material(
              color: accent ? p.primary : p.glassFill,
              borderRadius: BorderRadius.circular(AppRadii.sm),
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadii.sm),
                onTap: onTap,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: SetKeypad.keyHeight),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: icon != null
                          ? Icon(icon, color: accent ? p.onPrimary : (enabled ? p.textPrimary : p.textDisabled))
                          : Text(
                              text,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w600,
                                color: accent ? p.onPrimary : (enabled ? p.textPrimary : p.textDisabled),
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final steps = context.select<TrainingProfile, StepPrefs>((t) => t.steps);
    final stepName = switch (_field) {
      SetField.weight => '${formatNumber(TrainingLimits.workoutStep(ex, unit, prefs: steps))} ${unit.label}',
      SetField.reps => tr('1 rep'),
      SetField.time => ex.tracking == ExerciseTracking.cardio ? tr('1 minute') : tr('5 seconds'),
      SetField.distance => '0.1 ${distanceUnitLabel(unit)}',
    };
    final rpeKey = entry != null && scale != EffortScale.off;

    return Container(
      decoration: BoxDecoration(
        color: Color.alphaBlend(p.glassFillStrong, p.base),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadii.lg)),
        border: Border(top: BorderSide(color: p.glassBorder)),
      ),
      padding: EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md,
          AppSpacing.sm + MediaQuery.viewPaddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$name · ${ex.displayName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.textSecondary, fontWeight: FontWeight.w600),
                ),
              ),
              Semantics(
                button: true,
                label: tr('Hide keypad'),
                excludeSemantics: true,
                onTap: _hide,
                child: InkResponse(
                  onTap: _hide,
                  radius: 26,
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: Icon(Icons.keyboard_hide_rounded, color: p.textPrimary),
                  ),
                ),
              ),
            ],
          ),
          Row(
            children: [
              for (final f in fields)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: _FieldChip(
                      label: label(f),
                      value: f == _field ? _display : _shown(f),
                      active: f == _field,
                      typing: f == _field && _typed != null,
                      onTap: () => _select(f),
                    ),
                  ),
                ),
            ],
          ),
          SizedBox(
            height: 22,
            child: Center(
              child: Text(
                _error ?? (barbell ? plateSummary(typedKg, unit) : ''),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _error != null ? p.dangerText : p.textSecondary,
                  fontSize: 13,
                  fontWeight: _error != null ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
          ),
          Row(children: [
            key('1', onTap: () => _key('1')),
            key('2', onTap: () => _key('2')),
            key('3', onTap: () => _key('3')),
            key('−', onTap: () => _step(-1), semantic: tr('Minus {0}', [stepName]), icon: Icons.remove_rounded),
          ]),
          Row(children: [
            key('4', onTap: () => _key('4')),
            key('5', onTap: () => _key('5')),
            key('6', onTap: () => _key('6')),
            key('+', onTap: () => _step(1), semantic: tr('Plus {0}', [stepName]), icon: Icons.add_rounded),
          ]),
          Row(children: [
            key('7', onTap: () => _key('7')),
            key('8', onTap: () => _key('8')),
            key('9', onTap: () => _key('9')),
            key(scale == EffortScale.rir ? tr('RIR') : tr('RPE'),
                onTap: rpeKey ? _rate : null, semantic: tr('Rate {0}', [rowName(widget.item, _row)])),
          ]),
          Row(children: [
            key('.', onTap: _decimal ? () => _key('.') : null, semantic: tr('Decimal point')),
            key('0', onTap: () => _key('0')),
            key('⌫', onTap: _backspace, semantic: tr('Delete'), icon: Icons.backspace_outlined),
            key(last && lastRow ? tr('Done') : tr('Next'), onTap: _next, accent: true),
          ]),
        ],
      ),
    );
  }
}

/// One field of the row in the keypad: its name and value, the one being
/// typed into ringed.
class _FieldChip extends StatelessWidget {
  const _FieldChip({
    required this.label,
    required this.value,
    required this.active,
    required this.typing,
    required this.onTap,
  });

  final String label;
  final String value;
  final bool active;
  final bool typing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      selected: active,
      label: label,
      value: value,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.sm),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: active ? p.glassFillStrong : p.glassFill,
            borderRadius: BorderRadius.circular(AppRadii.sm),
            border: Border.all(color: active ? p.selectionEdge : p.controlBorder, width: active ? 2 : 1),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.textSecondary, fontSize: 11.5, fontWeight: FontWeight.w600)),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  typing ? '$value▏' : value,
                  maxLines: 1,
                  style: AppType.numeral(24, color: p.textPrimary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The RPE key's sheet: the effort picker for a logged set.
class _RateSheet extends StatefulWidget {
  const _RateSheet({
    required this.controller,
    required this.item,
    required this.entryId,
    required this.scale,
    required this.setName,
  });

  final ActiveSessionController controller;
  final SessionExercise item;
  final String entryId;
  final EffortScale scale;
  final String setName;

  @override
  State<_RateSheet> createState() => _RateSheetState();
}

class _RateSheetState extends State<_RateSheet> {
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: widget.controller, builder: _build);

  Widget _build(BuildContext context, Widget? _) {
    final c = widget.controller;
    final entry = widget.item.sets.where((s) => s.id == widget.entryId).firstOrNull;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Rate {0}', [widget.setName]), style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: AppSpacing.md),
        EffortPicker(
          scale: widget.scale,
          rpe: entry?.rpe,
          effort: entry?.effort,
          setName: widget.setName,
          onChanged: (rpe, effort) async {
            final error = await c.rateEntry(widget.item, widget.entryId, rpe: rpe, effort: effort);
            if (error != null && context.mounted) showSnack(context, error);
          },
        ),
        const SizedBox(height: AppSpacing.md),
      ],
    );
  }
}
