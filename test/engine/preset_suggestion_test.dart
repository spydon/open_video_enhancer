import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/preset_suggestion.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';
import 'package:test/test.dart';

/// The signs measured on the VHS and the DV test movies.
const _vhs = TapeSigns(colorNoise: 0.28, bottomUnrest: 1.3);
const _dv = TapeSigns(colorNoise: 0.08, bottomUnrest: 0.8);

Medium _suggest({
  int width = 852,
  int height = 480,
  int frameRate = 30,
  String codec = 'h264',
  bool sound = true,
  CropRect? crop,
  TapeSigns? tape = _dv,
}) {
  final analysis = VideoAnalysis(
    info: VideoInfo(
      path: 'movie.mov',
      duration: const Duration(minutes: 1),
      width: width,
      height: height,
      frameRateNumerator: frameRate,
      frameRateDenominator: 1,
      videoCodec: codec,
      audioCodec: sound ? 'aac' : null,
    ),
    crop: crop,
    tape: tape,
  );
  return PresetSuggestion.forMovie(analysis).medium;
}

void main() {
  group('PresetSuggestion.forMovie', () {
    test('suggests the presets of the test movies', () {
      const corner = CropRect(width: 474, height: 356, x: 0, y: 0);
      expect(_suggest(crop: corner, tape: _vhs), Medium.vhs);
      expect(_suggest(crop: corner), Medium.dv);
      expect(
        _suggest(
          width: 1440,
          height: 1080,
          frameRate: 20,
          sound: false,
          tape: const TapeSigns(colorNoise: 0.27, bottomUnrest: 0.7),
        ),
        Medium.film,
      );
    });

    test('trusts a DV file over everything that was measured', () {
      expect(_suggest(codec: 'dvvideo', tape: _vhs), Medium.dv);
    });

    test('takes slow footage for film', () {
      expect(_suggest(frameRate: 16, sound: false), Medium.film);
      expect(_suggest(frameRate: 18), Medium.film);
      expect(_suggest(frameRate: 24), isNot(Medium.film));
    });

    test('finds a tape by its torn bottom rows at any size', () {
      expect(
        _suggest(
          width: 1920,
          height: 1080,
          tape: const TapeSigns(colorNoise: 0, bottomUnrest: 1.6),
        ),
        Medium.vhs,
      );
    });

    test('trusts the torn rows more than the noise', () {
      expect(
        _suggest(
          tape: const TapeSigns(
            colorNoise: 0.29,
            bottomUnrest: 1.5,
            tornBottom: 0,
          ),
        ),
        Medium.dv,
      );
      expect(
        _suggest(
          tape: const TapeSigns(
            colorNoise: 0.08,
            bottomUnrest: 0.9,
            tornBottom: 5.5,
          ),
        ),
        Medium.vhs,
      );
    });

    test('finds a tape by its color noise only in standard definition', () {
      const noisy = TapeSigns(colorNoise: 0.25, bottomUnrest: 0.5);
      expect(_suggest(height: 576, tape: noisy), Medium.vhs);
      expect(_suggest(width: 1920, height: 1080, tape: noisy), Medium.recent);
    });

    test('recognizes early digital cameras', () {
      expect(
        _suggest(width: 320, height: 240, frameRate: 15),
        Medium.digitalCamera,
      );
      expect(
        _suggest(width: 640, height: 480, codec: 'mjpeg', tape: _vhs),
        Medium.vhs,
      );
      expect(
        _suggest(width: 640, height: 480, codec: 'mjpeg'),
        Medium.digitalCamera,
      );
      expect(_suggest(width: 1280, height: 720, codec: 'mjpeg'), Medium.recent);
    });

    test('takes MPEG-2 without signs of tape for a DVD', () {
      expect(
        _suggest(width: 720, height: 576, codec: 'mpeg2video'),
        Medium.dvd,
      );
      expect(
        _suggest(width: 720, height: 576, codec: 'mpeg2video', tape: _vhs),
        Medium.vhs,
      );
    });

    test('takes a large clean picture for a recent recording', () {
      expect(_suggest(width: 3840, height: 2160, frameRate: 60), Medium.recent);
    });

    test('falls back to VHS when the picture could not be measured', () {
      expect(_suggest(tape: null), Medium.vhs);
      expect(_suggest(), Medium.dv);
    });

    test('explains every suggestion', () {
      final suggestion = PresetSuggestion.forMovie(
        const VideoAnalysis(
          info: VideoInfo(
            path: 'film.mp4',
            duration: Duration(minutes: 1),
            width: 1440,
            height: 1080,
            frameRateNumerator: 18,
            frameRateDenominator: 1,
          ),
        ),
      );
      expect(
        suggestion.reason,
        'Silent at 18 frames per second, like a film scan.',
      );
    });
  });
}
