import 'dart:io';
import 'dart:math' as math;

import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_plan.dart';
import 'package:open_video_enhancer/src/engine/sound_cleanup.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';
import 'package:path/path.dart' as p;

/// The filters that steady a shaky picture.
enum Stabilizer {
  /// Two passes with libvidstab: the first measures the camera motion of the
  /// whole clip, the second smooths the camera path it found.
  vidStab,

  /// A single pass with `deshake`, which only sees the frames before the
  /// current one and is easily misled by grain and noise.
  deshake;

  /// The best stabilizer that an ffmpeg with [filters] offers.
  static Stabilizer available(Set<String> filters) =>
      filters.containsAll(const {'vidstabdetect', 'vidstabtransform'})
      ? vidStab
      : deshake;
}

/// The size and frame rate of the enhanced movie.
class OutputGeometry {
  const OutputGeometry({
    required this.crop,
    required this.width,
    required this.height,
    required this.frameRateNumerator,
    required this.frameRateDenominator,
    required this.deinterlace,
    required this.decimateCycle,
  });

  /// The part of the source frame that is kept, null when all of it is.
  final CropRect? crop;
  final int width;
  final int height;
  final int frameRateNumerator;
  final int frameRateDenominator;
  final bool deinterlace;
  final int? decimateCycle;

  double get frameRate => frameRateNumerator / frameRateDenominator;
}

/// Translates [EnhanceSettings] into ffmpeg arguments.
///
/// The video pipeline runs in this order: restore the original frame cadence,
/// remove compression blocks, crop, stabilize, deflicker, remove dust,
/// balance white, denoise, correct color, scale, sharpen and finally add
/// grain. Stabilizing comes before every filter that compares neighboring
/// frames, so that those filters see the same spot at the same place.
class FfmpegCommandBuilder {
  FfmpegCommandBuilder({
    required this.analysis,
    required this.settings,
    this.range = const TimeRange(),
    this.stabilizer = Stabilizer.deshake,
    String? temporaryDirectory,
  }) : temporaryDirectory = temporaryDirectory ?? Directory.systemTemp.path;

  final VideoAnalysis analysis;
  final EnhanceSettings settings;
  final TimeRange range;
  final Stabilizer stabilizer;

  /// Where steps of a plan leave files for the steps after them.
  final String temporaryDirectory;

  static const analyzingLabel = 'Analyzing camera motion';
  static const enhancingLabel = 'Enhancing';
  static const previewLabel = 'Rendering the preview';

  /// The longest stretch of movie before and after a previewed spot that the
  /// two pass stabilizer looks at, which keeps a still preview quick.
  static const stabilizerContext = Duration(milliseconds: 1250);

  static var _serial = 0;

  static const _workingFormat = 'yuv420p';
  static const _copyableAudioCodecs = {'aac', 'alac', 'mp3', 'ac3'};

  VideoInfo get _info => analysis.info;

  late final OutputGeometry geometry = _computeGeometry();

  /// The sound filters for these settings and the measured sound.
  late final SoundCleanup soundCleanup = SoundCleanup(
    settings: settings,
    info: _info,
    sound: analysis.sound,
  );

  /// The length of the exported movie.
  Duration get outputDuration => range.lengthWithin(_info.duration);

  /// Whether the plans of this builder measure the camera motion in a pass
  /// of their own.
  bool get analyzesMotion =>
      settings.stabilize > 0 && stabilizer == Stabilizer.vidStab;

  /// The complete video filter graph, from the decoded frame to the encoder.
  /// [motionFile] is where the first pass of the two pass stabilizer wrote
  /// the camera motion.
  String videoFilterGraph([String? motionFile]) =>
      '${_timingChain()},${_enhanceChain(_outputFormat, motionFile)}';

  /// Escapes [value] for use as an option value inside a filter graph, which
  /// is parsed twice: once as the graph and once as the options of a filter.
  static String filterValue(String value) => value
      .replaceAllMapped(RegExp(r"[\\':]"), (match) => '\\${match[0]}')
      .replaceAllMapped(RegExp(r"[\\'\[\],;]"), (match) => '\\${match[0]}');

  FfmpegPlan exportPlan(String outputPath) {
    final input = _inputArguments(
      start: range.start,
      length: range.isEmpty ? null : outputDuration,
    );
    return _plan(
      input: input,
      analyzedLength: outputDuration,
      sound: (input: input, length: outputDuration),
      label: enhancingLabel,
      duration: outputDuration,
      arguments: (motionFile, values) =>
          _exportArguments(input, outputPath, motionFile, values),
    );
  }

  List<String> _exportArguments(
    List<String> input,
    String outputPath,
    String? motionFile,
    PlanValues values,
  ) {
    return [
      ..._globalArguments,
      ...input,
      '-filter_complex',
      '[0:v:0]${videoFilterGraph(motionFile)}[vout]',
      '-map',
      '[vout]',
      ..._videoEncoderArguments,
      ..._audioArguments(values, alwaysEncode: false),
      '-map_metadata',
      '0',
      '-movflags',
      '+faststart',
      '-progress',
      'pipe:1',
      '-nostats',
      outputPath,
    ];
  }

  /// Renders the frame at [position] twice, untouched and enhanced, at the
  /// same size so that the two pictures can be laid over each other.
  FfmpegPlan previewFramePlan({
    required Duration position,
    required String beforePath,
    required String afterPath,
  }) {
    const filterLeadIn = Duration(milliseconds: 500);
    const leadOut = Duration(milliseconds: 300);
    final context = _previewContext;
    final leadIn = context > filterLeadIn ? context : filterLeadIn;
    final start = position > leadIn ? position - leadIn : Duration.zero;
    final shown = position - start + leadOut;
    final length = shown + context;
    final input = _inputArguments(start: start, length: length);
    final filtered = position - filterLeadIn - start;
    final window = context > Duration.zero
        ? (from: filtered > Duration.zero ? filtered : Duration.zero, to: shown)
        : null;
    return _plan(
      input: input,
      analyzedLength: length,
      label: previewLabel,
      duration: length,
      arguments: (motionFile, values) => [
        ..._globalArguments,
        ...input,
        '-an',
        '-filter_complex',
        '[0:v:0]${_timingChain()},split[pv_b][pv_a];'
            '[pv_b]${[if (window != null) 'trim=end=${_seconds(window.to)}', _beforeChain()].join(',')}[before];'
            '[pv_a]${_enhanceChain(_workingFormat, motionFile, window)}[after]',
        for (final (label, path) in [
          ('before', beforePath),
          ('after', afterPath),
        ]) ...[
          '-map',
          '[$label]',
          '-update',
          '1',
          '-compression_level',
          '1',
          path,
        ],
      ],
    );
  }

  /// Renders a short clip with the untouched picture in the left half and the
  /// enhanced picture in the right half, including the enhanced sound.
  ///
  /// A [disposable] clip is encoded as fast as possible at a high bit rate,
  /// which suits a clip that is played once and then deleted.
  FfmpegPlan previewClipPlan({
    required Duration position,
    required Duration length,
    required String outputPath,
    bool disposable = true,
  }) {
    final context = _previewContext;
    final leadIn = position > context ? context : position;
    final input = _inputArguments(
      start: position - leadIn,
      length: length + leadIn,
    );
    return _plan(
      input: input,
      analyzedLength: length + leadIn,
      sound: (
        input: _inputArguments(start: position, length: length),
        length: length,
      ),
      label: previewLabel,
      duration: length,
      arguments: (motionFile, values) => _previewClipArguments(
        input: input,
        leadIn: leadIn,
        outputPath: outputPath,
        disposable: disposable,
        motionFile: motionFile,
        values: values,
      ),
    );
  }

  List<String> _previewClipArguments({
    required List<String> input,
    required Duration leadIn,
    required String outputPath,
    required bool disposable,
    required String? motionFile,
    required PlanValues values,
  }) {
    final cap = geometry.height > 1080 ? ',scale=-2:1080:flags=bicubic' : '';
    return [
      ..._globalArguments,
      ...input,
      '-filter_complex',
      '[0:v:0]${_timingChain()},split[pv_b][pv_a];'
          '[pv_b]${_beforeChain()}$cap[pv_l];'
          '[pv_a]${_enhanceChain(_workingFormat, motionFile)}$cap[pv_r];'
          '[pv_l][pv_r]hstack=inputs=2[vout]',
      '-map',
      '[vout]',
      '-c:v',
      'libx264',
      '-preset',
      disposable ? 'ultrafast' : 'medium',
      '-crf',
      disposable ? '14' : '20',
      '-pix_fmt',
      _workingFormat,
      ..._audioArguments(values, alwaysEncode: true),
      if (leadIn > Duration.zero) ...['-ss', _seconds(leadIn)],
      '-movflags',
      '+faststart',
      '-progress',
      'pipe:1',
      '-nostats',
      outputPath,
    ];
  }

  List<String> get _globalArguments => const ['-hide_banner', '-y', '-nostdin'];

  /// How much movie around a previewed spot the stabilizer needs to find the
  /// camera path there.
  Duration get _previewContext {
    if (!analyzesMotion) {
      return Duration.zero;
    }
    final smoothing = Duration(microseconds: (_smoothingSeconds * 1e6).round());
    return smoothing < stabilizerContext ? smoothing : stabilizerContext;
  }

  /// Makes a plan whose last step has the [arguments] made from the motion
  /// file and the values of the steps before it.
  ///
  /// A pass that measures the camera motion comes first when the stabilizer
  /// needs one. It reads the same [input] and restores the same cadence and
  /// crop, so that it sees exactly the frames the last step sees. When the
  /// plan writes [sound], passes that sample the noise and measure the
  /// loudness of the cleaned sound of that part come next.
  FfmpegPlan _plan({
    required List<String> input,
    required Duration analyzedLength,
    required String label,
    required Duration duration,
    required List<String> Function(String? motionFile, PlanValues values)
    arguments,
    ({List<String> input, Duration length})? sound,
  }) {
    final motionFile = analyzesMotion
        ? p.join(temporaryDirectory, 'motion_${pid}_${++_serial}.trf')
        : null;
    final cleanup = soundCleanup;
    return FfmpegPlan(
      [
        if (motionFile != null)
          FfmpegStep(
            label: analyzingLabel,
            duration: analyzedLength,
            weight: 0.1,
            arguments: [
              ..._globalArguments,
              ...input,
              '-an',
              '-filter_complex',
              '[0:v:0]${[_timingChain(), if (geometry.crop case final crop?) 'crop=$crop', _motionDetectFilter(motionFile)].join(',')}',
              '-f',
              'null',
              '-progress',
              'pipe:1',
              '-nostats',
              '-',
            ],
          ),
        if (sound != null && cleanup.samplesProfile) cleanup.profileStep(),
        if (sound != null && cleanup.measuresLoudness)
          cleanup.loudnessStep(sound.input, sound.length),
        FfmpegStep.dependent(
          label: label,
          duration: duration,
          arguments: (values) => arguments(motionFile, values),
        ),
      ],
      temporaryFiles: [?motionFile],
    );
  }

  List<String> _inputArguments({Duration? start, Duration? length}) => [
    if (start != null && start > Duration.zero) ...['-ss', _seconds(start)],
    if (length != null) ...['-t', _seconds(length)],
    '-i',
    _info.path,
  ];

  String get _outputFormat =>
      settings.codec == VideoCodec.proRes ? 'yuv422p10le' : _workingFormat;

  List<String> get _videoEncoderArguments {
    final crf = (30 - settings.quality * 0.18).round();
    final hardwareQuality = (35 + settings.quality * 0.5).round();
    final preset = switch (settings.speed) {
      .fast => 'veryfast',
      .balanced => 'medium',
      .slow => 'slow',
    };
    return [
      ...switch (settings.codec) {
        .h264 => [
          '-c:v',
          'libx264',
          '-preset',
          preset,
          '-crf',
          '$crf',
          '-tune',
          'film',
          '-profile:v',
          'high',
        ],
        .hevc => [
          '-c:v',
          'libx265',
          '-preset',
          preset,
          '-crf',
          '${crf + 3}',
          '-tag:v',
          'hvc1',
          '-x265-params',
          'log-level=error',
        ],
        .h264Hardware => [
          '-c:v',
          'h264_videotoolbox',
          '-q:v',
          '$hardwareQuality',
          '-profile:v',
          'high',
          '-allow_sw',
          '1',
        ],
        .hevcHardware => [
          '-c:v',
          'hevc_videotoolbox',
          '-q:v',
          '$hardwareQuality',
          '-tag:v',
          'hvc1',
          '-allow_sw',
          '1',
        ],
        .proRes => ['-c:v', 'prores_ks', '-profile:v', '3', '-vendor', 'apl0'],
      },
      if (_outputMatrix == 'bt709') ...[
        '-colorspace',
        'bt709',
        '-color_primaries',
        'bt709',
        '-color_trc',
        'bt709',
      ],
    ];
  }

  List<String> _audioArguments(
    PlanValues values, {
    required bool alwaysEncode,
  }) {
    if (!_info.hasAudio) {
      return const ['-an'];
    }
    final filters = soundCleanup.chain(values);
    final canCopy =
        !alwaysEncode &&
        !soundCleanup.isActive &&
        _copyableAudioCodecs.contains(_info.audioCodec);
    return [
      '-map',
      '0:a:0',
      if (filters != null) ...['-af', filters],
      if (canCopy) ...[
        '-c:a',
        'copy',
      ] else ...[
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        '-ar',
        '48000',
      ],
    ];
  }

  OutputGeometry _computeGeometry() {
    final detected = settings.autoCrop ? analysis.crop : null;
    final base = detected ?? _info.fullFrame;
    final left = _even(base.width * settings.trimLeft / 100);
    final top = _even(base.height * settings.trimTop / 100);
    final right = _even(base.width * settings.trimRight / 100);
    final bottom = _even(base.height * settings.trimBottom / 100);
    final picture = CropRect(
      x: base.x + left,
      y: base.y + top,
      width: math.max(16, _even((base.width - left - right).toDouble())),
      height: math.max(16, _even((base.height - top - bottom).toDouble())),
    );

    final deinterlace = switch (settings.deinterlace) {
      .auto => analysis.interlaced,
      .on => true,
      .off => false,
    };
    final cycle = settings.removeDuplicateFrames
        ? analysis.duplicateCycle
        : null;
    var numerator = _info.frameRateNumerator * (deinterlace ? 2 : 1);
    var denominator = _info.frameRateDenominator;
    if (cycle != null) {
      numerator *= cycle - 1;
      denominator *= cycle;
    }
    final divisor = numerator.gcd(denominator);

    final height = settings.outputHeight.pixels ?? picture.height;
    final width = _even(
      picture.width * _info.sampleAspectRatio * height / picture.height,
      round: true,
    );
    return OutputGeometry(
      crop: picture == _info.fullFrame ? null : picture,
      width: width,
      height: height,
      frameRateNumerator: numerator ~/ divisor,
      frameRateDenominator: denominator ~/ divisor,
      deinterlace: deinterlace,
      decimateCycle: cycle,
    );
  }

  String get _inputMatrix {
    final tagged = _info.colorSpace;
    if (tagged != null) {
      return switch (tagged) {
        'bt709' => 'bt709',
        'smpte170m' || 'bt470bg' => 'bt601',
        _ => tagged,
      };
    }
    return _info.height < 720 ? 'bt601' : 'bt709';
  }

  String get _outputMatrix => geometry.height >= 720 ? 'bt709' : _inputMatrix;

  /// Brings back the cadence the movie was recorded with. Shared by the
  /// untouched and the enhanced branch of a preview so that they stay in
  /// step.
  String _timingChain() => [
    if (geometry.deinterlace) 'bwdif=mode=send_field:parity=auto:deint=all',
    if (geometry.decimateCycle case final cycle?) 'decimate=cycle=$cycle',
    'format=$_workingFormat',
  ].join(',');

  String _beforeChain() => [
    if (geometry.crop case final crop?) 'crop=$crop',
    'scale=${geometry.width}:${geometry.height}:flags=bicubic',
    'setsar=1',
    'format=$_workingFormat',
  ].join(',');

  /// The enhancing filters. A [window] keeps only the frames inside it once
  /// the picture is stabilized, which spares the slow filters after the
  /// stabilizer the frames it only needed to find the camera path.
  String _enhanceChain(
    String pixelFormat, [
    String? motionFile,
    ({Duration from, Duration to})? window,
  ]) {
    final picture = geometry.crop ?? _info.fullFrame;
    final needsScale =
        picture.width != geometry.width ||
        picture.height != geometry.height ||
        _inputMatrix != _outputMatrix;
    return [
      if (settings.deblock > 0) _deblockFilter(_unit(settings.deblock)),
      if (geometry.crop case final crop?) 'crop=$crop',
      if (settings.stabilize > 0)
        _stabilizeFilter(_unit(settings.stabilize), picture, motionFile),
      if (window != null)
        'trim=start=${_seconds(window.from)}:end=${_seconds(window.to)}',
      if (settings.deflicker) 'deflicker=size=5:mode=am',
      if (settings.dustRemoval > 0)
        _dustRemovalGraph(_unit(settings.dustRemoval)),
      if (settings.autoWhiteBalance > 0)
        _whiteBalanceGraph(_unit(settings.autoWhiteBalance)),
      ?_denoiseGraph(),
      ..._colorFilters(),
      if (settings.clarity > 0)
        _clarityFilter(_unit(settings.clarity), picture.height),
      if (needsScale)
        'scale=${geometry.width}:${geometry.height}'
            ':flags=lanczos+accurate_rnd+full_chroma_int'
            '${_inputMatrix == _outputMatrix ? '' : ':in_color_matrix=$_inputMatrix:out_color_matrix=$_outputMatrix'}',
      if (settings.sharpen > 0)
        'cas=strength=${_number(0.9 * _unit(settings.sharpen))}:planes=1',
      if (settings.grain > 0) _grainGraph(_unit(settings.grain)),
      'setsar=1',
      'format=$pixelFormat',
    ].join(',');
  }

  String _deblockFilter(double amount) {
    final edge = _number(0.04 + 0.2 * amount);
    final detail = _number(0.02 + 0.1 * amount);
    return 'deblock=filter=${amount > 0.5 ? 'strong' : 'weak'}:block=8'
        ':alpha=$edge:beta=$detail:gamma=$detail:delta=$detail';
  }

  /// How many seconds of camera path on each side of a frame the two pass
  /// stabilizer averages.
  double get _smoothingSeconds => 5 * _unit(settings.stabilize);

  /// How far the picture is enlarged to hide the moving edges. A fixed zoom
  /// keeps a preview identical to the export, unlike a zoom that is fitted to
  /// whatever stretch of movie is being processed.
  double get _zoomPercent => 1 + 10 * _unit(settings.stabilize);

  String _motionDetectFilter(String motionFile) =>
      'vidstabdetect=shakiness=5:accuracy=5:stepsize=12:mincontrast=0.2'
      ':result=${filterValue(motionFile)}';

  String _stabilizeFilter(
    double amount,
    CropRect picture,
    String? motionFile,
  ) => switch (stabilizer) {
    .vidStab => _vidStabTransformFilter(
      motionFile ?? 'transforms.trf',
      picture,
    ),
    .deshake => _deshakeFilter(amount, picture),
  };

  /// Smooths the camera path over a time window that grows with the amount,
  /// so that the same amount steadies 20 and 25 frames per second material
  /// alike.
  ///
  /// With "Zoom in" the picture never moves further than the zoom hides, so
  /// that a pan the smoothing lags behind cannot expose the edges.
  String _vidStabTransformFilter(String motionFile, CropRect picture) {
    final smoothing = math.max(
      1,
      (_smoothingSeconds * geometry.frameRate).round(),
    );
    final edges = switch (settings.stabilizeEdges) {
      .zoom =>
        'optzoom=0:zoom=${_number(_zoomPercent)}'
            ':maxshift=${_hiddenShift(picture)}:crop=keep',
      .fill => 'optzoom=0:crop=keep',
      .black => 'optzoom=0:crop=black',
    };
    return 'vidstabtransform=input=${filterValue(motionFile)}'
        ':smoothing=$smoothing:$edges:interpol=bicubic';
  }

  int _hiddenShift(CropRect picture) {
    final hidden = (1 - 1 / (1 + _zoomPercent / 100)) / 2;
    final shortSide = math.min(picture.width, picture.height);
    return math.max(1, (shortSide * hidden * 0.85).floor());
  }

  /// `deshake` follows at most [reach] pixels of motion from one frame to
  /// the next. A small reach measured best on old footage, because a large
  /// one mostly adds false matches in grain and noise.
  String _deshakeFilter(double amount, CropRect picture) {
    final reach = amount > 0.75 ? 32 : 16;
    final edge = settings.stabilizeEdges == .black ? 'blank' : 'mirror';
    final deshake = 'deshake=rx=$reach:ry=$reach:edge=$edge';
    if (settings.stabilizeEdges != .zoom) {
      return deshake;
    }
    final margin = _zoomPercent / 200;
    final left = _even(picture.width * margin, round: true);
    final top = _even(picture.height * margin, round: true);
    return '$deshake,'
        'crop=${picture.width - 2 * left}:${picture.height - 2 * top}:$left:$top,'
        'scale=${picture.width}:${picture.height}:flags=lanczos';
  }

  /// Replaces pixels that differ strongly from both the previous and the next
  /// frame, which is what dust and scratches on single film frames look like.
  ///
  /// `tmedian` stamps the median of three frames with the time of the first
  /// one. Repeating the first and the last frame moves every median back onto
  /// its middle frame and keeps the number of frames unchanged.
  String _dustRemovalGraph(double amount) {
    final threshold = (48 - 36 * amount).round();
    return 'split[du_c][du_s];'
        '[du_s]tpad=start=1:start_mode=clone:stop=1:stop_mode=clone,'
        'tmedian=radius=1[du_m];'
        '[du_c][du_m]maskedthreshold=threshold=$threshold';
  }

  String? _denoiseGraph() {
    final amount = _unit(settings.denoise);
    final chroma = _unit(settings.chromaDenoise);
    final filters = <String>[
      if (amount > 0)
        ...switch (settings.denoiseQuality) {
          .fast => [
            'hqdn3d=${_number(8 * amount)}:${_number(6 * amount)}'
                ':${_number(12 * amount)}:${_number(9 * amount)}',
          ],
          .balanced => [
            _temporalDenoiseFilter(amount),
            'hqdn3d=${_number(4 * amount)}:${_number(3 * amount)}'
                ':${_number(2 * amount)}:${_number(2 * amount)}',
          ],
          .best => [
            _temporalDenoiseFilter(amount),
            'nlmeans=s=${_number(1.5 + 3 * amount)}:p=5:r=7',
          ],
        },
      if (chroma > 0) _chromaDenoiseFilter(chroma),
    ];
    if (filters.isEmpty) {
      return null;
    }
    final keep = _unit(settings.keepTexture);
    if (keep == 0 || amount == 0) {
      return filters.join(',');
    }
    return 'split[tx_o][tx_s];[tx_s]${filters.join(',')}[tx_d];'
        '[tx_o][tx_d]blend=all_mode=normal:all_opacity=${_number(keep)}';
  }

  /// Averages each pixel with the same pixel in neighboring frames for as
  /// long as it stays within a threshold. The thresholds stay low enough to
  /// leave moving subjects alone, which is where stronger temporal smoothing
  /// starts to leave ghosts.
  String _temporalDenoiseFilter(double amount) {
    final low = _number(0.1 * amount);
    final high = _number(0.2 * amount);
    return 'atadenoise=0a=$low:0b=$high:1a=$low:1b=$high:2a=$low:2b=$high:s=9';
  }

  String _chromaDenoiseFilter(double amount) {
    final width = 3 + 2 * (6 * amount).round();
    final height = 3 + 2 * (3 * amount).round();
    return 'chromanr=thres=${_number(10 + 50 * amount)}'
        ':sizew=$width:sizeh=$height:stepw=${width > 9 ? 2 : 1}:steph=1';
  }

  /// Raises local contrast with a wide and shallow unsharp mask. This makes a
  /// soft picture read as clearer without drawing halos around fine edges.
  String _clarityFilter(double amount, int pictureHeight) {
    final size = ((pictureHeight / 60).round() * 2 + 1).clamp(5, 13);
    return 'unsharp=lx=$size:ly=$size:la=${_number(0.8 * amount)}:ca=0';
  }

  /// Pulls the average color of each frame toward neutral gray. It runs
  /// before the denoiser because correcting a strong color cast amplifies the
  /// noise of the weakest color channel.
  String _whiteBalanceGraph(double amount) =>
      'split[wb_o][wb_s];[wb_s]grayworld,format=$_workingFormat[wb_g];'
      '[wb_g][wb_o]blend=all_mode=normal:all_opacity=${_number(amount)}';

  List<String> _colorFilters() {
    final levels = _unit(settings.autoLevels);
    final warmth = _unit(settings.warmth);
    final hasManualAdjustment =
        settings.brightness != 0 ||
        settings.contrast != 0 ||
        settings.saturation != 0 ||
        settings.midtones != 0;
    final smoothing = math.max(1, (geometry.frameRate * 2).round());
    final temperature = warmth > 0
        ? 6500 - 2500 * warmth
        : 6500 - 5500 * warmth;
    final filters = <String>[
      if (levels > 0)
        'normalize=blackpt=black:whitept=white:smoothing=$smoothing'
            ':independence=0:strength=${_number(levels)}',
      if (warmth != 0)
        'colortemperature=temperature=${temperature.round()}:pl=1',
      if (levels > 0 || warmth != 0) 'format=$_workingFormat',
      if (hasManualAdjustment)
        'eq=brightness=${_number(0.25 * _unit(settings.brightness))}'
            ':contrast=${_number(1 + 0.5 * _unit(settings.contrast))}'
            ':saturation=${_number(1 + _unit(settings.saturation))}'
            ':gamma=${_number(math.pow(2, _unit(settings.midtones)).toDouble())}',
    ];
    return filters;
  }

  /// Lays soft, clumpy luminance noise over the picture. Compared to plain
  /// per-pixel noise this reads as film grain and it scales with the output
  /// size, so that grain looks the same at every resolution.
  String _grainGraph(double amount) {
    final sigma = math.max(0.5, 0.8 * geometry.height / 1080);
    final rate =
        '${geometry.frameRateNumerator}/${geometry.frameRateDenominator}';
    return 'format=$_workingFormat[gr_m];'
        'color=c=black:s=${geometry.width}x${geometry.height}:r=$rate,'
        'format=$_workingFormat,lutyuv=y=128:u=128:v=128,'
        'noise=c0s=${(70 * amount).round()}:c0f=t+u,'
        'gblur=sigma=${_number(sigma)}:planes=1[gr_g];'
        '[gr_m][gr_g]blend=c0_mode=overlay:c1_mode=normal:c2_mode=normal'
        ':shortest=1';
  }

  static double _unit(int value) => value.clamp(-100, 100) / 100;

  static int _even(double value, {bool round = false}) =>
      round ? (value / 2).round() * 2 : (value / 2).floor() * 2;

  static String _number(double value) {
    final text = value.toStringAsFixed(3);
    return text.contains('.') ? text.replaceFirst(RegExp(r'\.?0+$'), '') : text;
  }

  static String _seconds(Duration duration) =>
      (duration.inMicroseconds / 1e6).toStringAsFixed(3);
}
