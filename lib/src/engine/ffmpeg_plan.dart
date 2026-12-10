import 'dart:async';

import 'package:open_video_enhancer/src/engine/ffmpeg_progress.dart';
import 'package:path/path.dart' as p;

/// Values that steps of a plan measured, by name, for the steps after them.
typedef PlanValues = Map<String, String>;

/// A program with its arguments.
class ExternalCommand {
  const ExternalCommand(String this.executable, this.arguments);

  /// A run of ffmpeg.
  const ExternalCommand.ffmpeg(this.arguments) : executable = null;

  /// The program, null for ffmpeg.
  final String? executable;
  final List<String> arguments;
}

/// A stretch of the frames that [ChunkedFrames] makes, with a directory of
/// its own.
class FrameChunk {
  const FrameChunk({
    required this.index,
    required this.firstFrame,
    required this.frameCount,
    required this.directory,
  });

  final int index;

  /// The number of the first frame of the chunk, counted from 0.
  final int firstFrame;
  final int frameCount;

  /// The directory that holds the files of the chunk. It is deleted with
  /// everything in it once the chunk has been handed on.
  final String directory;

  /// The file that holds the raw frames of the chunk.
  String get framesFile => path(ChunkedFrames.framesFile);

  String path(String name) => p.join(directory, name);
}

/// A program that runs on every [FrameChunk].
class ChunkCommand {
  const ChunkCommand(this.command, {this.output, this.consumes = const []});

  final ExternalCommand command;

  /// The directory the command writes one file per frame to. The files
  /// written so far report its progress, and the command failed when it
  /// leaves fewer files than the chunk has frames.
  final String? output;

  /// Files that nothing after the command reads, deleted once it finished.
  final List<String> consumes;
}

/// Makes the standard input of a step in chunks of frames, so that the
/// files of only two chunks exist at a time however long the movie is.
///
/// The [source] programs write raw frames, which are cut into chunks of
/// [chunkFrames] frames. The [commands] of a chunk run one after the other
/// while the source writes the next chunk, and the standard output of the
/// last of them becomes the standard input of the step.
class ChunkedFrames {
  const ChunkedFrames({
    required this.source,
    required this.frameBytes,
    required this.chunkFrames,
    required this.frameRate,
    required this.directory,
    required this.commands,
    this.directories = const [],
  });

  /// The name of the file of raw frames in the directory of a chunk.
  static const framesFile = 'frames.raw';

  /// Programs that each read what the one before writes. The last writes
  /// raw frames of [frameBytes] bytes each to its standard output.
  final List<ExternalCommand> source;

  final int frameBytes;
  final int chunkFrames;

  /// The frames per second, which turns frames into movie time for the
  /// progress.
  final double frameRate;

  /// Where the directories of the chunks are made. It is deleted with
  /// everything in it once the step has ended.
  final String directory;

  /// The programs that run on a chunk.
  final List<ChunkCommand> Function(FrameChunk chunk) commands;

  /// Directories that are made inside the directory of every chunk before
  /// its commands run.
  final List<String> directories;
}

/// One run inside an [FfmpegPlan]: ffmpeg or an [executable] of its own,
/// optionally reading what a [producer] or [chunks] write to its standard
/// output.
class FfmpegStep {
  const FfmpegStep({
    required this.label,
    required List<String> this._arguments,
    required this.duration,
    this.weight = 1,
    this.capture,
    this.executable,
    this.producer,
    this.chunks,
  }) : assert(producer == null || chunks == null),
       _dependentArguments = null;

  /// A step whose arguments are made from the [PlanValues] that the steps
  /// before it captured.
  const FfmpegStep.dependent({
    required this.label,
    required List<String> Function(PlanValues values) arguments,
    required this.duration,
    this.weight = 1,
    this.capture,
    this.executable,
    this.producer,
    this.chunks,
  }) : assert(producer == null || chunks == null),
       _arguments = null,
       _dependentArguments = arguments;

  /// What the step does, in a few words for the interface.
  final String label;

  final List<String>? _arguments;
  final List<String> Function(PlanValues values)? _dependentArguments;

  /// Reads values from everything the step printed to its error output.
  /// They are added to the values that later steps are made from. It may
  /// also turn files that the step wrote into files that later steps read.
  final FutureOr<PlanValues> Function(String log)? capture;

  /// The length of the movie the step processes, which its progress is
  /// measured against.
  final Duration duration;

  /// How long the step takes compared to the other steps of its plan, per
  /// second of movie.
  final double weight;

  /// The program the step runs, null for ffmpeg. Progress is read from what
  /// the program prints in the format of `ffmpeg -progress pipe:1`, so a
  /// program that prints something else reports none.
  final String? executable;

  /// A program that runs alongside the step and whose standard output
  /// becomes the standard input of the step, such as `vspipe` feeding
  /// frames to ffmpeg. Both stop when either of them fails or the plan is
  /// cancelled.
  final ExternalCommand? producer;

  /// Frames that are made in chunks and handed to the standard input of the
  /// step. Its progress is then the progress of the chunks.
  final ChunkedFrames? chunks;

  /// The arguments of the step when the steps before it captured [values].
  List<String> argumentsWith(PlanValues values) =>
      _arguments ?? _dependentArguments!(values);

  /// The arguments of the step when no values were captured.
  List<String> get arguments => argumentsWith(const {});
}

/// Disk space that a plan needs for the files it writes along the way.
class SpaceNeed {
  const SpaceNeed({required this.directory, required this.bytes});

  final String directory;
  final int bytes;
}

/// The runs that together produce one result, in the order they have to run
/// in.
class FfmpegPlan {
  const FfmpegPlan(
    this.steps, {
    this.temporaryFiles = const [],
    this.preparedFiles = const {},
    this.space,
  });

  /// A plan with a single step.
  FfmpegPlan.single(FfmpegStep step) : this([step]);

  /// This plan with [step] run after its last step, keeping the files it
  /// prepares and deletes and the space it needs.
  FfmpegPlan followedBy(FfmpegStep step) => FfmpegPlan(
    [...steps, step],
    temporaryFiles: temporaryFiles,
    preparedFiles: preparedFiles,
    space: space,
  );

  final List<FfmpegStep> steps;

  /// Files and directories that steps write for later steps. They are
  /// deleted once the plan has finished, failed or was cancelled.
  final List<String> temporaryFiles;

  /// Files that are written with the given contents before the first step
  /// starts, such as scripts that a step runs, and deleted with the
  /// [temporaryFiles].
  final Map<String, String> preparedFiles;

  /// The space that has to be free before the plan starts, null when the
  /// plan writes nothing large along the way.
  final SpaceNeed? space;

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
