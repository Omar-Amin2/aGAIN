/// What Pro adds, and what stays free (roadmap §5.1). The copy here is shown
/// in the app (Pro screen, locked panels) and should match the store
/// listing and the terms word for word.
enum ProFeature {
  periodizedBlocks(
    title: 'Periodized blocks',
    summary: 'Multi-week strength blocks that plan the work for you.',
    points: [
      'Training max adjusted automatically',
      'Volume that ramps across the block',
      'Deload weeks built in',
    ],
  ),
  insightsPlus(
    title: 'Insights+',
    summary: 'Charts you design yourself, and a heads-up when you stall.',
    points: [
      'Custom charts: any metric, exercise and range, year over year',
      'RPE-adjusted estimated 1RM',
      'Plateau alerts and personal weekly set targets',
      'A monthly report you can share',
    ],
  ),
  gymProfiles(
    title: 'Gym profiles',
    summary: 'The equipment of every gym you train at.',
    points: ['Plates, bars and dumbbell steps for each gym', 'Switch gyms in one tap'],
  ),
  themes(
    title: 'Extra looks',
    summary: 'More themes and alternative app icons.',
    points: ['Extra colour themes', 'Alternative app icons'],
  );

  const ProFeature({required this.title, required this.summary, required this.points});

  final String title;
  final String summary;

  /// What it can do. A free user sees this list, never a blurred copy of
  /// their own data (roadmap §5.1, "When Pro ends").
  final List<String> points;

  /// Features that work in this build. None do yet: they ship in P9 with
  /// the rest of Pro, and nothing is sold until at least two of them are
  /// tested (roadmap §5.3 item 4).
  static const Set<ProFeature> shipped = {};

  bool get isAvailable => shipped.contains(this);

  /// True once real purchases may open (see `ProController.salesOpen`).
  static bool get anyAvailable => shipped.isNotEmpty;

  static ProFeature? byName(Object? name) {
    for (final f in values) {
      if (f.name == name) return f;
    }
    return null;
  }
}

/// The free line. It never moves (roadmap §5.1): published in the app, on
/// the store listing and in the terms.
abstract final class FreePromise {
  static const headline = 'Free forever';

  static const intro =
      'Everything below is free for good, with no limits and no account needed. '
      'Pro only adds extras on top.';

  /// (area, what is free).
  static const areas = [
    (
      'Logging',
      'Unlimited sets, set types, effort, left and right sides, previous values, PRs, '
          'pause, notes and machine photos',
    ),
    ('Routines and programs', 'Unlimited routines and custom exercises, and every starter program'),
    ('Progression', 'Every progression rule, deloads, calibration, and the "Why?" behind each'),
    ('Rest timer', 'Per-set rest, rest before the next exercise and the lock-screen countdown'),
    (
      'Charts',
      'Every chart in Trends with no time limit, PRs, goals and the left/right balance trend',
    ),
    ('Tools', "Plate math, the warm-up ramp and one gym's equipment"),
    (
      'Your data',
      'CSV export, Strong and Hevy import, backup files, Recently deleted, an account, '
          'cloud backup and sync, and account deletion',
    ),
    ('Look', 'Every theme and backdrop in the app today'),
  ];

  static const pledges = [
    'No ads, ever.',
    'If Pro ends, nothing you made is deleted, locked or blurred. Blocks carry on as '
        'ordinary routines.',
    'Lifetime means lifetime: every Pro feature that runs on your phone, now and later.',
    'If we ever shut down, a final update unlocks every Pro feature offline for everyone.',
  ];
}
