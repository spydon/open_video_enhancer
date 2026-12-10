import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:open_video_enhancer/src/engine/ffmpeg_plan.dart';
import 'package:path/path.dart' as p;

/// Learned upscaling with the bundled Real-ESRGAN.
///
/// A neural network that was trained on degraded photographs redraws the
/// fine detail of a picture at four times its size. The general model adds
/// definition to eyes, hair and edges and stays steady from frame to frame,
/// but it paints small faces slightly, which is why its result is mixed with
/// the ordinary enlargement. On film it sharpens grain into worms, so it is
/// meant for tapes.
///
/// The program runs on the graphics processor through Vulkan, which a
/// virtual machine may not offer, so [probe] tries it once before it is
/// offered.
class RealEsrgan {
  const RealEsrgan({required this.executable, required this.models});

  /// The name of the program next to ffmpeg.
  static const executableName = 'realesrgan-ncnn-vulkan';

  /// The model that is used. It only works at [scale]; at a scale of 2 it
  /// makes scrambled tiles.
  static const model = 'RealESRGAN_General_x4_v3';

  static const scale = 4;

  /// How long [probe] may take, which includes the first start of the
  /// graphics driver.
  static const probeTimeout = Duration(seconds: 30);

  /// The pixels of the source picture that are upscaled per second, measured
  /// on an Apple M5 including the ffmpeg runs around the network, for an
  /// estimate before anything was upscaled.
  static const pixelsPerSecond = 950000;

  /// The space the files of one chunk of frames may take.
  static const chunkBudget = 1000 * 1000 * 1000;

  final String executable;

  /// The directory of the model files. The program looks in the current
  /// directory unless it is told where they are.
  final String models;

  /// The bundled program and its models relative to the directory of ffmpeg:
  /// `Contents/Helpers` and `Contents/Resources/realesrgan/models` in the
  /// macOS application bundle, `helpers` and `resources` in the Linux and
  /// Windows bundles, `vendor/Helpers` and `vendor/Resources` otherwise.
  /// Null when either is missing.
  static RealEsrgan? nextTo(String toolsDirectory, {String? operatingSystem}) {
    final system = operatingSystem ?? Platform.operatingSystem;
    final path = system == 'windows' ? p.windows : p.posix;
    final resources = path.basename(toolsDirectory) == 'helpers'
        ? 'resources'
        : 'Resources';
    final executable = path.join(
      toolsDirectory,
      system == 'windows' ? '$executableName.exe' : executableName,
    );
    final models = path.normalize(
      path.join(toolsDirectory, '..', resources, 'realesrgan', 'models'),
    );
    final found =
        File(executable).existsSync() &&
        File(path.join(models, '$model.param')).existsSync() &&
        File(path.join(models, '$model.bin')).existsSync();
    return found ? RealEsrgan(executable: executable, models: models) : null;
  }

  /// Upscales the picture or every picture in the directory [input] into
  /// [output], which has to exist when it is a directory.
  ExternalCommand command(String input, String output) =>
      ExternalCommand(executable, [
        '-i',
        input,
        '-o',
        output,
        '-m',
        models,
        '-n',
        model,
        '-s',
        '$scale',
        '-f',
        'png',
        '-j',
        '2:4:4',
      ]);

  /// The bytes that one frame of [width] by [height] pixels takes in a
  /// chunk: raw, as a picture for the network and upscaled.
  static int frameBytes(int width, int height) =>
      (width * height * (1.5 + 1.6 + scale * scale * 1.5)).ceil();

  /// How many frames a chunk holds, so that its files stay within
  /// [chunkBudget].
  static int chunkFrames(int width, int height) =>
      (chunkBudget / frameBytes(width, height)).floor().clamp(8, 500);

  /// The space that the chunks take at most: the files of the chunk that is
  /// upscaled and the raw frames of the next.
  static int chunkSpace(int width, int height) =>
      chunkFrames(width, height) * frameBytes(width, height);

  /// The frames per second that a picture of [width] by [height] pixels is
  /// assumed to be upscaled at.
  static double framesPerSecond(int width, int height) =>
      pixelsPerSecond / (width * height);

  /// Upscales a tiny picture and checks that the result is four times as
  /// large. Gives up after [timeout].
  Future<bool> probe({Duration timeout = probeTimeout}) async {
    final directory = await Directory.systemTemp.createTemp('realesrgan');
    try {
      final input = File(p.join(directory.path, 'probe.png'))
        ..writeAsBytesSync(_probePicture);
      final output = p.join(directory.path, 'upscaled.png');
      final probe = command(input.path, output);
      final process = await Process.start(probe.executable!, probe.arguments);
      unawaited(process.stdout.drain<void>());
      unawaited(process.stderr.drain<void>());
      final exitCode = await process.exitCode.timeout(
        timeout,
        onTimeout: () {
          process.kill(ProcessSignal.sigkill);
          return -1;
        },
      );
      return exitCode == 0 && _pictureSize(output) == (64, 64);
    } on ProcessException {
      return false;
    } finally {
      await directory.delete(recursive: true);
    }
  }

  /// The width and height in the header of the PNG file at [path].
  static (int, int)? _pictureSize(String path) {
    final file = File(path);
    if (!file.existsSync()) {
      return null;
    }
    final bytes = file.readAsBytesSync();
    if (bytes.length < 24) {
      return null;
    }
    final header = ByteData.sublistView(bytes, 16, 24);
    return (header.getUint32(0), header.getUint32(4));
  }

  /// A 16 by 16 picture of one brown color.
  static final _probePicture = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAACXBIWXMAAAABAAAAAQBPJcTW'
    'AAAAGUlEQVR42mNsSHBgIAWwMJAIRjWMahg6GgDSLQFefFlQIQAAAABJRU5ErkJggg==',
  );
}
