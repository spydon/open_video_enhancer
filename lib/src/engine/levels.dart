import 'dart:math' as math;
import 'dart:typed_data';

/// The darkest and the brightest that a whole movie gets, as fractions of
/// the range between black and white.
class Levels {
  const Levels({required this.black, required this.white});

  static const _sampleWidth = 64;
  static const _sampleHeight = 48;
  static const _frameBytes = _sampleWidth * _sampleHeight;

  /// Makes a small gray picture. The edges are left out, because old film is
  /// often dark there.
  static const sampleFilters =
      'crop=iw*0.8:ih*0.8,'
      'scale=$_sampleWidth:$_sampleHeight:flags=area,format=gray';

  /// The share of a frame that may be darker than its black and brighter than
  /// its white.
  static const _tail = 0.005;

  /// Frames with less between black and white are fades or empty.
  static const _shortestRange = 0.1;

  /// The fewest frames that tell how a movie looks.
  static const _fewestFrames = 4;

  /// Blacks up to the first are real, and from the second on they are faded.
  /// Measured as 0 to 0.012 on tapes and 0.06 on faded film.
  static const _realBlack = 0.015;
  static const _fadedBlack = 0.045;

  /// The largest factor the brightness is stretched by.
  static const _largestStretch = 1.5;

  /// Measures [frames] made by [sampleFilters], null when too few of them
  /// show anything.
  static Levels? measure(Iterable<Uint8List> frames) {
    final blacks = <double>[];
    final whites = <double>[];
    for (final frame in frames.where((f) => f.length >= _frameBytes)) {
      final sorted = Uint8List.sublistView(frame, 0, _frameBytes).toList()
        ..sort();
      final tail = (_frameBytes * _tail).round();
      final black = sorted[tail] / 255;
      final white = sorted[_frameBytes - 1 - tail] / 255;
      if (white - black >= _shortestRange) {
        blacks.add(black);
        whites.add(white);
      }
    }
    if (blacks.length < _fewestFrames) {
      return null;
    }
    // Hardly any scene has both, so a tenth of the movie has to do.
    blacks.sort();
    whites.sort();
    final tenth = blacks.length ~/ 10;
    return Levels(
      black: blacks[tenth],
      white: whites[whites.length - 1 - tenth],
    );
  }

  final double black;
  final double white;

  /// The `lutyuv` filter that stretches the brightness of limited range video
  /// back to black and white by [amount] from 0 to 1 and leaves the colors as
  /// they are. Null when the blacks are real, because a movie without bright
  /// parts is then dark and not faded.
  String? filter(double amount) {
    final faded = ((black - _realBlack) / (_fadedBlack - _realBlack)).clamp(
      0.0,
      1.0,
    );
    final stretch = 1 / math.max(white - black, _shortestRange);
    final share =
        amount * faded * math.min(1, (_largestStretch - 1) / (stretch - 1));
    if (share <= 0) {
      return null;
    }
    final gain = 1 + share * (stretch - 1);
    final offset = 16 * (1 - gain) - 219 * share * stretch * black;
    // The eq filter would round the offset to a percent of the range.
    return 'lutyuv=y=val*${gain.toStringAsFixed(4)}'
        '${offset.isNegative ? '' : '+'}${offset.toStringAsFixed(4)}';
  }
}
