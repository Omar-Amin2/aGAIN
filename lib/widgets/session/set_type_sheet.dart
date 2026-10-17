import 'package:flutter/material.dart';

import '../../data/set_type_guide.dart';
import '../../models/set_type.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../common.dart';
import 'set_labels.dart';
import '../../l10n/l10n.dart';

/// What the set-type sheet chose: a type, or to remove the set.
sealed class SetTypeChoice {
  const SetTypeChoice();
}

/// Change the set to [type].
class ChangeSetType extends SetTypeChoice {
  const ChangeSetType(this.type);
  final SetType type;
}

/// Take the set out of the table (a second way besides swiping).
class RemoveSetChoice extends SetTypeChoice {
  const RemoveSetChoice();
}

/// Make a set plan's set "as many as possible" ("5+"), or not (P8).
class ToggleAmrapChoice extends SetTypeChoice {
  const ToggleAmrapChoice();
}

/// Hevy's "Set type" sheet (H2): Warm-up, Normal, Failure, Drop set, each
/// with a (?) that explains it, then Remove set. [current] is checked. Null
/// when dismissed.
///
/// - The workout's SET cell opens it, on any row, logged or not, while
///   `Feature.setTypePicker` is on; without the flag (a Beginner's default)
///   the cell opens nothing.
/// - The routine builder's SET cell opens it with [full] off, at every
///   level: only Warm-up and Normal, with Remove set, since a routine plans
///   warm-ups and working sets and no drop or failure sets.
Future<SetTypeChoice?> showSetTypeSheet(
  BuildContext context, {
  required SetType current,
  required String setName,
  bool full = true,
  bool? amrap,
  bool amrapFixed = false,
}) {
  return showGlassSheet<SetTypeChoice>(
    context,
    builder: (ctx) =>
        _SetTypeSheet(current: current, setName: setName, full: full, amrap: amrap, amrapFixed: amrapFixed),
  );
}

class _SetTypeSheet extends StatefulWidget {
  const _SetTypeSheet(
      {required this.current, required this.setName, required this.full, this.amrap, this.amrapFixed = false});

  final SetType current;
  final String setName;
  final bool full;

  /// A set plan's working set: whether it is "as many as possible", offered
  /// as a switch after the types; null hides it.
  final bool? amrap;

  /// [amrap] is shown, not offered: the workout's sheet says what a "+" set
  /// is, and the routine's plan decides it (F248).
  final bool amrapFixed;

  @override
  State<_SetTypeSheet> createState() => _SetTypeSheetState();
}

class _SetTypeSheetState extends State<_SetTypeSheet> {
  /// The row whose explanation is open.
  SetType? _explained;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rows = [
      for (final r in setTypeGuide)
        if (widget.full || basicSetTypes.contains(r['type'])) r,
    ];
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Set type'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 2),
          Text(capitalized(widget.setName), style: context.secondaryText),
          const SizedBox(height: AppSpacing.md),
          ...rows.map((r) {
            final type = r['type']! as SetType;
            return _TypeRow(
              type: type,
              title: tr(r['title']! as String),
              help: tr(r['help']! as String),
              checked: type == widget.current,
              explained: _explained == type,
              onPick: () => Navigator.pop(context, ChangeSetType(type)),
              onExplain: () => setState(() => _explained = _explained == type ? null : type),
            );
          }),
          if (widget.amrap case final amrap?)
            Material(
              type: MaterialType.transparency,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                minTileHeight: 56,
                leading: SizedBox(
                  width: 44,
                  child: Center(child: Text('+', style: AppType.numeral(22, color: p.accentText))),
                ),
                title: Text(tr('As many as possible'),
                    style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600, fontSize: 16)),
                subtitle: Text(tr('At least the set\'s reps, then as many as you can with good form'),
                    style: context.secondaryText),
                trailing: amrap && !widget.amrapFixed ? Icon(Icons.check_rounded, color: p.accentText) : null,
                onTap: widget.amrapFixed ? null : () => Navigator.pop(context, const ToggleAmrapChoice()),
              ),
            ),
          const SizedBox(height: AppSpacing.xs),
          Divider(color: p.glassBorder),
          Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadii.sm),
              onTap: () => Navigator.pop(context, const RemoveSetChoice()),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 52),
                child: Row(
                  children: [
                    SizedBox(
                      width: 44,
                      child: Icon(Icons.close_rounded, color: p.dangerText),
                    ),
                    Expanded(
                      child: Text(tr('Remove set'),
                          style: TextStyle(
                              color: p.dangerText, fontWeight: FontWeight.w700, fontSize: 16)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TypeRow extends StatelessWidget {
  const _TypeRow({
    required this.type,
    required this.title,
    required this.help,
    required this.checked,
    required this.explained,
    required this.onPick,
    required this.onExplain,
  });

  final SetType type;
  final String title;
  final String help;
  final bool checked;
  final bool explained;
  final VoidCallback onPick;
  final VoidCallback onExplain;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              // A radio: one type per set.
              child: Semantics(
                inMutuallyExclusiveGroup: true,
                checked: checked,
                button: true,
                label: title,
                onTap: onPick,
                excludeSemantics: true,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                    onTap: onPick,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 52),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 44,
                            child: Text(
                              type.badge ?? '1',
                              textAlign: TextAlign.center,
                              style: AppType.numeral(22, color: setTypeColor(type, p)),
                            ),
                          ),
                          Expanded(
                            child: Text(title,
                                style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: checked ? FontWeight.w700 : FontWeight.w500)),
                          ),
                          if (checked) Icon(Icons.check_rounded, color: p.selectionEdge),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: tr('About {0}', [title]),
              icon: Icon(
                explained ? Icons.help_rounded : Icons.help_outline_rounded,
                size: 20,
                color: p.textSecondary,
              ),
              onPressed: onExplain,
            ),
          ],
        ),
        if (explained)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(44, 0, 8, AppSpacing.sm),
            child: Semantics(
              liveRegion: true,
              child: Text(help, style: TextStyle(color: p.textSecondary, height: 1.35)),
            ),
          ),
      ],
    );
  }
}
