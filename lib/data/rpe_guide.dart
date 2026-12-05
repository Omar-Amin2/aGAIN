/// What each effort rating means, for the guide behind the ⓘ next to the
/// effort chips. Plain data: the guide sheet renders it with `...map`, so
/// copy changes never touch widget code.
library;

/// RPE 10 down to 6, each with the reps left in reserve (RIR) it means.
/// The RIR scale shows the same rows by their `rir`; it is stored as
/// RPE = 10 − RIR.
const List<Map<String, Object>> rpeGuide = [
  {'rpe': '10', 'rir': '0', 'meaning': 'Max effort. No reps left.'},
  {'rpe': '9', 'rir': '1', 'meaning': 'One more rep was possible.'},
  {'rpe': '8', 'rir': '2', 'meaning': 'Two more reps were possible.'},
  {'rpe': '7', 'rir': '3', 'meaning': 'Three more reps; fast, solid set.'},
  {'rpe': '6', 'rir': '4+', 'meaning': 'Four or more left; a warm-up feel.'},
];

/// The simple scale, stored in `set_entries.effort` and never as RPE.
const List<Map<String, Object>> simpleEffortGuide = [
  {'label': 'Easy', 'meaning': 'Plenty left: four reps or more in the tank.'},
  {'label': 'Good', 'meaning': 'Challenging, with two or three reps left.'},
  {'label': 'Hard', 'meaning': 'At or near failure: one rep left, or none.'},
];

/// The guide's opening line for each scale, by `EffortScale.name`.
const Map<String, String> effortGuideIntro = {
  'rpe': 'Rate of Perceived Exertion, scored by how many more reps you could have '
      'done. Optional. Tap a number right after a set to rate it, or drag along '
      'the bar for half points (8½).',
  'rir': 'Reps in reserve: how many more reps you could have done. Optional. Tap a '
      'number right after a set to rate it. It is saved as RPE (10 − RIR), so '
      'charts and exports read the same either way.',
  'simple': 'How the set felt. Optional. Tap one right after a set to rate it.',
};
