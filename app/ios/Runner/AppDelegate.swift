import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MusicNative") {
      MusicNative.register(with: registrar)
    }
  }
}

/// What the app needs from iOS itself, on the same channels as Android:
/// "music/links" for v3ai-music:// links and playlist files opened with the app, and
/// "music/update" for the share sheet, "Save to Files" and opening web pages.
final class MusicNative: NSObject, FlutterPlugin, FlutterSceneLifeCycleDelegate, UIDocumentPickerDelegate {
  private static var instances: [MusicNative] = []
  private var pending: [String] = []
  private var links: FlutterMethodChannel?
  private var saving: FlutterResult?

  static func register(with registrar: FlutterPluginRegistrar) {
    let me = MusicNative()
    instances.append(me)  // keep it alive for the app's lifetime
    let links = FlutterMethodChannel(name: "music/links", binaryMessenger: registrar.messenger())
    links.setMethodCallHandler { call, result in
      guard call.method == "incoming" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(me.pending)
      me.pending.removeAll()
    }
    me.links = links
    let update = FlutterMethodChannel(name: "music/update", binaryMessenger: registrar.messenger())
    update.setMethodCallHandler { call, result in me.handle(call, result) }
    registrar.addSceneDelegate(me)
  }

  // MARK: links and files

  // the link or file that launched the app (Flutter hands it over once the app is up)
  @objc(scene:willConnectToSession:options:)
  func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions?) -> Bool {
    var took = false
    for c in options?.urlContexts ?? [] {
      if take(c.url) { took = true }
    }
    return took
  }

  // one that arrives while the app is running
  @objc(scene:openURLContexts:)
  func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) -> Bool {
    var took = false
    for c in contexts {
      if take(c.url) { took = true }
    }
    return took
  }

  private func take(_ url: URL) -> Bool {
    if url.isFileURL {
      // a playlist or backup file ("Open in music" from Files, Mail, …)
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size < 20_000_000,
            let text = try? String(contentsOf: url, encoding: .utf8) else { return false }
      add(text)
      return true
    }
    guard url.scheme == "v3ai-music" else { return false }
    add(url.absoluteString)
    return true
  }

  private func add(_ text: String) {
    pending.append(text)
    links?.invokeMethod("incoming", arguments: nil)
  }

  // MARK: share, save, open

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "share":
      var items: [Any] = []
      if let path = args["path"] as? String { items.append(URL(fileURLWithPath: path)) }
      if let text = args["text"] as? String { items.append(text) }
      guard !items.isEmpty, let top = topController() else {
        result(nil)
        return
      }
      let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
      anchor(sheet, in: top)
      top.present(sheet, animated: true)
      result(nil)
    case "saveAs":
      // the system "Save to Files" screen, with the file already named
      guard let path = args["path"] as? String, let top = topController() else {
        result(false)
        return
      }
      saving?(false)
      let picker: UIDocumentPickerViewController
      if #available(iOS 14.0, *) {
        picker = UIDocumentPickerViewController(forExporting: [URL(fileURLWithPath: path)], asCopy: true)
      } else {
        picker = UIDocumentPickerViewController(url: URL(fileURLWithPath: path), in: .exportToService)
      }
      picker.delegate = self
      saving = result
      top.present(picker, animated: true)
    case "open":
      if let s = args["url"] as? String, let url = URL(string: s) {
        UIApplication.shared.open(url)
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    saving?(!urls.isEmpty)
    saving = nil
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    saving?(false)
    saving = nil
  }

  private func topController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let windows = scenes.flatMap { $0.windows }
    var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
    while let presented = top?.presentedViewController { top = presented }
    return top
  }

  // On iPad the share sheet is a popover and needs something to point at.
  private func anchor(_ sheet: UIViewController, in top: UIViewController) {
    guard let pop = sheet.popoverPresentationController else { return }
    pop.sourceView = top.view
    pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.maxY - 80, width: 1, height: 1)
    pop.permittedArrowDirections = []
  }
}
