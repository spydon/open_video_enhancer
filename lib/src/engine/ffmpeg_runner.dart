import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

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

  /// Halts the programs of the run until [resume]. Only has an effect where
  /// [FfmpegRunner.canPause] is true.
  void pause();

  /// Lets the programs halted by [pause] go on.
  void resume();
}

/// Starts ffmpeg processes.
class FfmpegRunner {
  const FfmpegRunner(this.tools, {this.freeSpace = freeSpaceIn});

  final FfmpegTools tools;

  /// Reports the bytes that are free in a directory, null when that cannot
  /// be found out.
  final Future<int?> Function(String directory) freeSpace;

  /// Whether a run can be paused, which needs the stop and continue signals
  /// that Windows does not have.
  bool get canPause => !Platform.isWindows;

  /// Starts ffmpeg with [arguments]. [total] is the length of the output,
  /// which progress is measured against.
  Future<FfmpegRun> start(
    List<String> arguments, {
    Duration total = Duration.zero,
  }) => _start(arguments, total: total);

  Future<_StepRun> _start(
    List<String> arguments, {
    Duration total = Duration.zero,
    bool keepsLog = false,
    String? executable,
    ExternalCommand? producer,
    ChunkedFrames? chunks,
  }) async {
    final program = executable ?? tools.ffmpeg;
    if (chunks != null) {
      return _ChunkedRun(
        this,
        ExternalCommand(program, arguments),
        total,
        chunks,
        keepsLog: keepsLog,
      );
    }
    if (producer == null) {
      final process = await Process.start(program, arguments);
      return _ProcessRun(process, total, keepsLog: keepsLog, program: program);
    }
    final sourceProgram = _programOf(producer);
    final source = await Process.start(sourceProgram, producer.arguments);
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
      producer: (process: source, program: sourceProgram),
    );
  }

  String _programOf(ExternalCommand command) =>
      command.executable ?? tools.ffmpeg;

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
  final _stepTime = Stopwatch();
  FfmpegRun? _current;
  var _cancelled = false;
  var _paused = false;

  /// How often the progress is estimated while a step prepares.
  static const _tick = Duration(seconds: 1);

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
          chunks: step.chunks,
        );
        _current = run;
        if (_cancelled) {
          run.cancel();
        } else if (_paused) {
          run.pause();
        }
        final stepProgress = StepProgress(step.duration);
        void show(EnhanceProgress progress) =>
            _progress.add(_plan.overallProgress(index, progress));
        final updates = run.progress.listen(
          (progress) => show(stepProgress.report(progress)),
        );
        _stepTime.reset();
        if (!_paused) {
          _stepTime.start();
        }
        final ticker = Timer.periodic(_tick, (_) {
          if (!_paused && !_cancelled && !stepProgress.hasStarted) {
            show(stepProgress.estimate(_stepTime.elapsed));
          }
        });
        try {
          await run.done;
        } finally {
          ticker.cancel();
          await updates.cancel();
        }
        if (capture != null) {
          values.addAll(await capture(run.fullLog));
        }
      }
    } finally {
      _current = null;
      for (final path in [
        ..._plan.temporaryFiles,
        ..._plan.preparedFiles.keys,
      ]) {
        _delete(path);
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

  @override
  void pause() {
    _paused = true;
    _stepTime.stop();
    _current?.pause();
  }

  @override
  void resume() {
    _paused = false;
    _stepTime.start();
    _current?.resume();
  }
}

/// Deletes the file or the directory with everything in it at [path].
void _delete(String path) {
  final type = FileSystemEntity.typeSync(path, followLinks: false);
  if (type == FileSystemEntityType.directory) {
    Directory(path).deleteSync(recursive: true);
  } else if (type != FileSystemEntityType.notFound) {
    File(path).deleteSync();
  }
}

/// A run of one step of a plan.
abstract interface class _StepRun implements FfmpegRun {
  /// Every line the step printed to its error output, when it keeps them.
  String get fullLog;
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

  var _paused = false;

  void stop() {
    stopped = true;
    process.kill();
    // A halted process only acts on the termination once it goes on.
    if (_paused) {
      resume();
    }
  }

  void pause() {
    if (!_paused && !stopped && !Platform.isWindows) {
      _paused = Process.killPid(process.pid, ProcessSignal.sigstop);
    }
  }

  void resume() {
    if (_paused) {
      _paused = false;
      Process.killPid(process.pid, ProcessSignal.sigcont);
    }
  }

  FfmpegException failure(int exitCode, [String? reason]) =>
      FfmpegException(exitCode, [..._log, ?reason].join('\n'), program: name);
}

class _ProcessRun implements _StepRun {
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
            throw failure();
          }
        });
  }

  final _Watched _main;
  final _Watched? _producer;

  // A broadcast controller never pauses its source. With a single listener
  // controller ffmpeg would stall on a full pipe when nobody listens.
  final _progress = StreamController<EnhanceProgress>.broadcast();

  /// The failures, made once every error output has been read to its end:
  /// a process can exit before its last lines have arrived.
  final _failures = <FfmpegException Function()>[];
  var _cancelled = false;

  /// Whether the main process ended well, after which a producer that fails
  /// only failed to write output that nobody needs anymore.
  var _mainSucceeded = false;

  @override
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
      _failures.add(() => watched.failure(exitCode));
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

  @override
  void pause() {
    _main.pause();
    _producer?.pause();
  }

  @override
  void resume() {
    _main.resume();
    _producer?.resume();
  }
}

/// A step whose standard input is made by [ChunkedFrames]: the source
/// programs, the programs of the current chunk and the step itself run side
/// by side, and the source waits while a finished chunk is still waiting.
class _ChunkedRun implements _StepRun {
  _ChunkedRun(
    this._runner,
    this._command,
    this._total,
    this._chunks, {
    required this._keepsLog,
  }) {
    done = _run();
  }

  static const _tick = Duration(milliseconds: 500);

  final FfmpegRunner _runner;
  final ExternalCommand _command;
  final Duration _total;
  final ChunkedFrames _chunks;
  final bool _keepsLog;
  final _progress = StreamController<EnhanceProgress>.broadcast();
  final _running = <_Watched>{};
  final _failures = <FfmpegException>[];
  final _ready = Queue<FrameChunk>();
  final _stopwatch = Stopwatch();
  _Watched? _main;
  Completer<void>? _change;
  var _cancelled = false;
  var _halted = false;
  var _paused = false;
  var _sourceEnded = false;
  var _framesDone = 0;
  var _framesShown = 0;
  (FrameChunk, String)? _counted;

  @override
  late final Future<void> done;

  @override
  Stream<EnhanceProgress> get progress => _progress.stream;

  @override
  String get fullLog => _main?.fullLog.toString() ?? '';

  @override
  void cancel() {
    _cancelled = true;
    _halt();
  }

  @override
  void pause() {
    _paused = true;
    _stopwatch.stop();
    for (final watched in _running) {
      watched.pause();
    }
  }

  @override
  void resume() {
    _paused = false;
    for (final watched in _running) {
      watched.resume();
    }
    if (!_stopping) {
      _stopwatch.start();
    }
  }

  Future<void> _run() async {
    final root = Directory(_chunks.directory);
    Timer? ticker;
    try {
      root.createSync(recursive: true);
      if (!_paused) {
        _stopwatch.start();
      }
      final main = _main = await _launch(_command, keepsLog: _keepsLog);
      unawaited(main.process.stdout.drain<void>());
      final sources = <_Watched>[];
      for (final command in _chunks.source) {
        final source = await _launch(command);
        if (sources.lastOrNull case final previous?) {
          unawaited(
            previous.process.stdout
                .pipe(source.process.stdin)
                .then<void>((_) {}, onError: (Object _) {}),
          );
        } else {
          unawaited(source.process.stdin.close());
        }
        sources.add(source);
      }
      ticker = Timer.periodic(_tick, (_) => _report());
      await Future.wait([
        _exit(main),
        for (final source in sources) _exit(source),
        if (sources.lastOrNull case final last?) _cut(last.process.stdout),
        _work(main.process.stdin),
      ]);
      if (!_cancelled && _failures.isEmpty) {
        final rate = _framesPerSecond(_framesDone);
        _progress.add(
          EnhanceProgress(
            position: _total,
            total: _total,
            framesPerSecond: rate,
            speed: rate / _chunks.frameRate,
          ),
        );
      }
    } on Object {
      _halt();
      rethrow;
    } finally {
      ticker?.cancel();
      await Future.wait([
        for (final watched in [..._running]) watched.process.exitCode,
      ]);
      if (root.existsSync()) {
        root.deleteSync(recursive: true);
      }
      await _progress.close();
    }
    if (_cancelled) {
      throw const FfmpegCancelledException();
    }
    if (_failures.firstOrNull case final failure?) {
      throw failure;
    }
  }

  bool get _stopping => _cancelled || _halted;

  Future<_Watched> _launch(
    ExternalCommand command, {
    bool keepsLog = false,
  }) async {
    final program = _runner._programOf(command);
    final watched = _Watched(
      await Process.start(program, command.arguments),
      program,
      keepsLog: keepsLog,
    );
    _running.add(watched);
    if (_stopping) {
      watched.stop();
    } else if (_paused) {
      watched.pause();
    }
    return watched;
  }

  /// Waits for [watched] to exit. A failure that was not caused on purpose
  /// stops every other program, and so does the end of the step itself.
  Future<int> _exit(_Watched watched) async {
    final exitCode = await watched.process.exitCode;
    await watched.logged;
    _running.remove(watched);
    if (exitCode != 0 && !watched.stopped && !_halted) {
      _failures.add(watched.failure(exitCode));
      _halt();
    } else if (watched == _main) {
      _halt();
    }
    return exitCode;
  }

  void _halt() {
    _halted = true;
    for (final watched in [..._running]) {
      watched.stop();
    }
    _signal();
  }

  void _signal() {
    final change = _change;
    _change = null;
    change?.complete();
  }

  Future<void> _changed() => (_change ??= Completer<void>()).future;

  /// Cuts the raw [frames] into chunks. A new chunk is only started once
  /// the one before it was taken by [_work].
  Future<void> _cut(Stream<List<int>> frames) async {
    final chunkBytes = _chunks.frameBytes * _chunks.chunkFrames;
    var index = 0;
    var firstFrame = 0;
    var written = 0;
    RandomAccessFile? file;
    String directory() => p.join(_chunks.directory, 'chunk_$index');

    Future<void> handOn() async {
      await file?.close();
      file = null;
      final frameCount = written ~/ _chunks.frameBytes;
      written = 0;
      if (frameCount == 0) {
        return;
      }
      _ready.add(
        FrameChunk(
          index: index,
          firstFrame: firstFrame,
          frameCount: frameCount,
          directory: directory(),
        ),
      );
      _signal();
      index++;
      firstFrame += frameCount;
    }

    try {
      await for (final data in frames) {
        var offset = 0;
        while (offset < data.length) {
          if (file == null) {
            while (_ready.isNotEmpty && !_stopping) {
              await _changed();
            }
            if (_stopping) {
              return;
            }
            Directory(directory()).createSync();
            file = await File(p.join(directory(), ChunkedFrames.framesFile))
                .open(mode: FileMode.write);
          }
          final end = math.min(data.length, offset + chunkBytes - written);
          await file!.writeFrom(data, offset, end);
          written += end - offset;
          offset = end;
          if (written == chunkBytes) {
            await handOn();
          }
        }
        if (_stopping) {
          return;
        }
      }
      await handOn();
    } on Object {
      _halt();
      rethrow;
    } finally {
      await file?.close();
      _sourceEnded = true;
      _signal();
    }
  }

  /// Runs the commands of every chunk in turn and hands the output of the
  /// last of them to [input].
  Future<void> _work(IOSink input) async {
    unawaited(input.done.then<void>((_) {}, onError: (Object _) {}));
    try {
      while (true) {
        while (_ready.isEmpty && !_sourceEnded && !_stopping) {
          await _changed();
        }
        if (_stopping || _ready.isEmpty) {
          return;
        }
        final chunk = _ready.removeFirst();
        _signal();
        try {
          await _process(chunk, input);
        } finally {
          _delete(chunk.directory);
        }
        if (_stopping) {
          return;
        }
        _framesDone = chunk.firstFrame + chunk.frameCount;
        _report();
      }
    } finally {
      await input.close().then<void>((_) {}, onError: (Object _) {});
    }
  }

  Future<void> _process(FrameChunk chunk, IOSink input) async {
    for (final name in _chunks.directories) {
      Directory(chunk.path(name)).createSync(recursive: true);
    }
    final commands = _chunks.commands(chunk);
    for (final (index, command) in commands.indexed) {
      if (_stopping) {
        return;
      }
      final watched = await _launch(command.command);
      unawaited(
        watched.process.stdin.close().then<void>((_) {}, onError: (_) {}),
      );
      final output = command.output;
      _counted = output == null ? null : (chunk, output);
      final handedOn = index == commands.length - 1
          ? input.addStream(watched.process.stdout)
          : watched.process.stdout.drain<void>();
      final (exitCode, _) = await (
        _exit(watched),
        handedOn.then<void>((_) {}, onError: (Object _) {}),
      ).wait;
      _counted = null;
      if (exitCode != 0 || _stopping) {
        return;
      }
      if (output != null) {
        final written = _count(output);
        if (written < chunk.frameCount) {
          _failures.add(
            watched.failure(
              exitCode,
              'It wrote $written of the ${chunk.frameCount} frames of '
              'chunk ${chunk.index + 1}.',
            ),
          );
          _halt();
          return;
        }
      }
      for (final path in command.consumes) {
        _delete(path);
      }
    }
  }

  static int _count(String directory) {
    try {
      return Directory(directory).listSync().length;
    } on FileSystemException {
      return 0;
    }
  }

  double _framesPerSecond(int frames) {
    final seconds = _stopwatch.elapsedMicroseconds / 1e6;
    return seconds > 0 ? frames / seconds : 0;
  }

  /// Reports the frames that are done, counting the files that the command
  /// with an output has written so far. The count never goes back.
  void _report() {
    if (_progress.isClosed) {
      return;
    }
    var frames = math.max(_framesDone, _framesShown);
    if (_counted case (final chunk, final directory)) {
      frames = math.max(frames, chunk.firstFrame + _count(directory));
    }
    _framesShown = frames;
    final rate = _framesPerSecond(frames);
    final position = Duration(
      microseconds: (frames / _chunks.frameRate * 1e6).round(),
    );
    _progress.add(
      EnhanceProgress(
        position: position < _total ? position : _total,
        total: _total,
        framesPerSecond: rate,
        speed: rate / _chunks.frameRate,
      ),
    );
  }
}
