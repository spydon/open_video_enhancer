import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_command_builder.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
import 'package:open_video_enhancer/src/engine/hardware_encoder.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';

/// Makes command builders that use everything the tools on this computer can
/// do.
extension CommandBuilderFor on FfmpegTools {
  Future<FfmpegCommandBuilder> commandBuilder(
    VideoAnalysis analysis,
    EnhanceSettings settings, {
    TimeRange range = const TimeRange(),
    String? temporaryDirectory,
  }) async => FfmpegCommandBuilder(
    analysis: analysis,
    settings: settings,
    range: range,
    stabilizer: Stabilizer.available(filters),
    convertsHdr: hasFilters(FfmpegCommandBuilder.hdrFilters),
    vspipe: await motionCompensation ? vspipe : null,
    upscaler: settings.learnedUpscale > 0 && await learnedUpscaling
        ? upscaler
        : null,
    speechModel: speechModel,
    hardwareEncoders: HardwareEncoder.encodes(settings.codec)
        ? await hardwareEncoders
        : const {},
    temporaryDirectory: temporaryDirectory,
  );
}
