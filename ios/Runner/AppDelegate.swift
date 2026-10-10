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
