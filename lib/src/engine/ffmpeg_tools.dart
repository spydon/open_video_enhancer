import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

/// The locations of the ffmpeg and ffprobe executables, and of the `vspipe`
/// of VapourSynth when it is bundled with them.
class FfmpegTools {
  FfmpegTools({
    required this.ffmpeg,
    required this.ffprobe,
    this.vspipe,
    this._filters,
    bool? motionCompensation,
  }) : knownMotionCompensation = motionCompensation;

  final String ffmpeg;
  final String ffprobe;

  /// The wrapper that runs the bundled `vspipe`, null when there is none
  /// next to [ffmpeg].
  final String? vspipe;

  Set<String>? _filters;
  Future<bool>? _motionCompensation;

  /// The answer of [motionCompensation] once it is known.
  bool? knownMotionCompensation;

  /// How long VapourSynth may take to start for [motionCompensation], which
  /// includes the first launch after installation.
  static const vapourSynthTimeout = Duration(seconds: 30);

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

  /// Whether [vspipe] starts and has the plugins for motion compensated
  /// noise removal, asked from VapourSynth the first time it is needed.
  /// The plugins need macOS 15 or newer on Apple Silicon.
  Future<bool> get motionCompensation async {
    if (knownMotionCompensation case final known?) {
      return known;
    }
    final vspipe = this.vspipe;
    return knownMotionCompensation = await (_motionCompensation ??=
        vspipe == null ? Future.value(false) : probeVapourSynth(vspipe));
  }

  /// Where the bundled `vspipe` wrapper lies relative to the directory of
  /// ffmpeg: `Contents/Resources` next to `Contents/Helpers` in the
  /// application bundle, and `vendor/Resources` next to `vendor/Helpers`.
  static String vspipeNextTo(String toolsDirectory) => p.normalize(
    p.join(toolsDirectory, '..', 'Resources', 'vapoursynth', 'vspipe'),
  );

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
        final vspipe = vspipeNextTo(directory);
        return FfmpegTools(
          ffmpeg: ffmpeg,
          ffprobe: ffprobe,
          vspipe: File(vspipe).existsSync() ? vspipe : null,
        );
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

  /// Runs a script with [vspipe] that loads every plugin the motion
  /// compensated noise removal uses. Gives up after [timeout].
  static Future<bool> probeVapourSynth(
    String vspipe, {
    Duration timeout = vapourSynthTimeout,
  }) async {
    final directory = await Directory.systemTemp.createTemp('vapoursynth');
    try {
      final script = File(p.join(directory.path, 'probe.vpy'))
        ..writeAsStringSync(_probeScript);
      final process = await Process.start(vspipe, ['--info', script.path]);
      unawaited(process.stdout.drain<void>());
      unawaited(process.stderr.drain<void>());
      final exitCode = await process.exitCode.timeout(
        timeout,
        onTimeout: () {
          process.kill(ProcessSignal.sigkill);
          return -1;
        },
      );
      return exitCode == 0;
    } on ProcessException {
      return false;
    } finally {
      await directory.delete(recursive: true);
    }
  }

  static const _probeScript = '''
import vapoursynth as vs

core = vs.core
core.bs.VideoSource
clip = core.std.BlankClip(width=64, height=64, format=vs.YUV420P8, length=4)
search = core.mv.Super(clip)
backward = core.mv.Analyse(search, isb=True)
forward = core.mv.Analyse(search, isb=False)
core.mv.Degrain1(clip, search, backward, forward).set_output()
''';
}
