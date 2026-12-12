import 'dart:io';

import 'package:open_video_enhancer/src/engine/looks.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('Look', () {
    test('lists None first, then every filter under a heading', () {
      expect(Look.values.first, Look.none);
      expect(Look.none.group, isNull);
      expect(Look.none.usesLut, isFalse);
      for (final look in Look.values.skip(1)) {
        expect(look.group, isNotNull, reason: look.name);
      }
      final builtIn = Look.values.where(
        (look) => look.group != null && look.group != LookGroup.custom,
      );
      expect(builtIn, hasLength(20));
      expect(Look.custom.group, LookGroup.custom);
    });

    test('keeps the order of the groups', () {
      final groups = [for (final look in Look.values) ?look.group];
      expect(groups, [...groups]..sort((a, b) => a.index.compareTo(b.index)));
    });

    test('black and white filters leave no color, Silvery a cool hint', () {
      for (final look in Look.values.where(
        (look) => look.group == LookGroup.blackAndWhite,
      )) {
        final (r, g, b) = look.grade.apply((0.8, 0.3, 0.1));
        final tolerance = look == Look.silvery ? 0.03 : 1e-9;
        expect(r, closeTo(g, tolerance), reason: look.name);
        expect(g, closeTo(b, tolerance), reason: look.name);
        if (look == Look.silvery) {
          expect(b, greaterThan(r));
        }
      }
    });

    test('warm filters warm and cool filters cool a gray', () {
      for (final look in [Look.goldenHour, Look.sunset, Look.super8]) {
        final (r, _, b) = look.grade.apply((0.5, 0.5, 0.5));
        expect(r, greaterThan(b), reason: look.name);
      }
      for (final look in [Look.nordic, Look.moonlight, Look.arctic]) {
        final (r, _, b) = look.grade.apply((0.5, 0.5, 0.5));
        expect(b, greaterThan(r), reason: look.name);
      }
    });

    test('only Super 8 adds grain and weave', () {
      expect(Look.super8.grain, greaterThan(0));
      expect(Look.super8.weave, isTrue);
      expect(Look.super8.vignette, greaterThan(0));
      expect(Look.noir.vignette, greaterThan(0));
      for (final look in Look.values.where((look) => look != Look.super8)) {
        expect(look.weave, isFalse, reason: look.name);
        expect(look.grain, 0, reason: look.name);
      }
    });
  });

  group('Grade', () {
    test('changes nothing by default', () {
      const color = (0.2, 0.5, 0.9);
      final (r, g, b) = const Grade().apply(color);
      expect(r, closeTo(0.2, 1e-9));
      expect(g, closeTo(0.5, 1e-9));
      expect(b, closeTo(0.9, 1e-9));
    });

    test('stays inside the range for every filter', () {
      for (final look in Look.values) {
        for (final value in [0.0, 0.25, 0.5, 0.75, 1.0]) {
          final (r, g, b) = look.grade.apply((value, 1 - value, value / 2));
          for (final channel in [r, g, b]) {
            expect(channel, inInclusiveRange(0, 1), reason: look.name);
          }
        }
      }
    });

    test('keeps the order of gray levels for every filter', () {
      for (final look in Look.values) {
        var previous = -1.0;
        for (var step = 0; step <= 20; step++) {
          final value = step / 20;
          final (r, g, b) = look.grade.apply((value, value, value));
          final luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
          expect(
            luma,
            greaterThanOrEqualTo(previous - 1e-9),
            reason: look.name,
          );
          previous = luma;
        }
      }
    });

    test('softens or deepens the contrast', () {
      double contrast(double amount) =>
          Grade(contrast: amount).apply((0.25, 0.25, 0.25)).$1;
      expect(contrast(0), closeTo(0.25, 1e-9));
      expect(contrast(0.5), lessThan(0.25));
      expect(contrast(-0.5), greaterThan(0.25));
    });
  });

  group('CubeLut', () {
    test('turns a grade into a LUT with red changing fastest', () {
      final lut = CubeLut.ofGrade(const Grade(), size: 3);
      expect(lut.values, hasLength(27));
      expect(lut.values[1], (0.5, 0.0, 0.0));
      expect(lut.values[3], (0.0, 0.5, 0.0));
      expect(lut.values[9], (0.0, 0.0, 0.5));
      expect(lut.values.last, (1.0, 1.0, 1.0));
    });

    test('writes and reads a .cube file', () {
      final lut = CubeLut.ofGrade(Look.sepia.grade, size: 5);
      final text = lut.toCube();
      expect(text, startsWith('LUT_3D_SIZE 5\n'));
      expect(text, isNot(contains('DOMAIN')));

      final read = CubeLut.parse(text);
      expect(read.size, 5);
      for (final (index, (r, g, b)) in read.values.indexed) {
        final (er, eg, eb) = lut.values[index];
        expect(r, closeTo(er, 1e-6));
        expect(g, closeTo(eg, 1e-6));
        expect(b, closeTo(eb, 1e-6));
      }
    });

    test('reads titles, comments, domains and Windows line ends', () {
      final lut = CubeLut.parse(
        '# Made by hand\r\nTITLE "Mine"\r\nLUT_3D_SIZE 2\r\n'
        'DOMAIN_MIN 0 0 0\r\nDOMAIN_MAX 2 2 2\r\n'
        '0 0 0\r\n2 0 0\r\n0 2 0\r\n2 2 0\r\n'
        '0 0 2\r\n2 0 2\r\n0 2 2\r\n2 2 2\r\n',
      );
      expect(lut.size, 2);
      expect(lut.domainMax, (2.0, 2.0, 2.0));
      expect(lut.toCube(), contains('DOMAIN_MAX 2.000000 2.000000 2.000000'));
      final half = lut.withStrength(0.5);
      expect(half.values[1], (2.0, 0.0, 0.0));
    });

    test('reads a file whose title is not UTF-8', () {
      final directory = Directory.systemTemp.createTempSync('cube_test');
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File(p.join(directory.path, 'cafe.cube'))
        ..writeAsBytesSync([
          ...'TITLE "Caf'.codeUnits,
          0xe9,
          ...'"\nLUT_3D_SIZE 2\n${'1 1 1\n' * 8}'.codeUnits,
        ]);
      expect(CubeLut.read(file.path).size, 2);
      expect(
        () => CubeLut.read(p.join(directory.path, 'gone.cube')),
        throwsA(isA<FileSystemException>()),
      );
    });

    test('reads the input range of other programs as the domain', () {
      final lut = CubeLut.parse(
        'LUT_3D_SIZE 2\nLUT_3D_INPUT_RANGE 0 4\n${'1 1 1\n' * 8}',
      );
      expect(lut.domainMin, (0.0, 0.0, 0.0));
      expect(lut.domainMax, (4.0, 4.0, 4.0));
    });

    test('refuses files that hold no 3D LUT', () {
      expect(
        () => CubeLut.parse('LUT_1D_SIZE 2\n0 0 0\n1 1 1\n'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('1D'),
          ),
        ),
      );
      expect(() => CubeLut.parse('0 0 0\n'), throwsFormatException);
      expect(
        () => CubeLut.parse('LUT_3D_SIZE 2\n0 0 0\n'),
        throwsFormatException,
      );
      expect(
        () => CubeLut.parse('LUT_3D_SIZE 1\n0 0 0\n'),
        throwsFormatException,
      );
      expect(
        () => CubeLut.parse('LUT_3D_SIZE 2\n${'0 zero 0\n' * 8}'),
        throwsFormatException,
      );
    });

    test('mixes with a LUT that changes nothing by the strength', () {
      final lut = CubeLut.ofGrade(const Grade(gain: (0, 0, 0)), size: 3);
      expect(lut.values.every((color) => color == (0.0, 0.0, 0.0)), isTrue);

      expect(lut.withStrength(1), same(lut));
      final none = lut.withStrength(0);
      expect(none.values, CubeLut.ofGrade(const Grade(), size: 3).values);
      final half = lut.withStrength(0.5);
      expect(half.values.last, (0.5, 0.5, 0.5));
      expect(half.values[1], (0.25, 0.0, 0.0));
    });
  });
}
