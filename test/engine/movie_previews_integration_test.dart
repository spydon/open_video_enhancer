@Tags(['ffmpeg'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
import 'package:open_video_enhancer/src/movie_previews.dart';
import 'package:open_video_enhancer/src/settings_choice.dart';
import 'package:path/path.dart' as p;

void main() {
  final tools = FfmpegTools.locate();
  if (tools == null) {
    test('needs ffmpeg', () {}, skip: 'ffmpeg is not installed');
    return;
  }

  late Directory directory;
  late MoviePreviews previews;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('movie_previews_test');
    previews = MoviePreviews(
      tools,
      presets: () => const [SavedPreset('Plain', EnhanceSettings())],
    );
  });
  tearDown(() => directory.deleteSync(recursive: true));

  Future<String> movie(String source) async {
    final path = p.join(directory.path, 'movie.mp4');
    final result = await Process.run(tools.ffmpeg, [
      ...['-v', 'error', '-f', 'lavfi', '-i', source],
      ...['-pix_fmt', 'yuv420p', path],
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return path;
  }

  Future<({int width, int height, double brightness})> look(
    Uint8List jpeg,
  ) async {
    final path = p.join(directory.path, 'picture.jpg');
    File(path).writeAsBytesSync(jpeg);
    final size = await Process.run(tools.ffprobe, [
      ...['-v', 'error', '-show_entries', 'stream=width,height'],
      ...['-of', 'csv=p=0', path],
    ]);
    final [width, height] = '${size.stdout}'.trim().split(',');
    final gray = await Process.run(tools.ffmpeg, [
      ...['-v', 'error', '-i', path, '-vf', 'scale=1:1:flags=area'],
      ...['-pix_fmt', 'gray', '-f', 'rawvideo', '-'],
    ], stdoutEncoding: null);
    return (
      width: int.parse(width),
      height: int.parse(height),
      brightness: (gray.stdout as List<int>).single / 255,
    );
  }

  test('shows what the settings do', () async {
    final path = await movie('testsrc2=s=320x240:r=25:d=4');
    final preview = await previews.render(
      path,
      choice: const SettingsChoice(
        template: 'Plain',
        changes: {'brightness': 60},
      ),
    );
    expect(preview.settings.brightness, 60);
    expect(
      [for (final frame in preview.frames) frame.time.inSeconds],
      [1, 2, 3],
    );
    for (final frame in preview.frames) {
      final before = await look(frame.before);
      final after = await look(frame.after);
      expect(after.brightness, greaterThan(before.brightness + 0.05));
      expect((after.width, after.height), (before.width, before.height));
    }
    expect(Directory(directory.path).listSync(), hasLength(2));
  });

  test('keeps the pictures small', () async {
    final path = await movie('testsrc2=s=2560x1440:r=25:d=1');
    final preview = await previews.render(
      path,
      choice: const SettingsChoice(template: 'Plain'),
      times: const [Duration(milliseconds: 200)],
    );
    final after = await look(preview.frames.single.after);
    expect((after.width, after.height), (1280, 720));
  });

  test('refuses what it can not show', () async {
    final path = await movie('testsrc2=s=320x240:r=25:d=1');
    Matcher refuses(String reason) => throwsA(
      isA<FormatException>().having(
        (e) => e.message,
        'reason',
        contains(reason),
      ),
    );
    await expectLater(
      previews.render(path, times: const [Duration(seconds: 5)]),
      refuses('not inside the movie'),
    );
    await expectLater(
      previews.render(path, times: List.filled(5, Duration.zero)),
      refuses('1 to 4'),
    );
    await expectLater(
      previews.render(p.join(directory.path, 'missing.mp4')),
      refuses('Could not open'),
    );
    await expectLater(
      previews.render(path, choice: const SettingsChoice(template: 'nothing')),
      refuses('no template'),
    );
  });
}
