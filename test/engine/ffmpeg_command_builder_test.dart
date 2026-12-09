import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_command_builder.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';
import 'package:test/test.dart';

const _tape = VideoAnalysis(
  info: VideoInfo(
    path: 'tape.mov',
    duration: Duration(minutes: 10),
    width: 852,
    height: 480,
    frameRateNumerator: 30,
    frameRateDenominator: 1,
    colorSpace: 'bt709',
    audioCodec: 'aac',
  ),
  crop: CropRect(width: 474, height: 356, x: 0, y: 0),
  duplicateCycle: 6,
);

const _film = VideoAnalysis(
  info: VideoInfo(
    path: 'film.mp4',
    duration: Duration(minutes: 5),
    width: 1440,
    height: 1080,
    frameRateNumerator: 20,
    frameRateDenominator: 1,
  ),
);

FfmpegCommandBuilder _builder(
  VideoAnalysis analysis,
  EnhanceSettings settings, {
  TimeRange range = const TimeRange(),
}) {
  return FfmpegCommandBuilder(
    analysis: analysis,
    settings: settings,
    range: range,
  );
}

String _valueAfter(List<String> arguments, String option) =>
    arguments[arguments.indexOf(option) + 1];

void main() {
  group('geometry', () {
    test('crops to the picture, trims it and restores the cadence', () {
      final geometry = _builder(
        _tape,
        const EnhanceSettings(
          trimBottom: 2.5,
          outputHeight: OutputHeight.h1080,
        ),
      ).geometry;
      expect(
        geometry.crop,
        const CropRect(width: 474, height: 348, x: 0, y: 0),
      );
      expect((geometry.width, geometry.height), (1472, 1080));
      expect(geometry.frameRate, 25);
      expect(geometry.decimateCycle, 6);
    });

    test('keeps the frame as it is when nothing was detected', () {
      final geometry = _builder(_film, const EnhanceSettings()).geometry;
      expect(geometry.crop, isNull);
      expect((geometry.width, geometry.height), (1440, 1080));
      expect(geometry.frameRate, 20);
    });

    test('ignores detected borders when cropping is switched off', () {
      final geometry = _builder(
        _tape,
        const EnhanceSettings(autoCrop: false, removeDuplicateFrames: false),
      ).geometry;
      expect(geometry.crop, isNull);
      expect((geometry.width, geometry.height), (852, 480));
      expect(geometry.frameRate, 30);
    });

    test('turns anamorphic pixels into square pixels', () {
      const analysis = VideoAnalysis(
        info: VideoInfo(
          path: 'dv.avi',
          duration: Duration(minutes: 1),
          width: 720,
          height: 576,
          frameRateNumerator: 25,
          frameRateDenominator: 1,
          sampleAspectRatio: 16 / 15,
        ),
        interlaced: true,
      );
      final builder = _builder(analysis, const EnhanceSettings());
      expect((builder.geometry.width, builder.geometry.height), (768, 576));
      expect(builder.geometry.frameRate, 50);
      expect(
        builder.videoFilterGraph(),
        startsWith('bwdif=mode=send_field:parity=auto:deint=all,'),
      );
      expect(builder.videoFilterGraph(), contains('scale=768:576'));
    });

    test('deinterlacing can be forced and forbidden', () {
      final forced = _builder(
        _film,
        const EnhanceSettings(deinterlace: DeinterlaceMode.on),
      );
      const interlaced = VideoAnalysis(info: _filmInfo, interlaced: true);
      final forbidden = _builder(
        interlaced,
        const EnhanceSettings(deinterlace: DeinterlaceMode.off),
      );
      expect(forced.geometry.frameRate, 40);
      expect(forbidden.geometry.frameRate, 20);
      expect(forbidden.videoFilterGraph(), isNot(contains('bwdif')));
    });
  });

  group('video filter graph', () {
    test('does nothing to the picture with neutral settings', () {
      final builder = _builder(_film, const EnhanceSettings());
      expect(
        builder.videoFilterGraph(),
        'format=yuv420p,setsar=1,format=yuv420p',
      );
    });

    test('runs the stages in pipeline order', () {
      final graph = _builder(
        _tape,
        EnhanceSettings.preset(Medium.film, Strength.strong).copyWith(
          deblock: 30,
          stabilize: 50,
          stabilizeEdges: StabilizeEdges.fill,
          dustRemoval: 50,
          warmth: 10,
          contrast: 10,
        ),
      ).videoFilterGraph();
      final positions = [
        for (final filter in [
          'decimate=',
          'deblock=',
          'crop=',
          'deshake=',
          'deflicker=',
          'tmedian=',
          'grayworld',
          'atadenoise=',
          'nlmeans=',
          'chromanr=',
          'normalize=',
          'colortemperature=',
          'eq=',
          'unsharp=',
          'scale=',
          'cas=',
          'noise=c0s',
        ])
          graph.indexOf(filter),
      ];
      expect(positions, everyElement(isNonNegative));
      expect(positions, [...positions]..sort());
    });

    test('mixes the original texture back into the denoised picture', () {
      final graph = _builder(
        _film,
        const EnhanceSettings(denoise: 50, keepTexture: 30),
      ).videoFilterGraph();
      expect(
        graph,
        contains('[tx_o][tx_d]blend=all_mode=normal:all_opacity=0.3'),
      );
    });

    test('picks the denoiser by quality', () {
      String graph(DenoiseQuality quality) => _builder(
        _film,
        EnhanceSettings(denoise: 50, denoiseQuality: quality),
      ).videoFilterGraph();
      expect(graph(DenoiseQuality.fast), contains('hqdn3d=4:3:6:4.5'));
      expect(graph(DenoiseQuality.fast), isNot(contains('atadenoise')));
      expect(graph(DenoiseQuality.balanced), contains('atadenoise'));
      expect(graph(DenoiseQuality.balanced), contains('hqdn3d'));
      expect(graph(DenoiseQuality.best), contains('nlmeans=s=3:p=5:r=7'));
    });

    test('converts untagged standard definition colors when upscaling', () {
      const analysis = VideoAnalysis(
        info: VideoInfo(
          path: 'tape.avi',
          duration: Duration(minutes: 1),
          width: 640,
          height: 480,
          frameRateNumerator: 25,
          frameRateDenominator: 1,
        ),
      );
      final builder = _builder(
        analysis,
        const EnhanceSettings(outputHeight: OutputHeight.h1080),
      );
      expect(
        builder.videoFilterGraph(),
        contains('in_color_matrix=bt601:out_color_matrix=bt709'),
      );
      expect(
        _valueAfter(
          builder.exportPlan('out.mp4').steps.single.arguments,
          '-colorspace',
        ),
        'bt709',
      );
    });

    test('sizes the grain layer like the output', () {
      final graph = _builder(
        _tape,
        const EnhanceSettings(grain: 20, outputHeight: OutputHeight.h720),
      ).videoFilterGraph();
      expect(graph, contains('color=c=black:s=958x720:r=25/1'));
      expect(graph, contains('noise=c0s=14:c0f=t+u'));
    });
  });

  group('export arguments', () {
    test('map video, sound and metadata into the output', () {
      final arguments = _builder(
        _tape,
        EnhanceSettings.preset(Medium.vhs, Strength.balanced),
      ).exportPlan('out.mp4').steps.last.arguments;
      expect(_valueAfter(arguments, '-i'), 'tape.mov');
      expect(_valueAfter(arguments, '-filter_complex'), startsWith('[0:v:0]'));
      expect(_valueAfter(arguments, '-filter_complex'), endsWith('[vout]'));
      expect(_valueAfter(arguments, '-c:v'), 'libx264');
      expect(_valueAfter(arguments, '-crf'), '21');
      expect(
        _valueAfter(arguments, '-af'),
        'highpass=f=80:poles=2,afftdn=nr=16.0:nf=-37.6:nt=w,'
        'bandreject=f=15625:width_type=q:w=30',
      );
      expect(_valueAfter(arguments, '-c:a'), 'aac');
      expect(_valueAfter(arguments, '-map_metadata'), '0');
      expect(arguments.last, 'out.mp4');
      expect(arguments, isNot(contains('-ss')));
    });

    test('copy the sound when it is left untouched', () {
      final arguments = _builder(
        _tape,
        const EnhanceSettings(),
      ).exportPlan('out.mp4').steps.single.arguments;
      expect(_valueAfter(arguments, '-c:a'), 'copy');
      expect(arguments, isNot(contains('-af')));
    });

    test('leave out sound when the movie is silent', () {
      final arguments = _builder(
        _film,
        const EnhanceSettings(hissReduction: 50, loudness: Loudness.match),
      ).exportPlan('out.mp4').steps.single.arguments;
      expect(arguments, contains('-an'));
      expect(arguments, isNot(contains('-af')));
    });

    test('limit the input to the selected range', () {
      final builder = _builder(
        _tape,
        const EnhanceSettings(),
        range: const TimeRange(
          start: Duration(seconds: 90),
          end: Duration(seconds: 120),
        ),
      );
      final arguments = builder.exportPlan('out.mp4').steps.single.arguments;
      expect(_valueAfter(arguments, '-ss'), '90.000');
      expect(_valueAfter(arguments, '-t'), '30.000');
      expect(arguments.indexOf('-ss'), lessThan(arguments.indexOf('-i')));
      expect(builder.outputDuration, const Duration(seconds: 30));
    });

    test('select the encoder for each format', () {
      String encoder(VideoCodec codec) => _valueAfter(
        _builder(
          _film,
          EnhanceSettings(codec: codec),
        ).exportPlan('out').steps.single.arguments,
        '-c:v',
      );
      expect(encoder(VideoCodec.h264), 'libx264');
      expect(encoder(VideoCodec.hevc), 'libx265');
      expect(encoder(VideoCodec.h264Hardware), 'h264_videotoolbox');
      expect(encoder(VideoCodec.hevcHardware), 'hevc_videotoolbox');
      expect(encoder(VideoCodec.proRes), 'prores_ks');
      expect(
        _builder(
          _film,
          const EnhanceSettings(codec: VideoCodec.proRes),
        ).videoFilterGraph(),
        endsWith('format=yuv422p10le'),
      );
    });

    test('map quality to the rate factor', () {
      String factor(int quality) => _valueAfter(
        _builder(
          _film,
          EnhanceSettings(quality: quality),
        ).exportPlan('o').steps.single.arguments,
        '-crf',
      );
      expect(factor(100), '12');
      expect(factor(50), '21');
      expect(factor(0), '30');
    });
  });

  group('preview arguments', () {
    test('render one frame untouched and enhanced at the same size', () {
      final arguments =
          _builder(_tape, EnhanceSettings.preset(Medium.vhs, Strength.gentle))
              .previewFramePlan(
                position: const Duration(seconds: 60),
                beforePath: 'before.png',
                afterPath: 'after.png',
              )
              .steps
              .single
              .arguments;
      final graph = _valueAfter(arguments, '-filter_complex');
      expect(_valueAfter(arguments, '-ss'), '59.500');
      expect(arguments.where((argument) => argument == '-t'), hasLength(1));
      expect(graph, contains('split[pv_b][pv_a]'));
      expect(graph, contains('scale=1016:720:flags=bicubic'));
      expect(graph, contains('scale=1016:720:flags=lanczos'));
      expect(arguments, containsAllInOrder(['[before]', 'before.png']));
      expect(arguments, containsAllInOrder(['[after]', 'after.png']));
      expect(arguments, contains('-an'));
    });

    test('render a side by side clip that is capped at 1080 lines', () {
      final arguments =
          _builder(
                _film,
                const EnhanceSettings(outputHeight: OutputHeight.h2160),
              )
              .previewClipPlan(
                position: const Duration(seconds: 10),
                length: const Duration(seconds: 5),
                outputPath: 'clip.mp4',
              )
              .steps
              .single
              .arguments;
      final graph = _valueAfter(arguments, '-filter_complex');
      expect('scale=-2:1080'.allMatches(graph), hasLength(2));
      expect(graph, endsWith('[pv_l][pv_r]hstack=inputs=2[vout]'));
      expect(_valueAfter(arguments, '-t'), '5.000');
      expect(_valueAfter(arguments, '-preset'), 'ultrafast');
    });

    test('encode a clip that is kept more compactly', () {
      final arguments =
          FfmpegCommandBuilder(
                analysis: const VideoAnalysis(info: _filmInfo),
                settings: const EnhanceSettings(),
              )
              .previewClipPlan(
                position: Duration.zero,
                length: const Duration(seconds: 5),
                outputPath: 'clip.mp4',
                disposable: false,
              )
              .steps
              .single
              .arguments;
      expect(_valueAfter(arguments, '-preset'), 'medium');
      expect(_valueAfter(arguments, '-crf'), '20');
    });
  });

  group('stabilization', () {
    String filter(EnhanceSettings settings) {
      final graph = _builder(_film, settings).videoFilterGraph();
      return graph.substring(
        graph.indexOf('deshake='),
        graph.indexOf(',setsar'),
      );
    }

    test('picks the two pass stabilizer when ffmpeg has it', () {
      expect(
        Stabilizer.available({'vidstabdetect', 'vidstabtransform', 'crop'}),
        Stabilizer.vidStab,
      );
      expect(Stabilizer.available({'deshake'}), Stabilizer.deshake);
    });

    test('handles the moving edges of the single pass stabilizer', () {
      expect(
        filter(const EnhanceSettings(stabilize: 40)),
        'deshake=rx=16:ry=16:edge=mirror,'
        'crop=1368:1024:36:28,scale=1440:1080:flags=lanczos',
      );
      expect(
        filter(
          const EnhanceSettings(
            stabilize: 40,
            stabilizeEdges: StabilizeEdges.fill,
          ),
        ),
        'deshake=rx=16:ry=16:edge=mirror',
      );
      expect(
        filter(
          const EnhanceSettings(
            stabilize: 100,
            stabilizeEdges: StabilizeEdges.black,
          ),
        ),
        'deshake=rx=32:ry=32:edge=blank',
      );
    });

    test('keeps the frame size for every edge handling', () {
      for (final stabilizer in Stabilizer.values) {
        for (final edges in StabilizeEdges.values) {
          final geometry = FfmpegCommandBuilder(
            analysis: _tape,
            settings: EnhanceSettings(stabilize: 60, stabilizeEdges: edges),
            stabilizer: stabilizer,
          ).geometry;
          expect(geometry.crop, _tape.crop);
          expect((geometry.width, geometry.height), (474, 356));
        }
      }
    });

    test('measures the camera motion in a pass of its own', () {
      final plan = FfmpegCommandBuilder(
        analysis: _tape,
        settings: const EnhanceSettings(stabilize: 40, trimBottom: 6),
        stabilizer: Stabilizer.vidStab,
        temporaryDirectory: '/work',
        range: const TimeRange(
          start: Duration(seconds: 90),
          end: Duration(seconds: 120),
        ),
      ).exportPlan('out.mp4');
      final [analysis, enhance] = plan.steps;
      final motionFile = plan.temporaryFiles.single;
      expect(motionFile, matches(RegExp(r'^/work/motion_\d+_\d+\.trf$')));

      expect(analysis.label, FfmpegCommandBuilder.analyzingLabel);
      expect(analysis.duration, const Duration(seconds: 30));
      expect(
        _valueAfter(analysis.arguments, '-filter_complex'),
        '[0:v:0]decimate=cycle=6,format=yuv420p,crop=474:336:0:0,'
        'vidstabdetect=shakiness=5:accuracy=5:stepsize=12:mincontrast=0.2'
        ':result=$motionFile',
      );
      expect(analysis.arguments, containsAllInOrder(['-f', 'null', '-']));

      expect(enhance.label, FfmpegCommandBuilder.enhancingLabel);
      expect(enhance.arguments.last, 'out.mp4');
      expect(
        _valueAfter(enhance.arguments, '-filter_complex'),
        contains(
          'crop=474:336:0:0,vidstabtransform=input=$motionFile'
          ':smoothing=50:optzoom=0:zoom=5:maxshift=6:crop=keep:interpol=bicubic,',
        ),
      );
      for (final step in plan.steps) {
        expect(_valueAfter(step.arguments, '-ss'), '90.000');
        expect(_valueAfter(step.arguments, '-t'), '30.000');
      }
    });

    test('maps the edge handling and the frame rate to libvidstab', () {
      String transform(VideoAnalysis analysis, EnhanceSettings settings) {
        final graph = FfmpegCommandBuilder(
          analysis: analysis,
          settings: settings,
          stabilizer: Stabilizer.vidStab,
        ).videoFilterGraph('motion.trf');
        final start = graph.indexOf('vidstabtransform=');
        return graph.substring(start, graph.indexOf(',', start));
      }

      expect(
        transform(_film, const EnhanceSettings(stabilize: 40)),
        'vidstabtransform=input=motion.trf:smoothing=40'
        ':optzoom=0:zoom=5:maxshift=21:crop=keep:interpol=bicubic',
      );
      expect(
        transform(
          _tape,
          const EnhanceSettings(
            stabilize: 40,
            stabilizeEdges: StabilizeEdges.fill,
          ),
        ),
        'vidstabtransform=input=motion.trf:smoothing=50'
        ':optzoom=0:crop=keep:interpol=bicubic',
      );
      expect(
        transform(
          _film,
          const EnhanceSettings(
            stabilize: 100,
            stabilizeEdges: StabilizeEdges.black,
          ),
        ),
        'vidstabtransform=input=motion.trf:smoothing=100'
        ':optzoom=0:crop=black:interpol=bicubic',
      );
    });

    test('runs in a single pass when stabilization is off', () {
      final plan = FfmpegCommandBuilder(
        analysis: _film,
        settings: const EnhanceSettings(),
        stabilizer: Stabilizer.vidStab,
      ).exportPlan('out.mp4');
      expect(plan.steps, hasLength(1));
      expect(plan.temporaryFiles, isEmpty);
    });

    test('gives a still preview enough movie to smooth the camera path', () {
      final plan =
          FfmpegCommandBuilder(
            analysis: _film,
            settings: const EnhanceSettings(stabilize: 20),
            stabilizer: Stabilizer.vidStab,
          ).previewFramePlan(
            position: const Duration(seconds: 60),
            beforePath: 'before.png',
            afterPath: 'after.png',
          );
      final [analysis, render] = plan.steps;
      for (final step in plan.steps) {
        expect(_valueAfter(step.arguments, '-ss'), '59.000');
        expect(_valueAfter(step.arguments, '-t'), '2.300');
      }
      expect(analysis.duration, const Duration(milliseconds: 2300));
      final graph = _valueAfter(render.arguments, '-filter_complex');
      expect(graph, contains('[pv_b]trim=end=1.300,scale='));
      expect(
        graph,
        contains('interpol=bicubic,trim=start=0.500:end=1.300,setsar=1'),
      );
    });

    test('caps the movie a still preview looks at', () {
      final plan =
          FfmpegCommandBuilder(
            analysis: _film,
            settings: const EnhanceSettings(stabilize: 100),
            stabilizer: Stabilizer.vidStab,
          ).previewFramePlan(
            position: const Duration(seconds: 60),
            beforePath: 'before.png',
            afterPath: 'after.png',
          );
      expect(_valueAfter(plan.steps.first.arguments, '-ss'), '58.750');
      expect(_valueAfter(plan.steps.first.arguments, '-t'), '2.800');
    });

    test('drops the lead in of a preview clip after stabilizing', () {
      final plan =
          FfmpegCommandBuilder(
            analysis: _film,
            settings: const EnhanceSettings(stabilize: 20),
            stabilizer: Stabilizer.vidStab,
          ).previewClipPlan(
            position: const Duration(seconds: 10),
            length: const Duration(seconds: 5),
            outputPath: 'clip.mp4',
          );
      final [analysis, render] = plan.steps;
      expect(analysis.duration, const Duration(seconds: 6));
      expect(render.duration, const Duration(seconds: 5));
      expect(_valueAfter(render.arguments, '-ss'), '9.000');
      expect(_valueAfter(render.arguments, '-t'), '6.000');
      expect(
        render.arguments,
        containsAllInOrder(['-ss', '1.000', '-movflags', '+faststart']),
      );
    });

    test('escapes paths for the filter graph', () {
      expect(
        FfmpegCommandBuilder.filterValue("/tmp/it's: a[1],b;c"),
        r"/tmp/it\\\'s\\: a\[1\]\,b\;c",
      );
      expect(
        FfmpegCommandBuilder.filterValue('/plain/path.trf'),
        '/plain/path.trf',
      );
    });
  });
}

const _filmInfo = VideoInfo(
  path: 'film.mp4',
  duration: Duration(minutes: 5),
  width: 1440,
  height: 1080,
  frameRateNumerator: 20,
  frameRateDenominator: 1,
);
