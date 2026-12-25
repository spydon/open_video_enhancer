import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

/// The headings that the filters are grouped under.
enum LookGroup {
  warm('Warm'),
  cool('Cool'),
  vintage('Vintage'),
  film('Film'),
  blackAndWhite('Black and white'),
  cinematic('Cinematic'),
  vivid('Vivid'),
  custom('Custom');

  const LookGroup(this.label);

  final String label;
}

/// A filter that gives the finished picture a look, such as a warm
/// nostalgic one or that of a film stock.
///
/// Every filter but [none] and [custom] is a color [grade], which becomes a
/// 3D LUT, and some add a vignette, grain or the weave of a film gate.
/// [custom] reads the 3D LUT from a `.cube` file of the user.
enum Look {
  none('None', null, Grade()),

  goldenHour(
    'Golden hour',
    LookGroup.warm,
    Grade(
      gain: (1.07, 1.01, 0.86),
      blacks: (0.03, 0.02, 0.01),
      gamma: (1.06, 1.04, 1.0),
      saturation: 1.12,
      highlights: (0.03, 0.015, -0.02),
    ),
  ),
  sepia(
    'Sepia',
    LookGroup.warm,
    Grade(
      mono: (0.3, 0.59, 0.11),
      blacks: (0.06, 0.04, 0.02),
      whites: (1.0, 0.92, 0.76),
      contrast: -0.1,
      shadows: (0.02, 0.0, -0.03),
    ),
  ),
  sunset(
    'Sunset',
    LookGroup.warm,
    Grade(
      gain: (1.1, 0.95, 0.9),
      blacks: (0.05, 0.02, 0.05),
      whites: (1.0, 0.96, 0.92),
      contrast: -0.25,
      saturation: 1.08,
      shadows: (0.03, -0.02, 0.04),
      highlights: (0.05, 0.0, -0.02),
    ),
  ),

  nordic(
    'Nordic',
    LookGroup.cool,
    Grade(
      gain: (0.97, 1.0, 1.04),
      saturation: 0.7,
      contrast: 0.1,
      shadows: (-0.03, 0.0, 0.05),
      highlights: (0.0, 0.0, 0.01),
    ),
  ),
  moonlight(
    'Moonlight',
    LookGroup.cool,
    Grade(
      gain: (0.75, 0.88, 1.08),
      gamma: (0.8, 0.82, 0.9),
      saturation: 0.6,
      contrast: 0.15,
      whites: (0.86, 0.9, 1.0),
      shadows: (-0.02, 0.0, 0.05),
    ),
  ),
  arctic(
    'Arctic',
    LookGroup.cool,
    Grade(
      gain: (0.97, 1.02, 1.1),
      gamma: (1.2, 1.2, 1.22),
      blacks: (0.04, 0.05, 0.07),
      saturation: 0.55,
      contrast: -0.1,
    ),
  ),

  faded(
    'Faded',
    LookGroup.vintage,
    Grade(
      blacks: (0.1, 0.09, 0.08),
      whites: (0.97, 0.95, 0.85),
      contrast: -0.3,
      saturation: 0.82,
    ),
  ),
  super8(
    'Super 8',
    LookGroup.vintage,
    Grade(
      gain: (1.08, 1.0, 0.82),
      blacks: (0.05, 0.035, 0.02),
      whites: (1.0, 0.97, 0.88),
      contrast: 0.1,
      saturation: 0.9,
    ),
    vignette: 0.6,
    grain: 0.35,
    weave: true,
  ),
  seventies(
    '1970s',
    LookGroup.vintage,
    Grade(
      gain: (1.05, 1.0, 0.86),
      blacks: (0.06, 0.07, 0.03),
      whites: (1.0, 0.96, 0.84),
      contrast: -0.15,
      saturation: 0.75,
      shadows: (0.0, 0.03, -0.02),
    ),
  ),
  instant(
    'Instant photo',
    LookGroup.vintage,
    Grade(
      blacks: (0.04, 0.09, 0.1),
      whites: (1.0, 0.97, 0.88),
      contrast: -0.3,
      gamma: (1.05, 1.05, 1.0),
      saturation: 0.88,
    ),
    vignette: 0.3,
  ),

  slideFilm(
    'Slide film',
    LookGroup.film,
    Grade(contrast: 0.45, gamma: (0.95, 0.95, 0.95), saturation: 1.4),
  ),
  negativeFilm(
    'Negative film',
    LookGroup.film,
    Grade(
      blacks: (0.04, 0.04, 0.04),
      whites: (0.96, 0.96, 0.95),
      contrast: -0.25,
      gamma: (1.05, 1.06, 1.04),
      saturation: 0.82,
      highlights: (0.01, 0.01, -0.01),
    ),
  ),
  crossProcessed(
    'Cross-processed',
    LookGroup.film,
    Grade(
      blacks: (0.0, 0.0, 0.12),
      whites: (1.0, 1.0, 0.8),
      gamma: (1.0, 1.1, 0.95),
      contrast: 0.3,
      saturation: 1.15,
      highlights: (0.02, 0.05, -0.03),
    ),
  ),

  neutralBlackAndWhite(
    'Neutral',
    LookGroup.blackAndWhite,
    Grade(mono: (0.2126, 0.7152, 0.0722)),
  ),
  highContrastBlackAndWhite(
    'High contrast',
    LookGroup.blackAndWhite,
    Grade(mono: (0.35, 0.55, 0.1), contrast: 0.75),
  ),
  silvery(
    'Silvery',
    LookGroup.blackAndWhite,
    Grade(
      mono: (0.25, 0.65, 0.1),
      gamma: (1.18, 1.18, 1.18),
      blacks: (0.06, 0.07, 0.08),
      contrast: -0.2,
      whites: (0.97, 0.99, 1.0),
    ),
  ),
  noir(
    'Noir',
    LookGroup.blackAndWhite,
    Grade(mono: (0.3, 0.6, 0.1), contrast: 0.6, gamma: (0.85, 0.85, 0.85)),
    vignette: 0.75,
  ),

  tealAndOrange(
    'Teal and orange',
    LookGroup.cinematic,
    Grade(
      gamma: (0.92, 0.92, 0.92),
      contrast: 0.15,
      saturation: 1.1,
      shadows: (-0.07, 0.01, 0.06),
      highlights: (0.06, 0.02, -0.05),
    ),
  ),
  bleachBypass(
    'Bleach bypass',
    LookGroup.cinematic,
    Grade(contrast: 0.55, gamma: (0.95, 0.95, 0.95), saturation: 0.45),
  ),

  punchy('Punchy', LookGroup.vivid, Grade(contrast: 0.3, saturation: 1.35)),

  custom('Your own LUT file', LookGroup.custom, Grade());

  const Look(
    this.label,
    this.group,
    this.grade, {
    this.vignette = 0,
    this.grain = 0,
    this.weave = false,
  });

  final String label;

  /// The heading the filter is listed under, null for [none].
  final LookGroup? group;

  /// The color grade of a built-in filter.
  final Grade grade;

  /// The angle of the vignette at full strength, in radians, 0 for none.
  final double vignette;

  /// The grain that is added at full strength, from 0 to 1.
  final double grain;

  /// Whether the picture weaves a little, like film in the gate of a
  /// projector.
  final bool weave;
}

/// Red, green and blue from 0 to 1.
typedef Rgb = (double, double, double);

/// A color grade, applied in the order of its fields.
class Grade {
  const Grade({
    this.mono,
    this.gain = (1, 1, 1),
    this.contrast = 0,
    this.gamma = (1, 1, 1),
    this.blacks = (0, 0, 0),
    this.whites = (1, 1, 1),
    this.saturation = 1,
    this.shadows = (0, 0, 0),
    this.highlights = (0, 0, 0),
  });

  /// The weights of red, green and blue in a black and white picture, null
  /// to keep the colors.
  final Rgb? mono;

  /// Multiplies every channel, which tints or warms the picture.
  final Rgb gain;

  /// An S curve from -1 to 1. Positive values deepen the contrast and
  /// negative values soften it.
  final double contrast;

  /// Values above 1 brighten the midtones of a channel.
  final Rgb gamma;

  /// Where black ends up, which lifts and tints the shadows.
  final Rgb blacks;

  /// Where white ends up, which softens and tints the highlights.
  final Rgb whites;

  /// 0 is black and white, 1 keeps the colors as they are.
  final double saturation;

  /// Added to dark colors, fading out toward the bright ones.
  final Rgb shadows;

  /// Added to bright colors, fading out toward the dark ones.
  final Rgb highlights;

  /// The color that [color] becomes.
  Rgb apply(Rgb color) {
    var (r, g, b) = color;
    if (mono case (final wr, final wg, final wb)) {
      r = g = b = wr * r + wg * g + wb * b;
    }
    final (gr, gg, gb) = gain;
    r *= gr;
    g *= gg;
    b *= gb;
    double tone(double value, double gamma, double black, double white) {
      final curved = _contrast(value.clamp(0, 1), contrast);
      final lifted = math.pow(curved, 1 / gamma).toDouble();
      return black + lifted * (white - black);
    }

    r = tone(r, gamma.$1, blacks.$1, whites.$1);
    g = tone(g, gamma.$2, blacks.$2, whites.$2);
    b = tone(b, gamma.$3, blacks.$3, whites.$3);
    final luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    r = luma + (r - luma) * saturation;
    g = luma + (g - luma) * saturation;
    b = luma + (b - luma) * saturation;
    final dark = math.pow(1 - luma.clamp(0, 1), 2).toDouble();
    final bright = math.pow(luma.clamp(0, 1), 2).toDouble();
    return (
      (r + shadows.$1 * dark + highlights.$1 * bright).clamp(0, 1),
      (g + shadows.$2 * dark + highlights.$2 * bright).clamp(0, 1),
      (b + shadows.$3 * dark + highlights.$3 * bright).clamp(0, 1),
    );
  }

  /// Mixes [value] with a smooth S curve. A negative [amount] moves the
  /// other way, which flattens the midtones instead. Both stay monotonic.
  static double _contrast(double value, double amount) {
    final smooth = value * value * (3 - 2 * value);
    return value + (smooth - value) * amount;
  }
}

/// A 3D LUT as in a `.cube` file: [size] steps per channel, red changing
/// fastest, over the input range from [domainMin] to [domainMax].
class CubeLut {
  CubeLut({
    required this.size,
    required this.values,
    this.domainMin = (0, 0, 0),
    this.domainMax = (1, 1, 1),
  }) : assert(values.length == size * size * size);

  /// The LUT of [grade] with [size] steps per channel.
  factory CubeLut.ofGrade(Grade grade, {int size = defaultSize}) => CubeLut(
    size: size,
    values: [
      for (var b = 0; b < size; b++)
        for (var g = 0; g < size; g++)
          for (var r = 0; r < size; r++)
            grade.apply((r / (size - 1), g / (size - 1), b / (size - 1))),
    ],
  );

  /// Reads the `.cube` file at [path]. Only numbers and keywords matter, so
  /// the text is read as Latin-1, which accepts titles in any encoding.
  ///
  /// Throws a [FormatException] when it holds no 3D LUT and a
  /// [FileSystemException] when it can not be read.
  factory CubeLut.read(String path) =>
      CubeLut.parse(latin1.decode(File(path).readAsBytesSync()));

  /// Whether ffmpeg stops at the header of the `.cube` file at [path],
  /// because it holds a keyword that ffmpeg does not know. ffmpeg skips
  /// everything in front of the size.
  static bool confusesFfmpeg(String path) {
    final String text;
    try {
      final file = File(path).openSync();
      try {
        text = latin1.decode(file.readSync(_headerBytes));
      } finally {
        file.closeSync();
      }
    } on FileSystemException {
      return false;
    }
    return const LineSplitter()
        .convert(text)
        .map((line) => line.trim())
        .skipWhile((line) => !line.startsWith('LUT_3D_SIZE'))
        .skip(1)
        .takeWhile((line) => !line.startsWith(RegExp(r'[-+.\d]')))
        .any(
          (line) =>
              line.isNotEmpty &&
              !line.startsWith(RegExp('#|TITLE|DOMAIN_M(IN|AX)')),
        );
  }

  static const _headerBytes = 64 * 1024;

  /// Reads the text of a `.cube` file.
  ///
  /// Throws a [FormatException] when it holds no 3D LUT.
  factory CubeLut.parse(String text) {
    int? size;
    Rgb domainMin = (0, 0, 0);
    Rgb domainMax = (1, 1, 1);
    final values = <Rgb>[];
    Rgb triple(List<String> parts, String line) {
      final numbers = parts.map(double.tryParse).toList();
      if (numbers.length != 3 || numbers.contains(null)) {
        throw FormatException('The line "$line" does not hold three numbers.');
      }
      return (numbers[0]!, numbers[1]!, numbers[2]!);
    }

    for (final raw in text.split(RegExp(r'\r?\n|\r'))) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) {
        continue;
      }
      final parts = line.split(RegExp(r'\s+'));
      switch (parts.first) {
        case 'TITLE':
          continue;
        case 'LUT_1D_SIZE':
          throw const FormatException(
            'The file holds a 1D LUT. Only 3D LUTs can be used.',
          );
        case 'LUT_3D_SIZE':
          size = parts.length == 2 ? int.tryParse(parts[1]) : null;
          if (size == null || size < 2 || size > 256) {
            throw FormatException('"$line" is not a size from 2 to 256.');
          }
        case 'DOMAIN_MIN':
          domainMin = triple(parts.skip(1).toList(), line);
        case 'DOMAIN_MAX':
          domainMax = triple(parts.skip(1).toList(), line);
        case 'LUT_3D_INPUT_RANGE':
          final range = parts.skip(1).map(double.tryParse).toList();
          if (range case [final double min, final double max]) {
            domainMin = (min, min, min);
            domainMax = (max, max, max);
          } else {
            throw FormatException('"$line" is not a range of two numbers.');
          }
        case _ when RegExp(r'^[A-Z][A-Z0-9_]*$').hasMatch(parts.first):
          // A keyword of another program.
          continue;
        default:
          values.add(triple(parts, line));
      }
    }
    if (size == null) {
      throw const FormatException('The file holds no LUT_3D_SIZE.');
    }
    if (values.length != size * size * size) {
      throw FormatException(
        'The file holds ${values.length} colors where a LUT of size $size '
        'holds ${size * size * size}.',
      );
    }
    return CubeLut(
      size: size,
      values: values,
      domainMin: domainMin,
      domainMax: domainMax,
    );
  }

  static const Rgb _black = (0, 0, 0);
  static const Rgb _white = (1, 1, 1);

  /// The steps per channel of the LUTs of the built-in filters.
  static const defaultSize = 33;

  final int size;
  final List<Rgb> values;
  final Rgb domainMin;
  final Rgb domainMax;

  /// This LUT mixed with one that changes nothing, where an [amount] of 1
  /// keeps it as it is.
  CubeLut withStrength(double amount) {
    if (amount >= 1) {
      return this;
    }
    double step(int index, double min, double max) =>
        min + (max - min) * index / (size - 1);
    double mix(double unchanged, double changed) =>
        unchanged + (changed - unchanged) * amount;
    return CubeLut(
      size: size,
      domainMin: domainMin,
      domainMax: domainMax,
      values: [
        for (final (index, (r, g, b)) in values.indexed)
          (
            mix(step(index % size, domainMin.$1, domainMax.$1), r),
            mix(step(index ~/ size % size, domainMin.$2, domainMax.$2), g),
            mix(step(index ~/ (size * size), domainMin.$3, domainMax.$3), b),
          ),
      ],
    );
  }

  /// The text of a `.cube` file that holds this LUT.
  String toCube() {
    String number(double value) => value.toStringAsFixed(6);
    String triple(Rgb rgb) =>
        '${number(rgb.$1)} ${number(rgb.$2)} ${number(rgb.$3)}';
    final buffer = StringBuffer()..writeln('LUT_3D_SIZE $size');
    if (domainMin != _black || domainMax != _white) {
      buffer
        ..writeln('DOMAIN_MIN ${triple(domainMin)}')
        ..writeln('DOMAIN_MAX ${triple(domainMax)}');
    }
    for (final value in values) {
      buffer.writeln(triple(value));
    }
    return buffer.toString();
  }
}
