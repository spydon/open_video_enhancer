/// How far an ffmpeg run has come.
class EnhanceProgress {
  const EnhanceProgress({
    required this.position,
    required this.total,
    this.framesPerSecond = 0,
    this.speed = 0,
    this.label,
  });

  /// How much of the movie has been written.
  final Duration position;

  /// The length of the movie that is being written.
  final Duration total;

  final double framesPerSecond;

  /// The processing speed relative to playback speed.
  final double speed;

  /// What is being done right now, such as the step of a plan.
  final String? label;

  double get fraction => total <= Duration.zero
      ? 0
      : (position.inMicroseconds / total.inMicroseconds).clamp(0, 1).toDouble();

  Duration? get remaining {
    if (speed <= 0 || position >= total) {
      return null;
    }
    return (total - position) * (1 / speed);
  }
}

/// Collects the `key=value` lines that `ffmpeg -progress` prints and turns
/// every completed block into an [EnhanceProgress].
class FfmpegProgressParser {
  FfmpegProgressParser(this.total);

  final Duration total;

  Duration _position = Duration.zero;
  double _framesPerSecond = 0;
  double _speed = 0;

  /// Feeds one line and returns a progress update when the line completes a
  /// block.
  EnhanceProgress? addLine(String line) {
    final separator = line.indexOf('=');
    if (separator < 0) {
      return null;
    }
    final key = line.substring(0, separator).trim();
    final value = line.substring(separator + 1).trim();
    switch (key) {
      case 'out_time_us':
        final microseconds = int.tryParse(value);
        if (microseconds != null && microseconds > 0) {
          _position = Duration(microseconds: microseconds);
        }
      case 'fps':
        _framesPerSecond = double.tryParse(value) ?? _framesPerSecond;
      case 'speed':
        _speed = double.tryParse(value.replaceAll('x', '')) ?? _speed;
      case 'progress':
        return EnhanceProgress(
          position: value == 'end' ? total : _position,
          total: total,
          framesPerSecond: _framesPerSecond,
          speed: _speed,
        );
    }
    return null;
  }
}
