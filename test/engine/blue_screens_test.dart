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

String _frame(
  double time, {
  int brightest = 32,
  int bright = 32,
  int red = 118,
}) =>
    '''
frame:0    pts:0       pts_time:$time
lavfi.signalstats.YMIN=32
lavfi.signalstats.YLOW=32
lavfi.signalstats.YHIGH=$bright
lavfi.signalstats.YMAX=$brightest
lavfi.signalstats.UMIN=240
lavfi.signalstats.ULOW=240
lavfi.signalstats.UAVG=180
lavfi.signalstats.UHIGH=240
lavfi.signalstats.UMAX=240
lavfi.signalstats.VMIN=$red
lavfi.signalstats.VLOW=$red
lavfi.signalstats.VAVG=$red
lavfi.signalstats.VHIGH=$red
lavfi.signalstats.VMAX=$red
''';

List<BlueFrame> _frames(
  int from,
  int count, {
  bool isPlain = true,
  double blue = 240,
}) => [
  for (var i = from; i < from + count; i++)
    (time: _seconds(i / 25), isPlain: isPlain, color: (y: 32, u: blue, v: 118)),
];

void main() {
  group('blue screens', () {
    test('are frames of one even and pure blue', () {
      final frames = BlueScreens.parse(
        _frame(0.04) +
            _frame(0.08, brightest: 235) +
            _frame(0.12, brightest: 235, bright: 90) +
            _frame(0.16, red: 60),
        const Duration(seconds: 10),
      );
      expect(frames.map((frame) => (frame.time, frame.isPlain)), [
        (_seconds(10.04), true),
        (_seconds(10.08), false),
      ]);
    });

    test('are only looked for where a key frame has that blue', () {
      expect(
        BlueScreens.survey(
          _frame(0) + _frame(4, red: 60),
          const Duration(seconds: 10),
        ),
        [_seconds(10)],
      );
    });

    test('may have words on them next to a plain one', () {
      List<Stretch> find(List<BlueFrame> words) =>
          BlueScreens.find([..._frames(100, 10), ...words], 25);
      expect(find(_frames(110, 90, isPlain: false)), [_stretch(4, 8)]);
      expect(find(_frames(150, 90, isPlain: false)), [_stretch(4, 4.4)]);
      expect(find(_frames(110, 90, isPlain: false, blue: 215)), [
        _stretch(4, 4.4),
      ]);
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

    group('are looked for', () {
      List<StoredFrame> stored(int Function(int index) size) => [
        for (var i = 0; i < 1000; i++)
          (time: _seconds(i / 25), size: size(i), isKey: i % 100 == 0),
      ];

      test('between the key frames around a blue one', () {
        final frames = stored((_) => 5000);
        expect(
          BlueScreens.around(
            [_seconds(0), _seconds(12), _seconds(16), _seconds(36)],
            frames,
            _seconds(40),
          ),
          [_stretch(0, 4), _stretch(8, 20), _stretch(32, 40)],
        );
        expect(BlueScreens.around(const [], frames, _seconds(40)), isEmpty);
      });

      test('where frames are stored as small as the blue ones', () {
        final frames = stored(
          (i) => switch (i) {
            < 50 || >= 510 && < 520 => 25,
            >= 720 && < 740 => 200,
            _ => 5000,
          },
        );
        final found = _frames(0, 50);
        expect(
          BlueScreens.candidates(frames, found, scanned: [_stretch(0, 4)]),
          [_stretch(19.9, 21.26)],
        );
        expect(BlueScreens.candidates(frames, const []), isEmpty);
      });

      test('for a second at least where others are as small', () {
        final frames = stored(
          (i) => switch (i) {
            < 50 || >= 510 && < 520 || >= 720 && < 760 => 1000,
            _ => 5000,
          },
        );
        expect(
          BlueScreens.candidates(
            frames,
            _frames(0, 50),
            scanned: [_stretch(0, 4)],
          ),
          [_stretch(28.3, 30.86)],
        );
      });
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
      expect(cuts.stretches, [_stretch(1.94, 3.02), _stretch(8.94, 20)]);
      expect(cuts.length, _seconds(12.14));
      expect(cuts.shown(_seconds(1)), _seconds(1));
      expect(cuts.shown(_seconds(2.5)), _seconds(1.94));
      expect(cuts.shown(_seconds(5)), _seconds(3.92));
    });

    test('at the end include a frame that is shown after it', () {
      expect(
        cuts.pictureFilters,
        startsWith(
          "select='not(gte(t,1.940000)*lt(t,3.020000)+gte(t,8.940000))',",
        ),
      );
      expect(
        cuts.from(_seconds(5)).pictureFilters,
        contains('+gte(t,3.940000))'),
      );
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
