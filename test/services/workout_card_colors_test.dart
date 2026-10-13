// The lock-screen card in the theme the lifter chose (owner, 13 Oct: "it is
// only yellow"): each theme's plate colour, readable as text on a dark and a
// light lock screen, with black or white text on its buttons.
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/live_activity_service.dart';
import 'package:workout_tracker/theme/app_palette.dart';

const _black = Color(0xFF000000);
const _white = Color(0xFFFFFFFF);

void main() {
  test('every theme gives the card its own colour, readable on either lock screen', () {
    final seen = <Color>{};
    for (final p in [...AppPalettes.all, ...AppPalettes.pro]) {
      final c = WorkoutCardColors.of(p.id);
      expect(WorkoutCardColors.contrast(c.dark, _black), greaterThanOrEqualTo(4.5), reason: p.id);
      expect(WorkoutCardColors.contrast(c.light, _white), greaterThanOrEqualTo(4.5), reason: p.id);
      expect(WorkoutCardColors.contrast(c.onDark, c.dark), greaterThanOrEqualTo(4.5), reason: p.id);
      expect(WorkoutCardColors.contrast(c.onLight, c.light), greaterThanOrEqualTo(4.5), reason: p.id);
      seen.add(c.dark);
    }
    expect(seen.length, greaterThan(1), reason: 'not one yellow for every theme');
    final competition = WorkoutCardColors.of('competition').dark;
    expect(competition.r, greaterThan(competition.b), reason: 'Competition is red');
    expect(WorkoutCardColors.of('blue').dark.b, greaterThan(WorkoutCardColors.of('blue').dark.r));
  });

  test('sent with the card as 0xAARRGGBB, and a new theme is a new card', () {
    final card = WorkoutCard(
      sessionId: 's',
      workout: 'Push',
      headline: 'Bench Press',
      clockStart: DateTime(2026, 10, 13),
      colors: WorkoutCardColors.of('blue'),
    );
    final state = card.stateMap();
    expect(state['accentDark'], WorkoutCardColors.of('blue').dark.toARGB32());
    expect(state.keys, containsAll(['onAccentDark', 'accentLight', 'onAccentLight']));
    final garage = WorkoutCard(
      sessionId: 's',
      workout: 'Push',
      headline: 'Bench Press',
      clockStart: DateTime(2026, 10, 13),
      colors: WorkoutCardColors.of('garage'),
    );
    expect(garage == card, isFalse);
    expect(
        WorkoutCard(sessionId: 's', workout: 'Push', headline: 'Bench Press', clockStart: DateTime(2026, 10, 13))
            .stateMap()
            .containsKey('accentDark'),
        isFalse);
  });
}
