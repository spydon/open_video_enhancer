/// Formats [duration] as `m:ss`, or as `h:mm:ss` from one hour on.
String formatDuration(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60);
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  return hours > 0
      ? '$hours:${minutes.toString().padLeft(2, '0')}:$seconds'
      : '$minutes:$seconds';
}

/// Formats a frame rate without trailing zeros, for example `25` or `29.97`.
String formatFrameRate(double frameRate) {
  final text = frameRate.toStringAsFixed(2);
  return text.replaceFirst(RegExp(r'\.?0+$'), '');
}
