import AVFoundation
import AudioToolbox
import Flutter
import HealthKit
import UIKit
import UserNotifications
import Vision
// FlutterLocalNotificationsPlugin.setPluginRegistrantCallback, below.
import flutter_local_notifications

/// Owns the Flutter engine. The window is created per scene by SceneDelegate:
/// apps built with the iOS 27 SDK must use the scene lifecycle or iOS
/// terminates them at launch.
@main
@objc class AppDelegate: FlutterAppDelegate {
  lazy var flutterEngine = FlutterEngine(name: "main")

  /// Routines and backups opened from other apps (SceneDelegate hands them
  /// over).
  lazy var openFiles = OpenFileChannel(messenger: flutterEngine.binaryMessenger)

  /// A coach's invite link, a Universal Link (SceneDelegate hands them over).
  lazy var appLinks = AppLinkChannel(messenger: flutterEngine.binaryMessenger)

  /// The workout's Live Activity (iOS 16.1+), and the taps on it that open
  /// the app (SceneDelegate hands those over).
  lazy var liveActivities = LiveActivityChannel(messenger: flutterEngine.binaryMessenger)

  /// Finished workouts to Apple Health, when the lifter switched it on.
  lazy var health = HealthChannel(messenger: flutterEngine.binaryMessenger)

  /// The rest-over tone the app plays itself, so it sounds on silent mode.
  lazy var restTone = RestToneChannel(messenger: flutterEngine.binaryMessenger)

  /// The text on a photo of an InBody sheet, read on the phone.
  lazy var textRecognition = TextRecognitionChannel(messenger: flutterEngine.binaryMessenger)

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Lets rest-timer notifications play while the app is in the foreground.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    // The rest alert's Complete set runs in the plugin's own headless engine
    // (restNotificationBackgroundHandler in Dart), which needs the plugins
    // too: shared_preferences keeps the tap when the app doesn't answer.
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    flutterEngine.run()
    GeneratedPluginRegistrant.register(with: flutterEngine)
    registerBackupExclusion()
    _ = openFiles
    _ = appLinks
    _ = liveActivities
    _ = health
    _ = restTone
    _ = textRecognition
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// `BackupExclusion` in Dart: marks a folder (the demo image cache, the
  /// safety copies of restores) as left out of iCloud and computer backups,
  /// so the phone's backup carries what the app's backup file does.
  private func registerBackupExclusion() {
    let channel = FlutterMethodChannel(
      name: "workout_tracker/backup_exclusion",
      binaryMessenger: flutterEngine.binaryMessenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "exclude", let path = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      var url = URL(fileURLWithPath: path, isDirectory: true)
      do {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        result(nil)
      } catch {
        result(FlutterError(
          code: "exclude_failed", message: error.localizedDescription, details: path))
      }
    }
  }
}

/// `MethodChannelRestTone` in Dart (lib/services/rest_tone.dart), on channel
/// `workout_tracker/rest_tone`: the rest-over tone, played by the app itself
/// so it sounds with the ring/silent switch on silent (owner, 18 Oct). The
/// notification's own sound can't: iOS mutes it there.
///
/// - `arm` {endsAt (ms since 1970), file, vibrate}: plays `file` (a bundled
///   `Sounds/rest_<id>.caf`) at `endsAt`. Until then a silent loop keeps an
///   audio session up (`UIBackgroundModes` audio) so iOS doesn't suspend the
///   app before it. True once that session is up; false when it couldn't
///   be, and the notification keeps its own sound then.
/// - `disarm`: no tone, and the session goes. A tone already playing plays
///   to its end.
///
/// The session mixes with other audio, so the lifter's music never stops;
/// at the end it ducks it for the tone, then gives it back. No Now Playing
/// info is set, so the music app keeps the lock screen's controls.
///
/// A card button Dart doesn't take moves the tone as it moves the alert
/// (`WorkoutCardFallback.toneFollows`).
@MainActor
final class RestToneChannel: NSObject, AVAudioPlayerDelegate {
  private struct Armed {
    let end: Date
    let file: String
    let vibrate: Bool
  }

  private let channel: FlutterMethodChannel
  private let session = AVAudioSession.sharedInstance()
  private var armed: Armed?
  private var timer: Timer?
  /// The silent loop that keeps the app running until the end.
  private var engine: AVAudioEngine?
  private var tone: AVAudioPlayer?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "workout_tracker/rest_tone", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.handle(call, result: result)
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(interrupted(_:)), name: AVAudioSession.interruptionNotification, object: session)
    if #available(iOS 17.0, *) {
      WorkoutCardFallback.toneFollows = { [weak self] change in self?.follow(change) }
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "arm":
      guard let args = call.arguments as? [String: Any],
            let ms = (args["endsAt"] as? NSNumber)?.doubleValue,
            let file = args["file"] as? String
      else { return result(false) }
      let vibrate = (args["vibrate"] as? Bool) ?? false
      result(arm(Armed(end: Date(timeIntervalSince1970: ms / 1000), file: file, vibrate: vibrate)))
    case "disarm":
      disarm()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func arm(_ next: Armed) -> Bool {
    guard next.end.timeIntervalSinceNow > 0.5,
          Bundle.main.url(forResource: next.file, withExtension: nil) != nil
    else {
      disarm()
      return false
    }
    guard keepAwake() else {
      disarm()
      return false
    }
    armed = next
    timer?.invalidate()
    let timer = Timer(fire: next.end, interval: 0, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.ring() }
    }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
    return true
  }

  private func disarm() {
    timer?.invalidate()
    timer = nil
    armed = nil
    guard engine != nil else { return }
    stopEngine()
    if tone == nil { release() }
  }

  /// A tap the card followed by itself, without Dart.
  @available(iOS 17.0, *)
  private func follow(_ change: WorkoutCardAlertChange) {
    switch change {
    case .move(let end):
      if let armed = armed { _ = arm(Armed(end: end, file: armed.file, vibrate: armed.vibrate)) }
    case .takeDown:
      disarm()
    case .none:
      break
    }
  }

  /// Starts the session and the silent loop, unless they run already.
  private func keepAwake() -> Bool {
    if engine?.isRunning == true { return true }
    // A tone still playing from the rest before: its ducking goes with it.
    if tone != nil {
      tone?.stop()
      tone = nil
      try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }
    do {
      try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
      try session.setActive(true)
      let engine = AVAudioEngine()
      let player = AVAudioPlayerNode()
      engine.attach(player)
      let format = engine.mainMixerNode.outputFormat(forBus: 0)
      guard format.sampleRate > 0,
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate)),
            let channels = buffer.floatChannelData
      else {
        release()
        return false
      }
      buffer.frameLength = buffer.frameCapacity
      for c in 0..<Int(format.channelCount) {
        channels[c].initialize(repeating: 0, count: Int(buffer.frameLength))
      }
      engine.connect(player, to: engine.mainMixerNode, format: format)
      player.scheduleBuffer(buffer, at: nil, options: .loops)
      try engine.start()
      player.play()
      self.engine = engine
      return true
    } catch {
      NSLog("Rest tone: couldn't start the audio session: \(error)")
      stopEngine()
      release()
      return false
    }
  }

  private func stopEngine() {
    engine?.stop()
    engine = nil
  }

  /// The end of the rest: ducks other audio for the tone.
  private func ring() {
    timer = nil
    guard let armed = armed else { return }
    self.armed = nil
    stopEngine()
    guard let url = Bundle.main.url(forResource: armed.file, withExtension: nil) else {
      release()
      return
    }
    do {
      // Ducking takes effect when the session is activated.
      try? session.setActive(false)
      try session.setCategory(.playback, mode: .default, options: [.mixWithOthers, .duckOthers])
      try session.setActive(true)
      let player = try AVAudioPlayer(contentsOf: url)
      player.delegate = self
      tone = player
      player.play()
    } catch {
      NSLog("Rest tone: couldn't play: \(error)")
      tone = nil
      release()
    }
    if armed.vibrate { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }
  }

  /// Gives other audio its volume back.
  private func release() {
    tone = nil
    try? session.setActive(false, options: .notifyOthersOnDeactivation)
  }

  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    Task { @MainActor in
      // Unless a new rest has the session meanwhile.
      guard self.tone === player, self.engine == nil else { return }
      self.release()
    }
  }

  /// A call or Siri stops the loop; once it is over the loop starts again
  /// if the rest hasn't ended.
  @objc private func interrupted(_ note: Notification) {
    guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
          AVAudioSession.InterruptionType(rawValue: raw) == .ended,
          let armed = armed
    else { return }
    stopEngine()
    _ = arm(armed)
  }
}

/// `ChannelHealthExporter` in Dart (lib/services/health_exporter.dart), on
/// channel `workout_tracker/health`: writes only (no read access is asked),
/// and only workouts.
/// - `isAvailable`: whether this phone has the Health store (no iPad before
///   iPadOS 17, no Mac).
/// - `requestAccess`: the system's sheet, the first time; true when the app
///   may save workouts. iOS asks once: after a refusal it answers false at
///   once, and the switch is in the Health app (Sharing › Apps).
/// - `canWrite`: whether the app may save workouts now. False once the
///   lifter turned it off in the Health app; Settings says so, and what
///   finishes meanwhile waits in Dart until it is back.
/// - `saveWorkout` {id, title, start, end, sets, volumeKg}: an `HKWorkout` of
///   traditional strength training from start to end (milliseconds since
///   1970), its id as `HKMetadataKeyExternalUUID`. True once saved, or when
///   this app saved that id before (Dart sends again what it didn't hear
///   back about). An app reads its own samples without read access, so this
///   stays write-only (no NSHealthShareUsageDescription, p8d).
/// - `deleteWorkout` {id}: deletes the app's own workouts with that
///   `HKMetadataKeyExternalUUID` (a workout deleted in the app, F272), which
///   needs only the share access. The number deleted, 0 for none.
/// - `replaceWorkout` {id, start, end}: the app's own workout with that id
///   (share-only access sees what the app saved) saved again from start to
///   end with its metadata, its title among it, and the old one deleted:
///   History's Date and time (F273). False when there is none (never sent),
///   or it couldn't.
final class HealthChannel {
  private let channel: FlutterMethodChannel
  private lazy var store = HKHealthStore()

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "workout_tracker/health", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.handle(call, result: result)
    }
  }

  private var canWrite: Bool {
    store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let reply: (Bool) -> Void = { ok in DispatchQueue.main.async { result(ok) } }
    switch call.method {
    case "isAvailable":
      result(HKHealthStore.isHealthDataAvailable())
    case "canWrite":
      result(HKHealthStore.isHealthDataAvailable() && canWrite)
    case "requestAccess":
      guard HKHealthStore.isHealthDataAvailable() else { return result(false) }
      store.requestAuthorization(toShare: [HKObjectType.workoutType()], read: nil) { _, _ in
        DispatchQueue.main.async { result(self.canWrite) }
      }
    case "saveWorkout":
      guard HKHealthStore.isHealthDataAvailable(), canWrite,
            let args = call.arguments as? [String: Any],
            let id = args["id"] as? String,
            let startMs = (args["start"] as? NSNumber)?.doubleValue,
            let endMs = (args["end"] as? NSNumber)?.doubleValue,
            endMs > startMs
      else { return result(false) }
      let start = Date(timeIntervalSince1970: startMs / 1000)
      let end = Date(timeIntervalSince1970: endMs / 1000)
      var metadata: [String: Any] = [HKMetadataKeyExternalUUID: id]
      if let title = args["title"] as? String, !title.isEmpty { metadata["WorkoutTrackerTitle"] = title }
      saved(id) { already in
        if already { return reply(true) }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        let builder = HKWorkoutBuilder(healthStore: self.store, configuration: configuration, device: .local())
        builder.beginCollection(withStart: start) { began, _ in
          guard began else { return reply(false) }
          builder.addMetadata(metadata) { _, _ in
            builder.endCollection(withEnd: end) { ended, _ in
              guard ended else { return reply(false) }
              builder.finishWorkout { workout, _ in reply(workout != nil) }
            }
          }
        }
      }
    case "deleteWorkout":
      guard HKHealthStore.isHealthDataAvailable(), canWrite,
            let args = call.arguments as? [String: Any],
            let id = args["id"] as? String
      else { return result(0) }
      let predicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID,
                                                  allowedValues: [id])
      store.deleteObjects(of: HKObjectType.workoutType(), predicate: predicate) { ok, count, _ in
        DispatchQueue.main.async { result(ok ? count : 0) }
      }
    case "replaceWorkout":
      guard HKHealthStore.isHealthDataAvailable(), canWrite,
            let args = call.arguments as? [String: Any],
            let id = args["id"] as? String,
            let startMs = (args["start"] as? NSNumber)?.doubleValue,
            let endMs = (args["end"] as? NSNumber)?.doubleValue,
            endMs > startMs
      else { return result(false) }
      let start = Date(timeIntervalSince1970: startMs / 1000)
      let end = Date(timeIntervalSince1970: endMs / 1000)
      let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
        HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [id]),
        HKQuery.predicateForObjects(from: HKSource.default()),
      ])
      let query = HKSampleQuery(
        sampleType: HKObjectType.workoutType(), predicate: predicate, limit: 1, sortDescriptors: nil
      ) { _, samples, _ in
        guard let old = samples?.first as? HKWorkout else { return reply(false) }
        let metadata = old.metadata ?? [HKMetadataKeyExternalUUID: id]
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        let builder = HKWorkoutBuilder(healthStore: self.store, configuration: configuration, device: .local())
        // The new one saved first: a failure on the way never loses the copy.
        builder.beginCollection(withStart: start) { began, _ in
          guard began else { return reply(false) }
          builder.addMetadata(metadata) { _, _ in
            builder.endCollection(withEnd: end) { ended, _ in
              guard ended else { return reply(false) }
              builder.finishWorkout { workout, _ in
                guard workout != nil else { return reply(false) }
                self.store.delete(old) { deleted, _ in reply(deleted) }
              }
            }
          }
        }
      }
      store.execute(query)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Whether this app already saved a workout with [id] as its
  /// `HKMetadataKeyExternalUUID`. A failed query answers false: a second
  /// copy is better than none.
  private func saved(_ id: String, then: @escaping (Bool) -> Void) {
    let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
      HKQuery.predicateForObjects(from: HKSource.default()),
      HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [id]),
    ])
    let query = HKSampleQuery(sampleType: HKObjectType.workoutType(), predicate: predicate, limit: 1,
                              sortDescriptors: nil) { _, samples, _ in
      then(!(samples ?? []).isEmpty)
    }
    store.execute(query)
  }
}

/// `PlatformOpenedFiles` in Dart (lib/services/opened_files.dart): a
/// `.wtroutine` or `.wtbackup` opened in the app from Files, Mail, Messages or
/// a chat app (the document types in Info.plist). iOS copies it into
/// `Documents/Inbox` (LSSupportsOpeningDocumentsInPlace is false); it is
/// moved, off the main thread, to `Library/Caches/opened_files/<uuid>/<name>`
/// (what Dart's getTemporaryDirectory is; Dart deletes it once read), so
/// nothing is left in Documents, and handed over as `{name, path}`, or
/// `{name, error}` when it can't be read or is bigger than any backup.
///
/// Dart asks for the file the app was opened with (`takeOpenedFile`, once);
/// from then on each new one is sent (`openFile`). Until Dart asks, the
/// newest waits here.
final class OpenFileChannel {
  private static let folder = "opened_files"
  /// `BackupFormat.maxTotalBytes`: no backup is bigger.
  private static let maxBytes: Int64 = 1024 * 1024 * 1024

  private let channel: FlutterMethodChannel
  /// One serial queue for the clean-up at launch and every copy, so the
  /// clean-up can't remove a file opened right at launch.
  private let io = DispatchQueue(label: "workout_tracker.open_file", qos: .userInitiated)
  private var pending: [String: Any]?
  private var ready = false

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "workout_tracker/open_file", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "takeOpenedFile", let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.ready = true
      result(self.pending)
      self.pending = nil
    }
    // Copies an earlier run left behind (opened, but never read).
    io.async {
      if let root = OpenFileChannel.root() { try? FileManager.default.removeItem(at: root) }
    }
  }

  /// A URL a scene was opened with. Anything but a file is left alone.
  func receive(_ url: URL) {
    guard url.isFileURL else { return }
    io.async {
      let file = OpenFileChannel.copy(url)
      DispatchQueue.main.async { self.deliver(file) }
    }
  }

  private func deliver(_ file: [String: Any]) {
    if ready {
      channel.invokeMethod("openFile", arguments: file)
    } else {
      pending = file
    }
  }

  private static func root() -> URL? {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
      .appendingPathComponent(folder, isDirectory: true)
  }

  private static func copy(_ url: URL) -> [String: Any] {
    let name = url.lastPathComponent.isEmpty ? "file" : url.lastPathComponent
    guard let root = root() else { return ["name": name, "error": "unreadable"] }
    let fm = FileManager.default
    let dir = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let target = dir.appendingPathComponent(name)
    // A file still in another app's place (shared in place) needs access.
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    do {
      let size = (try fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
      if size > maxBytes {
        removeInboxCopy(url)
        return ["name": name, "error": "too_large"]
      }
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      if isInbox(url) {
        try fm.moveItem(at: url, to: target)
      } else {
        try fm.copyItem(at: url, to: target)
      }
      return ["name": name, "path": target.path]
    } catch {
      try? fm.removeItem(at: dir)
      removeInboxCopy(url)
      return ["name": name, "error": "unreadable"]
    }
  }

  /// Whether [url] is the copy iOS made in this app's `Documents/Inbox`.
  private static func isInbox(_ url: URL) -> Bool {
    guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    else { return false }
    let inbox = docs.appendingPathComponent("Inbox", isDirectory: true).standardizedFileURL.path
    return url.standardizedFileURL.path.hasPrefix(inbox + "/")
  }

  private static func removeInboxCopy(_ url: URL) {
    if isInbox(url) { try? FileManager.default.removeItem(at: url) }
  }
}

/// `MethodChannelAppLinks` in Dart (lib/services/app_links.dart), on channel
/// `workout_tracker/app_links`: a coach's invite link,
/// `https://againgym.web.app/c/…`, opened as a Universal Link (the
/// associated domain in Runner.entitlements; nothing else is forwarded).
///
/// Dart asks for the link the app was opened with (`takeLink`, once); from
/// then on each new one is sent (`link`, the URL as a string). Until Dart
/// asks, the newest waits here.
final class AppLinkChannel {
  private let channel: FlutterMethodChannel
  private var pending: String?
  private var ready = false

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "workout_tracker/app_links", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "takeLink", let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.ready = true
      result(self.pending)
      self.pending = nil
    }
  }

  /// A user activity a scene was opened with or given. Anything but a web
  /// page on the invite path is left alone.
  func receive(_ activity: NSUserActivity) {
    guard activity.activityType == NSUserActivityTypeBrowsingWeb,
          let url = activity.webpageURL,
          url.scheme == "https", url.host == "againgym.web.app",
          url.path.hasPrefix("/c/")
    else { return }
    if ready {
      channel.invokeMethod("link", arguments: url.absoluteString)
    } else {
      pending = url.absoluteString
    }
  }
}

/// `MethodChannelSheetTextReader` in Dart (lib/services/inbody/sheet_text_reader.dart):
/// the lines of text on a photo (an InBody result sheet), read on the phone
/// with Vision, nothing sent anywhere (decisions, 18 Oct). `recognize` takes
/// the image's path and answers a list of `{t, l, tp, r, b}`: each line's
/// text and box as fractions of the upright image from its top left.
/// Errors: `unreadable` (not an image), `failed` (Vision's own error).
final class TextRecognitionChannel {
  private let channel: FlutterMethodChannel
  private let queue = DispatchQueue(label: "workout_tracker.text_recognition", qos: .userInitiated)

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "workout_tracker/text_recognition", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "recognize", let path = call.arguments as? String, let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.queue.async { self.recognize(path, result: result) }
    }
  }

  private func recognize(_ path: String, result: @escaping FlutterResult) {
    func answer(_ value: Any?) { DispatchQueue.main.async { result(value) } }
    guard let image = UIImage(contentsOfFile: path), let cg = image.cgImage else {
      answer(FlutterError(code: "unreadable", message: "Not an image", details: path))
      return
    }
    let orientation = Self.orientation(image.imageOrientation)
    var lines: [[String: Any]]
    do {
      lines = try Self.lines(cg, orientation, CGRect(x: 0, y: 0, width: 1, height: 1))
    } catch {
      answer(FlutterError(code: "failed", message: error.localizedDescription, details: nil))
      return
    }
    // Small print (a lone digit, a bar chart's labels) is often missed on the
    // whole sheet and found on part of it: the top and bottom 60 % are read
    // again, and only what lies where nothing was found yet is added.
    for part in [CGRect(x: 0, y: 0.4, width: 1, height: 0.6), CGRect(x: 0, y: 0, width: 1, height: 0.6)] {
      for line in (try? Self.lines(cg, orientation, part)) ?? [] where !lines.contains(where: { Self.overlap($0, line) }) {
        lines.append(line)
      }
    }
    answer(lines)
  }

  /// The text in [region] of the image (fractions, from the bottom left), with
  /// each line's box as fractions of the whole image from the top left.
  private static func lines(
    _ cg: CGImage, _ orientation: CGImagePropertyOrientation, _ region: CGRect
  ) throws -> [[String: Any]] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    // The sheet's labels are English; numbers must not be "corrected".
    request.recognitionLanguages = ["en-US"]
    request.usesLanguageCorrection = false
    request.regionOfInterest = region
    try VNImageRequestHandler(cgImage: cg, orientation: orientation, options: [:]).perform([request])
    return (request.results ?? []).compactMap { observation in
      guard let text = observation.topCandidates(1).first?.string else { return nil }
      // Vision's box is normalised to the region, its origin at the bottom left.
      let box = observation.boundingBox
      return [
        "t": text,
        "l": Double(region.minX + box.minX * region.width),
        "tp": Double(1 - (region.minY + box.maxY * region.height)),
        "r": Double(region.minX + box.maxX * region.width),
        "b": Double(1 - (region.minY + box.minY * region.height)),
        // The baseline's drop per step right, from the top left.
        "s": slope(observation) * Double(region.height / region.width),
      ]
    }
  }

  private static func overlap(_ a: [String: Any], _ b: [String: Any]) -> Bool {
    func v(_ line: [String: Any], _ key: String) -> Double { line[key] as? Double ?? 0 }
    return min(v(a, "r"), v(b, "r")) > max(v(a, "l"), v(b, "l"))
      && min(v(a, "b"), v(b, "b")) > max(v(a, "tp"), v(b, "tp"))
  }

  private static func slope(_ o: VNRecognizedTextObservation) -> Double {
    let run = Double(o.bottomRight.x - o.bottomLeft.x)
    return run > 0 ? Double(o.bottomLeft.y - o.bottomRight.y) / run : 0
  }

  private static func orientation(_ o: UIImage.Orientation) -> CGImagePropertyOrientation {
    switch o {
    case .up: return .up
    case .down: return .down
    case .left: return .left
    case .right: return .right
    case .upMirrored: return .upMirrored
    case .downMirrored: return .downMirrored
    case .leftMirrored: return .leftMirrored
    case .rightMirrored: return .rightMirrored
    @unknown default: return .up
    }
  }
}
