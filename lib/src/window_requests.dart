import 'dart:io';

import 'package:open_video_enhancer/src/app_controller.dart';
import 'package:open_video_enhancer/src/engine/output_file.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';
import 'package:open_video_enhancer/src/export_queue.dart';
import 'package:open_video_enhancer/src/json_fields.dart';
import 'package:open_video_enhancer/src/settings_choice.dart';

/// What other programs can ask the window for: to queue movies and to follow
/// and control the queue that its user sees.
class WindowRequests {
  const WindowRequests(this._controller);

  final AppController _controller;

  ExportQueue get _queue => _controller.queue;

  /// Does what [request] asks for and returns the queue afterwards.
  ///
  /// Throws a [FormatException] when that is not possible.
  Future<Map<String, Object?>> answer(Map<String, Object?> request) async {
    final added = <int>[];
    switch (request['command']) {
      case 'status':
        break;
      case 'queue':
        final exports = await _queueMovies(request);
        added.addAll(exports.map((export) => export.id));
      case 'pause':
        if (_queue.current?.status != ExportStatus.running) {
          throw const FormatException('No export is running.');
        }
        if (!_queue.canPause) {
          throw const FormatException(
            'Exports can not be paused on this computer.',
          );
        }
        _queue.pause();
      case 'resume':
        if (_queue.current?.status != ExportStatus.paused) {
          throw const FormatException('No export is paused.');
        }
        _queue.resume();
      case 'remove':
        final id = request.field<int>('id');
        final export = _queue.items.where((item) => item.id == id).firstOrNull;
        if (export == null) {
          throw FormatException('There is no export with the id $id.');
        }
        _queue.remove(export);
      case final command:
        throw FormatException('The window does not know "$command".');
    }
    return {
      'windowOpen': true,
      'processId': pid,
      if (added.isNotEmpty) 'added': added,
      'exports': [for (final export in _queue.items) _describe(export)],
    };
  }

  static const _queueFields = {
    'command',
    'movies',
    'output',
    'directory',
    'suffix',
    'start',
    'end',
    'template',
    'strength',
    'settings',
    'changes',
  };

  Future<List<QueuedExport>> _queueMovies(Map<String, Object?> request) {
    final unknown = request.keys.toSet().difference(_queueFields);
    if (unknown.isNotEmpty) {
      throw FormatException('Movies are not queued with "${unknown.first}".');
    }
    final movies = request.field<List<Object?>>('movies') ?? const [];
    if (movies.isEmpty || movies.any((movie) => movie is! String)) {
      throw const FormatException('movies has to list the paths of movies.');
    }
    final range = TimeRange(
      start: _seconds(request, 'start'),
      end: _seconds(request, 'end'),
    );
    final start = range.startOr(Duration.zero);
    if (start.isNegative || (range.end ?? start + _tick) <= start) {
      throw const FormatException(
        'end has to come after start, which can not be below 0.',
      );
    }
    return _controller.queueMovies(
      movies.cast<String>(),
      choice: SettingsChoice.fromJson(request),
      range: range,
      output: request.field<String>('output'),
      directory: request.field<String>('directory'),
      suffix: request.field<String>('suffix') ?? defaultSuffix,
    );
  }

  static const _tick = Duration(microseconds: 1);

  static Duration? _seconds(Map<String, Object?> request, String name) =>
      switch (request.field<num>(name)) {
        final seconds? => Duration(microseconds: (seconds * 1e6).round()),
        null => null,
      };

  static Map<String, Object?> _describe(QueuedExport export) => {
    'id': export.id,
    'movie': export.sourcePath,
    'output': export.outputPath,
    'status': export.status.name,
    'percent': (export.progress.fraction * 1000).round() / 10,
    if (export.status.isActive) 'step': ?export.progress.label,
    'remainingSeconds': ?export.remaining?.inSeconds,
    'error': ?export.error,
  };
}
