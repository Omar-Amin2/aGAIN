import ActivityKit
import AppIntents
import SwiftUI

// The workout card's views (roadmap P8; hevy-reference §2.12 "Lock screen"
// and S26), built into both targets: RestTimerLive draws them on the lock
// screen and in the Dynamic Island (`RestTimerLiveActivity.swift` hands
// them ActivityKit's context), and RunnerTests lays them out on the
// simulator to hold them to the lock screen's height and the 48 pt tap
// target at every text size.

/// The app's accent: `AppPalettes`' plate yellow on dark, and its gold text
/// shade (at least 4.5:1) where the lock screen is light.
enum CardColors {
  static let yellow = Color(red: 0xF2 / 255, green: 0xC2 / 255, blue: 0x30 / 255)
  static let gold = Color(red: 0x7A / 255, green: 0x5C / 255, blue: 0x00 / 255)

  static func accent(_ scheme: ColorScheme) -> Color { scheme == .dark ? yellow : gold }

  /// Text on the accent: black on the yellow, white on the gold (both well
  /// over 4.5:1).
  static func onAccent(_ scheme: ColorScheme) -> Color { scheme == .dark ? .black : .white }

  /// The theme's accent the app sent with [state] (Settings › Theme), or
  /// the plate yellow for a card without one. The island is dark in either
  /// appearance, so it takes the dark one.
  @available(iOS 16.1, *)
  static func accent(_ scheme: ColorScheme, _ state: WorkoutActivityAttributes.ContentState) -> Color {
    let argb = scheme == .dark ? state.accentDark : state.accentLight
    return argb.map(color) ?? accent(scheme)
  }

  @available(iOS 16.1, *)
  static func onAccent(_ scheme: ColorScheme, _ state: WorkoutActivityAttributes.ContentState) -> Color {
    let argb = scheme == .dark ? state.onAccentDark : state.onAccentLight
    return argb.map(color) ?? onAccent(scheme)
  }

  static func color(_ argb: Int) -> Color {
    Color(
      .sRGB,
      red: Double((argb >> 16) & 0xFF) / 255,
      green: Double((argb >> 8) & 0xFF) / 255,
      blue: Double(argb & 0xFF) / 255,
      opacity: Double((argb >> 24) & 0xFF) / 255)
  }
}

/// The card's state and words, worked out once for every view of it.
@available(iOS 16.1, *)
struct CardModel {
  let attributes: WorkoutActivityAttributes
  let state: WorkoutActivityAttributes.ContentState
  let phase: CardPhase
  /// The buttons it offers (`ContentState.buttons(at:stale:)`), drawn on
  /// iOS 17 and later.
  let buttons: [CardButton]

  /// `stale`: ActivityKit says the rest's end (the stale date) has come.
  init(
    attributes: WorkoutActivityAttributes, state: WorkoutActivityAttributes.ContentState, stale: Bool,
    now: Date = Date()
  ) {
    self.attributes = attributes
    self.state = state
    phase = state.phase(at: now, stale: stale)
    buttons = state.buttons(at: now, stale: stale)
  }

  /// The line above the exercise, in words (the app's language, as Dart
  /// sent them; English without) and with a symbol.
  var status: (text: String, symbol: String) {
    switch phase {
    case .resting: return (state.word("resting", "Resting"), "timer")
    case .restPaused: return (state.word("restPaused", "Rest paused"), "pause.circle")
    case .restOver: return (state.word("restOver", "Rest over"), "bell")
    case .workout:
      if state.clockPausedAt != nil { return (state.word("workoutPaused", "Workout paused"), "pause.circle") }
      if state.done { return (attributes.workout, "checkmark.circle") }
      return (attributes.workout, "dumbbell.fill")
    }
  }

  /// Under the exercise: the set, or what the end of the rest calls for.
  var detail: String? {
    if case .restOver = phase { return state.restOver ?? state.detail }
    return state.detail
  }

  /// The rest counting down, for the progress bar.
  var restRange: ClosedRange<Date>? {
    if case .resting(let range) = phase { return range }
    return nil
  }

  /// Whether the buttons are drawn: there are some, on iOS 17 or later.
  var showsButtons: Bool {
    if #available(iOS 17.0, *) { return !buttons.isEmpty }
    return false
  }

  /// Right to left for an app in Arabic (`ContentState.rtl`): Runner and
  /// the extension declare no Arabic localization, so iOS would lay the
  /// card out left to right even on an Arabic phone. Only the direction:
  /// the locale stays, so the system's timers keep Western digits (P8).
  var direction: LayoutDirection { state.rtl == true ? .rightToLeft : .leftToRight }
}

/// The workout's honest clock (paused time and time away left out),
/// counting up from `clockStart`, standing still while it is paused. A day
/// at most: no workout is longer.
@available(iOS 16.1, *)
func workoutClock(_ card: CardModel) -> Text {
  Text(
    timerInterval: card.state.clockStart...card.state.clockStart.addingTimeInterval(86_400),
    pauseTime: card.state.clockPausedAt,
    countsDown: false,
    showsHours: true)
}

/// The rest counting down, or the workout's clock counting up.
@available(iOS 16.1, *)
struct CardClock: View {
  let card: CardModel

  var body: some View {
    switch card.phase {
    case .resting(let range):
      Text(timerInterval: range, countsDown: true)
    case .restPaused(let left):
      Text(Self.format(left))
    case .restOver, .workout:
      workoutClock(card)
    }
  }

  /// "1:05": a paused rest's time left.
  static func format(_ seconds: TimeInterval) -> String {
    let s = max(0, Int(seconds.rounded(.up)))
    return String(format: "%d:%02d", s / 60, s % 60)
  }
}

/// Under the clock: what it counts. While a rest counts down (or stands
/// paused), the workout's own elapsed time, so the lock screen shows it for
/// the whole session (hevy-reference §2.12: "elapsed time"); the rest is
/// the big number.
@available(iOS 16.1, *)
struct CardClockCaption: View {
  let card: CardModel

  var body: some View {
    // "Workout" in the app's language (Dart's words), English without.
    let workout = card.state.word("workout", "Workout")
    switch card.phase {
    case .resting, .restPaused:
      Text(verbatim: workout + " ") + workoutClock(card)
    case .restOver, .workout:
      Text(verbatim: workout)
    }
  }
}

/// The status line: what the card is showing, in words.
@available(iOS 16.1, *)
struct CardStatusLabel: View {
  let card: CardModel
  let accent: Color

  var body: some View {
    Label(card.status.text, systemImage: card.status.symbol)
      .font(.caption.weight(.semibold))
      .foregroundStyle(accent)
      .lineLimit(1)
  }
}

/// The exercise, and the set under it.
@available(iOS 16.1, *)
struct CardLines: View {
  let card: CardModel
  var detailLines = 2

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(card.state.headline)
        .font(.headline)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
      if let detail = card.detail {
        // Shrinks a little before it is cut off: the weight and its unit
        // come last ("Time for warm-up 2 · 3 × 75 kg").
        Text(detail)
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .lineLimit(detailLines)
          .minimumScaleFactor(0.8)
      }
    }
  }
}

/// The rest's progress while it counts down (drawn by the system too).
@available(iOS 16.1, *)
struct CardProgress: View {
  let card: CardModel
  let accent: Color

  var body: some View {
    if let range = card.restRange {
      ProgressView(timerInterval: range, countsDown: true, label: { EmptyView() }, currentValueLabel: { EmptyView() })
        .tint(accent)
        .accessibilityHidden(true)
    }
  }
}

/// The card's buttons, side by side: Complete set filled with the accent
/// and as wide as it can be, −15, +15 and Skip plain beside it (all as wide
/// as they can be when there is no Complete set). Each is at least
/// `CardButtonLabel.minHeight` tall, the app's 48 dp tap target: the
/// label's own frame is the button, so that is its size. Each acts through
/// `WorkoutCardButtonIntent` without opening the app.
@available(iOS 17.0, *)
struct CardButtons: View {
  let card: CardModel
  let accent: Color
  let onAccent: Color

  var body: some View {
    let anyPrimary = card.buttons.contains { $0.action == .complete }
    HStack(spacing: 6) {
      ForEach(card.buttons) { button in
        let primary = button.action == .complete
        Button(intent: WorkoutCardButtonIntent(action: button.action, rest: button.rest)) {
          CardButtonLabel(
            label: button.label, primary: primary, wide: primary || !anyPrimary, accent: accent, onAccent: onAccent)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(button.spoken)
      }
    }
  }
}

/// One button's face: its words on a capsule, at least 48 pt high.
@available(iOS 16.1, *)
struct CardButtonLabel: View {
  /// The app's tap target (48 dp), the button's least height.
  static let minHeight: CGFloat = 48

  let label: String
  let primary: Bool
  /// Takes the width left over (Complete set, or every button without one).
  let wide: Bool
  let accent: Color
  let onAccent: Color

  var body: some View {
    Text(label)
      .font(.subheadline.weight(.semibold))
      .lineLimit(1)
      .minimumScaleFactor(0.8)
      .foregroundStyle(primary ? onAccent : Color.primary)
      .padding(.horizontal, 10)
      .frame(minWidth: 56, maxWidth: wide ? .infinity : nil, minHeight: Self.minHeight)
      .background(Capsule().fill(primary ? accent : Color.secondary.opacity(0.3)))
      .contentShape(Capsule())
  }
}

/// The lock-screen card: the status, the exercise and the set, the clock
/// (with the workout's elapsed time under a rest), the rest's progress, and
/// the buttons.
///
/// The lock screen gives a Live Activity at most 160 pt and cuts off the
/// rest, so text grows with Dynamic Type up to `largestText` (xLarge with
/// buttons, xxLarge without; RunnerTests measures both against 160 pt at
/// the narrowest lock screen, 343 pt). With buttons the card is tighter:
/// one detail line, a smaller clock, less padding, and above the default
/// text size no progress bar (the countdown says the same).
@available(iOS 16.1, *)
struct WorkoutCardContent: View {
  let card: CardModel
  let scheme: ColorScheme
  @Environment(\.dynamicTypeSize) private var typeSize

  /// The lock screen's most for a Live Activity.
  static let heightLimit: CGFloat = 160

  /// The largest text the card grows to.
  static func largestText(buttons: Bool) -> DynamicTypeSize { buttons ? .xLarge : .xxLarge }

  var body: some View {
    let accent = CardColors.accent(scheme, card.state)
    let buttons = card.showsButtons
    VStack(alignment: .leading, spacing: 6) {
      VStack(alignment: .leading, spacing: buttons ? 4 : 8) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          CardStatusLabel(card: card, accent: accent)
          Spacer(minLength: 8)
          if let group = card.state.group {
            Text(group)
              .font(.caption.weight(.semibold))
              .lineLimit(1)
              .padding(.horizontal, 8)
              .padding(.vertical, 1)
              .overlay(Capsule().strokeBorder(Color.secondary, lineWidth: 1))
          }
        }
        HStack(alignment: .center, spacing: 12) {
          CardLines(card: card, detailLines: buttons ? 1 : 2)
            .frame(maxWidth: .infinity, alignment: .leading)
          VStack(alignment: .trailing, spacing: 0) {
            CardClock(card: card)
              .font(.system(buttons ? .title2 : .title, design: .rounded).weight(.bold))
              .monospacedDigit()
              .multilineTextAlignment(.trailing)
              .lineLimit(1)
              .minimumScaleFactor(0.6)
            CardClockCaption(card: card)
              .font(.caption2)
              .monospacedDigit()
              .foregroundStyle(.secondary)
              .multilineTextAlignment(.trailing)
              .lineLimit(1)
              .minimumScaleFactor(0.8)
          }
          // A timer text takes all the width it is given, so this is the
          // clock's width: wide enough for "1:02:03" and "Workout
          // 1:02:03", and it leaves the set's line room for its weight.
          .frame(maxWidth: 112, alignment: .trailing)
        }
        if !buttons || typeSize <= .large {
          CardProgress(card: card, accent: accent)
        }
      }
      .accessibilityElement(children: .combine)
      if #available(iOS 17.0, *), buttons {
        CardButtons(card: card, accent: accent, onAccent: CardColors.onAccent(scheme, card.state))
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, buttons ? 10 : 16)
    .dynamicTypeSize(...Self.largestText(buttons: buttons))
    .environment(\.layoutDirection, card.direction)
  }
}

/// The expanded Dynamic Island's bottom: the exercise and its set, the
/// rest's progress (not with buttons: the island's countdown says the
/// same, and the island has 160 pt in all), and the buttons. The island is
/// dark in either appearance. Its text stops growing at xLarge, as the lock
/// screen's does with buttons.
@available(iOS 16.1, *)
struct CardIslandBottom: View {
  let card: CardModel

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      VStack(alignment: .leading, spacing: 4) {
        CardLines(card: card, detailLines: 1)
        if !card.showsButtons {
          CardProgress(card: card, accent: CardColors.accent(.dark, card.state))
        }
      }
      .accessibilityElement(children: .combine)
      if #available(iOS 17.0, *), card.showsButtons {
        CardButtons(
          card: card, accent: CardColors.accent(.dark, card.state), onAccent: CardColors.onAccent(.dark, card.state))
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .dynamicTypeSize(...DynamicTypeSize.xLarge)
    .environment(\.layoutDirection, card.direction)
  }
}
