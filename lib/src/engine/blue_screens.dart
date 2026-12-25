import 'package:open_video_enhancer/src/engine/video_info.dart';

/// Finds the blue screens that a video recorder shows where a tape holds no
/// picture.
///
/// The recorder draws them itself, so every pixel has the same strong blue.
/// Nothing that a camera filmed is that even, and a title on a blue
/// background is not either.
class BlueScreens {
  const BlueScreens._();

  /// The least blue chroma of a blue screen. A clear sky stays below 170.
  static const _leastBlue = 190;

  /// The largest difference between two pixels of a blue screen, which
  /// leaves room for the noise of a copied tape.
  static const _tolerance = 12;

  /// The fewest frames in a row that count as a blue screen.
  static const fewestFrames = 5;

  /// Blue screens this close together are joined, because only torn frames
  /// of a tape that is about to start fit in between.
  static const _shortestPicture = Duration(milliseconds: 300);

  static const _stats = 'lavfi.signalstats';

  /// The filters that print the values of the frames that may be blue
  /// screens. They leave out the edges of [picture], where a tape has noise.
  static String scanFilters(CropRect picture) =>
      'crop=$picture,crop=iw*0.9:ih*0.9,scale=32:24:flags=area,'
      'format=yuv444p,signalstats,'
      'metadata=select:key=$_stats.UMIN:value=${_leastBlue - 1}'
      ':function=greater,'
      'metadata=print:file=-:direct=1';

  static final _timePattern = RegExp(r'pts_time:(-?[\d.]+)');
  static final _valuePattern = RegExp(
    r'^lavfi\.signalstats\.([YUV](?:MIN|MAX))=([\d.]+)',
  );

  /// The times of the blue frames in what [scanFilters] printed for a part
  /// of the movie that begins at [start].
  static List<Duration> parse(String output, Duration start) {
    final frames = <Duration>[];
    Duration? time;
    final values = <String, double>{};
    void finish() {
      if (time case final time? when _isBlue(values)) {
        frames.add(start + time);
      }
      values.clear();
    }

    for (final line in output.split('\n')) {
      if (_timePattern.firstMatch(line) case final match?) {
        finish();
        time = Duration(microseconds: (double.parse(match[1]!) * 1e6).round());
      } else if (_valuePattern.firstMatch(line) case final match?) {
        values[match[1]!] = double.parse(match[2]!);
      }
    }
    finish();
    return frames;
  }

  static bool _isBlue(Map<String, double> values) =>
      const ['Y', 'U', 'V'].every((plane) {
        final least = values['${plane}MIN'];
        final most = values['${plane}MAX'];
        return least != null && most != null && most - least <= _tolerance;
      });

  /// The filters that [mayHold] needs, on the whole frame.
  static const surveyFilters =
      'signalstats,metadata=print:key=$_stats.UAVG:file=-:direct=1';

  /// The least average blue chroma of a frame that a blue screen fills a
  /// quarter of, where gray is 128.
  static const _leastAverage = 128 + (_leastBlue - 128) / 4;

  static final _averagePattern = RegExp(
    r'^lavfi\.signalstats\.UAVG=([\d.]+)',
    multiLine: true,
  );

  /// Whether one of the frames that [surveyFilters] printed is blue enough
  /// for a blue screen.
  static bool mayHold(String output) => _averagePattern
      .allMatches(output)
      .map((match) => double.tryParse(match[1]!))
      .nonNulls
      .any((average) => average >= _leastAverage);

  /// How much smaller than usual a frame has to be stored to look still.
  static const _stillShare = 0.25;

  /// Kept around every still stretch, whose first frame is stored larger.
  static const _margin = Duration(milliseconds: 500);

  /// Still stretches this close together are looked at in one go.
  static const _nearby = Duration(seconds: 5);

  /// The parts of a movie that may hold blue screens, judged by the size
  /// its [packets] are stored with: nothing changes in a blue screen, so
  /// that most codecs need only a few bytes for each of its frames.
  static List<Stretch> candidates(List<({Duration time, int size})> packets) {
    if (packets.isEmpty) {
      return const [];
    }
    final ordered = [...packets]..sort((a, b) => a.time.compareTo(b.time));
    final sizes = [for (final packet in ordered) packet.size]..sort();
    final limit = sizes[sizes.length ~/ 2] * _stillShare;
    final stretches = <Stretch>[];
    var first = 0;
    for (var index = 0; index <= ordered.length; index++) {
      if (index < ordered.length && ordered[index].size < limit) {
        continue;
      }
      if (index - first >= fewestFrames - 1) {
        final start = ordered[first].time - _margin;
        final end = ordered[index - 1].time + _margin;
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
      first = index + 1;
    }
    return stretches;
  }

  /// Joins the blue [frames] of a movie with [frameRate] into stretches.
  static List<Stretch> find(List<Duration> frames, double frameRate) {
    final frame = Duration(microseconds: (1e6 / frameRate).round());
    final runs = <({Duration start, Duration end, int count})>[];
    for (final time in frames) {
      if (runs.lastOrNull case final run? when time - run.end < frame * 0.5) {
        runs.last = (start: run.start, end: time + frame, count: run.count + 1);
      } else {
        runs.add((start: time, end: time + frame, count: 1));
      }
    }
    final stretches = <Stretch>[];
    for (final run in runs.where((run) => run.count >= fewestFrames)) {
      if (stretches.lastOrNull case final last?
          when run.start - last.end < _shortestPicture) {
        stretches.last = (start: last.start, end: run.end);
      } else {
        stretches.add((start: run.start, end: run.end));
      }
    }
    return stretches;
  }
}
