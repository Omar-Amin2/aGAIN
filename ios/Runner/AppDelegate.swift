import Flutter
import UIKit
import UserNotifications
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

  /// The workout's Live Activity (iOS 16.1+), and the taps on it that open
  /// the app (SceneDelegate hands those over).
  lazy var liveActivities = LiveActivityChannel(messenger: flutterEngine.binaryMessenger)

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
    _ = liveActivities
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
