// Right to left (Arabic): insets are by start and end, not left and right
// (design/ux.md: "New code uses EdgeInsetsDirectional"), so a card's text
// keeps its edge and the workout bar's title clears its rounded corner in
// both directions. A guard over lib/, and the bar's and the tabs' header's
// geometry in Arabic, to the dp.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/common.dart';
import 'package:workout_tracker/widgets/home/home_week.dart';
import 'package:workout_tracker/widgets/workout_bar.dart';

import '../support/harness.dart';
import '../support/workout_bar.dart';
import '../support/workouts.dart';

/// The arguments of the call whose `(` is at [open] in [code], split at its
/// top-level commas.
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

/// Files whose left/right insets really are physical (a Left or Right side
/// drawn as such, or laid out under `Directionality.ltr`): none yet.
const _physical = <String>{};

const _arabic = {SettingsController.languageKey: 'arabic'};

void main() {
  test('no left/right-only EdgeInsets in lib/: start and end instead', () {
    final call = RegExp(r'EdgeInsets\.(fromLTRB|only)\(');
    final found = <String>[];
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final path = file.path.replaceAll(r'\', '/');
      if (!path.endsWith('.dart') || path.startsWith('lib/l10n/') || _physical.contains(path)) continue;
      final code = file.readAsStringSync();
      for (final m in call.allMatches(code)) {
        final args = _args(code, m.end - 1);
        final bool oneSided;
        if (m[1] == 'fromLTRB') {
          oneSided = args.length == 4 && args[0] != args[2];
        } else {
          String? side(String name) =>
              args.where((a) => a.startsWith('$name:')).map((a) => a.substring(name.length + 1)).firstOrNull;
          final (left, right) = (side('left'), side('right'));
          oneSided = (left != null || right != null) && left != right;
        }
        if (oneSided) found.add('$path:${'\n'.allMatches(code.substring(0, m.start)).length + 1}');
      }
    }
    expect(found, isEmpty,
        reason: 'use EdgeInsetsDirectional.fromSTEB / .only(start:, end:): Arabic mirrors the layout');
  });

  group('in Arabic', () {
    setUpAll(() async => L10n.init());
    tearDown(L10n.reset);

    testWidgets("the workout bar's title is 16 dp from its start edge, as in English; the timer icon's gap "
        'is before the time', (tester) async {
      await pumpSession(tester, prefs: _arabic);
      expect(Directionality.of(tester.element(find.byType(HomeScreen, skipOffstage: false))), TextDirection.rtl);
      await tester.tap(find.byTooltip(tr('Minimise workout')));
      await tester.pumpAndSettle();
      final bar = tester.getRect(workoutBar);
      final title = tester.getRect(find.descendant(of: workoutBar, matching: find.text('Legs')));
      expect(bar.right - title.right, 16);
      final icon = tester.getRect(find.descendant(of: workoutBar, matching: find.byIcon(Icons.timer_outlined)));
      final details = tester.getRect(find.byKey(WorkoutInProgressBar.detailsKey));
      expect(icon.left - details.right, 4);
    });

    testWidgets("a tab's title shares the one text edge with its cards' text: 32 dp from the right",
        (tester) async {
      final app = await pumpApp(tester, prefs: _arabic);
      final days = await savePushPullLegs(app);
      // A program running, so Home has its day card.
      await app.routines.createProgram('PPL', [for (final r in days) r.id]);
      await tester.pumpAndSettle();
      final width = tester.getSize(find.byType(HomeScreen)).width;
      final header = find.descendant(of: find.byType(ScreenHeader), matching: find.byType(Text)).first;
      // Home's day card: its first line ("Today") on the same edge.
      final label = find.descendant(of: find.byType(HomeDayCard), matching: find.byType(Text)).first;
      expect(width - tester.getRect(header).right, 32);
      expect(width - tester.getRect(label).right, 32);
    });
  });
}
