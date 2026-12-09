import 'package:open_video_enhancer/src/engine/motion_degrain.dart';
import 'package:test/test.dart';

void main() {
  group('MotionDegrain', () {
    test('averages more frames and accepts more difference when stronger', () {
      final passes = [
        for (final strength in [0, 30, 35, 45, 55, 65, 70, 80, 85, 100])
          (
            MotionDegrain(strength).radius,
            MotionDegrain(strength).secondRadius,
          ),
      ];
      expect(passes, [
        (2, 0),
        (2, 0),
        (3, 0),
        (3, 1),
        (3, 2),
        (4, 2),
        (4, 3),
        (4, 3),
        (4, 4),
        (4, 4),
      ]);
      expect(const MotionDegrain(30).threshold, 620);
      expect(const MotionDegrain(55).threshold, 920);
      expect(const MotionDegrain(80).threshold, 1220);
      expect(const MotionDegrain(150).threshold, 1460);
    });

    test('adds a spatial pass from strength 70 up', () {
      expect(const MotionDegrain(70).spatialStrength, 0);
      expect(const MotionDegrain(80).spatialStrength, closeTo(3, 1e-9));
      expect(const MotionDegrain(100).spatialStrength, 4.5);
    });

    test('never gets weaker as the strength rises', () {
      for (var strength = 1; strength <= 100; strength++) {
        final weaker = MotionDegrain(strength - 1);
        final stronger = MotionDegrain(strength);
        expect(stronger.radius, greaterThanOrEqualTo(weaker.radius));
        expect(
          stronger.secondRadius,
          greaterThanOrEqualTo(weaker.secondRadius),
        );
        expect(stronger.threshold, greaterThan(weaker.threshold));
        expect(
          stronger.spatialStrength,
          greaterThanOrEqualTo(weaker.spatialStrength),
        );
      }
    });

    test('looks ahead as far as both passes reach', () {
      expect(const MotionDegrain(30).lookAhead, 3);
      expect(const MotionDegrain(80).lookAhead, 8);
    });

    test('runs the script with vspipe and writes YUV4MPEG frames', () {
      final command = const MotionDegrain(55).command(
        vspipe: '/tools/vspipe',
        script: '/tmp/degrain.vpy',
        source: '/tmp/frames with space.mkv',
        frameRateNumerator: 25,
        frameRateDenominator: 1,
      );
      expect(command.executable, '/tools/vspipe');
      expect(command.arguments, [
        '--container',
        'y4m',
        '--arg',
        'source=/tmp/frames with space.mkv',
        '--arg',
        'radius=3',
        '--arg',
        'second=2',
        '--arg',
        'threshold=920',
        '--arg',
        'fpsnum=25',
        '--arg',
        'fpsden=1',
        '/tmp/degrain.vpy',
        '-',
      ]);
    });

    test('reads every argument that the command passes', () {
      for (final name in [
        'source',
        'radius',
        'second',
        'threshold',
        'fpsnum',
        'fpsden',
      ]) {
        expect(MotionDegrain.script, contains('"$name"'));
      }
    });
  });
}
