@Tags(['ffmpeg'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_video_enhancer/src/app_controller.dart';
import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_runner.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
import 'package:open_video_enhancer/src/engine/video_analyzer.dart';
import 'package:open_video_enhancer/src/export_queue.dart';
import 'package:path/path.dart' as p;

/// Exports movies of different kinds together with the real ffmpeg.
void main() {
  final tools = FfmpegTools.locate();
  if (tools == null) {
    test('needs ffmpeg', () {}, skip: 'ffmpeg is not installed');
    return;
  }

  test('measures every movie on its own', () async {
    final directory = Directory.systemTemp.createTempSync('several_movies');
    addTearDown(() => directory.deleteSync(recursive: true));
    String path(String name) => p.join(directory.path, name);
    Future<void> ffmpeg(List<String> arguments) async {
      final result = await Process.run(tools.ffmpeg, [
        '-v',
        'error',
        ...arguments,
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }

    await ffmpeg([
      '-f',
      'lavfi',
      '-i',
      'testsrc2=s=320x240:r=25:d=2,pad=480:300:0:0:black',
      '-f',
      'lavfi',
      '-i',
      'sine=d=2',
      path('corner.mp4'),
    ]);
    await ffmpeg([
      '-f',
      'lavfi',
      '-i',
      'testsrc2=s=640x360:r=30:d=1',
      path('whole.mp4'),
    ]);
    File(path('broken.mp4')).writeAsStringSync('not a movie');
    final work = Directory(path('work'))..createSync();
    final out = Directory(path('out'))..createSync();

    final analyzer = VideoAnalyzer(tools);
    final controller = AppController(
      workDirectory: work,
      analyzer: analyzer,
      runner: FfmpegRunner(tools),
    );
    addTearDown(controller.dispose);
    controller.updateSettings(
      const EnhanceSettings(outputHeight: OutputHeight.original),
    );
    await controller.exportMovies(
      [path('corner.mp4'), path('broken.mp4'), path('whole.mp4')],
      directory: out.path,
      suffix: '_better',
    );
    await Future.wait([for (final item in controller.queue.items) item.done]);

    expect(
      [for (final item in controller.queue.items) item.status],
      [ExportStatus.done, ExportStatus.failed, ExportStatus.done],
    );
    final corner = await analyzer.probe(p.join(out.path, 'corner_better.mp4'));
    expect((corner.width, corner.height), (320, 240));
    expect(corner.hasAudio, isTrue);
    expect(corner.duration.inMilliseconds, closeTo(2000, 80));
    final whole = await analyzer.probe(p.join(out.path, 'whole_better.mp4'));
    expect((whole.width, whole.height), (640, 360));
    expect(whole.duration.inMilliseconds, closeTo(1000, 80));
    expect(out.listSync(), hasLength(2));
  });
}
