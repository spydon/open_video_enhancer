import 'dart:io';
import 'dart:typed_data';

import 'package:open_video_enhancer/src/engine/command_builder_for.dart';
import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_runner.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
import 'package:open_video_enhancer/src/engine/output_file.dart';
import 'package:open_video_enhancer/src/engine/video_analyzer.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';
import 'package:open_video_enhancer/src/settings_choice.dart';
import 'package:path/path.dart' as p;

/// The same frame of a movie untouched and enhanced, as JPEG pictures.
class ComparedFrame {
  const ComparedFrame({
    required this.time,
    required this.before,
    required this.after,
  });

  final Duration time;
  final Uint8List before;
  final Uint8List after;
}

/// What a movie looks like with [settings].
class MoviePreview {
  const MoviePreview({
    required this.info,
    required this.settings,
    required this.frames,
  });

  final VideoInfo info;
  final EnhanceSettings settings;
  final List<ComparedFrame> frames;
}

/// Renders frames of movies for programs that want to see what settings do,
/// without the window.
class MoviePreviews {
  MoviePreviews(this._tools, {required this._presets});

  final FfmpegTools _tools;
  final List<SavedPreset> Function() _presets;

  /// The most frames in one preview.
  static const maximumFrames = 4;

  /// The longest side of a picture. AI models see larger ones reduced.
  static const _longestSide = 1280;

  /// Where a movie is looked at when nothing else is asked for.
  static const _defaultSpots = [0.25, 0.5, 0.75];

  /// The movie that was measured last, because settings are usually tried
  /// several times on the same one.
  ({String path, DateTime modified, VideoAnalysis analysis})? _measured;

  /// Renders the movie at [path] at [times], or at a few spots across it.
  ///
  /// Throws a [FormatException] when the movie can not be read or a time or
  /// a setting is not possible.
  Future<MoviePreview> render(
    String path, {
    SettingsChoice choice = const SettingsChoice(),
    List<Duration>? times,
  }) async {
    if (times != null && (times.isEmpty || times.length > maximumFrames)) {
      throw const FormatException('times takes 1 to $maximumFrames times.');
    }
    final choose = choice.resolve(
      saved: _presets(),
      motionCompensation: await _tools.motionCompensation,
    );
    final analysis = await _measure(path);
    final duration = analysis.info.duration;
    for (final time in times ?? const <Duration>[]) {
      if (time.isNegative || (duration > Duration.zero && time >= duration)) {
        throw FormatException(
          '${time.inMilliseconds / 1000} seconds is not inside the movie, '
          'which is ${duration.inMilliseconds / 1000} seconds long.',
        );
      }
    }
    final settings = choose(analysis);
    final directory = Directory.systemTemp.createTempSync('movie_preview');
    try {
      final builder = await _tools.commandBuilder(
        analysis,
        settings,
        temporaryDirectory: directory.path,
      );
      final runner = FfmpegRunner(_tools);
      final frames = <ComparedFrame>[];
      for (final time in times ?? _spots(analysis)) {
        String file(String name) =>
            p.join(directory.path, '${name}_${frames.length}');
        final before = '${file('before')}.png';
        final after = '${file('after')}.png';
        final run = await runner.run(
          builder.previewFramePlan(
            position: time,
            beforePath: before,
            afterPath: after,
          ),
        );
        await run.done;
        frames.add(
          ComparedFrame(
            time: time,
            before: await _jpeg(before, '${file('before')}.jpg'),
            after: await _jpeg(after, '${file('after')}.jpg'),
          ),
        );
      }
      return MoviePreview(
        info: analysis.info,
        settings: settings,
        frames: frames,
      );
    } finally {
      deleteQuietly(directory);
    }
  }

  Future<VideoAnalysis> _measure(String path) async {
    final modified = FileStat.statSync(path).modified;
    if (_measured case final measured?
        when measured.path == path && measured.modified == modified) {
      return measured.analysis;
    }
    final VideoAnalysis analysis;
    try {
      analysis = await VideoAnalyzer(_tools).analyze(path);
    } on Exception catch (error) {
      throw FormatException('Could not open $path. $error');
    }
    _measured = (path: path, modified: modified, analysis: analysis);
    return analysis;
  }

  /// A few spots across the movie that are not on a blue screen, which the
  /// export leaves out.
  static List<Duration> _spots(VideoAnalysis analysis) {
    final duration = analysis.info.duration;
    final spots = {
      for (final spot in _defaultSpots)
        analysis.blueScreens
                .where(
                  (blue) =>
                      duration * spot >= blue.start &&
                      duration * spot < blue.end &&
                      blue.end < duration,
                )
                .firstOrNull
                ?.end ??
            duration * spot,
    };
    return spots.toList();
  }

  Future<Uint8List> _jpeg(String picture, String output) async {
    const side = _longestSide;
    final result = await Process.run(_tools.ffmpeg, [
      ...['-v', 'error', '-i', picture],
      '-vf',
      "scale='min(iw,$side)':'min(ih,$side)':"
          'force_original_aspect_ratio=decrease:flags=lanczos',
      ...['-q:v', '3', output],
    ]);
    if (result.exitCode != 0) {
      throw FfmpegException(result.exitCode, '${result.stderr}');
    }
    return File(output).readAsBytes();
  }
}
