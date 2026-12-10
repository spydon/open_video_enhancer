@Tags(['ffmpeg', 'realesrgan'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';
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

/// Runs learned upscaling through the bundled Real-ESRGAN on a small
/// synthetic movie with fine detail, noise and sound.
void main() {
  final tools = FfmpegTools.locate();
  final upscaler = tools?.upscaler;
  if (tools == null || upscaler == null) {
    test(
      'needs Real-ESRGAN',
      () {},
      skip:
          'Real-ESRGAN was not found next to ffmpeg. Run tool/fetch_tools.sh '
          'and set ${FfmpegTools.environmentVariable} to the vendor/Helpers '
          'directory.',
    );
    return;
  }

  const width = 192;
  const height = 144;
  const frames = 50;
  const outputHeight = OutputHeight.h720;
  const outputWidth = 960;

  final analyzer = VideoAnalyzer(tools);
  final runner = FfmpegRunner(tools);
  late Directory directory;
  late VideoAnalysis analysis;
  late bool available;

  const settings = EnhanceSettings(
    removeDuplicateFrames: false,
    denoise: 30,
    sharpen: 20,
    grain: 4,
    outputHeight: outputHeight,
    learnedUpscale: 50,
    quality: 90,
  );

  FfmpegCommandBuilder builder(
    EnhanceSettings settings, {
    TimeRange range = const TimeRange(),
    VideoAnalysis? movie,
    Stabilizer stabilizer = Stabilizer.deshake,
    String? vspipe,
  }) => FfmpegCommandBuilder(
    analysis: movie ?? analysis,
    settings: settings,
    range: range,
    stabilizer: stabilizer,
    vspipe: vspipe,
    upscaler: upscaler,
    temporaryDirectory: directory.path,
  );

  Future<void> run(FfmpegPlan plan) async {
    final run = await runner.run(plan);
    await run.done;
    for (final path in [...plan.temporaryFiles, ...plan.preparedFiles.keys]) {
      expect(
        FileSystemEntity.typeSync(path),
        FileSystemEntityType.notFound,
        reason: path,
      );
    }
  }

  /// Skips the running test when Real-ESRGAN cannot run here, which is the
  /// case on computers without a graphics processor that Vulkan can use.
  bool skipped() {
    if (!available) {
      markTestSkipped(
        'Real-ESRGAN was found at ${upscaler.executable} but could not '
        'upscale a picture, most likely because there is no graphics '
        'processor that it can use.',
      );
    }
    return !available;
  }

  /// The average red, green and blue of every frame of [path] together.
  Future<List<double>> averageColor(String path) async {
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
      'rgb24',
      '-',
    ], stdoutEncoding: null);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final bytes = result.stdout as List<int>;
    final sums = [0.0, 0.0, 0.0];
    for (var index = 0; index < bytes.length; index++) {
      sums[index % 3] += bytes[index];
    }
    return [for (final sum in sums) sum / (bytes.length / 3)];
  }

  /// The luma of every frame of [path], one byte per pixel.
  Future<Uint8List> luma(String path) async {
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
    return Uint8List.fromList(result.stdout as List<int>);
  }

  double meanDifference(Uint8List a, Uint8List b) {
    expect(a.length, b.length);
    var total = 0;
    for (var index = 0; index < a.length; index++) {
      total += (a[index] - b[index]).abs();
    }
    return total / a.length;
  }

  Future<void> expectCloseColors(String upscaled, String plain) async {
    final before = await averageColor(plain);
    final after = await averageColor(upscaled);
    for (final channel in [0, 1, 2]) {
      expect(
        after[channel],
        closeTo(before[channel], 2),
        reason: 'channel $channel: $before before, $after after',
      );
    }
    final difference = meanDifference(await luma(upscaled), await luma(plain));
    expect(difference, greaterThan(0.5));
  }

  setUpAll(() async {
    available = await upscaler.probe();
    directory = Directory.systemTemp.createTempSync('upscale_test');
    final movie = p.join(directory.path, 'pattern.mkv');
    final result = await Process.run(tools.ffmpeg, [
      '-hide_banner',
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'testsrc2=size=${width}x$height:rate=25:duration=${frames / 25},'
          'noise=alls=8:allf=t,format=yuv420p',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=440:duration=${frames / 25}',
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

  test('exports an upscaled movie close to the ordinary one', () async {
    if (skipped()) {
      return;
    }
    final upscaled = p.join(directory.path, 'upscaled.mp4');
    final plan = builder(settings).exportPlan(upscaled);
    expect(plan.steps.last.chunks, isNotNull);
    await run(plan);
    final plain = p.join(directory.path, 'plain.mp4');
    await run(builder(settings.copyWith(learnedUpscale: 0)).exportPlan(plain));

    final info = await analyzer.probe(upscaled);
    expect((info.width, info.height), (outputWidth, 720));
    expect(info.duration.inMilliseconds, closeTo(2000, 50));
    expect(info.hasAudio, isTrue);
    expect((await luma(upscaled)).length, frames * outputWidth * 720);
    await expectCloseColors(upscaled, plain);
  });

  test('renders a still preview through the upscaler', () async {
    if (skipped()) {
      return;
    }
    Future<(String, String)> render(EnhanceSettings settings) async {
      final name = 'still_${settings.learnedUpscale}';
      final before = p.join(directory.path, '${name}_before.png');
      final after = p.join(directory.path, '${name}_after.png');
      await run(
        builder(settings).previewFramePlan(
          position: const Duration(seconds: 1),
          beforePath: before,
          afterPath: after,
        ),
      );
      return (before, after);
    }

    final (before, upscaled) = await render(settings);
    final (_, plain) = await render(settings.copyWith(learnedUpscale: 0));
    for (final path in [before, upscaled]) {
      final info = await analyzer.probe(path);
      expect((info.width, info.height), (outputWidth, 720));
    }
    await expectCloseColors(upscaled, plain);
  });

  test('renders a side by side clip after stabilizing', () async {
    if (skipped()) {
      return;
    }
    final output = p.join(directory.path, 'clip.mp4');
    await run(
      builder(
        settings.copyWith(stabilize: 30),
        stabilizer: Stabilizer.available(tools.filters),
      ).previewClipPlan(
        position: const Duration(milliseconds: 800),
        length: const Duration(milliseconds: 800),
        outputPath: output,
      ),
    );
    final info = await analyzer.probe(output);
    expect((info.width, info.height), (2 * outputWidth, 720));
    expect(info.duration.inMilliseconds, closeTo(800, 50));
    expect(info.hasAudio, isTrue);
    expect((await luma(output)).length, 20 * 2 * outputWidth * 720);
  });

  test('exports a range after motion compensated noise removal', () async {
    if (skipped()) {
      return;
    }
    final vspipe = tools.vspipe;
    if (vspipe == null || !await tools.motionCompensation) {
      markTestSkipped('VapourSynth is not available.');
      return;
    }
    final output = p.join(directory.path, 'degrained.mp4');
    await run(
      builder(
        settings.copyWith(
          denoise: 60,
          denoiseQuality: DenoiseQuality.motion,
          keepTexture: 10,
        ),
        vspipe: vspipe,
        range: const TimeRange(
          start: Duration(milliseconds: 400),
          end: Duration(milliseconds: 1600),
        ),
      ).exportPlan(output),
    );
    final info = await analyzer.probe(output);
    expect((info.width, info.height), (outputWidth, 720));
    expect(info.duration.inMilliseconds, closeTo(1200, 50));
    expect(info.hasAudio, isTrue);
    expect((await luma(output)).length, 30 * outputWidth * 720);
  });

  test('cleans up when cancelled while upscaling', () async {
    if (skipped()) {
      return;
    }
    final long = p.join(directory.path, 'long.mkv');
    final result = await Process.run(tools.ffmpeg, [
      '-hide_banner',
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'testsrc2=size=320x240:rate=25:duration=60',
      '-c:v',
      'ffv1',
      long,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final plan = builder(
      settings,
      movie: await analyzer.analyze(long),
    ).exportPlan(p.join(directory.path, 'cancelled.mp4'));
    final started = await runner.run(plan);
    await started.progress.firstWhere((progress) => progress.fraction > 0);
    final stopwatch = Stopwatch()..start();
    started.cancel();
    await expectLater(started.done, throwsA(isA<FfmpegCancelledException>()));
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 10)));
    for (final path in plan.temporaryFiles) {
      expect(
        FileSystemEntity.typeSync(path),
        FileSystemEntityType.notFound,
        reason: path,
      );
    }
  });
}
