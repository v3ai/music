import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  // v3ai-music:// links (and files opened with the app). AppKit delivers these here,
  // including the one that launched the app, before or after Flutter is ready.
  override func application(_ application: NSApplication, open urls: [URL]) {
    for url in urls {
      if url.isFileURL {
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size < 20_000_000,
              let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
        LinkInbox.shared.add(text)
      } else {
        LinkInbox.shared.add(url.absoluteString)
      }
    }
    NSApp.activate(ignoringOtherApps: true)
  }
}
