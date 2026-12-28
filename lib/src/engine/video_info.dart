import 'dart:math' as math;

import 'package:open_video_enhancer/src/engine/levels.dart';
import 'package:open_video_enhancer/src/engine/sound_analysis.dart';

/// A part of a movie, from [start] up to [end].
typedef Stretch = ({Duration start, Duration end});

/// A rectangle inside a video frame, in source pixels.
class CropRect {
  const CropRect({
    required this.width,
    required this.height,
    required this.x,
    required this.y,
  });

  final int width;
  final int height;
  final int x;
  final int y;

  int get right => x + width;

  int get bottom => y + height;

  int get pixels => width * height;

  /// Whether [other] lies inside this, or sticks out by at most [slackX]
  /// and [slackY] pixels on each side.
  bool holds(CropRect other, [int slackX = 0, int slackY = 0]) =>
      other.x >= x - slackX &&
      other.y >= y - slackY &&
      other.right <= right + slackX &&
      other.bottom <= bottom + slackY;

  /// The smallest rectangle that contains both this and [other].
  CropRect union(CropRect other) {
    final left = math.min(x, other.x);
    final top = math.min(y, other.y);
    return CropRect(
      x: left,
      y: top,
      width: math.max(right, other.right) - left,
      height: math.max(bottom, other.bottom) - top,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CropRect &&
      other.width == width &&
      other.height == height &&
      other.x == x &&
      other.y == y;

  @override
  int get hashCode => Object.hash(width, height, x, y);

  @override
  String toString() => '$width:$height:$x:$y';
}

/// A stretch of a movie whose picture fills the same part of the frame.
class PictureArea {
  const PictureArea({
    required this.start,
    required this.end,
    required this.crop,
  });

  final Duration start;
  final Duration end;
  final CropRect crop;

  Duration get length => end - start;

  @override
  bool operator ==(Object other) =>
      other is PictureArea &&
      other.start == start &&
      other.end == end &&
      other.crop == crop;

  @override
  int get hashCode => Object.hash(start, end, crop);

  @override
  String toString() =>
      '$crop from ${start.inMilliseconds / 1000} '
      'to ${end.inMilliseconds / 1000} seconds';
}

/// The part of a movie to process. A null bound means the start or the end of
/// the file.
class TimeRange {
  const TimeRange({this.start, this.end});

  final Duration? start;
  final Duration? end;

  bool get isEmpty => start == null && end == null;

  Duration startOr(Duration fallback) => start ?? fallback;

  /// The length of the range inside a movie that lasts [total].
  Duration lengthWithin(Duration total) {
    final from = start ?? Duration.zero;
    final to = end ?? total;
    return to > from ? to - from : Duration.zero;
  }

  @override
  bool operator ==(Object other) =>
      other is TimeRange && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);
}

/// What ffprobe reports about a movie file.
class VideoInfo {
  const VideoInfo({
    required this.path,
    required this.duration,
    required this.width,
    required this.height,
    required this.frameRateNumerator,
    required this.frameRateDenominator,
    this.startTime = Duration.zero,
    this.sampleAspectRatio = 1,
    this.videoCodec = 'unknown',
    this.fieldOrder,
    this.colorSpace,
    this.colorRange,
    this.colorTransfer,
    this.audioCodec,
    this.audioSampleRate,
    this.audioChannels,
    this.extraAudioCodecs = const [],
    this.subtitleCodecs = const [],
  });

  /// Parses the output of
  /// `ffprobe -print_format json -show_format -show_streams`.
  factory VideoInfo.fromProbeJson(String path, Map<String, Object?> json) {
    final streams = (json['streams'] as List? ?? const [])
        .cast<Map<String, Object?>>();
    final video = streams
        .where((s) => s['codec_type'] == 'video')
        .where((s) => (s['disposition'] as Map?)?['attached_pic'] != 1)
        .firstOrNull;
    if (video == null) {
      throw const FormatException('The file has no video stream.');
    }
    final audios = [
      for (final stream in streams)
        if (stream['codec_type'] == 'audio') stream,
    ];
    final audio = audios.firstOrNull;
    final format = json['format'] as Map<String, Object?>? ?? const {};
    final seconds =
        double.tryParse('${format['duration'] ?? video['duration']}') ?? 0;
    final (numerator, denominator) =
        _parseRatio(video['avg_frame_rate']) ??
        _parseRatio(video['r_frame_rate']) ??
        (25, 1);
    final aspect = _parseRatio(video['sample_aspect_ratio'], separator: ':');
    final colorSpace = video['color_space'] as String?;
    // ffmpeg turns the frames of a movie that is stored on its side, such as
    // one filmed upright with a phone, so the size is that of the turned
    // frame.
    final sideways = _rotation(video) % 180 == 90;
    final storedAspect = aspect == null ? 1.0 : aspect.$1 / aspect.$2;
    return VideoInfo(
      path: path,
      duration: Duration(microseconds: (seconds * 1e6).round()),
      width: video[sideways ? 'height' : 'width']! as int,
      height: video[sideways ? 'width' : 'height']! as int,
      frameRateNumerator: numerator,
      frameRateDenominator: denominator,
      startTime: Duration(
        microseconds: ((double.tryParse('${format['start_time']}') ?? 0) * 1e6)
            .round(),
      ),
      sampleAspectRatio: sideways ? 1 / storedAspect : storedAspect,
      videoCodec: video['codec_name'] as String? ?? 'unknown',
      fieldOrder: video['field_order'] as String?,
      colorSpace: colorSpace == 'unknown' ? null : colorSpace,
      colorRange: video['color_range'] as String?,
      colorTransfer: video['color_transfer'] as String?,
      audioCodec: audio?['codec_name'] as String?,
      audioSampleRate: int.tryParse('${audio?['sample_rate']}'),
      audioChannels: audio?['channels'] as int?,
      extraAudioCodecs: [
        for (final stream in audios.skip(1))
          stream['codec_name'] as String? ?? 'unknown',
      ],
      subtitleCodecs: [
        for (final stream in streams)
          if (stream['codec_type'] == 'subtitle')
            stream['codec_name'] as String? ?? 'unknown',
      ],
    );
  }

  final String path;
  final Duration duration;
  final int width;
  final int height;
  final int frameRateNumerator;
  final int frameRateDenominator;

  /// The time stamp that the file begins with, which is not zero in the
  /// streams of broadcasts and discs.
  final Duration startTime;
  final double sampleAspectRatio;
  final String videoCodec;
  final String? fieldOrder;
  final String? colorSpace;

  /// The range of the brightness values: `tv`, or `pc` when they use the
  /// full range. Null when the movie does not tell.
  final String? colorRange;

  /// The curve that the brightness is stored with.
  final String? colorTransfer;
  final String? audioCodec;
  final int? audioSampleRate;

  /// The number of channels of the first audio track.
  final int? audioChannels;

  /// The codecs of the audio tracks after the first, which are kept in the
  /// exported movie as they are.
  final List<String> extraAudioCodecs;

  /// The codecs of the subtitle tracks, in the order of the file.
  final List<String> subtitleCodecs;

  double get frameRate => frameRateNumerator / frameRateDenominator;

  /// Whether the picture holds more brightness than an ordinary screen shows,
  /// stored with the HLG curve of phones and broadcasts or the PQ curve of
  /// HDR10 and Dolby Vision.
  bool get isHdr =>
      colorTransfer == 'arib-std-b67' || colorTransfer == 'smpte2084';

  bool get hasAudio => audioCodec != null;

  CropRect get fullFrame => CropRect(width: width, height: height, x: 0, y: 0);

  /// The degrees by which the display matrix of [video] turns its frames,
  /// from 0 to 359, or the `rotate` tag of older files.
  static int _rotation(Map<String, Object?> video) {
    final sideData = (video['side_data_list'] as List? ?? const [])
        .whereType<Map<String, Object?>>();
    final degrees =
        sideData.map((data) => data['rotation']).whereType<num>().firstOrNull ??
        num.tryParse('${(video['tags'] as Map?)?['rotate']}') ??
        0;
    return degrees.round() % 360;
  }

  static (int, int)? _parseRatio(Object? value, {String separator = '/'}) {
    if (value is! String) {
      return null;
    }
    final parts = value.split(separator);
    if (parts.length != 2) {
      return null;
    }
    final numerator = int.tryParse(parts[0]);
    final denominator = int.tryParse(parts[1]);
    if (numerator == null ||
        denominator == null ||
        numerator <= 0 ||
        denominator <= 0) {
      return null;
    }
    return (numerator, denominator);
  }
}

/// A [VideoInfo] plus what was measured by looking at the actual pictures.
class VideoAnalysis {
  const VideoAnalysis({
    required this.info,
    this.crop,
    this.areas = const [],
    this.blueScreens = const [],
    this.interlaced = false,
    this.duplicateCycle,
    this.sound,
    this.tape,
    this.levels,
  });

  final VideoInfo info;

  /// The area that holds the picture when there is empty space around it.
  /// When it changes, this is the area that lasts the longest.
  final CropRect? crop;

  /// The areas that hold the picture one after the other when the movie is
  /// made of recordings that fill different parts of the frame, empty when
  /// all of it fills the same part.
  final List<PictureArea> areas;

  /// The blue screens of a video recorder, in order.
  final List<Stretch> blueScreens;

  /// The area that holds the picture at [position].
  CropRect areaAt(Duration position) =>
      areas.where((area) => position < area.end).firstOrNull?.crop ??
      areas.lastOrNull?.crop ??
      crop ??
      info.fullFrame;

  final bool interlaced;

  /// Set to `n` when one frame out of every `n` is a repeat of its neighbor,
  /// which happens when 25 frames per second material is stored as 30.
  final int? duplicateCycle;

  /// What was measured in the sound of the whole movie, null when the movie
  /// has no sound or it was not measured yet.
  final SoundAnalysis? sound;

  /// How much the picture looks like it was played from an analog video
  /// tape, null when that could not be measured.
  final TapeSigns? tape;

  /// The darkest and the brightest of the whole movie, null when that could
  /// not be measured.
  final Levels? levels;

  /// The height of the picture inside the empty space.
  int get pictureHeight => crop?.height ?? info.height;

  VideoAnalysis withSound(SoundAnalysis? sound) => VideoAnalysis(
    info: info,
    crop: crop,
    areas: areas,
    blueScreens: blueScreens,
    interlaced: interlaced,
    duplicateCycle: duplicateCycle,
    sound: sound,
    tape: tape,
    levels: levels,
  );

  VideoAnalysis withTape(TapeSigns? tape) => VideoAnalysis(
    info: info,
    crop: crop,
    areas: areas,
    blueScreens: blueScreens,
    interlaced: interlaced,
    duplicateCycle: duplicateCycle,
    sound: sound,
    tape: tape,
    levels: levels,
  );

  VideoAnalysis withLevels(Levels? levels) => VideoAnalysis(
    info: info,
    crop: crop,
    areas: areas,
    blueScreens: blueScreens,
    interlaced: interlaced,
    duplicateCycle: duplicateCycle,
    sound: sound,
    tape: tape,
    levels: levels,
  );

  VideoAnalysis withBlueScreens(List<Stretch> blueScreens) => VideoAnalysis(
    info: info,
    crop: crop,
    areas: areas,
    blueScreens: blueScreens,
    interlaced: interlaced,
    duplicateCycle: duplicateCycle,
    sound: sound,
    tape: tape,
    levels: levels,
  );
}

/// What gives away a picture that was played from an analog video tape.
///
/// Both are medians over samples of the movie, and both are ratios, so they
/// do not depend on how much moves in the picture.
class TapeSigns {
  const TapeSigns({
    required this.colorNoise,
    required this.bottomUnrest,
    this.tornBottom,
  });

  /// Above this [colorNoise] the colors are as noisy as those of a tape.
  /// Measured as 0.17 to 0.34 on VHS. DV has as much of it in dark rooms, so
  /// that it only counts where [tornBottom] could not be measured.
  static const tapeColorNoise = 0.12;

  /// Above this [bottomUnrest] the bottom rows tear like the head switching
  /// of a tape. Measured as 0.9 to 5.2 on VHS and 0.5 to 1.5 on DV, so that
  /// it only counts where [tornBottom] could not be measured.
  static const tapeBottomUnrest = 1.0;

  /// How much the colors change from frame to frame compared to the
  /// brightness.
  final double colorNoise;

  /// How much the bottom rows change from frame to frame compared to the
  /// rows in the middle of the picture.
  final double bottomUnrest;

  /// How much of the height the head switching of a tape tears at the bottom,
  /// in percent. The torn rows have next to no color. It is 0 without any and
  /// null when the picture has too little color to tell.
  final double? tornBottom;

  bool get hasHeadSwitching => switch (tornBottom) {
    final torn? => torn > 0,
    null => bottomUnrest > tapeBottomUnrest,
  };

  bool get hasTapeColorNoise =>
      tornBottom == null && colorNoise > tapeColorNoise;
}
