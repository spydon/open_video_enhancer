import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;

/// [path] with the [extension] of a movie, unless it has the one of a movie
/// already. The dialog did not ask about replacing a file whose name only
/// comes about here, so such a name is numbered instead.
String movieFileName(String path, String extension) {
  const containers = {'.mp4', '.m4v', '.mov', '.mkv'};
  if (containers.contains(p.extension(path).toLowerCase())) {
    return path;
  }
  var name = '$path.$extension';
  for (var number = 2; File(name).existsSync(); number++) {
    name = '$path $number.$extension';
  }
  return name;
}

/// Where the movie at [source] is exported to in [directory], with [suffix]
/// added to its name. The name is numbered when [isTaken] says so, so that no
/// movie is replaced.
String exportPath(
  String source, {
  required String directory,
  required String suffix,
  required String extension,
  required bool Function(String path) isTaken,
}) {
  final name = '${p.basenameWithoutExtension(source)}$suffix';
  var path = p.join(directory, '$name.$extension');
  for (var number = 2; isTaken(path); number++) {
    path = p.join(directory, '$name $number.$extension');
  }
  return path;
}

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
    uniformTypeIdentifiers: const ['public.movie'],
    extensions: [
      for (final extension in _movieExtensions) ...[
        extension,
        extension.toUpperCase(),
      ],
    ],
  );

  /// The 3D LUTs the dialog for the custom filter offers.
  static const luts = XTypeGroup(extensions: ['cube', 'CUBE']);

  /// Asks for a 3D LUT, offered as [label] in the list of file types.
  Future<String?> pickLut({required String label}) async {
    final file = await openFile(acceptedTypeGroups: [_labeled(luts, label)]);
    return file?.path;
  }

  /// Asks for one or more movies, offered as [label] in the list of file
  /// types. Returns nothing when the dialog is cancelled.
  Future<List<String>> pickMovies({required String label}) async {
    final files = await openFiles(
      acceptedTypeGroups: [_labeled(movies, label)],
    );
    return [for (final file in files) file.path];
  }

  static XTypeGroup _labeled(XTypeGroup group, String label) => XTypeGroup(
    label: label,
    extensions: group.extensions,
    uniformTypeIdentifiers: group.uniformTypeIdentifiers,
  );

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
