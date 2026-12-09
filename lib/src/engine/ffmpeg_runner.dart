import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:open_video_enhancer/src/engine/ffmpeg_plan.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_progress.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
import 'package:path/path.dart' as p;

/// Thrown when ffmpeg, or a program that a step runs, exits with an error.
class FfmpegException implements Exception {
  const FfmpegException(this.exitCode, this.log, {this.program = 'ffmpeg'});

  final int exitCode;

  /// The last lines the program printed before it stopped.
  final String log;

  /// The name of the program that failed.
  final String program;

  @override
  String toString() => '$program failed with exit code $exitCode.\n$log';
}

/// Thrown by [FfmpegRun.done] when the run was stopped with
/// [FfmpegRun.cancel].
class FfmpegCancelledException implements Exception {
  const FfmpegCancelledException();

  @override
  String toString() => 'The ffmpeg run was cancelled.';
}

/// Thrown before a plan starts when the files it writes along the way would
/// not fit on the disk.
class InsufficientSpaceException implements Exception {
  const InsufficientSpaceException({
    required this.directory,
    required this.needed,
    required this.available,
  });

  final String directory;
  final int needed;
  final int available;

  @override
  String toString() =>
      'This needs about ${_gigabytes(needed)} of free space for temporary '
      'files in $directory, but only ${_gigabytes(available)} are free. '
      'Free up space or process a shorter part of the movie.';

  static String _gigabytes(int bytes) =>
      '${(bytes / 1e9).toStringAsFixed(1)} GB';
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
  const FfmpegRunner(this.tools, {this.freeSpace = freeSpaceIn});

  final FfmpegTools tools;

  /// Reports the bytes that are free in a directory, null when that cannot
  /// be found out.
  final Future<int?> Function(String directory) freeSpace;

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
    String? executable,
    ExternalCommand? producer,
  }) async {
    final program = executable ?? tools.ffmpeg;
    if (producer == null) {
      final process = await Process.start(program, arguments);
      return _ProcessRun(process, total, keepsLog: keepsLog, program: program);
    }
    final source = await Process.start(producer.executable, producer.arguments);
    final Process process;
    try {
      process = await Process.start(program, arguments);
    } on Object {
      source.kill();
      rethrow;
    }
    return _ProcessRun(
      process,
      total,
      keepsLog: keepsLog,
      program: program,
      producer: (process: source, program: producer.executable),
    );
  }

  /// Runs the steps of [plan] one after the other as a single run, whose
  /// progress covers the whole plan. Values that a step captures are handed
  /// to the steps after it.
  Future<FfmpegRun> run(FfmpegPlan plan) async => _PlanRun(this, plan);

  /// Asks `df` for the free space of the disk that holds [directory].
  static Future<int?> freeSpaceIn(String directory) async {
    try {
      final result = await Process.run('/bin/df', ['-k', directory]);
      if (result.exitCode != 0) {
        return null;
      }
      final lines = '${result.stdout}'.trim().split('\n');
      final columns = lines.last.trim().split(RegExp(r'\s+'));
      final kilobytes = columns.length > 3 ? int.tryParse(columns[3]) : null;
      return kilobytes == null ? null : kilobytes * 1024;
    } on ProcessException {
      return null;
    }
  }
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
      await _checkSpace();
      for (final MapEntry(key: path, value: contents)
          in _plan.preparedFiles.entries) {
        File(path).writeAsStringSync(contents);
      }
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
          executable: step.executable,
          producer: step.producer,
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
      for (final path in [
        ..._plan.temporaryFiles,
        ..._plan.preparedFiles.keys,
      ]) {
        final file = File(path);
        if (file.existsSync()) {
          file.deleteSync();
        }
      }
      await _progress.close();
    }
  }

  Future<void> _checkSpace() async {
    final space = _plan.space;
    if (space == null) {
      return;
    }
    final available = await _runner.freeSpace(space.directory);
    if (available != null && available < space.bytes) {
      throw InsufficientSpaceException(
        directory: space.directory,
        needed: space.bytes,
        available: available,
      );
    }
  }

  @override
  void cancel() {
    _cancelled = true;
    _current?.cancel();
  }
}

/// A process whose error output is kept, the last lines of it or all.
class _Watched {
  _Watched(this.process, String program, {bool keepsLog = false})
    : name = p.basename(program) {
    logged = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .forEach((line) {
          if (keepsLog) {
            fullLog.writeln(line);
          }
          _log.addLast(line);
          if (_log.length > _logLines) {
            _log.removeFirst();
          }
        });
  }

  static const _logLines = 40;

  final Process process;
  final String name;
  final _log = Queue<String>();
  final fullLog = StringBuffer();
  late final Future<void> logged;

  /// Whether the process was stopped on purpose, which makes its exit code
  /// meaningless.
  var stopped = false;

  void stop() {
    stopped = true;
    process.kill();
  }

  FfmpegException failure(int exitCode) =>
      FfmpegException(exitCode, _log.join('\n'), program: name);
}

class _ProcessRun implements FfmpegRun {
  _ProcessRun(
    Process process,
    Duration total, {
    required bool keepsLog,
    required String program,
    ({Process process, String program})? producer,
  }) : _main = _Watched(process, program, keepsLog: keepsLog),
       _producer = producer == null
           ? null
           : _Watched(producer.process, producer.program) {
    final parser = FfmpegProgressParser(total);
    final output = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .map(parser.addLine)
        .where((progress) => progress != null)
        .cast<EnhanceProgress>()
        .pipe(_progress);
    final source = _producer;
    done =
        Future.wait([
          _watch(_main, source),
          output,
          _main.logged,
          if (source != null) ...[
            _watch(source, _main),
            source.logged,
            source.process.stdout
                .pipe(process.stdin)
                .then<void>((_) {}, onError: (Object _) {}),
          ],
        ]).then((_) {
          if (_cancelled) {
            throw const FfmpegCancelledException();
          }
          if (_failures.firstOrNull case final failure?) {
            throw failure;
          }
        });
  }

  final _Watched _main;
  final _Watched? _producer;

  // A broadcast controller never pauses its source. With a single listener
  // controller ffmpeg would stall on a full pipe when nobody listens.
  final _progress = StreamController<EnhanceProgress>.broadcast();
  final _failures = <FfmpegException>[];
  var _cancelled = false;

  /// Whether the main process ended well, after which a producer that fails
  /// only failed to write output that nobody needs anymore.
  var _mainSucceeded = false;

  /// Every line ffmpeg printed to its error output, when the run keeps them.
  String get fullLog => _main.fullLog.toString();

  @override
  late final Future<void> done;

  @override
  Stream<EnhanceProgress> get progress => _progress.stream;

  /// How long a producer may take to exit once the main process has ended
  /// well, before it is stopped because nothing reads its output anymore.
  static const _producerGrace = Duration(seconds: 2);

  /// Waits for [watched] to exit. A failure stops [other] and is reported,
  /// unless the process was stopped on purpose or is a producer that fails
  /// after the main process ended well.
  Future<void> _watch(_Watched watched, _Watched? other) async {
    final exitCode = await watched.process.exitCode;
    if (watched == _main) {
      _mainSucceeded = exitCode == 0;
    }
    if (watched.stopped || (watched != _main && _mainSucceeded)) {
      return;
    }
    if (exitCode != 0) {
      _failures.add(watched.failure(exitCode));
      other?.stop();
    } else if (watched == _main && other != null) {
      await other.process.exitCode.timeout(
        _producerGrace,
        onTimeout: () {
          other.stop();
          return 0;
        },
      );
    }
  }

  @override
  void cancel() {
    _cancelled = true;
    _main.stop();
    _producer?.stop();
  }
}
