import 'dart:io';
import 'dart:typed_data';

import 'package:open_video_enhancer/src/engine/ffmpeg_plan.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_progress.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_runner.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
import 'package:open_video_enhancer/src/engine/learned_upscale.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Runs plans with the shell standing in for ffmpeg, so that every step is a
/// small script.
void main() {
  final runner = FfmpegRunner(
    FfmpegTools(ffmpeg: '/bin/sh', ffprobe: '/bin/sh', filters: const {}),
  );
  late Directory directory;
  late String motionFile;
  late String secondStarted;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('runner_test');
    motionFile = p.join(directory.path, 'motion.trf');
    secondStarted = p.join(directory.path, 'second');
  });

  tearDown(() => directory.deleteSync(recursive: true));

  FfmpegStep step(String script, {String argument = '', double weight = 1}) =>
      FfmpegStep(
        label: 'Step with weight $weight',
        arguments: ['-c', script, argument],
        duration: const Duration(seconds: 10),
        weight: weight,
      );

  const halfway = r'printf "out_time_us=5000000\nprogress=continue\n"; ';
  const finished = r'printf "out_time_us=10000000\nprogress=end\n"';

  FfmpegPlan plan(String first, String second) => FfmpegPlan(
    [
      step('touch "\$0"; $first', argument: motionFile, weight: 0.5),
      step('touch "\$0"; $second', argument: secondStarted),
    ],
    temporaryFiles: [motionFile],
  );

  Future<void> waitFor(String path) async {
    while (!File(path).existsSync()) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('runs every step and reports the progress of the whole plan', () async {
    final run = await runner.run(
      plan('$halfway$finished', '$halfway$finished'),
    );
    final updates = run.progress.toList();
    await run.done;
    final progress = await updates;

    expect(
      [for (final update in progress) update.fraction],
      [
        closeTo(0.25 / 1.5, 0.001),
        closeTo(0.5 / 1.5, 0.001),
        closeTo(1 / 1.5, 0.001),
        1,
      ],
    );
    expect(progress.first.label, 'Step with weight 0.5');
    expect(progress.last.label, 'Step with weight 1.0');
    expect(File(secondStarted).existsSync(), isTrue);
    expect(File(motionFile).existsSync(), isFalse);
  });

  test('estimates the progress of a step that reports nothing yet', () async {
    final run = await runner.run(plan(finished, 'sleep 2.5; $finished'));
    final fractions = [
      await for (final update in run.progress) update.fraction,
    ];
    await run.done;

    final start = 0.5 / 1.5;
    final estimates = fractions.where(
      (fraction) => fraction > start + 1e-6 && fraction < 1,
    );
    expect(estimates, hasLength(greaterThanOrEqualTo(2)));
    expect(estimates.toSet(), hasLength(estimates.length));
    expect(fractions, orderedEquals([...fractions]..sort()));
    expect(fractions.last, 1);
  });

  test('stops at a failing step and still cleans up', () async {
    final run = await runner.run(
      plan(finished, 'echo "Disk full" >&2; exit 3'),
    );
    await expectLater(
      run.done,
      throwsA(
        isA<FfmpegException>()
            .having((error) => error.exitCode, 'exitCode', 3)
            .having((error) => error.log, 'log', contains('Disk full')),
      ),
    );
    expect(File(motionFile).existsSync(), isFalse);
  });

  test('can be cancelled during the first step', () async {
    final run = await runner.run(plan('exec sleep 30', finished));
    await waitFor(motionFile);
    run.cancel();
    await expectLater(run.done, throwsA(isA<FfmpegCancelledException>()));
    expect(File(secondStarted).existsSync(), isFalse);
    expect(File(motionFile).existsSync(), isFalse);
  });

  test('can be cancelled during the second step', () async {
    final run = await runner.run(plan(finished, 'exec sleep 30'));
    await waitFor(secondStarted);
    run.cancel();
    await expectLater(run.done, throwsA(isA<FfmpegCancelledException>()));
    expect(File(motionFile).existsSync(), isFalse);
  });

  test('halts a paused step until it is resumed', () async {
    final run = await runner.run(plan('read line; $finished', 'exec sleep 30'));
    await waitFor(motionFile);
    run.pause();
    final pid = int.parse(
      (await Process.run('pgrep', [
        '-n',
        '-f',
        'read line',
      ])).stdout.toString().trim(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final state = (await Process.run('ps', [
      '-o',
      'stat=',
      '-p',
      '$pid',
    ])).stdout.toString();
    expect(state, startsWith('T'));

    run.resume();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final resumed = (await Process.run('ps', [
      '-o',
      'stat=',
      '-p',
      '$pid',
    ])).stdout.toString();
    expect(resumed, isNot(startsWith('T')));
    run.cancel();
    await expectLater(run.done, throwsA(isA<FfmpegCancelledException>()));
  }, testOn: '!windows');

  test('can be cancelled while paused', () async {
    final run = await runner.run(plan('exec sleep 30', finished));
    await waitFor(motionFile);
    run
      ..pause()
      ..cancel();
    await expectLater(
      run.done.timeout(const Duration(seconds: 5)),
      throwsA(isA<FfmpegCancelledException>()),
    );
  }, testOn: '!windows');

  test('keeps the steps that start while paused halted', () async {
    // The run is paused before its first step has started, so that step is
    // the one that has to start halted.
    final run = await runner.run(plan('exec sleep 31', finished));
    run.pause();
    var pid = '';
    while (pid.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      pid = (await Process.run('pgrep', [
        '-n',
        '-f',
        'sleep 31',
      ])).stdout.toString().trim();
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final state = (await Process.run('ps', [
      '-o',
      'stat=',
      '-p',
      pid,
    ])).stdout.toString();
    expect(state, startsWith('T'));
    run.cancel();
    await expectLater(run.done, throwsA(isA<FfmpegCancelledException>()));
  }, testOn: '!windows');

  group('piped steps', () {
    late String producer;
    late String output;

    setUp(() {
      producer = p.join(directory.path, 'vspipe');
      Link(producer).createSync('/bin/sh');
      output = p.join(directory.path, 'output');
    });

    FfmpegPlan piped(String produce, String consume) => FfmpegPlan([
      FfmpegStep(
        label: 'Piping',
        arguments: ['-c', consume, output],
        duration: const Duration(seconds: 10),
        producer: ExternalCommand(producer, ['-c', produce, motionFile]),
      ),
    ]);

    bool runs(int pid) =>
        Process.runSync('/bin/kill', ['-0', '$pid']).exitCode == 0;

    test('feed what one program writes into the next', () async {
      final run = await runner.run(
        piped(r'printf "frame 1\nframe 2\n"', 'cat > "\$0"; $finished'),
      );
      final progress = run.progress.toList();
      await run.done;

      expect(File(output).readAsStringSync(), 'frame 1\nframe 2\n');
      expect((await progress).single.fraction, 1);
    });

    test('report the error output of a failing producer', () async {
      final run = await runner.run(
        piped(
          'echo "Script evaluation failed" >&2; exit 2',
          'cat > /dev/null; $finished',
        ),
      );
      await expectLater(
        run.done,
        throwsA(
          isA<FfmpegException>()
              .having((error) => error.program, 'program', 'vspipe')
              .having((error) => error.exitCode, 'exitCode', 2)
              .having((error) => error.log, 'log', contains('evaluation')),
        ),
      );
    });

    test('stop the producer when the consumer fails', () async {
      final run = await runner.run(
        piped(
          r'echo $$ > "$0"; exec yes',
          'head -c 100 > /dev/null; echo "Invalid filter" >&2; exit 5',
        ),
      );
      await expectLater(
        run.done,
        throwsA(
          isA<FfmpegException>()
              .having((error) => error.program, 'program', 'sh')
              .having((error) => error.exitCode, 'exitCode', 5)
              .having((error) => error.log, 'log', contains('Invalid filter')),
        ),
      );
      expect(
        runs(int.parse(File(motionFile).readAsStringSync().trim())),
        isFalse,
      );
    });

    test('stop the producer once the consumer has all it needs', () async {
      final run = await runner.run(
        piped(r'exec yes', 'head -c 100 > "\$0"; $finished'),
      );
      await run.done;
      expect(File(output).lengthSync(), 100);
    });

    test('stop both programs when cancelled', () async {
      final run = await runner.run(
        piped(r'echo $$ > "$0"; exec sleep 30', 'touch "\$0"; exec cat'),
      );
      await waitFor(motionFile);
      await waitFor(output);
      run.cancel();
      await expectLater(run.done, throwsA(isA<FfmpegCancelledException>()));
      expect(
        runs(int.parse(File(motionFile).readAsStringSync().trim())),
        isFalse,
      );
    });
  });

  group('chunked frames', () {
    late String network;
    late String output;
    late String root;
    late String log;

    setUp(() {
      network = p.join(directory.path, 'realesrgan-ncnn-vulkan');
      Link(network).createSync('/bin/sh');
      output = p.join(directory.path, 'output');
      root = p.join(directory.path, 'chunks');
      log = p.join(directory.path, 'log');
    });

    /// Five frames of four bytes, cut into chunks of two frames. The network
    /// stand in runs [upscale] with the raw frames, the directory it writes
    /// one file per frame to and the directory of all chunks, and the last
    /// command hands the frames in those files on.
    FfmpegPlan chunked(
      String upscale, {
      String source = 'printf AAAABBBBCCCCDDDDEEEE',
      String consume = 'cat > "\$0"; $finished',
    }) => FfmpegPlan(
      [
        FfmpegStep(
          label: 'Upscaling',
          arguments: ['-c', consume, output],
          duration: const Duration(seconds: 5),
          chunks: ChunkedFrames(
            source: [
              ExternalCommand.ffmpeg(['-c', source]),
            ],
            frameBytes: 4,
            chunkFrames: 2,
            frameRate: 1,
            directory: root,
            directories: const ['upscaled'],
            commands: (chunk) => [
              ChunkCommand(
                ExternalCommand(network, [
                  '-c',
                  upscale,
                  chunk.framesFile,
                  chunk.path('upscaled'),
                  root,
                ]),
                output: chunk.path('upscaled'),
                consumes: [chunk.framesFile],
              ),
              ChunkCommand(
                ExternalCommand.ffmpeg([
                  '-c',
                  'ls "\$0" >> "\$1"; cat "\$0"/upscaled/*',
                  chunk.directory,
                  log,
                ]),
              ),
            ],
          ),
        ),
      ],
      temporaryFiles: [root],
    );

    const upscaleAll =
        r'ls "$2" | wc -l >> "$2/../counts"; split -b 4 "$0" "$1/"';

    bool runs(int pid) =>
        Process.runSync('/bin/kill', ['-0', '$pid']).exitCode == 0;

    test('hand every frame on in order and clean up', () async {
      final run = await runner.run(chunked(upscaleAll));
      final progress = run.progress.toList();
      await run.done;

      expect(File(output).readAsStringSync(), 'AAAABBBBCCCCDDDDEEEE');
      expect((await progress).last.fraction, 1);
      expect(Directory(root).existsSync(), isFalse);
      final listings = File(log).readAsLinesSync();
      expect(listings, ['upscaled', 'upscaled', 'upscaled']);
    });

    test('keep the files of at most two chunks', () async {
      final counts = p.join(directory.path, 'counts');
      final run = await runner.run(chunked('sleep 0.2; $upscaleAll'));
      await run.done;
      final chunkCounts = File(counts)
          .readAsLinesSync()
          .map((line) => int.parse(line.trim()));
      expect(chunkCounts, hasLength(3));
      expect(chunkCounts, everyElement(lessThanOrEqualTo(2)));
    });

    test('report the frames the network has written so far', () async {
      final run = await runner.run(chunked('sleep 0.6; $upscaleAll'));
      final progress = run.progress.toList();
      await run.done;
      final fractions = [for (final update in await progress) update.fraction];
      expect(
        fractions.where((fraction) => fraction > 0 && fraction < 1),
        isNotEmpty,
      );
      for (final (index, fraction) in fractions.indexed.skip(1)) {
        expect(fraction, greaterThanOrEqualTo(fractions[index - 1]));
      }
      expect(fractions.last, 1);
    });

    test('stop every program and clean up when cancelled', () async {
      final pid = p.join(directory.path, 'pid');
      final run = await runner.run(
        chunked('echo \$\$ > "$pid"; exec sleep 30'),
      );
      await waitFor(pid);
      final stopwatch = Stopwatch()..start();
      run.cancel();
      await expectLater(run.done, throwsA(isA<FfmpegCancelledException>()));
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
      expect(runs(int.parse(File(pid).readAsStringSync().trim())), isFalse);
      expect(Directory(root).existsSync(), isFalse);
    });

    test('report a failing upscaler with its error output', () async {
      final run = await runner.run(
        chunked('echo "vkCreateInstance failed -9" >&2; exit 255'),
      );
      await expectLater(
        run.done,
        throwsA(
          isA<FfmpegException>()
              .having(
                (error) => error.program,
                'program',
                'realesrgan-ncnn-vulkan',
              )
              .having((error) => error.exitCode, 'exitCode', 255)
              .having(
                (error) => error.log,
                'log',
                contains('vkCreateInstance'),
              ),
        ),
      );
      expect(Directory(root).existsSync(), isFalse);
    });

    test('fail when the upscaler leaves frames out', () async {
      final run = await runner.run(
        chunked(r'echo "decode image failed" >&2; head -c 4 "$0" > "$1/aa"'),
      );
      await expectLater(
        run.done,
        throwsA(
          isA<FfmpegException>()
              .having(
                (error) => error.program,
                'program',
                'realesrgan-ncnn-vulkan',
              )
              .having(
                (error) => error.log,
                'log',
                allOf(
                  contains('decode image failed'),
                  contains('It wrote 1 of the 2 frames of chunk 1.'),
                ),
              ),
        ),
      );
      expect(Directory(root).existsSync(), isFalse);
    });

    test('report a failing source and a failing last step', () async {
      final source = await runner.run(
        chunked(
          upscaleAll,
          source: 'printf AAAA; echo "No such filter" >&2; exit 8',
        ),
      );
      await expectLater(
        source.done,
        throwsA(
          isA<FfmpegException>()
              .having((error) => error.exitCode, 'exitCode', 8)
              .having((error) => error.log, 'log', contains('No such filter')),
        ),
      );
      final consumer = await runner.run(
        chunked(upscaleAll, consume: 'echo "Invalid argument" >&2; exit 4'),
      );
      await expectLater(
        consumer.done,
        throwsA(
          isA<FfmpegException>()
              .having((error) => error.exitCode, 'exitCode', 4)
              .having(
                (error) => error.log,
                'log',
                contains('Invalid argument'),
              ),
        ),
      );
      expect(Directory(root).existsSync(), isFalse);
    });
  });

  group('plans', () {
    test('write prepared files first and delete them afterwards', () async {
      final script = p.join(directory.path, 'script.vpy');
      final copy = p.join(directory.path, 'copy');
      final run = await runner.run(
        FfmpegPlan(
          [
            FfmpegStep(
              label: 'Copying',
              arguments: ['-c', 'cat "\$0" > "\$1"; $finished', script, copy],
              duration: const Duration(seconds: 10),
            ),
          ],
          preparedFiles: {script: 'print("degrain")\n'},
        ),
      );
      await run.done;
      expect(File(copy).readAsStringSync(), 'print("degrain")\n');
      expect(File(script).existsSync(), isFalse);
    });

    test('fail before the first step when the disk is too full', () async {
      final full = FfmpegRunner(runner.tools, freeSpace: (_) async => 1000);
      final run = await full.run(
        FfmpegPlan([
          step('touch "\$0"; $finished', argument: secondStarted),
        ], space: SpaceNeed(directory: directory.path, bytes: 4500000000)),
      );
      await expectLater(
        run.done,
        throwsA(
          isA<InsufficientSpaceException>().having(
            (error) => '$error',
            'message',
            allOf(contains('4.5 GB'), contains(directory.path)),
          ),
        ),
      );
      expect(File(secondStarted).existsSync(), isFalse);
    });

    test('start when the free space is enough or unknown', () async {
      for (final free in [5000000000, null]) {
        final roomy = FfmpegRunner(runner.tools, freeSpace: (_) async => free);
        final run = await roomy.run(
          FfmpegPlan([
            step(finished),
          ], space: const SpaceNeed(directory: '/', bytes: 4500000000)),
        );
        await run.done;
      }
    });

    test('measure the free space of a directory', () async {
      expect(await FfmpegRunner.freeSpaceIn(directory.path), greaterThan(0));
      expect(await FfmpegRunner.freeSpaceIn('/does/not/exist'), isNull);
    });
  });

  group('captured values', () {
    late String result;

    setUp(() => result = p.join(directory.path, 'result'));

    FfmpegPlan measureThenUse(String measured) => FfmpegPlan([
      FfmpegStep(
        label: 'Measuring',
        arguments: ['-c', 'echo "$measured" >&2; $finished'],
        duration: const Duration(seconds: 10),
        capture: (log) => {
          if (RegExp(r'level is (\S+)').firstMatch(log) case final match?)
            'level': match[1]!,
        },
      ),
      FfmpegStep.dependent(
        label: 'Using',
        arguments: (values) => [
          '-c',
          'printf "%s" "\$1" > "\$0"; $finished',
          result,
          values['level'] ?? 'unknown',
        ],
        duration: const Duration(seconds: 10),
      ),
    ]);

    test('are handed to the steps after the one that captured them', () async {
      final run = await runner.run(measureThenUse('noise level is -41'));
      final progress = run.progress.toList();
      await run.done;

      expect(File(result).readAsStringSync(), '-41');
      expect((await progress).last.fraction, 1);
    });

    test('leave later steps to their fallback when missing', () async {
      final run = await runner.run(measureThenUse('nothing measured'));
      await run.done;

      expect(File(result).readAsStringSync(), 'unknown');
    });

    test('are left out of the arguments of a plan that has not run', () {
      expect(measureThenUse('').arguments.last, 'unknown');
    });
  });

  group('FfmpegPlan', () {
    const plan = FfmpegPlan([
      FfmpegStep(
        label: 'Analyzing',
        arguments: ['a'],
        duration: Duration(seconds: 10),
        weight: 0.4,
      ),
      FfmpegStep(
        label: 'Enhancing',
        arguments: ['b'],
        duration: Duration(seconds: 8),
      ),
    ]);

    test('weighs every step by its duration and weight', () {
      final first = plan.overallProgress(
        0,
        const EnhanceProgress(
          position: Duration(seconds: 5),
          total: Duration(seconds: 10),
          speed: 4,
        ),
      );
      expect(first.fraction, closeTo(2 / 12, 0.001));
      expect(first.total, const Duration(seconds: 8));
      expect(first.label, 'Analyzing');
      expect(first.remaining!.inMilliseconds, closeTo(6250, 1));

      final second = plan.overallProgress(
        1,
        const EnhanceProgress(
          position: Duration(seconds: 4),
          total: Duration(seconds: 8),
          speed: 2,
        ),
      );
      expect(second.fraction, closeTo(8 / 12, 0.001));
      expect(second.remaining!.inMilliseconds, closeTo(2000, 1));
      expect(plan.arguments, ['a', 'b']);
    });
  });

  group('FfmpegTools', () {
    group('learned upscaling', () {
      late Directory root;

      setUp(() => root = Directory.systemTemp.createTempSync('upscale_test'));

      tearDown(() => root.deleteSync(recursive: true));

      String helpers() {
        final helpers = Directory(p.join(root.path, 'vendor', 'Helpers'))
          ..createSync(recursive: true);
        for (final tool in ['ffmpeg', 'ffprobe']) {
          File(p.join(helpers.path, tool)).writeAsStringSync('');
        }
        return helpers.path;
      }

      RealEsrgan script(String body) {
        final file = File(p.join(root.path, 'realesrgan-ncnn-vulkan'))
          ..writeAsStringSync('#!/bin/sh\n$body\n');
        Process.runSync('/bin/chmod', ['+x', file.path]);
        return RealEsrgan(executable: file.path, models: root.path);
      }

      test('is found next to ffmpeg with its models', () {
        final directory = helpers();
        FfmpegTools? locate() => FfmpegTools.locate(
          preferredDirectory: directory,
          environment: const {},
          runs: (_) => true,
        );
        File(p.join(directory, RealEsrgan.executableName))
            .writeAsStringSync('');
        expect(locate()!.upscaler, isNull);

        final models = p.join(
          root.path,
          'vendor',
          'Resources',
          'realesrgan',
          'models',
        );
        for (final extension in ['param', 'bin']) {
          File(p.join(models, '${RealEsrgan.model}.$extension'))
              .createSync(recursive: true);
        }
        final upscaler = locate()!.upscaler!;
        expect(
          upscaler.executable,
          p.join(directory, RealEsrgan.executableName),
        );
        expect(upscaler.models, models);
        expect(locate()!.knownLearnedUpscaling, isNull);
      });

      test(
        'is available when a picture comes out four times as large',
        () async {
          final source = p.join(root.path, 'large.png');
          final header = Uint8List(33)
            ..setRange(0, 8, [137, 80, 78, 71, 13, 10, 26, 10]);
          ByteData.sublistView(header)
            ..setUint32(16, 64)
            ..setUint32(20, 64);
          File(source).writeAsBytesSync(header);
          final upscaler = script(
            '[ "\$7" = -n ] && [ "\$8" = ${RealEsrgan.model} ] && '
            '[ "\${10}" = 4 ] && cp "$source" "\$4"',
          );
          expect(await upscaler.probe(), isTrue);
          final tools = FfmpegTools(
            ffmpeg: 'ffmpeg',
            ffprobe: 'ffprobe',
            upscaler: upscaler,
          );
          expect(await tools.learnedUpscaling, isTrue);
          expect(tools.knownLearnedUpscaling, isTrue);
        },
      );

      test('is unavailable without a usable graphics processor', () async {
        expect(
          await script('echo "invalid gpu device" >&2; exit 255').probe(),
          isFalse,
        );
        expect(await script('touch "\$4"').probe(), isFalse);
        expect(
          await RealEsrgan(
            executable: p.join(root.path, 'missing'),
            models: root.path,
          ).probe(),
          isFalse,
        );
        expect(
          await FfmpegTools(
            ffmpeg: 'ffmpeg',
            ffprobe: 'ffprobe',
          ).learnedUpscaling,
          isFalse,
        );
      });

      test('gives up on a hanging upscaler', () async {
        final stopwatch = Stopwatch()..start();
        expect(
          await script('exec sleep 30')
              .probe(timeout: const Duration(milliseconds: 200)),
          isFalse,
        );
        expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
      });

      test('can be injected', () async {
        final tools = FfmpegTools(
          ffmpeg: 'ffmpeg',
          ffprobe: 'ffprobe',
          learnedUpscaling: false,
        );
        expect(await tools.learnedUpscaling, isFalse);
      });
    });

    test('reads the filter names from the filter list', () {
      const output = '''
Filters:
  T.. = Timeline support
  .S. = Slice threading
  | = Source or sink filter
  ------
 TS aap               AA->A      Apply Affine Projection algorithm.
 .. vidstabdetect     V->V       Extract relative transformations.
 .. nullsrc           |->V       Null video source.
''';
      expect(FfmpegTools.parseFilterList(output), {
        'aap',
        'vidstabdetect',
        'nullsrc',
      });
    });

    test('searches the chosen, the configured and the bundled tools first', () {
      expect(
        FfmpegTools.searchDirectories(
          preferredDirectory: '/chosen',
          environment: const {
            FfmpegTools.environmentVariable: '/fetched',
            'PATH': '/custom/bin:/usr/bin',
          },
          executable: '/Applications/Enhancer.app/Contents/MacOS/Enhancer',
          operatingSystem: 'macos',
        ),
        [
          '/chosen',
          '/fetched',
          '/Applications/Enhancer.app/Contents/Helpers',
          '/opt/homebrew/opt/ffmpeg-full/bin',
          '/usr/local/opt/ffmpeg-full/bin',
          '/opt/homebrew/bin',
          '/usr/local/bin',
          '/opt/local/bin',
          '/usr/bin',
          '/custom/bin',
          '/usr/bin',
        ],
      );
    });

    test('searches the helpers next to the executable on Linux', () {
      expect(
        FfmpegTools.searchDirectories(
          environment: const {'PATH': '/custom/bin:/usr/bin'},
          executable: '/opt/enhancer/open_video_enhancer',
          operatingSystem: 'linux',
        ),
        [
          '/opt/enhancer/helpers',
          '/usr/local/bin',
          '/usr/bin',
          '/custom/bin',
          '/usr/bin',
        ],
      );
    });

    test('searches the helpers next to the executable on Windows', () {
      expect(
        FfmpegTools.searchDirectories(
          environment: const {'Path': r'C:\ffmpeg\bin;C:\Windows'},
          executable: r'C:\Enhancer\open_video_enhancer.exe',
          operatingSystem: 'windows',
        ),
        [r'C:\Enhancer\helpers', r'C:\ffmpeg\bin', r'C:\Windows'],
      );
    });

    test('finds the bundled tools only inside an application bundle', () {
      String? bundled(String executable) =>
          FfmpegTools.bundledDirectory(executable, operatingSystem: 'macos');
      expect(
        bundled(
          '/Applications/Open Video Enhancer.app/Contents/MacOS/open_video',
        ),
        '/Applications/Open Video Enhancer.app/Contents/Helpers',
      );
      expect(bundled('/opt/homebrew/bin/dart'), isNull);
      expect(bundled('/tmp/Contents/MacOS/flutter_tester'), isNull);
    });

    group('locate', () {
      late Directory root;

      String toolsIn(String name) {
        final directory = Directory(p.join(root.path, name))..createSync();
        for (final tool in ['ffmpeg', 'ffprobe']) {
          File(p.join(directory.path, tool)).writeAsStringSync('');
        }
        return directory.path;
      }

      setUp(() => root = Directory.systemTemp.createTempSync('tools_test'));

      tearDown(() => root.deleteSync(recursive: true));

      test('prefers the chosen directory over every other', () {
        final chosen = toolsIn('chosen');
        final fetched = toolsIn('fetched');
        final tools = FfmpegTools.locate(
          preferredDirectory: chosen,
          environment: {FfmpegTools.environmentVariable: fetched},
          runs: (_) => true,
        );
        expect(tools!.ffmpeg, p.join(chosen, 'ffmpeg'));
      });

      test('skips tools that do not run on this computer', () {
        final bundled = p.join(root.path, 'Enhancer.app', 'Contents');
        Directory(p.join(bundled, 'MacOS')).createSync(recursive: true);
        final helpers = Directory(p.join(bundled, 'Helpers'))..createSync();
        for (final tool in ['ffmpeg', 'ffprobe']) {
          File(p.join(helpers.path, tool)).writeAsStringSync('');
        }
        final fetched = toolsIn('fetched');
        final tried = <String>[];
        final tools = FfmpegTools.locate(
          environment: {FfmpegTools.environmentVariable: fetched},
          executable: p.join(bundled, 'MacOS', 'Enhancer'),
          operatingSystem: 'macos',
          runs: (ffmpeg) {
            tried.add(ffmpeg);
            return !ffmpeg.startsWith(fetched);
          },
        );
        expect(tried.first, p.join(fetched, 'ffmpeg'));
        expect(tools!.ffmpeg, p.join(helpers.path, 'ffmpeg'));
      });

      test('tells whether an ffmpeg is bundled, running or not', () {
        final contents = p.join(root.path, 'Enhancer.app', 'Contents');
        final executable = p.join(contents, 'MacOS', 'Enhancer');
        Directory(p.dirname(executable)).createSync(recursive: true);
        bool bundled() => FfmpegTools.hasBundledFfmpeg(
          executable: executable,
          operatingSystem: 'macos',
        );

        expect(bundled(), isFalse);
        Directory(p.join(contents, 'Helpers')).createSync();
        File(p.join(contents, 'Helpers', 'ffmpeg')).writeAsStringSync('');
        expect(bundled(), isTrue);
        expect(
          FfmpegTools.hasBundledFfmpeg(
            executable: p.join(root.path, 'dart'),
            operatingSystem: 'macos',
          ),
          isFalse,
        );
      });

      test('finds nothing when no ffmpeg runs', () {
        expect(
          FfmpegTools.locate(
            preferredDirectory: toolsIn('chosen'),
            environment: const {},
            runs: (_) => false,
          ),
          isNull,
        );
      });
    });

    test('looks for vspipe next to the located ffmpeg', () {
      expect(
        FfmpegTools.vspipeNextTo('/Applications/Enhancer.app/Contents/Helpers'),
        '/Applications/Enhancer.app/Contents/Resources/vapoursynth/vspipe',
      );
      expect(
        FfmpegTools.vspipeNextTo('/repository/vendor/Helpers'),
        '/repository/vendor/Resources/vapoursynth/vspipe',
      );
      expect(
        FfmpegTools.vspipeNextTo(
          '/opt/enhancer/helpers',
          operatingSystem: 'linux',
        ),
        '/opt/enhancer/resources/vapoursynth/vspipe',
      );
      expect(
        FfmpegTools.vspipeNextTo(
          r'C:\Enhancer\helpers',
          operatingSystem: 'windows',
        ),
        r'C:\Enhancer\resources\python\Lib\site-packages\vapoursynth\vspipe.exe',
      );
    });

    test('looks for the speech model next to the located ffmpeg', () {
      expect(
        FfmpegTools.speechModelNextTo('/repository/vendor/Helpers'),
        '/repository/vendor/Resources/rnnoise/beguiling-drafter.rnnn',
      );
      expect(
        FfmpegTools.speechModelNextTo(
          r'C:\Enhancer\helpers',
          operatingSystem: 'windows',
        ),
        r'C:\Enhancer\resources\rnnoise\beguiling-drafter.rnnn',
      );
    });

    group('motion compensation', () {
      late Directory root;

      setUp(() => root = Directory.systemTemp.createTempSync('vspipe_test'));

      tearDown(() => root.deleteSync(recursive: true));

      String script(String body) {
        final file = File(p.join(root.path, 'vspipe'))
          ..writeAsStringSync('#!/bin/sh\n$body\n');
        Process.runSync('/bin/chmod', ['+x', file.path]);
        return file.path;
      }

      test('is found with the bundled layout', () {
        final helpers = Directory(p.join(root.path, 'vendor', 'Helpers'))
          ..createSync(recursive: true);
        for (final tool in ['ffmpeg', 'ffprobe']) {
          File(p.join(helpers.path, tool)).writeAsStringSync('');
        }
        final withoutVapourSynth = FfmpegTools.locate(
          preferredDirectory: helpers.path,
          environment: const {},
          runs: (_) => true,
        );
        expect(withoutVapourSynth!.vspipe, isNull);

        final vspipe = File(
          p.join(root.path, 'vendor', 'Resources', 'vapoursynth', 'vspipe'),
        )..createSync(recursive: true);
        final tools = FfmpegTools.locate(
          preferredDirectory: helpers.path,
          environment: const {},
          runs: (_) => true,
        );
        expect(tools!.vspipe, vspipe.path);
        expect(tools.knownMotionCompensation, isNull);
      });

      test('is available when the probe script runs', () async {
        final tools = FfmpegTools(
          ffmpeg: 'ffmpeg',
          ffprobe: 'ffprobe',
          vspipe: script(r'[ "$1" = --info ] && grep -q core.mv.Degrain1 "$2"'),
        );
        expect(await tools.motionCompensation, isTrue);
        expect(tools.knownMotionCompensation, isTrue);
      });

      test('is unavailable when VapourSynth fails to start', () async {
        final failing = script(
          'echo "No module named vapoursynth" >&2; exit 1',
        );
        expect(await FfmpegTools.probeVapourSynth(failing), isFalse);
        expect(
          await FfmpegTools.probeVapourSynth(p.join(root.path, 'missing')),
          isFalse,
        );
        final tools = FfmpegTools(ffmpeg: 'ffmpeg', ffprobe: 'ffprobe');
        expect(await tools.motionCompensation, isFalse);
      });

      test('is unavailable when VapourSynth hangs', () async {
        final hanging = script('exec sleep 30');
        final stopwatch = Stopwatch()..start();
        expect(
          await FfmpegTools.probeVapourSynth(
            hanging,
            timeout: const Duration(milliseconds: 200),
          ),
          isFalse,
        );
        expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
      });

      test('can be injected', () async {
        final tools = FfmpegTools(
          ffmpeg: 'ffmpeg',
          ffprobe: 'ffprobe',
          vspipe: '/missing/vspipe',
          motionCompensation: true,
        );
        expect(tools.knownMotionCompensation, isTrue);
        expect(await tools.motionCompensation, isTrue);
      });
    });

    test('uses injected filters without asking ffmpeg', () {
      final tools = FfmpegTools(
        ffmpeg: '/missing/ffmpeg',
        ffprobe: '/missing/ffprobe',
        filters: const {'deshake'},
      );
      expect(tools.hasFilters(['deshake']), isTrue);
      expect(tools.hasFilters(['vidstabdetect']), isFalse);
    });

    test('knows no filters when ffmpeg cannot be run', () {
      final tools = FfmpegTools(
        ffmpeg: '/missing/ffmpeg',
        ffprobe: '/missing/ffprobe',
      );
      expect(tools.filters, isEmpty);
    });
  });
}
