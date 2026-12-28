import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:open_video_enhancer/src/engine/scratch_removal.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _width = 1440;
const _chromaWidth = _width ~/ 2;
const _chromaRows = ScratchRemoval.rows ~/ 2;
const _lumaSize = _width * ScratchRemoval.rows;
const _frameSize = _lumaSize + 2 * _chromaWidth * _chromaRows;
const _blue = 30;

/// A gray sample with a blue line around each of the chroma [columns].
Uint8List _sample([List<int> columns = const []]) {
  final sample = Uint8List(_frameSize)
    ..fillRange(0, _lumaSize, 90)
    ..fillRange(_lumaSize, _frameSize, 120);
  for (final column in columns) {
    for (var row = 0; row < _chromaRows; row++) {
      final start = _lumaSize + row * _chromaWidth;
      sample.fillRange(start + column - 1, start + column + 2, 120 + _blue);
    }
  }
  return sample;
}

List<ScratchTrack> _find(Iterable<Uint8List> samples) {
  final finder = ScratchFinder(_width, frameRate: 20);
  samples.forEach(finder.add);
  return finder.finish();
}

void main() {
  test('follows a scratch that wanders and is hidden for a moment', () {
    int column(int frame) => 300 + frame ~/ 10;
    final [track] = _find([
      for (var i = 0; i < 100; i++)
        _sample([if (i >= 20 && i < 80 && (i < 45 || i >= 50)) column(i)]),
    ]);
    expect((track.firstFrame, track.lastFrame), (20, 79));
    expect((track.channel, track.sign), (1, 1));
    for (var i = 20; i < 80; i++) {
      expect(track.columnAt(i), closeTo(column(i), 1));
    }
  });

  test('leaves lines alone that move or are gone soon', () {
    expect(
      _find([
        for (var i = 0; i < 100; i++) _sample([50 + i * 6, if (i < 20) 690]),
      ]),
      isEmpty,
    );
  });

  test('finds nothing in no frames', () {
    expect(_find(const []), isEmpty);
  });

  group('corrections', () {
    late Directory directory;
    setUp(() => directory = Directory.systemTemp.createTempSync('scratches'));
    tearDown(() => directory.deleteSync(recursive: true));

    Future<(int, List<Uint8List>)> correct(List<Uint8List> samples) async {
      final input = File(p.join(directory.path, 'samples.yuv'))
        ..writeAsBytesSync([for (final sample in samples) ...sample]);
      final output = File(p.join(directory.path, 'corrections.y4m'));
      final found = await ScratchRemoval.writeCorrections(
        samples: input.path,
        corrections: output.path,
        width: _width,
        frameRateNumerator: 20,
        frameRateDenominator: 1,
      );
      expect(input.existsSync(), isFalse);
      final bytes = output.readAsBytesSync();
      final header = bytes.indexOf(0x0a) + 1;
      expect(
        ascii.decode(bytes.sublist(0, header)),
        startsWith('YUV4MPEG2 W$_width H${ScratchRemoval.rows} F20:1 '),
      );
      const mark = 'FRAME\n'.length;
      return (
        found,
        [
          for (
            var at = header + mark;
            at < bytes.length;
            at += _frameSize + mark
          )
            bytes.sublist(at, at + _frameSize),
        ],
      );
    }

    test('hold what the scratch adds and nothing beside it', () async {
      final samples = [
        for (var i = 0; i < 60; i++) _sample([if (i < 40) 300]),
      ];
      final (found, frames) = await correct(samples);
      expect(found, 1);
      expect(frames, hasLength(41));
      const row = _lumaSize + 9 * _chromaWidth;
      expect(frames[20][row + 300] - 128, closeTo(_blue, 2));
      expect(frames[20][row + 340], 128);
      expect(frames[20].take(_lumaSize), everyElement(128));
      expect(frames.last, everyElement(128));
    });

    test('are a single neutral frame without scratches', () async {
      final (found, frames) = await correct(List.filled(50, _sample()));
      expect(found, 0);
      expect(frames.single, everyElement(128));
    });
  });
}
