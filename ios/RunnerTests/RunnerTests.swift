import SwiftUI
import UIKit
import UserNotifications
import XCTest

@testable import Runner

/// The workout card's native half (roadmap P8 part 4), which no Dart test
/// reaches: the rules its buttons follow (which show, what a tap the app
/// wasn't there for does to the card and its alert), the shapes Dart sends
/// and keeps, and the card's layout against the lock screen's 160 pt and the
/// 48 pt tap target. The rules are held to Dart's (`WorkoutCard.buttonsAt`,
/// `RestTimerController.adjustFromCard`, `RestAction.toJson`,
/// `WorkoutCard.stateMap`) by the same cases as `test/services/
/// live_activity_service_test.dart` and `test/state/live_activity_buttons_test.dart`.
///
/// Runs on a simulator with no signing:
/// `xcodebuild test -workspace ios/Runner.xcworkspace -scheme Runner
/// -destination 'platform=iOS Simulator,name=iPhone 17 Pro' CODE_SIGNING_ALLOWED=NO`
/// (after `flutter build ios --simulator --debug --no-codesign`).
final class WorkoutCardTests: XCTestCase {
  typealias State = WorkoutActivityAttributes.ContentState

  /// A time on whole seconds, as Dart's milliseconds read back.
  let t0 = Date(timeIntervalSince1970: 1_791_000_000)

  static func ms(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }

  /// A rest's payload as Dart's `RestActionTarget.encode()` writes it.
  func rest(_ generation: Int, session: String = "w1", endsAt: Date? = nil,
            next: String? = "Bench Press · Set 2 · 8 × 60 kg") -> String {
    var json = #"{"v":1,"s":"\#(session)","g":\#(generation)"#
    if let endsAt = endsAt { json += #","e":\#(Self.ms(endsAt))"# }
    if let next = next { json += #","n":"\#(next)""# }
    return json + "}"
  }

  /// The card of workout w1 on generation 7: resting until `restEnd`
  /// (between rests without), Complete set offered.
  func card(restEnd: Date? = nil, canComplete: Bool = true, pausedLeft: Double? = nil, clockPausedAt: Date? = nil,
            generation: Int = 7, group: String? = nil, detail: String? = "Set 2 of 3 · 8 × 60 kg") -> State {
    State(
      headline: "Bench Press",
      detail: detail,
      group: group,
      restOver: "Time for set 2 · 8 × 60 kg",
      restStart: restEnd.map { $0.addingTimeInterval(-90) },
      restEnd: restEnd,
      restPausedLeft: pausedLeft,
      clockStart: t0.addingTimeInterval(-1_800),
      clockPausedAt: clockPausedAt,
      done: false,
      target: rest(generation, endsAt: restEnd),
      skipTarget: restEnd == nil ? nil : rest(generation + 1),
      canComplete: canComplete,
      savedHeadline: "Set saved",
      savedDetail: "It's logged when you open AGAIN, with your next rest.")
  }

  func tap(_ action: WorkoutCardAction, on state: State, at: Date, id: String = "t1") -> WorkoutCardTap {
    WorkoutCardTap(action: action.rawValue, rest: state.target!, id: id, at: at)!
  }

  // MARK: - The shapes Dart sends and keeps

  func testRestPayloadReadsDartsAndMovesItsEnd() throws {
    let end = t0.addingTimeInterval(90)
    let parsed = try XCTUnwrap(WorkoutCardRest(rest(7, endsAt: end)))
    XCTAssertEqual(parsed.session, "w1")
    XCTAssertEqual(parsed.generation, 7)
    XCTAssertEqual(parsed.endsAt, end)
    XCTAssertNil(WorkoutCardRest(rest(7))?.endsAt, "no end in overtime or between rests")

    let later = t0.addingTimeInterval(105)
    let moved = try XCTUnwrap(WorkoutCardRest(parsed.ending(at: later)))
    XCTAssertEqual(moved.endsAt, later)
    XCTAssertTrue(moved.sameRest(as: parsed))
    XCTAssertEqual(moved.fields["n"] as? String, "Bench Press · Set 2 · 8 × 60 kg", "the set it names stays")

    XCTAssertFalse(parsed.sameRest(as: try XCTUnwrap(WorkoutCardRest(rest(8)))), "another generation")
    XCTAssertFalse(parsed.sameRest(as: try XCTUnwrap(WorkoutCardRest(rest(7, session: "w2")))), "another workout")
    for junk in [nil, "", "x", #"{"v":2,"s":"w1","g":7}"#, #"{"v":1,"s":"w1"}"#, #"{"v":1,"g":7}"#] {
      XCTAssertNil(WorkoutCardRest(junk), junk ?? "nil")
    }
  }

  func testTapIsDartsRestActionJSONWithItsID() throws {
    let at = t0.addingTimeInterval(0.25)
    let tap = try XCTUnwrap(WorkoutCardTap(action: "minus15", rest: rest(7), id: "abc", at: at))
    let map = tap.map
    XCTAssertEqual(Set(map.keys), ["i", "a", "p", "t"])
    XCTAssertEqual(map["i"] as? String, "abc")
    XCTAssertEqual(map["a"] as? String, "minus15")
    XCTAssertEqual(map["p"] as? String, rest(7))
    XCTAssertEqual(map["t"] as? Int64, Self.ms(at), "milliseconds since the epoch, as Dart reads `t`")

    let back = try XCTUnwrap(WorkoutCardTap(map: map))
    XCTAssertEqual(back.id, "abc")
    XCTAssertEqual(back.action, .minus15)
    XCTAssertEqual(back.rest, rest(7))
    XCTAssertEqual(back.at.timeIntervalSince1970, at.timeIntervalSince1970, accuracy: 0.001)
    // As the App Group's defaults hand it back (an NSNumber).
    XCTAssertNotNil(WorkoutCardTap(map: ["i": "x", "a": "skip", "p": rest(7), "t": NSNumber(value: 1.0)]))

    XCTAssertNil(WorkoutCardTap(action: "later", rest: rest(7)), "not a button")
    XCTAssertNil(WorkoutCardTap(action: "skip", rest: ""), "no rest")
    XCTAssertNil(WorkoutCardTap(map: ["a": "skip", "p": rest(7), "t": 1]), "no id")
    XCTAssertNotEqual(WorkoutCardTap(action: "skip", rest: rest(7))?.id, WorkoutCardTap(action: "skip", rest: rest(7))?.id,
                      "each tap its own id")
    for action in ["complete", "plus15", "skip", "minus15"] {
      XCTAssertEqual(WorkoutCardAction(rawValue: action)?.rawValue, action, "Dart's RestActionKind id \(action)")
    }
  }

  func testQueueKeepsTheNewestTwentyAndForgetsByID() throws {
    let suite = "RunnerTests.workoutCardTaps"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defaults.removePersistentDomain(forName: suite)
    addTeardownBlock { defaults.removePersistentDomain(forName: suite) }

    XCTAssertTrue(WorkoutCardTapQueue.pending(in: defaults).isEmpty)
    for i in 0..<25 {
      WorkoutCardTapQueue.append(
        try XCTUnwrap(WorkoutCardTap(action: "plus15", rest: rest(7), id: "t\(i)", at: t0)), in: defaults)
    }
    var ids = WorkoutCardTapQueue.pending(in: defaults).compactMap { $0["i"] as? String }
    XCTAssertEqual(ids, (5..<25).map { "t\($0)" }, "at most 20 (Dart's RestStore.maxQueuedActions), oldest go")
    XCTAssertEqual(WorkoutCardTapQueue.most, 20)

    WorkoutCardTapQueue.remove(ids: ["t5", "t24", "never kept"], in: defaults)
    ids = WorkoutCardTapQueue.pending(in: defaults).compactMap { $0["i"] as? String }
    XCTAssertEqual(ids, (6..<24).map { "t\($0)" })
    XCTAssertNotNil(WorkoutCardTap(map: WorkoutCardTapQueue.pending(in: defaults)[0]), "kept as Dart reads them")

    WorkoutCardTapQueue.remove(ids: Set(ids), in: defaults)
    XCTAssertNil(defaults.object(forKey: WorkoutCardTapQueue.key), "nothing left: the key goes")
  }

  func testStateReadsDartsMap() throws {
    let end = t0.addingTimeInterval(90)
    // `WorkoutCard.stateMap()` through Flutter's codec: a Dart null is NSNull.
    let map: [String: Any] = [
      "headline": "Bench Press",
      "detail": "Set 2 of 3 · 8 × 60 kg",
      "group": "Superset A1",
      "restOver": "Time for set 2 · 8 × 60 kg",
      "restStart": NSNumber(value: Self.ms(t0)),
      "restEnd": NSNumber(value: Self.ms(end)),
      "restPausedLeft": NSNull(),
      "clockStart": NSNumber(value: Self.ms(t0.addingTimeInterval(-600))),
      "clockPausedAt": NSNull(),
      "done": false,
      "target": rest(7, endsAt: end),
      "skipTarget": rest(8),
      "canComplete": true,
      "savedHeadline": "Set saved",
      "savedDetail": "It's logged when you open AGAIN, with your next rest.",
      "words": ["resting": "راحة", "complete": "إكمال المجموعة"],
      "rtl": true,
    ]
    let state = try XCTUnwrap(State(map: map))
    XCTAssertEqual(state.headline, "Bench Press")
    XCTAssertEqual(state.group, "Superset A1")
    XCTAssertEqual(state.restStart, t0)
    XCTAssertEqual(state.restEnd, end)
    XCTAssertNil(state.restPausedLeft)
    XCTAssertEqual(state.clockStart, t0.addingTimeInterval(-600))
    XCTAssertNil(state.clockPausedAt)
    XCTAssertEqual(state.target, rest(7, endsAt: end))
    XCTAssertEqual(state.skipTarget, rest(8))
    XCTAssertTrue(state.canComplete)
    XCTAssertTrue(state.isResting)
    XCTAssertEqual(state.staleDate, end, "goes stale at the rest's end")
    XCTAssertEqual(state.word("resting", "Resting"), "راحة", "Dart's words")
    XCTAssertEqual(state.word("restOver", "Rest over"), "Rest over", "the English for a key Dart didn't send")
    XCTAssertEqual(state.rtl, true)
    var older = map
    older.removeValue(forKey: "words")
    older.removeValue(forKey: "rtl")
    let o = try XCTUnwrap(State(map: older), "a card from an older build")
    XCTAssertNil(o.words)
    XCTAssertEqual(CardModel(attributes: attributes, state: o, stale: false, now: t0).direction, .leftToRight)

    var paused = map
    paused["restEnd"] = NSNull()
    paused["restPausedLeft"] = NSNumber(value: 42.5)
    paused["clockPausedAt"] = NSNumber(value: Self.ms(t0))
    let p = try XCTUnwrap(State(map: paused))
    XCTAssertEqual(p.restPausedLeft, 42.5, "a paused rest's time left in seconds")
    XCTAssertEqual(p.clockPausedAt, t0)
    XCTAssertFalse(p.isResting)
    XCTAssertNil(p.staleDate)

    var noHeadline = map
    noHeadline["headline"] = NSNull()
    XCTAssertNil(State(map: noHeadline))
    var noClock = map
    noClock.removeValue(forKey: "clockStart")
    XCTAssertNil(State(map: noClock))
    XCTAssertNil(State(map: "junk"))
  }

  // MARK: - What the card shows, and its buttons

  func testPhaseAtTheMomentItIsDrawn() {
    let end = t0.addingTimeInterval(60)
    XCTAssertEqual(card(restEnd: end).phase(at: t0, stale: false), .resting(end.addingTimeInterval(-90)...end))
    XCTAssertEqual(card(restEnd: end).phase(at: end, stale: false), .restOver, "its end has passed")
    XCTAssertEqual(card(restEnd: end).phase(at: t0, stale: true), .restOver, "ActivityKit says it is stale")
    XCTAssertEqual(card().phase(at: t0, stale: false), .workout, "between rests")
    XCTAssertEqual(card(pausedLeft: 40).phase(at: t0, stale: false), .restPaused(40))
    var late = card(restEnd: end)
    late.restStart = end.addingTimeInterval(5)
    XCTAssertEqual(late.phase(at: t0, stale: false), .resting(end...end), "a start past the end never inverts the range")
  }

  /// Dart's `WorkoutCard.buttonsAt` case by case
  /// (live_activity_service_test: "Complete set, ±15 and Skip while resting…").
  func testButtonsAsDartListsThem() {
    let end = t0.addingTimeInterval(60)
    func actions(_ s: State, at: Date, stale: Bool = false) -> [String] {
      s.buttons(at: at, stale: stale).map(\.label)
    }
    XCTAssertEqual(actions(card(restEnd: end), at: t0), ["Complete set", "−15", "+15", "Skip"])
    XCTAssertEqual(actions(card(restEnd: end), at: end), ["Complete set", "Done"], "over: no ±15, Skip reads Done")
    XCTAssertEqual(actions(card(restEnd: end), at: t0, stale: true), ["Complete set", "Done"])
    XCTAssertEqual(actions(card(), at: t0), ["Complete set"], "between rests")
    XCTAssertEqual(actions(card(restEnd: end, canComplete: false), at: t0), ["−15", "+15", "Skip"],
                   "a set that can't be logged as it shows")
    XCTAssertEqual(actions(card(restEnd: end, pausedLeft: 40), at: t0), [], "rest paused")
    XCTAssertEqual(actions(card(clockPausedAt: t0), at: t0), [], "workout paused")
    var none = card(restEnd: end)
    none.target = nil
    XCTAssertEqual(actions(none, at: t0), [], "nothing to act on")

    let buttons = card(restEnd: end).buttons(at: t0, stale: false)
    XCTAssertEqual(buttons.map(\.action), [.complete, .minus15, .plus15, .skip])
    XCTAssertTrue(buttons.allSatisfy { $0.rest == rest(7, endsAt: end) }, "each acts on the rest shown")
    XCTAssertEqual(buttons.map(\.spoken),
                   ["Complete set", "Take 15 seconds off the rest", "Add 15 seconds to the rest", "Skip the rest"])
    XCTAssertEqual(Set(buttons.map(\.id)).count, buttons.count, "distinct ids for ForEach")

    // In Arabic: Dart's words, the numbers as they are.
    let ar = arabic(card(restEnd: end))
    XCTAssertEqual(actions(ar, at: t0), ["إكمال المجموعة", "−15", "+15", "تخطَّ"])
    XCTAssertEqual(actions(ar, at: end), ["إكمال المجموعة", "تم"])
    XCTAssertEqual(ar.buttons(at: t0, stale: false).map(\.spoken),
                   ["إكمال المجموعة", "أنقص الراحة 15 ثانية", "زد الراحة 15 ثانية", "تخطي الراحة"])
  }

  /// [state] as Dart sends it with the app in Arabic (`WorkoutCardWords`,
  /// `rtl`).
  func arabic(_ state: State) -> State {
    var s = state
    s.headline = "سكوات خلفي بالبار"
    s.detail = s.detail.map { _ in "الإحماء 2 من 2، يمين · 12 × 102.5 kg" }
    s.restOver = "حان وقت المجموعة 2 · 8 × 60 kg"
    s.words = [
      "resting": "راحة", "restOver": "انتهت الراحة", "restPaused": "الراحة متوقفة مؤقتًا",
      "workoutPaused": "التمرين متوقف مؤقتًا", "workout": "تمرين", "complete": "إكمال المجموعة", "skip": "تخطَّ",
      "done": "تم", "minus15Spoken": "أنقص الراحة 15 ثانية", "plus15Spoken": "زد الراحة 15 ثانية",
      "skipSpoken": "تخطي الراحة", "doneSpoken": "إنهاء الراحة",
    ]
    s.rtl = true
    return s
  }

  // MARK: - A tap the app wasn't there for, followed on the card

  func testPlus15MovesTheEndFromTheTapUpToTheLongestRest() throws {
    let end = t0.addingTimeInterval(10)
    let shown = card(restEnd: end)
    let moved = try XCTUnwrap(shown.following(tap(.plus15, on: shown, at: t0)))
    XCTAssertEqual(moved.restEnd, end.addingTimeInterval(15))
    XCTAssertEqual(WorkoutCardRest(moved.target)?.endsAt, end.addingTimeInterval(15), "its buttons act on the new end")
    XCTAssertEqual(WorkoutCardRest(moved.target)?.generation, 7)
    XCTAssertEqual(moved.restStart, shown.restStart)
    XCTAssertEqual(moved.staleDate, end.addingTimeInterval(15))
    // Worked out from the tap, not when it is followed (Dart does the same
    // with a tap it drains late).
    let tappedEarly = try XCTUnwrap(shown.following(tap(.plus15, on: shown, at: t0.addingTimeInterval(-5))))
    XCTAssertEqual(tappedEarly.restEnd, end.addingTimeInterval(15))

    let long = card(restEnd: t0.addingTimeInterval(890))
    let capped = try XCTUnwrap(long.following(tap(.plus15, on: long, at: t0)))
    XCTAssertEqual(capped.restEnd, t0.addingTimeInterval(WorkoutCardLimits.restMost), "Dart's RestLimits.max")

    // Compare-and-set: only the rest the tap was on, as the card shows it.
    XCTAssertNil(shown.following(tap(.plus15, on: shown, at: end)), "over when tapped: no +15 then")
    XCTAssertNil(moved.following(tap(.plus15, on: shown, at: t0)), "the card's end moved since (Dart took it)")
    XCTAssertNil(card(restEnd: end, generation: 8).following(tap(.plus15, on: shown, at: t0)), "a newer rest")
    var elsewhere = shown
    elsewhere.target = rest(7, session: "w2", endsAt: end)
    XCTAssertNil(elsewhere.following(tap(.plus15, on: shown, at: t0)), "another workout's")
    let twice = try XCTUnwrap(moved.following(tap(.plus15, on: moved, at: t0, id: "t2")))
    XCTAssertEqual(twice.restEnd, end.addingTimeInterval(30), "a second tap on the moved card counts too")
  }

  func testMinus15TakesFifteenOffAndDownToZeroIsASkip() throws {
    let shown = card(restEnd: t0.addingTimeInterval(60))
    let moved = try XCTUnwrap(shown.following(tap(.minus15, on: shown, at: t0)))
    XCTAssertEqual(moved.restEnd, t0.addingTimeInterval(45))
    XCTAssertEqual(WorkoutCardRest(moved.target)?.endsAt, t0.addingTimeInterval(45))

    let short = card(restEnd: t0.addingTimeInterval(10))
    let skipped = try XCTUnwrap(short.following(tap(.minus15, on: short, at: t0)))
    XCTAssertNil(skipped.restEnd, "down to zero: the rest ends, as the app's −15 does")
    XCTAssertNil(skipped.restStart)
    XCTAssertEqual(skipped.target, rest(8), "its buttons on the generation a Skip moves to")
    XCTAssertNil(skipped.skipTarget)
    XCTAssertEqual(skipped.buttons(at: t0, stale: false).map(\.action), [.complete])
    XCTAssertNil(card().following(tap(.minus15, on: card(), at: t0)), "between rests: nothing to take off")
  }

  func testSkipGoesBetweenRestsOnTheGenerationDartsSkipMovesTo() throws {
    let shown = card(restEnd: t0.addingTimeInterval(60))
    let skipped = try XCTUnwrap(shown.following(tap(.skip, on: shown, at: t0)))
    XCTAssertNil(skipped.restEnd)
    XCTAssertNil(skipped.staleDate)
    XCTAssertEqual(WorkoutCardRest(skipped.target)?.generation, 8)
    XCTAssertEqual(skipped.headline, "Bench Press", "the set that is next stays")
    XCTAssertNil(skipped.following(tap(.skip, on: shown, at: t0)), "the same tap again changes nothing")
    // Then Complete set on the predicted generation is followed too.
    XCTAssertNotNil(skipped.following(tap(.complete, on: skipped, at: t0)))
    XCTAssertNil(card().following(tap(.skip, on: card(), at: t0)), "between rests: nothing to skip")
    let over = card(restEnd: t0.addingTimeInterval(-5))
    XCTAssertNotNil(over.following(tap(.skip, on: over, at: t0)), "Done once the rest is over")
  }

  func testCompleteSetSaysItIsSavedWithNoButtons() throws {
    let shown = card(restEnd: t0.addingTimeInterval(60), group: "Superset A1")
    let saved = try XCTUnwrap(shown.following(tap(.complete, on: shown, at: t0)))
    XCTAssertEqual(saved.headline, "Set saved")
    XCTAssertEqual(saved.detail, "It's logged when you open AGAIN, with your next rest.")
    XCTAssertNil(saved.group)
    XCTAssertNil(saved.restEnd)
    XCTAssertNil(saved.target)
    XCTAssertFalse(saved.canComplete)
    XCTAssertEqual(saved.buttons(at: t0, stale: false), [])
    XCTAssertEqual(saved.clockStart, shown.clockStart, "the workout's clock goes on")
    XCTAssertNil(saved.following(tap(.complete, on: shown, at: t0)), "once")
    XCTAssertNil(card(canComplete: false).following(tap(.complete, on: card(), at: t0)), "none was offered")
    var wordless = card()
    wordless.savedHeadline = nil
    XCTAssertNil(wordless.following(tap(.complete, on: wordless, at: t0)))
  }

  /// The next rest the app worked out (Dart's `RestAfter`): counted down
  /// from the tap, with no buttons, and its alert as Dart worded it.
  func testCompleteSetCountsDownTheNextRestTheAppWorkedOut() throws {
    let tapped = t0.addingTimeInterval(10)
    let shown = savedResting(card(restEnd: t0.addingTimeInterval(60)))
    let saved = try XCTUnwrap(shown.following(tap(.complete, on: shown, at: tapped)))
    XCTAssertEqual(saved.headline, "Set saved")
    XCTAssertEqual(saved.restStart, tapped)
    XCTAssertEqual(saved.restEnd, tapped.addingTimeInterval(120))
    XCTAssertTrue(saved.isResting)
    XCTAssertEqual(saved.staleDate, tapped.addingTimeInterval(120), "says Rest over at its end")
    XCTAssertEqual(saved.buttons(at: tapped, stale: false), [], "no rest of the app's to act on")
    XCTAssertEqual(WorkoutCardFallback.alertChange(from: shown, to: saved), .move(tapped.addingTimeInterval(120)),
                   "followAlert posts it anew instead (a Complete set)")

    let content = WorkoutCardFallback.alertContent(try XCTUnwrap(saved.afterAlert))
    XCTAssertEqual(content.title, "Rest over")
    XCTAssertEqual(content.body, "Time for your next set.")
    XCTAssertEqual(content.categoryIdentifier, "", "no Complete set on it")
    XCTAssertTrue(content.userInfo.isEmpty, "no payload: nothing for a tap on it to act on")
    XCTAssertNotNil(WorkoutCardFallback.alertContent(["title": "t", "body": "b", "sound": "rest_chime.caf"]).sound)
    XCTAssertNil(WorkoutCardFallback.alertContent(["title": "t", "body": "b", "sound": ""]).sound, "no sound")

    var none = shown
    none.afterSeconds = nil
    XCTAssertNil(try XCTUnwrap(none.following(tap(.complete, on: none, at: tapped))).restEnd, "no rest: the note")
  }

  /// [state] as Dart sends it when its Complete set starts a 2:00 rest.
  func savedResting(_ state: State) -> State {
    var s = state
    s.afterSeconds = 120
    s.afterAlert = ["title": "Rest over", "body": "Time for your next set.", "sound": "default"]
    s.savedDetail = "It's logged when you open AGAIN. Your next set is up when this ends."
    return s
  }

  func testTheAlertMovesWithTheCardOrGoes() throws {
    let end = t0.addingTimeInterval(60)
    let shown = card(restEnd: end)
    func change(_ action: WorkoutCardAction, _ s: State = card(restEnd: t0.addingTimeInterval(60))) -> WorkoutCardAlertChange {
      WorkoutCardFallback.alertChange(from: s, to: s.following(tap(action, on: s, at: t0))!)
    }
    XCTAssertEqual(change(.plus15), .move(end.addingTimeInterval(15)))
    XCTAssertEqual(change(.minus15), .move(end.addingTimeInterval(-15)))
    XCTAssertEqual(change(.minus15, card(restEnd: t0.addingTimeInterval(10))), .takeDown)
    XCTAssertEqual(change(.skip), .takeDown)
    XCTAssertEqual(change(.complete), .takeDown)
    XCTAssertEqual(change(.complete, card()), .none, "between rests there is no alert")

    // The pending alert, as flutter_local_notifications keeps it.
    let content = UNMutableNotificationContent()
    content.userInfo = [WorkoutCardFallback.payloadKey: rest(7, endsAt: end), "presentAlert": true]
    let ofTap = try XCTUnwrap(WorkoutCardRest(shown.target))
    let later = end.addingTimeInterval(15)
    let info = try XCTUnwrap(WorkoutCardFallback.movedAlert(content, of: ofTap, to: later))
    XCTAssertEqual(WorkoutCardRest(info[WorkoutCardFallback.payloadKey] as? String)?.endsAt, later)
    XCTAssertEqual(info["presentAlert"] as? Bool, true, "the rest of the alert stays")
    XCTAssertEqual(WorkoutCardFallback.alertId, "1114", "Dart's RestAlertService.endId")

    let older = UNMutableNotificationContent()
    older.userInfo = [WorkoutCardFallback.payloadKey: rest(6, endsAt: end)]
    XCTAssertNil(WorkoutCardFallback.movedAlert(older, of: ofTap, to: later), "another rest's alert stays")
    XCTAssertNil(WorkoutCardFallback.isAlert(older, of: ofTap))
    let moved = UNMutableNotificationContent()
    moved.userInfo = [WorkoutCardFallback.payloadKey: rest(7, endsAt: later)]
    XCTAssertNil(WorkoutCardFallback.movedAlert(moved, of: ofTap, to: later.addingTimeInterval(15)),
                 "Dart moved it already")
    XCTAssertNotNil(WorkoutCardFallback.isAlert(moved, of: ofTap), "still this rest's, to take down")
  }

  // MARK: - Layout: the lock screen's 160 pt, the 48 pt tap target

  /// The narrowest lock-screen card (iPhone SE), and every text size.
  let width: CGFloat = 343

  let attributes = WorkoutActivityAttributes(sessionId: "w1", workout: "Push Day", link: "x://workout?session=w1")

  func height<V: View>(_ view: V, size: DynamicTypeSize, scheme: ColorScheme = .light,
                       width: CGFloat? = nil) -> CGSize {
    let host = UIHostingController(
      rootView: view.environment(\.dynamicTypeSize, size).environment(\.colorScheme, scheme))
    return host.sizeThatFits(in: CGSize(width: width ?? self.width, height: .greatestFiniteMagnitude))
  }

  /// The card's states with the most to show.
  func fullestCards() -> [(String, State)] {
    let end = t0.addingTimeInterval(75)
    var longDetail = card(restEnd: end, canComplete: false, detail: "Warm-up 2 of 2, right · 12 × 102.5 kg")
    longDetail.target = nil
    longDetail.headline = "Single-Arm Dumbbell Bulgarian Split Squat"
    var done = card()
    done.headline = "All sets done"
    done.detail = "Open AGAIN to finish the workout."
    done.target = nil
    done.canComplete = false
    done.done = true
    return [
      ("resting, four buttons, a superset", card(restEnd: end, group: "Superset A1")),
      ("rest over, two buttons", card(restEnd: t0.addingTimeInterval(-5), group: "Circuit B3")),
      ("between rests, Complete set", card(group: "Superset A2")),
      ("resting, no buttons, a long name", longDetail),
      ("rest paused", card(restEnd: nil, pausedLeft: 42, clockPausedAt: t0)),
      ("all sets done", done),
      // A Complete set followed with the app away: saved, and resting.
      ("set saved, resting", savedResting(card(restEnd: end)).following(tap(.complete, on: card(restEnd: end), at: t0))!),
      // Arabic glyphs stand taller, and the card is right to left.
      ("Arabic, resting, four buttons, a superset", arabic(card(restEnd: end, group: "سوبرسِت A1"))),
      ("Arabic, rest paused", arabic(card(restEnd: nil, pausedLeft: 42, clockPausedAt: t0))),
    ]
  }

  func testTheLockScreenCardFitsItsHeightAtEveryTextSize() {
    var tallest: [String: CGFloat] = [:]
    var atDefault: [String: CGFloat] = [:]
    for (name, state) in fullestCards() {
      let model = CardModel(attributes: attributes, state: state, stale: false, now: t0)
      for scheme in [ColorScheme.light, .dark] {
        for size in DynamicTypeSize.allCases {
          let h = height(WorkoutCardContent(card: model, scheme: scheme), size: size, scheme: scheme).height
          XCTAssertGreaterThan(h, 80, "\(name) at \(size): laid out, not empty")
          XCTAssertLessThanOrEqual(h, WorkoutCardContent.heightLimit, "\(name) at \(size), \(scheme)")
          tallest[name] = max(tallest[name] ?? 0, h)
          if size == .large { atDefault[name] = h }
        }
      }
    }
    // For manual-steps.md: what the simulator measured.
    let report = tallest.keys.sorted().map {
      "\($0): \(atDefault[$0]!) pt at the default size, \(tallest[$0]!) pt at most"
    }
    let attachment = XCTAttachment(string: report.joined(separator: "\n"))
    attachment.name = "WorkoutCardLayout"
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  func testEveryButtonIsAtLeast48ptAndAllFitSideBySide() {
    for state in [card(restEnd: t0.addingTimeInterval(75)), arabic(card(restEnd: t0.addingTimeInterval(75)))] {
      buttonsFit(CardModel(attributes: attributes, state: state, stale: false, now: t0))
    }
  }

  /// [resting]'s four buttons and the island's bottom, at every text size.
  func buttonsFit(_ resting: CardModel) {
    XCTAssertEqual(resting.buttons.count, 4)
    let row = width - 32
    var report: [String] = []
    for size in DynamicTypeSize.allCases {
      let clamped = min(size, WorkoutCardContent.largestText(buttons: true))
      let buttons = CardButtons(card: resting, accent: CardColors.gold, onAccent: .white)
        .dynamicTypeSize(...WorkoutCardContent.largestText(buttons: true))
      let fit = height(buttons, size: size, width: row)
      XCTAssertGreaterThanOrEqual(fit.height, CardButtonLabel.minHeight, "the row at \(size)")
      XCTAssertLessThanOrEqual(fit.width, row, "four side by side at \(size)")
      report.append("buttons at \(size): row \(fit.width) × \(fit.height) pt")
      for button in resting.buttons {
        let face = height(
          CardButtonLabel(label: button.label, primary: button.action == .complete, wide: false,
                          accent: CardColors.gold, onAccent: .white),
          size: clamped, width: row)
        XCTAssertGreaterThanOrEqual(face.height, 48, "\(button.label) at \(size)")
        XCTAssertGreaterThanOrEqual(face.width, 48, "\(button.label) at \(size)")
        if size == .large { report.append("  \(button.label): \(face.width) × \(face.height) pt") }
      }
    }
    for size in DynamicTypeSize.allCases {
      let h = height(CardIslandBottom(card: resting), size: size, scheme: .dark, width: 330).height
      // The island has 160 pt in all, its leading and trailing row (the
      // status and the countdown) and the system's margins above this.
      XCTAssertLessThanOrEqual(h, 104, "the expanded island's bottom at \(size)")
      report.append("island bottom at \(size): \(h) pt")
    }
    let attachment = XCTAttachment(string: report.joined(separator: "\n"))
    attachment.name = resting.state.rtl == true ? "WorkoutCardButtonsArabic" : "WorkoutCardButtons"
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}
