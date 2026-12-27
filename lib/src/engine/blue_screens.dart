import 'dart:math' as math;

import 'package:open_video_enhancer/src/engine/video_info.dart';

/// A frame that is filled with the blue of a video recorder. It is not
/// [isPlain] when a small part of it shows something else, such as the words
/// `TAPE END`.
typedef BlueFrame = ({
  Duration time,
  bool isPlain,
  ({double y, double u, double v}) color,
});

/// A stored frame of a movie.
typedef StoredFrame = ({Duration time, int size, bool isKey});

/// Finds the blue screens that a video recorder shows where a tape holds no
/// picture.
///
/// The recorder draws them itself, so every pixel has the same strong blue.
/// Nothing that a camera filmed is that even. Some recorders write a few
/// words on it, which only counts next to a plain screen of the same blue,
/// because a title on a blue background belongs to the movie.
class BlueScreens {
  const BlueScreens._();

  /// The least blue chroma of a blue screen. A clear sky stays below 170.
  static const _leastBlue = 190;

  /// The least red chroma of a blue screen. The blue is pure, while the sky,
  /// water and films with a blue cast lean toward cyan.
  static const _leastRed = 100;

  /// The largest difference between two pixels of a blue screen, which
  /// leaves room for the noise of a copied tape.
  static const _tolerance = 12;

  /// The largest difference between two frames of the same blue.
  static const _sameBlue = 4;

  /// The fewest plain frames in a row that count as a blue screen.
  static const fewestFrames = 5;

  /// Blue screens this close together are joined, because only torn frames
  /// of a tape that is about to start fit in between.
  static const _shortestPicture = Duration(milliseconds: 300);

  static const _stats = 'lavfi.signalstats';

  static const _measure = 'scale=32:24:flags=area,format=yuv444p,signalstats';

  /// The filters that print the values of the frames that may be blue
  /// screens. They leave out the edges of [picture], where a tape has noise.
  static String scanFilters(CropRect picture) =>
      'crop=$picture,crop=iw*0.9:ih*0.9,$_measure,'
      'metadata=select:key=$_stats.ULOW:value=${_leastBlue - 1}'
      ':function=greater,'
      'metadata=print:file=-:direct=1';

  static final _timePattern = RegExp(r'pts_time:(-?[\d.]+)');
  static final _valuePattern = RegExp(
    r'^lavfi\.signalstats\.([YUV](?:MIN|LOW|AVG|HIGH|MAX))=([\d.]+)',
  );

  /// The blue frames in what [scanFilters] printed for a part of the movie
  /// that begins at [start].
  static List<BlueFrame> parse(String output, Duration start) => [
    for (final (time, values) in _read(output, start))
      if (_isEven(values, 'LOW', 'HIGH') && values['VLOW']! >= _leastRed)
        (
          time: time,
          isPlain: _isEven(values, 'MIN', 'MAX'),
          color: (y: values['YLOW']!, u: values['ULOW']!, v: values['VLOW']!),
        ),
  ];

  static Iterable<(Duration, Map<String, double>)> _read(
    String output,
    Duration start,
  ) sync* {
    Duration? time;
    var values = <String, double>{};
    for (final line in output.split('\n')) {
      if (_timePattern.firstMatch(line) case final match?) {
        if (time != null && values.isNotEmpty) {
          yield (time, values);
        }
        values = {};
        time =
            start +
            Duration(microseconds: (double.parse(match[1]!) * 1e6).round());
      } else if (_valuePattern.firstMatch(line) case final match?) {
        values[match[1]!] = double.parse(match[2]!);
      }
    }
    if (time != null && values.isNotEmpty) {
      yield (time, values);
    }
  }

  static bool _isEven(Map<String, double> values, String low, String high) =>
      const ['Y', 'U', 'V'].every((plane) {
        final least = values['$plane$low'];
        final most = values['$plane$high'];
        return least != null && most != null && most - least <= _tolerance;
      });

  /// The filters that [survey] needs, on the whole frame.
  static const surveyFilters =
      'metadata=delete,$_measure,metadata=print:file=-:direct=1';

  /// The least average blue chroma of a frame that a blue screen fills a
  /// quarter of, where gray is 128.
  static const _leastAverage = 128 + (_leastBlue - 128) / 4;

  /// The times of the frames that [surveyFilters] printed, for a part of the
  /// movie that begins at [start], and that may hold a blue screen: the
  /// bluest tenth of the frame has one even blue.
  static List<Duration> survey(String output, Duration start) => [
    for (final (time, values) in _read(output, start))
      if (values
          case {
            'UAVG': final average,
            'UHIGH': final high,
            'UMAX': final most,
            'VAVG': final red,
          }
          when average >= _leastAverage &&
              red >= _leastRed &&
              high >= _leastBlue &&
              most - high <= _tolerance)
        time,
  ];

  /// The parts between the key frames around each of the [seen] frames.
  static List<Stretch> around(
    List<Duration> seen,
    List<StoredFrame> stored,
    Duration duration,
  ) {
    final keys = [
      for (final frame in stored)
        if (frame.isKey) frame.time,
    ];
    final stretches = <Stretch>[];
    var next = 0;
    for (final time in seen) {
      while (next < keys.length && keys[next] <= time + _rounding) {
        next++;
      }
      final start = next < 2 ? Duration.zero : keys[next - 2];
      final end = next < keys.length ? keys[next] : duration;
      if (stretches.lastOrNull case final last? when start <= last.end) {
        stretches.last = (start: last.start, end: end);
      } else {
        stretches.add((start: start, end: end));
      }
    }
    return stretches;
  }

  static const _rounding = Duration(milliseconds: 1);

  /// How much smaller than the average a frame has to be stored to look
  /// still.
  static const _stillShare = 0.25;

  /// How much smaller than the average the blue frames of a movie have to be
  /// stored to stand out from other still pictures.
  static const _blueShare = 0.02;

  /// How long a movie has to look like a blue screen where its blue frames do
  /// not stand out, or where more than [_manyStills] parts look like that.
  static const _longStill = Duration(seconds: 1);

  static const _manyStills = 200;

  /// Kept around every still stretch, whose first frame is stored larger.
  static const _margin = Duration(milliseconds: 500);

  /// Still stretches this close together are looked at in one go.
  static const _nearby = Duration(seconds: 5);

  /// The parts of a movie outside of the [scanned] ones that may hold more
  /// blue screens like those of the [found] frames, judged by the size the
  /// frames are [stored] with. Nothing changes in a blue screen, so that most
  /// codecs need only a few bytes for each of its frames.
  static List<Stretch> candidates(
    List<StoredFrame> stored,
    List<BlueFrame> found, {
    List<Stretch> scanned = const [],
  }) {
    final times = {for (final frame in found) frame.time.inMilliseconds};
    final blue = [
      for (final frame in stored)
        if (!frame.isKey && times.contains(frame.time.inMilliseconds))
          frame.size,
    ]..sort();
    if (blue.isEmpty) {
      return const [];
    }
    final average =
        stored.fold(0, (sum, frame) => sum + frame.size) / stored.length;
    final standsOut = _middle(blue) <= average * _blueShare;
    final largestMiddle = _middle(blue) * (standsOut ? 1.1 : 1.5);
    final limit = math.max(
      average * _stillShare,
      blue[blue.length * 98 ~/ 100] * 1.2,
    );
    final alike = <Stretch>[];
    var first = 0;
    for (var index = 0; index <= stored.length; index++) {
      if (index < stored.length && stored[index].size <= limit) {
        continue;
      }
      if (index - first >= fewestFrames - 1) {
        final still = stored.sublist(first, index);
        final sizes = [for (final frame in still) frame.size]..sort();
        if (_middle(sizes) <= largestMiddle) {
          alike.add((start: still.first.time, end: still.last.time));
        }
      }
      first = index + 1;
    }
    final shortest = standsOut && alike.length <= _manyStills
        ? Duration.zero
        : _longStill;
    final stretches = <Stretch>[];
    for (final still in alike) {
      if (still.end - still.start < shortest ||
          scanned.any(
            (part) => still.start >= part.start && still.end <= part.end,
          )) {
        continue;
      }
      final start = still.start - _margin;
      final end = still.end + _margin;
      if (stretches.lastOrNull case final last?
          when start - last.end < _nearby) {
        stretches.last = (start: last.start, end: end);
      } else {
        stretches.add((
          start: start < Duration.zero ? Duration.zero : start,
          end: end,
        ));
      }
    }
    return stretches;
  }

  static int _middle(List<int> sorted) => sorted[sorted.length ~/ 2];

  /// Joins the blue [frames] of a movie with [frameRate] into stretches.
  static List<Stretch> find(List<BlueFrame> frames, double frameRate) {
    final frame = Duration(microseconds: (1e6 / frameRate).round());
    final runs = <_Run>[];
    for (final blue in frames) {
      if (runs.lastOrNull case final run?
          when blue.time - run.end < frame * 0.5 && run.matches(blue)) {
        run
          ..end = blue.time + frame
          ..count += 1;
      } else {
        runs.add(_Run(blue, blue.time + frame));
      }
    }
    for (final run in runs) {
      run.isScreen = run.first.isPlain && run.count >= fewestFrames;
    }
    void spread(Iterable<_Run> ordered) {
      _Run? before;
      for (final run in ordered) {
        if (before != null && before.isScreen && run.continues(before)) {
          run.isScreen = true;
        }
        before = run;
      }
    }

    spread(runs);
    spread(runs.reversed);
    final stretches = <Stretch>[];
    for (final run in runs.where((run) => run.isScreen)) {
      if (stretches.lastOrNull case final last?
          when run.first.time - last.end < _shortestPicture) {
        stretches.last = (start: last.start, end: run.end);
      } else {
        stretches.add((start: run.first.time, end: run.end));
      }
    }
    return stretches;
  }
}

/// Blue frames in a row that look the same.
class _Run {
  _Run(this.first, this.end);

  final BlueFrame first;
  Duration end;
  int count = 1;
  bool isScreen = false;

  bool matches(BlueFrame frame) =>
      frame.isPlain == first.isPlain && _hasColorOf(frame);

  /// Whether this run and [other] show the same blue with next to nothing in
  /// between.
  bool continues(_Run other) {
    final gap = first.time > other.first.time
        ? first.time - other.end
        : other.first.time - end;
    return gap < BlueScreens._shortestPicture && _hasColorOf(other.first);
  }

  bool _hasColorOf(BlueFrame frame) =>
      (frame.color.y - first.color.y).abs() <= BlueScreens._sameBlue &&
      (frame.color.u - first.color.u).abs() <= BlueScreens._sameBlue &&
      (frame.color.v - first.color.v).abs() <= BlueScreens._sameBlue;
}
