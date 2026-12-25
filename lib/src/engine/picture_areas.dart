import 'package:open_video_enhancer/src/engine/video_info.dart';

/// The area of a single frame that is not empty.
typedef ScannedFrame = ({Duration time, CropRect area});

/// Finds the recordings of a movie that fill different areas of its frame.
///
/// Old movies were often copied into a larger frame, with the picture in a
/// corner and nothing around it, and one file can hold recordings of
/// different sizes. A dark scene looks smaller than it is, so a smaller area
/// only counts as a recording when it returns with the same edges for a
/// while. In doubt the larger area is used, which never cuts the picture.
class PictureAreas {
  const PictureAreas._();

  /// The filters that measure the empty space of every frame. Empty space is
  /// exactly black while even a dark picture holds some noise, so the limit
  /// is just above black.
  static const scanFilters =
      'cropdetect=limit=0.0706:round=2:reset=1:skip=0,'
      'metadata=print:file=-:direct=1';

  /// The least that a recording with a smaller picture has to last.
  static const shortest = Duration(seconds: 20);

  /// The least number of scanned frames that show such a recording.
  static const fewestFrames = 5;

  /// The least part of the frame that a smaller picture has to fill, which
  /// leaves out titles on a black background.
  static const smallestShare = 0.25;

  /// The same for a picture in a corner of the frame, where no title is.
  static const smallestCornerShare = 0.05;

  /// The most changes that are followed. A movie with more of them is torn
  /// by a damaged tape rather than made of so many recordings.
  static const mostAreas = 12;

  /// A picture that is larger for less than this is a disturbance of the tape
  /// and not a recording.
  static const longestDisturbance = Duration(seconds: 1);

  /// How far the edges of the same picture may differ, as a part of the
  /// frame.
  static const _tolerance = 0.02;

  /// How many pixels the edges may differ when the exact frame of a change
  /// is looked for.
  static const _edge = 4;

  /// How many areas are tried, from the most common one, to find a stretch
  /// with a smaller picture.
  static const _mostCandidates = 20;

  static final _timePattern = RegExp(r'pts_time:(-?[\d.]+)');
  static final _valuePattern = RegExp(r'^lavfi\.cropdetect\.([wxyh])=(-?\d+)');

  /// Reads what [scanFilters] printed for a stretch that begins at [start].
  /// Entirely black frames are left out.
  static List<ScannedFrame> parse(String output, Duration start) {
    final frames = <ScannedFrame>[];
    Duration? time;
    final values = <String, int>{};
    void finish() {
      if ((time, values['w'], values['h'], values['x'], values['y'])
          case (final time?, final width?, final height?, final x?, final y?)
          when width > 0 && height > 0) {
        frames.add((
          time: start + time,
          area: CropRect(width: width, height: height, x: x, y: y),
        ));
      }
      values.clear();
    }

    for (final line in output.split('\n')) {
      if (_timePattern.firstMatch(line) case final match?) {
        finish();
        time = Duration(microseconds: (double.parse(match[1]!) * 1e6).round());
      } else if (_valuePattern.firstMatch(line) case final match?) {
        values[match[1]!] = int.parse(match[2]!);
      }
    }
    finish();
    return frames;
  }

  /// The recordings in [frames] of a movie with the size of [frame], in
  /// order. The first starts at [start], the others at the first scanned
  /// frame that shows them, and the last ends at [end]. A single one is
  /// returned when the whole movie fills the same area apart from
  /// disturbances, and nothing when that can not be told.
  static List<PictureArea> find(
    List<ScannedFrame> frames,
    CropRect frame, {
    required Duration start,
    required Duration end,
  }) {
    if (frames.isEmpty) {
      return const [];
    }
    final stretches = <_Stretch>[];
    for (final stretch in _split(frames, frame)) {
      final last = stretches.lastOrNull;
      if (last == null) {
        stretches.add(stretch);
      } else if (_matches(last.area, stretch.area, frame) ||
          (!stretch.proven && _holds(last.area, stretch.area, frame))) {
        stretches.last = (
          start: last.start,
          area: last.area.union(stretch.area),
          proven: last.proven,
        );
      } else if (!last.proven && _holds(stretch.area, last.area, frame)) {
        stretches.last = (
          start: last.start,
          area: stretch.area,
          proven: stretch.proven,
        );
      } else {
        // Dark frames in front of a larger picture still belong to the
        // recording before it.
        final first = frames.firstWhere(
          (scanned) =>
              scanned.time >= stretch.start &&
              (stretch.proven || !_holds(last.area, scanned.area, frame)),
        );
        stretches.add((
          start: first.time,
          area: stretch.area,
          proven: stretch.proven,
        ));
      }
    }
    if (stretches.length == 1 || stretches.length > mostAreas) {
      return [
        if (_common(frames, frame) case final area?)
          PictureArea(start: start, end: end, crop: area),
      ];
    }
    return [
      for (final (index, stretch) in stretches.indexed)
        PictureArea(
          start: index == 0 ? start : stretch.start,
          end: index + 1 < stretches.length ? stretches[index + 1].start : end,
          crop: stretch.area,
        ),
    ];
  }

  /// [areas] without the disturbances between two parts of the same
  /// recording, whose edges the exact times of the changes have shown to be
  /// closer than [longestDisturbance].
  static List<PictureArea> withoutDisturbances(
    List<PictureArea> areas,
    CropRect frame,
  ) {
    final kept = <PictureArea>[];
    for (final (index, area) in areas.indexed) {
      final last = kept.lastOrNull;
      final next = areas.elementAtOrNull(index + 1);
      if (last != null &&
          (_matches(last.crop, area.crop, frame) ||
              (next != null &&
                  area.length < longestDisturbance &&
                  _matches(last.crop, next.crop, frame)))) {
        kept.last = PictureArea(
          start: last.start,
          end: area.end,
          crop: last.crop,
        );
      } else {
        kept.add(area);
      }
    }
    return kept;
  }

  /// The area that most of [frames] fill, null when they are too few or when
  /// a larger picture is shown for longer than a disturbance.
  static CropRect? _common(List<ScannedFrame> frames, CropRect frame) {
    final counts = <CropRect, int>{};
    for (final (time: _, :area) in frames) {
      if (_isPicture(area, frame)) {
        counts[area] = (counts[area] ?? 0) + 1;
      }
    }
    if (counts.isEmpty) {
      return null;
    }
    final common = counts.entries.reduce((a, b) => b.value > a.value ? b : a);
    final matching = [
      for (final scanned in frames)
        if (_matches(common.key, scanned.area, frame)) scanned,
    ];
    if (matching.length < fewestFrames ||
        matching.length * 2 < frames.length ||
        frames.last.time - frames.first.time < shortest) {
      return null;
    }
    final area = _union(matching);
    int? first;
    for (final (index, scanned) in frames.indexed) {
      if (_holds(area, scanned.area, frame)) {
        first = null;
        continue;
      }
      first ??= index;
      if (index > first &&
          scanned.time - frames[first].time >= longestDisturbance) {
        return null;
      }
    }
    return area;
  }

  /// When the picture changes from [before] to [after] in [frames], which
  /// are all the frames between two scanned ones. Null when the frames are
  /// too dark to tell.
  static Duration? change(
    List<ScannedFrame> frames,
    CropRect before,
    CropRect after,
  ) {
    if (!before.holds(after, _edge, _edge)) {
      return frames
          .where((frame) => !before.holds(frame.area, _edge, _edge))
          .firstOrNull
          ?.time;
    }
    final last = frames.lastIndexWhere(
      (frame) => !after.holds(frame.area, _edge, _edge),
    );
    return last < 0 || last + 1 >= frames.length ? null : frames[last + 1].time;
  }

  /// Splits [frames] at the longest stretches of a smaller picture. What is
  /// left over becomes stretches that are not proven.
  static Iterable<_Stretch> _split(
    List<ScannedFrame> frames,
    CropRect frame,
  ) sync* {
    if (frames.isEmpty) {
      return;
    }
    final whole = _union(frames);
    final counts = <CropRect, int>{};
    for (final (time: _, :area) in frames) {
      counts[area] = (counts[area] ?? 0) + 1;
    }
    final candidates =
        counts.keys
            .where(
              (area) =>
                  _isPicture(area, frame) && !_matches(area, whole, frame),
            )
            .toList()
          ..sort((a, b) => counts[b]!.compareTo(counts[a]!));
    for (final candidate in candidates.take(_mostCandidates)) {
      if (_longestRun(frames, candidate, frame) case (final first, final end)) {
        yield* _split(frames.sublist(0, first), frame);
        yield (
          start: frames[first].time,
          area: _union(frames.sublist(first, end)),
          proven: true,
        );
        yield* _split(frames.sublist(end), frame);
        return;
      }
    }
    yield (start: frames.first.time, area: whole, proven: false);
  }

  /// The longest stretch of [frames] that fits into [candidate], begins and
  /// ends with exactly that area and mostly shows it, null when none lasts
  /// long enough.
  static (int, int)? _longestRun(
    List<ScannedFrame> frames,
    CropRect candidate,
    CropRect frame,
  ) {
    (int, int)? longest;
    int? first;
    var last = 0;
    var matching = 0;
    void finish() {
      if (first case final start?
          when matching >= fewestFrames &&
              matching * 2 >= last + 1 - start &&
              frames[last].time - frames[start].time >= shortest &&
              (longest == null ||
                  last + 1 - start > longest!.$2 - longest!.$1)) {
        longest = (start, last + 1);
      }
      first = null;
      matching = 0;
    }

    for (final (index, (time: _, :area)) in frames.indexed) {
      if (!_holds(candidate, area, frame)) {
        finish();
      } else if (_matches(candidate, area, frame)) {
        first ??= index;
        last = index;
        matching++;
      }
    }
    finish();
    return longest;
  }

  /// Whether [area] is large enough for a picture and not just a title.
  static bool _isPicture(CropRect area, CropRect frame) {
    final isInCorner =
        (area.x <= _edge || area.x + area.width >= frame.width - _edge) &&
        (area.y <= _edge || area.y + area.height >= frame.height - _edge);
    return area.pixels >=
        frame.pixels * (isInCorner ? smallestCornerShare : smallestShare);
  }

  static CropRect _union(List<ScannedFrame> frames) =>
      frames.map((frame) => frame.area).reduce((a, b) => a.union(b));

  static bool _holds(CropRect outer, CropRect inner, CropRect frame) =>
      outer.holds(
        inner,
        (frame.width * _tolerance).ceil(),
        (frame.height * _tolerance).ceil(),
      );

  static bool _matches(CropRect a, CropRect b, CropRect frame) =>
      _holds(a, b, frame) && _holds(b, a, frame);
}

typedef _Stretch = ({Duration start, CropRect area, bool proven});
