import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let project = FlutterDartProject()
    let arguments = MainFlutterWindow.commandLineArguments()
    project.dartEntrypointArguments = arguments
    let flutterViewController = FlutterViewController(project: project)
    self.contentViewController = flutterViewController
    self.minSize = NSSize(width: 1100, height: 680)
    self.setContentSize(NSSize(width: 1440, height: 900))
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
    self.title = "Open Video Enhancer"

    if !arguments.isEmpty {
      // Started from a terminal with arguments: the movie is enhanced
      // without a window or a Dock icon, and the Dart side exits when done.
      NSApp.setActivationPolicy(.prohibited)
      DispatchQueue.main.async { self.orderOut(nil) }
    }
  }

  /// The arguments given on the command line, without the ones macOS and
  /// Xcode add when they launch the application.
  private static func commandLineArguments() -> [String] {
    var arguments: [String] = []
    var iterator = CommandLine.arguments.dropFirst().makeIterator()
    while let argument = iterator.next() {
      if argument.hasPrefix("-psn_") {
        continue
      }
      if argument.hasPrefix("-NS") || argument.hasPrefix("-Apple") {
        _ = iterator.next()
        continue
      }
      arguments.append(argument)
    }
    return arguments
  }
}
