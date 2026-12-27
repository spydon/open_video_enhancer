@Tags(['ffmpeg'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:open_video_enhancer/src/command_line.dart';
import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_command_builder.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_runner.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
import 'package:open_video_enhancer/src/engine/looks.dart';
import 'package:open_video_enhancer/src/engine/video_analyzer.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Runs the real ffmpeg on movies that are stored in unusual ways.
void main() {
  final tools = FfmpegTools.locate();
  if (tools == null) {
    test('needs ffmpeg', () {}, skip: 'ffmpeg is not installed');
    return;
  }

  final analyzer = VideoAnalyzer(tools);
  final runner = FfmpegRunner(tools);
  late Directory directory;

  String path(String name) => p.join(directory.path, name);

  Future<void> ffmpeg(List<String> arguments) async {
    final result = await Process.run(tools.ffmpeg, [
      '-hide_banner',
      '-y',
      '-v',
      'error',
      ...arguments,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  }

  List<String> generated(String source) => ['-f', 'lavfi', '-i', source];

  FfmpegCommandBuilder builder(
    VideoAnalysis analysis, {
    EnhanceSettings settings = const EnhanceSettings(),
    TimeRange range = const TimeRange(),
  }) => FfmpegCommandBuilder(
    analysis: analysis,
    settings: settings,
    range: range,
    stabilizer: Stabilizer.available(tools.filters),
    vspipe: tools.vspipe,
    temporaryDirectory: directory.path,
  );

  Future<String> export(FfmpegCommandBuilder builder, String name) async {
    final run = await runner.run(builder.exportPlan(path(name)));
    await run.done;
    return path(name);
  }

  /// The average Y, U and V of the frame of [movie] at [time] in seconds.
  Future<List<double>> color(String movie, [double time = 0]) async {
    final result = await Process.run(tools.ffmpeg, [
      '-v',
      'error',
      '-ss',
      '$time',
      '-i',
      movie,
      '-frames:v',
      '1',
      '-vf',
      'format=yuv444p',
      '-f',
      'rawvideo',
      '-',
    ], stdoutEncoding: null);
    final bytes = Uint8List.fromList(result.stdout as List<int>);
    final plane = bytes.length ~/ 3;
    return [
      for (var i = 0; i < 3; i++)
        bytes.sublist(i * plane, (i + 1) * plane).reduce((a, b) => a + b) /
            plane,
    ];
  }

  setUp(() => directory = Directory.systemTemp.createTempSync('odd_movies'));

  tearDown(() => directory.deleteSync(recursive: true));

  group('automatic levels', () {
    /// The colors of a movie changed by [filters], before and after.
    Future<(List<double>, List<double>)> levelled(
      String filters, {
      EnhanceSettings settings = const EnhanceSettings(autoLevels: 100),
    }) async {
      await ffmpeg([
        ...generated('testsrc2=s=640x480:r=25:d=2'),
        '-vf',
        'drawbox=100:100:120:120:black:fill,'
            'drawbox=400:200:120:120:white:fill,$filters',
        '-g',
        '5',
        path('source.mp4'),
      ]);
      final analysis = await analyzer.analyze(path('source.mp4'));
      final after = await export(
        builder(analysis, settings: settings),
        'after.mp4',
      );
      return (await color(path('source.mp4'), 1), await color(after, 1));
    }

    const faded = 'format=yuv420p,lutyuv=y=60+(val-16)*0.7';

    test('undo a fade and keep the colors', () async {
      final (original, _) = await levelled('format=yuv420p');
      final (before, after) = await levelled(faded);
      expect(before[0], isNot(closeTo(original[0], 4)));
      expect(after[0], closeTo(original[0], 2));
      expect(after[1], closeTo(before[1], 1));
      expect(after[2], closeTo(before[2], 1));
    });

    test('do the same in a movie with the full range', () async {
      final (_, limited) = await levelled(faded);
      final (_, full) = await levelled(
        '$faded,scale=out_range=pc,format=yuvj420p',
      );
      expect(full[0], closeTo(limited[0], 3));
    });

    test('leave a dark movie dark', () async {
      final (before, after) = await levelled(
        'format=yuv420p,lutyuv=y=16+(val-16)*0.6',
      );
      expect(after[0], closeTo(before[0], 1));
    });

    test('do not stretch what restoring the colors has stretched', () async {
      const restored = EnhanceSettings(restoreColors: 100);
      final (_, once) = await levelled(faded, settings: restored);
      final (_, twice) = await levelled(
        faded,
        settings: restored.copyWith(autoLevels: 100),
      );
      expect(twice[0], closeTo(once[0], 0.5));
    });
  });

  test('enhances a movie that is stored as RGB', () async {
    await ffmpeg([
      ...generated('color=c=0x20c040:s=1280x720:r=25:d=0.4'),
      '-c:v',
      'libx264rgb',
      '-crf',
      '0',
      path('rgb.mkv'),
    ]);
    final analysis = await analyzer.analyze(path('rgb.mkv'));
    expect(analysis.info.colorSpace, 'gbr');
    final output = await export(builder(analysis), 'out.mp4');
    // This green in BT.709.
    final [y, u, v] = await color(output);
    expect(y, closeTo(144, 2));
    expect(u, closeTo(88, 2));
    expect(v, closeTo(63, 2));
  });

  test('keeps the colors of a movie that does not name its matrix', () async {
    await ffmpeg([
      ...generated('color=c=0x20c040:s=1280x720:r=25:d=0.4,format=yuv420p'),
      '-c:v',
      'libx264',
      '-crf',
      '0',
      path('untagged.mp4'),
    ]);
    final analysis = await analyzer.analyze(path('untagged.mp4'));
    expect(analysis.info.colorSpace, isNull);
    final before = await color(path('untagged.mp4'));
    final after = await color(await export(builder(analysis), 'out.mp4'));
    for (var i = 0; i < 3; i++) {
      expect(after[i], closeTo(before[i], 1.5));
    }
  });

  for (final transfer in ['arib-std-b67', 'smpte2084']) {
    test(
      'keeps the colors of HDR stored with $transfer',
      () async {
        // The same red as an ordinary movie holds it, stored as HDR.
        await ffmpeg([
          ...generated('color=c=0xc83232:s=1280x720:r=25:d=2,format=gbrp'),
          '-vf',
          'zscale=pin=709:tin=709:min=gbr:p=2020:t=$transfer:m=2020_ncl'
              ':r=tv:npl=203,format=yuv420p10le',
          '-c:v',
          'libx265',
          '-x265-params',
          'log-level=error:colorprim=bt2020:transfer=$transfer'
              ':colormatrix=bt2020nc:hdr10=1:max-cll=1000,400'
              ':master-display=G(13250,34500)B(7500,3000)R(34000,16000)'
              'WP(15635,16450)L(10000000,1)',
          path('hdr.mp4'),
        ]);
        final analysis = await analyzer.analyze(path('hdr.mp4'));
        expect(analysis.info.isHdr, isTrue);
        final output = await export(builder(analysis), 'out.mp4');
        final info = await analyzer.probe(output);
        expect(info.colorSpace, 'bt709');
        expect(info.colorTransfer, 'bt709');
        // This red in BT.709.
        final [y, u, v] = await color(output, 1);
        expect(y, closeTo(86, 3));
        expect(u, closeTo(113, 3));
        expect(v, closeTo(194, 3));

        final plan = builder(analysis).previewFramePlan(
          position: const Duration(seconds: 1),
          beforePath: path('before.png'),
          afterPath: path('after.png'),
        );
        await (await runner.run(plan)).done;
        final before = await color(path('before.png'));
        final after = await color(path('after.png'));
        for (var i = 0; i < 3; i++) {
          expect(after[i], closeTo(before[i], 4));
        }
      },
      skip: tools.hasFilters(FfmpegCommandBuilder.hdrFilters)
          ? null
          : 'needs an ffmpeg with zscale',
    );
  }

  test('reads a LUT with keywords that ffmpeg does not know', () async {
    await ffmpeg([
      ...generated('testsrc2=s=320x240:r=25:d=0.4'),
      path('movie.mp4'),
    ]);
    final lut = File(path('resolve.cube'))
      ..writeAsStringSync(
        'LUT_3D_SIZE 2\nLUT_3D_INPUT_RANGE 0.0 1.0\n'
        '0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1\n',
      );
    expect(CubeLut.confusesFfmpeg(lut.path), isTrue);
    final output = await export(
      builder(
        await analyzer.analyze(path('movie.mp4')),
        settings: EnhanceSettings(look: Look.custom, customLut: lut.path),
      ),
      'out.mp4',
    );
    expect((await analyzer.probe(output)).duration, greaterThan(Duration.zero));
  });

  test('exports only the chosen part with sound and chapters', () async {
    File(path('chapters.txt')).writeAsStringSync(
      ';FFMETADATA1\n'
      '[CHAPTER]\nTIMEBASE=1/1\nSTART=0\nEND=5\ntitle=One\n'
      '[CHAPTER]\nTIMEBASE=1/1\nSTART=5\nEND=10\ntitle=Two\n',
    );
    await ffmpeg([
      ...generated('testsrc2=s=320x240:r=25:d=10'),
      ...generated('sine=d=10'),
      '-i',
      path('chapters.txt'),
      '-map',
      '0:v',
      '-map',
      '1:a',
      '-map_metadata',
      '2',
      '-g',
      '250',
      '-c:a',
      'aac',
      path('movie.mp4'),
    ]);
    final analysis = await analyzer.analyze(path('movie.mp4'));
    for (final name in ['out.mp4', 'out.mkv']) {
      final output = await export(
        builder(
          analysis,
          range: const TimeRange(
            start: Duration(seconds: 7),
            end: Duration(seconds: 8),
          ),
        ),
        name,
      );
      final info = await analyzer.probe(output);
      expect(info.duration.inMilliseconds, closeTo(1000, 60), reason: name);
      expect(info.startTime.inMilliseconds, closeTo(0, 30), reason: name);
    }
  });

  test('slows down every sound track of a film', () async {
    await ffmpeg([
      ...generated('testsrc2=s=320x240:r=24:d=3'),
      ...generated('sine=d=3'),
      ...generated('sine=f=880:d=3'),
      '-map',
      '0',
      '-map',
      '1',
      '-map',
      '2',
      '-c:a',
      'aac',
      path('film.mkv'),
    ]);
    final output = await export(
      builder(
        await analyzer.analyze(path('film.mkv')),
        settings: const EnhanceSettings(recordedAt: FilmSpeed.fps18),
      ),
      'out.mkv',
    );
    final result = await Process.run(tools.ffmpeg, [
      '-i',
      output,
      '-map',
      '0:a:1',
      '-f',
      'null',
      '-',
    ]);
    final [_, minutes, seconds] = RegExp(r'time=(\d+):(\d+):([\d.]+)')
        .allMatches('${result.stderr}')
        .last
        .groups([1, 2, 3]);
    expect(int.parse(minutes!) * 60 + double.parse(seconds!), closeTo(4, 0.15));
  });

  test('previews the frame at the chosen moment', () async {
    // Every frame is one step brighter than the one before.
    await ffmpeg([
      ...generated(
        "color=c=black:s=320x240:r=25:d=6,geq='lum=16+N:cb=128:cr=128'",
      ),
      '-crf',
      '0',
      path('steps.mp4'),
    ]);
    final analysis = await analyzer.analyze(path('steps.mp4'));
    for (final (position, frame) in [(0, 0), (1000, 25), (4000, 100)]) {
      for (final denoise in [0, if (tools.vspipe != null) 30]) {
        final plan =
            builder(
              analysis,
              settings: EnhanceSettings(
                denoise: denoise,
                denoiseQuality: DenoiseQuality.motion,
              ),
            ).previewFramePlan(
              position: Duration(milliseconds: position),
              beforePath: path('before.png'),
              afterPath: path('after.png'),
            );
        await (await runner.run(plan)).done;
        for (final name in ['before.png', if (denoise == 0) 'after.png']) {
          expect(
            (await color(path(name))).first,
            closeTo(16 + frame, 3),
            reason: '$name at $position with noise removal $denoise',
          );
        }
      }
    }
  });

  test('keeps the picture in step with the sound when it starts late and '
      'the noise is removed with motion compensation', () async {
    await ffmpeg([
      '-itsoffset',
      '0.52',
      ...generated(
        "color=c=black:s=320x240:r=25:d=3,"
        "drawbox=c=white:t=fill:enable='gte(t,1)'",
      ),
      ...generated('sine=d=3.52'),
      '-c:a',
      'aac',
      path('late.mkv'),
    ]);
    final output = await export(
      builder(
        await analyzer.analyze(path('late.mkv')),
        settings: const EnhanceSettings(
          denoise: 30,
          denoiseQuality: DenoiseQuality.motion,
        ),
      ),
      'out.mp4',
    );
    expect((await color(output, 1.4)).first, lessThan(60));
    expect((await color(output, 1.64)).first, greaterThan(180));
  }, skip: tools.vspipe == null ? 'needs VapourSynth' : null);

  test('finds a whole blue screen in a stream that begins late', () async {
    await ffmpeg([
      ...generated(
        'testsrc2=s=320x240:r=25:d=14,noise=alls=20:allf=t,'
        "drawbox=c=0x0000fd:t=fill:enable='gte(t,5)*lt(t,9)'",
      ),
      '-c:v',
      'libx264',
      '-g',
      '100',
      '-pix_fmt',
      'yuv420p',
      path('stream.ts'),
    ]);
    final analysis = await analyzer.analyze(path('stream.ts'));
    expect(analysis.info.startTime, greaterThan(const Duration(seconds: 1)));
    final blue = analysis.blueScreens.single;
    expect(blue.start.inMilliseconds, closeTo(5000, 100));
    expect(blue.end.inMilliseconds, closeTo(9000, 100));
  });

  test('finds words on a blue screen but keeps a title', () async {
    // Red words follow a plain blue screen at the end of the tape. A title on
    // the same blue stands alone.
    const blue = 'drawbox=c=0x0000fd:t=fill:enable=';
    const words = 'drawbox=x=120:y=110:w=80:h=14:t=fill:c=';
    await ffmpeg([
      ...generated(
        'testsrc2=s=320x240:r=25:d=30,noise=alls=20:allf=t,'
        "$blue'between(t,8,11.99)+gte(t,24)',"
        "${words}white:enable='between(t,8,11.99)',"
        "${words}red:enable='gte(t,26)'",
      ),
      '-c:v',
      'libx264',
      '-g',
      '50',
      '-pix_fmt',
      'yuv420p',
      path('words.mp4'),
    ]);
    final screen = (await analyzer.analyze(path('words.mp4')))
        .blueScreens
        .single;
    expect(screen.start.inMilliseconds, closeTo(24000, 50));
    expect(screen.end.inMilliseconds, closeTo(30000, 50));
  });

  test('removes the empty space in spite of disturbed frames', () async {
    // The picture fills a corner, except for a tenth of a second inside one
    // of the samples and at one of the key frames.
    await ffmpeg([
      ...generated(
        'testsrc2=s=236x178:r=25:d=120,noise=alls=12:allf=t,'
        'pad=426:240:0:0:black,drawbox=c=gray:t=fill:'
        "enable='between(t,31,31.1)+between(t,60,60.1)'",
      ),
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-g',
      '50',
      '-sc_threshold',
      '0',
      '-pix_fmt',
      'yuv420p',
      path('disturbed.mp4'),
    ]);
    final analysis = await analyzer.analyze(path('disturbed.mp4'));
    expect(analysis.crop, const CropRect(width: 236, height: 178, x: 0, y: 0));
    expect(analysis.areas, isEmpty);
  });

  test('scans a movie with thousands of key frames', () async {
    await ffmpeg([
      ...generated('testsrc2=s=160x120:r=25:d=125,noise=alls=20:allf=t'),
      '-c:v',
      'mjpeg',
      path('intra.avi'),
    ]);
    final analysis = await analyzer.analyze(path('intra.avi'));
    expect(analysis.blueScreens, isEmpty);
    expect(analysis.crop, isNull);
  });

  group('the command line', () {
    late String movie;

    setUp(() async {
      movie = path('movie.mp4');
      await ffmpeg([...generated('testsrc2=s=320x240:r=25:d=2'), movie]);
    });

    test('refuses what it can not do', () async {
      for (final arguments in [
        ['--set', 'denoise=abc'],
        ['--set', 'denoise'],
        ['--set', 'nosuch=1'],
        ['--set', 'codec=h265'],
        ['--set', 'denoise=5000'],
        ['--start', '1.5', '--end', '1'],
        ['--start', '-1'],
        ['--start', '20'],
      ]) {
        expect(
          await runCommandLine([...arguments, movie]),
          64,
          reason: '$arguments',
        );
      }
      expect(directory.listSync(), hasLength(1));
    });

    test('replaces an earlier movie only with a complete one', () async {
      final output = File(path('out.mp4'))..writeAsStringSync('earlier');
      File(path('broken.mp4')).writeAsStringSync('not a movie');
      expect(await runCommandLine(['-o', output.path, path('broken.mp4')]), 65);
      expect(output.readAsStringSync(), 'earlier');

      expect(await runCommandLine(['-o', output.path, movie]), 0);
      expect(output.lengthSync(), greaterThan(1000));
      expect(File(path('out.partial.mp4')).existsSync(), isFalse);
    });

    test('never overwrites the original', () async {
      final link = Link(path('link.mp4'))..createSync(movie);
      final size = File(movie).lengthSync();
      for (final output in [
        link.path,
        if (Platform.isMacOS) path('MOVIE.mp4'),
      ]) {
        expect(await runCommandLine(['-o', output, movie]), 64);
      }
      expect(File(movie).lengthSync(), size);
    }, skip: Platform.isWindows);
  });
}
