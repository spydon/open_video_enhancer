@Tags(['ffmpeg'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_command_builder.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_runner.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
import 'package:open_video_enhancer/src/engine/sound_cleanup.dart';
import 'package:open_video_enhancer/src/engine/video_analyzer.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Runs the real ffmpeg on a synthetic home movie sound: tone bursts that
/// stand in for speech, two seconds on and two off, over white noise, mains
/// hum and the line whistle of a television.
void main() {
  final tools = FfmpegTools.locate();
  if (tools == null) {
    test('needs ffmpeg', () {}, skip: 'ffmpeg is not installed');
    return;
  }

  const length = 24;
  const rate = 48000;
  const period = 4;
  const speech =
      'gte(mod(t\\,$period)\\,2)*(0.2*sin(2*PI*220*t)*(0.6+0.4*sin(2*PI*5*t))'
      '+0.1*sin(2*PI*660*t)+0.05*sin(2*PI*1800*t))';
  const noise = '0.04*(random(0)-0.5)';
  const whistle = '0.002*sin(2*PI*15625*t)';
  String comb(int grid) => [
    for (final (overtone, amplitude) in const [
      (1, 0.003),
      (2, 0.004),
      (3, 0.0045),
      (4, 0.003),
      (5, 0.002),
    ])
      '$amplitude*sin(2*PI*${overtone * grid}*t)',
  ].join('+');

  final analyzer = VideoAnalyzer(tools);
  final runner = FfmpegRunner(tools);
  late Directory directory;

  Future<String> movie(String name, String sound) async {
    final path = p.join(directory.path, '$name.mov');
    final result = await Process.run(tools.ffmpeg, [
      '-hide_banner',
      '-y',
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'testsrc2=size=160x120:rate=25:duration=$length',
      '-f',
      'lavfi',
      '-i',
      'aevalsrc=exprs=$sound:s=$rate:d=$length',
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-c:a',
      'pcm_s16le',
      '-shortest',
      path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return path;
  }

  Future<Float32List> samples(String path) async {
    final result = await Process.run(tools.ffmpeg, [
      '-hide_banner',
      '-v',
      'error',
      '-i',
      path,
      '-map',
      '0:a:0',
      '-ac',
      '1',
      '-ar',
      '$rate',
      '-f',
      'f32le',
      '-',
    ], stdoutEncoding: null);
    final bytes = Uint8List.fromList(result.stdout as List<int>);
    return bytes.buffer.asFloat32List(0, bytes.length ~/ 4);
  }

  double decibels(double power) => 10 * math.log(power) / math.ln10;

  /// The average power of [audio] in the middle second of every pause or of
  /// every burst after the first period.
  double level(Float32List audio, {required bool pauses}) {
    var sum = 0.0;
    var count = 0;
    for (var start = period; start + period <= length; start += period) {
      final from = (start + (pauses ? 0.5 : 2.5)) * rate;
      for (var i = from.round(); i < from + rate; i++) {
        sum += audio[i] * audio[i];
        count++;
      }
    }
    return decibels(sum / count);
  }

  /// The power of the sine at [frequency] in the middle second of every
  /// pause after the first period.
  double tone(Float32List audio, double frequency) {
    var sum = 0.0;
    var count = 0;
    for (var start = period; start + period <= length; start += period) {
      final from = ((start + 0.5) * rate).round();
      final step = 2 * math.pi * frequency / rate;
      var real = 0.0;
      var imaginary = 0.0;
      for (var k = 0; k < rate; k++) {
        final weighted =
            audio[from + k] * (0.5 - 0.5 * math.cos(2 * math.pi * k / rate));
        real += weighted * math.cos(step * k);
        imaginary -= weighted * math.sin(step * k);
      }
      final amplitude =
          4 * math.sqrt(real * real + imaginary * imaginary) / rate;
      sum += amplitude * amplitude;
      count++;
    }
    return decibels(sum / count);
  }

  Future<double> integratedLoudness(String path) async {
    final result = await Process.run(tools.ffmpeg, [
      '-hide_banner',
      '-nostats',
      '-i',
      path,
      '-map',
      '0:a:0',
      '-af',
      'ebur128',
      '-f',
      'null',
      '-',
    ]);
    final summary = '${result.stderr}'.split('Summary:').last;
    return double.parse(
      RegExp(r'I:\s+(-?[\d.]+) LUFS').firstMatch(summary)![1]!,
    );
  }

  Future<String> export(
    String source,
    EnhanceSettings settings,
    String name,
  ) async {
    final info = await analyzer.probe(source);
    final sound = await analyzer.measureSound(info);
    final output = p.join(directory.path, '$name.mp4');
    final plan = FfmpegCommandBuilder(
      analysis: VideoAnalysis(info: info, sound: sound),
      settings: settings,
      speechModel: tools.speechModel,
      temporaryDirectory: directory.path,
    ).exportPlan(output);
    final run = await runner.run(plan);
    await run.done;
    return output;
  }

  EnhanceSettings soundOf(Strength strength, {Loudness? loudness}) {
    final preset = EnhanceSettings.preset(.vhs, strength);
    return EnhanceSettings(
      removeRumble: preset.removeRumble,
      mainsHum: preset.mainsHum,
      hissReduction: preset.hissReduction,
      removeLineWhistle: preset.removeLineWhistle,
      quietPauses: preset.quietPauses,
      loudness: loudness ?? preset.loudness,
    );
  }

  late String tape;

  setUpAll(() async {
    directory = Directory.systemTemp.createTempSync('sound_test');
    tape = await movie('tape', '$speech+$noise+${comb(50)}+$whistle');
  });

  tearDownAll(() => directory.deleteSync(recursive: true));

  test('measures the noise floor, a quiet stretch and 50 Hz hum', () async {
    final sound = (await analyzer.measureSound(await analyzer.probe(tape)))!;
    expect(sound.noiseFloor, inInclusiveRange(-41, -36));
    expect(sound.humFrequency, 50);
    final stretch = sound.quietStretch!;
    expect(stretch.length, greaterThanOrEqualTo(const Duration(seconds: 1)));
    expect(stretch.start.inMilliseconds % (period * 1000), lessThan(2000));
  });

  test('tells 60 Hz hum from 50 Hz hum and from none', () async {
    Future<int?> hum(String name, String sound) async =>
        (await analyzer.measureSound(
          await analyzer.probe(await movie(name, sound)),
        ))!.humFrequency;
    expect(await hum('sixty', '$speech+$noise+${comb(60)}'), 60);
    expect(await hum('clean', '$speech+$noise+0.0045*sin(2*PI*300*t)'), isNull);
  });

  test('samples a noise profile that afftdn accepts', () async {
    final info = await analyzer.probe(tape);
    final cleanup = SoundCleanup(
      settings: soundOf(.balanced),
      info: info,
      sound: await analyzer.measureSound(info),
    );
    final step = cleanup.profileStep();
    final result = await Process.run(tools.ffmpeg, step.arguments);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final values = await step.capture!('${result.stderr}');
    expect(SoundCleanup.profileOf(values), hasLength(15));
  });

  test('cleans the sound at the balanced strength', () async {
    final output = await export(tape, soundOf(.balanced), 'balanced');
    final before = await samples(tape);
    final after = await samples(output);
    final gain = level(after, pauses: false) - level(before, pauses: false);

    final pauseDrop =
        level(before, pauses: true) - level(after, pauses: true) + gain;
    expect(pauseDrop, greaterThanOrEqualTo(8));

    final humDrop = tone(before, 150) - tone(after, 150) + gain;
    expect(humDrop, greaterThanOrEqualTo(30));
    final whistleDrop = tone(before, 15625) - tone(after, 15625) + gain;
    expect(whistleDrop, greaterThanOrEqualTo(20));

    expect(
      await integratedLoudness(output),
      closeTo(SoundCleanup.loudnessTarget, 1),
    );

    final opening = after.sublist(0, rate ~/ 4);
    final openingLevel = decibels(
      opening.fold(0.0, (sum, v) => sum + v * v) / opening.length,
    );
    expect(openingLevel, lessThan(level(after, pauses: true) + 3));

    final info = await analyzer.probe(output);
    expect(info.audioCodec, 'aac');
    expect(info.audioSampleRate, 48000);
  });

  test('quiets the pauses further at the strong strength', () async {
    final balanced = await samples(
      await export(tape, soundOf(.balanced), 'balanced_again'),
    );
    final strong = await samples(
      await export(tape, soundOf(.strong, loudness: .evenOut), 'strong'),
    );
    double snr(Float32List audio) =>
        level(audio, pauses: false) - level(audio, pauses: true);
    expect(snr(strong), greaterThan(snr(balanced) + 3));
  });

  test('lowers noise that is not a voice', () async {
    const settings = EnhanceSettings(clearSpeech: 100);
    final before = await samples(tape);
    final after = await samples(await export(tape, settings, "voice's, clear"));
    final drop = level(before, pauses: true) - level(after, pauses: true);
    expect(drop, inInclusiveRange(10, 21));
  }, skip: tools.speechModel == null ? 'the speech model is missing' : null);

  test('cuts blue screens out of the picture and the sound', () async {
    final path = p.join(directory.path, 'blue.mov');
    // Four seconds of picture, two of blue with a tone and four of picture,
    // in the corner of a larger frame.
    final made = await Process.run(tools.ffmpeg, [
      '-hide_banner',
      '-y',
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'testsrc2=size=320x240:rate=25:duration=10,'
          "drawbox=c=0x0000fd:t=fill:enable='gte(t,4)*lt(t,6)',"
          'pad=640:480',
      '-f',
      'lavfi',
      '-i',
      'aevalsrc=exprs=gte(t\\,4)*lt(t\\,6)*0.5*sin(2*PI*1000*t)'
          ':s=$rate:d=10',
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-g',
      '25',
      '-c:a',
      'pcm_s16le',
      path,
    ]);
    expect(made.exitCode, 0, reason: '${made.stderr}');

    final analysis = await analyzer.analyze(path);
    final blue = analysis.blueScreens.single;
    expect(blue.start.inMilliseconds, closeTo(4000, 1));
    expect(blue.end.inMilliseconds, closeTo(6000, 1));

    final output = p.join(directory.path, 'cut.mp4');
    final run = await runner.run(
      FfmpegCommandBuilder(
        analysis: analysis,
        settings: const EnhanceSettings(),
        temporaryDirectory: directory.path,
      ).exportPlan(output),
    );
    await run.done;

    final info = await analyzer.probe(output);
    expect(info.duration.inMilliseconds, closeTo(7920, 60));
    expect((await analyzer.analyze(output)).blueScreens, isEmpty);
    final sound = await samples(output);
    expect(sound.length / rate, closeTo(7.92, 0.06));
    expect(
      sound.map((sample) => sample.abs()).reduce(math.max),
      lessThan(0.01),
    );
  });

  test('writes no sound for a silent movie', () async {
    final silent = p.join(directory.path, 'silent.mp4');
    final made = await Process.run(tools.ffmpeg, [
      '-hide_banner',
      '-y',
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'testsrc2=size=160x120:rate=20:duration=2',
      '-c:v',
      'libx264',
      silent,
    ]);
    expect(made.exitCode, 0, reason: '${made.stderr}');
    final info = await analyzer.probe(silent);
    expect(await analyzer.measureSound(info), isNull);
    final output = await export(
      silent,
      EnhanceSettings.preset(.film, .balanced).copyWith(stabilize: 0),
      'silent_out',
    );
    expect((await analyzer.probe(output)).hasAudio, isFalse);
  });
}
