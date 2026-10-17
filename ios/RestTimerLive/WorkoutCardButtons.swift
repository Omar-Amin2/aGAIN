import ActivityKit
import AppIntents
import Foundation
import UserNotifications

// The workout card's buttons (iOS 17+; roadmap P8 part 4, hevy-reference
// §2.12 "Lock screen" and S26): Complete set, −15, +15 and Skip, as Hevy's
// lock screen has them (Android's countdown and iOS's rest-over alert have
// all but −15). Each is a `Button(intent:)` with `WorkoutCardButtonIntent`,
// a `LiveActivityIntent`, which iOS runs in the app's process (starting it
// in the background when it isn't running). So this file is built into both
// targets: RestTimerLive draws the buttons, Runner runs them.
//
// A tap goes to Dart (`LiveWorkout`, through `LiveActivityChannel`) when the
// app's Flutter engine is up and listening, and Dart's answer says it took
// it: Dart then moves the rest, logs the set, posts the rest-over alert and
// updates the card itself, as for the notifications' buttons. ±15 and Skip
// move the card's countdown at once, before Dart answers, the same way
// Dart will (`WorkoutCardTaps.handle`). Otherwise the
// tap is kept in the App Group (`WorkoutCardTapQueue`, with an id and its
// time) for Dart to take when it next runs, and the lock screen follows it
// by itself (`WorkoutCardFallback`): ±15 moves the card's countdown and the
// pending rest-over alert, Skip puts the card between rests and takes the
// alert down, Complete set says the set is kept, takes the alert down and
// counts down the next rest the app worked out, with that rest's alert.
// Dart's state wins once it runs again: it replays the kept taps through the
// same checks, worked out from when they were tapped as here, and updates
// the card from the workout.
//
// The rules (which buttons, what a tap does to the card) are pure functions
// of the card's state and a time, so RunnerTests holds them to Dart's.

/// The buttons, by the ids Dart's `RestActionKind` gives them.
enum WorkoutCardAction: String {
  case complete
  case plus15
  case skip
  case minus15
}

/// At most this long a rest has left after +15 (Dart's `RestLimits.max`).
enum WorkoutCardLimits {
  static let restMost: TimeInterval = 900
}

/// What the card shows at the moment it is drawn.
enum CardPhase: Equatable {
  /// A rest counting down.
  case resting(ClosedRange<Date>)
  /// The workout was paused mid-rest: the time left, standing still.
  case restPaused(TimeInterval)
  /// The rest ran out (the card went stale, or its end has passed).
  case restOver
  /// Between rests: the workout's clock.
  case workout
}

/// One of the card's buttons: what it does, on which rest, and its words
/// (as Dart's `RestActionKind` labels them; Skip reads Done once the rest
/// is over, as on Android's countdown). In the app's language when Dart
/// sent the card's `words` (`WorkoutCardWords`), these English ones without.
struct CardButton: Identifiable, Equatable {
  let action: WorkoutCardAction
  let rest: String
  let label: String
  /// What VoiceOver says.
  let spoken: String

  var id: String { action.rawValue }

  static func complete(_ rest: String, words: [String: String]? = nil) -> CardButton {
    CardButton(action: .complete, rest: rest, label: "Complete set", spoken: "Complete set")
      .worded(words, label: "complete", spoken: "complete")
  }

  static func minus15(_ rest: String, words: [String: String]? = nil) -> CardButton {
    CardButton(action: .minus15, rest: rest, label: "−15", spoken: "Take 15 seconds off the rest")
      .worded(words, spoken: "minus15Spoken")
  }

  static func plus15(_ rest: String, words: [String: String]? = nil) -> CardButton {
    CardButton(action: .plus15, rest: rest, label: "+15", spoken: "Add 15 seconds to the rest")
      .worded(words, spoken: "plus15Spoken")
  }

  static func skip(_ rest: String, over: Bool, words: [String: String]? = nil) -> CardButton {
    over
      ? CardButton(action: .skip, rest: rest, label: "Done", spoken: "End the rest")
        .worded(words, label: "done", spoken: "doneSpoken")
      : CardButton(action: .skip, rest: rest, label: "Skip", spoken: "Skip the rest")
        .worded(words, label: "skip", spoken: "skipSpoken")
  }

  /// This button with the words Dart sent under `labelKey` (none for ±15,
  /// whose numbers read the same) and `spokenKey`, where it sent them.
  private func worded(_ words: [String: String]?, label labelKey: String? = nil, spoken spokenKey: String)
    -> CardButton
  {
    CardButton(
      action: action, rest: rest, label: labelKey.flatMap { words?[$0] } ?? label,
      spoken: words?[spokenKey] ?? spoken)
  }
}

@available(iOS 16.1, *)
extension WorkoutActivityAttributes.ContentState {
  /// What the card shows when drawn at `now`; `stale` is ActivityKit's word
  /// that the rest's end (the stale date) has come.
  func phase(at now: Date, stale: Bool) -> CardPhase {
    if let left = restPausedLeft { return .restPaused(left) }
    guard let end = restEnd else { return .workout }
    if stale || now >= end { return .restOver }
    return .resting(min(restStart ?? now, end)...end)
  }

  /// The buttons (iOS 17+), as Dart's `WorkoutCard.buttonsAt` lists them:
  /// Complete set while the set that is next can be logged; −15 and +15
  /// while the rest counts down; Skip while there is a rest, which reads
  /// Done once it is over. None without a rest to act on, or while
  /// anything is paused.
  func buttons(at now: Date, stale: Bool) -> [CardButton] {
    guard let rest = target, restPausedLeft == nil, clockPausedAt == nil else { return [] }
    var list: [CardButton] = []
    if canComplete { list.append(.complete(rest, words: words)) }
    switch phase(at: now, stale: stale) {
    case .resting:
      list += [.minus15(rest, words: words), .plus15(rest, words: words), .skip(rest, over: false, words: words)]
    case .restOver:
      list.append(.skip(rest, over: true, words: words))
    case .restPaused, .workout:
      break
    }
    return list
  }

  /// The card once it has followed `tap` by itself (the app wasn't there to
  /// take it), worked out at the tap's time as Dart works out a kept tap
  /// (`RestTimerController.adjustFromCard`, `RestStore.followPlus15`); nil
  /// when it doesn't apply. Compare-and-set: only while the card still
  /// shows the rest the tap was on (its workout and generation, and for ±15
  /// its end), so a tap Dart took late, after all, changes nothing twice.
  /// - ±15: the end moves by 15 s, with at most `restMost` left from the
  ///   tap; −15 down to zero (or past it) is a Skip, as the app's −15 is.
  /// - Skip: between rests, the buttons on `skipTarget` (the generation
  ///   Dart's Skip moves to), so a Complete set tapped next isn't stale.
  /// - Complete set: "Set saved", with no buttons, and the next rest the app
  ///   worked out (`afterSeconds`) counting down from the tap.
  func following(_ tap: WorkoutCardTap) -> Self? {
    guard let rest = WorkoutCardRest(tap.rest), let shown = WorkoutCardRest(target), shown.sameRest(as: rest)
    else { return nil }
    let now = tap.at
    switch tap.action {
    case .plus15, .minus15:
      guard isResting, let end = restEnd, end > now, shown.endsAt == rest.endsAt else { return nil }
      let left = end.timeIntervalSince(now) + (tap.action == .plus15 ? 15 : -15)
      if left <= 0 { return skipped() }
      let later = now.addingTimeInterval(min(left, WorkoutCardLimits.restMost))
      var state = self
      state.restEnd = later
      state.target = shown.ending(at: later) ?? target
      return state
    case .skip:
      guard restEnd != nil else { return nil }
      return skipped()
    case .complete:
      guard canComplete, let saved = savedHeadline else { return nil }
      var state = self
      state.headline = saved
      state.detail = savedDetail
      state.restOver = nil
      state.group = nil
      state.restStart = nil
      state.restEnd = nil
      state.restPausedLeft = nil
      state.target = nil
      state.skipTarget = nil
      state.canComplete = false
      // Timed and alerted with the app away (`WorkoutCardFallback.followAlert`).
      if let after = afterSeconds, after > 0 {
        state.restStart = now
        state.restEnd = now.addingTimeInterval(after)
      }
      return state
    }
  }

  /// Between rests, its buttons on the generation a Skip moves to.
  private func skipped() -> Self {
    var state = self
    state.restStart = nil
    state.restEnd = nil
    state.restPausedLeft = nil
    state.target = skipTarget
    state.skipTarget = nil
    return state
  }
}

/// One tap on a button: which, on which rest, when, and an id of its own
/// (Dart takes each tap once: it can reach Dart live and be kept as well,
/// when Dart's answer came late).
struct WorkoutCardTap {
  let id: String
  let action: WorkoutCardAction
  /// The rest it acts on, as Dart encoded it (`RestActionTarget`).
  let rest: String
  let at: Date

  init?(action: String, rest: String, id: String = UUID().uuidString, at: Date = Date()) {
    guard let action = WorkoutCardAction(rawValue: action), !rest.isEmpty, !id.isEmpty else { return nil }
    self.id = id
    self.action = action
    self.rest = rest
    self.at = at
  }

  init?(map: [String: Any]) {
    guard let id = map["i"] as? String, let action = map["a"] as? String, let rest = map["p"] as? String,
          let ms = (map["t"] as? NSNumber)?.doubleValue
    else { return nil }
    self.init(action: action, rest: rest, id: id, at: Date(timeIntervalSince1970: ms / 1000))
  }

  /// Dart's `RestAction.toJson()`, with the id as `i`.
  var map: [String: Any] {
    ["i": id, "a": action.rawValue, "p": rest, "t": Int64((at.timeIntervalSince1970 * 1000).rounded())]
  }
}

/// A rest as the buttons' and the alert's payload carry it (Dart's
/// `RestActionTarget`: `{v, s, g, e?, n?}`): the workout, the rest's
/// generation, and its end while it counts down.
struct WorkoutCardRest {
  let fields: [String: Any]
  let session: String
  let generation: Int
  let endsAt: Date?

  init?(_ payload: String?) {
    guard let data = payload?.data(using: .utf8),
          let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          (fields["v"] as? NSNumber)?.intValue == 1,
          let session = fields["s"] as? String,
          let generation = (fields["g"] as? NSNumber)?.intValue
    else { return nil }
    self.fields = fields
    self.session = session
    self.generation = generation
    endsAt = (fields["e"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
  }

  /// The same rest: a tap on it still acts on what is shown.
  func sameRest(as other: WorkoutCardRest) -> Bool {
    session == other.session && generation == other.generation
  }

  /// The payload once the rest ends at `end` instead.
  func ending(at end: Date) -> String? {
    var moved = fields
    moved["e"] = Int64((end.timeIntervalSince1970 * 1000).rounded())
    guard let data = try? JSONSerialization.data(withJSONObject: moved, options: [.sortedKeys]) else { return nil }
    return String(data: data, encoding: .utf8)
  }
}

/// The taps kept for Dart in the App Group's defaults (`WTAppGroup`, from
/// AppIdentity.xcconfig), oldest first, at most `most` (Dart's
/// `RestStore.maxQueuedActions`). Used on the main thread only. Each call
/// takes the defaults it works on (the App Group's by default), so tests
/// use their own.
enum WorkoutCardTapQueue {
  static let key = "workoutCardTaps"
  static let most = 20

  static var shared: UserDefaults? {
    guard let group = Bundle.main.object(forInfoDictionaryKey: "WTAppGroup") as? String else { return nil }
    return UserDefaults(suiteName: group)
  }

  static func pending(in defaults: UserDefaults? = shared) -> [[String: Any]] {
    (defaults?.array(forKey: key) as? [[String: Any]]) ?? []
  }

  static func append(_ tap: WorkoutCardTap, in defaults: UserDefaults? = shared) {
    var taps = pending(in: defaults)
    taps.append(tap.map)
    if taps.count > most { taps.removeFirst(taps.count - most) }
    defaults?.set(taps, forKey: key)
  }

  static func remove(ids: Set<String>, in defaults: UserDefaults? = shared) {
    let taps = pending(in: defaults).filter { !ids.contains(($0["i"] as? String) ?? "") }
    if taps.isEmpty {
      defaults?.removeObject(forKey: key)
    } else {
      defaults?.set(taps, forKey: key)
    }
  }
}

/// A button on the card. Never opens the app (`openAppWhenRun` stays
/// false): the lifter stays on the lock screen.
@available(iOS 17.0, *)
struct WorkoutCardButtonIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Workout card button"
  static let isDiscoverable = false

  /// `WorkoutCardAction`'s raw value.
  @Parameter(title: "Button")
  var action: String

  /// The rest it acts on (`RestActionTarget`, as the card's state has it).
  @Parameter(title: "Rest")
  var rest: String

  init() {}

  init(action: WorkoutCardAction, rest: String) {
    self.action = action.rawValue
    self.rest = rest
  }

  func perform() async throws -> some IntentResult {
    if let tap = WorkoutCardTap(action: action, rest: rest) {
      await WorkoutCardTaps.handle(tap)
    }
    return .result()
  }
}

/// Where a tap goes: to Dart, or kept and followed here.
@available(iOS 17.0, *)
enum WorkoutCardTaps {
  /// Runner's `LiveActivityChannel` hands a tap to Dart with this: true when
  /// Dart took it. Set once, on the main thread, as the app starts; nil in
  /// RestTimerLive and before the app is up.
  static var deliver: ((WorkoutCardTap) async -> Bool)?

  /// ±15 and Skip move the card at once, before Dart answers (owner,
  /// 13 Oct: the countdown took a moment to follow, up to
  /// `LiveActivityChannel.tapAnswerWithin` when the app was asleep). Dart
  /// works the tap out the same way, from when it was tapped
  /// (`RestTimerController.adjustFromCard`), so its update lands on the
  /// same end. When Dart doesn't take it, the tap is kept and its alert
  /// follows here, as before. Complete set waits for Dart: "Set saved"
  /// shows once the set is.
  static func handle(_ tap: WorkoutCardTap) async {
    var shown: WorkoutCardFallback.Shown?
    if tap.action != .complete { shown = await WorkoutCardFallback.showAtOnce(tap) }
    if let deliver = deliver, await deliver(tap) { return }
    await MainActor.run { WorkoutCardTapQueue.append(tap) }
    if let shown = shown {
      await WorkoutCardFallback.followAlert(of: shown)
    } else {
      await WorkoutCardFallback.follow(tap)
    }
  }
}

/// What a tap the card followed by itself does to the rest-over alert.
enum WorkoutCardAlertChange: Equatable {
  /// It goes off at this end instead (±15).
  case move(Date)
  /// It goes, pending or delivered (Skip, Complete set, −15 to zero).
  case takeDown
  case none
}

/// The lock screen following a tap Dart didn't take, by itself, until Dart
/// runs again and puts the card and the alert where the workout is
/// (`ContentState.following`).
@available(iOS 17.0, *)
enum WorkoutCardFallback {
  /// The rest-over alert's notification (Dart's `RestAlertService.endId`),
  /// and where flutter_local_notifications keeps its payload.
  static let alertId = "1114"
  static let payloadKey = "payload"

  /// A tap the card followed: which, the rest it was on, and the card
  /// before and after it.
  struct Shown {
    let action: WorkoutCardAction
    let rest: WorkoutCardRest
    let before: WorkoutActivityAttributes.ContentState
    let after: WorkoutActivityAttributes.ContentState
  }

  static func follow(_ tap: WorkoutCardTap) async {
    guard let shown = await showAtOnce(tap) else { return }
    await followAlert(of: shown)
  }

  /// Moves the card as `tap` does, at once; nil when it doesn't apply (no
  /// card for its workout, or the card moved on: Dart had the tap after
  /// all, or a newer rest).
  static func showAtOnce(_ tap: WorkoutCardTap) async -> Shown? {
    guard let rest = WorkoutCardRest(tap.rest),
          let card = Activity<WorkoutActivityAttributes>.activities.first(where: {
            $0.activityState != .ended && $0.activityState != .dismissed && $0.attributes.sessionId == rest.session
          })
    else { return nil }
    let before = card.content.state
    guard let after = before.following(tap) else { return nil }
    await card.update(ActivityContent(state: after, staleDate: after.staleDate))
    return Shown(action: tap.action, rest: rest, before: before, after: after)
  }

  /// Runner's `RestToneChannel` follows the alert with this: the tone it
  /// plays at the end of a rest moves or goes with it. Set once, on the
  /// main thread, as the app starts; nil in RestTimerLive.
  @MainActor static var toneFollows: ((WorkoutCardAlertChange) -> Void)?

  /// The rest-over alert follows a tap the card followed and Dart didn't
  /// take, and so does the tone. A Complete set takes the ended rest's alert
  /// down and posts the next rest's, with the words and sound Dart gave
  /// (`afterAlert`): with no Complete set on it, since no rest of the app's
  /// is there to match. That alert keeps its own sound: the tone can't be
  /// armed without Dart.
  static func followAlert(of shown: Shown) async {
    if shown.action == .complete {
      await MainActor.run { toneFollows?(.takeDown) }
      await takeAlertDown(of: shown.rest)
      if shown.after.isResting, let end = shown.after.restEnd, let alert = shown.after.afterAlert {
        await postAlert(alert, at: end)
      }
      return
    }
    let change = alertChange(from: shown.before, to: shown.after)
    await MainActor.run { toneFollows?(change) }
    switch change {
    case .move(let end): await moveAlert(of: shown.rest, to: end)
    case .takeDown: await takeAlertDown(of: shown.rest)
    case .none: break
    }
  }

  /// What the card going from `before` to `after` does to its rest's alert.
  static func alertChange(
    from before: WorkoutActivityAttributes.ContentState, to after: WorkoutActivityAttributes.ContentState
  ) -> WorkoutCardAlertChange {
    guard before.isResting else { return before.restEnd == nil ? .none : .takeDown }
    guard after.isResting, let end = after.restEnd else { return .takeDown }
    return end == before.restEnd ? .none : .move(end)
  }

  /// The alert `content`'s payload for `rest` once it ends at `end`: nil
  /// unless it is that rest's alert, at the end the card showed.
  static func movedAlert(_ content: UNNotificationContent, of rest: WorkoutCardRest, to end: Date)
    -> [AnyHashable: Any]?
  {
    guard let alerted = isAlert(content, of: rest), alerted.endsAt == rest.endsAt,
          let payload = alerted.ending(at: end)
    else { return nil }
    var info = content.userInfo
    info[payloadKey] = payload
    return info
  }

  /// The rest the alert `content` is for, when it is `rest`.
  static func isAlert(_ content: UNNotificationContent, of rest: WorkoutCardRest) -> WorkoutCardRest? {
    guard let alerted = WorkoutCardRest(content.userInfo[payloadKey] as? String), alerted.sameRest(as: rest)
    else { return nil }
    return alerted
  }

  /// The pending rest-over alert of `rest`, at its end as the card showed
  /// it, goes off at `end` instead.
  private static func moveAlert(of rest: WorkoutCardRest, to end: Date) async {
    let center = UNUserNotificationCenter.current()
    guard let request = await center.pendingNotificationRequests().first(where: { $0.identifier == alertId }),
          let info = movedAlert(request.content, of: rest, to: end),
          let content = request.content.mutableCopy() as? UNMutableNotificationContent
    else { return }
    content.userInfo = info
    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, end.timeIntervalSinceNow), repeats: false)
    do {
      try await center.add(UNNotificationRequest(identifier: alertId, content: content, trigger: trigger))
    } catch {
      NSLog("Rest alert not moved: \(error)")
    }
  }

  /// `alert`'s content (Dart's `WorkoutCard.afterAlert`) as a notification:
  /// the sound named, the phone's for `default`, none when empty.
  static func alertContent(_ alert: [String: String]) -> UNMutableNotificationContent {
    let content = UNMutableNotificationContent()
    content.title = alert["title"] ?? "Rest over"
    content.body = alert["body"] ?? ""
    switch alert["sound"] ?? "default" {
    case "": content.sound = nil
    case "default": content.sound = .default
    case let file: content.sound = UNNotificationSound(named: UNNotificationSoundName(file))
    }
    // Through a Focus, as Dart's own alert (Runner.entitlements).
    content.interruptionLevel = .timeSensitive
    return content
  }

  /// The next rest's alert (`alertId`, so Dart's own replaces it once it
  /// runs), at `end`.
  private static func postAlert(_ alert: [String: String], at end: Date) async {
    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, end.timeIntervalSinceNow), repeats: false)
    do {
      try await UNUserNotificationCenter.current().add(
        UNNotificationRequest(identifier: alertId, content: alertContent(alert), trigger: trigger))
    } catch {
      NSLog("Next rest's alert not posted: \(error)")
    }
  }

  /// The rest-over alert of `rest` goes, pending or delivered.
  private static func takeAlertDown(of rest: WorkoutCardRest) async {
    let center = UNUserNotificationCenter.current()
    if let request = await center.pendingNotificationRequests().first(where: { $0.identifier == alertId }),
       isAlert(request.content, of: rest) != nil {
      center.removePendingNotificationRequests(withIdentifiers: [alertId])
    }
    if let delivered = await center.deliveredNotifications().first(where: { $0.request.identifier == alertId }),
       isAlert(delivered.request.content, of: rest) != nil {
      center.removeDeliveredNotifications(withIdentifiers: [alertId])
    }
  }
}
