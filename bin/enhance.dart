import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_command_builder.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_plan.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_runner.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
import 'package:open_video_enhancer/src/engine/learned_upscale.dart';
import 'package:open_video_enhancer/src/engine/video_analyzer.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';
import 'package:path/path.dart' as p;

/// Enhances a movie from the command line with the same pipeline as the app.
Future<void> main(List<String> arguments) async {
  final parser = ArgParser()
    ..addOption(
      'medium',
      abbr: 'm',
      allowed: Medium.values.map((m) => m.name),
      help: 'The medium the movie was recorded on.',
    )
    ..addOption(
      'strength',
      abbr: 's',
      allowed: Strength.values.map((s) => s.name),
      defaultsTo: Strength.balanced.name,
      help: 'How strongly the preset of the medium is applied.',
    )
    ..addMultiOption(
      'set',
      help: 'Overrides one setting, for example --set denoise=50.',
      valueHelp: 'name=value',
    )
    ..addOption('output', abbr: 'o', help: 'The file to write.')
    ..addOption('start', help: 'Where to start, in seconds.')
    ..addOption('end', help: 'Where to stop, in seconds.')
    ..addFlag(
      'compare',
      negatable: false,
      help: 'Writes the original and the enhanced picture side by side.',
    )
    ..addFlag(
      'print-command',
      negatable: false,
      help: 'Prints the ffmpeg command without running it.',
    )
    ..addFlag('help', abbr: 'h', negatable: false);

  final ArgResults options;
  try {
    options = parser.parse(arguments);
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    exitCode = 64;
    return;
  }
  if (options.flag('help') || options.rest.length != 1) {
    stdout
      ..writeln('Usage: dart run bin/enhance.dart [options] <movie>')
      ..writeln(parser.usage);
    return;
  }

  final tools = FfmpegTools.locate();
  if (tools == null) {
    stderr.writeln(
      'ffmpeg was not found. Install it with: brew install ffmpeg-full',
    );
    exitCode = 69;
    return;
  }

  final input = options.rest.single;
  final range = TimeRange(
    start: _duration(options.option('start')),
    end: _duration(options.option('end')),
  );
  final motionCompensation = await tools.motionCompensation;
  final settings = _settings(options, motionCompensation: motionCompensation);
  final learnedUpscaling =
      settings.learnedUpscale > 0 && await tools.learnedUpscaling;
  final analyzer = VideoAnalyzer(tools);
  final info = await analyzer.probe(input);
  final (pictures, sound) = await (
    analyzer.analyzePictures(info, range: range),
    analyzer.measureSound(info),
  ).wait;
  final analysis = pictures.withSound(sound);
  final builder = FfmpegCommandBuilder(
    analysis: analysis,
    settings: settings,
    range: range,
    stabilizer: Stabilizer.available(tools.filters),
    vspipe: motionCompensation ? tools.vspipe : null,
    upscaler: learnedUpscaling ? tools.upscaler : null,
  );
  final geometry = builder.geometry;

  stdout
    ..writeln(
      'Source: ${info.width}x${info.height}, '
      '${info.frameRate.toStringAsFixed(2)} frames per second, '
      '${info.duration.inSeconds} seconds',
    )
    ..writeln('Detected picture area: ${analysis.crop ?? 'full frame'}')
    ..writeln('Detected interlacing: ${analysis.interlaced}')
    ..writeln(
      'Detected repeated frames: '
      '${analysis.duplicateCycle == null ? 'none' : 'one in ${analysis.duplicateCycle}'}',
    )
    ..writeln(
      'Output: ${geometry.width}x${geometry.height}, '
      '${geometry.frameRate.toStringAsFixed(2)} frames per second',
    )
    ..writeln('Stabilizer: ${builder.stabilizer.name}')
    ..writeln(
      'Noise removal: ${builder.denoiseMethod.label}'
      '${motionCompensation ? '' : ' (motion compensation is not available)'}',
    )
    ..writeln('Learned upscaling: ${_describeUpscaling(settings, builder)}')
    ..writeln('Sound: ${_describeSound(analysis)}');

  final compare = options.flag('compare');
  final output =
      options.option('output') ??
      p.join(
        p.dirname(input),
        '${p.basenameWithoutExtension(input)} enhanced'
        '.${compare ? 'mp4' : settings.codec.fileExtension}',
      );
  final plan = compare
      ? builder.previewClipPlan(
          position: range.startOr(Duration.zero),
          length: builder.outputDuration,
          outputPath: output,
          disposable: false,
        )
      : builder.exportPlan(output);

  if (options.flag('print-command')) {
    if (plan.steps.any((step) => step.capture != null)) {
      stdout.writeln(
        '# Later steps use values that earlier steps measure. '
        'They are shown without them.',
      );
    }
    for (final MapEntry(key: path, value: contents)
        in plan.preparedFiles.entries) {
      stdout.writeln("cat > ${_quote(path)} <<'EOF'\n${contents}EOF");
    }
    String line(ExternalCommand command) => [
      command.executable ?? tools.ffmpeg,
      ...command.arguments,
    ].map(_quote).join(' ');
    for (final step in plan.steps) {
      final main = line(
        ExternalCommand(step.executable ?? tools.ffmpeg, step.arguments),
      );
      if (step.chunks case final chunks?) {
        final chunk = FrameChunk(
          index: 0,
          firstFrame: 0,
          frameCount: chunks.chunkFrames,
          directory: p.join(chunks.directory, 'chunk_0'),
        );
        stdout
          ..writeln(
            '# The raw frames of this pipeline are cut into chunks of '
            '${chunks.chunkFrames} frames in ${chunks.directory}:',
          )
          ..writeln(chunks.source.map(line).join(' | '))
          ..writeln(
            '# For every chunk, the output of the last command feeding the '
            'standard input of the step after:',
          );
        for (final command in chunks.commands(chunk)) {
          stdout.writeln(line(command.command));
        }
        stdout.writeln(main);
      } else {
        stdout.writeln(
          [
            if (step.producer case final producer?) line(producer),
            main,
          ].join(' | '),
        );
      }
    }
    return;
  }

  final stopwatch = Stopwatch()..start();
  final run = await FfmpegRunner(tools).run(plan);
  final printer = run.progress.listen((progress) {
    stdout.write(
      '\r${progress.label ?? ''} ${(progress.fraction * 100).toStringAsFixed(1)} % '
      '(${progress.framesPerSecond.toStringAsFixed(1)} frames per second)   ',
    );
  });
  try {
    await run.done;
    stdout.writeln('\nWrote $output in ${stopwatch.elapsed.inSeconds} seconds');
  } on Exception catch (error) {
    stderr.writeln('\n$error');
    exitCode = 1;
  } finally {
    await printer.cancel();
  }
}

String _describeUpscaling(
  EnhanceSettings settings,
  FfmpegCommandBuilder builder,
) {
  if (settings.learnedUpscale == 0) {
    return 'off';
  }
  if (builder.upscaler == null) {
    return 'not available on this computer, the ordinary enlargement is used';
  }
  if (!builder.enlarges) {
    return 'no effect, because the output height does not enlarge the picture';
  }
  final estimate = builder.learnedUpscaleEstimate;
  return '${settings.learnedUpscale} percent of ${RealEsrgan.model}, '
      'about ${estimate.inMinutes} minutes ${estimate.inSeconds % 60} seconds '
      'for ${builder.outputFrames} frames';
}

String _describeSound(VideoAnalysis analysis) {
  final sound = analysis.sound;
  if (!analysis.info.hasAudio) {
    return 'none';
  }
  if (sound == null) {
    return 'could not be measured';
  }
  final quiet = sound.quietStretch;
  return [
    'noise floor ${sound.noiseFloor.toStringAsFixed(1)} dBFS',
    if (quiet == null)
      'no quiet stretch'
    else
      'quietest stretch at ${_secondsOf(quiet.start)} seconds for '
          '${_secondsOf(quiet.length)} seconds',
    switch (sound.humFrequency) {
      final frequency? => '$frequency Hz hum',
      null => 'no hum',
    },
  ].join(', ');
}

String _secondsOf(Duration duration) =>
    (duration.inMilliseconds / 1000).toStringAsFixed(2);

EnhanceSettings _settings(
  ArgResults options, {
  required bool motionCompensation,
}) {
  final medium = options.option('medium');
  final preset = medium == null
      ? const EnhanceSettings()
      : EnhanceSettings.preset(
          Medium.values.byName(medium),
          Strength.values.byName(options.option('strength')!),
          motionCompensation: motionCompensation,
        );
  final overrides = <String, Object?>{
    for (final entry in options.multiOption('set'))
      if (entry.split('=') case [final name, final value]) name: _value(value),
  };
  return EnhanceSettings.fromJson({...preset.toJson(), ...overrides});
}

Object? _value(String text) {
  try {
    return jsonDecode(text);
  } on FormatException {
    return text;
  }
}

Duration? _duration(String? seconds) => seconds == null
    ? null
    : Duration(microseconds: (double.parse(seconds) * 1e6).round());

String _quote(String argument) => RegExp(r'^[\w./:=+-]+$').hasMatch(argument)
    ? argument
    : "'${argument.replaceAll("'", r"'\''")}'";
