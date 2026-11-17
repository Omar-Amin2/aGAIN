import '../services/upsell_policy.dart';

/// Home · Routines · Progress (owner, 17 Oct: History, Trends and Measures
/// are Progress's pages, `ProgressSegment`).
enum AppTab {
  home(UpsellPlace.home),
  routines(UpsellPlace.routines),
  progress(null);

  const AppTab(this.upsellPlace);

  /// Where the tab sits in the no-nagging rules; Progress's is its page's
  /// (`ProgressSegment.upsellPlace`: History is a never-place).
  final UpsellPlace? upsellPlace;
}
