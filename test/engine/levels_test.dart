import 'dart:typed_data';

import 'package:open_video_enhancer/src/engine/levels.dart';
import 'package:test/test.dart';

void main() {
  Uint8List frame(int black, int white) => Uint8List.fromList([
    for (var i = 0; i < 64 * 48; i++)
      switch (i % 10) {
        0 => black,
        1 => white,
        _ => (black + white) ~/ 2,
      },
  ]);

  Levels? measure(List<(int, int)> frames) => Levels.measure([
    for (final (black, white) in frames) frame(black, white),
  ]);

  group('Levels', () {
    test('are the darkest and the brightest of the whole movie', () {
      final levels = measure([
        for (var i = 0; i < 5; i++) (40, 200),
        for (var i = 0; i < 5; i++) (60, 230),
      ])!;
      expect(levels.black * 255, closeTo(40, 0.01));
      expect(levels.white * 255, closeTo(230, 0.01));
    });

    test('ignore a single odd frame, fades and missing frames', () {
      final levels = measure([
        for (var i = 0; i < 10; i++) (40, 200),
        (0, 255),
        (0, 2),
        (120, 125),
      ])!;
      expect(levels.black * 255, closeTo(40, 0.01));
      expect(levels.white * 255, closeTo(200, 0.01));
      expect(Levels.measure([Uint8List(0)]), isNull);
      expect(measure([for (var i = 0; i < 10; i++) (0, 0)]), isNull);
    });

    test('stretch faded brightness back to black and white', () {
      const levels = Levels(black: 0.1, white: 0.9);
      final [gain, offset] = [
        for (final match in RegExp(r'-?\d+\.\d+').allMatches(levels.filter(1)!))
          double.parse(match[0]!),
      ];
      double after(double light) {
        final luma = 16 + 219 * light;
        return (luma * gain + offset - 16) / 219;
      }

      expect(after(0.1), closeTo(0, 0.001));
      expect(after(0.9), closeTo(1, 0.001));
    });

    test('leave a dark movie with real blacks alone', () {
      expect(const Levels(black: 0, white: 0.6).filter(1), isNull);
      expect(const Levels(black: 0.012, white: 1).filter(1), isNull);
      expect(const Levels(black: 0.1, white: 0.9).filter(0), isNull);
    });

    test('are stretched by no more than half', () {
      expect(
        const Levels(black: 0.3, white: 0.5).filter(1),
        startsWith('lutyuv=y=val*1.5000'),
      );
    });
  });
}
