import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_video_enhancer/src/app_controller.dart';
import 'package:open_video_enhancer/src/app_preferences.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
import 'package:open_video_enhancer/src/file_dialogs.dart';
import 'package:open_video_enhancer/src/ui/about.dart';
import 'package:open_video_enhancer/src/ui/export_movies_dialog.dart';
import 'package:open_video_enhancer/src/ui/l10n.dart';
import 'package:open_video_enhancer/src/ui/preview_pane.dart';
import 'package:open_video_enhancer/src/ui/queue_view.dart';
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
class HomePage extends StatefulWidget {
  const HomePage({
    required this.controller,
    required this.dialogs,
    required this.preferences,
    this.updateChecker,
    this.language,
    this.onLanguageChanged,
    this.version = _packageVersion,
    super.key,
  });

  final AppController controller;
  final FileDialogs dialogs;
  final AppPreferences preferences;
  final UpdateChecker? updateChecker;

  /// The language picked for the window, null when it follows the system.
  final String? language;

  /// Picks the language of the window, null to follow the system.
  final ValueChanged<String?>? onLanguageChanged;

  /// The version of the application that the about dialog shows.
  final Future<String> Function() version;

  static Future<String> _packageVersion() async =>
      (await PackageInfo.fromPlatform()).version;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  AppController get controller => widget.controller;

  FileDialogs get dialogs => widget.dialogs;

  AppPreferences get preferences => widget.preferences;

  /// Whether the queue is shown instead of the open movie.
  var _showsQueue = false;

  @override
  void initState() {
    super.initState();
    controller.onMoviesQueued = _showQueuedMovies;
  }

  @override
  void dispose() {
    controller.onMoviesQueued = null;
    super.dispose();
  }

  /// Shows the movies that another program added, unless that would take
  /// away a movie that someone is working on.
  void _showQueuedMovies() {
    if (controller.sourcePath == null) {
      setState(() => _showsQueue = true);
    }
  }

  Future<void> _about(BuildContext context) async {
    final version = await widget.version();
    if (context.mounted) {
      showAbout(context, version: version, onOpenPage: dialogs.openPage);
    }
  }

  Future<void> _open() async {
    final paths = await dialogs.pickMovies(label: context.l10n.fileTypeMovies);
    await _openVideos(paths);
  }

  Future<void> _openVideos(List<String> paths) async {
    if (paths.isEmpty || !mounted) {
      return;
    }
    if (_showsQueue) {
      setState(() => _showsQueue = false);
    }
    await controller.openVideos(paths);
  }

  Future<void> _export() async {
    final source = controller.sourcePath;
    if (source == null) {
      return;
    }
    final extension = controller.settings.codec.fileExtension;
    if (controller.movies.length > 1) {
      await _exportMovies(extension);
      return;
    }
    final path = await dialogs.pickSaveLocation(
      suggestedName:
          '${context.l10n.exportFileName(p.basenameWithoutExtension(source))}'
          '.$extension',
      directory: p.dirname(source),
    );
    if (path == null || !mounted) {
      return;
    }
    if (controller.queue.items.isEmpty) {
      _showsQueue = false;
    }
    await controller.exportTo(movieFileName(path, extension));
  }

  Future<void> _exportMovies(String extension) async {
    final export = await showDialog<MoviesExport>(
      context: context,
      builder: (context) => ExportMoviesDialog(
        movies: controller.movies,
        extension: extension,
        onPickDirectory: dialogs.pickDirectory,
      ),
    );
    if (export == null || !mounted) {
      return;
    }
    setState(() => _showsQueue = true);
    await controller.exportMovies(
      export.movies,
      directory: export.directory,
      suffix: export.suffix,
    );
  }

  void _locateTools({String? directory}) {
    final tools = FfmpegTools.locate(preferredDirectory: directory);
    if (tools == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.toolsNotFound)));
      return;
    }
    if (directory != null) {
      preferences.ffmpegDirectory = directory;
    }
    controller.useTools(tools);
  }

  Future<void> _chooseToolsDirectory() async {
    final directory = await dialogs.pickDirectory();
    if (directory != null && mounted) {
      _locateTools(directory: directory);
    }
  }

  /// Ctrl+Z and Ctrl+Shift+Z or Ctrl+Y undo and redo a change of the
  /// settings, with Cmd instead of Ctrl on macOS.
  Map<ShortcutActivator, VoidCallback> get _undoShortcuts {
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    return {
      SingleActivator(LogicalKeyboardKey.keyZ, control: !mac, meta: mac):
          controller.undo,
      SingleActivator(
        LogicalKeyboardKey.keyZ,
        control: !mac,
        meta: mac,
        shift: true,
      ): controller.redo,
      if (!mac)
        const SingleActivator(LogicalKeyboardKey.keyY, control: true):
            controller.redo,
    };
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final error = controller.error;
        final queue = controller.queue;
        final hasQueue = queue.items.isNotEmpty;
        final showsQueue = _showsQueue && hasQueue;
        final pending = queue.items
            .where((item) => !item.status.isFinished)
            .length;
        return CallbackShortcuts(
          bindings: _undoShortcuts,
          child: Focus(
            autofocus: true,
            child: Scaffold(
              body: DropTarget(
                enable: controller.hasTools,
                onDragDone: (details) =>
                    _openVideos([for (final file in details.files) file.path]),
                child: Column(
                  children: [
                    TopBar(
                      controller: controller,
                      onOpen: _open,
                      onExport: _export,
                      onAbout: () => _about(context),
                      language: widget.language,
                      onLanguageChanged: (language) =>
                          widget.onLanguageChanged?.call(language),
                    ),
                    if (widget.updateChecker case final checker?)
                      UpdateBar(
                        checker: checker,
                        onDownload: () =>
                            dialogs.openPage(UpdateChecker.downloadPage),
                      ),
                    Expanded(
                      child: Row(
                        children: [
                          if (hasQueue) ...[
                            NavigationRail(
                              selectedIndex: showsQueue ? 1 : 0,
                              labelType: NavigationRailLabelType.all,
                              onDestinationSelected: (index) =>
                                  setState(() => _showsQueue = index == 1),
                              destinations: [
                                NavigationRailDestination(
                                  icon: const Icon(Icons.tune),
                                  label: Text(context.l10n.navEnhance),
                                ),
                                NavigationRailDestination(
                                  icon: Badge(
                                    isLabelVisible: pending > 0,
                                    label: Text('$pending'),
                                    child: const Icon(Icons.queue_outlined),
                                  ),
                                  selectedIcon: Badge(
                                    isLabelVisible: pending > 0,
                                    label: Text('$pending'),
                                    child: const Icon(Icons.queue),
                                  ),
                                  label: Text(context.l10n.navQueue),
                                ),
                              ],
                            ),
                            const VerticalDivider(width: 1),
                          ],
                          Expanded(
                            child: showsQueue
                                ? QueueView(
                                    queue: queue,
                                    onReveal: dialogs.reveal,
                                  )
                                : _Editor(
                                    controller: controller,
                                    dialogs: dialogs,
                                    onOpen: _open,
                                    onLocateTools: _locateTools,
                                    onChooseToolsDirectory:
                                        _chooseToolsDirectory,
                                  ),
                          ),
                        ],
                      ),
                    ),
                    if (error != null)
                      ErrorBar(
                        message: describeError(context.l10n, error),
                        onDismiss: controller.dismissError,
                      ),
                    if (!showsQueue)
                      ExportBar(
                        export: controller.export,
                        onCancel: controller.cancelExport,
                        onReveal: dialogs.reveal,
                        onDismiss: controller.dismissExport,
                        onPause: queue.canPause ? controller.pauseExport : null,
                        onResume: controller.resumeExport,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The open movie, or what to do while there is none.
class _Editor extends StatelessWidget {
  const _Editor({
    required this.controller,
    required this.dialogs,
    required this.onOpen,
    required this.onLocateTools,
    required this.onChooseToolsDirectory,
  });

  final AppController controller;
  final FileDialogs dialogs;
  final VoidCallback onOpen;
  final VoidCallback onLocateTools;
  final VoidCallback onChooseToolsDirectory;

  @override
  Widget build(BuildContext context) {
    return !controller.hasTools
        ? MissingToolsView(
            onRetry: onLocateTools,
            onChooseDirectory: onChooseToolsDirectory,
            bundledFailed: FfmpegTools.hasBundledFfmpeg(),
          )
        : controller.sourcePath == null
        ? WelcomeView(onOpen: onOpen)
        : _Workspace(
            controller: controller,
            onPickLut: () => dialogs.pickLut(label: context.l10n.fileTypeLuts),
          );
  }
}

class _Workspace extends StatelessWidget {
  const _Workspace({required this.controller, required this.onPickLut});

  static const _settingsWidth = 400.0;

  final AppController controller;
  final Future<String?> Function() onPickLut;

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
          // What is measured decides about the settings, so they can only be
          // changed afterwards.
          child: ExcludeFocus(
            excluding: controller.isAnalyzing,
            child: IgnorePointer(
              ignoring: controller.isAnalyzing,
              child: AnimatedOpacity(
                opacity: controller.isAnalyzing ? 0.5 : 1,
                duration: const Duration(milliseconds: 200),
                child: SettingsPanel(
                  controller: controller,
                  onPickLut: onPickLut,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
