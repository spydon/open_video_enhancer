import 'dart:math' as math;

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

/// Keeps the progress of a step moving while the program prepares.
///
/// Before the first frame ffmpeg may load the measured camera motion of a
/// long movie, which takes many seconds in which it reports nothing. Until
/// the first real progress arrives an estimate advances ever slower through
/// the first [share] of the step. The real progress then covers what is left
/// of the step, so it neither jumps nor goes back.
class StepProgress {
  StepProgress(this.total);

  /// The part of the step that the estimate never exceeds.
  static const share = 0.02;

  /// How long the estimate takes to cover half of [share].
  static const halfTime = Duration(seconds: 30);

  final Duration total;

  var _estimated = 0.0;
  var _reported = 0.0;

  /// Whether real progress has arrived.
  bool get hasStarted => _reported > 0;

  /// The progress after the step has prepared for [elapsed].
  EnhanceProgress estimate(Duration elapsed) {
    if (!hasStarted) {
      final time = elapsed.inMicroseconds;
      _estimated = math.max(
        _estimated,
        share * time / (time + halfTime.inMicroseconds),
      );
    }
    return _at(const EnhanceProgress(position: .zero, total: .zero));
  }

  /// The progress after the program reported [progress].
  EnhanceProgress report(EnhanceProgress progress) {
    _reported = math.max(_reported, progress.fraction);
    return _at(progress);
  }

  EnhanceProgress _at(EnhanceProgress progress) => EnhanceProgress(
    position: total * (_estimated + (1 - _estimated) * _reported),
    total: total,
    framesPerSecond: progress.framesPerSecond,
    speed: progress.speed * (1 - _estimated),
    label: progress.label,
  );
}
