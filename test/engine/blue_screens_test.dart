import 'package:flutter_test/flutter_test.dart';
import 'package:open_video_enhancer/src/engine/blue_screens.dart';
import 'package:open_video_enhancer/src/engine/cuts.dart';
import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_command_builder.dart';
import 'package:open_video_enhancer/src/engine/sound_analysis.dart';
import 'package:open_video_enhancer/src/engine/video_analyzer.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';

Duration _seconds(double seconds) =>
    Duration(microseconds: (seconds * 1e6).round());

Stretch _stretch(double start, double end) =>
    (start: _seconds(start), end: _seconds(end));

String _frame(double time, {int brightest = 32}) =>
    '''
frame:0    pts:0       pts_time:$time
lavfi.signalstats.YMIN=32
lavfi.signalstats.YMAX=$brightest
lavfi.signalstats.UMIN=240
lavfi.signalstats.UMAX=240
lavfi.signalstats.VMIN=118
lavfi.signalstats.VMAX=118
''';

List<Duration> _frames(int from, int count) => [
  for (var i = from; i < from + count; i++) _seconds(i / 25),
];

void main() {
  group('blue screens', () {
    test('are frames of one even blue', () {
      expect(
        BlueScreens.parse(
          _frame(0.04) + _frame(0.08, brightest: 235) + _frame(0.12),
          const Duration(seconds: 10),
        ),
        [_seconds(10.04), _seconds(10.12)],
      );
    });

    test('last a few frames and are joined over torn frames', () {
      expect(
        BlueScreens.find([
          ..._frames(0, 4),
          ..._frames(100, 10),
          ..._frames(113, 10),
          ..._frames(200, 5),
        ], 25),
        [_stretch(4, 4.92), _stretch(8, 8.2)],
      );
    });

    test('may be where the stored frames are small', () {
      final packets = [
        for (var i = 0; i < 1000; i++)
          (
            time: _seconds(i / 25),
            size: i >= 500 && i < 520 || i == 700 ? 25 : 5000,
          ),
      ];
      expect(BlueScreens.candidates(packets), [_stretch(19.5, 21.26)]);
      expect(BlueScreens.candidates(const []), isEmpty);
    });
  });

  group('cuts', () {
    final cuts = Cuts.of(
      [_stretch(0, 2), _stretch(12, 13), _stretch(19, 40)],
      start: _seconds(10),
      length: _seconds(20),
      frameRate: 25,
    );

    test('take out whole frames with one more on both sides', () {
      expect(cuts.stretches, [_stretch(1.94, 3.02), _stretch(8.94, 19.98)]);
      expect(cuts.length, _seconds(12.12));
      expect(cuts.shown(_seconds(1)), _seconds(1));
      expect(cuts.shown(_seconds(2.5)), _seconds(1.94));
      expect(cuts.shown(_seconds(5)), _seconds(3.92));
    });

    test('leave a movie alone that is blue all the time', () {
      expect(
        Cuts.of(
          [_stretch(0, 60)],
          start: Duration.zero,
          length: _seconds(60),
          frameRate: 25,
        ).isEmpty,
        isTrue,
      );
    });

    test('move the samples and the sound measurement elsewhere', () {
      final positions = VideoAnalyzer.samplePositions(
        Duration.zero,
        _seconds(100),
        [_stretch(40, 100)],
      );
      expect(positions.last, lessThan(_seconds(40)));
      final levels = SoundAnalysis.without(
        [_stretch(0.3, 0.6)],
        [-50, -90, -90, -50],
      );
      expect(levels[0], -50);
      expect(levels[1], isNaN);
      expect(levels[2], isNaN);
      expect(levels[3], -50);
    });
  });

  group('an export', () {
    List<String> arguments({
      bool remove = true,
      List<String> subtitles = const [],
    }) => FfmpegCommandBuilder(
      analysis: VideoAnalysis(
        info: VideoInfo(
          path: '/movies/tape.mov',
          duration: _seconds(60),
          width: 640,
          height: 480,
          frameRateNumerator: 25,
          frameRateDenominator: 1,
          audioCodec: 'aac',
          extraAudioCodecs: const ['aac'],
          subtitleCodecs: subtitles,
        ),
        blueScreens: [_stretch(10, 11)],
      ),
      settings: EnhanceSettings(removeBlueScreens: remove),
    ).exportPlan('/movies/out.mp4').steps.last.arguments;

    test('cuts the picture and every sound at the same times', () {
      const kept = "select='not(gte(t,9.940000)*lt(t,11.020000))'";
      final cut = arguments();
      expect(cut.where((argument) => argument.contains(kept)), hasLength(3));
      expect(cut.join(' '), contains('-map_chapters -1'));
      expect(cut, isNot(contains('copy')));
    });

    test('is not cut without the setting or with subtitles', () {
      for (final whole in [
        arguments(remove: false),
        arguments(subtitles: ['subrip']),
      ]) {
        expect(whole.join(' '), isNot(contains('select=')));
        expect(whole, contains('copy'));
      }
    });
  });
}
