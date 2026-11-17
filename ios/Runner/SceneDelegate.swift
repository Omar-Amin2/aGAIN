import Flutter
import UIKit

/// Shows the app's Flutter UI in each window scene.
class SceneDelegate: UIResponder, UIWindowSceneDelegate {
  var window: UIWindow?
  /// The last invite link given to Dart and when: at launch iOS can deliver
  /// one through both the connection options and `continue`. Only a repeat
  /// within a couple of seconds is that double delivery; the same link tapped
  /// again later opens again.
  private var lastLink: (url: URL, at: Date)?

  func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    guard let windowScene = scene as? UIWindowScene,
          let appDelegate = UIApplication.shared.delegate as? AppDelegate
    else { return }
    let controller = FlutterViewController(
      engine: appDelegate.flutterEngine, nibName: nil, bundle: nil)
    let window = UIWindow(windowScene: windowScene)
    window.rootViewController = controller
    window.makeKeyAndVisible()
    self.window = window
    // Plugins that look up the app delegate's window still find it.
    appDelegate.window = window
    // Opened by tapping the workout's Live Activity (its link opens the
    // workout), or a routine or backup in another app.
    for context in connectionOptions.urlContexts {
      if appDelegate.liveActivities.receive(context.url) { continue }
      appDelegate.openFiles.receive(context.url)
    }
    // Opened by a coach's invite link (a Universal Link).
    for activity in connectionOptions.userActivities { receive(activity, appDelegate) }
  }

  /// An invite link tapped while the app runs.
  func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
    guard let appDelegate = UIApplication.shared.delegate as? AppDelegate else { return }
    receive(userActivity, appDelegate)
  }

  private func receive(_ activity: NSUserActivity, _ appDelegate: AppDelegate) {
    if let url = activity.webpageURL {
      if let last = lastLink, last.url == url, Date().timeIntervalSince(last.at) < 2 { return }
      lastLink = (url, Date())
    }
    appDelegate.appLinks.receive(activity)
  }

  /// The Live Activity tapped, or a routine or backup opened from another
  /// app, while the app runs.
  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    guard let appDelegate = UIApplication.shared.delegate as? AppDelegate else { return }
    for context in URLContexts {
      if appDelegate.liveActivities.receive(context.url) { continue }
      appDelegate.openFiles.receive(context.url)
    }
  }
}
