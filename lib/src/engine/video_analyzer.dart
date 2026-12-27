import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:open_video_enhancer/src/engine/levels.dart';
import 'package:open_video_enhancer/src/engine/blue_screens.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
import 'package:open_video_enhancer/src/engine/picture_areas.dart';
import 'package:open_video_enhancer/src/engine/sound_analysis.dart';
import 'package:open_video_enhancer/src/engine/sound_cleanup.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';

/// What one sampled stretch of a movie looks like.
class SampleMeasurement {
  const SampleMeasurement({
    this.crop,
    this.interlacedFrames = 0,
    this.progressiveFrames = 0,
    this.totalFrames = 0,
    this.uniqueFrames = 0,
  });

  /// Parses the log of an ffmpeg run with the `cropdetect`, `idet` and
  /// `mpdecimate` filters, plus the frame count that came out of it.
  factory SampleMeasurement.fromLog(String log, {required int uniqueFrames}) {
    CropRect? crop;
    for (final match in _cropPattern.allMatches(log)) {
      crop = CropRect(
        width: int.parse(match[1]!),
        height: int.parse(match[2]!),
        x: int.parse(match[3]!),
        y: int.parse(match[4]!),
      );
    }
    final fields = _fieldPattern.allMatches(log).lastOrNull;
    final topFirst = int.parse(fields?[1] ?? '0');
    final bottomFirst = int.parse(fields?[2] ?? '0');
    final progressive = int.parse(fields?[3] ?? '0');
    final undetermined = int.parse(fields?[4] ?? '0');
    return SampleMeasurement(
      crop: crop,
      interlacedFrames: topFirst + bottomFirst,
      progressiveFrames: progressive,
      totalFrames: topFirst + bottomFirst + progressive + undetermined,
      uniqueFrames: uniqueFrames,
    );
  }

  static final _cropPattern = RegExp(r'crop=(\d+):(\d+):(\d+):(\d+)');
  static final _fieldPattern = RegExp(
    r'Multi frame detection:\s*TFF:\s*(\d+)\s*BFF:\s*(\d+)'
    r'\s*Progressive:\s*(\d+)\s*Undetermined:\s*(\d+)',
  );

  final CropRect? crop;
  final int interlacedFrames;
  final int progressiveFrames;
  final int totalFrames;
  final int uniqueFrames;
}

/// How much one sampled stretch of a movie changes from frame to frame, in
/// the whole picture and in a band of rows at its bottom and its middle.
class TapeSample {
  const TapeSample({
    required this.pictureLuma,
    required this.pictureColor,
    required this.bottomLuma,
    required this.bottomLevel,
    required this.middleLuma,
    this.tornBottom,
  });

  /// Parses the log of an ffmpeg run that printed the `signalstats` of the
  /// picture, the bottom and the middle with the `metadata` filters called
  /// `metadata@picture`, `metadata@bottom` and `metadata@middle`. The [rows]
  /// are the frames that [rowFilters] made of the picture.
  factory TapeSample.fromLog(String log, [Uint8List? rows]) {
    final sums = <String, double>{};
    final counts = <String, int>{};
    for (final match in _statPattern.allMatches(log)) {
      final key = '${match[1]} ${match[2]}';
      sums[key] = (sums[key] ?? 0) + double.parse(match[3]!);
      counts[key] = (counts[key] ?? 0) + 1;
    }
    double mean(String region, String stat) {
      final key = '$region $stat';
      return (sums[key] ?? 0) / (counts[key] ?? 1);
    }

    return TapeSample(
      pictureLuma: mean('picture', 'YDIF'),
      pictureColor: (mean('picture', 'UDIF') + mean('picture', 'VDIF')) / 2,
      bottomLuma: mean('bottom', 'YDIF'),
      bottomLevel: mean('bottom', 'YAVG'),
      middleLuma: mean('middle', 'YDIF'),
      tornBottom: rows == null ? null : _tornBottomIn(rows),
    );
  }

  static const _rows = 200;
  static const _columns = 64;

  /// Makes a small picture that keeps the rows apart, a few times a second.
  static const rowFilters =
      'fps=3,scale=$_columns:$_rows:flags=area,format=yuv444p';

  /// The least color, as the distance from gray, of a picture in which rows
  /// without any stand out.
  static const _leastColor = 6.0;

  /// Rows with less than this share of the usual color are torn.
  static const _tornShare = 0.6;

  /// Finds the torn rows, which have lost their color but are not black, as
  /// a percentage of the height. Null when the rows above have too little
  /// color to compare with.
  static double? _tornBottomIn(Uint8List frames) {
    const plane = _rows * _columns;
    final count = frames.length ~/ (plane * 3);
    if (count == 0) {
      return null;
    }
    final color = List.filled(_rows, 0.0);
    final light = List.filled(_rows, 0.0);
    for (var pixel = 0; pixel < count * plane; pixel++) {
      final start = pixel ~/ plane * plane * 3 + pixel % plane;
      final row = pixel % plane ~/ _columns;
      light[row] += frames[start] / (count * _columns);
      color[row] +=
          ((frames[start + plane] - 128).abs() +
              (frames[start + plane * 2] - 128).abs()) /
          (count * _columns);
    }
    final usual = _median(color.sublist(_rows * 3 ~/ 4, _rows * 17 ~/ 20));
    if (usual < _leastColor || light.last <= _blackLevel) {
      return null;
    }
    var first = _rows;
    while (first > _rows ~/ 2 && color[first - 1] < usual * _tornShare) {
      first--;
    }
    return (_rows - first) * 100 / _rows;
  }

  static final _statPattern = RegExp(
    r'\[metadata@(picture|bottom|middle) @ [^\]]*\] '
    r'lavfi\.signalstats\.([YUV]DIF|YAVG)=([\d.]+)',
  );

  /// Below this average change a sample is too still to compare.
  static const _stillLuma = 1.0;

  /// Up to this average brightness the bottom band is a black border, as
  /// `cropdetect` sees it, which happens when the picture changes size.
  static const _blackLevel = 24.0;

  /// The average change of the brightness from frame to frame.
  final double pictureLuma;

  /// The average change of the two color channels from frame to frame.
  final double pictureColor;

  final double bottomLuma;

  /// The average brightness of the bottom band.
  final double bottomLevel;

  final double middleLuma;

  /// How much of the height is torn at the bottom, in percent, null when the
  /// sample has too little color to tell.
  final double? tornBottom;

  /// Less than this at the bottom is the soft edge of a picture, and more is
  /// a part of the scene, such as a floor or snow.
  static const _leastTorn = 1.5;
  static const _mostTorn = 15.0;

  /// Combines the [samples] into tape signs, null when every sample was too
  /// still to tell.
  static TapeSigns? combine(List<TapeSample> samples) {
    final colorNoise = [
      for (final sample in samples)
        if (sample.pictureLuma >= _stillLuma)
          sample.pictureColor / sample.pictureLuma,
    ];
    final bottomUnrest = [
      for (final sample in samples)
        if (sample.middleLuma >= _stillLuma && sample.bottomLevel > _blackLevel)
          sample.bottomLuma / sample.middleLuma,
    ];
    final seen = [
      for (final sample in samples)
        if (sample.tornBottom case final torn? when torn <= _mostTorn) torn,
    ];
    if (colorNoise.isEmpty && bottomUnrest.isEmpty && seen.isEmpty) {
      return null;
    }
    // A tape is torn all the time, while the floor of a scene can look alike
    // for a moment.
    final torn = seen.where((torn) => torn >= _leastTorn).toList();
    return TapeSigns(
      colorNoise: _median(colorNoise),
      bottomUnrest: _median(bottomUnrest),
      tornBottom: seen.length < _fewestSeen
          ? null
          : torn.length * 2 > seen.length
          ? _median(torn)
          : 0,
    );
  }

  /// The fewest samples that tell whether the bottom is torn.
  static const _fewestSeen = 2;

  static double _median(List<double> values) {
    if (values.isEmpty) {
      return 0;
    }
    final sorted = [...values]..sort();
    final middle = sorted.length ~/ 2;
    return sorted.length.isOdd
        ? sorted[middle]
        : (sorted[middle - 1] + sorted[middle]) / 2;
  }
}

/// Measures the properties of a movie that the enhancement pipeline adapts
/// to: empty space around the picture, interlacing and repeated frames, and
/// the noise and hum in its sound.
class VideoAnalyzer {
  const VideoAnalyzer(this.tools);

  final FfmpegTools tools;

  static const _sampleCount = 6;
  static const _levelsSampleCount = 24;
  static const _sampleLength = Duration(seconds: 4);
  static const _tapeSampleLength = Duration(seconds: 2);

  /// The key frames are scanned in this many parts at the same time, unless
  /// the parts would be shorter than [_shortestScanPart].
  static const _scanParts = 4;
  static const _shortestScanPart = Duration(seconds: 30);

  /// How long the scan of the key frames may take. Movies in which every
  /// frame is a key frame and movies on slow drives take far longer than
  /// others. What was seen until then is still used.
  static const _scanTimeout = Duration(minutes: 1);

  /// How long the search for the exact frame of a change may take.
  static const _changeTimeout = Duration(seconds: 15);

  /// How long the search for blue screens may take in a movie that has them.
  static const _blueScanTimeout = Duration(minutes: 2);

  /// The latest time stamp that a file which can be sought to the exact
  /// frame begins with.
  static const _latestExactStart = Duration(milliseconds: 100);

  /// The sound is measured in up to this many parts at the same time, each
  /// at least [_shortestSoundPart] long.
  static const _soundParts = 4;
  static const _shortestSoundPart = Duration(minutes: 1);

  Future<VideoInfo> probe(String path) async {
    final result = await Process.run(
      tools.ffprobe,
      [
        '-v',
        'error',
        '-print_format',
        'json',
        '-show_format',
        '-show_streams',
        path,
      ],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (result.exitCode != 0) {
      throw FormatException('Could not read the file. ${result.stderr}'.trim());
    }
    final json = jsonDecode(result.stdout as String) as Map<String, Object?>;
    return VideoInfo.fromProbeJson(path, json);
  }

  /// Probes [path] and samples the pictures inside [range]. The
  /// [blueScreens] are looked for unless they are known already.
  Future<VideoAnalysis> analyze(
    String path, {
    TimeRange range = const TimeRange(),
    List<Stretch>? blueScreens,
  }) async => analyzePictures(
    await probe(path),
    range: range,
    blueScreens: blueScreens,
  );

  /// Samples the pictures of the movie described by [info] inside [range].
  /// The blue screens are always those of the whole movie.
  Future<VideoAnalysis> analyzePictures(
    VideoInfo info, {
    TimeRange range = const TimeRange(),
    List<Stretch>? blueScreens,
  }) async {
    final start = range.startOr(Duration.zero);
    final length = range.lengthWithin(info.duration);
    final end = start + length;
    Future<List<SampleMeasurement>> measure(List<Duration> positions) =>
        Future.wait(positions.map((position) => _measure(info, position)));
    var positions = samplePositions(start, end, const []);
    var (measurements, (:frames, :areas, :blueKeyframes)) = await (
      measure(positions),
      _findAreas(info),
    ).wait;
    final blue =
        blueScreens ?? await _findBlueScreens(info, frames, blueKeyframes);
    if (positions.any(
      (position) => blue.any(
        (blue) => position + _sampleLength > blue.start && position < blue.end,
      ),
    )) {
      positions = samplePositions(start, end, blue);
      measurements = await measure(positions);
    }
    final analysis = combine(info, measurements, [
      for (final area in areas)
        if (area.start < end && area.end > start)
          PictureArea(
            start: area.start > start ? area.start : start,
            end: area.end < end ? area.end : end,
            crop: area.crop,
          ),
    ]);
    final whole = VideoAnalysis(info: info, crop: analysis.crop, areas: areas);
    final (tape, levels) = await (
      Future.wait(
        positions.map(
          (position) => _measureTape(info, analysis.areaAt(position), position),
        ),
      ),
      _measureLevels(whole, blue),
    ).wait;
    return analysis
        .withTape(TapeSample.combine(tape))
        .withLevels(levels)
        .withBlueScreens(blue);
  }

  /// Where the samples of the movie between [start] and [end] are taken,
  /// [count] of them spread evenly over what is left without the
  /// [blueScreens].
  static List<Duration> samplePositions(
    Duration start,
    Duration end,
    List<Stretch> blueScreens, {
    int count = _sampleCount,
  }) {
    final pictures = <Stretch>[];
    var from = start;
    for (final blue in blueScreens) {
      if (blue.end <= start || blue.start >= end) {
        continue;
      }
      if (blue.start > from) {
        pictures.add((start: from, end: blue.start));
      }
      from = blue.end;
    }
    if (end > from || pictures.isEmpty) {
      pictures.add((
        start: pictures.isEmpty && from >= end ? start : from,
        end: end,
      ));
    }
    final length = pictures.fold(
      Duration.zero,
      (sum, picture) => sum + picture.end - picture.start,
    );
    return [
      for (var i = 0; i < count; i++)
        _positionIn(pictures, length * ((i + 0.5) / count)),
    ];
  }

  static Duration _positionIn(List<Stretch> pictures, Duration offset) {
    var left = offset;
    for (final picture in pictures) {
      final length = picture.end - picture.start;
      if (left < length) {
        return picture.start + left;
      }
      left -= length;
    }
    return pictures.last.end;
  }

  /// Finds the blue screens of the movie, none unless some of its key frames
  /// were [seen] to be blue. Every frame around those is looked at, and then
  /// what is stored like the blue frames found there, because many blue
  /// screens last only a few frames. The [scanned] frames tell where the
  /// picture is.
  Future<List<Stretch>> _findBlueScreens(
    VideoInfo info,
    List<ScannedFrame> scanned,
    List<Duration> seen,
  ) async {
    if (seen.isEmpty) {
      return const [];
    }
    final filters = BlueScreens.scanFilters(
      _smallestPicture(scanned) ?? info.fullFrame,
    );
    // Streams that do not begin at zero are not sought to the exact frame,
    // and their packets are timed differently, so they are read in one go.
    if (info.startTime.abs() >= _latestExactStart) {
      final frames = await _blueFrames(info, filters, [
        (start: Duration.zero, end: info.duration),
      ]);
      return BlueScreens.find(frames ?? const [], info.frameRate);
    }
    final stored = await _storedFrames(info);
    final near = BlueScreens.around(seen, stored, info.duration);
    final found = await _blueFrames(info, filters, _splitAll(near)) ?? const [];
    final candidates = BlueScreens.candidates(stored, found, scanned: near);
    final more =
        await _blueFrames(info, filters, _splitAll(candidates)) ?? const [];
    final frames = {
      for (final frame in [...found, ...more]) frame.time: frame,
    }.values.toList()..sort((a, b) => a.time.compareTo(b.time));
    return BlueScreens.find(frames, info.frameRate);
  }

  static List<Stretch> _splitAll(List<Stretch> stretches) => [
    for (final (:start, :end) in stretches) ..._split(start, end),
  ];

  /// The parts that a scan from [start] to [end] is split into.
  static List<Stretch> _split(Duration start, Duration end) {
    final length = end - start;
    final parts = length > _shortestScanPart * _scanParts ? _scanParts : 1;
    return [
      for (var part = 0; part < parts; part++)
        (
          start: start + length * (part / parts),
          end: start + length * ((part + 1) / parts),
        ),
    ];
  }

  /// The frames inside [stretches] that pass the blue screen
  /// [filters], null when they can not be told or when that takes too long.
  Future<List<BlueFrame>?> _blueFrames(
    VideoInfo info,
    String filters,
    List<Stretch> stretches,
  ) async {
    final frames = List.filled(stretches.length, const <BlueFrame>[]);
    final waiting = stretches.indexed.iterator;
    var failed = false;
    Future<void> work() async {
      while (!failed && waiting.moveNext()) {
        final (index, (:start, :end)) = waiting.current;
        final output = await _printed(
          info,
          start,
          end - start,
          filters,
          keyframesOnly: false,
          timeout: _blueScanTimeout,
        );
        if (output case (:final text, isComplete: true)) {
          frames[index] = BlueScreens.parse(text, start);
        } else {
          failed = true;
        }
      }
    }

    await Future.wait([for (var i = 0; i < _scanParts; i++) work()]);
    return failed ? null : [for (final found in frames) ...found];
  }

  /// The stored frames in the order they are shown, nothing when they can not
  /// be read.
  Future<List<StoredFrame>> _storedFrames(VideoInfo info) async {
    final result = await Process.run(tools.ffprobe, [
      '-v',
      'error',
      '-select_streams',
      'V:0',
      '-show_entries',
      'packet=pts_time,size,flags',
      '-of',
      'csv=p=0',
      info.path,
    ]);
    final frames = <StoredFrame>[];
    for (final line in LineSplitter.split('${result.stdout}')) {
      final values = line.split(',');
      if (values.length < 3) {
        continue;
      }
      final time = double.tryParse(values[0]);
      final size = int.tryParse(values[1]);
      if (time != null && size != null) {
        frames.add((
          time: Duration(microseconds: (time * 1e6).round()),
          size: size,
          isKey: values[2].contains('K'),
        ));
      }
    }
    return frames..sort((a, b) => a.time.compareTo(b.time));
  }

  /// The smallest area that keeps returning in the [scanned] frames, null
  /// without any. A blue screen fills at least that much of the frame.
  static CropRect? _smallestPicture(List<ScannedFrame> scanned) {
    final counts = <CropRect, int>{};
    for (final frame in scanned) {
      counts[frame.area] = (counts[frame.area] ?? 0) + 1;
    }
    if (counts.isEmpty) {
      return null;
    }
    final fewest = counts.values.reduce(math.max) / 10;
    return counts.entries
        .where((entry) => entry.value >= fewest)
        .map((entry) => entry.key)
        .reduce((a, b) => a.width * a.height <= b.width * b.height ? a : b);
  }

  /// Finds the recordings that fill different parts of the frame. Always
  /// looks at the whole movie, because a recording can only be told from a
  /// dark scene when enough of it is seen. Returns nothing when the whole
  /// movie is too short or too dark to tell, and a single one when all of it
  /// fills the same part. The key frames that were looked at come along.
  /// The `blueKeyframes` are the times of those that may hold a blue screen.
  Future<
    ({
      List<ScannedFrame> frames,
      List<PictureArea> areas,
      List<Duration> blueKeyframes,
    })
  >
  _findAreas(VideoInfo info) async {
    final length = info.duration;
    final stretches = _split(Duration.zero, length);
    final outputs = await Future.wait([
      for (final (:start, :end) in stretches)
        _printed(
          info,
          start,
          end - start,
          '${PictureAreas.scanFilters},${BlueScreens.surveyFilters}',
          keyframesOnly: true,
          timeout: _scanTimeout,
        ),
    ]);
    final blueKeyframes = [
      for (final (index, output) in outputs.indexed)
        ...BlueScreens.survey(output.text, stretches[index].start),
    ];
    final frames = [
      for (final (index, output) in outputs.indexed)
        ...PictureAreas.parse(output.text, stretches[index].start),
    ];
    final areas = PictureAreas.find(
      frames,
      info.fullFrame,
      start: Duration.zero,
      end: length,
    );
    if (areas.length < 2) {
      return (frames: frames, areas: areas, blueKeyframes: blueKeyframes);
    }
    final changes = await Future.wait([
      for (var i = 1; i < areas.length; i++)
        _findChange(info, frames, areas[i - 1], areas[i]),
    ]);
    final exact = [
      for (final (index, area) in areas.indexed)
        PictureArea(
          start: index == 0 ? area.start : changes[index - 1],
          end: index == changes.length ? area.end : changes[index],
          crop: area.crop,
        ),
    ];
    return (
      frames: frames,
      areas: PictureAreas.withoutDisturbances(exact, info.fullFrame),
      blueKeyframes: blueKeyframes,
    );
  }

  /// Looks at every frame between the last scanned one in [before] and the
  /// first in [after]. The change is put between two frames, so that
  /// rounded times still fall on the right side of it.
  Future<Duration> _findChange(
    VideoInfo info,
    List<ScannedFrame> scanned,
    PictureArea before,
    PictureArea after,
  ) async {
    final last = scanned
        .lastWhere(
          (frame) => frame.time < after.start,
          orElse: () => (time: before.start, area: before.crop),
        )
        .time;
    final frame = Duration(microseconds: (1e6 / info.frameRate).round());
    final frames = await _scan(info, last, after.start - last + frame * 2);
    final change = frames == null
        ? null
        : PictureAreas.change(frames, before.crop, after.crop);
    return (change ?? after.start) - frame * 0.5;
  }

  /// Measures the area of the frames in a stretch, null when that fails or
  /// takes longer than [_changeTimeout].
  Future<List<ScannedFrame>?> _scan(
    VideoInfo info,
    Duration start,
    Duration length,
  ) async {
    final output = await _printed(
      info,
      start,
      length,
      PictureAreas.scanFilters,
      keyframesOnly: false,
      timeout: _changeTimeout,
    );
    return output.isComplete ? PictureAreas.parse(output.text, start) : null;
  }

  /// What [filters] print about the frames in a stretch, which is not
  /// complete when that fails or takes longer than [timeout]. A line that
  /// was cut off is left out.
  Future<({String text, bool isComplete})> _printed(
    VideoInfo info,
    Duration start,
    Duration length,
    String filters, {
    required bool keyframesOnly,
    required Duration timeout,
  }) async {
    final process = await Process.start(tools.ffmpeg, [
      '-hide_banner',
      '-nostdin',
      '-v',
      'error',
      if (keyframesOnly) ...['-skip_frame', 'nokey'],
      ..._seek(start, length),
      '-i',
      info.path,
      '-an',
      '-vf',
      filters,
      '-fps_mode',
      'passthrough',
      '-f',
      'null',
      '-',
    ]);
    unawaited(process.stderr.drain<void>());
    final timer = Timer(timeout, process.kill);
    final output = await process.stdout.transform(utf8.decoder).join();
    final exitCode = await process.exitCode;
    timer.cancel();
    return (
      text: output.substring(0, output.lastIndexOf('\n') + 1),
      isComplete: exitCode == 0,
    );
  }

  /// Draws conclusions from the [measurements] taken across a movie and the
  /// [areas] its recordings fill. The areas are trusted more than the
  /// measurements, in which a single disturbed frame hides the empty space.
  static VideoAnalysis combine(
    VideoInfo info,
    List<SampleMeasurement> measurements, [
    List<PictureArea> areas = const [],
  ]) {
    final crops = measurements.map((m) => m.crop).nonNulls;
    final picture = areas.isNotEmpty
        ? _longestLasting(areas)
        : crops.isEmpty
        ? null
        : crops.reduce((a, b) => a.union(b));
    final hasBorders =
        picture != null &&
        (picture.width < info.width * 0.98 ||
            picture.height < info.height * 0.98);

    final interlaced = measurements.fold(0, (n, m) => n + m.interlacedFrames);
    final progressive = measurements.fold(0, (n, m) => n + m.progressiveFrames);
    final total = measurements.fold(0, (n, m) => n + m.totalFrames);

    return VideoAnalysis(
      info: info,
      crop: hasBorders ? picture : null,
      areas: areas.length > 1 ? areas : const [],
      // Heavy noise makes a few progressive frames look combed, so a clear
      // share of all frames has to agree.
      interlaced: interlaced > progressive && interlaced * 4 >= total,
      duplicateCycle: _duplicateCycle(measurements),
    );
  }

  static CropRect _longestLasting(List<PictureArea> areas) {
    final lengths = <CropRect, Duration>{};
    for (final area in areas) {
      lengths[area.crop] = (lengths[area.crop] ?? Duration.zero) + area.length;
    }
    return lengths.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  }

  /// Returns `n` when most samples kept `n - 1` out of every `n` frames
  /// after dropping repeats. Samples of a still picture lose more frames than
  /// that and samples without repeats lose none, so neither kind agrees with
  /// a cadence by accident.
  static int? _duplicateCycle(List<SampleMeasurement> measurements) {
    final usable = measurements.where((m) => m.totalFrames >= 24).toList();
    if (usable.isEmpty) {
      return null;
    }
    for (final cycle in const [6, 5, 4, 3, 2]) {
      final expected = (cycle - 1) / cycle;
      final matching = usable.where((m) {
        final kept = m.uniqueFrames / m.totalFrames;
        return (kept - expected).abs() <= 0.02;
      });
      if (matching.length * 2 > usable.length) {
        return cycle;
      }
    }
    return null;
  }

  /// Measures the noise floor, the quietest stretch and the hum of the sound
  /// of the whole movie, after removing rumble like the cleanup does. The
  /// [skipped] stretches are left out, because the silence of a blue screen
  /// is not the noise of the tape. Returns null when the movie has no sound
  /// or it could not be measured.
  Future<SoundAnalysis?> measureSound(
    VideoInfo info, {
    Future<List<Stretch>>? skipped,
  }) async {
    if (!info.hasAudio || info.duration <= Duration.zero) {
      return null;
    }
    final window = SoundAnalysis.window.inMicroseconds;
    final parts = math.max(
      1,
      math.min(
        _soundParts,
        info.duration.inMicroseconds ~/ _shortestSoundPart.inMicroseconds,
      ),
    );
    final windowsPerPart = (info.duration.inMicroseconds / parts / window)
        .ceil();
    final partLength = Duration(microseconds: windowsPerPart * window);
    final outputs = await Future.wait([
      for (var part = 0; part < parts; part++)
        _soundLevels(info, partLength * part, partLength),
    ]);
    final levels = SoundAnalysis.without(await skipped ?? const [], [
      for (final output in outputs) ...output,
    ]);
    final floor = SoundAnalysis.floorOf(levels);
    if (floor == null) {
      return null;
    }
    final quiet = SoundAnalysis.quietRun(levels, floor);
    final stretches = await Future.wait([
      for (final run in SoundAnalysis.humRuns(levels, floor))
        _samples(
          info,
          SoundAnalysis.window * run,
          SoundAnalysis.humWindow,
          SoundAnalysis.humSampleRate,
        ),
    ]);
    return SoundAnalysis(
      noiseFloor: (floor * 10).round() / 10,
      quietStretch: quiet == null
          ? null
          : (
              start: SoundAnalysis.window * quiet.start,
              length: SoundAnalysis.window * quiet.count,
            ),
      humFrequency: SoundAnalysis.detectHum(
        stretches,
        SoundAnalysis.humSampleRate,
      ),
    );
  }

  Future<List<double>> _soundLevels(
    VideoInfo info,
    Duration start,
    Duration length,
  ) async {
    final rate = info.audioSampleRate ?? 48000;
    final result = await Process.run(
      tools.ffmpeg,
      [
        '-hide_banner',
        '-nostdin',
        '-v',
        'error',
        ..._seek(start, length),
        '-i',
        info.path,
        '-map',
        '0:a:0',
        '-af',
        '${SoundCleanup.rumbleFilter},'
            'asetnsamples=n=${rate ~/ 4}:p=0,'
            'astats=metadata=1:reset=1:measure_perchannel=none'
            ':measure_overall=RMS_level,'
            'ametadata=mode=print:key=lavfi.astats.Overall.RMS_level:file=-',
        '-f',
        'null',
        '-',
      ],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (result.exitCode != 0) {
      throw FormatException(
        'Could not measure the sound. ${result.stderr}'.trim(),
      );
    }
    return SoundAnalysis.parseLevels(result.stdout as String);
  }

  /// Decodes [length] of sound from [start] as mono samples at [sampleRate].
  Future<Float32List> _samples(
    VideoInfo info,
    Duration start,
    Duration length,
    int sampleRate,
  ) async {
    final result = await Process.run(tools.ffmpeg, [
      '-hide_banner',
      '-nostdin',
      '-v',
      'error',
      ..._seek(start, length),
      '-i',
      info.path,
      '-map',
      '0:a:0',
      '-ac',
      '1',
      '-af',
      'aresample=$sampleRate',
      '-f',
      'f32le',
      '-',
    ], stdoutEncoding: null);
    final bytes = Uint8List.fromList(result.stdout as List<int>);
    final data = ByteData.sublistView(bytes);
    return Float32List.fromList([
      for (var offset = 0; offset + 4 <= bytes.length; offset += 4)
        data.getFloat32(offset, Endian.little),
    ]);
  }

  static List<String> _seek(Duration start, Duration length) => [
    if (start > Duration.zero) ...['-ss', _seconds(start)],
    '-t',
    _seconds(length),
  ];

  static String _seconds(Duration duration) =>
      (duration.inMicroseconds / 1e6).toStringAsFixed(3);

  Future<SampleMeasurement> _measure(VideoInfo info, Duration position) async {
    final result = await Process.run(
      tools.ffmpeg,
      [
        '-hide_banner',
        '-nostdin',
        '-ss',
        (position.inMicroseconds / 1e6).toStringAsFixed(3),
        '-t',
        '${_sampleLength.inSeconds}',
        '-i',
        info.path,
        '-an',
        '-vf',
        'cropdetect=limit=24:round=2:reset=0,idet=intl_thres=1.3,'
            'mpdecimate=hi=256:lo=128:frac=0.1',
        '-fps_mode',
        'passthrough',
        '-progress',
        'pipe:1',
        '-f',
        'null',
        '-',
      ],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    final frames = RegExp(
      r'^frame=(\d+)$',
      multiLine: true,
    ).allMatches(result.stdout as String).lastOrNull;
    return SampleMeasurement.fromLog(
      result.stderr as String,
      uniqueFrames: int.parse(frames?[1] ?? '0'),
    );
  }

  /// Measures how dark and how bright the whole movie gets, from key frames
  /// spread over it. HDR is left out, because it is stored on another scale.
  Future<Levels?> _measureLevels(
    VideoAnalysis movie,
    List<Stretch> blueScreens,
  ) async {
    final info = movie.info;
    if (info.isHdr) {
      return null;
    }
    final waiting = samplePositions(
      Duration.zero,
      info.duration,
      blueScreens,
      count: _levelsSampleCount,
    ).iterator;
    final frames = <Uint8List>[];
    Future<void> work() async {
      while (waiting.moveNext()) {
        final position = waiting.current;
        final result = await Process.run(tools.ffmpeg, [
          '-v',
          'error',
          '-nostdin',
          '-noaccurate_seek',
          '-ss',
          _seconds(position),
          '-skip_frame',
          'nokey',
          '-i',
          info.path,
          '-an',
          '-frames:v',
          '1',
          '-vf',
          'crop=${movie.areaAt(position)},${Levels.sampleFilters}',
          '-f',
          'rawvideo',
          'pipe:1',
        ], stdoutEncoding: null);
        frames.add(Uint8List.fromList(result.stdout as List<int>));
      }
    }

    await Future.wait([for (var i = 0; i < _scanParts; i++) work()]);
    return Levels.measure(frames);
  }

  /// Measures how the picture inside [picture] changes from frame to frame
  /// around [position], as a whole and in bands at its bottom and middle.
  Future<TapeSample> _measureTape(
    VideoInfo info,
    CropRect picture,
    Duration position,
  ) async {
    final band = math.max(4, (picture.height * 0.02).round() ~/ 2 * 2);
    final result = await Process.run(
      tools.ffmpeg,
      [
        '-hide_banner',
        '-nostdin',
        '-ss',
        _seconds(position),
        '-t',
        '${_tapeSampleLength.inSeconds}',
        '-i',
        info.path,
        '-an',
        '-filter_complex',
        '[0:v]crop=$picture,split=4[picture][bottom][middle][rows];'
            '[picture]signalstats,metadata@picture=print[p];'
            '[bottom]crop=iw:$band:0:ih-$band,signalstats,'
            'metadata@bottom=print[b];'
            '[middle]crop=iw:$band:0:(ih-$band)/2,signalstats,'
            'metadata@middle=print[m];'
            '[rows]${TapeSample.rowFilters}[r]',
        for (final output in ['[p]', '[b]', '[m]']) ...[
          '-map',
          output,
          '-f',
          'null',
          '-',
        ],
        '-map',
        '[r]',
        '-f',
        'rawvideo',
        'pipe:1',
      ],
      stdoutEncoding: null,
      stderrEncoding: utf8,
    );
    return TapeSample.fromLog(
      result.stderr as String,
      Uint8List.fromList(result.stdout as List<int>),
    );
  }
}
