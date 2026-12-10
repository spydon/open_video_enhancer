import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';

/// The built-in preset that most likely fits a movie, and why.
class PresetSuggestion {
  const PresetSuggestion(this.medium, this.reason);

  /// Looks at the file and at the measured picture of [analysis].
  ///
  /// Signs that only one medium leaves, such as DV video or the torn bottom
  /// rows of a tape, come before signs that several media share. Color
  /// noise only counts in standard definition, because film grain has as
  /// much of it as a tape.
  factory PresetSuggestion.forMovie(VideoAnalysis analysis) {
    final info = analysis.info;
    final tape = analysis.tape;
    final height = analysis.pictureHeight;
    final frameRate = info.frameRate.round();
    final cameraCodec = _cameraCodecs[info.videoCodec];
    if (info.videoCodec == 'dvvideo') {
      return const PresetSuggestion(.dv, 'The file holds DV video.');
    }
    if (info.frameRate < 24.5 && !info.hasAudio) {
      return PresetSuggestion(
        .film,
        'Silent at $frameRate frames per second, like a film scan.',
      );
    }
    if (info.frameRate > 15.5 && info.frameRate < 23.5) {
      return PresetSuggestion(
        .film,
        'Runs at $frameRate frames per second, like sound film.',
      );
    }
    if (tape != null && tape.hasHeadSwitching) {
      return const PresetSuggestion(
        .vhs,
        'The bottom rows tear like the head switching of a video tape.',
      );
    }
    if (height <= 480 && info.frameRate <= 15.5) {
      return PresetSuggestion(
        .digitalCamera,
        'A small picture at $frameRate frames per second, like an early '
        'digital camera.',
      );
    }
    if (height <= 480 && cameraCodec != null) {
      return PresetSuggestion(
        .digitalCamera,
        'A small picture stored as $cameraCodec, like an early digital '
        'camera.',
      );
    }
    if (height <= 576 && tape != null && tape.hasTapeColorNoise) {
      return const PresetSuggestion(
        .vhs,
        'The colors are as noisy as those of an analog video tape.',
      );
    }
    if (info.videoCodec == 'mpeg2video') {
      return const PresetSuggestion(
        .dvd,
        'The file holds MPEG-2 video, like a DVD.',
      );
    }
    if (height >= 720) {
      return PresetSuggestion(
        .recent,
        'A sharp picture of $height lines without signs of tape.',
      );
    }
    if (tape == null) {
      return const PresetSuggestion(
        .vhs,
        'A standard definition picture, which most often comes from VHS.',
      );
    }
    return const PresetSuggestion(
      .dv,
      'A standard definition picture without signs of tape, like DV.',
    );
  }

  /// The codecs that early digital cameras and phones stored their movies
  /// in, by the name ffprobe gives them.
  static const _cameraCodecs = {
    'mjpeg': 'Motion JPEG',
    'mpeg4': 'MPEG-4',
    'msmpeg4v2': 'MPEG-4',
    'msmpeg4v3': 'MPEG-4',
    'h263': 'H.263',
  };

  final Medium medium;

  /// One sentence that tells the user what gave the medium away.
  final String reason;
}
