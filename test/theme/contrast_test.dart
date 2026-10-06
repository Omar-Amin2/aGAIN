// WCAG 2.x contrast of every palette preset, dark and light (Chalk),
// computed in plain Dart: text needs 4.5:1 and control outlines 3:1 on each
// surface the app paints.
import 'dart:math' as math;
import 'dart:ui' show Brightness;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/history_calendar.dart';

/// Relative luminance of an opaque sRGB colour.
double luminance(Color c) {
  double linear(double v) =>
      v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b);
}

/// Contrast of [fg] painted on the opaque [bg]. A translucent [fg] is
/// blended onto [bg] first, as the screen would show it.
double contrast(Color fg, Color bg) {
  assert(bg.a == 1, 'backgrounds are opaque');
  final a = luminance(Color.alphaBlend(fg, bg));
  final b = luminance(bg);
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}

/// The opaque surfaces text sits on, by name.
Map<String, Color> surfaces(AppPalette p) {
  final card = Color.alphaBlend(p.glassFill, p.base);
  return {
    'base': p.base,
    // GlassPanel, list rows and sheets.
    'card': card,
    // Highlighted glass, dialogs and snackbars.
    'strong': Color.alphaBlend(p.glassFillStrong, p.base),
    // Steppers, fields and buttons inside a card.
    'control on card': Color.alphaBlend(p.glassFill, card),
  };
}

void main() {
  for (final p in [...AppPalettes.all, ...AppPalettes.chalk]) {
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

      test('successText is at least 4.5:1 on its own tint, the met-target badge', () {
        final card = surfaces(p)['card']!;
        final badge = Color.alphaBlend(p.success.withValues(alpha: 0.2), card);
        expect(contrast(p.successText, badge), greaterThanOrEqualTo(4.5));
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
    for (final dark in AppPalettes.all) {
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
    for (final p in AppPalettes.chalk) {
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
