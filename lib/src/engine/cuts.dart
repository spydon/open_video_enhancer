import 'dart:math' as math;

import 'package:open_video_enhancer/src/engine/video_info.dart';

/// The parts that are cut out of the picture and the sound of a stretch of
/// movie. All times count from the start of that stretch.
///
/// Every cut removes a whole number of frames, so that the frames after it
/// keep their rhythm and the sound stays in step.
class Cuts {
  const Cuts._(this.stretches, [this._length]);

  static const none = Cuts._([]);

  /// Cuts [stretches] of the movie out of the [length] that is read from
  /// [start] on, at [frameRate] and not before [from]. A frame more goes on
  /// both sides, because restoring the cadence moves frames a little.
  /// Nothing is cut when no picture would be left.
  factory Cuts.of(
    List<Stretch> stretches, {
    required Duration start,
    required Duration length,
    required double frameRate,
    Duration from = Duration.zero,
  }) {
    double frames(Duration time) => time.inMicroseconds / 1e6 * frameRate;
    Duration time(double frames) =>
        Duration(microseconds: (frames / frameRate * 1e6).round());
    final first = frames(from).ceil();
    final last = frames(length).ceil();
    final cuts = <(int, int)>[];
    for (final stretch in stretches) {
      if (stretch.end <= start + from || stretch.start >= start + length) {
        continue;
      }
      final begin = math.max(first, frames(stretch.start - start).floor() - 1);
      final end = math.min(last, frames(stretch.end - start).ceil() + 1);
      if (cuts.lastOrNull case (final previous, final until)?
          when begin <= until) {
        cuts.last = (previous, math.max(until, end));
      } else if (end > begin) {
        cuts.add((begin, end));
      }
    }
    final removed = cuts.fold(0, (sum, cut) => sum + cut.$2 - cut.$1);
    if (removed >= last - first) {
      return none;
    }
    return Cuts._([
      for (final (begin, end) in cuts)
        (start: time(begin - 0.5), end: end == last ? length : time(end - 0.5)),
    ], length);
  }

  final List<Stretch> stretches;

  /// The end of the part that is read.
  final Duration? _length;

  bool get isEmpty => stretches.isEmpty;

  /// How much shorter the cuts make the movie.
  Duration get length => stretches.fold(
    Duration.zero,
    (sum, stretch) => sum + stretch.end - stretch.start,
  );

  /// When what is at [time] is shown once the parts before it are cut out.
  Duration shown(Duration time) => stretches.fold(
    time,
    (shown, stretch) => time <= stretch.start
        ? shown
        : shown - ((time < stretch.end ? time : stretch.end) - stretch.start),
  );

  /// The same cuts with times that count from [offset] on.
  Cuts from(Duration offset) => Cuts._(
    [
      for (final stretch in stretches)
        (start: stretch.start - offset, end: stretch.end - offset),
    ],
    switch (_length) {
      final length? => length - offset,
      null => null,
    },
  );

  /// Drops the frames inside the cuts and moves the others together.
  String get pictureFilters => 'select=$_kept,setpts=$_shifted';

  /// Does the same with the sound, a millisecond at a time.
  String get soundFilters =>
      'aresample=48000,asetnsamples=n=48:p=0,aselect=$_kept,'
      'asetpts=$_shifted,asetnsamples=n=1024:p=0';

  String get _kept => "'not(${stretches.map(_isInside).join('+')})'";

  /// A cut at the very end has no end of its own, because some movies show
  /// their last frame after the length that the file tells.
  String _isInside(Stretch stretch) => [
    'gte(t,${_seconds(stretch.start)})',
    if (stretch.end != _length) 'lt(t,${_seconds(stretch.end)})',
  ].join('*');

  String get _shifted =>
      "'round(PTS-(${[for (final (:start, :end) in stretches) 'gte(T,${_seconds(end)})*${_seconds(end - start)}'].join('+')})/TB)'";

  static String _seconds(Duration duration) =>
      (duration.inMicroseconds / 1e6).toStringAsFixed(6);
}
