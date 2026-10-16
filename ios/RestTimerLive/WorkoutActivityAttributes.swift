import ActivityKit
import Foundation

/// The lock-screen card of a workout in progress: the iOS Live Activity and
/// its Dynamic Island (roadmap P8; hevy-reference §2.12 "Lock screen"). One
/// card per workout, started by the app while it is in front and updated as
/// the workout goes on (Dart's `LiveActivityService`, through
/// `LiveActivityChannel` in Runner). The countdown and the workout's clock
/// tick by themselves (`Text(timerInterval:)`), so the app, suspended in the
/// background, never has to update it every second.
///
/// Built into both Runner (which starts and updates the card) and
/// RestTimerLive (which draws it), so both read the same shape.
@available(iOS 16.1, *)
struct WorkoutActivityAttributes: ActivityAttributes {
  /// What changes as the workout goes on, sent whole on every update. The
  /// words come from Dart (`WorkoutCard`), so the card says what the app
  /// and Android's notification say, in the app's language (`words`).
  struct ContentState: Codable, Hashable {
    /// The set that is next: its exercise ("Bench Press"), or "All sets
    /// done", or the workout's name with no exercise in it yet.
    var headline: String
    /// "Set 3 of 4 · 8 × 60 kg": the set and its reps and weight in the
    /// lifter's unit. Nil when there is nothing to say.
    var detail: String?
    /// "Superset A1" / "Circuit B3": the exercise's place in its superset.
    var group: String?
    /// What the card says once the rest is over (stale): "Time for set 3 ·
    /// 8 × 60 kg".
    var restOver: String?
    /// The rest under way, counting down from `restStart` to `restEnd`. The
    /// card goes stale at `restEnd` (`staleDate`), and shows "Rest over".
    var restStart: Date?
    var restEnd: Date?
    /// The rest stopped with the workout (Pause): the seconds left, shown
    /// standing still.
    var restPausedLeft: Double?
    /// The workout's own clock (paused time and time away left out) reads
    /// zero at `clockStart` and counts up from there.
    var clockStart: Date
    /// The workout is paused: its clock stands where it was at this time.
    var clockPausedAt: Date?
    /// Every planned set is logged: the workout is there to be finished.
    var done: Bool
    /// The rest the buttons act on (iOS 17+, `WorkoutCardButtons.swift`), as
    /// Dart's `RestActionTarget` encodes it; nil shows none.
    var target: String?
    /// What they act on once the card has followed a Skip by itself (the app
    /// wasn't there): the generation Dart's Skip moves to.
    var skipTarget: String?
    /// The set that is next can be logged as it shows: Complete set.
    var canComplete: Bool
    /// What the card says once it has followed a Complete set by itself:
    /// "Set saved", "It's logged when you open …".
    var savedHeadline: String?
    var savedDetail: String?
    /// The theme's accent (0xAARRGGBB, Dart's `WorkoutCardColors`): for a
    /// dark lock screen and the island, and for a light one, each with the
    /// text on it. Nil (a card from an older build) draws the plate yellow.
    var accentDark: Int?
    var onAccentDark: Int?
    var accentLight: Int?
    var onAccentLight: Int?
    /// The card's own words in the app's language (Dart's
    /// `WorkoutCardWords`): the status line, the clock's caption and the
    /// buttons with what VoiceOver says for them, by key. Nil (a card from an
    /// older build), or a key missing, reads the English (`word(_:_:)`).
    var words: [String: String]?
    /// The app is in Arabic: the card is laid out right to left. Only the
    /// direction, never the locale: an Arabic locale would draw the system's
    /// timers in Arabic-Indic digits, and numbers stay Western (P8).
    var rtl: Bool?
    /// What a Complete set the card follows by itself starts (Dart's
    /// `RestAfter`, worked out by the app): the next rest's seconds, timed
    /// from the tap. Nil for none: the card only says the set is kept.
    var afterSeconds: Double?
    /// That rest's rest-over alert, posted here since the app isn't there
    /// to: `title`, `body` and `sound` (a bundled file, `default` for the
    /// phone's, empty for none). Nil with Settings' alert switch off.
    var afterAlert: [String: String]?

    /// The word Dart sent under `key`, or `english` without it.
    func word(_ key: String, _ english: String) -> String { words?[key] ?? english }

    /// Counting down: a rest under way that isn't paused.
    var isResting: Bool { restEnd != nil && restPausedLeft == nil }

    /// When the card goes stale by itself: the end of the rest it counts
    /// down, so it says "Rest over" with the app asleep. Nil otherwise.
    var staleDate: Date? { isResting ? restEnd : nil }
  }

  /// The workout this card is for (`workout_sessions.id`).
  var sessionId: String

  /// The workout's name ("Push Day", "Freeform workout").
  var workout: String

  /// What a tap on the card opens: `<APP_BUNDLE_ID>://workout?session=<id>`
  /// (Runner's URL scheme), the running workout.
  var link: String
}
