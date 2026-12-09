import 'dart:io';

import 'package:file_selector/file_selector.dart';

/// The native dialogs the application opens.
class FileDialogs {
  const FileDialogs();

  static const _movies = XTypeGroup(
    label: 'Movies',
    uniformTypeIdentifiers: ['public.movie'],
    extensions: ['mp4', 'mov', 'm4v', 'avi', 'mkv', 'mpg', 'mpeg', 'dv', 'mts'],
  );

  Future<String?> pickMovie() async {
    final file = await openFile(acceptedTypeGroups: const [_movies]);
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

  /// Shows [path] in Finder.
  Future<void> reveal(String path) => Process.run('open', ['-R', path]);
}
