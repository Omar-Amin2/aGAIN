import ActivityKit
import SwiftUI
import WidgetKit

/// The workout's lock-screen card and its Dynamic Island (roadmap P8;
/// hevy-reference §2.12): the exercise of the set that is next, which set
/// it is ("Set 3 of 4") and its reps and weight, and either the rest
/// counting down (with the workout's elapsed time under it) or, between
/// rests, the workout's own clock counting up.
///
/// Both clocks are `Text(timerInterval:)`, drawn by the system, so they
/// tick with the app asleep. At the end of a rest the card goes stale
/// (`staleDate`, iOS 16.2+) and says "Rest over" with the set that is up.
/// A tap opens the running workout (`widgetURL`).
///
/// From iOS 17 it has the lock screen's rest buttons (`CardButtons`,
/// `WorkoutCardViews.swift`): Complete set, −15, +15 and Skip, which act
/// without opening the app.
///
/// Every state is said in words as well as by the accent colour (the theme
/// the lifter chose, a readable shade of it on a light lock screen; plate
/// yellow on a card from an older build), and the text uses
/// the system's styles, so it follows Dynamic Type (up to what fits the
/// lock screen's height) and both appearances. The views are in
/// `WorkoutCardViews.swift`, which RunnerTests lays out too.
struct WorkoutLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
      WorkoutCardView(context: context)
        .widgetURL(URL(string: context.attributes.link))
    } dynamicIsland: { context in
      let card = CardModel(context: context)
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          CardStatusLabel(card: card, accent: CardColors.accent(.dark, card.state))
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .environment(\.layoutDirection, card.direction)
        }
        DynamicIslandExpandedRegion(.trailing) {
          CardClock(card: card)
            .font(.system(.title3, design: .rounded).weight(.bold))
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: 96, alignment: .trailing)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .environment(\.layoutDirection, card.direction)
        }
        DynamicIslandExpandedRegion(.bottom) {
          CardIslandBottom(card: card)
        }
      } compactLeading: {
        Image(systemName: card.status.symbol)
          .foregroundStyle(CardColors.accent(.dark, card.state))
          .accessibilityLabel(card.status.text)
      } compactTrailing: {
        CardClock(card: card)
          .font(.caption.weight(.semibold))
          .monospacedDigit()
          .multilineTextAlignment(.trailing)
          .lineLimit(1)
          .frame(maxWidth: 60, alignment: .trailing)
      } minimal: {
        CardClock(card: card)
          .font(.caption2.weight(.semibold))
          .monospacedDigit()
          .multilineTextAlignment(.center)
          .lineLimit(1)
          .minimumScaleFactor(0.5)
      }
      .widgetURL(URL(string: context.attributes.link))
      .keylineTint(CardColors.accent(.dark, card.state))
    }
  }
}

extension CardModel {
  /// The card as ActivityKit hands it to the view: stale once the rest's
  /// end has come (iOS 16.2+; on 16.1 an end that has passed reads as over
  /// whenever the card is drawn).
  init(context: ActivityViewContext<WorkoutActivityAttributes>, now: Date = Date()) {
    var stale = false
    if #available(iOS 16.2, *) { stale = context.isStale }
    self.init(attributes: context.attributes, state: context.state, stale: stale, now: now)
  }
}

/// The lock-screen card ("Rest over" once stale, with the set that is up).
struct WorkoutCardView: View {
  let context: ActivityViewContext<WorkoutActivityAttributes>
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    WorkoutCardContent(card: CardModel(context: context), scheme: scheme)
  }
}
