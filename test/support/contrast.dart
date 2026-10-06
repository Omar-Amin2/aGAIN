// WCAG 2.x contrast in plain Dart, for the palette tests and for checking the
// colour a screen actually paints its text in.
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/theme/app_palette.dart';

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

/// Every text [finder] matches is painted at least 4.5:1 on each of the
/// palette's [surfaces] (3:1 for large text), in the colour it really gets:
/// its own style merged with what it inherits, e.g. a TextButton's
/// foreground. Unlike `textContrastGuideline`, this doesn't depend on the
/// semantics tree or on sampling the screenshot, so a merged label or a
/// translucent panel can't hide a dark colour.
void expectReadableText(WidgetTester tester, Finder finder, AppPalette palette) {
  final paragraphs = [
    for (final e in finder.evaluate())
      if (e.renderObject case final RenderParagraph p) p,
  ];
  expect(paragraphs, isNotEmpty, reason: 'no text found by $finder');
  for (final paragraph in paragraphs) {
    paragraph.text.visitChildren((span) {
      final style = span.style;
      final color = style?.color;
      if (color == null || span is! TextSpan || (span.text ?? '').trim().isEmpty) return true;
      final size = style?.fontSize ?? 14;
      final bold = (style?.fontWeight?.value ?? 400) >= 700;
      final minimum = size >= 18 || (bold && size >= 14) ? 3.0 : 4.5;
      for (final s in surfaces(palette).entries) {
        final ratio = contrast(color, s.value);
        expect(ratio, greaterThanOrEqualTo(minimum),
            reason: '"${span.text}" on ${s.key} in ${palette.name} is '
                '${ratio.toStringAsFixed(2)}:1');
      }
      return true;
    });
  }
}
