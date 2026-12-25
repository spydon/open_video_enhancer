import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

/// What one small sample frame of a movie looks like: the color of its
/// darkest and of its brightest parts, and the range of its brightness.
///
/// Lumas are fractions of 255 and chromas are offsets from neutral in
/// fractions of 255, the units that `colorcorrect` works in.
class ColorSample {
  const ColorSample({
    required this.shadowLuma,
    required this.shadowU,
    required this.shadowV,
    required this.highlightLuma,
    required this.highlightU,
    required this.highlightV,
    required this.black,
    required this.white,
    required this.middle,
  });

  /// Measures one frame of [ColorRestoration.sampleWidth] by
  /// [ColorRestoration.sampleHeight] pixels in `yuv444p`. Returns null when
  /// too little of the frame is neither black nor clipped white to tell its
  /// color.
  static ColorSample? measure(Uint8List frame) {
    const pixels = ColorRestoration.sampleWidth * ColorRestoration.sampleHeight;
    final luma = Uint8List.sublistView(frame, 0, pixels);
    final u = Uint8List.sublistView(frame, pixels, 2 * pixels);
    final v = Uint8List.sublistView(frame, 2 * pixels, 3 * pixels);
    final all = Int32List(256);
    final usable = Int32List(256);
    for (final y in luma) {
      all[y]++;
      if (y >= _lowestUsable && y <= _highestUsable) {
        usable[y]++;
      }
    }
    final usableCount = usable.fold(0, (sum, n) => sum + n);
    if (usableCount < pixels * ColorRestoration.usableShare) {
      return null;
    }
    int count(double share) => math.max(1, (usableCount * share).ceil());
    final shadowEdge = _percentile(usable, count(ColorRestoration.shadowShare));
    final highlightEdge = _percentile(
      usable,
      usableCount - count(ColorRestoration.highlightShare) + 1,
    );

    ({double luma, double u, double v}) group(bool Function(int y) inside) {
      final us = Int32List(256);
      final vs = Int32List(256);
      var count = 0;
      var lumaSum = 0;
      for (var i = 0; i < pixels; i++) {
        final y = luma[i];
        if (y < _lowestUsable || y > _highestUsable || !inside(y)) {
          continue;
        }
        us[u[i]]++;
        vs[v[i]]++;
        count++;
        lumaSum += y;
      }
      return (
        luma: lumaSum / count / 255,
        u: _percentile(us, (count + 1) ~/ 2) / 255 - 0.5,
        v: _percentile(vs, (count + 1) ~/ 2) / 255 - 0.5,
      );
    }

    final shadows = group((y) => y <= shadowEdge);
    final highlights = group((y) => y >= highlightEdge);
    final tail = math.max(1, (pixels * ColorRestoration.levelsShare).round());
    return ColorSample(
      shadowLuma: shadows.luma,
      shadowU: shadows.u,
      shadowV: shadows.v,
      highlightLuma: highlights.luma,
      highlightU: highlights.u,
      highlightV: highlights.v,
      black: _percentile(all, tail) / 255,
      white: _percentile(all, pixels - tail + 1) / 255,
      middle: _percentile(all, (pixels + 1) ~/ 2) / 255,
    );
  }

  /// The median of every measurement of [samples] on its own.
  static ColorSample median(List<ColorSample> samples) {
    double of(double Function(ColorSample sample) value) {
      final values = samples.map(value).toList()..sort();
      final middle = values.length ~/ 2;
      return values.length.isOdd
          ? values[middle]
          : (values[middle - 1] + values[middle]) / 2;
    }

    return ColorSample(
      shadowLuma: of((s) => s.shadowLuma),
      shadowU: of((s) => s.shadowU),
      shadowV: of((s) => s.shadowV),
      highlightLuma: of((s) => s.highlightLuma),
      highlightU: of((s) => s.highlightU),
      highlightV: of((s) => s.highlightV),
      black: of((s) => s.black),
      white: of((s) => s.white),
      middle: of((s) => s.middle),
    );
  }

  /// Darker pixels hold too little color to measure.
  static const _lowestUsable = 22;

  /// Brighter pixels are clipped, and clipping makes them look neutral
  /// whatever the color of the light was.
  static const _highestUsable = 220;

  /// The smallest value that at least [rank] of the counted values in
  /// [histogram] are at or below.
  static int _percentile(Int32List histogram, int rank) {
    var seen = 0;
    for (var value = 0; value < histogram.length; value++) {
      seen += histogram[value];
      if (seen >= rank) {
        return value;
      }
    }
    return histogram.length - 1;
  }

  final double shadowLuma;
  final double shadowU;
  final double shadowV;
  final double highlightLuma;
  final double highlightU;
  final double highlightV;

  /// The luma that half a percent of the frame is darker than.
  final double black;

  /// The luma that half a percent of the frame is brighter than.
  final double white;

  /// The median luma.
  final double middle;
}

/// The settings of `colorcorrect` and `eq` that restore the colors of one
/// stretch of a movie.
class ColorCorrection {
  const ColorCorrection({
    this.blueShadows = 0,
    this.blueHighlights = 0,
    this.redShadows = 0,
    this.redHighlights = 0,
    this.saturation = 1,
    this.contrast = 1,
    this.brightness = 0,
    this.gamma = 1,
  });

  /// Makes the shadows and the highlights of [sample] neutral and stretches
  /// its brightness over the whole range, by [amount] from 0 to 1.
  ///
  /// A cast that fades with the light, as on film shot under the wrong
  /// light, moves the chroma in proportion to the luma, while a cast of the
  /// shadows alone moves it by the same amount everywhere. A straight line
  /// through the chroma of the shadows and of the highlights covers both,
  /// and `colorcorrect` shifts the chroma along such a line without ever
  /// passing through RGB, which would clip the channel that the cast
  /// pushed below zero.
  ///
  /// Only part of a cast between yellow and red is removed. Warm light
  /// indoors is part of how a scene looked, and the brightest parts of a
  /// warm scene are often skin or wood rather than something white.
  factory ColorCorrection.restoring(ColorSample sample, double amount) {
    final span = sample.highlightLuma - sample.shadowLuma;
    ({double u, double v}) shift(double u, double v) {
      final strength = u * u + v * v;
      final warmth = strength > 0
          ? 2 * math.max(0.0, -u) * math.max(0.0, v) / strength
          : 0.0;
      final share =
          amount * (1 - (1 - ColorRestoration.warmCorrection) * warmth);
      double limit(double value) =>
          -share *
          value.clamp(
            -ColorRestoration.largestShift,
            ColorRestoration.largestShift,
          );
      return (u: limit(u), v: limit(v));
    }

    final low = shift(sample.shadowU, sample.shadowV);
    final high = shift(sample.highlightU, sample.highlightV);
    ({double atBlack, double atWhite}) line(double low, double high) {
      if (span < ColorRestoration.shortestSpan) {
        final offset = (low + high) / 2;
        return (atBlack: offset, atWhite: offset);
      }
      final slope = (high - low) / span;
      final atBlack = low - slope * sample.shadowLuma;
      return (
        atBlack: atBlack.clamp(-1.0, 1.0),
        atWhite: (atBlack + slope).clamp(-1.0, 1.0),
      );
    }

    final blue = line(low.u, high.u);
    final red = line(low.v, high.v);

    const black = 16 / 255;
    const white = 235 / 255;
    final darkest = math.max(black, sample.black);
    final brightest = math.min(white, sample.white);
    final stretch = brightest - darkest > 0
        ? ((white - black) / (brightest - darkest)).clamp(
            1.0,
            ColorRestoration.largestStretch,
          )
        : 1.0;
    final contrast = 1 + amount * (stretch - 1);
    final offset = amount * (black - darkest * stretch);
    final middle = sample.middle.clamp(0.05, 0.95);
    final stretchedMiddle = (contrast * middle + offset).clamp(0.01, 0.99);
    final gamma = stretchedMiddle < middle
        ? (math.log(stretchedMiddle) / math.log(middle)).clamp(
            1.0,
            ColorRestoration.largestGamma,
          )
        : 1.0;
    return ColorCorrection(
      blueShadows: blue.atBlack,
      blueHighlights: blue.atWhite,
      redShadows: red.atBlack,
      redHighlights: red.atWhite,
      saturation: 1 + ColorRestoration.saturationBoost * amount,
      contrast: contrast,
      brightness: offset + 0.5 * contrast - 0.5,
      gamma: gamma,
    );
  }

  final double blueShadows;
  final double blueHighlights;
  final double redShadows;
  final double redHighlights;

  /// How much the chroma is multiplied by after it has been shifted.
  final double saturation;

  /// The `eq` contrast and brightness that stretch the luma.
  final double contrast;
  final double brightness;

  /// The `eq` gamma that keeps the stretch from darkening the midtones.
  final double gamma;

  /// The options of `colorcorrect` and of `eq` as `name=value` pairs.
  Map<String, Map<String, String>> get options => {
    'colorcorrect': {
      'bl': _number(blueShadows),
      'bh': _number(blueHighlights),
      'rl': _number(redShadows),
      'rh': _number(redHighlights),
      'saturation': _number(saturation),
    },
    'eq': {
      'contrast': _number(contrast),
      'brightness': _number(brightness),
      'gamma': _number(gamma),
    },
  };

  static String _number(double value) {
    final text = value.toStringAsFixed(4);
    return text == '-0.0000' ? '0.0000' : text;
  }
}

/// Restores the colors of a faded or tinted movie shot by shot.
///
/// A measuring pass writes small sample frames at [samplesPerSecond] and
/// logs where the shots change. Every sample is measured, the measurements
/// of the samples within [smoothing] of each other inside one shot are
/// combined, and the resulting corrections are handed to `colorcorrect` and
/// `eq` through `sendcmd` while the movie plays. The correction follows slow
/// changes of the light within a shot and changes at once at a cut.
class ColorRestoration {
  const ColorRestoration({
    required this.samples,
    required this.cuts,
    required this.amount,
  });

  static const sampleWidth = 64;
  static const sampleHeight = 48;
  static const samplesPerSecond = 5;
  static const frameBytes = sampleWidth * sampleHeight * 3;

  /// The `scdet` threshold above which a frame starts a new shot.
  static const cutThreshold = 10;

  /// The share of usable pixels whose color tells the color of the shadows
  /// and, at the other end, of the highlights.
  static const shadowShare = 0.02;
  static const highlightShare = 0.02;

  /// The share of a frame that has to be neither black nor clipped white.
  static const usableShare = 0.1;

  /// The share of a frame that may end up black or white when the
  /// brightness is stretched.
  static const levelsShare = 0.005;

  /// How far apart in luma the shadows and the highlights have to be to
  /// tell a cast that grows with the light from one that does not.
  static const shortestSpan = 0.15;

  /// The largest chroma shift, which keeps a picture of one strong color
  /// from turning into its opposite.
  static const largestShift = 0.4;

  /// The share of a warm cast that is removed.
  static const warmCorrection = 0.15;

  /// The largest factor the brightness range is stretched by.
  static const largestStretch = 1.5;

  /// The largest gamma that lifts the midtones back to where they were
  /// before the stretch.
  static const largestGamma = 1.6;

  /// How much the colors are made more vivid at full strength, to bring
  /// back some of what fading took.
  static const saturationBoost = 0.15;

  /// How far apart in time samples of one shot are combined.
  static const smoothing = Duration(seconds: 1);

  /// The names of the filters that the commands are sent to.
  static const colorFilter = 'colorcorrect@restore';
  static const levelsFilter = 'eq@restore';

  /// The filters that analyze the frames of the measuring pass, after the
  /// cadence and the crop.
  static String get measureFilters =>
      'scale=$sampleWidth:$sampleHeight:flags=area,'
      'scdet=threshold=$cutThreshold,'
      'fps=$samplesPerSecond,format=yuv444p';

  /// Reads the times of the cuts that `scdet` logged, in seconds.
  static List<double> parseCuts(String log) => [
    for (final match in _cutPattern.allMatches(log)) double.parse(match[1]!),
  ];

  static final _cutPattern = RegExp(r'lavfi\.scd\.time: ([0-9.]+)');

  /// Measures every frame of [data], the raw sample frames of the measuring
  /// pass.
  static List<ColorSample?> measureAll(Uint8List data) => [
    for (
      var offset = 0;
      offset + frameBytes <= data.length;
      offset += frameBytes
    )
      ColorSample.measure(
        Uint8List.sublistView(data, offset, offset + frameBytes),
      ),
  ];

  /// The sample measurements, at `index / samplesPerSecond` seconds.
  final List<ColorSample?> samples;

  /// The times in seconds where a new shot starts.
  final List<double> cuts;

  /// How strongly the colors are restored, from 0 to 1.
  final double amount;

  /// The correction at each sample, combined from the samples around it in
  /// the same shot. Samples that could not be measured take the correction
  /// of the shot, or none when nothing in the shot could be measured.
  List<ColorCorrection> get corrections {
    final reach = smoothing.inMicroseconds * samplesPerSecond ~/ 1000000;
    final shots = _shotOfSamples();
    return [
      for (var index = 0; index < samples.length; index++)
        _correctionAround(index, reach, shots),
    ];
  }

  ColorCorrection _correctionAround(int index, int reach, List<int> shots) {
    List<ColorSample> measured(int from, int to) => [
      for (
        var i = math.max(0, from);
        i <= math.min(samples.length - 1, to);
        i++
      )
        if (shots[i] == shots[index]) ?samples[i],
    ];
    var around = measured(index - reach, index + reach);
    if (around.isEmpty) {
      around = measured(0, samples.length - 1);
    }
    return around.isEmpty
        ? const ColorCorrection()
        : ColorCorrection.restoring(ColorSample.median(around), amount);
  }

  List<int> _shotOfSamples() {
    final sorted = [...cuts]..sort();
    var shot = 0;
    return [
      for (var index = 0; index < samples.length; index++)
        () {
          final time = index / samplesPerSecond;
          while (shot < sorted.length && sorted[shot] <= time) {
            shot++;
          }
          return shot;
        }(),
    ];
  }

  /// The `sendcmd` script that applies the corrections, with times moved by
  /// [offset] seconds.
  String commands({double offset = 0}) {
    final corrections = this.corrections;
    if (corrections.isEmpty) {
      return '';
    }
    final changes = <(double, ColorCorrection)>[
      (0, corrections.first),
      for (var index = 1; index < corrections.length; index++)
        (index / samplesPerSecond, corrections[index]),
      for (final cut in cuts)
        if (_sampleAfter(cut) case final index? when index < corrections.length)
          (cut, corrections[index]),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return [
      for (final (time, correction) in changes)
        // Rounded down, as a command that comes too late misses the first
        // frame of a shot.
        '${((math.max(0, time + offset) * 1000).floor() / 1000).toStringAsFixed(3)} '
            '${_commandsOf(correction)};',
    ].join('\n');
  }

  int? _sampleAfter(double time) {
    final index = (time * samplesPerSecond).ceil();
    return index >= 0 ? index : null;
  }

  static String _commandsOf(ColorCorrection correction) => [
    for (final MapEntry(key: filter, value: options)
        in correction.options.entries)
      for (final MapEntry(key: name, value: value) in options.entries)
        '${filter == 'eq' ? levelsFilter : colorFilter} $name $value',
  ].join(', ');

  /// The filters that apply the corrections of [script], a file written by
  /// [writeCommands]. They change nothing until the first command arrives
  /// with the first frame.
  static String filters(String script) =>
      'sendcmd=f=$script,$colorFilter,$levelsFilter';

  /// Measures the sample frames in the file [samples], which the measuring
  /// pass wrote, and writes the commands that restore the colors of the
  /// shots that start at [cuts] to [script]. The frames are measured away
  /// from the interface, because a long movie has many of them.
  static Future<void> writeCommands({
    required String samples,
    required String script,
    required List<double> cuts,
    required double amount,
  }) async {
    final commands = await Isolate.run(
      () => ColorRestoration(
        samples: measureAll(File(samples).readAsBytesSync()),
        cuts: cuts,
        amount: amount,
      ).commands(),
    );
    await File(script).writeAsString(
      commands.isEmpty
          ? '0 ${_commandsOf(const ColorCorrection())};'
          : commands,
    );
  }
}
