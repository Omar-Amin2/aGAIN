import '../services/upsell_policy.dart';

/// Home · Routines · Exercises · Progress (owner, 17 Oct: History, Trends
/// and Measures are Progress's pages, `ProgressSegment`; owner, 4 Dec: the
/// exercise library is a tab of its own, no longer Routines' second page).
enum AppTab {
  home(UpsellPlace.home),
  routines(UpsellPlace.routines),
  exercises(UpsellPlace.library),
  progress(null);

  const AppTab(this.upsellPlace);

  /// Where the tab sits in the no-nagging rules; Progress's is its page's
  /// (`ProgressSegment.upsellPlace`: History is a never-place).
  final UpsellPlace? upsellPlace;
}
