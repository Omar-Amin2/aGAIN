import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../models/exercise.dart';
import '../../models/exercise_tracking.dart';
import '../../models/experience_level.dart';
import '../../models/feature.dart';
import '../../models/set_entry.dart';
import '../../models/set_type.dart';
import '../../state/active_session_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/set_format.dart';
import '../../utils/units.dart';
import '../common.dart';
import '../feature_gate.dart';
import 'pr_chip.dart';
import 'set_keypad.dart';
import 'set_labels.dart';
import '../../l10n/l10n.dart';

/// Which value of a row a tap is about.
enum SetField { weight, reps, time, distance }

/// One value column of the [SetTable]: what it holds, its header and its
/// width.
typedef SetColumn = ({SetField field, String header, double width});

/// One row of the [SetTable], worked out by the exercise card.
class SetRowData {
  const SetRowData({
    required this.key,
    required this.token,
    required this.label,
    required this.type,
    required this.name,
    String? spokenName,
    String? spokenSet,
    required this.values,
    this.entry,
    this.previous,
    this.isCurrent = false,
    this.isPr = false,
    this.repsRange,
    this.amrapReps,
    this.weightNote,
    this.weightNoteSpoken,
  })  : spokenName = spokenName ?? name,
        spokenSet = spokenSet ?? spokenName ?? name;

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

  /// The set's own name for a screen reader, without the side ("warm-up
  /// 1"): what the SET cell, PREVIOUS and the swipe's Delete name, which
  /// are the whole set's ([spokenSetName]).
  final String spokenSet;

  /// What the row shows: the logged entry's values, or what ✓ would log.
  final RowValues values;

  /// The logged entry; null while the row is pending.
  final SetEntry? entry;

  /// The same set last time: the PREVIOUS cell.
  final SetEntry? previous;

  /// The row the set dock shows (one on the whole screen).
  final bool isCurrent;

  final bool isPr;

  /// The rep range a pending working set aims in ("8–12"), shown under its
  /// reps as Hevy shows a range in REPS; null without one.
  final String? repsRange;

  /// The fewest reps of a set plan's "+" set (5/3/1's "5+", P8), pending
  /// or logged; null for any other set. It, not [repsRange]'s text, says
  /// the set is as many as possible (F257).
  final int? amrapReps;

  /// What a pending set's load is of, under it: "85%" of the training max
  /// (a set plan, P8); null otherwise.
  final String? weightNote;

  /// [weightNote] as a screen reader hears it after the value: ", 85% of
  /// the training max, 100 kg".
  final String? weightNoteSpoken;

  bool get isLogged => entry != null;
}

/// The set table (Hevy's grammar, H1–H5): SET | PREVIOUS | KG | REPS | ✓,
/// one row per set, both sides of a single-side set on two lines. The
/// value columns follow the exercise's [tracking] (hevy-reference §2.4,
/// [columnsFor]): REPS alone for bodyweight reps, +KG or −KG for added
/// weight and assistance, TIME for a hold, KM and TIME (with the pace under
/// it) for a run.
///
/// - ✓ on any pending row logs that row's values ([onLog]); a logged ✓ does
///   nothing (it is not a toggle).
/// - A value cell of a pending row makes it current ([onSelect]); on the
///   current row or a logged row it opens the number entry ([onEdit]),
///   as it does on any row while the keypad is up ([SetKeypad.isOpen]).
/// - The SET cell opens the set-type sheet for its set ([onSetType]), while
///   [Feature.setTypePicker] is on; a record set's medal opens what it
///   broke ([onRecords]), at every level (F261).
/// - PREVIOUS copies last time's set into the row ([onCopyPrevious]); a long
///   press shows the best ever for those reps ([bestFor]).
/// - Swiping a set toward its start (left; right in Arabic) removes it
///   ([onRemove]); the parent offers Undo.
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
    this.tracking = ExerciseTracking.weightReps,
    this.showWeight = true,
    this.onUnitTap,
    this.liveTime,
    this.onRecords,
    this.onUnlog,
  });

  /// A done set's ✓, tapped: takes the set back (owner, Dec 2026). Null
  /// leaves a done ✓ a mark only.
  final ValueChanged<SetRowData>? onUnlog;

  final List<SetRowData> rows;
  final WeightUnit unit;

  /// How the exercise is logged: which value columns there are.
  final ExerciseTracking tracking;

  /// Whether an optional weight (added to a bodyweight set or a hold) has
  /// its column: on once any row has one.
  final bool showWeight;

  /// The KG header's tap: this exercise's weights in the other unit
  /// (hevy-reference §2.3, `unit_override`). Null leaves it a label. Eyes
  /// only, like the header: the ⋮ menu carries the same switch for a
  /// screen reader, at full size.
  final VoidCallback? onUnitTap;

  /// The TIME cell of a row a hold is running on, counting (logging.md
  /// §14.2); null for every other row.
  final Widget? Function(SetRowData row)? liveTime;

  /// How ratings read ("@8" or "2 RIR"): the scale the lifter rates in.
  final EffortScale effortScale;
  final ValueChanged<SetRowKey> onSelect;
  final ValueChanged<SetRowKey> onLog;
  final void Function(SetRowData row, SetField field) onEdit;
  final ValueChanged<int> onSetType;

  /// A record set's SET cell (its medal): the records it broke.
  final ValueChanged<SetRowData>? onRecords;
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

  /// The value columns for [tracking] (hevy-reference §2.4), in a table of
  /// [widths]: a column that holds a time or a distance gets the weight's
  /// width, and a lone column too, so PREVIOUS keeps the rest.
  static List<SetColumn> columnsFor(ExerciseTracking tracking, WeightUnit unit, ValueWidths widths,
      {bool showWeight = true}) {
    final kg = unit.label.toUpperCase();
    final time = (field: SetField.time, header: tr('TIME'), width: widths.weight);
    final reps = (field: SetField.reps, header: tr('REPS'), width: widths.reps);
    return switch (tracking) {
      ExerciseTracking.weightReps => [(field: SetField.weight, header: kg, width: widths.weight), reps],
      ExerciseTracking.bodyweight => showWeight
          ? [(field: SetField.weight, header: '+$kg', width: widths.weight), reps]
          : [(field: SetField.reps, header: tr('REPS'), width: widths.weight)],
      ExerciseTracking.assisted => [(field: SetField.weight, header: '−$kg', width: widths.weight), reps],
      ExerciseTracking.duration => showWeight
          ? [(field: SetField.weight, header: '+$kg', width: widths.reps), time]
          : [time],
      ExerciseTracking.cardio => [
          (field: SetField.distance, header: distanceUnitLabel(unit).toUpperCase(), width: widths.weight),
          time,
        ],
    };
  }

  /// Rows are at least this tall, so every cell is a 48 dp target.
  static const rowHeight = 48.0;

  /// A value cell's number (owner, 12 Oct: "rep numbers and weight are not
  /// showing as much"): the dock's condensed numerals at full contrast on
  /// every row, logged or still to do, so the plan reads at a glance and
  /// only PREVIOUS stays grey and small.
  static TextStyle valueStyle(Color color) => AppType.numeral(valueSize, color: color);
  static const valueSize = 22.0;

  /// How strongly a done row is tinted green (§7.1: 16–20%), light enough
  /// that the F letter keeps 4.5:1 on it in every palette.
  static const doneTint = 0.16;

  /// The background of a row: green once logged, else the card, with every
  /// other set on [AppPalette.rowAlt] (Hevy's zebra, H5). Solid either way.
  // A done row keeps its stripe (owner, Dec 2026: no green glow around
  // done sets); its green ✓ says it is done.
  static Color rowColor(AppPalette p, {required bool logged, required bool striped}) => striped
          ? p.rowAlt
          : p.cardSurface;

  /// Whether any row has a last time (workout-ui): with none, PREVIOUS
  /// and its dashes go, rather than a column of "–".
  bool get hasPrevious => rows.any((r) => r.previous != null);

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
      final columns = columnsFor(tracking, unit, valueWidths(constraints.maxWidth), showWeight: showWeight);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _HeaderRow(
            columns: columns,
            topPadding: headerTopPadding,
            onUnitTap: onUnitTap,
            showPrevious: hasPrevious,
          ),
          for (var i = 0; i < sets.length; i++)
            _SetGroup(
              key: ObjectKey(sets[i].first.token),
              lines: sets[i],
              striped: i.isOdd,
              table: this,
              columns: columns,
            ),
        ],
      );
    });
  }
}

/// The KG and REPS column widths ([SetTable.valueWidths]).
typedef ValueWidths = ({double weight, double reps});

class _HeaderRow extends StatelessWidget {
  const _HeaderRow({required this.columns, required this.topPadding, this.onUnitTap, this.showPrevious = true});
  final bool showPrevious;
  final List<SetColumn> columns;
  final double topPadding;
  final VoidCallback? onUnitTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // Bright and heavy enough to find at a glance (owner, Dec 2026: the
    // grey labels were hard to see).
    final style = TextStyle(
      color: p.textPrimary.withValues(alpha: 0.85),
      fontSize: 12.5,
      fontWeight: FontWeight.w800,
      letterSpacing: 0.9,
    );
    Widget cell(String text, {double? width, bool center = true, VoidCallback? onTap}) {
      // The unit's switch reads as the other labels, with Hevy's ⇄ before
      // it (hevy-reference §2.3), not as a coloured button on every card.
      Widget label = FittedBox(
        fit: BoxFit.scaleDown,
        alignment: center ? Alignment.center : AlignmentDirectional.centerStart,
        child: onTap == null
            ? Text(text, maxLines: 1, style: style)
            : Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.swap_horiz_rounded, size: 13, color: p.textSecondary),
                const SizedBox(width: 2),
                Text(text, maxLines: 1, style: style),
              ]),
      );
      if (onTap != null) {
        // A small shortcut for eyes; the ⋮ menu has the full-size switch.
        // No padding: the header's height is a set row's budget (§7.6).
        label = GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: label);
      }
      return width == null ? Expanded(child: label) : SizedBox(width: width, child: label);
    }

    // The rows carry their own labels; the header is for eyes only.
    return ExcludeSemantics(
      child: Padding(
        padding: EdgeInsets.only(top: topPadding, bottom: 4),
        child: Row(
          children: [
            cell(tr('SET'), width: SetTable.setWidth),
            cell(showPrevious ? tr('PREVIOUS') : '', center: false),
            for (final c in columns)
              cell(c.header, width: c.width, onTap: c.field == SetField.weight ? onUnitTap : null),
            SizedBox(
              width: SetTable.checkWidth,
              child: Icon(Icons.check_rounded, size: 18, color: p.textPrimary.withValues(alpha: 0.85)),
            ),
          ],
        ),
      ),
    );
  }
}

/// One set: one line, or two for the sides of a single-side set. Swiping
/// it toward its start removes the whole set.
class _SetGroup extends StatelessWidget {
  const _SetGroup({
    super.key,
    required this.lines,
    required this.striped,
    required this.table,
    required this.columns,
  });

  final List<SetRowData> lines;
  final bool striped;
  final SetTable table;
  final List<SetColumn> columns;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final setNumber = lines.first.key.setNumber;
    return Dismissible(
      key: ObjectKey(lines.first.token),
      direction: DismissDirection.endToStart,
      // At the end the swipe goes to: the right in Arabic.
      background: Container(
        alignment: AlignmentDirectional.centerEnd,
        padding: const EdgeInsetsDirectional.only(end: 16),
        color: p.danger.withValues(alpha: 0.3),
        child: Icon(Icons.delete_outline_rounded, color: p.dangerText),
      ),
      onDismissed: (_) => table.onRemove(setNumber),
      child: Semantics(
        container: true,
        customSemanticsActions: {
          CustomSemanticsAction(label: tr('Delete {0}', [lines.first.spokenSet])): () => table.onRemove(setNumber),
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
                columns: columns,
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
    required this.columns,
  });

  final SetRowData row;
  final List<SetColumn> columns;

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
                  tracking: table.tracking,
                  onCopy: !done && row.previous != null ? () => table.onCopyPrevious(row) : null,
                  bestFor: () => table.bestFor(row),
                  blank: !table.hasPrevious,
                ),
              ),
              for (final c in columns) SizedBox(width: c.width, child: _valueCell(context, c.field)),
              SizedBox(width: SetTable.checkWidth, child: _checkCell(context)),
            ],
          ),
        ),
        // The current row's accent bar, over the row so it takes no width,
        // by the SET cell in either direction.
        if (row.isCurrent)
          PositionedDirectional(
            start: 0,
            top: 0,
            bottom: 0,
            width: 3,
            child: ColoredBox(color: p.selectionEdge),
          ),
        // Ringed while the keypad types into it, which after Next need not
        // be the current row (F163).
        Positioned.fill(
          child: IgnorePointer(
            child: ListenableBuilder(
              listenable: SetKeypad.changes,
              builder: (context, _) => SetKeypad.editing(row.token, row.key.side)
                  ? DecoratedBox(decoration: BoxDecoration(border: Border.all(color: p.selectionEdge, width: 2)))
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _setCell(BuildContext context) {
    final p = context.palette;
    final side = row.key.side;
    // "L" and "R"; whole words in Arabic, where a letter would read as either
    // side (F244).
    final sideTag = side == null
        ? null
        : Text(side == Side.left ? tr('L') : tr('R'),
            maxLines: 1,
            style: TextStyle(color: p.textSecondary, fontSize: 11, fontWeight: FontWeight.w700));
    // The set's second side: the side only, with the medal when that side
    // set the record (F259).
    if (!first) {
      final tag = SizedBox(
        height: SetTable.rowHeight,
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: row.isPr
                ? Row(mainAxisSize: MainAxisSize.min, children: [const PrMedal(size: 18), const SizedBox(width: 2), sideTag!])
                : sideTag,
          ),
        ),
      );
      if (!row.isPr) return ExcludeSemantics(child: tag);
      return Semantics(
        container: true,
        label: tr('{0}, personal record', [capitalized(row.spokenName)]),
        excludeSemantics: true,
        child: tag,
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
    final setName = capitalized(row.spokenSet);
    // "Set 2, normal", "Warm-up 1", or "Set 1, personal record" (H3); a
    // single-side set's record names its side, the medal being that side's.
    final kind = row.isPr
        ? tr('{0}, personal record', [capitalized(row.spokenName)])
        : row.type == SetType.normal
            ? tr('{0}, normal', [setName])
            : setName;
    // At large text the side goes under the number, so the number keeps its
    // size in the 48 dp cell.
    final stacked = sideTag != null && isLargeText(context);
    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: SetTable.rowHeight),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: stacked
              ? Column(mainAxisSize: MainAxisSize.min, children: [mark, sideTag])
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [mark, if (sideTag != null) ...[const SizedBox(width: 2), sideTag]],
                ),
        ),
      ),
    );
    // The medal opens the set's records, the set type from there (F261).
    final onRecords = table.onRecords;
    if (row.isPr && onRecords != null) {
      return Semantics(
        container: true,
        button: true,
        label: tr('{0}. Show records', [kind]),
        onTap: () => onRecords(row),
        excludeSemantics: true,
        child: InkWell(onTap: () => onRecords(row), child: content),
      );
    }
    // Without the set type picker (a Beginner's default, roadmap §4.3) the
    // cell only shows the set; warm-up rows a routine plans still show W.
    if (!context.feature(Feature.setTypePicker)) {
      return Semantics(container: true, label: kind, excludeSemantics: true, child: content);
    }
    return Semantics(
      container: true,
      button: true,
      label: tr('{0}. Change set type', [kind]),
      onTap: () => table.onSetType(row.key.setNumber),
      excludeSemantics: true,
      child: InkWell(
        onTap: () => table.onSetType(row.key.setNumber),
        child: content,
      ),
    );
  }

  /// What [field] shows for this row, how a screen reader says it, and the
  /// cell's name ("Set 2 weight": whole phrases, so Arabic can put the
  /// field first).
  (String text, String spoken, String label) _value(SetField field) {
    final unit = table.unit;
    final v = row.values;
    final name = capitalized(row.spokenName);
    switch (field) {
      case SetField.weight:
        final w = unit.format(v.weightKg, withUnit: false);
        final (label, sign) = switch (table.tracking) {
          ExerciseTracking.assisted => (tr('{0} assistance', [name]), v.weightKg > 0 ? '−' : ''),
          ExerciseTracking.weightReps => (tr('{0} weight', [name]), ''),
          _ => (tr('{0} added weight', [name]), v.weightKg > 0 ? '+' : ''),
        };
        return ('$sign$w', spokenWeight(w, unit), label);
      case SetField.reps:
        return ('${v.reps}', plural(v.reps, 'rep'), tr('{0} reps', [name]));
      case SetField.time:
        return (formatClock(v.seconds), spokenTime(v.seconds), tr('{0} time', [name]));
      case SetField.distance:
        return (formatDistanceValue(v.metres, unit), spokenDistance(v.metres, unit), tr('{0} distance', [name]));
    }
  }

  Widget _valueCell(BuildContext context, SetField field) {
    final p = context.palette;
    final (text, spokenValue, label) = _value(field);
    final entry = row.entry;
    // A logged set's rating sits under its reps ("@8", "Hard"), or under
    // the time of a hold, so it stays in view once the effort row has moved
    // on to the next set.
    final ratingField = table.tracking.usesReps ? SetField.reps : SetField.time;
    final rated = field != ratingField || entry == null ? null : formatRating(entry, scale: table.effortScale);
    // A "+" set short of its reps says so where its reps are, "3/5+", in
    // text, not a colour (§7.5): the header's "3/3" counts sets, so a miss
    // looks done there (F252).
    final plus = row.amrapReps;
    final short = field == SetField.reps && entry != null && plus != null && entry.actualReps < plus
        ? ltrIsolate('${entry.actualReps}/$plus+')
        : null;
    final rating = short == null || rated == null
        ? short ?? rated
        : rated.startsWith('@')
            ? '$short $rated'
            : '$short · $rated';
    // A pending set's range sits where a logged one's rating does; a run's
    // pace under its time.
    final range = field != SetField.reps || entry != null ? null : row.repsRange;
    final note = field != SetField.weight || entry != null ? null : row.weightNote;
    final pace = field == SetField.time && table.tracking == ExerciseTracking.cardio
        ? formatPace(row.values.seconds, row.values.metres, table.unit)
        : null;
    final under = rating ?? range ?? pace ?? note;
    final spoken = '$spokenValue'
        '${short == null ? '' : tr(', short of the {0} it asks for', [plus])}'
        '${field == ratingField && entry != null ? spokenRating(entry, scale: table.effortScale) ?? '' : ''}'
        '${range == null ? '' : row.amrapReps != null ? tr(', as many as possible') : spokenRange(range)}'
        '${note == null ? '' : row.weightNoteSpoken ?? ''}'
        '${pace == null ? '' : spokenPace(pace)}';
    // With the keypad up, a pending row's value moves the keypad there too.
    final VoidCallback onTap = row.isLogged || row.isCurrent
        ? () => table.onEdit(row, field)
        : () {
            table.onSelect(row.key);
            if (SetKeypad.isOpen) table.onEdit(row, field);
          };
    final hint = row.isLogged
        ? tr('correct it')
        : row.isCurrent
            ? tr('type a number')
            : tr('make it the current set');
    final live = field == SetField.time ? table.liveTime?.call(row) : null;
    return Semantics(
      container: true,
      button: true,
      label: label,
      value: live == null ? spoken : null,
      onTap: onTap,
      onTapHint: hint,
      excludeSemantics: live == null,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: SetTable.rowHeight),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: live ??
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(text, maxLines: 1, style: SetTable.valueStyle(p.textPrimary)),
                        if (under != null)
                          Text(
                            under,
                            maxLines: 1,
                            // "5+" reads "5+" in Arabic too, not "+5" (F257).
                            textDirection:
                                rating == null && range != null && row.amrapReps != null ? TextDirection.ltr : null,
                            style: TextStyle(
                              fontSize: 12,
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
      final box = SizedBox(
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
      );
      final unlog = table.onUnlog;
      // A tap takes it back, with Undo in a snackbar (owner, Dec 2026);
      // without [SetTable.onUnlog], a mark only.
      if (unlog == null) {
        return Semantics(container: true, label: tr('{0} done', [name]), excludeSemantics: true, child: box);
      }
      return Semantics(
        container: true,
        button: true,
        label: tr('{0} done', [name]),
        onTap: () => unlog(row),
        onTapHint: tr('mark not done'),
        excludeSemantics: true,
        child: InkWell(onTap: () => unlog(row), child: box),
      );
    }
    return Semantics(
      container: true,
      button: true,
      label: tr('Mark {0} done', [row.spokenName]),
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
                // The same on every row, the current one too (workout-ui):
                // the row's bar says where you are, and a yellow ✓ beside
                // the red Log read as a second way to log.
                border: Border.all(color: p.controlBorder, width: 1.5),
              ),
              child: Icon(Icons.check_rounded, size: 18, color: p.textDisabled),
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
    required this.tracking,
    required this.onCopy,
    required this.bestFor,
    this.blank = false,
  });

  /// No row of the table has a last time: no "–" either.
  final bool blank;
  final SetRowData row;
  final WeightUnit unit;
  final EffortScale scale;
  final ExerciseTracking tracking;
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
    if (view != null) SemanticsService.sendAnnouncement(view, best, Directionality.of(context));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final prev = widget.row.previous;
    final text = prev == null
        ? (widget.blank ? '' : '–')
        : formatPreviousSet(prev, widget.unit, scale: widget.scale, tracking: widget.tracking);
    final name = widget.row.spokenName;
    return Tooltip(
      key: _tooltip,
      message: _best ?? '',
      triggerMode: TooltipTriggerMode.manual,
      child: Semantics(
        container: true,
        button: widget.onCopy != null,
        label: prev == null
            ? tr('No previous {0}', [widget.row.spokenSet])
            : tr('Previous: {0}', [spokenSet(prev, widget.unit, scale: widget.scale, tracking: widget.tracking)]),
        onTap: widget.onCopy,
        onTapHint: widget.onCopy == null ? null : tr('copy to {0}', [name]),
        onLongPress: _showBest,
        onLongPressHint: tr('show your best'),
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onCopy,
          onLongPress: _showBest,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: SetTable.rowHeight),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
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
