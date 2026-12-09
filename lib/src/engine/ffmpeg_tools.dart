import 'dart:io';

import 'package:path/path.dart' as p;

/// The locations of the ffmpeg and ffprobe executables.
class FfmpegTools {
  FfmpegTools({required this.ffmpeg, required this.ffprobe, this._filters});

  final String ffmpeg;
  final String ffprobe;

  Set<String>? _filters;

  /// The environment variable that names a directory with ffmpeg and
  /// ffprobe, as set up by `tool/fetch_tools.sh`.
  static const environmentVariable = 'OPEN_VIDEO_ENHANCER_TOOLS';

  /// The directories that are searched after the application bundle and
  /// before `PATH`. Applications started from Finder do not inherit the
  /// `PATH` of the shell, so the usual Homebrew and MacPorts locations are
  /// listed explicitly. The `ffmpeg-full` formula comes first because it
  /// includes optional filters such as the two pass stabilizer.
  static const commonDirectories = [
    '/opt/homebrew/opt/ffmpeg-full/bin',
    '/usr/local/opt/ffmpeg-full/bin',
    '/opt/homebrew/bin',
    '/usr/local/bin',
    '/opt/local/bin',
    '/usr/bin',
  ];

  /// The names of the filters this ffmpeg was built with, asked from ffmpeg
  /// the first time they are needed.
  Set<String> get filters => _filters ??= _probeFilters();

  bool hasFilters(Iterable<String> names) => filters.containsAll(names);

  /// The `Contents/Helpers` directory of the application bundle that
  /// [executable] belongs to, or null when it is not inside a bundle.
  static String? bundledDirectory(String executable) {
    final macOS = p.dirname(executable);
    final contents = p.dirname(macOS);
    if (p.basename(macOS) != 'MacOS' ||
        p.basename(contents) != 'Contents' ||
        !p.basename(p.dirname(contents)).endsWith('.app')) {
      return null;
    }
    return p.join(contents, 'Helpers');
  }

  /// The directories [locate] searches, in order.
  static List<String> searchDirectories({
    String? preferredDirectory,
    Map<String, String>? environment,
    String? executable,
  }) {
    final variables = environment ?? Platform.environment;
    final path = variables['PATH'] ?? '';
    return [
      ?preferredDirectory,
      ?variables[environmentVariable],
      ?bundledDirectory(executable ?? Platform.resolvedExecutable),
      ...commonDirectories,
      ...path.split(':').where((directory) => directory.isNotEmpty),
    ];
  }

  /// Finds ffmpeg and ffprobe, preferring [preferredDirectory] when given.
  /// A directory only counts when its ffmpeg actually runs, which skips a
  /// bundled build for another processor.
  static FfmpegTools? locate({
    String? preferredDirectory,
    Map<String, String>? environment,
    String? executable,
    bool Function(String ffmpeg) runs = _runs,
  }) {
    final directories = searchDirectories(
      preferredDirectory: preferredDirectory,
      environment: environment,
      executable: executable,
    );
    for (final directory in directories) {
      final ffmpeg = p.join(directory, 'ffmpeg');
      final ffprobe = p.join(directory, 'ffprobe');
      if (File(ffmpeg).existsSync() &&
          File(ffprobe).existsSync() &&
          runs(ffmpeg)) {
        return FfmpegTools(ffmpeg: ffmpeg, ffprobe: ffprobe);
      }
    }
    return null;
  }

  static bool _runs(String ffmpeg) {
    try {
      return Process.runSync(ffmpeg, ['-hide_banner', '-version']).exitCode ==
          0;
    } on ProcessException {
      return false;
    }
  }

  /// Reads the filter names from the table that `ffmpeg -filters` prints,
  /// where every row starts with flags followed by the name.
  static Set<String> parseFilterList(String output) => {
    for (final line in output.split('\n'))
      if (RegExp(r'^\s*[TSC.]{2,3}\s+(\w+)\s+\S+->\S+').firstMatch(line)
          case final match?)
        match[1]!,
  };

  Set<String> _probeFilters() {
    try {
      final result = Process.runSync(ffmpeg, ['-hide_banner', '-filters']);
      return result.exitCode == 0
          ? parseFilterList('${result.stdout}')
          : const {};
    } on ProcessException {
      return const {};
    }
  }
}
