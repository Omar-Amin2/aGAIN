import SwiftUI
import WidgetKit

/// The widget extension's entry point: only the workout's Live Activity
/// (no home-screen widgets).
@main
struct RestTimerLiveBundle: WidgetBundle {
  var body: some Widget {
    WorkoutLiveActivity()
  }
}
