import 'package:open_video_enhancer/src/engine/ffmpeg_progress.dart';

/// Values that steps of a plan measured, by name, for the steps after them.
typedef PlanValues = Map<String, String>;

/// One ffmpeg run inside an [FfmpegPlan].
class FfmpegStep {
  const FfmpegStep({
    required this.label,
    required List<String> this._arguments,
    required this.duration,
    this.weight = 1,
    this.capture,
  }) : _dependentArguments = null;

  /// A step whose arguments are made from the [PlanValues] that the steps
  /// before it captured.
  const FfmpegStep.dependent({
    required this.label,
    required List<String> Function(PlanValues values) arguments,
    required this.duration,
    this.weight = 1,
    this.capture,
  }) : _arguments = null,
       _dependentArguments = arguments;

  /// What the step does, in a few words for the interface.
  final String label;

  final List<String>? _arguments;
  final List<String> Function(PlanValues values)? _dependentArguments;

  /// Reads values from everything ffmpeg printed to its error output during
  /// this step. They are added to the values that later steps are made from.
  final PlanValues Function(String log)? capture;

  /// The length of the movie the step processes, which its progress is
  /// measured against.
  final Duration duration;

  /// How long the step takes compared to the other steps of its plan, per
  /// second of movie.
  final double weight;

  /// The arguments of the step when the steps before it captured [values].
  List<String> argumentsWith(PlanValues values) =>
      _arguments ?? _dependentArguments!(values);

  /// The arguments of the step when no values were captured.
  List<String> get arguments => argumentsWith(const {});
}

/// The ffmpeg runs that together produce one result, in the order they have
/// to run in.
class FfmpegPlan {
  const FfmpegPlan(this.steps, {this.temporaryFiles = const []});

  /// A plan with a single step.
  FfmpegPlan.single(FfmpegStep step) : this([step]);

  final List<FfmpegStep> steps;

  /// Files that steps write for later steps. They are deleted once the plan
  /// has finished, failed or was cancelled.
  final List<String> temporaryFiles;

  /// The arguments of every step without captured values, one after the
  /// other.
  Iterable<String> get arguments => steps.expand((step) => step.arguments);

  /// The length of the result, which is what the last step processes.
  Duration get total => steps.lastOrNull?.duration ?? Duration.zero;

  /// Turns the [progress] of the step at [index] into the progress of the
  /// whole plan, where every step counts by its duration and weight.
  EnhanceProgress overallProgress(int index, EnhanceProgress progress) {
    final costs = [
      for (final step in steps) step.weight * step.duration.inMicroseconds,
    ];
    final all = costs.fold(0.0, (sum, cost) => sum + cost);
    final step = steps[index];
    if (all <= 0 || step.duration <= Duration.zero) {
      return EnhanceProgress(
        position: index == steps.length - 1 ? progress.position : Duration.zero,
        total: total,
        framesPerSecond: progress.framesPerSecond,
        label: step.label,
      );
    }
    final done =
        costs.take(index).fold(0.0, (sum, cost) => sum + cost) +
        costs[index] * progress.fraction;
    final share = costs[index] / all;
    return EnhanceProgress(
      position: total * (done / all),
      total: total,
      framesPerSecond: progress.framesPerSecond,
      speed:
          progress.speed *
          share *
          total.inMicroseconds /
          step.duration.inMicroseconds,
      label: step.label,
    );
  }
}
