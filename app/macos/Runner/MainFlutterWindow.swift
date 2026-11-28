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

  /// Links that arrive before this is attached wait in [pending].
  func attach(_ messenger: FlutterBinaryMessenger) {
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

  func add(_ link: String) {
    pending.append(link)
    channel?.invokeMethod("incoming", arguments: nil)
  }
}
