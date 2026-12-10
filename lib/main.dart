import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:open_video_enhancer/src/app.dart';
import 'package:open_video_enhancer/src/app_controller.dart';
import 'package:open_video_enhancer/src/app_preferences.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
import 'package:open_video_enhancer/src/update_check.dart';

const _distributedByMicrosoftStore = bool.fromEnvironment(
  'OPEN_VIDEO_ENHANCER_MICROSOFT_STORE',
);

void main() {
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
      updateChecker: _distributedByMicrosoftStore
          ? null
          : UpdateChecker.ofThisApplication(),
    ),
  );
}
