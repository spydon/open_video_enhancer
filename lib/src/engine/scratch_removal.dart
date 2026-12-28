import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

/// A vertical scratch that was followed from frame to frame.
class ScratchTrack {
  ScratchTrack._(this.channel, this.sign, this._firstFrame, double column)
    : _columns = ListQueue.of([column]);

  /// The plane that shows the scratch the clearest: 0 for the luma and 1 for
  /// the blue chroma.
  final int channel;

  /// 1 when the scratch raises the values of that plane, -1 when it lowers
  /// them.
  final int sign;

  int _firstFrame;
  final ListQueue<double> _columns;

  /// The frames in which the scratch was seen rather than guessed.
  var _seen = 1;

  int get firstFrame => _firstFrame;

  int get lastFrame => _firstFrame + _columns.length - 1;

  int get length => _columns.length;

  bool covers(int frame) => frame >= firstFrame && frame <= lastFrame;

  /// Where the scratch is in [frame], in columns of the chroma planes.
  double columnAt(int frame) => _columns.elementAt(frame - _firstFrame);

  /// Moves the end of the scratch to [column] in [frame], and passes evenly
  /// through the frames in between.
  void _extendTo(int frame, double column) {
    _seen++;
    if (frame > lastFrame) {
      final from = _columns.last;
      final gap = frame - lastFrame;
      for (var i = 1; i <= gap; i++) {
        _columns.addLast(from + (column - from) * i / gap);
      }
    } else {
      final from = _columns.first;
      final gap = _firstFrame - frame;
      for (var i = 1; i <= gap; i++) {
        _columns.addFirst(from + (column - from) * i / gap);
      }
      _firstFrame = frame;
    }
  }
}

/// Removes the vertical scratches that a projector or a scanner draws along
/// a film.
///
/// Such a scratch stays at nearly the same place for many frames and runs
/// through most of the height of the picture, whatever the picture shows. It
/// adds about the same color and brightness everywhere, so it is subtracted
/// rather than painted over, which keeps the edges it crosses.
///
/// A measuring pass writes every frame at its full width but only [rows]
/// rows high, which averages the picture away and leaves the scratches. They
/// are followed through the movie, and what they add is written to a small
/// movie of corrections, which ffmpeg stretches to the full height and
/// subtracts. The grain is in neither of the two and stays as it is.
abstract final class ScratchRemoval {
  /// The rows of the luma plane of a sample. The chroma planes have half.
  static const rows = 36;

  static const _chromaRows = rows ~/ 2;

  /// The width of the picture that the distances below are meant for.
  static const _referenceWidth = 1440;

  /// How a scratch looks in the planes. A scratch in the emulsion of a color
  /// film takes its yellow layer away first, which leaves it blue. Other
  /// scratches and those of black and white film are lighter or darker than
  /// the picture.
  ///
  /// A line has to stand out from both of its sides by the threshold in
  /// enough of the [_chromaRows] rows, and in fewer of them where a scratch
  /// that was found already goes on. Edges of things are common in the luma,
  /// so it takes more rows and more time there.
  static const _looks = [
    (channel: 1, sign: 1, threshold: 1.0, rows: 10, fewest: 5, patience: 1),
    (channel: 0, sign: 1, threshold: 3.0, rows: 16, fewest: 11, patience: 2),
    (channel: 0, sign: -1, threshold: 3.0, rows: 16, fewest: 11, patience: 2),
  ];

  static double _thresholdOf(int channel) =>
      _looks.firstWhere((look) => look.channel == channel).threshold;

  /// How far a scratch may move from one frame to the next, in chroma
  /// columns at the reference width.
  static const _reach = 3.0;

  /// The frames a scratch may be hidden for before it counts as ended.
  static const _longestGap = 10;

  /// The seconds that a scratch has to last.
  static const shortest = 1.5;

  /// The share of a stretch of movie that is shorter than that, such as a
  /// preview, which a scratch has to last.
  static const _shortestShare = 0.6;

  /// The share of its frames in which a scratch has to be seen.
  static const _seenShare = 0.5;

  /// Half the width of what is corrected, in luma columns at the reference
  /// width.
  static const _halfWidth = 14;

  /// The columns beside it that tell what the picture looks like there.
  static const _sideWidth = 4;

  /// Writes the samples that [writeCorrections] reads.
  static const measureFilters = 'scale=iw:$rows:flags=area,format=yuv420p';

  /// The space in bytes that the samples and the corrections of [frames]
  /// frames take together.
  static int spaceFor(int frames, int width) =>
      frames * 2 * (_frameBytes(width) + _frameMark.length);

  static int _chromaWidth(int width) => (width + 1) ~/ 2;

  static int _frameBytes(int width) =>
      width * rows + 2 * _chromaWidth(width) * _chromaRows;

  static final Uint8List _frameMark = ascii.encode('FRAME\n');

  /// The filters that subtract the [corrections] from a picture of [width] by
  /// [height] pixels. The value is escaped for a filter graph already. The
  /// corrections carry the range of the picture, [fullRange] or not, as
  /// ffmpeg would convert them to it otherwise.
  static String filters(
    String corrections,
    int width,
    int height, {
    bool fullRange = false,
  }) =>
      'null[sr_p];'
      'movie=$corrections,setparams=range=${fullRange ? 'pc' : 'tv'},'
      'scale=$width:$height:flags=bilinear,'
      'format=yuv420p[sr_c];'
      '[sr_p][sr_c]blend=all_mode=grainextract';

  /// Finds the scratches in the [samples] of a movie that is [width] pixels
  /// wide and writes what they add to every frame to [corrections]. Returns
  /// the number of scratches.
  static Future<int> writeCorrections({
    required String samples,
    required String corrections,
    required int width,
    required int frameRateNumerator,
    required int frameRateDenominator,
  }) => Isolate.run(() {
    final input = File(samples).openSync();
    final output = File(corrections).openSync(mode: FileMode.write);
    try {
      final frames = input.lengthSync() ~/ _frameBytes(width);
      final frame = Uint8List(_frameBytes(width));
      final finder = ScratchFinder(
        width,
        frameRate: frameRateNumerator / frameRateDenominator,
      );
      for (var i = 0; i < frames; i++) {
        input.readIntoSync(frame);
        finder.add(frame);
      }
      final tracks = finder.finish();
      output.writeFromSync(
        ascii.encode(
          'YUV4MPEG2 W$width H$rows F$frameRateNumerator:$frameRateDenominator '
          'Ip A1:1 C420mpeg2\n',
        ),
      );
      final measurers = [
        for (final track in tracks) _ScratchMeasurer(track, width),
      ];
      final last = tracks.fold(-1, (last, t) => math.max(last, t.lastFrame));
      final correction = Uint8List(_frameBytes(width));
      input.setPositionSync(0);
      // ffmpeg repeats the last frame, so one neutral frame ends the file.
      for (var i = 0; i <= last + 1; i++) {
        correction.fillRange(0, correction.length, 128);
        if (i < frames) {
          input.readIntoSync(frame);
          for (final measurer in measurers) {
            if (measurer.track.covers(i)) {
              measurer.correct(i, frame, correction);
            }
          }
        }
        output
          ..writeFromSync(_frameMark)
          ..writeFromSync(correction);
      }
      return tracks.length;
    } finally {
      input.closeSync();
      output.closeSync();
      File(samples).deleteSync();
    }
  });
}

typedef _Line = ({
  int channel,
  int sign,
  double column,
  double strength,
  bool clear,
});

/// Finds the scratches in the samples of a movie.
class ScratchFinder {
  ScratchFinder(this.width, {required this.frameRate})
    : _columns = ScratchRemoval._chromaWidth(width),
      _scale = width / ScratchRemoval._referenceWidth;

  final int width;
  final double frameRate;
  final int _columns;
  final double _scale;

  /// The lines of every frame, the strongest first.
  final _lines = <List<_Line>>[];

  late final _core = (1.5 * _scale).floor();
  late final _near = math.max(_core + 2, (7 * _scale).round());
  late final _far = math.max(_near + 1, (11 * _scale).round());
  late final double _reach = math.max(1.5, ScratchRemoval._reach * _scale);
  late final _sums = Int32List(_columns + 1);
  late final _above = Uint8List(_columns);
  late final _below = Uint8List(_columns);
  late final _aboveSum = Float64List(_columns);
  late final _belowSum = Float64List(_columns);

  /// Looks for lines in the next frame.
  void add(Uint8List frame) {
    final found = [..._find(frame, 1), ..._find(frame, 0)]
      ..sort((a, b) => b.strength.compareTo(a.strength));
    final lines = <_Line>[];
    for (final line in found) {
      // One scratch can show in several planes.
      if (lines.every((other) => _apart(other.column, line.column))) {
        lines.add(line);
      }
    }
    _lines.add(lines);
  }

  bool _apart(double a, double b) => (a - b).abs() >= _near;

  /// The scratches, once every frame was added: the lines that last long
  /// enough, followed to where they can no longer be seen at all.
  List<ScratchTrack> finish() {
    final tracks = <ScratchTrack>[];
    var open = <ScratchTrack>[];
    for (final (frame, lines) in _lines.indexed) {
      final left = [...lines];
      for (final track in open) {
        final gap = frame - track.lastFrame;
        if (_nearest(left, track, track._columns.last, gap) case final line?) {
          track._extendTo(frame, line.column);
          left.remove(line);
        }
      }
      for (final line in left) {
        if (line.clear &&
            open.every(
              (track) =>
                  track.lastFrame < frame ||
                  _apart(track._columns.last, line.column),
            )) {
          final track = ScratchTrack._(
            line.channel,
            line.sign,
            frame,
            line.column,
          );
          open.add(track);
          tracks.add(track);
        }
      }
      open = [
        for (final track in open)
          if (frame - track.lastFrame < ScratchRemoval._longestGap) track,
      ];
    }
    final enough = math.min(
      ScratchRemoval.shortest * frameRate,
      ScratchRemoval._shortestShare * _lines.length,
    );
    final scratches = [
      for (final track in tracks)
        if (track.length >= enough * _patience(track) &&
            track._seen >= track.length * ScratchRemoval._seenShare)
          track,
    ];
    for (final track in scratches) {
      _followBack(track, scratches);
    }
    return scratches;
  }

  static int _patience(ScratchTrack track) => ScratchRemoval._looks
      .firstWhere((look) => look.channel == track.channel)
      .patience;

  /// The line that goes on with [track], which was at [column] [gap] frames
  /// away.
  _Line? _nearest(
    List<_Line> lines,
    ScratchTrack track,
    double column,
    int gap,
  ) {
    _Line? nearest;
    var shortest = _reach * math.sqrt(gap);
    for (final line in lines) {
      final distance = (line.column - column).abs();
      if (line.channel == track.channel &&
          line.sign == track.sign &&
          distance <= shortest) {
        shortest = distance;
        nearest = line;
      }
    }
    return nearest;
  }

  /// Follows [track] back from where it stood out clearly for the first
  /// time, until it is gone or reaches another of the [scratches].
  void _followBack(ScratchTrack track, List<ScratchTrack> scratches) {
    for (
      var frame = track.firstFrame - 1;
      frame >= 0 && track.firstFrame - frame <= ScratchRemoval._longestGap;
      frame--
    ) {
      final column = track._columns.first;
      if (scratches.any(
        (other) =>
            other != track &&
            other.covers(frame) &&
            !_apart(other.columnAt(frame), column),
      )) {
        return;
      }
      final gap = track.firstFrame - frame;
      if (_nearest(_lines[frame], track, column, gap) case final line?) {
        track._extendTo(frame, line.column);
      }
    }
  }

  /// The columns in which most rows of the plane [channel] stand out from
  /// both sides.
  Iterable<_Line> _find(Uint8List frame, int channel) sync* {
    const chromaRows = ScratchRemoval._chromaRows;
    final threshold = ScratchRemoval._thresholdOf(channel);
    _above.fillRange(0, _columns, 0);
    _below.fillRange(0, _columns, 0);
    _aboveSum.fillRange(0, _columns, 0);
    _belowSum.fillRange(0, _columns, 0);
    final coreWidth = 2 * _core + 1;
    final sideWidth = _far - _near + 1;
    // The luma is summed over the two columns and two rows of a chroma pixel.
    final unit = channel == 0 ? 4 : 1;
    for (var row = 0; row < chromaRows; row++) {
      var sum = 0;
      if (channel == 0) {
        final top = 2 * row * width;
        for (var x = 0; x < _columns; x++) {
          final right = math.min(2 * x + 1, width - 1);
          sum +=
              frame[top + 2 * x] +
              frame[top + right] +
              frame[top + width + 2 * x] +
              frame[top + width + right];
          _sums[x + 1] = sum;
        }
      } else {
        final start =
            width * ScratchRemoval.rows +
            ((channel - 1) * chromaRows + row) * _columns;
        for (var x = 0; x < _columns; x++) {
          sum += frame[start + x];
          _sums[x + 1] = sum;
        }
      }
      for (var x = _far; x < _columns - _far; x++) {
        final core =
            (_sums[x + _core + 1] - _sums[x - _core]) / (coreWidth * unit);
        final left =
            (_sums[x - _near + 1] - _sums[x - _far]) / (sideWidth * unit);
        final right =
            (_sums[x + _far + 1] - _sums[x + _near]) / (sideWidth * unit);
        final above = core - math.max(left, right);
        final below = math.min(left, right) - core;
        if (above > threshold) {
          _above[x]++;
          _aboveSum[x] += above;
        } else if (below > threshold) {
          _below[x]++;
          _belowSum[x] += below;
        }
      }
    }
    for (final look in ScratchRemoval._looks) {
      if (look.channel != channel) {
        continue;
      }
      final (counts, sums) = look.sign > 0
          ? (_above, _aboveSum)
          : (_below, _belowSum);
      for (var x = _far; x < _columns - _far; x++) {
        if (counts[x] < look.fewest) {
          continue;
        }
        var highest = true;
        for (var d = 1; d <= _near && highest; d++) {
          highest =
              (x - d < 0 || sums[x - d] < sums[x]) &&
              (x + d >= _columns || sums[x + d] <= sums[x]);
        }
        if (highest) {
          yield (
            channel: channel,
            sign: look.sign,
            column: x.toDouble(),
            strength: sums[x] / threshold,
            clear: counts[x] >= look.rows,
          );
        }
      }
    }
  }
}

/// Measures what one scratch adds to every row of a frame.
class _ScratchMeasurer {
  _ScratchMeasurer(this.track, this.width);

  /// How much of the shape of the scratch comes from the frames before.
  static const _memory = 0.7;

  /// How strongly a scratch is held to a straight line.
  static const _straightness = 4.0;

  final ScratchTrack track;
  final int width;

  late final _scale = width / ScratchRemoval._referenceWidth;
  late final _half = math.max(4, (ScratchRemoval._halfWidth * _scale).round());
  late final _side = math.max(2, (ScratchRemoval._sideWidth * _scale).round());

  /// The usual shape of the scratch in each plane.
  final _shapes = List<Float64List?>.filled(3, null);

  void correct(int frame, Uint8List sample, Uint8List correction) {
    final column = track.columnAt(frame);
    final centers = _centers(sample, column);
    var offset = 0;
    for (var channel = 0; channel < 3; channel++) {
      final luma = channel == 0;
      final columns = luma ? width : ScratchRemoval._chromaWidth(width);
      final planeRows = luma ? ScratchRemoval.rows : ScratchRemoval._chromaRows;
      _correctPlane(
        channel: channel,
        sample: Uint8List.sublistView(
          sample,
          offset,
          offset + columns * planeRows,
        ),
        correction: Uint8List.sublistView(
          correction,
          offset,
          offset + columns * planeRows,
        ),
        columns: columns,
        planeRows: planeRows,
        center: (row) =>
            luma ? 2 * centers((row - 0.5) / 2) + 0.5 : centers(row.toDouble()),
      );
      offset += columns * planeRows;
    }
  }

  /// Where the scratch is in every row: near a straight line through the
  /// places where it stands out the most around [column]. In chroma columns, by
  /// the row of the chroma planes.
  double Function(double row) _centers(Uint8List sample, double column) {
    const chromaRows = ScratchRemoval._chromaRows;
    final columns = ScratchRemoval._chromaWidth(width);
    final reach = math.max(2, (4 * _scale).round());
    final side = math.max(reach + 2, (9 * _scale).round());
    double at(int row, int x) {
      final clamped = x.clamp(0, columns - 1);
      if (track.channel > 0) {
        return sample[width * ScratchRemoval.rows +
                ((track.channel - 1) * chromaRows + row) * columns +
                clamped]
            .toDouble();
      }
      final right = math.min(2 * clamped + 1, width - 1);
      return (sample[2 * row * width + 2 * clamped] +
              sample[2 * row * width + right] +
              sample[(2 * row + 1) * width + 2 * clamped] +
              sample[(2 * row + 1) * width + right]) /
          4;
    }

    final middle = column.round();
    final points = <({double row, double offset, double weight})>[];
    for (var row = 0; row < chromaRows; row++) {
      final left = at(row, middle - side);
      final right = at(row, middle + side);
      var weights = 0.0;
      var moment = 0.0;
      var peak = 0.0;
      final heights = [
        for (var d = -reach; d <= reach; d++)
          track.sign *
              (at(row, middle + d) -
                  left -
                  (right - left) * (d + side) / (2 * side)),
      ];
      for (final height in heights) {
        peak = math.max(peak, height);
      }
      for (final (index, height) in heights.indexed) {
        final weight = math.max(0.0, height - peak / 2);
        weights += weight;
        moment += weight * (index - reach);
      }
      if (peak > ScratchRemoval._thresholdOf(track.channel)) {
        points.add((
          row: row.toDouble(),
          offset: moment / weights,
          weight: math.min(peak, 10),
        ));
      }
    }
    if (points.length < 4) {
      return (_) => column;
    }
    final offsets = [for (final point in points) point.offset]..sort();
    final usual = offsets[offsets.length ~/ 2];
    points.removeWhere(
      (point) => (point.offset - usual).abs() > math.max(1, 2 * _scale),
    );
    var w = 0.0;
    var wx = 0.0;
    var wy = 0.0;
    for (final point in points) {
      w += point.weight;
      wx += point.weight * point.row;
      wy += point.weight * point.offset;
    }
    var sxx = 0.0;
    var sxy = 0.0;
    for (final point in points) {
      final dx = point.row - wx / w;
      sxx += point.weight * dx * dx;
      sxy += point.weight * dx * (point.offset - wy / w);
    }
    final slope = points.length >= 6 && sxx > 0 ? sxy / sxx : 0.0;
    double line(double row) => wy / w + slope * (row - wx / w);
    // A scratch wavers a little around that line.
    return (row) {
      var weights = _straightness;
      var wavers = 0.0;
      for (final point in points) {
        final distance = (point.row - row) / 1.5;
        final weight = point.weight * math.exp(-distance * distance / 2);
        weights += weight;
        wavers += weight * (point.offset - line(point.row));
      }
      return middle + line(row) + wavers / weights;
    };
  }

  void _correctPlane({
    required int channel,
    required Uint8List sample,
    required Uint8List correction,
    required int columns,
    required int planeRows,
    required double Function(int row) center,
  }) {
    final luma = channel == 0;
    final half = luma ? _half : (_half + 1) ~/ 2;
    final side = luma ? _side : math.max(1, _side ~/ 2);
    final size = 2 * half + 1;
    final centers = [for (var row = 0; row < planeRows; row++) center(row)];
    double at(int row, double x) {
      final clamped = x.clamp(0.0, columns - 1.0);
      final left = clamped.floor();
      final right = math.min(left + 1, columns - 1);
      final share = clamped - left;
      return sample[row * columns + left] * (1 - share) +
          sample[row * columns + right] * share;
    }

    // What stands out from a straight line between the two sides.
    final steps = Float64List(planeRows);
    final excess = [
      for (var row = 0; row < planeRows; row++)
        () {
          var left = 0.0;
          var right = 0.0;
          for (var d = 1; d <= side; d++) {
            left += at(row, centers[row] - half - d) / side;
            right += at(row, centers[row] + half + d) / side;
          }
          steps[row] = (right - left).abs();
          return Float64List.fromList([
            for (var d = -half; d <= half; d++)
              at(row, centers[row] + d) -
                  left -
                  (right - left) * (d + half + 1) / (2 * half + 2),
          ]);
        }(),
    ];

    final median = Float64List.fromList([
      for (var d = 0; d < size; d++)
        _median([for (final row in excess) row[d]]),
    ]);
    final before = _shapes[channel];
    final shape = before == null
        ? median
        : Float64List.fromList([
            for (var d = 0; d < size; d++)
              _memory * before[d] + (1 - _memory) * median[d],
          ]);
    _shapes[channel] = shape;

    final mean = shape.fold(0.0, (sum, v) => sum + v) / size;
    var energy = 0.0;
    var peak = 0.0;
    for (final value in shape) {
      energy += (value - mean) * (value - mean);
      peak = math.max(peak, value.abs());
    }
    if (peak < 0.5) {
      return;
    }
    final fitted = [
      for (final row in excess)
        () {
          final rowMean = row.fold(0.0, (sum, v) => sum + v) / size;
          var product = 0.0;
          for (var d = 0; d < size; d++) {
            product += (row[d] - rowMean) * (shape[d] - mean);
          }
          return (product / energy).clamp(0.0, 1.8);
        }(),
    ];
    final calm = luma ? 12.0 : 5.0;
    final limit = peak + 2;
    for (var row = 0; row < planeRows; row++) {
      final amount = _median([
        fitted[math.max(0, row - 1)],
        fitted[row],
        fitted[math.min(planeRows - 1, row + 1)],
      ]);
      // Where both sides look alike there is no edge below the scratch, so
      // the rest of what stands out belongs to it as well.
      final rest =
          (1 - (steps[row] - calm) / calm).clamp(0.0, 1.0) *
          ((amount - 0.1) / 0.2).clamp(0.0, 1.0);
      final values = [
        for (var d = 0; d < size; d++)
          amount * shape[d] +
              rest * (excess[row][d] - amount * shape[d]).clamp(-limit, limit),
      ];
      final from = math.max(0, (centers[row] - half).ceil());
      final to = math.min(columns - 1, (centers[row] + half).floor());
      for (var x = from; x <= to; x++) {
        final place = x - centers[row] + half;
        final left = place.floor().clamp(0, size - 1);
        final right = math.min(left + 1, size - 1);
        final value =
            values[left] + (values[right] - values[left]) * (place - left);
        final index = row * columns + x;
        correction[index] = (correction[index] + value).round().clamp(0, 255);
      }
    }
  }

  static double _median(List<double> values) {
    values.sort();
    return values[values.length ~/ 2];
  }
}
