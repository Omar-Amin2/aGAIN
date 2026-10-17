// Right to left (Arabic), past the insets that rtl_insets_test guards: a
// Positioned or a Border set by left or right alone stays put while the row
// around it mirrors, so a badge ends up on the wrong corner and an accent on
// the wrong side (F224; design/ux.md: "New code uses EdgeInsetsDirectional").
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/exercise_thumb.dart';

import '../support/harness.dart';

/// The arguments of the call whose `(` is at [open] in [code], split at its
/// top-level commas, without white space.
List<String> _args(String code, int open) {
  final out = <String>[];
  var depth = 0;
  final cur = StringBuffer();
  for (var i = open; i < code.length; i++) {
    final c = code[i];
    if ('([{'.contains(c)) {
      depth++;
      if (depth > 1) cur.write(c);
    } else if (')]}'.contains(c)) {
      depth--;
      if (depth == 0) break;
      cur.write(c);
    } else if (c == ',' && depth == 1) {
      out.add(cur.toString());
      cur.clear();
    } else {
      cur.write(c);
    }
  }
  out.add(cur.toString());
  return [
    for (final a in out)
      if (a.trim().isNotEmpty) a.replaceAll(RegExp(r'\s'), ''),
  ];
}

/// Files whose left and right really are physical (a Left or Right side
/// drawn as such): none yet. The photo compare's Before and After mirror.
const _physical = <String>{};

const _arabic = {SettingsController.languageKey: 'arabic'};

void main() {
  test('no Positioned or Border by left or right alone in lib/: start and end instead', () {
    final call = RegExp(r'\b(Positioned|Border)\(');
    final found = <String>[];
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final path = file.path.replaceAll(r'\', '/');
      if (!path.endsWith('.dart') || path.startsWith('lib/l10n/') || _physical.contains(path)) continue;
      // Comments may name the old forms.
      final code = [
        for (final line in file.readAsLinesSync()) line.trimLeft().startsWith('//') ? '' : line,
      ].join('\n');
      for (final m in call.allMatches(code)) {
        final args = _args(code, m.end - 1);
        String? side(String name) =>
            args.where((a) => a.startsWith('$name:')).map((a) => a.substring(name.length + 1)).firstOrNull;
        final (left, right) = (side('left'), side('right'));
        // The same on both sides (a 0/0 fill, a gutter each side) mirrors as it is.
        if ((left != null || right != null) && left != right) {
          found.add('$path:${'\n'.allMatches(code.substring(0, m.start)).length + 1}');
        }
      }
    }
    expect(found, isEmpty,
        reason: 'use PositionedDirectional(start:, end:) / BorderDirectional: Arabic mirrors the layout');
  });

  group('in Arabic', () {
    setUpAll(() async => L10n.init());
    tearDown(L10n.reset);

    testWidgets("a card thumbnail's camera badge is at its end corner, the left", (tester) async {
      await pumpSession(tester, prefs: _arabic);
      final badge = find.byIcon(Icons.photo_camera_rounded).first;
      final thumb = tester.getRect(find.ancestor(of: badge, matching: find.byType(ExerciseThumb)).first);
      final at = tester.getRect(badge);
      expect(at.center.dx, lessThan(thumb.center.dx));
      expect(at.bottom, greaterThan(thumb.center.dy), reason: 'still the bottom corner');
    });
  });
}
