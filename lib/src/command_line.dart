import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:open_video_enhancer/src/app_preferences.dart';
import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_command_builder.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_plan.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_progress.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_runner.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
import 'package:open_video_enhancer/src/engine/hardware_encoder.dart';
import 'package:open_video_enhancer/src/engine/learned_upscale.dart';
import 'package:open_video_enhancer/src/engine/looks.dart';
import 'package:open_video_enhancer/src/engine/output_file.dart';
import 'package:open_video_enhancer/src/engine/preset_suggestion.dart';
import 'package:open_video_enhancer/src/engine/video_analyzer.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';
import 'package:open_video_enhancer/src/engine/wake_lock.dart';
import 'package:open_video_enhancer/src/mcp_server.dart';
import 'package:open_video_enhancer/src/settings_choice.dart';
import 'package:open_video_enhancer/src/window_mailbox.dart';
import 'package:path/path.dart' as p;

/// Enhances a movie from the command line with the same pipeline as the
/// app, without opening a window. Returns the exit code.
///
/// The settings come from a JSON file (`--settings`), from a built-in or a
/// saved template (`--template`) or, when neither is given, from the
/// template that fits the movie best, as when a movie is opened in the app.
Future<int> runCommandLine(
  List<String> arguments, {
  AppPreferences? preferences,
  WindowClient? window,
  Future<String> Function()? version,
}) async {
  final parser = commandLineParser();
  final ArgResults options;
  try {
    options = parser.parse(arguments);
  } on FormatException catch (error) {
    stderr
      ..writeln(error.message)
      ..writeln(usage(parser));
    return 64;
  }
  if (options.flag('help')) {
    stdout.writeln(usage(parser));
    return 0;
  }
  if (_talksToWindow(options)) {
    stdout.encoding = utf8;
    final client = window ?? WindowClient.standard();
    if (options.flag('mcp')) {
      await McpServer(
        window: client,
        presets: () => (preferences ?? AppPreferences.standard()).presets,
        version: await version?.call() ?? 'development',
      ).serve(stdin, stdout);
      return 0;
    }
    return _askWindow(options, client);
  }
  if (options.wasParsed('directory') || options.wasParsed('suffix')) {
    stderr.writeln('--directory and --suffix only go with --queue.');
    return 64;
  }
  if (options.rest.length != 1) {
    stderr.writeln(usage(parser));
    return 64;
  }
  final settingsFile = options.option('settings');
  final templateName = options.option('template');
  if (settingsFile != null && templateName != null) {
    stderr.writeln('Give either --settings or --template, not both.');
    return 64;
  }

  final input = options.rest.single;
  if (!File(input).existsSync()) {
    stderr.writeln('$input does not exist.');
    return 66;
  }
  final prefs = preferences ?? AppPreferences.standard();
  final tools = FfmpegTools.locate(preferredDirectory: prefs.ffmpegDirectory);
  if (tools == null) {
    stderr.writeln(
      'ffmpeg was not found. Install it, or choose where it is in the app.',
    );
    return 69;
  }

  final strength = Strength.values.byName(options.option('strength')!);
  final motionCompensation = await tools.motionCompensation;
  final EnhanceSettings? chosen;
  try {
    chosen = switch ((settingsFile, templateName)) {
      (final String path, _) => settingsFromFile(path),
      (_, final String name) => findTemplate(
        name,
        strength: strength,
        motionCompensation: motionCompensation,
        saved: prefs.presets,
      ),
      _ => null,
    };
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    return 65;
  } on FileSystemException catch (error) {
    stderr.writeln('Could not read $settingsFile: ${error.message}');
    return 66;
  }
  if (templateName != null && chosen == null) {
    stderr.writeln(
      'There is no template called "$templateName". '
      '${templateNames(prefs.presets)}',
    );
    return 64;
  }

  final int? lookStrength;
  try {
    lookStrength = _strengthPercent(options.option('filter-strength'));
  } on FormatException {
    stderr.writeln('--filter-strength takes a number from 0 to 100.');
    return 64;
  }
  final lut = options.option('lut');
  final lookName = options.option('filter');
  if (lut != null && lookName != null && lookName != Look.custom.name) {
    stderr.writeln('--lut uses the ${Look.custom.name} filter.');
    return 64;
  }
  if (lut != null && !File(lut).existsSync()) {
    stderr.writeln('$lut does not exist.');
    return 66;
  }

  final TimeRange range;
  try {
    range = TimeRange(
      start: _duration(options.option('start')),
      end: _duration(options.option('end')),
    );
  } on FormatException {
    stderr.writeln('--start and --end take a number of seconds.');
    return 64;
  }
  if (range.startOr(Duration.zero).isNegative ||
      (range.end != null && range.end! <= range.startOr(Duration.zero))) {
    stderr.writeln(
      '--end has to come after --start, which can not be below 0.',
    );
    return 64;
  }
  final analyzer = VideoAnalyzer(tools);
  final VideoAnalysis analysis;
  stdout.writeln('Analyzing ${p.basename(input)}...');
  try {
    final info = await analyzer.probe(input);
    if (range.start case final start?
        when info.duration > Duration.zero && start >= info.duration) {
      stderr.writeln(
        '--start is past the end of the movie, which is '
        '${info.duration.inSeconds} seconds long.',
      );
      return 64;
    }
    final analyzed = analyzer.analyzePictures(info, range: range);
    final (pictures, sound) = await (
      analyzed,
      analyzer.measureSound(
        info,
        skipped: analyzed.then(
          (pictures) => pictures.blueScreens,
          onError: (Object _) => const <Stretch>[],
        ),
      ),
    ).wait;
    analysis = pictures.withSound(sound);
  } on Object catch (error) {
    stderr.writeln('Could not open $input.\n$error');
    return 65;
  }

  var settings = chosen;
  if (settings == null) {
    final suggestion = PresetSuggestion.forMovie(analysis);
    stdout.writeln(
      'Template: ${suggestion.medium.label} (${suggestion.medium.name}), '
      '${strength.label.toLowerCase()}. ${suggestion.reason}',
    );
    settings = EnhanceSettings.preset(
      suggestion.medium,
      strength,
      motionCompensation: motionCompensation,
    );
  }
  try {
    settings = withChanges(settings, changesFrom(options.multiOption('set')));
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    return 64;
  }
  settings = settings.copyWith(
    look: lut != null
        ? Look.custom
        : lookName == null
        ? null
        : Look.values.byName(lookName),
    lookStrength: lookStrength,
    customLut: lut == null ? null : p.absolute(lut),
  );
  if (settings.look == Look.custom) {
    if (settings.customLut.isEmpty) {
      stderr.writeln('The ${Look.custom.name} filter needs a --lut file.');
      return 64;
    }
    try {
      CubeLut.read(settings.customLut);
    } on FormatException catch (error) {
      stderr.writeln('Could not read ${settings.customLut}: ${error.message}');
      return 65;
    } on FileSystemException catch (error) {
      stderr.writeln('Could not read ${settings.customLut}: ${error.message}');
      return 66;
    }
  }

  final learnedUpscaling =
      settings.learnedUpscale > 0 && await tools.learnedUpscaling;
  final builder = FfmpegCommandBuilder(
    analysis: analysis,
    settings: settings,
    range: range,
    stabilizer: Stabilizer.available(tools.filters),
    convertsHdr: tools.hasFilters(FfmpegCommandBuilder.hdrFilters),
    vspipe: motionCompensation ? tools.vspipe : null,
    upscaler: learnedUpscaling ? tools.upscaler : null,
    speechModel: tools.speechModel,
    hardwareEncoders: HardwareEncoder.encodes(settings.codec)
        ? await tools.hardwareEncoders
        : const {},
  );
  _describe(
    analysis,
    settings,
    builder,
    motionCompensation: motionCompensation,
  );

  final compare = options.flag('compare');
  final output =
      options.option('output') ??
      defaultOutputPath(input, codec: compare ? null : settings.codec);
  if (isSameFile(output, input)) {
    stderr.writeln('The output can not be the input movie itself.');
    return 64;
  }
  final printsCommand = options.flag('print-command');
  final partial = PartialFile.nextTo(output);
  final writtenPath = printsCommand ? output : partial.path;
  final plan = compare
      ? builder.previewClipPlan(
          position: range.startOr(Duration.zero),
          length: builder.sourceDuration,
          outputPath: writtenPath,
          disposable: false,
        )
      : builder.exportPlan(writtenPath);

  if (printsCommand) {
    _printCommands(plan, tools);
    return 0;
  }

  final stopwatch = Stopwatch()..start();
  final wakeLock = WakeLock.ofThisComputer();
  unawaited(wakeLock.hold());
  final run = await FfmpegRunner(tools).run(plan);
  final interrupts = [
    ProcessSignal.sigint,
    // Windows has no such signal.
    if (!Platform.isWindows) ProcessSignal.sigterm,
  ].map((signal) => signal.watch().listen((_) => run.cancel())).toList();
  // Progress is only for a person watching a terminal. Written to a file
  // or read by another program, the output has no progress lines.
  final progress = ProgressPrinter(stdout);
  final printer = stdioType(stdout) == StdioType.terminal
      ? run.progress.listen(progress.update)
      : null;
  try {
    await run.done;
    partial.complete();
    progress.finish();
    stdout.writeln('Wrote $output in ${stopwatch.elapsed.inSeconds} seconds');
    return 0;
  } on FfmpegCancelledException {
    progress.finish();
    stderr.writeln('Cancelled.');
    partial.delete();
    return 130;
  } on UnplacedMovieException catch (error) {
    progress.finish();
    stderr.writeln(error);
    return 1;
  } on Exception catch (error) {
    progress.finish();
    stderr.writeln(error);
    partial.delete();
    return 1;
  } finally {
    await printer?.cancel();
    await [for (final interrupt in interrupts) interrupt.cancel()].wait;
    await wakeLock.release();
  }
}

const _windowFlags = ['queue', 'status', 'pause', 'resume', 'mcp'];

/// Whether [options] are about the queue of the window.
bool _talksToWindow(ArgResults options) =>
    _windowFlags.any(options.flag) || options.option('remove') != null;

/// Passes what [options] ask for on to the window and prints the queue it
/// answers with as JSON.
Future<int> _askWindow(ArgResults options, WindowClient window) async {
  final asked = [
    for (final flag in _windowFlags)
      if (options.flag(flag)) flag,
    if (options.option('remove') != null) 'remove',
  ];
  if (asked.length > 1) {
    stderr.writeln('Give only one of ${asked.map((a) => '--$a').join(', ')}.');
    return 64;
  }
  final command = asked.single;
  final adds = command == 'queue';
  if (adds == options.rest.isEmpty) {
    stderr.writeln(
      adds
          ? '--queue needs one or more movies.'
          : '--$command does not take a movie.',
    );
    return 64;
  }
  final Map<String, Object?> request;
  try {
    request = adds
        ? _queueRequest(options)
        : {
            'command': command,
            if (command == 'remove') 'id': int.parse(options.option('remove')!),
          };
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    return 64;
  } on FileSystemException catch (error) {
    stderr.writeln('Could not read ${error.path}: ${error.message}');
    return 66;
  }
  try {
    stdout.writeln(
      const JsonEncoder.withIndent('  ').convert(await window.send(request)),
    );
    return 0;
  } on WindowException catch (error) {
    stderr.writeln(error.message);
    return 1;
  }
}

Map<String, Object?> _queueRequest(ArgResults options) {
  for (final flag in ['compare', 'print-command']) {
    if (options.flag(flag)) {
      throw FormatException('--$flag does not go with --queue.');
    }
  }
  final settingsFile = options.option('settings');
  final lut = options.option('lut');
  final filter = options.option('filter');
  final filterStrength = options.option('filter-strength');
  double? seconds(String name) => switch (options.option(name)) {
    final text? => double.parse(text),
    null => null,
  };
  return {
    'command': 'queue',
    'movies': options.rest,
    'output': ?options.option('output'),
    'directory': ?options.option('directory'),
    'suffix': ?options.option('suffix'),
    'start': ?seconds('start'),
    'end': ?seconds('end'),
    ...SettingsChoice(
      settings: settingsFile == null ? null : settingsFromFile(settingsFile),
      template: options.option('template'),
      strength: Strength.values.byName(options.option('strength')!),
      changes: {
        ...changesFrom(options.multiOption('set')),
        if (lut != null) ...{'look': Look.custom.name, 'customLut': lut},
        'look': ?filter,
        if (filterStrength != null) 'lookStrength': int.parse(filterStrength),
      },
    ).toJson(),
  };
}

/// Writes the progress of an export to [sink], a terminal, on one line that
/// is rewritten in place.
class ProgressPrinter {
  ProgressPrinter(this.sink);

  final StringSink sink;

  var _width = 0;

  void update(EnhanceProgress progress) {
    final label = progress.label ?? 'Enhancing';
    final percent = (progress.fraction * 100).toStringAsFixed(1);
    final speed = progress.framesPerSecond > 0
        ? ', ${progress.framesPerSecond.toStringAsFixed(1)} frames per second'
        : '';
    final line = '$label: $percent %$speed';
    // Spaces cover what is left of a longer line before.
    sink.write('\r${line.padRight(_width)}');
    _width = line.length;
  }

  /// Ends the line that is rewritten.
  void finish() {
    if (_width > 0) {
      sink.writeln();
      _width = 0;
    }
  }
}

/// The options [runCommandLine] understands.
ArgParser commandLineParser() => ArgParser()
  ..addOption(
    'settings',
    abbr: 's',
    help:
        'A JSON file with the settings, as saved in a preset. Settings that '
        'are left out keep their default.',
    valueHelp: 'file',
  )
  ..addOption(
    'template',
    abbr: 't',
    help:
        'A built-in template (${Medium.values.map((m) => m.name).join(', ')}) '
        'or the name of a preset saved in the app. Without --settings or '
        '--template, the template that fits the movie best is chosen.',
    valueHelp: 'name',
  )
  ..addOption(
    'strength',
    allowed: Strength.values.map((s) => s.name),
    defaultsTo: Strength.balanced.name,
    help: 'How strongly a built-in template is applied.',
  )
  ..addOption(
    'output',
    abbr: 'o',
    help:
        'The file to write. Defaults to the name of the movie with _enhanced '
        'before its extension.',
    valueHelp: 'file',
  )
  ..addMultiOption(
    'set',
    help: 'Overrides one setting, for example --set denoise=50.',
    valueHelp: 'name=value',
  )
  ..addOption(
    'filter',
    allowed: Look.values.map((look) => look.name),
    help:
        'A filter that gives the movie a look, applied after the '
        'enhancement. ${Look.custom.name} applies the file of --lut.',
    valueHelp: 'name',
  )
  ..addOption(
    'filter-strength',
    help: 'How strongly the filter is applied, from 0 to 100.',
    valueHelp: 'percent',
  )
  ..addOption(
    'lut',
    help: 'A .cube file with a 3D LUT to apply as the filter.',
    valueHelp: 'file',
  )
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
  ..addSeparator('The queue of the window, which people and programs share:')
  ..addFlag(
    'queue',
    negatable: false,
    help:
        'Adds one or more movies to the queue of the window, which is opened '
        'when it is not, and returns at once. Takes the options above and '
        'never replaces a file.',
  )
  ..addOption(
    'directory',
    help: 'The folder --queue writes to. Defaults to that of each movie.',
    valueHelp: 'folder',
  )
  ..addOption(
    'suffix',
    help:
        'What --queue adds to the names of the movies. Defaults to '
        '$defaultSuffix.',
    valueHelp: 'text',
  )
  ..addFlag(
    'status',
    negatable: false,
    help: 'Prints the queue and its progress as JSON.',
  )
  ..addFlag('pause', negatable: false, help: 'Pauses the running export.')
  ..addFlag('resume', negatable: false, help: 'Resumes the paused export.')
  ..addOption(
    'remove',
    help: 'Removes an export from the queue, which stops it if it runs.',
    valueHelp: 'id',
  )
  ..addFlag(
    'mcp',
    negatable: false,
    help:
        'Lets an AI assistant use the queue, as a Model Context Protocol '
        'server on standard input and output.',
  )
  ..addSeparator('')
  ..addFlag('help', abbr: 'h', negatable: false, help: 'Shows this help.');

/// How to call the command line, followed by its options.
String usage(ArgParser parser) =>
    'Usage: open-video-enhancer [options] <movie>\n'
    '       open-video-enhancer --queue [options] <movies>\n\n${parser.usage}';

/// Where the enhanced version of [input] is written when no output is
/// given: next to it, with `_enhanced` before its extension.
///
/// The extension of [input] is kept when its container can hold [codec],
/// otherwise the extension of [codec] is used. A null [codec] stands for
/// the side by side comparison, which is always H.264 in MP4.
String defaultOutputPath(String input, {required VideoCodec? codec}) {
  final original = p.extension(input).toLowerCase();
  final extension = switch (codec) {
    null => '.mp4',
    _ when _containersFor(codec).contains(original) => p.extension(input),
    _ => '.${codec.fileExtension}',
  };
  return '${p.withoutExtension(input)}$defaultSuffix$extension';
}

/// The file extensions of the containers that can hold [codec] and the AAC
/// or PCM sound that goes with it.
Set<String> _containersFor(VideoCodec codec) => switch (codec) {
  .proRes => const {'.mov', '.mkv'},
  .h264 ||
  .hevc ||
  .h264Hardware ||
  .hevcHardware => const {'.mp4', '.m4v', '.mov', '.mkv'},
};

/// Reads settings from the JSON file at [path], which holds either the
/// settings themselves or a saved preset with its name and settings.
EnhanceSettings settingsFromFile(String path) =>
    settingsFromJson(File(path).readAsStringSync(), source: path);

/// Parses settings from [json], see [settingsFromFile].
EnhanceSettings settingsFromJson(String json, {String source = 'The JSON'}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException catch (error) {
    throw FormatException('$source is not valid JSON: ${error.message}');
  }
  final settings = switch (decoded) {
    {'settings': final Map<String, Object?> settings} => settings,
    final Map<String, Object?> settings => settings,
    _ => throw FormatException('$source does not hold an object of settings.'),
  };
  for (final MapEntry(key: name, value: standard)
      in const EnhanceSettings().toJson().entries) {
    final fits = switch ((standard, settings[name])) {
      (_, null) || (num(), num()) || (bool(), bool()) => true,
      (String(), String()) => true,
      _ => false,
    };
    if (!fits) {
      throw FormatException(
        '$source has a setting of the wrong type: $name can not be '
        '"${settings[name]}".',
      );
    }
  }
  return EnhanceSettings.fromJson(settings);
}

void _describe(
  VideoAnalysis analysis,
  EnhanceSettings settings,
  FfmpegCommandBuilder builder, {
  required bool motionCompensation,
}) {
  final info = analysis.info;
  final geometry = builder.geometry;
  stdout
    ..writeln(
      'Source: ${info.width}x${info.height}, '
      '${info.frameRate.toStringAsFixed(2)} frames per second, '
      '${info.duration.inSeconds} seconds',
    )
    ..writeln(
      'Detected picture area: '
      '${analysis.areas.isEmpty ? analysis.crop ?? 'full frame' : analysis.areas.join(', ')}',
    )
    ..writeln('Detected interlacing: ${analysis.interlaced}')
    ..writeln(
      'Detected repeated frames: '
      '${analysis.duplicateCycle == null ? 'none' : 'one in ${analysis.duplicateCycle}'}',
    )
    ..writeln(
      'Detected blue screens: ${_describeBlueScreens(analysis, builder)}',
    )
    ..writeln(
      'Output: ${geometry.width}x${geometry.height}, '
      '${(builder.recordedFrameRate ?? geometry.frameRate).toStringAsFixed(2)} '
      'frames per second',
    )
    ..writeln('Stabilizer: ${builder.stabilizer.name}')
    ..writeln(
      'Noise removal: ${builder.denoiseMethod.label}'
      '${motionCompensation ? '' : ' (motion compensation is not available)'}',
    )
    ..writeln('Learned upscaling: ${_describeUpscaling(settings, builder)}')
    ..writeln('Format: ${_describeFormat(settings, builder)}')
    ..writeln('Filter: ${_describeLook(settings, builder)}')
    ..writeln('Sound: ${_describeSound(analysis)}');
}

String _describeFormat(EnhanceSettings settings, FfmpegCommandBuilder builder) {
  final codec = builder.encodedCodec;
  if (codec != settings.codec) {
    return '${codec.label} (no hardware encoder works on this computer)';
  }
  return switch (builder.hardwareEncoders[codec]) {
    final family? => '${codec.label}, ${family.encoderFor(codec)}',
    null => codec.label,
  };
}

void _printCommands(FfmpegPlan plan, FfmpegTools tools) {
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

String _describeBlueScreens(
  VideoAnalysis analysis,
  FfmpegCommandBuilder builder,
) {
  final count = analysis.blueScreens.length;
  if (count == 0) {
    return 'none';
  }
  final seconds = (builder.cuts.length.inMicroseconds / 1e6).toStringAsFixed(1);
  return builder.cuts.isEmpty
      ? '$count, which are kept'
      : '$count, $seconds seconds are cut out';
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

String _describeLook(EnhanceSettings settings, FfmpegCommandBuilder builder) {
  if (!builder.appliesLook) {
    return 'none';
  }
  final name = settings.look == Look.custom
      ? p.basename(settings.customLut)
      : settings.look.label;
  return '$name at ${settings.lookStrength} percent';
}

/// The percentage in [text], null when there is none.
///
/// Throws a [FormatException] when it is not a whole number from 0 to 100.
int? _strengthPercent(String? text) {
  if (text == null) {
    return null;
  }
  final percent = int.parse(text);
  if (percent < 0 || percent > 100) {
    throw FormatException('$percent is not from 0 to 100.');
  }
  return percent;
}

String _secondsOf(Duration duration) =>
    (duration.inMilliseconds / 1000).toStringAsFixed(2);

Duration? _duration(String? seconds) => seconds == null
    ? null
    : Duration(microseconds: (double.parse(seconds) * 1e6).round());

String _quote(String argument) => RegExp(r'^[\w./:=+-]+$').hasMatch(argument)
    ? argument
    : "'${argument.replaceAll("'", r"'\''")}'";
