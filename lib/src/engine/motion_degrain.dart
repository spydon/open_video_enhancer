import 'package:open_video_enhancer/src/engine/ffmpeg_plan.dart';

/// Motion compensated noise removal with MVTools in VapourSynth.
///
/// MVTools finds where every block of a frame moved to in the frames around
/// it and averages the block with those matches, so grain is removed from
/// moving subjects as well without smearing them. The first pass searches the
/// motion on a blurred copy, which keeps the vectors from following clumps of
/// grain. From strength 45 up a second pass searches again on the cleaned
/// frames, where the vectors are far more accurate, and from 70 up a light
/// spatial pass in ffmpeg smooths what is left of the coarse clumps.
class MotionDegrain {
  const MotionDegrain(this.strength);

  /// How strongly the noise is removed, from 0 to 100.
  final int strength;

  int get _strength => strength.clamp(0, 100);

  /// How many frames on each side of a frame the first pass averages.
  int get radius => switch (_strength) {
    < 35 => 2,
    < 65 => 3,
    _ => 4,
  };

  /// How many frames on each side of a frame the second pass averages, 0
  /// when there is no second pass.
  int get secondRadius => switch (_strength) {
    < 45 => 0,
    < 55 => 1,
    < 70 => 2,
    < 85 => 3,
    _ => 4,
  };

  /// How different a matched block may be and still be averaged, as the sum
  /// of absolute differences of an 8x8 block.
  int get threshold => 260 + 12 * _strength;

  /// The strength of the spatial pass that follows from strength 70 up, 0
  /// below.
  double get spatialStrength => ((_strength - 70) * 0.3).clamp(0, 4.5);

  /// The frames after a frame that the passes look at, which a stretch of
  /// movie needs past its last frame to be cleaned as fully as the rest.
  int get lookAhead => radius + secondRadius + 1;

  /// The `vspipe` command that reads the lossless [source] file, removes the
  /// noise and writes the frames in the YUV4MPEG format to its standard
  /// output at the given frame rate.
  ExternalCommand command({
    required String vspipe,
    required String script,
    required String source,
    required int frameRateNumerator,
    required int frameRateDenominator,
  }) => ExternalCommand(vspipe, [
    '--container',
    'y4m',
    for (final (name, value) in [
      ('source', source),
      ('radius', '$radius'),
      ('second', '$secondRadius'),
      ('threshold', '$threshold'),
      ('fpsnum', '$frameRateNumerator'),
      ('fpsden', '$frameRateDenominator'),
    ]) ...['--arg', '$name=$value'],
    script,
    '-',
  ]);

  /// The VapourSynth script that [command] runs.
  static const script = '''
import vapoursynth as vs

core = vs.core


def argument(name):
    value = globals()[name]
    return int(value.decode() if isinstance(value, bytes) else value)


def degrain(clip, search, radius, threshold):
    search_super = core.mv.Super(search, pel=2, sharp=2, rfilter=4)
    render_super = core.mv.Super(clip, pel=2, sharp=2, levels=1)
    vectors = [
        core.mv.Analyse(
            search_super,
            isb=backward,
            delta=delta,
            blksize=16,
            overlap=8,
            search=4,
            searchparam=2,
            truemotion=1,
            chroma=1,
        )
        for delta in range(1, radius + 1)
        for backward in (True, False)
    ]
    passes = getattr(core.mv, f"Degrain{radius}")
    return passes(clip, render_super, *vectors, thsad=threshold, thsadc=threshold)


source = globals()["source"]
clip = core.bs.VideoSource(
    source.decode() if isinstance(source, bytes) else source, cachemode=0
)
clip = core.std.AssumeFPS(clip, fpsnum=argument("fpsnum"), fpsden=argument("fpsden"))
threshold = argument("threshold")
blurred = core.std.BoxBlur(clip, hradius=3, vradius=3, hpasses=2, vpasses=2)
clip = degrain(clip, blurred, argument("radius"), threshold)
if argument("second") > 0:
    clip = degrain(clip, clip, argument("second"), threshold)
clip.set_output()
''';
}
