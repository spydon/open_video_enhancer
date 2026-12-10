import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_video_enhancer/src/app_controller.dart';
import 'package:open_video_enhancer/src/app_preferences.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
import 'package:open_video_enhancer/src/file_dialogs.dart';
import 'package:open_video_enhancer/src/ui/about.dart';
import 'package:open_video_enhancer/src/ui/preview_pane.dart';
import 'package:open_video_enhancer/src/ui/settings_panel.dart';
import 'package:open_video_enhancer/src/ui/start_views.dart';
import 'package:open_video_enhancer/src/ui/status_bars.dart';
import 'package:open_video_enhancer/src/ui/timeline_bar.dart';
import 'package:open_video_enhancer/src/ui/top_bar.dart';
import 'package:open_video_enhancer/src/ui/update_bar.dart';
import 'package:open_video_enhancer/src/update_check.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;

/// The single window of the application.
class HomePage extends StatelessWidget {
  const HomePage({
    required this.controller,
    required this.dialogs,
    required this.preferences,
    this.updateChecker,
    this.version = _packageVersion,
    super.key,
  });

  final AppController controller;
  final FileDialogs dialogs;
  final AppPreferences preferences;
  final UpdateChecker? updateChecker;

  /// The version of the application that the about dialog shows.
  final Future<String> Function() version;

  static Future<String> _packageVersion() async =>
      (await PackageInfo.fromPlatform()).version;

  Future<void> _about(BuildContext context) async {
    final version = await this.version();
    if (context.mounted) {
      showAbout(context, version: version, onOpenPage: dialogs.openPage);
    }
  }

  Future<void> _open() async {
    final path = await dialogs.pickMovie();
    if (path != null) {
      await controller.openVideo(path);
    }
  }

  Future<void> _export() async {
    final source = controller.sourcePath;
    if (source == null) {
      return;
    }
    final extension = controller.settings.codec.fileExtension;
    final path = await dialogs.pickSaveLocation(
      suggestedName:
          '${p.basenameWithoutExtension(source)} enhanced.$extension',
      directory: p.dirname(source),
    );
    if (path != null) {
      await controller.exportTo(
        p.extension(path).isEmpty ? '$path.$extension' : path,
      );
    }
  }

  void _locateTools({String? directory}) {
    final tools = FfmpegTools.locate(preferredDirectory: directory);
    if (tools != null) {
      if (directory != null) {
        preferences.ffmpegDirectory = directory;
      }
      controller.useTools(tools);
    }
  }

  Future<void> _chooseToolsDirectory() async {
    final directory = await dialogs.pickDirectory();
    if (directory != null) {
      _locateTools(directory: directory);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final error = controller.errorMessage;
        return Scaffold(
          body: DropTarget(
            enable: controller.hasTools,
            onDragDone: (details) {
              if (details.files.firstOrNull case final file?) {
                controller.openVideo(file.path);
              }
            },
            child: Column(
              children: [
                TopBar(
                  controller: controller,
                  onOpen: _open,
                  onExport: _export,
                  onAbout: () => _about(context),
                ),
                if (updateChecker case final checker?)
                  UpdateBar(
                    checker: checker,
                    onDownload: () =>
                        dialogs.openPage(UpdateChecker.downloadPage),
                  ),
                Expanded(
                  child: !controller.hasTools
                      ? MissingToolsView(
                          onRetry: _locateTools,
                          onChooseDirectory: _chooseToolsDirectory,
                          bundledFailed: FfmpegTools.hasBundledFfmpeg(),
                        )
                      : controller.sourcePath == null
                      ? WelcomeView(onOpen: _open)
                      : _Workspace(controller: controller),
                ),
                if (error != null)
                  ErrorBar(message: error, onDismiss: controller.dismissError),
                ExportBar(
                  export: controller.export,
                  onCancel: controller.cancelExport,
                  onReveal: dialogs.reveal,
                  onDismiss: controller.dismissExport,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Workspace extends StatelessWidget {
  const _Workspace({required this.controller});

  static const _settingsWidth = 400.0;

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            children: [
              Expanded(child: PreviewPane(controller: controller)),
              if (controller.analysis != null)
                TimelineBar(controller: controller),
            ],
          ),
        ),
        const VerticalDivider(width: 1),
        SizedBox(
          width: _settingsWidth,
          child: SettingsPanel(controller: controller),
        ),
      ],
    );
  }
}
