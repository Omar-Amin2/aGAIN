// WCAG 2.x contrast of every palette preset, computed in plain Dart: text
// needs 4.5:1 and control outlines 3:1 on each surface the app paints.
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/session/set_labels.dart';
import 'package:workout_tracker/widgets/session/set_table.dart';

import '../support/contrast.dart';

void main() {
  for (final p in AppPalettes.all) {
    group('${p.name} palette', () {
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

      test('controlBorder is at least 3:1 on the same fills', () {
        for (final s in surfaces(p).entries) {
          final ratio = contrast(p.controlBorder, s.value);
          expect(ratio, greaterThanOrEqualTo(3),
              reason: 'controlBorder on ${s.key} is ${ratio.toStringAsFixed(2)}:1');
        }
      });

      test('CTA labels are at least 4.5:1 on the primary fill', () {
        expect(contrast(p.onPrimary, p.primary), greaterThanOrEqualTo(4.5));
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
        final ink = {
          'values': p.textPrimary,
          'PREVIOUS, placeholders and a logged rating': p.textSecondary,
          'W': PlateColors.yellow,
          'D': dropSetText,
          'F': p.dangerText,
        };
        for (final r in rows.entries) {
          for (final t in ink.entries) {
            final ratio = contrast(t.value, r.value);
            expect(ratio, greaterThanOrEqualTo(4.5),
                reason: '${t.key} on a ${r.key} row is ${ratio.toStringAsFixed(2)}:1');
          }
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
