import 'package:open_video_enhancer/src/engine/ffmpeg_progress.dart';
import 'package:test/test.dart';

void main() {
  group('StepProgress', () {
    const total = Duration(seconds: 100);
    EnhanceProgress at(int seconds) => EnhanceProgress(
      position: Duration(seconds: seconds),
      total: total,
      speed: 2,
    );

    test('keeps moving while the step prepares', () {
      final step = StepProgress(total);
      var last = 0.0;
      for (final seconds in [1, 5, 20, 60, 600]) {
        final fraction = step.estimate(Duration(seconds: seconds)).fraction;
        expect(fraction, greaterThan(last));
        expect(fraction, lessThan(StepProgress.share));
        last = fraction;
      }
      expect(step.report(at(0)).fraction, closeTo(last, 1e-6));
    });

    test('goes on from the estimate to the end without a jump', () {
      final step = StepProgress(total);
      final estimated = step.estimate(StepProgress.halfTime).fraction;
      expect(estimated, closeTo(0.01, 1e-6));
      final first = step.report(at(1));
      expect(first.fraction, closeTo(0.01 + 0.99 * 0.01, 1e-6));
      expect(first.remaining!.inMilliseconds, closeTo(49500, 1));
      expect(step.hasStarted, isTrue);
      expect(step.report(at(100)).fraction, 1);
    });

    test('never goes back', () {
      final step = StepProgress(total)..report(at(60));
      expect(step.report(at(40)).fraction, 0.6);
    });
  });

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
