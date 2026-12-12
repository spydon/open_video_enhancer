import 'dart:io';

import 'package:file_selector/file_selector.dart';

/// The native dialogs the application opens.
class FileDialogs {
  const FileDialogs();

  static const _movieExtensions = [
    'mp4',
    'mov',
    'm4v',
    'avi',
    'mkv',
    'mpg',
    'mpeg',
    'dv',
    'mts',
  ];

  /// The movies the open dialog offers. Linux matches extensions with case
  /// sensitive patterns, so the upper case spelling that cameras often write,
  /// such as MP4 and MTS, is listed as well.
  static final movies = XTypeGroup(
    label: 'Movies',
    uniformTypeIdentifiers: const ['public.movie'],
    extensions: [
      for (final extension in _movieExtensions) ...[
        extension,
        extension.toUpperCase(),
      ],
    ],
  );

  /// The 3D LUTs the dialog for the custom filter offers.
  static const luts = XTypeGroup(
    label: '3D LUTs',
    extensions: ['cube', 'CUBE'],
  );

  Future<String?> pickLut() async {
    final file = await openFile(acceptedTypeGroups: [luts]);
    return file?.path;
  }

  Future<String?> pickMovie() async {
    final file = await openFile(acceptedTypeGroups: [movies]);
    return file?.path;
  }

  Future<String?> pickSaveLocation({
    required String suggestedName,
    String? directory,
  }) async {
    final location = await getSaveLocation(
      suggestedName: suggestedName,
      initialDirectory: directory,
    );
    return location?.path;
  }

  Future<String?> pickDirectory() => getDirectoryPath();

  /// The label of the action that calls [reveal].
  static String get revealLabel => switch (Platform.operatingSystem) {
    'macos' => 'Show in Finder',
    'windows' => 'Show in Explorer',
    _ => 'Show in folder',
  };

  /// Shows [path] in the file manager.
  Future<void> reveal(String path) => switch (Platform.operatingSystem) {
    'macos' => Process.run('open', ['-R', path]),
    'windows' => Process.run('explorer.exe', ['/select,', path]),
    _ => Process.run('xdg-open', [File(path).parent.path]),
  };

  /// Opens [page] in the browser.
  Future<void> openPage(Uri page) => switch (Platform.operatingSystem) {
    'macos' => Process.run('open', ['$page']),
    'windows' => Process.run('rundll32', [
      'url.dll,FileProtocolHandler',
      '$page',
    ]),
    _ => Process.run('xdg-open', ['$page']),
  };
}
