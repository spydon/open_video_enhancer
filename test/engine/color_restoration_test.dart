import 'dart:typed_data';

import 'package:open_video_enhancer/src/engine/color_restoration.dart';
import 'package:test/test.dart';

const _pixels = ColorRestoration.sampleWidth * ColorRestoration.sampleHeight;

/// A sample frame whose luma rises from left to right and whose chroma is
/// [u] and [v] plus [uSlope] and [vSlope] times the luma, all in 8 bit
/// levels.
Uint8List _frame({
  double u = 128,
  double v = 128,
  double uSlope = 0,
  double vSlope = 0,
  int darkest = 30,
  int brightest = 200,
}) {
  final frame = Uint8List(ColorRestoration.frameBytes);
  for (var i = 0; i < _pixels; i++) {
    final x = i % ColorRestoration.sampleWidth;
    final y =
        darkest +
        (brightest - darkest) * x ~/ (ColorRestoration.sampleWidth - 1);
    frame[i] = y;
    frame[_pixels + i] = (u + uSlope * y).round().clamp(0, 255);
    frame[2 * _pixels + i] = (v + vSlope * y).round().clamp(0, 255);
  }
  return frame;
}

ColorSample _sample({
  double shadowU = 0,
  double shadowV = 0,
  double highlightU = 0,
  double highlightV = 0,
}) => ColorSample(
  shadowLuma: 0.2,
  shadowU: shadowU,
  shadowV: shadowV,
  highlightLuma: 0.8,
  highlightU: highlightU,
  highlightV: highlightV,
  black: 16 / 255,
  white: 235 / 255,
  middle: 0.5,
);

/// The chroma shift that [correction] applies at [luma], as `colorcorrect`
/// computes it.
({double u, double v}) _shiftAt(ColorCorrection correction, double luma) => (
  u:
      correction.blueShadows +
      luma * (correction.blueHighlights - correction.blueShadows),
  v:
      correction.redShadows +
      luma * (correction.redHighlights - correction.redShadows),
);

void main() {
  group('ColorSample', () {
    test('measures the chroma of the shadows and of the highlights', () {
      final sample = ColorSample.measure(
        _frame(u: 128, v: 128, uSlope: 0.2, vSlope: -0.1),
      )!;
      expect(sample.shadowLuma, lessThan(0.15));
      expect(sample.highlightLuma, greaterThan(0.75));
      expect(sample.shadowU, closeTo(0.2 * sample.shadowLuma, 0.01));
      expect(sample.highlightU, closeTo(0.2 * sample.highlightLuma, 0.01));
      expect(sample.highlightV, closeTo(-0.1 * sample.highlightLuma, 0.01));
      expect(sample.black, closeTo(30 / 255, 0.01));
      expect(sample.white, closeTo(200 / 255, 0.01));
    });

    test('leaves out frames that are nearly all black', () {
      expect(ColorSample.measure(_frame(darkest: 0, brightest: 18)), isNull);
    });

    test('combines measurements by their median', () {
      final median = ColorSample.median([
        _sample(shadowU: 0.1),
        _sample(shadowU: 0.3),
        _sample(shadowU: 0.9),
      ]);
      expect(median.shadowU, 0.3);
    });
  });

  group('ColorCorrection', () {
    test('makes the shadows and the highlights of a cool cast neutral', () {
      final correction = ColorCorrection.restoring(
        _sample(
          shadowU: 0.05,
          shadowV: -0.04,
          highlightU: 0.2,
          highlightV: -0.15,
        ),
        1,
      );
      final shadows = _shiftAt(correction, 0.2);
      final highlights = _shiftAt(correction, 0.8);
      expect(shadows.u, closeTo(-0.05, 1e-9));
      expect(shadows.v, closeTo(0.04, 1e-9));
      expect(highlights.u, closeTo(-0.2, 1e-9));
      expect(highlights.v, closeTo(0.15, 1e-9));
    });

    test('scales the correction by the amount', () {
      final correction = ColorCorrection.restoring(
        _sample(highlightU: 0.2, shadowU: 0.2),
        0.5,
      );
      expect(_shiftAt(correction, 0.5).u, closeTo(-0.1, 1e-9));
    });

    test('removes only part of a warm cast', () {
      final warm = ColorCorrection.restoring(
        _sample(highlightU: -0.07, highlightV: 0.07),
        1,
      );
      final cool = ColorCorrection.restoring(
        _sample(highlightU: 0.07, highlightV: -0.07),
        1,
      );
      expect(
        _shiftAt(warm, 0.8).v.abs(),
        lessThan(_shiftAt(cool, 0.8).v.abs() / 3),
      );
    });

    test('stretches a narrow brightness range without darkening it', () {
      final correction = ColorCorrection.restoring(
        ColorSample(
          shadowLuma: 0.3,
          shadowU: 0,
          shadowV: 0,
          highlightLuma: 0.6,
          highlightU: 0,
          highlightV: 0,
          black: 0.25,
          white: 0.65,
          middle: 0.45,
        ),
        1,
      );
      expect(correction.contrast, ColorRestoration.largestStretch);
      double level(double luma) =>
          correction.contrast * (luma - 0.5) + 0.5 + correction.brightness;
      expect(level(0.25), closeTo(16 / 255, 1e-9));
      expect(correction.gamma, greaterThan(1));
    });

    test('changes nothing at no amount', () {
      final correction = ColorCorrection.restoring(
        _sample(shadowU: 0.1, highlightV: -0.2),
        0,
      );
      expect(correction.options, const ColorCorrection().options);
    });
  });

  group('ColorRestoration', () {
    test('reads the cuts that scdet logged', () {
      expect(
        ColorRestoration.parseCuts(
          '[scdet @ 0x1] lavfi.scd.score: 32.1, lavfi.scd.time: 4.25\n'
          '[scdet @ 0x1] lavfi.scd.score: 15.0, lavfi.scd.time: 9.5\n',
        ),
        [4.25, 9.5],
      );
    });

    test('measures every sample frame of the measuring pass', () {
      final data = Uint8List.fromList([
        ..._frame(uSlope: 0.1),
        ..._frame(darkest: 0, brightest: 10),
      ]);
      final samples = ColorRestoration.measureAll(data);
      expect(samples, hasLength(2));
      expect(samples.first, isNotNull);
      expect(samples.last, isNull);
    });

    test('keeps the corrections of two shots apart', () {
      final blue = _sample(shadowU: 0.2, highlightU: 0.2);
      final red = _sample(shadowV: 0.2, highlightV: 0.2);
      final restoration = ColorRestoration(
        samples: [blue, blue, blue, red, red, red],
        cuts: const [0.5],
        amount: 1,
      );
      final corrections = restoration.corrections;
      for (final correction in corrections.take(3)) {
        expect(_shiftAt(correction, 0.5).u, closeTo(-0.2, 1e-9));
        expect(_shiftAt(correction, 0.5).v, closeTo(0, 1e-9));
      }
      for (final correction in corrections.skip(3)) {
        expect(_shiftAt(correction, 0.5).u, closeTo(0, 1e-9));
      }
    });

    test('gives frames that could not be measured the correction of their '
        'shot', () {
      final blue = _sample(shadowU: 0.2, highlightU: 0.2);
      final corrections = ColorRestoration(
        samples: [blue, ...List.filled(10, null), blue],
        cuts: const [],
        amount: 1,
      ).corrections;
      expect(_shiftAt(corrections[6], 0.5).u, closeTo(-0.2, 1e-9));
    });

    test('sends the corrections at every sample and at every cut', () {
      final blue = _sample(shadowU: 0.2, highlightU: 0.2);
      final red = _sample(shadowV: 0.2, highlightV: 0.2);
      final script = ColorRestoration(
        samples: [blue, blue, red],
        cuts: const [0.3],
        amount: 1,
      ).commands();
      final times = [
        for (final line in script.split('\n')) line.split(' ').first,
      ];
      expect(times, ['0.000', '0.200', '0.300', '0.400']);
      final lines = script.split('\n');
      expect(lines[2], lines[3].replaceFirst('0.400', '0.300'));
      expect(
        lines.first,
        contains('${ColorRestoration.colorFilter} bl -0.2000'),
      );
      expect(lines.first, contains('${ColorRestoration.levelsFilter} gamma'));
    });

    test('moves the commands by an offset without going below zero', () {
      final blue = _sample(shadowU: 0.2, highlightU: 0.2);
      final script = ColorRestoration(
        samples: [blue, blue, blue],
        cuts: const [],
        amount: 1,
      ).commands(offset: -0.3);
      expect(
        [for (final line in script.split('\n')) line.split(' ').first],
        ['0.000', '0.000', '0.100'],
      );
    });
  });
}
