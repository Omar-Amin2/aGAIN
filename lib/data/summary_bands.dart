/// The workout summary's result bands (Lab 2's threshold result screen):
/// the score, a whole percentage from 0 to 100, picks the band whose
/// `min`..`max` holds it. Plain data: the summary renders the scale with
/// `...map`, so copy changes never touch widget code.
///
/// The words never judge a short day: a deload or a cut-short session is
/// still "a good start".
library;

const List<Map<String, Object>> summaryBands = [
  {'min': 0, 'max': 49, 'label': 'Good start: every session counts', 'range': '0–49'},
  {'min': 50, 'max': 74, 'label': 'Solid session', 'range': '50–74'},
  {'min': 75, 'max': 99, 'label': 'On target', 'range': '75–99'},
  {'min': 100, 'max': 100, 'label': 'Full session', 'range': '100'},
];

/// The band [score] (0–100) falls in. Scores outside 0–100 are clamped.
Map<String, Object> summaryBandFor(int score) {
  final s = score.clamp(0, 100);
  return summaryBands.firstWhere(
    (b) => s >= (b['min'] as int) && s <= (b['max'] as int),
    orElse: () => summaryBands.first,
  );
}

/// The band's label, e.g. "On target".
String bandLabel(Map<String, Object> band) => band['label'] as String;
