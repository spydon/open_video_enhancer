import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:open_video_enhancer/src/engine/ffmpeg_plan.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_progress.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';

/// Thrown when ffmpeg exits with an error.
class FfmpegException implements Exception {
  const FfmpegException(this.exitCode, this.log);

  final int exitCode;

  /// The last lines ffmpeg printed before it stopped.
  final String log;

  @override
  String toString() => 'ffmpeg failed with exit code $exitCode.\n$log';
}

/// Thrown by [FfmpegRun.done] when the run was stopped with
/// [FfmpegRun.cancel].
class FfmpegCancelledException implements Exception {
  const FfmpegCancelledException();

  @override
  String toString() => 'The ffmpeg run was cancelled.';
}

/// A running ffmpeg process.
abstract interface class FfmpegRun {
  /// Completes when ffmpeg has finished writing its output. Completes with a
  /// [FfmpegException] when ffmpeg fails and with a
  /// [FfmpegCancelledException] after [cancel].
  Future<void> get done;

  Stream<EnhanceProgress> get progress;

  void cancel();
}

/// Starts ffmpeg processes.
class FfmpegRunner {
  const FfmpegRunner(this.tools);

  final FfmpegTools tools;

  /// Starts ffmpeg with [arguments]. [total] is the length of the output,
  /// which progress is measured against.
  Future<FfmpegRun> start(
    List<String> arguments, {
    Duration total = Duration.zero,
  }) => _start(arguments, total: total);

  Future<_ProcessRun> _start(
    List<String> arguments, {
    Duration total = Duration.zero,
    bool keepsLog = false,
  }) async {
    final process = await Process.start(tools.ffmpeg, arguments);
    return _ProcessRun(process, total, keepsLog: keepsLog);
  }

  /// Runs the steps of [plan] one after the other as a single run, whose
  /// progress covers the whole plan. Values that a step captures are handed
  /// to the steps after it.
  Future<FfmpegRun> run(FfmpegPlan plan) async => _PlanRun(this, plan);
}

class _PlanRun implements FfmpegRun {
  _PlanRun(this._runner, this._plan) {
    done = _runSteps();
  }

  final FfmpegRunner _runner;
  final FfmpegPlan _plan;
  final _progress = StreamController<EnhanceProgress>.broadcast();
  FfmpegRun? _current;
  var _cancelled = false;

  @override
  late final Future<void> done;

  @override
  Stream<EnhanceProgress> get progress => _progress.stream;

  Future<void> _runSteps() async {
    try {
      final values = <String, String>{};
      for (final (index, step) in _plan.steps.indexed) {
        if (_cancelled) {
          throw const FfmpegCancelledException();
        }
        final capture = step.capture;
        final run = await _runner._start(
          step.argumentsWith(values),
          total: step.duration,
          keepsLog: capture != null,
        );
        _current = run;
        if (_cancelled) {
          run.cancel();
        }
        final updates = run.progress.listen(
          (progress) => _progress.add(_plan.overallProgress(index, progress)),
        );
        try {
          await run.done;
        } finally {
          await updates.cancel();
        }
        if (capture != null) {
          values.addAll(capture(run.fullLog));
        }
      }
    } finally {
      _current = null;
      for (final path in _plan.temporaryFiles) {
        final file = File(path);
        if (file.existsSync()) {
          file.deleteSync();
        }
      }
      await _progress.close();
    }
  }

  @override
  void cancel() {
    _cancelled = true;
    _current?.cancel();
  }
}

class _ProcessRun implements FfmpegRun {
  _ProcessRun(this._process, Duration total, {required bool keepsLog}) {
    final parser = FfmpegProgressParser(total);
    final output = _process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .map(parser.addLine)
        .where((progress) => progress != null)
        .cast<EnhanceProgress>()
        .pipe(_progress);
    final errors = _process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .forEach((line) {
          if (keepsLog) {
            _fullLog.writeln(line);
          }
          _log.addLast(line);
          if (_log.length > _logLines) {
            _log.removeFirst();
          }
        });
    done = Future.wait([_process.exitCode, output, errors]).then((results) {
      final exitCode = results.first as int;
      if (_cancelled) {
        throw const FfmpegCancelledException();
      }
      if (exitCode != 0) {
        throw FfmpegException(exitCode, _log.join('\n'));
      }
    });
  }

  static const _logLines = 40;

  final Process _process;

  // A broadcast controller never pauses its source. With a single listener
  // controller ffmpeg would stall on a full pipe when nobody listens.
  final _progress = StreamController<EnhanceProgress>.broadcast();
  final _log = Queue<String>();
  final _fullLog = StringBuffer();
  var _cancelled = false;

  /// Every line ffmpeg printed to its error output, when the run keeps them.
  String get fullLog => _fullLog.toString();

  @override
  late final Future<void> done;

  @override
  Stream<EnhanceProgress> get progress => _progress.stream;

  @override
  void cancel() {
    _cancelled = true;
    _process.kill();
  }
}
