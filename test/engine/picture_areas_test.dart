import 'package:open_video_enhancer/src/engine/picture_areas.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';
import 'package:test/test.dart';

const _frame = CropRect(width: 852, height: 480, x: 0, y: 0);
const _small = CropRect(width: 474, height: 356, x: 0, y: 0);
const _large = CropRect(width: 640, height: 480, x: 0, y: 0);
const _dark = CropRect(width: 200, height: 120, x: 40, y: 60);

/// One frame every five seconds.
List<ScannedFrame> _scan(List<(CropRect, int)> stretches) {
  var index = 0;
  return [
    for (final (area, count) in stretches)
      for (var i = 0; i < count; i++)
        (time: Duration(seconds: 5 * index++), area: area),
  ];
}

List<(int, CropRect)> _find(List<(CropRect, int)> stretches) => [
  for (final area in PictureAreas.find(
    _scan(stretches),
    _frame,
    start: Duration.zero,
    end: const Duration(hours: 1),
  ))
    (area.start.inSeconds, area.crop),
];

void main() {
  test('reads the area of every frame that is not black', () {
    const output = '''
frame:0    pts:0       pts_time:0
lavfi.cropdetect.x1=0
lavfi.cropdetect.w=474
lavfi.cropdetect.h=356
lavfi.cropdetect.x=0
lavfi.cropdetect.y=0
frame:1    pts:15      pts_time:0.5
lavfi.cropdetect.w=-852
lavfi.cropdetect.h=-480
lavfi.cropdetect.x=852
lavfi.cropdetect.y=480
frame:2    pts:30      pts_time:1
lavfi.cropdetect.w=640
lavfi.cropdetect.h=480
lavfi.cropdetect.x=2
lavfi.cropdetect.y=0
''';
    expect(PictureAreas.parse(output, const Duration(seconds: 10)), [
      (time: const Duration(seconds: 10), area: _small),
      (
        time: const Duration(seconds: 11),
        area: const CropRect(width: 640, height: 480, x: 2, y: 0),
      ),
    ]);
  });

  test('finds recordings of different sizes in any order', () {
    expect(_find([(_small, 20), (_large, 20)]), [(0, _small), (100, _large)]);
    expect(_find([(_large, 20), (_small, 20), (_large, 8)]), [
      (0, _large),
      (100, _small),
      (200, _large),
    ]);
  });

  test('finds a very small picture in a corner but no title', () {
    const tiny = CropRect(width: 284, height: 214, x: 0, y: 0);
    const title = CropRect(width: 284, height: 214, x: 284, y: 133);
    expect(_find([(tiny, 20), (_large, 20)]), [(0, tiny), (100, _large)]);
    expect(_find([(title, 20), (_large, 20)]), [(0, _large)]);
  });

  test('covers the whole movie', () {
    final areas = PictureAreas.find(
      _scan([(_dark, 1), (_small, 20), (_large, 20)]),
      _frame,
      start: Duration.zero,
      end: const Duration(minutes: 5),
    );
    expect(areas.first.start, Duration.zero);
    expect(areas.first.end, areas.last.start);
    expect(areas.last.end, const Duration(minutes: 5));
  });

  test('does not take dark scenes for smaller recordings', () {
    expect(_find([(_dark, 2), (_small, 20), (_dark, 3), (_small, 9)]), [
      (0, _small),
    ]);
    expect(_find([(_small, 20), (_dark, 2), (_large, 20), (_dark, 30)]), [
      (0, _small),
      (110, _large),
    ]);
    expect(_find([(_large, 20), (_small, 3), (_large, 20)]), [(0, _large)]);
  });

  test('never cuts a larger picture, however short it is shown', () {
    expect(_find([(_small, 20), (_large, 1), (_small, 20)]), [
      (0, _small),
      (100, _large),
      (105, _small),
    ]);
  });

  test('ignores edges that move by a few pixels', () {
    const narrower = CropRect(width: 638, height: 480, x: 0, y: 0);
    expect(_find([(narrower, 9), (_large, 9), (narrower, 9)]), [(0, _large)]);
  });

  test('does not follow a picture that changes all the time', () {
    List<(int, CropRect)> changing(int large) => _find([
      for (var i = 0; i < PictureAreas.mostAreas; i++) ...[
        (_small, 6),
        (_large, large),
      ],
    ]);
    expect(changing(1), [(0, _small)]);
    expect(changing(2), isEmpty);
  });

  test('finds the picture between disturbances that keep returning', () {
    expect(
      _find([
        for (var i = 0; i < 9; i++) ...[(_small, 3), (_large, 1)],
      ]),
      [(0, _small)],
    );
  });

  test('can not tell the picture of a movie that is too short', () {
    expect(_find([(_small, 4)]), isEmpty);
  });

  test('leaves out disturbances but no short recording', () {
    List<(int, CropRect)> kept(int length) => [
      for (final area in PictureAreas.withoutDisturbances([
        const PictureArea(
          start: Duration.zero,
          end: Duration(seconds: 60),
          crop: _small,
        ),
        PictureArea(
          start: const Duration(seconds: 60),
          end: Duration(milliseconds: 60000 + length),
          crop: _large,
        ),
        PictureArea(
          start: Duration(milliseconds: 60000 + length),
          end: const Duration(seconds: 120),
          crop: _small,
        ),
      ], _frame))
        (area.end.inSeconds, area.crop),
    ];
    expect(kept(200), [(120, _small)]);
    expect(kept(3000), [(60, _small), (63, _large), (120, _small)]);
  });

  test('finds nothing in a movie that is black', () {
    expect(_find([]), isEmpty);
  });

  test('finds the frame of a change', () {
    final growing = _scan([(_small, 3), (_dark, 1), (_large, 2)]);
    expect(PictureAreas.change(growing, _small, _large)!.inSeconds, 20);
    final shrinking = _scan([(_large, 3), (_dark, 1), (_small, 2)]);
    expect(PictureAreas.change(shrinking, _large, _small)!.inSeconds, 15);
    expect(PictureAreas.change(_scan([(_dark, 4)]), _small, _large), isNull);
  });
}
