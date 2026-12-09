@Tags(['ffmpeg', 'vapoursynth'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_command_builder.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_plan.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_runner.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
import 'package:open_video_enhancer/src/engine/video_analyzer.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Runs the motion compensated noise removal through the bundled VapourSynth
/// on a synthetic movie: a white square that moves 4 pixels per frame across
/// a flat gray background, buried in strong noise that changes every frame.
void main() {
  final tools = FfmpegTools.locate();
  final vspipe = tools?.vspipe;
  if (tools == null || vspipe == null) {
    test(
      'needs VapourSynth',
      () {},
      skip:
          'The vspipe wrapper of the bundled tools was not found. Run '
          'tool/fetch_tools.sh and set ${FfmpegTools.environmentVariable} '
          'to the vendor/Helpers directory.',
    );
    return;
  }

  const width = 320;
  const height = 240;
  const frames = 75;
  const square = 64;
  const squareTop = 88;
  const speed = 4;
  const startX = 40;

  final analyzer = VideoAnalyzer(tools);
  final runner = FfmpegRunner(tools);
  late Directory directory;
  late VideoAnalysis analysis;

  const settings = EnhanceSettings(
    removeDuplicateFrames: false,
    denoise: 90,
    denoiseQuality: DenoiseQuality.motion,
    quality: 100,
  );

  FfmpegCommandBuilder builder(
    EnhanceSettings settings, {
    TimeRange range = const TimeRange(),
  }) => FfmpegCommandBuilder(
    analysis: analysis,
    settings: settings,
    range: range,
    vspipe: vspipe,
    temporaryDirectory: directory.path,
  );

  Future<void> run(FfmpegPlan plan) async {
    final run = await runner.run(plan);
    await run.done;
    for (final path in [...plan.temporaryFiles, ...plan.preparedFiles.keys]) {
      expect(File(path).existsSync(), isFalse, reason: path);
    }
  }

  /// The luma of every frame of [path], one byte per pixel.
  Future<List<Uint8List>> lumaFrames(String path) async {
    final result = await Process.run(tools.ffmpeg, [
      '-v',
      'error',
      '-i',
      path,
      '-map',
      '0:v:0',
      '-f',
      'rawvideo',
      '-pix_fmt',
      'gray',
      '-',
    ], stdoutEncoding: null);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final bytes = Uint8List.fromList(result.stdout as List<int>);
    return [
      for (var offset = 0; offset < bytes.length; offset += width * height)
        Uint8List.sublistView(bytes, offset, offset + width * height),
    ];
  }

  /// The average standard deviation over time of the pixels in a flat area
  /// that the square never crosses.
  double temporalNoise(List<Uint8List> frames) {
    var total = 0.0;
    var count = 0;
    for (var y = 190; y < 230; y++) {
      for (var x = 20; x < 300; x++) {
        final values = [for (final frame in frames) frame[y * width + x]];
        final mean = values.reduce((a, b) => a + b) / values.length;
        final variance =
            values.map((v) => (v - mean) * (v - mean)).reduce((a, b) => a + b) /
            values.length;
        total += math.sqrt(variance);
        count++;
      }
    }
    return total / count;
  }

  /// Where the left edge of the square crosses half way between background
  /// and square, and how many pixels the edge takes to rise from 20 to 80
  /// percent, measured on the average of the rows inside the square.
  ({double position, double width}) leftEdge(Uint8List frame) {
    final profile = [
      for (var x = 0; x < width; x++)
        [
              for (var y = squareTop + 8; y < squareTop + square - 8; y++)
                frame[y * width + x],
            ].reduce((a, b) => a + b) /
            (square - 16),
    ];
    final low = profile.sublist(0, 20).reduce(math.min);
    final peak = profile.reduce(math.max);
    double crossing(double fraction) {
      final level = low + (peak - low) * fraction;
      for (var x = 1; x < width; x++) {
        if (profile[x] >= level && profile[x - 1] < level) {
          return x -
              1 +
              (level - profile[x - 1]) / (profile[x] - profile[x - 1]);
        }
      }
      return double.nan;
    }

    return (position: crossing(0.5), width: crossing(0.8) - crossing(0.2));
  }

  setUpAll(() async {
    expect(
      await tools.motionCompensation,
      isTrue,
      reason: 'vspipe was found at $vspipe but does not run',
    );
    directory = Directory.systemTemp.createTempSync('motion_test');
    final movie = p.join(directory.path, 'squares.mkv');
    final result = await Process.run(tools.ffmpeg, [
      '-hide_banner',
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'color=c=0x808080:s=${width}x$height:r=25:d=${frames / 25}',
      '-f',
      'lavfi',
      '-i',
      'color=c=white:s=${square}x$square:r=25:d=${frames / 25}',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=440:duration=${frames / 25}',
      '-filter_complex',
      '[0:v][1:v]overlay=x=$startX+$speed*n:y=$squareTop,'
          'noise=alls=40:allf=t,format=yuv420p[v]',
      '-map',
      '[v]',
      '-map',
      '2:a',
      '-c:v',
      'ffv1',
      '-c:a',
      'aac',
      movie,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    analysis = await analyzer.analyze(movie);
  });

  tearDownAll(() => directory.deleteSync(recursive: true));

  test('removes the noise and keeps the moving edge sharp', () async {
    final output = p.join(directory.path, 'clean.mkv');
    final plan = builder(settings.copyWith(codec: VideoCodec.proRes))
        .exportPlan(output);
    expect(plan.steps.last.producer?.executable, vspipe);
    await run(plan);

    final original = await lumaFrames(analysis.info.path);
    final cleaned = await lumaFrames(output);
    expect(cleaned, hasLength(frames));
    final before = temporalNoise(original);
    final after = temporalNoise(cleaned);
    expect(before, greaterThan(10));
    expect(after, lessThan(before / 4), reason: '$before before, $after after');

    for (final frame in [10, 37, 64]) {
      final moving = leftEdge(original[frame]);
      final edge = leftEdge(cleaned[frame]);
      expect(
        moving.position,
        closeTo(startX + speed * frame, speed),
        reason: 'frame $frame',
      );
      expect(
        edge.position,
        closeTo(moving.position, 0.5),
        reason: 'frame $frame',
      );
      expect(edge.width, lessThan(1.5), reason: 'frame $frame');
    }

    final info = await analyzer.probe(output);
    expect(info.duration.inMilliseconds, closeTo(3000, 50));
    expect(info.hasAudio, isTrue);
  });

  test('exports the selected range with its sound', () async {
    final output = p.join(directory.path, 'range.mp4');
    await run(
      builder(
        settings.copyWith(keepTexture: 20, grain: 10, stabilize: 30),
        range: const TimeRange(
          start: Duration(seconds: 1),
          end: Duration(seconds: 2),
        ),
      ).exportPlan(output),
    );
    final info = await analyzer.probe(output);
    expect(info.duration.inMilliseconds, closeTo(1000, 50));
    expect(info.hasAudio, isTrue);
    expect(await lumaFrames(output), hasLength(25));
  });

  test('renders the same frame untouched and cleaned in a preview', () async {
    final before = p.join(directory.path, 'before.png');
    final after = p.join(directory.path, 'after.png');
    final position = Duration(milliseconds: 1000 * 40 ~/ 25);
    await run(
      builder(settings).previewFramePlan(
        position: position,
        beforePath: before,
        afterPath: after,
      ),
    );
    final [untouched] = await lumaFrames(before);
    final [cleaned] = await lumaFrames(after);
    expect(
      leftEdge(cleaned).position,
      closeTo(leftEdge(untouched).position, 1),
    );
  });

  test('renders a side by side preview clip', () async {
    final output = p.join(directory.path, 'clip.mp4');
    await run(
      builder(settings).previewClipPlan(
        position: const Duration(seconds: 1),
        length: const Duration(seconds: 1),
        outputPath: output,
      ),
    );
    final info = await analyzer.probe(output);
    expect(info.width, 2 * width);
    expect(info.duration.inMilliseconds, closeTo(1000, 50));
    expect(info.hasAudio, isTrue);
  });

  test('cleans up when cancelled while the frames are piped', () async {
    final long = p.join(directory.path, 'long.mkv');
    final result = await Process.run(tools.ffmpeg, [
      '-hide_banner',
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'testsrc2=size=1280x720:rate=25:duration=20,noise=alls=40:allf=t',
      '-c:v',
      'ffv1',
      long,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final output = p.join(directory.path, 'cancelled.mp4');
    final plan = FfmpegCommandBuilder(
      analysis: await analyzer.analyze(long),
      settings: settings,
      vspipe: vspipe,
      temporaryDirectory: directory.path,
    ).exportPlan(output);
    final started = await runner.run(plan);
    await started.progress.firstWhere(
      (progress) => progress.label == FfmpegCommandBuilder.enhancingLabel,
    );
    started.cancel();
    await expectLater(started.done, throwsA(isA<FfmpegCancelledException>()));
    for (final path in [...plan.temporaryFiles, ...plan.preparedFiles.keys]) {
      expect(File(path).existsSync(), isFalse, reason: path);
    }
  });
}
