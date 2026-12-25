import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:open_video_enhancer/src/app.dart';
import 'package:open_video_enhancer/src/app_controller.dart';
import 'package:open_video_enhancer/src/app_preferences.dart';
import 'package:open_video_enhancer/src/bundled_licenses.dart';
import 'package:open_video_enhancer/src/command_line.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
import 'package:open_video_enhancer/src/update_check.dart';
import 'package:open_video_enhancer/src/window_mailbox.dart';
import 'package:open_video_enhancer/src/window_requests.dart';
import 'package:package_info_plus/package_info_plus.dart';

const _distributedByMicrosoftStore = bool.fromEnvironment(
  'OPEN_VIDEO_ENHANCER_MICROSOFT_STORE',
);

/// Whether a store or a package manager updates the application, so that it
/// should not point to the GitHub release itself.
bool get _updatedByPackageManager {
  final environment = Platform.environment;
  return _distributedByMicrosoftStore ||
      environment.containsKey('FLATPAK_ID') ||
      environment.containsKey('SNAP');
}

Future<void> main(List<String> arguments) async {
  if (arguments.isNotEmpty) {
    // Started from a terminal with a movie or options: enhance without a
    // window, the runners do not open one when there are arguments.
    final code = await runCommandLine(
      arguments,
      version: () async {
        WidgetsFlutterBinding.ensureInitialized();
        return (await PackageInfo.fromPlatform()).version;
      },
    );
    await (stdout.flush(), stderr.flush()).wait;
    exit(code);
  }
  BundledLicenses.register();
  final preferences = AppPreferences.standard();
  final tools = FfmpegTools.locate(
    preferredDirectory: preferences.ffmpegDirectory,
  );
  final workDirectory = Directory.systemTemp.createTempSync(
    'open_video_enhancer',
  );
  final controller = AppController.withTools(
    tools,
    workDirectory,
    preferences: preferences,
  );
  WindowListener(
    WindowMailbox.standard(),
    WindowRequests(controller).answer,
  ).start();
  runApp(
    OpenVideoEnhancerApp(
      controller: controller,
      preferences: preferences,
      updateChecker: _updatedByPackageManager
          ? null
          : UpdateChecker.ofThisApplication(),
    ),
  );
}
