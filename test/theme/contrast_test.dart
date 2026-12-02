// WCAG 2.x contrast of every palette preset, dark and light (Chalk),
// computed in plain Dart: text needs 4.5:1 and control outlines 3:1 on each
// surface the app paints.
import 'dart:ui' show Brightness;

import 'package:flutter/material.dart' show Colors;
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/widgets/history_calendar.dart';
import 'package:workout_tracker/widgets/rest_plan_strip.dart';
import 'package:workout_tracker/widgets/session/set_labels.dart';
import 'package:workout_tracker/widgets/session/set_table.dart';
import 'package:workout_tracker/widgets/suggestion_chip.dart';

import '../support/contrast.dart';

void main() {
  for (final p in [...AppPalettes.all, ...AppPalettes.chalk, ...AppPalettes.pro, ...AppPalettes.proChalk]) {
    group('${p.name} ${p.brightness.name} palette', () {
      final text = {
        'textPrimary': p.textPrimary,
        'textSecondary': p.textSecondary,
        'textTertiary': p.textTertiary,
        'dangerText': p.dangerText,
        // Accent and success as small text (dialog actions, "See all", 3/3).
        'accentText': p.accentText,
        'successText': p.successText,
      };

      test('text tokens are at least 4.5:1 on base, card, strong and control fills', () {
        for (final s in surfaces(p).entries) {
          for (final t in text.entries) {
            final ratio = contrast(t.value, s.value);
            expect(ratio, greaterThanOrEqualTo(4.5),
                reason: '${t.key} on ${s.key} is ${ratio.toStringAsFixed(2)}:1');
          }
        }
      });

      test("a rest box's label and value are at least 4.5:1, the next set's tinted box too", () {
        // Where boxes are drawn: the glass sheets (the two rest sheets: the
        // card at 92% over the dimmed screen) and a builder card (a
        // Beginner's read-only boxes).
        final card = surfaces(p)['card']!;
        final sheet = Color.alphaBlend(card.withValues(alpha: 0.92), Color.alphaBlend(Colors.black54, p.base));
        for (final (name, under) in [('card', card), ('sheet', sheet)]) {
          for (final highlighted in [false, true]) {
            final box = Color.alphaBlend(RestBox.fillOf(p, highlighted: highlighted), under);
            final what = '${highlighted ? 'highlighted ' : ''}box on $name';
            final label = contrast(RestBox.labelColorOf(p, highlighted: highlighted), box);
            expect(label, greaterThanOrEqualTo(4.5), reason: 'label, $what: ${label.toStringAsFixed(2)}:1');
            for (final style in RestBoxStyle.values) {
              final value = contrast(RestBox.valueColorOf(p, style), box);
              expect(value, greaterThanOrEqualTo(4.5),
                  reason: '${style.name} value, $what: ${value.toStringAsFixed(2)}:1');
            }
          }
        }
      });

      test("the suggestion chip's buttons on the card (F232): Use's label on its tint, Undo's and its outline", () {
        final card = surfaces(p)['card']!;
        final use = contrast(p.textPrimary, Color.alphaBlend(SuggestionChip.useFillOf(p), card));
        expect(use, greaterThanOrEqualTo(4.5), reason: 'Use: ${use.toStringAsFixed(2)}:1');
        expect(contrast(p.accentText, card), greaterThanOrEqualTo(4.5), reason: 'Undo');
        final edge = contrast(p.selectionEdge, card);
        expect(edge, greaterThanOrEqualTo(3), reason: "Undo's outline: ${edge.toStringAsFixed(2)}:1");
      });

      test('successText is at least 4.5:1 on its own tint, the met-target badge', () {
        final card = surfaces(p)['card']!;
        final badge = Color.alphaBlend(p.success.withValues(alpha: 0.2), card);
        expect(contrast(p.successText, badge), greaterThanOrEqualTo(4.5));
      });

      test('Settings Danger zone, Permission readiness card, and My gym active chip read cleanly (WCAG)', () {
        final card = surfaces(p)['card']!;
        final strong = surfaces(p)['strong']!;
        final dark = p.brightness == Brightness.dark;
        final dangerSurface = Color.alphaBlend(p.danger.withValues(alpha: dark ? 0.12 : 0.08), p.base);
        expect(contrast(p.dangerText, dangerSurface), greaterThanOrEqualTo(4.5),
            reason: 'dangerText on SettingsDangerPanel surface');
        expect(contrast(p.warningText, card), greaterThanOrEqualTo(4.5),
            reason: 'warningText on PermissionReadinessCard');
        expect(contrast(p.textPrimary, strong), greaterThanOrEqualTo(4.5),
            reason: 'textPrimary on My gym active chip strong surface');
      });

      test('controlBorder and the selection edge are at least 3:1 on the same fills', () {
        for (final s in surfaces(p).entries) {
          for (final (name, c) in [
            ('controlBorder', p.controlBorder),
            ('selectionEdge', p.selectionEdge),
          ]) {
            final ratio = contrast(c, s.value);
            expect(ratio, greaterThanOrEqualTo(3),
                reason: '$name on ${s.key} is ${ratio.toStringAsFixed(2)}:1');
          }
        }
      });

      test('the theme is built in the palette\'s brightness', () {
        final theme = buildAppTheme(p);
        expect(theme.brightness, p.brightness);
        expect(theme.colorScheme.brightness, p.brightness);
        expect(theme.extension<AppPalette>(), same(p));
      });

      test("a snackbar's message and its Undo are at least 4.5:1 on its fill (UX round 1)", () {
        final snack = buildAppTheme(p).snackBarTheme;
        final fill = snack.backgroundColor!;
        expect(contrast(snack.contentTextStyle!.color!, fill), greaterThanOrEqualTo(4.5));
        final undo = contrast(snack.actionTextColor!, fill);
        expect(undo, greaterThanOrEqualTo(4.5), reason: 'Undo is ${undo.toStringAsFixed(2)}:1');
      });

      test("a superset's colours (P7, hevy-reference §7.5): the rail 3:1 on every surface and the sheet, "
          'its pill text 4.5:1, and the first six groups each their own', () {
        final card = surfaces(p)['card']!;
        final sheet = Color.alphaBlend(card.withValues(alpha: 0.92), Color.alphaBlend(Colors.black54, p.base));
        final shades = [for (var i = 0; i < 6; i++) p.supersetColor(i)];
        expect(shades.toSet(), hasLength(6));
        expect(p.supersetColor(6), shades.first, reason: 'then round again; the letter tells them apart');
        for (final (i, color) in shades.indexed) {
          for (final s in {...surfaces(p), 'sheet': sheet}.entries) {
            final rail = contrast(color, s.value);
            expect(rail, greaterThanOrEqualTo(3), reason: 'group $i on ${s.key}: ${rail.toStringAsFixed(2)}:1');
          }
          final label = contrast(p.onSuperset, color);
          expect(label, greaterThanOrEqualTo(4.5), reason: 'group $i pill: ${label.toStringAsFixed(2)}:1');
        }
      });

      test('CTA labels are at least 4.5:1 on the primary fill', () {
        expect(contrast(p.onPrimary, p.primary), greaterThanOrEqualTo(4.5));
      });

      test('a calendar workout day: its numeral 4.5:1 on the fill, the fill 3:1 on the card', () {
        final (fill, text) = HistoryCalendar.workoutDayColors(p);
        final card = surfaces(p)['card']!;
        final solid = Color.alphaBlend(fill, card);
        expect(contrast(text, solid), greaterThanOrEqualTo(4.5));
        expect(contrast(solid, card), greaterThanOrEqualTo(3), reason: 'the day reads as marked');
      });

      test('emphasis steps down from primary to disabled', () {
        final card = surfaces(p)['card']!;
        final steps = [p.textPrimary, p.textSecondary, p.textTertiary, p.textDisabled]
            .map((c) => contrast(c, card))
            .toList();
        expect(steps, orderedEquals([...steps]..sort((a, b) => b.compareTo(a))));
        expect(steps.toSet(), hasLength(4), reason: 'each step is distinct');
      });

      test('the set table reads at 4.5:1 on every row state (H4, H5)', () {
        // The session card is solid; rows are striped, or tinted once done.
        final rows = {
          'pending': SetTable.rowColor(p, logged: false, striped: false),
          'striped': SetTable.rowColor(p, logged: false, striped: true),
          'done': SetTable.rowColor(p, logged: true, striped: false),
        };
        expect(rows.values.map((c) => c.a), everyElement(1.0), reason: 'solid shades (H5)');
        expect(rows['striped'], isNot(rows['pending']), reason: 'the zebra shows');
        expect(contrast(rows['striped']!, rows['pending']!), greaterThan(1.05),
            reason: 'the zebra shows on chalk too, where a lighter stripe would not');
        final ink = {
          'values': p.textPrimary,
          'PREVIOUS, placeholders and a logged rating': p.textSecondary,
          'W': setTypeColor(SetType.warmup, p),
          'D': setTypeColor(SetType.drop, p),
          'F': setTypeColor(SetType.failure, p),
          'a record (the PR medal and toast)': p.recordText,
        };
        for (final r in rows.entries) {
          for (final t in ink.entries) {
            final ratio = contrast(t.value, r.value);
            expect(ratio, greaterThanOrEqualTo(4.5),
                reason: '${t.key} on a ${r.key} row is ${ratio.toStringAsFixed(2)}:1');
          }
        }
      });

      test("the workout's records, set types and accent read on cards and sheets too", () {
        // The PR toast and the summary's records sit on a card; the set
        // type sheet's letters on a sheet (strong glass).
        for (final sf in surfaces(p).entries) {
          for (final (name, c, min) in [
            ('recordText', p.recordText, 4.5),
            ('warmupText', p.warmupText, 4.5),
            ('dropText', p.dropText, 4.5),
            // Large numerals (rest countdown, effort guide) and the current
            // row's marks: 3:1.
            ('accentLarge', p.accentLarge, 3.0),
          ]) {
            final ratio = contrast(c, sf.value);
            expect(ratio, greaterThanOrEqualTo(min),
                reason: '$name on ${sf.key} is ${ratio.toStringAsFixed(2)}:1');
          }
        }
      });

      test('the dark palettes keep P3\'s colours; chalk gets its own shades', () {
        if (p.brightness == Brightness.dark) {
          expect((p.warmupText, p.recordText, p.accentLarge), (PlateColors.yellow, PlateColors.yellow, p.accent));
          expect(p.dropText, const Color(0xFF8AB4F8));
        } else {
          expect(p.warmupText, isNot(PlateColors.yellow), reason: 'the yellow is 1.6:1 on chalk');
          expect(p.accentLarge, p.accentText);
        }
      });

      test('plain body text is primary; small print is tertiary', () {
        final theme = buildAppTheme(p);
        expect(theme.textTheme.bodyMedium!.color, p.textPrimary,
            reason: "bodyMedium is Material's default text style");
        expect(theme.textTheme.bodySmall!.color, p.textTertiary);
        expect(theme.inputDecorationTheme.enabledBorder!.borderSide.color, p.controlBorder);
        expect(theme.textButtonTheme.style!.foregroundColor!.resolve({}), p.accentText,
            reason: 'dialog actions such as Set and Cancel are text');
      });
    });
  }

  test('each preset has a Chalk variant with its id, and unknown ids fall back to Competition',
      () {
    for (final dark in [...AppPalettes.all, ...AppPalettes.pro]) {
      final light = AppPalettes.resolve(dark.id, Brightness.light);
      expect(light.id, dark.id);
      expect(light.name, dark.name, reason: 'the swatch keeps its name');
      expect(light.brightness, Brightness.light);
      expect(AppPalettes.resolve(dark.id, Brightness.dark), same(dark));
    }
    expect(AppPalettes.resolve('neon', Brightness.light), same(AppPalettes.competitionChalk));
    expect(AppPalettes.resolve(null, Brightness.dark), same(AppPalettes.competition));
  });

  test('on chalk the white 5 kg plate becomes steel, readable as a tag and rim', () {
    for (final p in [...AppPalettes.chalk, ...AppPalettes.proChalk]) {
      final arms = p.muscle(MuscleGroups.arms);
      expect(arms, isNot(PlateColors.white));
      expect(contrast(arms, surfaces(p)['card']!), greaterThanOrEqualTo(4.5));
      expect(p.muscle(MuscleGroups.chest), PlateColors.red, reason: 'the other plates stay');
    }
    expect(AppPalettes.competition.muscle(MuscleGroups.arms), PlateColors.white);
  });

  test('only the CTA darkens: plates keep their competition colours', () {
    expect(AppPalettes.competition.primary, const Color(0xFFCC3338));
    expect(PlateColors.red, const Color(0xFFE0393E));
    expect(AppPalettes.competition.danger, PlateColors.red);
  });

  test('the contrast helper matches published WCAG values', () {
    expect(contrast(const Color(0xFFFFFFFF), const Color(0xFF000000)), closeTo(21, 0.001));
    expect(contrast(const Color(0xFF777777), const Color(0xFFFFFFFF)), closeTo(4.48, 0.01));
    // White at 50% on black blends to #808080.
    expect(contrast(const Color(0x80FFFFFF), const Color(0xFF000000)),
        closeTo(contrast(const Color(0xFF808080), const Color(0xFF000000)), 0.01));
  });
}
