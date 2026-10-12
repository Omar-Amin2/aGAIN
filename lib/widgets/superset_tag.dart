import 'package:flutter/material.dart';

import '../models/exercise.dart';
import '../services/supersets.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'common.dart' show ExerciseThumb, showGlassSheet;
import '../l10n/l10n.dart';

/// A superset's pill (hevy-reference §2.3, §2.11) on the group's colour
/// ([AppPalette.supersetColor]): a card's says which member it is,
/// "Superset A1" or "Circuit B3" ([SupersetTag.cardLabel], logging.md
/// §15.2's A1, A2…), or "A1" alone where the line is short ([short]); the
/// group's ([group], History's bracket) says "Superset A". The letter is
/// always there, so the colour is never the only sign (§7.5); a screen
/// reader hears [SupersetTag.spoken].
class SupersetPill extends StatelessWidget {
  const SupersetPill({super.key, required this.tag, this.short = false, this.group = false});

  final SupersetTag tag;

  /// The code alone ("A1"), for a line with no room for the word.
  final bool short;

  /// The whole group's pill ("Superset A", the letter alone when [short]),
  /// over its members' blocks.
  final bool group;

  /// What the pill says for [tag].
  static String textOf(SupersetTag tag, {bool short = false, bool group = false}) => switch ((group, short)) {
        (true, true) => tag.letter,
        (true, false) => tag.label,
        (false, true) => tag.code,
        (false, false) => tag.cardLabel,
      };

  /// The pill's text style, for a caller measuring the room it takes.
  static const textStyle = TextStyle(fontWeight: FontWeight.w800, fontSize: 12, height: 1.2);

  /// Its padding on each side of the text.
  static const hPadding = 8.0;

  /// How wide the pill is for [tag] in [context] (full or [short]).
  static double widthOf(BuildContext context, SupersetTag tag, {bool short = false, bool group = false}) {
    final painter = TextPainter(
      text: TextSpan(
          text: textOf(tag, short: short, group: group), style: DefaultTextStyle.of(context).style.merge(textStyle)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final w = painter.width;
    painter.dispose();
    return w + 2 * hPadding;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      label: group ? tr('{0}, {1} exercises', [tag.label, tag.members]) : tag.spoken,
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: hPadding, vertical: 2),
        decoration: BoxDecoration(
          color: p.supersetColor(tag.index),
          borderRadius: BorderRadius.circular(AppRadii.pill),
        ),
        child: Text(
          textOf(tag, short: short, group: group),
          maxLines: 1,
          overflow: TextOverflow.fade,
          softWrap: false,
          style: textStyle.copyWith(color: p.onSuperset),
        ),
      ),
    );
  }
}

/// A card of a superset with the group's 3 dp rail down its start edge
/// (hevy-reference H10: a coloured rail on its cards, and the letter on the
/// card's pill). [child] as it is when [tag] is null.
class SupersetRail extends StatelessWidget {
  const SupersetRail({super.key, required this.tag, required this.child, this.inset = AppRadii.md});

  final SupersetTag? tag;
  final Widget child;

  /// How far from the card's top and bottom the rail stops: clear of its
  /// rounded corners.
  final double inset;

  /// The rail's width.
  static const width = 3.0;

  /// The rail of every card in a superset (for tests).
  static const railKey = ValueKey('superset-rail');

  @override
  Widget build(BuildContext context) {
    final t = tag;
    if (t == null) return child;
    return Stack(
      children: [
        child,
        PositionedDirectional(
          start: 0,
          top: inset,
          bottom: inset,
          width: width,
          child: ExcludeSemantics(
            child: DecoratedBox(
              key: railKey,
              decoration: BoxDecoration(
                color: context.palette.supersetColor(t.index),
                borderRadius: const BorderRadiusDirectional.horizontal(end: Radius.circular(width)).resolve(
                  Directionality.of(context),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// One exercise the superset sheet offers: its card's exercise, a line
/// about it ("3 sets", "1 of 3 sets logged") and its superset, if any.
class SupersetOption {
  const SupersetOption({required this.exercise, required this.detail, this.tag});

  final Exercise exercise;
  final String detail;
  final SupersetTag? tag;
}

/// "Superset Bench Press with…" (hevy-reference §2.11): the other
/// exercises, in their order, a member of a group with its colour's bar and
/// its pill; a tap picks one. Through [showGlassSheet], so it has the X.
/// Returns the index in [options] picked, or null.
///
/// [message] says what a pick does ("Pick one in a superset to make a
/// circuit.").
Future<int?> showSupersetSheet(
  BuildContext context, {
  required String title,
  String? message,
  required List<SupersetOption> options,
}) =>
    showGlassSheet<int>(
      context,
      builder: (ctx) {
        final p = ctx.palette;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(ctx).textTheme.titleLarge),
            if (message != null) ...[
              const SizedBox(height: 4),
              Text(message, style: ctx.secondaryText),
            ],
            const SizedBox(height: AppSpacing.md),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final (i, o) in options.indexed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Material(
                        color: p.cardSurface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          side: BorderSide(color: p.glassBorder),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: SupersetRail(
                          tag: o.tag,
                          inset: 6,
                          // The row's own tap for a screen reader, a switch or
                          // voice control: excludeSemantics drops the
                          // InkWell's.
                          child: Semantics(
                            button: true,
                            label: [o.exercise.displayName, if (o.tag != null) o.tag!.label, o.detail].join(listComma),
                            onTap: () => Navigator.pop(ctx, i),
                            excludeSemantics: true,
                            child: InkWell(
                              onTap: () => Navigator.pop(ctx, i),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(minHeight: 56),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 6),
                                  child: Row(
                                    children: [
                                      ExerciseThumb(exercise: o.exercise, size: 36, excludeFromSemantics: true),
                                      const SizedBox(width: AppSpacing.md),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(o.exercise.displayName,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                                            Text(o.detail, style: TextStyle(color: p.textSecondary, fontSize: 12.5)),
                                          ],
                                        ),
                                      ),
                                      if (o.tag case final tag?) ...[
                                        const SizedBox(width: AppSpacing.sm),
                                        SupersetPill(tag: tag),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
