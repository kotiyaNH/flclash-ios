import Flutter
import UIKit

/// UIScene entry point (Flutter template). Under UIScene the system
/// delivers quick actions and URL opens to the scene delegate, not the
/// app delegate, so both are forwarded to AppDelegate, which owns the
/// shortcut handling and the install-config link queue. The workflow
/// copies this file over the flutter-create template and hard-asserts
/// the forwarding hooks below; apply_overlay.py --ios-plist-icon also
/// fails loudly if they are missing.
class SceneDelegate: FlutterSceneDelegate {
  private static let linkSchemes: Set<String> = ["clash", "clashmeta", "flclash"]

  private var appDelegate: AppDelegate? {
    UIApplication.shared.delegate as? AppDelegate
  }

  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    // Cold launch: the shortcut item / URLs that launched the app only
    // arrive here, never through the warm callbacks below.
    if let item = connectionOptions.shortcutItem {
      appDelegate?.handleShortcut(item)
    }
    for context in connectionOptions.urlContexts {
      forward(context.url)
    }
  }

  override func scene(
    _ scene: UIScene,
    openURLContexts URLContexts: Set<UIOpenURLContext>
  ) {
    var rest: Set<UIOpenURLContext> = []
    for context in URLContexts {
      if !forward(context.url) {
        rest.insert(context)
      }
    }
    // Anything we did not claim (other schemes) still goes to Flutter's
    // own handling (plugins, deep-link routing).
    if !rest.isEmpty {
      super.scene(scene, openURLContexts: rest)
    }
  }

  override func windowScene(
    _ windowScene: UIWindowScene,
    performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void
  ) {
    appDelegate?.handleShortcut(shortcutItem)
    // FlutterSceneDelegate forwards to plugins and calls the handler.
    super.windowScene(
      windowScene, performActionFor: shortcutItem,
      completionHandler: completionHandler)
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    // applicationDidBecomeActive is not called under UIScene.
    appDelegate?.refreshShortcuts()
  }

  /// Claims install-config links and opened config files; returns false
  /// for anything else so the caller can hand it to super.
  @discardableResult
  private func forward(_ url: URL) -> Bool {
    if url.isFileURL
      || SceneDelegate.linkSchemes.contains(url.scheme?.lowercased() ?? "")
    {
      appDelegate?.handleIncomingLink(url)
      return true
    }
    return false
  }
}
