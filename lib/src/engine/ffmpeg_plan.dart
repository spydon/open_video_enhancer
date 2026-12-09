import 'package:open_video_enhancer/src/engine/ffmpeg_progress.dart';

/// One ffmpeg run inside an [FfmpegPlan].
class FfmpegStep {
  const FfmpegStep({
    required this.label,
    required this.arguments,
    required this.duration,
    this.weight = 1,
  });

  /// What the step does, in a few words for the interface.
  final String label;

  final List<String> arguments;

  /// The length of the movie the step processes, which its progress is
  /// measured against.
  final Duration duration;

  /// How long the step takes compared to the other steps of its plan, per
  /// second of movie.
  final double weight;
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

  /// The arguments of every step, one after the other.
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
