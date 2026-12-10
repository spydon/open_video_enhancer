import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:open_video_enhancer/src/app.dart';
import 'package:open_video_enhancer/src/app_controller.dart';
import 'package:open_video_enhancer/src/app_preferences.dart';
import 'package:open_video_enhancer/src/bundled_licenses.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
import 'package:open_video_enhancer/src/update_check.dart';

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

void main() {
  BundledLicenses.register();
  final preferences = AppPreferences.standard();
  final tools = FfmpegTools.locate(
    preferredDirectory: preferences.ffmpegDirectory,
  );
  final workDirectory = Directory.systemTemp.createTempSync(
    'open_video_enhancer',
  );
  runApp(
    OpenVideoEnhancerApp(
      controller: AppController.withTools(
        tools,
        workDirectory,
        preferences: preferences,
      ),
      preferences: preferences,
      updateChecker: _updatedByPackageManager
          ? null
          : UpdateChecker.ofThisApplication(),
    ),
  );
}
