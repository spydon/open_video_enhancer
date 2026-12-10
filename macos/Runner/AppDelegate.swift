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

  @IBAction func showAboutPanel(_ sender: Any?) {
    NSApp.orderFrontStandardAboutPanel(options: [.credits: aboutCredits()])
  }

  private func aboutCredits() -> NSAttributedString {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
      .foregroundColor: NSColor.labelColor,
      .paragraphStyle: paragraph,
    ]
    let credits = NSMutableAttributedString(
      string: "Made by Lukas Klingsbo (spydon)\n\n", attributes: attributes)
    let links = [
      ("Website", "https://openvideoenhancer.org"),
      ("Source code", "https://github.com/spydon/open_video_enhancer"),
    ]
    for (index, (title, url)) in links.enumerated() {
      if index > 0 {
        credits.append(NSAttributedString(string: "  ·  ", attributes: attributes))
      }
      var linkAttributes = attributes
      linkAttributes[.link] = URL(string: url)
      credits.append(NSAttributedString(string: title, attributes: linkAttributes))
    }
    return credits
  }
}
