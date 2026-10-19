import '../models/body_measurement.dart';

/// What Pro adds, and what stays free (roadmap §5.1). The copy here is shown
/// in the app (Pro screen, locked panels) and should match the store
/// listing and the terms word for word.
enum ProFeature {
  periodizedBlocks(
    title: 'Periodized blocks',
    summary: 'Multi-week strength and hypertrophy blocks that plan the work for you.',
    points: [
      'Strength Wave for strength, Hypertrophy PPL for muscle',
      'Training max adjusted automatically',
      'Volume that ramps across the block',
      'Deload weeks built in',
      // The RPE rule joins Top set as Pro (owner, 19 Oct, the money plan).
      'The RPE and Top set rules for your own routines',
    ],
  ),
  insightsPlus(
    title: 'Insights+',
    summary: 'Charts you design yourself, and a heads-up when you stall.',
    points: [
      'Every chart over a year or all time (free charts show the last 4 months)',
      'Custom charts: any metric, exercise and range, year over year',
      'RPE-adjusted estimated 1RM',
      'Plateau alerts and personal weekly set targets',
      // Pro (owner, 17 Oct): Strong and Hevy log no sides at all. Logging
      // each side stays free (FreePromise's Logging).
      'The left/right balance trend of one-side exercises',
      'A monthly report you can share',
    ],
  ),
  gymProfiles(
    title: 'Gym profiles',
    summary: 'The equipment of every gym you train at.',
    points: ['Equipment and dumbbell and stack steps for each gym', 'Switch gyms in one tap'],
  ),
  themes(
    title: 'Extra looks',
    summary: 'More colour themes and backgrounds, in light and dark.',
    // Only Competition with Plate face and Plain is free (owner, 14 Oct). No
    // alternative app icons (owner, 17 Oct: not doing them).
    points: [
      'Blue plate, Garage, Green plate and Black iron themes',
      'Rubber floor, Tread plate and Concrete backgrounds',
      'Each in light and dark',
    ],
  ),

  /// Plan with AI's Connect an app (owner, 18 Oct: AI planning is Pro).
  /// Only the connection is: Copy & paste is a prompt anyone can copy, so
  /// it stays free (gating text would be trivial to get round). Checked on
  /// the server too (functions/src/mcp/pro.ts). Free until Pro goes on
  /// sale; an AI app connected before then keeps working (owner: that
  /// much grandfathering, nothing more).
  aiConnect(
    title: 'Connect an AI app',
    summary: 'Claude, ChatGPT or another AI app plans your routines and puts them straight into the app.',
    points: [
      'Works with Claude, ChatGPT and other apps that take connectors',
      'It sees your routines and recent workouts, so the plan fits',
      'It makes and changes routines; it can\'t delete anything',
      'Copy & paste with any AI stays free',
    ],
  );

  const ProFeature({required this.title, required this.summary, required this.points});

  final String title;
  final String summary;

  /// What it can do. A free user sees this list, never a blurred copy of
  /// their own data (roadmap §5.1, "When Pro ends").
  final List<String> points;

  /// Features that work in this build: all five (AI from 18 Oct), each tested
  /// (roadmap §5.3 item 4). Sales still open only in a build given a store
  /// key (`REVENUECAT_*_KEY`): without one the test store sells nothing
  /// (`ProController.salesOpen`).
  static const Set<ProFeature> shipped = {periodizedBlocks, insightsPlus, gymProfiles, themes, aiConnect};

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

/// What Pro adds as the Pro screen lists it, one line each: every Pro
/// feature in this build, by what keeps lifters (owner, 17 Oct; Masareefy's
/// paywall lesson 12: benefits ordered by what keeps people, one line, no
/// adjectives; re-measure before reordering). [feature] is the
/// [ProFeature] a Pro badge opens the screen on, shown with its points.
/// Nothing that isn't built: no alternative app icons, no AI coach.
enum ProBenefit {
  programs(
    'Programs that progress on their own',
    'PHUL, 5/3/1, GZCLP, Strength Wave and Hypertrophy PPL',
    ProFeature.periodizedBlocks,
  ),
  insights(
    'Insights+',
    'Charts over a year or all time, custom charts of any metric, RPE-adjusted 1RM, plateau alerts, '
        'set targets, left/right balance and a monthly report',
    ProFeature.insightsPlus,
  ),
  gyms('Gym profiles', "Each gym's equipment and weight steps, a tap to switch", ProFeature.gymProfiles),
  // Not measured yet (owner, 18 Oct): after the measured ones.
  ai(
    'Connect an AI app',
    'Claude or ChatGPT plans your routines and puts them straight into the app',
    ProFeature.aiConnect,
  ),
  liveSync('Live sync on all your phones', 'Every phone you sign in on stays up to date'),
  body('Body measurements and progress photos', 'Body fat, chest, arms and more, and photos side by side'),
  photoBackup('Progress-photo backup', 'Copies kept in your account, back on a new phone'),
  looks(
    'Pro looks',
    'Blue plate, Garage, Green plate and Black iron, and the Rubber floor, Tread plate and Concrete backgrounds',
    ProFeature.themes,
  );

  const ProBenefit(this.title, this.detail, [this.feature]);

  final String title;
  final String detail;
  final ProFeature? feature;
}

/// The three rows at the top of the Pro screen, by the outcome each one is
/// for (owner, 18 Oct: "outcome first", the plans right under them). The
/// details are [ProFeature]'s own words; [ProBenefit] stays the full list,
/// a tap away.
abstract final class ProHighlights {
  /// (feature, title, detail).
  static const rows = [
    (ProFeature.periodizedBlocks, 'Periodized blocks', 'Multi-week strength and hypertrophy blocks that plan the work for you.'),
    (ProFeature.insightsPlus, 'All-time charts and plateau alerts', 'Every chart over a year or all time, and a heads-up when you stall.'),
    (ProFeature.gymProfiles, "Every gym's equipment", 'Equipment and dumbbell and stack steps for each gym'),
  ];
}

/// The free line. It never moves (roadmap §5.1): published in the app, on
/// the store listing and in the terms.
abstract final class FreePromise {
  static const headline = "What's free";

  // Free today, not forever (owner, 19 Oct): what's free may change if it
  // costs too much to run, but never what the lifter recorded.
  static const intro =
      'Everything below is free today, with no limits and no account needed. '
      'Pro adds extras on top. If something here ever moves to Pro, what you '
      'recorded with it stays yours to see and export.';

  /// (area, what is free).
  static const areas = [
    (
      'Logging',
      'Unlimited sets, set types, effort, left and right sides, previous values, PRs, '
          'pause, notes and machine photos',
    ),
    (
      'Routines and programs',
      // By name (audit B1): 5/3/1 and GZCLP are listed under Intermediate
      // and are Pro, so "the intermediate programs" would promise them.
      'Unlimited routines and custom exercises, and seven starter programs: Starter Full Body, '
          'Dumbbell Basics, No-Equipment Starter, Barbell Basics 3×5, Upper/Lower, Push Pull Legs and '
          'Dumbbell Upper/Lower',
    ),
    // The rules by their names in the builder (audit B3): the Top set rule
    // and the worked-out training-max raise are Pro; a max set by hand isn't.
    (
      'Progression',
      'The Linear and Rep range rules, deloads, calibration, training maxes you set by hand, '
          'and the "Why?" behind each',
    ),
    ('Body', 'Body weight and waist history'),
    ('Rest timer', 'Per-set rest, rest before the next exercise and the lock-screen countdown'),
    // The last 4 months (FreeCharts, owner 14 Oct); the left/right balance
    // trend is Insights+ (owner, 17 Oct).
    ('Charts', 'Every chart over the last 4 months, all-time PRs and records, and goals'),
    ('Tools', "Plate math, the warm-up ramp and one gym's equipment"),
    (
      'Your data',
      'CSV export, Strong and Hevy import, backup files, Recently deleted, an account, '
          'automatic cloud backup of one phone and restore onto a new one, and account deletion',
    ),
    // Not "every theme" (audit B2): only Competition's look (owner, 14 Oct);
    // the rest are Pro's ([ProFeature.themes]).
    ('Look', 'The Competition theme in light and dark, and the Plate face and Plain backgrounds'),
  ];

  /// The pledge, in the Pro screen's small print at its foot (owner, 18
  /// Oct). A block is written a week at a time while Pro is on
  /// ([ProPrograms.weeks]), so it says what a block keeps.
  static const whenProEnds =
      'Your workouts and data are always yours. If Pro ends, nothing you logged is deleted or locked. A block keeps the weeks it has written; the weeks after them come with Pro.';

  static const pledges = [
    'No ads, ever.',
    whenProEnds,
    'Lifetime means lifetime: every Pro feature that runs on your phone, now and later.',
    'If we ever shut down, a final update unlocks every Pro feature offline for everyone.',
  ];
}

/// Pro features that are free until Pro goes on sale (owner, 12 Oct 2026):
/// built before Pro, so they launch free and say so with an
/// [EarlyAccessBadge]. When sales open, ProGate takes over; what the
/// lifter recorded stays theirs (roadmap §5.1, "When Pro ends").
abstract final class EarlyAccess {
  static const badge = 'Free for now';

  static const intro =
      'These are Pro features, free to use until Pro goes on sale. After that, '
      'everything you recorded with them stays yours to see and export.';

  /// (what, the detail).
  static const areas = [
    ('Advanced programs', 'PHUL, 5/3/1 and GZCLP'),
    ('Body measurements', 'Everything beyond body weight and waist'),
    ('Progress photos', 'And comparing them side by side'),
    ('Long-range charts', 'Every chart over a year or all time'),
    ('Extra looks', 'The Blue plate and Garage themes and three more backgrounds'),
    ('Connecting an AI app', 'Claude, ChatGPT and others, in Plan with AI'),
  ];

  /// Starter programs (`ProgramTemplate.id`) that join Pro.
  static const advancedPrograms = {'adv_phul', 'fixed_531', 'fixed_gzclp'};

  /// Measurements that stay free ([FreePromise]'s Body).
  static const freeMeasurements = {MeasurementKind.weight, MeasurementKind.waist};

  /// An InBody scan's own kinds are free to type in too (owner, 18 Oct);
  /// reading them off a sheet's photo is Pro's (`inBodyScanUsable`).
  static bool isProMeasurement(MeasurementKind kind) => !freeMeasurements.contains(kind) && !kind.scanOnly;
}

/// How far back charts reach without Pro (owner, 14 Oct: 4 months, a
/// month past Hevy's 3, since everything else is free). A year and all time
/// are Pro's ([ProFeature.insightsPlus]); records, goals, totals and the
/// history itself always cover everything. `ChartRange.fourMonths` is
/// this window.
abstract final class FreeCharts {
  static const months = 4;
}

/// Programs that are Pro from the start (Pro's periodized blocks, never
/// free so nothing moves behind Pro later): offered once Pro is on sale.
/// One already installed keeps the weeks it has written as ordinary
/// routines if Pro ends; the weeks after them come with Pro (`BlockWeeks`).
abstract final class ProPrograms {
  /// `ProgramTemplate.id`s.
  static const ids = {'pro_strength_wave', 'pro_ppl_hypertrophy'};

  /// Weeks in a block: three that build and a deload. A block is written a
  /// week at a time, each next week only while Pro is on (owner, 18 Oct):
  /// written all at once, a month of Pro bought the whole block for good
  /// (`BlockWeeks`).
  static const weeks = 4;
}
