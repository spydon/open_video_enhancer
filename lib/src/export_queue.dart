import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_plan.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_progress.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_runner.dart';
import 'package:open_video_enhancer/src/engine/output_file.dart';
import 'package:open_video_enhancer/src/engine/wake_lock.dart';

/// Where an export in the [ExportQueue] is.
enum ExportStatus {
  /// Waits for the exports before it.
  waiting,
  running,
  paused,
  done,
  failed;

  /// Whether the export is being written, paused or not.
  bool get isActive => this == running || this == paused;

  /// Whether the export has ended, well or not.
  bool get isFinished => this == done || this == failed;
}

/// One movie that the [ExportQueue] writes.
class QueuedExport {
  QueuedExport._({
    required this.id,
    required this.sourcePath,
    required this.outputPath,
    required this._plan,
    required Duration total,
    this._waitingLabel,
  }) : _progress = EnhanceProgress(position: Duration.zero, total: total);

  /// Tells the exports of this session apart.
  final int id;

  /// The movie that is enhanced.
  final String sourcePath;

  /// Where the enhanced movie is written.
  final String outputPath;

  /// Makes the plan that writes to a path once the export is next, which may
  /// first wait for the sound of the movie to be measured.
  final Future<FfmpegPlan> Function(String outputPath) _plan;

  /// What the export waits for before its plan is ready, if anything.
  final String? _waitingLabel;

  var _status = ExportStatus.waiting;
  EnhanceProgress _progress;
  String? _error;
  FfmpegRun? _run;
  final _done = Completer<void>();

  /// The time spent writing, without the pauses.
  final _active = Stopwatch();
  var _wasPaused = false;

  ExportStatus get status => _status;

  EnhanceProgress get progress => _progress;

  /// Why the export failed, null unless it did.
  String? get error => _error;

  /// Completes when the export has ended or was removed from the queue.
  Future<void> get done => _done.future;

  /// How long the export still takes, null when that is not known.
  Duration? get remaining {
    if (!_status.isActive) {
      return null;
    }
    // ffmpeg measures its speed against the clock, which keeps going while
    // the export is paused, so after a pause the time spent writing tells
    // more.
    final fraction = _progress.fraction;
    if (_wasPaused && fraction > 0.01) {
      return _active.elapsed * ((1 - fraction) / fraction);
    }
    return _progress.remaining;
  }
}

/// Writes exports one after the other, in the order of [items].
class ExportQueue extends ChangeNotifier {
  ExportQueue({required this._runner, required this._onFailed, this._wakeLock});

  /// The runner that writes the exports, null while there is no ffmpeg.
  final FfmpegRunner? Function() _runner;

  /// Called with the export and the reason when an export fails.
  final void Function(QueuedExport export, Object error) _onFailed;

  /// Held while an export is written, but not while it is paused.
  final WakeLock? _wakeLock;
  var _isAwake = false;

  final _items = <QueuedExport>[];
  QueuedExport? _lastFinished;
  var _lastId = 0;
  final _writing = <Future<void>>{};
  var _disposed = false;

  /// Every export, waiting, active or finished, in the order they run in.
  List<QueuedExport> get items => List.unmodifiable(_items);

  /// The export that is being written, null when none is.
  QueuedExport? get current =>
      _items.where((item) => item.status.isActive).firstOrNull;

  /// The exports that still wait for their turn.
  Iterable<QueuedExport> get waiting =>
      _items.where((item) => item.status == ExportStatus.waiting);

  /// Whether an export is being written or waits to be.
  bool get isBusy => _items.any((item) => !item.status.isFinished);

  bool get hasFinished => _items.any((item) => item.status.isFinished);

  /// The export that ended well last, until [dismissLastFinished].
  QueuedExport? get lastFinished => _lastFinished;

  /// Whether an export can be paused on this computer.
  bool get canPause => _runner()?.canPause ?? false;

  /// Adds an export to [outputPath]. The plan made by [plan] writes to the
  /// path it is given, which is moved to [outputPath] once it is complete.
  /// [waitingLabel] says what [plan] waits for, if anything. The returned
  /// export starts as soon as the exports before it are done.
  QueuedExport add({
    required String sourcePath,
    required String outputPath,
    required Duration total,
    required Future<FfmpegPlan> Function(String outputPath) plan,
    String? waitingLabel,
  }) {
    final export = QueuedExport._(
      id: ++_lastId,
      sourcePath: sourcePath,
      outputPath: outputPath,
      plan: plan,
      total: total,
      waitingLabel: waitingLabel,
    );
    _items.add(export);
    notifyListeners();
    _next();
    return export;
  }

  /// Whether an export that has not ended writes to [path].
  bool writesTo(String path) => _items.any(
    (item) => !item.status.isFinished && isSameFile(item.outputPath, path),
  );

  /// Whether an export that has not ended reads the movie at [path].
  bool reads(String path) => _items.any(
    (item) => !item.status.isFinished && isSameFile(item.sourcePath, path),
  );

  /// Moves the export at [from] so that it ends up at [to].
  void move(int from, int to) {
    if (from < 0 || from >= _items.length || from == to) {
      return;
    }
    final item = _items.removeAt(from);
    _items.insert(to.clamp(0, _items.length), item);
    notifyListeners();
  }

  /// Removes [export] from the queue, which stops it when it is active.
  /// What was written of it is deleted once it has stopped.
  void remove(QueuedExport export) {
    if (!_items.remove(export)) {
      return;
    }
    if (export.status.isActive) {
      export._run?.cancel();
    }
    if (_lastFinished == export) {
      _lastFinished = null;
    }
    _end(export);
    notifyListeners();
    _next();
  }

  /// Removes every export that has ended, well or not.
  void clearFinished() {
    _items.removeWhere((item) => item.status.isFinished);
    _lastFinished = null;
    notifyListeners();
  }

  void dismissLastFinished() {
    if (_lastFinished != null) {
      _lastFinished = null;
      notifyListeners();
    }
  }

  /// Halts the export that is being written.
  void pause() {
    final export = current;
    if (export == null || export.status != ExportStatus.running || !canPause) {
      return;
    }
    export
      .._status = ExportStatus.paused
      .._wasPaused = true
      .._active.stop()
      .._run?.pause();
    notifyListeners();
  }

  /// Lets the paused export go on.
  void resume() {
    final export = current;
    if (export == null || export.status != ExportStatus.paused) {
      return;
    }
    export
      .._status = ExportStatus.running
      .._active.start()
      .._run?.resume();
    notifyListeners();
  }

  /// Starts the first waiting export unless one is active.
  void _next() {
    if (_disposed || current != null) {
      return;
    }
    final runner = _runner();
    final export = waiting.firstOrNull;
    if (export == null || runner == null) {
      return;
    }
    late final Future<void> writing;
    writing = _write(export, runner).whenComplete(() {
      _writing.remove(writing);
    });
    _writing.add(writing);
  }

  /// Stops every export and completes once nothing is written anymore.
  Future<void> stop() async {
    for (final item in [..._items]) {
      if (!item.status.isFinished) {
        _items.remove(item);
        item._run?.cancel();
        _end(item);
      }
    }
    notifyListeners();
    await Future.wait([..._writing]);
  }

  Future<void> _write(QueuedExport export, FfmpegRunner runner) async {
    export
      .._status = ExportStatus.running
      .._progress = EnhanceProgress(
        position: Duration.zero,
        total: export._progress.total,
        label: export._waitingLabel,
      )
      .._active.start();
    notifyListeners();
    bool removed() => !_items.contains(export) || _disposed;
    final partial = PartialFile.nextTo(export.outputPath);
    try {
      final plan = await export._plan(partial.path);
      if (removed()) {
        return;
      }
      final run = export._run = await runner.run(plan);
      if (removed()) {
        run.cancel();
      } else if (export.status == ExportStatus.paused) {
        run.pause();
      }
      final updates = run.progress.listen((progress) {
        export._progress = progress;
        notifyListeners();
      });
      try {
        await run.done;
      } finally {
        await updates.cancel();
      }
      if (removed()) {
        partial.delete();
        return;
      }
      partial.complete();
      export
        .._status = ExportStatus.done
        .._progress = EnhanceProgress(
          position: export._progress.total,
          total: export._progress.total,
        );
      _lastFinished = export;
    } on FfmpegCancelledException {
      partial.delete();
      if (removed()) {
        return;
      }
      _items.remove(export);
    } on Object catch (error) {
      // A complete movie that could not be moved is kept.
      if (error is! UnplacedMovieException) {
        partial.delete();
      }
      if (removed()) {
        return;
      }
      export
        .._status = ExportStatus.failed
        .._error = '$error';
      _onFailed(export, error);
    } finally {
      _end(export);
    }
    if (!_disposed) {
      notifyListeners();
      _next();
    }
  }

  void _updateWakeLock() {
    final isWriting = !_disposed && current?.status == ExportStatus.running;
    if (isWriting == _isAwake) {
      return;
    }
    _isAwake = isWriting;
    final wakeLock = _wakeLock;
    if (wakeLock != null) {
      unawaited(isWriting ? wakeLock.hold() : wakeLock.release());
    }
  }

  @override
  void notifyListeners() {
    _updateWakeLock();
    super.notifyListeners();
  }

  void _end(QueuedExport export) {
    export
      .._run = null
      .._active.stop();
    if (!export._done.isCompleted) {
      export._done.complete();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final item in _items) {
      if (item.status.isActive) {
        item._run?.cancel();
      }
      _end(item);
    }
    _updateWakeLock();
    super.dispose();
  }
}
