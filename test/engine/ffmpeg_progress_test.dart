import 'package:open_video_enhancer/src/engine/ffmpeg_progress.dart';
import 'package:test/test.dart';

void main() {
  group('FfmpegProgressParser', () {
    test('reports progress once a block is complete', () {
      final parser = FfmpegProgressParser(const Duration(seconds: 10));
      expect(parser.addLine('frame=50'), isNull);
      expect(parser.addLine('fps=25.5'), isNull);
      expect(parser.addLine('out_time_us=2500000'), isNull);
      expect(parser.addLine('speed=2.5x'), isNull);

      final progress = parser.addLine('progress=continue')!;
      expect(progress.fraction, 0.25);
      expect(progress.framesPerSecond, 25.5);
      expect(progress.speed, 2.5);
      expect(progress.remaining, const Duration(seconds: 3));
    });

    test('reports completion at the end', () {
      final parser = FfmpegProgressParser(const Duration(seconds: 10))
        ..addLine('out_time_us=9800000');
      expect(parser.addLine('progress=end')!.fraction, 1);
    });

    test('ignores values that ffmpeg has not measured yet', () {
      final parser = FfmpegProgressParser(const Duration(seconds: 10))
        ..addLine('out_time_us=N/A')
        ..addLine('speed=N/A');
      final progress = parser.addLine('progress=continue')!;
      expect(progress.fraction, 0);
      expect(progress.remaining, isNull);
    });
  });
}
