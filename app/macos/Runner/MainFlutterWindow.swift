import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    LinkInbox.shared.attach(flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}


/// v3ai-music:// links macOS hands the app (from the website or a shared playlist),
/// kept until Dart asks for them on the "music/links" channel.
final class LinkInbox: NSObject {
  static let shared = LinkInbox()
  private var pending: [String] = []
  private var channel: FlutterMethodChannel?

  /// Call before launch finishes, so the link that started the app isn't missed.
  func attach(_ messenger: FlutterBinaryMessenger) {
    NSAppleEventManager.shared().setEventHandler(
      self, andSelector: #selector(handleURL(_:reply:)),
      forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    let c = FlutterMethodChannel(name: "music/links", binaryMessenger: messenger)
    c.setMethodCallHandler { [weak self] call, result in
      guard let self = self, call.method == "incoming" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(self.pending)
      self.pending.removeAll()
    }
    channel = c
  }

  @objc private func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
    guard let link = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue else { return }
    pending.append(link)
    channel?.invokeMethod("incoming", arguments: nil)
    NSApp.activate(ignoringOtherApps: true)
  }
}
