import 'dart:math' as math;
import 'dart:typed_data';

import 'package:open_video_enhancer/src/engine/video_info.dart';

/// What the sound of a whole movie sounds like where nothing happens.
class SoundAnalysis {
  const SoundAnalysis({
    required this.noiseFloor,
    this.quietStretch,
    this.humFrequency,
  });

  /// The length of the windows whose levels are compared.
  static const window = Duration(milliseconds: 250);

  /// The share of windows that are quieter than the noise floor.
  static const floorPercentile = 0.1;

  /// How far above the noise floor a window still counts as quiet.
  static const quietMargin = 3.0;

  /// Windows below this level hold digital silence, not the noise of the
  /// recording.
  static const silence = -90.0;

  static const shortestQuietStretch = Duration(seconds: 1);
  static const longestQuietStretch = Duration(seconds: 4);

  /// The length of the stretches that are searched for hum.
  static const humWindow = Duration(seconds: 1);

  /// How many stretches across the movie are searched for hum.
  static const humWindowCount = 12;

  /// The sample rate the hum stretches are decoded at, which covers the
  /// first overtones of the hum with room to spare.
  static const humSampleRate = 2000;

  /// How far above its neighborhood an overtone has to stand out to count.
  static const humProminence = 8.0;

  /// How many overtones have to stand out before hum counts as found.
  static const humOvertones = 3;

  /// The level of the steady background noise in dBFS, after removing
  /// rumble: the level that a tenth of all quarter second windows stay
  /// below.
  final double noiseFloor;

  /// The longest stretch at the noise floor, where the noise profile of the
  /// hiss is sampled. Null when no stretch is long enough.
  final ({Duration start, Duration length})? quietStretch;

  /// The frequency of the power grid whose hum was found, 50 or 60, or null
  /// when there is none.
  final int? humFrequency;

  /// Reads the window levels that `astats` reported through `ametadata` in
  /// the order they were printed. Windows of digital silence are negative
  /// infinity.
  static List<double> parseLevels(String output) => [
    for (final match in _levelPattern.allMatches(output))
      switch (match[1]!) {
        '-inf' => double.negativeInfinity,
        '+inf' || 'inf' => double.infinity,
        final number => double.tryParse(number) ?? double.negativeInfinity,
      },
  ];

  static final _levelPattern = RegExp(
    r'lavfi\.astats\.Overall\.RMS_level=(\S+)',
  );

  /// The [levels] with those that touch one of the [stretches] unknown.
  static List<double> without(List<Stretch> stretches, List<double> levels) => [
    for (final (index, level) in levels.indexed)
      stretches.any(
            (stretch) =>
                window * index < stretch.end &&
                window * (index + 1) > stretch.start,
          )
          ? double.nan
          : level,
  ];

  /// The level that a tenth of the finite [levels] stay below, null when
  /// there are none.
  static double? floorOf(List<double> levels) {
    final finite = levels.where((level) => level.isFinite).toList()..sort();
    if (finite.isEmpty) {
      return null;
    }
    return finite[(finite.length * floorPercentile).floor()];
  }

  /// The longest run of windows that stay within [quietMargin] of [floor],
  /// as the index of its first window and the number of windows, capped at
  /// [longestQuietStretch]. Null when no run lasts [shortestQuietStretch].
  static ({int start, int count})? quietRun(List<double> levels, double floor) {
    final shortest = _windows(shortestQuietStretch);
    final longest = _windows(longestQuietStretch);
    var best = (start: 0, count: 0);
    var start = 0;
    for (var index = 0; index <= levels.length; index++) {
      final level = index < levels.length ? levels[index] : double.infinity;
      final quiet = level >= silence && level <= floor + quietMargin;
      if (quiet) {
        continue;
      }
      if (index - start > best.count) {
        best = (start: start, count: index - start);
      }
      start = index + 1;
    }
    if (best.count < shortest) {
      return null;
    }
    return (start: best.start, count: math.min(best.count, longest));
  }

  /// The first windows of up to [humWindowCount] stretches of [humWindow]
  /// that stay close to [floor], spread evenly over the movie. These are
  /// pauses inside recordings, where hum is easiest to hear.
  static List<int> humRuns(List<double> levels, double floor) {
    final length = _windows(humWindow);
    final candidates = <int>[];
    var index = 0;
    while (index + length <= levels.length) {
      final run = levels.getRange(index, index + length);
      if (run.every(
        (level) => level >= floor - quietMargin && level <= floor + quietMargin,
      )) {
        candidates.add(index);
        index += length;
      } else {
        index++;
      }
    }
    final count = math.min(humWindowCount, candidates.length);
    return [
      for (var i = 0; i < count; i++)
        candidates[((i + 0.5) * candidates.length / count).floor()],
    ];
  }

  /// Finds the hum of a 50 or 60 Hz power grid in [stretches] of sound
  /// sampled at [sampleRate].
  ///
  /// Hum is a comb of overtones at exact multiples of the grid frequency
  /// that is there in every pause. An overtone counts when the average
  /// power at its frequency stands [humProminence] above the median of its
  /// neighborhood. Overtones that both grids share, such as 300 Hz, say
  /// nothing about the grid and are skipped.
  static int? detectHum(List<Float32List> stretches, int sampleRate) {
    final usable = stretches.where((s) => s.length >= sampleRate ~/ 4);
    if (usable.isEmpty) {
      return null;
    }
    double power(double frequency) =>
        usable.fold(
          0.0,
          (sum, s) => sum + _tonePower(s, frequency, sampleRate),
        ) /
        usable.length;

    ({int count, double total}) score(int grid) {
      final other = grid == 50 ? 60 : 50;
      final overtones = [
        for (var k = 1; k * grid <= 500; k++)
          if ((k * grid) % other != 0) k * grid,
      ].take(7);
      var count = 0;
      var total = 0.0;
      for (final frequency in overtones) {
        final neighborhood = [
          for (final offset in const [6, 9, 12, 15]) ...[
            power(frequency - offset.toDouble()),
            power(frequency + offset.toDouble()),
          ],
        ]..sort();
        final median = (neighborhood[3] + neighborhood[4]) / 2;
        final prominence = _decibels(power(frequency.toDouble()) / median);
        if (prominence >= humProminence) {
          count++;
          total += prominence;
        }
      }
      return (count: count, total: total);
    }

    final fifty = score(50);
    final sixty = score(60);
    final found = [
      if (fifty.count >= humOvertones) (50, fifty),
      if (sixty.count >= humOvertones) (60, sixty),
    ];
    if (found.isEmpty) {
      return null;
    }
    found.sort(
      (a, b) => b.$2.count != a.$2.count
          ? b.$2.count.compareTo(a.$2.count)
          : b.$2.total.compareTo(a.$2.total),
    );
    return found.first.$1;
  }

  /// Reads the noise profile that `afftdn` printed after sampling noise,
  /// which only appears in a log at the debug level. Null when the log has
  /// no complete profile.
  static List<double>? parseNoiseProfile(String log) {
    final match = _profilePattern.allMatches(log).lastOrNull;
    if (match == null) {
      return null;
    }
    final values = [
      for (final part in match[1]!.trim().split(RegExp(r'\s+')))
        double.tryParse(part),
    ];
    if (values.length != profileBands ||
        values.any((value) => value == null || !value.isFinite)) {
      return null;
    }
    return values.cast<double>();
  }

  /// The number of bands of an `afftdn` noise profile.
  static const profileBands = 15;

  static final _profilePattern = RegExp(r'\] bn=([-0-9. ]+)');

  static int _windows(Duration length) =>
      length.inMicroseconds ~/ window.inMicroseconds;

  /// The power of the sine at [frequency] in [samples], measured through a
  /// Hann window and scaled so that a full scale sine has a power of 1.
  static double _tonePower(
    Float32List samples,
    double frequency,
    int sampleRate,
  ) {
    final n = samples.length;
    final step = 2 * math.pi * frequency / sampleRate;
    var real = 0.0;
    var imaginary = 0.0;
    for (var k = 0; k < n; k++) {
      final weighted = samples[k] * (0.5 - 0.5 * math.cos(2 * math.pi * k / n));
      real += weighted * math.cos(step * k);
      imaginary -= weighted * math.sin(step * k);
    }
    final amplitude = 4 * math.sqrt(real * real + imaginary * imaginary) / n;
    return amplitude * amplitude;
  }

  static double _decibels(double ratio) =>
      ratio > 0 ? 10 * math.log(ratio) / math.ln10 : double.negativeInfinity;
}
