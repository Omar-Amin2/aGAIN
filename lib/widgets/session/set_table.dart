import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../models/exercise.dart';
import '../../models/experience_level.dart';
import '../../models/feature.dart';
import '../../models/set_entry.dart';
import '../../models/set_type.dart';
import '../../state/active_session_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/units.dart';
import '../feature_gate.dart';
import 'pr_chip.dart';
import 'set_labels.dart';

/// Which value of a row a tap is about.
enum SetField { weight, reps }

/// One row of the [SetTable], worked out by the exercise card.
class SetRowData {
  const SetRowData({
    required this.key,
    required this.token,
    required this.label,
    required this.type,
    required this.name,
    String? spokenName,
    required this.values,
    this.entry,
    this.previous,
    this.isCurrent = false,
    this.isEdited = false,
    this.isPr = false,
    this.repsRange,
  }) : spokenName = spokenName ?? name;

  final SetRowKey key;

  /// The set's identity, shared by both sides of a single-side set.
  final Object token;

  /// What the SET cell shows: "1", or W, D, F.
  final String label;
  final SetType type;

  /// "set 2" or "warm-up, right side", for copy.
  final String name;

  /// [name] for screen readers: "warm-up 1, right side" ([rowName]'s
  /// spoken form).
  final String spokenName;

  /// What the row shows: the logged entry's values, or what ✓ would log.
  final RowValues values;

  /// The logged entry; null while the row is pending.
  final SetEntry? entry;

  /// The same set last time: the PREVIOUS cell.
  final SetEntry? previous;

  /// The row the set dock shows (one on the whole screen).
  final bool isCurrent;

  /// The lifter set this pending row's values.
  final bool isEdited;
  final bool isPr;

  /// The rep range a pending working set aims in ("8–12"), shown under its
  /// reps as Hevy shows a range in REPS; null without one.
  final String? repsRange;

  bool get isLogged => entry != null;
}

/// The set table (Hevy's grammar, H1–H5): SET | PREVIOUS | KG | REPS | ✓,
/// one row per set, both sides of a single-side set on two lines.
///
/// - ✓ on any pending row logs that row's values ([onLog]); a logged ✓ does
///   nothing (it is not a toggle).
/// - A value cell of a pending row makes it current ([onSelect]); on the
///   current row or a logged row it opens the number entry ([onEdit]).
/// - The SET cell opens the set-type sheet for its set ([onSetType]), while
///   [Feature.setTypePicker] is on.
/// - PREVIOUS copies last time's set into the row ([onCopyPrevious]); a long
///   press shows the best ever for those reps ([bestFor]).
/// - Swiping a set left removes it ([onRemove]); the parent offers Undo.
///
/// All of it goes back to the card through these callbacks; the table holds
/// no state of its own.
class SetTable extends StatelessWidget {
  const SetTable({
    super.key,
    required this.rows,
    required this.unit,
    this.effortScale = EffortScale.rpe,
    required this.onSelect,
    required this.onLog,
    required this.onEdit,
    required this.onSetType,
    required this.onRemove,
    required this.onCopyPrevious,
    required this.bestFor,
    this.headerTopPadding = defaultHeaderTopPadding,
  });

  final List<SetRowData> rows;
  final WeightUnit unit;

  /// How ratings read ("@8" or "2 RIR"): the scale the lifter rates in.
  final EffortScale effortScale;
  final ValueChanged<SetRowKey> onSelect;
  final ValueChanged<SetRowKey> onLog;
  final void Function(SetRowData row, SetField field) onEdit;
  final ValueChanged<int> onSetType;
  final ValueChanged<int> onRemove;
  final ValueChanged<SetRowData> onCopyPrevious;
  final String Function(SetRowData row) bestFor;

  /// Space above the column labels: none right under a line whose own
  /// spacing parts them (the form cue's).
  final double headerTopPadding;
  static const defaultHeaderTopPadding = 4.0;

  /// Fixed column widths; PREVIOUS takes the rest (§7.6).
  static const setWidth = 48.0;
  static const checkWidth = 48.0;

  /// KG and REPS: 64 and 52 dp, or 56 and 48 in a table narrower than
  /// [compactBelow] (a 320 dp phone), which gives PREVIOUS 12 dp more and
  /// keeps every cell a 48 dp target.
  static ValueWidths valueWidths(double tableWidth) =>
      tableWidth < compactBelow ? (weight: 56, reps: 48) : (weight: 64, reps: 52);

  static const compactBelow = 300.0;

  /// Rows are at least this tall, so every cell is a 48 dp target.
  static const rowHeight = 48.0;

  /// How strongly a done row is tinted green (§7.1: 16–20%), light enough
  /// that the F letter keeps 4.5:1 on it in every palette.
  static const doneTint = 0.16;

  /// The background of a row: green once logged, else the card, with every
  /// other set on [AppPalette.rowAlt] (Hevy's zebra, H5). Solid either way.
  static Color rowColor(AppPalette p, {required bool logged, required bool striped}) => logged
      ? Color.alphaBlend(p.success.withValues(alpha: doneTint), p.cardSurface)
      : striped
          ? p.rowAlt
          : p.cardSurface;

  @override
  Widget build(BuildContext context) {
    final sets = <List<SetRowData>>[];
    for (final r in rows) {
      if (sets.isNotEmpty && sets.last.first.key.setNumber == r.key.setNumber) {
        sets.last.add(r);
      } else {
        sets.add([r]);
      }
    }
    return LayoutBuilder(builder: (context, constraints) {
      final widths = valueWidths(constraints.maxWidth);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _HeaderRow(unit: unit, widths: widths, topPadding: headerTopPadding),
          for (var i = 0; i < sets.length; i++)
            _SetGroup(
              key: ObjectKey(sets[i].first.token),
              lines: sets[i],
              striped: i.isOdd,
              table: this,
              widths: widths,
            ),
        ],
      );
    });
  }
}

/// The KG and REPS column widths ([SetTable.valueWidths]).
typedef ValueWidths = ({double weight, double reps});

class _HeaderRow extends StatelessWidget {
  const _HeaderRow({required this.unit, required this.widths, required this.topPadding});
  final WeightUnit unit;
  final ValueWidths widths;
  final double topPadding;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final style = TextStyle(
      color: p.textSecondary,
      fontSize: 11.5,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.6,
    );
    Widget cell(String text, {double? width, bool center = true}) {
      final label = FittedBox(
        fit: BoxFit.scaleDown,
        alignment: center ? Alignment.center : Alignment.centerLeft,
        child: Text(text, maxLines: 1, style: style),
      );
      return width == null ? Expanded(child: label) : SizedBox(width: width, child: label);
    }

    // The rows carry their own labels; the header is for eyes only.
    return ExcludeSemantics(
      child: Padding(
        padding: EdgeInsets.only(top: topPadding, bottom: 4),
        child: Row(
          children: [
            cell('SET', width: SetTable.setWidth),
            cell('PREVIOUS', center: false),
            cell(unit.label.toUpperCase(), width: widths.weight),
            cell('REPS', width: widths.reps),
            SizedBox(
              width: SetTable.checkWidth,
              child: Icon(Icons.check_rounded, size: 16, color: p.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

/// One set: one line, or two for the sides of a single-side set. Swiping
/// it left removes the whole set.
class _SetGroup extends StatelessWidget {
  const _SetGroup({
    super.key,
    required this.lines,
    required this.striped,
    required this.table,
    required this.widths,
  });

  final List<SetRowData> lines;
  final bool striped;
  final SetTable table;
  final ValueWidths widths;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final setNumber = lines.first.key.setNumber;
    final setName = capitalized(lines.first.spokenName.split(',').first);
    return Dismissible(
      key: ObjectKey(lines.first.token),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 16),
        color: p.danger.withValues(alpha: 0.3),
        child: Icon(Icons.delete_outline_rounded, color: p.dangerText),
      ),
      onDismissed: (_) => table.onRemove(setNumber),
      child: Semantics(
        container: true,
        customSemanticsActions: {
          CustomSemanticsAction(label: 'Delete ${setName.toLowerCase()}'): () =>
              table.onRemove(setNumber),
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < lines.length; i++)
              _RowLine(
                row: lines[i],
                first: i == 0,
                striped: striped,
                table: table,
                widths: widths,
              ),
          ],
        ),
      ),
    );
  }
}

class _RowLine extends StatelessWidget {
  const _RowLine({
    required this.row,
    required this.first,
    required this.striped,
    required this.table,
    required this.widths,
  });

  final SetRowData row;
  final ValueWidths widths;

  /// The set's first line, which holds its SET cell.
  final bool first;
  final bool striped;
  final SetTable table;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final done = row.isLogged;
    final background = SetTable.rowColor(p, logged: done, striped: striped);
    return Stack(
      children: [
        ColoredBox(
          color: background,
          child: Row(
            children: [
              SizedBox(width: SetTable.setWidth, child: _setCell(context)),
              Expanded(
                child: _PreviousCell(
                  row: row,
                  unit: table.unit,
                  scale: table.effortScale,
                  onCopy: !done && row.previous != null ? () => table.onCopyPrevious(row) : null,
                  bestFor: () => table.bestFor(row),
                ),
              ),
              SizedBox(width: widths.weight, child: _valueCell(context, SetField.weight)),
              SizedBox(width: widths.reps, child: _valueCell(context, SetField.reps)),
              SizedBox(width: SetTable.checkWidth, child: _checkCell(context)),
            ],
          ),
        ),
        // The current row's accent bar, over the row so it takes no width.
        if (row.isCurrent)
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 3,
            child: ColoredBox(color: p.selectionEdge),
          ),
      ],
    );
  }

  Widget _setCell(BuildContext context) {
    final p = context.palette;
    final side = row.key.side;
    final sideTag = side == null
        ? null
        : Text(side == Side.left ? 'L' : 'R',
            style: TextStyle(color: p.textSecondary, fontSize: 11, fontWeight: FontWeight.w700));
    // The set's second side: the side only.
    if (!first) {
      return ExcludeSemantics(
        child: SizedBox(height: SetTable.rowHeight, child: Center(child: sideTag)),
      );
    }
    final Widget mark = row.isPr
        ? const PrMedal()
        : Text(
            row.label,
            maxLines: 1,
            style: AppType.numeral(
              20,
              color: row.type == SetType.normal
                  ? (row.isLogged || row.isCurrent ? p.textPrimary : p.textSecondary)
                  : setTypeColor(row.type, p),
            ),
          );
    final setName = capitalized(row.spokenName.split(',').first);
    // "Set 2, normal", "Warm-up 1", or "Set 1, personal record" (H3).
    final kind = row.isPr
        ? '$setName, personal record'
        : row.type == SetType.normal
            ? '$setName, normal'
            : setName;
    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: SetTable.rowHeight),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [mark, if (sideTag != null) ...[const SizedBox(width: 2), sideTag]],
          ),
        ),
      ),
    );
    // Without the set type picker (a Beginner's default, roadmap §4.3) the
    // cell only shows the set; warm-up rows a routine plans still show W.
    if (!context.feature(Feature.setTypePicker)) {
      return Semantics(container: true, label: kind, excludeSemantics: true, child: content);
    }
    return Semantics(
      container: true,
      button: true,
      label: '$kind. Change set type',
      onTap: () => table.onSetType(row.key.setNumber),
      excludeSemantics: true,
      child: InkWell(
        onTap: () => table.onSetType(row.key.setNumber),
        child: content,
      ),
    );
  }

  Widget _valueCell(BuildContext context, SetField field) {
    final p = context.palette;
    final unit = table.unit;
    final weight = field == SetField.weight;
    final v = row.values;
    final text = weight ? unit.format(v.weightKg, withUnit: false) : '${v.reps}';
    final strong = row.isLogged || row.isCurrent || row.isEdited;
    final unitName = unit == WeightUnit.kg ? 'kilograms' : 'pounds';
    // A logged set's rating sits under its reps ("@8", "Hard"), so it
    // stays in view once the effort row has moved on to the next set.
    final entry = row.entry;
    final rating = weight || entry == null ? null : formatRating(entry, scale: table.effortScale);
    // A pending set's range sits where a logged one's rating does.
    final range = weight || entry != null ? null : row.repsRange;
    final spoken = weight
        ? '$text $unitName'
        : '$text rep${v.reps == 1 ? '' : 's'}'
            '${entry == null ? '' : spokenRating(entry, scale: table.effortScale) ?? ''}'
            '${range == null ? '' : ', range ${range.replaceAll('–', ' to ')}'}';
    final name = capitalized(row.spokenName);
    final VoidCallback onTap = row.isLogged || row.isCurrent
        ? () => table.onEdit(row, field)
        : () => table.onSelect(row.key);
    final hint = row.isLogged
        ? 'correct it'
        : row.isCurrent
            ? 'type a number'
            : 'make it the current set';
    return Semantics(
      container: true,
      button: true,
      label: '$name ${weight ? 'weight' : 'reps'}',
      value: spoken,
      onTap: onTap,
      onTapHint: hint,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: SetTable.rowHeight),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      text,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: row.isLogged
                            ? FontWeight.w700
                            : strong
                                ? FontWeight.w600
                                : FontWeight.w400,
                        color: strong ? p.textPrimary : p.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (rating ?? range case final under?)
                      Text(
                        under,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.1,
                          fontWeight: FontWeight.w600,
                          color: p.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _checkCell(BuildContext context) {
    final p = context.palette;
    final name = capitalized(row.spokenName);
    if (row.isLogged) {
      // Not a toggle: a logged set is deleted by swiping, never by a tap
      // that could land twice.
      return Semantics(
        container: true,
        label: '$name done',
        excludeSemantics: true,
        child: SizedBox(
          height: SetTable.rowHeight,
          child: Center(
            child: Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: p.success,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.check_rounded, size: 20, color: Colors.white),
            ),
          ),
        ),
      );
    }
    return Semantics(
      container: true,
      button: true,
      label: 'Mark ${row.spokenName} done',
      onTap: () => table.onLog(row.key),
      excludeSemantics: true,
      child: InkWell(
        onTap: () => table.onLog(row.key),
        child: SizedBox(
          height: SetTable.rowHeight,
          child: Center(
            child: Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: row.isCurrent ? p.selectionEdge : p.controlBorder,
                  width: row.isCurrent ? 2 : 1.5,
                ),
              ),
              child: Icon(Icons.check_rounded,
                  size: 18, color: row.isCurrent ? p.selectionEdge : p.textDisabled),
            ),
          ),
        ),
      ),
    );
  }
}

/// Last time's set: tap to copy it into the row, long-press for the best
/// ever at those reps (H4).
class _PreviousCell extends StatefulWidget {
  const _PreviousCell({
    required this.row,
    required this.unit,
    required this.scale,
    required this.onCopy,
    required this.bestFor,
  });

  final SetRowData row;
  final WeightUnit unit;
  final EffortScale scale;
  final VoidCallback? onCopy;
  final String Function() bestFor;

  @override
  State<_PreviousCell> createState() => _PreviousCellState();
}

class _PreviousCellState extends State<_PreviousCell> {
  final _tooltip = GlobalKey<TooltipState>();

  /// The best, once asked for: worked out on the long press, not per build.
  String? _best;

  void _showBest() {
    final best = widget.bestFor();
    setState(() => _best = best);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _tooltip.currentState?.ensureTooltipVisible();
    });
    final view = View.maybeOf(context);
    if (view != null) SemanticsService.sendAnnouncement(view, best, TextDirection.ltr);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final prev = widget.row.previous;
    final text = prev == null ? '–' : formatPreviousSet(prev, widget.unit, scale: widget.scale);
    final name = widget.row.spokenName;
    return Tooltip(
      key: _tooltip,
      message: _best ?? '',
      triggerMode: TooltipTriggerMode.manual,
      child: Semantics(
        container: true,
        button: widget.onCopy != null,
        label: prev == null
            ? 'No previous ${name.split(',').first}'
            : 'Previous: ${spokenSet(prev, widget.unit, scale: widget.scale)}',
        onTap: widget.onCopy,
        onTapHint: widget.onCopy == null ? null : 'copy to $name',
        onLongPress: _showBest,
        onLongPressHint: 'show your best',
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onCopy,
          onLongPress: _showBest,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: SetTable.rowHeight),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Text(
                  text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.textSecondary,
                    fontSize: 13.5,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
