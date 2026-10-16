import ActivityKit
import Flutter
import UIKit

/// `MethodChannelLiveActivityGateway` in Dart (lib/services/live_activity_service.dart):
/// the workout's Live Activity (`WorkoutActivityAttributes`, drawn by the
/// RestTimerLive extension), on channel `workout_tracker/live_activity`.
///
/// Dart decides what the card shows and when; this only talks to ActivityKit:
/// - `supported`: whether the phone has Live Activities (iOS 16.1+).
/// - `enabled`: whether they are allowed (Settings › the app › Live
///   Activities).
/// - `openSettings`: opens the app's page in Settings, where that switch is.
/// - `start` {session, workout, state}: requests the card, only while the app
///   is in front (ActivityKit refuses one from the background) and allowed;
///   the workout's card already up is updated instead, so there is one card
///   per workout. Returns its id, or nil.
/// - `update` {id, state}: false once the card is gone (the lifter swiped it
///   away, or iOS ended it), so Dart doesn't start it again by itself.
/// - `end` {id}: takes the card down at once.
/// - `running`: the cards up now, `[{id, session}]`, for the cold start's
///   clean-up.
/// - `takeLink`: the workout a tap on a card opened the app on, once; from
///   then on each tap is sent as `openLink` (the session id).
/// - The card's buttons (iOS 17+, `WorkoutCardButtons.swift`): `listenTaps`
///   {on} says whether Dart takes them now; while it does, each tap is sent
///   as `tap` (`WorkoutCardTap.map`) and Dart answers whether it took it,
///   within `tapAnswerWithin`. A tap Dart didn't take is kept in the App
///   Group, which `pendingTaps` reads (`[{i, a, p, t}]`, oldest first) and
///   `removeTaps` {ids} clears, and the lock screen follows it by itself.
///
/// The card goes stale at the end of the rest it counts down
/// (`ContentState.staleDate`, iOS 16.2+), so it says "Rest over" while the
/// app is suspended.
///
/// Used on the main thread only (the app delegate makes it, the scene hands
/// it links, Flutter calls it there).
@MainActor
final class LiveActivityChannel {
  private let channel: FlutterMethodChannel
  /// A tap that opened the app before Dart asked (`takeLink`).
  private var pendingLink: String?
  private var ready = false
  /// Dart takes the buttons' taps (`listenTaps`): its engine is up and the
  /// workout's state is there to act on them.
  private var listening = false

  /// How long a button waits for Dart's answer before the tap is kept and
  /// followed here (Dart answers within its `tapAnswerWithin`, 3 s).
  static let tapAnswerWithin: TimeInterval = 4

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "workout_tracker/live_activity", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.handle(call, result: result)
    }
    if #available(iOS 17.0, *) {
      WorkoutCardTaps.deliver = { [weak self] tap in await self?.deliver(tap) ?? false }
    }
  }

  /// Hands a button's tap to Dart, if it listens; true when Dart took it in
  /// time.
  private func deliver(_ tap: WorkoutCardTap) async -> Bool {
    guard listening else { return false }
    return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
      let answer = OneAnswer(continuation)
      channel.invokeMethod("tap", arguments: tap.map) { result in
        answer.give((result as? Bool) ?? false)
      }
      Task { @MainActor in
        try? await Task.sleep(nanoseconds: UInt64(Self.tapAnswerWithin * 1_000_000_000))
        answer.give(false)
      }
    }
  }

  /// The card's link scheme: Runner's URL scheme, `$(APP_BUNDLE_ID)`
  /// (Info.plist's `WTLinkScheme`).
  static var linkScheme: String? {
    Bundle.main.object(forInfoDictionaryKey: "WTLinkScheme") as? String
  }

  /// The link a card opens: its workout.
  static func link(session: String) -> String {
    var parts = URLComponents()
    parts.scheme = linkScheme ?? Bundle.main.bundleIdentifier
    parts.host = "workout"
    parts.queryItems = [URLQueryItem(name: "session", value: session)]
    return parts.string ?? ""
  }

  /// A URL a scene was opened with. True when it is a card's (the workout
  /// is opened); anything else is left to whoever handles it.
  @discardableResult
  func receive(_ url: URL) -> Bool {
    guard let scheme = url.scheme, let ours = Self.linkScheme,
          scheme.caseInsensitiveCompare(ours) == .orderedSame, url.host == "workout"
    else { return false }
    let session = URLComponents(url: url, resolvingAgainstBaseURL: false)?
      .queryItems?.first(where: { $0.name == "session" })?.value
    guard let session = session, !session.isEmpty else { return true }
    if ready {
      channel.invokeMethod("openLink", arguments: session)
    } else {
      pendingLink = session
    }
    return true
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "takeLink":
      ready = true
      result(pendingLink)
      pendingLink = nil
      return
    case "supported":
      if #available(iOS 16.1, *) { result(true) } else { result(false) }
      return
    case "openSettings":
      // The app's own page, where its Live Activities switch is.
      guard let url = URL(string: UIApplication.openSettingsURLString) else {
        result(false)
        return
      }
      UIApplication.shared.open(url) { opened in result(opened) }
      return
    case "listenTaps":
      listening = ((call.arguments as? [String: Any])?["on"] as? Bool) ?? false
      result(nil)
      return
    case "pendingTaps":
      result(WorkoutCardTapQueue.pending())
      return
    case "removeTaps":
      let ids = ((call.arguments as? [String: Any])?["ids"] as? [String]) ?? []
      WorkoutCardTapQueue.remove(ids: Set(ids))
      result(nil)
      return
    default:
      break
    }
    guard #available(iOS 16.1, *) else {
      // No Live Activities before iOS 16.1: nothing is ever shown.
      switch call.method {
      case "enabled", "update": result(false)
      case "running": result([[String: String]]())
      case "start", "end": result(nil)
      default: result(FlutterMethodNotImplemented)
      }
      return
    }
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "enabled":
      result(ActivityAuthorizationInfo().areActivitiesEnabled)
    case "running":
      result(WorkoutActivities.running())
    case "start":
      guard let session = args["session"] as? String,
            let workout = args["workout"] as? String,
            let state = WorkoutActivityAttributes.ContentState(map: args["state"])
      else {
        result(FlutterError(code: "bad_args", message: "start needs session, workout and state", details: nil))
        return
      }
      let attributes = WorkoutActivityAttributes(
        sessionId: session, workout: workout, link: Self.link(session: session))
      result(WorkoutActivities.start(attributes: attributes, state: state))
    case "update":
      guard let id = args["id"] as? String,
            let state = WorkoutActivityAttributes.ContentState(map: args["state"])
      else {
        result(FlutterError(code: "bad_args", message: "update needs id and state", details: nil))
        return
      }
      Task { @MainActor in
        result(await WorkoutActivities.update(id: id, state: state))
      }
    case "end":
      guard let id = args["id"] as? String else {
        result(nil)
        return
      }
      Task { @MainActor in
        await WorkoutActivities.end(id: id)
        result(nil)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

/// Resumes a continuation once: with Dart's answer, or with false when it
/// doesn't come in time.
@MainActor
private final class OneAnswer {
  private var continuation: CheckedContinuation<Bool, Never>?

  init(_ continuation: CheckedContinuation<Bool, Never>) {
    self.continuation = continuation
  }

  func give(_ taken: Bool) {
    continuation?.resume(returning: taken)
    continuation = nil
  }
}

/// The workout cards through ActivityKit.
@available(iOS 16.1, *)
enum WorkoutActivities {
  typealias Card = Activity<WorkoutActivityAttributes>

  /// Up on the phone: not ended or swiped away.
  static func isLive(_ card: Card) -> Bool {
    card.activityState != .ended && card.activityState != .dismissed
  }

  static func running() -> [[String: String]] {
    Card.activities.filter(isLive).map { ["id": $0.id, "session": $0.attributes.sessionId] }
  }

  /// Requests the card for `attributes`' workout; nil when it can't be
  /// (Live Activities off, the app not in front, the system refused). The
  /// workout's card already up is updated and returned instead.
  static func start(
    attributes: WorkoutActivityAttributes, state: WorkoutActivityAttributes.ContentState
  ) -> String? {
    if let up = Card.activities.first(where: { isLive($0) && $0.attributes.sessionId == attributes.sessionId }) {
      Task { await apply(state, to: up) }
      return up.id
    }
    guard ActivityAuthorizationInfo().areActivitiesEnabled,
          UIApplication.shared.applicationState != .background
    else { return nil }
    do {
      if #available(iOS 16.2, *) {
        return try Card.request(
          attributes: attributes,
          content: ActivityContent(state: state, staleDate: state.staleDate),
          pushType: nil
        ).id
      } else {
        return try Card.request(attributes: attributes, contentState: state, pushType: nil).id
      }
    } catch {
      NSLog("Workout Live Activity not started: \(error)")
      return nil
    }
  }

  /// False when the card is gone.
  static func update(id: String, state: WorkoutActivityAttributes.ContentState) async -> Bool {
    guard let card = Card.activities.first(where: { $0.id == id }), isLive(card) else { return false }
    await apply(state, to: card)
    return true
  }

  private static func apply(_ state: WorkoutActivityAttributes.ContentState, to card: Card) async {
    if #available(iOS 16.2, *) {
      await card.update(ActivityContent(state: state, staleDate: state.staleDate))
    } else {
      await card.update(using: state)
    }
  }

  /// Takes the card down at once (the workout finished, was discarded or
  /// isn't the one in the app any more).
  static func end(id: String) async {
    guard let card = Card.activities.first(where: { $0.id == id }) else { return }
    if #available(iOS 16.2, *) {
      await card.end(nil, dismissalPolicy: .immediate)
    } else {
      await card.end(using: nil, dismissalPolicy: .immediate)
    }
  }
}

@available(iOS 16.1, *)
extension WorkoutActivityAttributes.ContentState {
  /// From Dart's `WorkoutCard.toMap()['state']`: times in milliseconds since
  /// the epoch, the paused rest's time left in seconds. Nil when it isn't
  /// one.
  init?(map: Any?) {
    guard let map = map as? [String: Any],
          let headline = map["headline"] as? String,
          let clockStart = Self.date(map["clockStart"])
    else { return nil }
    self.init(
      headline: headline,
      detail: map["detail"] as? String,
      group: map["group"] as? String,
      restOver: map["restOver"] as? String,
      restStart: Self.date(map["restStart"]),
      restEnd: Self.date(map["restEnd"]),
      restPausedLeft: (map["restPausedLeft"] as? NSNumber)?.doubleValue,
      clockStart: clockStart,
      clockPausedAt: Self.date(map["clockPausedAt"]),
      done: (map["done"] as? Bool) ?? false,
      target: map["target"] as? String,
      skipTarget: map["skipTarget"] as? String,
      canComplete: (map["canComplete"] as? Bool) ?? false,
      savedHeadline: map["savedHeadline"] as? String,
      savedDetail: map["savedDetail"] as? String,
      accentDark: (map["accentDark"] as? NSNumber)?.intValue,
      onAccentDark: (map["onAccentDark"] as? NSNumber)?.intValue,
      accentLight: (map["accentLight"] as? NSNumber)?.intValue,
      onAccentLight: (map["onAccentLight"] as? NSNumber)?.intValue,
      words: map["words"] as? [String: String],
      rtl: map["rtl"] as? Bool,
      afterSeconds: (map["afterSeconds"] as? NSNumber)?.doubleValue,
      afterAlert: map["afterAlert"] as? [String: String])
  }

  private static func date(_ value: Any?) -> Date? {
    guard let ms = (value as? NSNumber)?.doubleValue else { return nil }
    return Date(timeIntervalSince1970: ms / 1000)
  }
}
