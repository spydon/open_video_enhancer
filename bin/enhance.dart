import 'dart:io';

import 'package:open_video_enhancer/src/command_line.dart';

/// Enhances a movie from the command line with the same pipeline as the app,
/// like the app itself does when it is started with arguments.
Future<void> main(List<String> arguments) async {
  exitCode = await runCommandLine(arguments);
}
