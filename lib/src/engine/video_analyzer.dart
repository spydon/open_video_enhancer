import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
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

/// Measures the properties of a movie that the enhancement pipeline adapts
/// to: black borders, interlacing and repeated frames, and the noise and hum
/// in its sound.
class VideoAnalyzer {
  const VideoAnalyzer(this.tools);

  final FfmpegTools tools;

  static const _sampleCount = 6;
  static const _sampleLength = Duration(seconds: 4);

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

  /// Probes [path] and samples the pictures inside [range].
  Future<VideoAnalysis> analyze(
    String path, {
    TimeRange range = const TimeRange(),
  }) async => analyzePictures(await probe(path), range: range);

  /// Samples the pictures of the movie described by [info] inside [range].
  Future<VideoAnalysis> analyzePictures(
    VideoInfo info, {
    TimeRange range = const TimeRange(),
  }) async {
    final start = range.startOr(Duration.zero);
    final length = range.lengthWithin(info.duration);
    final measurements = await Future.wait([
      for (var i = 0; i < _sampleCount; i++)
        _measure(info, start + length * ((i + 0.5) / _sampleCount)),
    ]);
    return combine(info, measurements);
  }

  /// Draws conclusions from the [measurements] taken across a movie.
  static VideoAnalysis combine(
    VideoInfo info,
    List<SampleMeasurement> measurements,
  ) {
    final crops = measurements.map((m) => m.crop).nonNulls;
    final picture = crops.isEmpty ? null : crops.reduce((a, b) => a.union(b));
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
      // Heavy noise makes a few progressive frames look combed, so a clear
      // share of all frames has to agree.
      interlaced: interlaced > progressive && interlaced * 4 >= total,
      duplicateCycle: _duplicateCycle(measurements),
    );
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
  /// of the whole movie, after removing rumble like the cleanup does. Returns null when the movie has no sound or it
  /// could not be measured.
  Future<SoundAnalysis?> measureSound(VideoInfo info) async {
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
    final levels = [for (final output in outputs) ...output];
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
}
