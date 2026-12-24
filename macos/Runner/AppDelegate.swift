import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    // The command line hides the window, which macOS can take for closing it.
    return MainFlutterWindow.commandLineArguments().isEmpty
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  @IBAction func showAboutPanel(_ sender: Any?) {
    NSApp.orderFrontStandardAboutPanel(options: [.credits: aboutCredits()])
  }

  /// Where the command that runs the application from a terminal is
  /// installed. /usr/local/bin is on the PATH of every macOS user.
  private static let commandLineToolPath = "/usr/local/bin/open-video-enhancer"

  /// Installs a command that starts the executable of this bundle with the
  /// arguments it is given, so that `open-video-enhancer -t vhs tape.mov`
  /// works in a terminal. Asks for an administrator password only when
  /// /usr/local/bin can not be written to.
  @IBAction func installCommandLineTool(_ sender: Any?) {
    guard let executable = Bundle.main.executablePath else {
      return
    }
    let bundle = Bundle.main.bundlePath
    if bundle.hasPrefix("/Volumes/") || bundle.contains("/AppTranslocation/") {
      showAlert(
        "Move Open Video Enhancer to Applications first",
        "The command would point to where the application runs from now, "
          + "which goes away. Drag the application to the Applications folder, "
          + "open it from there and choose Install Command Line Tool again.",
        style: .warning)
      return
    }
    let destination = AppDelegate.commandLineToolPath
    let launcher = "#!/bin/sh\n"
      + "# Runs Open Video Enhancer from the command line, see --help.\n"
      + "exec \(shellQuoted(executable)) \"$@\"\n"
    do {
      try installLauncher(launcher, at: destination)
    } catch CocoaError.userCancelled {
      return
    } catch {
      showAlert(
        "The command line tool could not be installed",
        error.localizedDescription,
        style: .warning)
      return
    }
    showAlert(
      "The command line tool is installed",
      "Run open-video-enhancer --help in a new terminal window to see how to "
        + "use it. If you move the application, install the command again.",
      style: .informational)
  }

  /// Writes [launcher] to [destination], directly when the user may write
  /// there and through an administrator prompt otherwise.
  private func installLauncher(_ launcher: String, at destination: String) throws {
    let fileManager = FileManager.default
    let directory = (destination as NSString).deletingLastPathComponent
    if fileManager.isWritableFile(atPath: directory) {
      try? fileManager.removeItem(atPath: destination)
      try launcher.write(toFile: destination, atomically: true, encoding: .utf8)
      try fileManager.setAttributes(
        [.posixPermissions: 0o755], ofItemAtPath: destination)
      return
    }
    let temporary = fileManager.temporaryDirectory
      .appendingPathComponent("open-video-enhancer-\(UUID().uuidString)")
    try launcher.write(to: temporary, atomically: true, encoding: .utf8)
    defer { try? fileManager.removeItem(at: temporary) }
    let command = "mkdir -p \(shellQuoted(directory)) && install -m 755 "
      + "\(shellQuoted(temporary.path)) \(shellQuoted(destination))"
    let source = "do shell script \"\(appleScriptEscaped(command))\" "
      + "with prompt \"Open Video Enhancer wants to install the "
      + "open-video-enhancer command.\" with administrator privileges"
    var error: NSDictionary?
    NSAppleScript(source: source)?.executeAndReturnError(&error)
    if let error = error {
      // -128 is the user cancelling the password prompt.
      if error[NSAppleScript.errorNumber] as? Int == -128 {
        throw CocoaError(.userCancelled)
      }
      throw NSError(
        domain: "OpenVideoEnhancer", code: 1,
        userInfo: [
          NSLocalizedDescriptionKey: error[NSAppleScript.errorMessage] as? String
            ?? "The administrator command failed."
        ])
    }
  }

  private func showAlert(_ message: String, _ information: String, style: NSAlert.Style) {
    let alert = NSAlert()
    alert.messageText = message
    alert.informativeText = information
    alert.alertStyle = style
    alert.runModal()
  }

  private func shellQuoted(_ text: String) -> String {
    return "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }

  private func appleScriptEscaped(_ text: String) -> String {
    return text
      .replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\"", with: "\\\"")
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
