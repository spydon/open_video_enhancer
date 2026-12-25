import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:open_video_enhancer/src/app_preferences.dart';
import 'package:open_video_enhancer/src/engine/output_file.dart';
import 'package:open_video_enhancer/src/windows_process.dart';
import 'package:path/path.dart' as p;

/// The folder through which other processes of this user ask the window for
/// something. Every request is a file, which is answered with another file.
///
/// Files work the same on every system and in the sandboxes of the packages,
/// need no access to the network and can only be written by this user.
class WindowMailbox {
  const WindowMailbox(this.directory);

  factory WindowMailbox.standard() => WindowMailbox(
    Directory(p.join(AppPreferences.directoryFor(), 'requests')),
  );

  final Directory directory;

  static const _request = '.request';
  static const _reply = '.reply';

  /// How old a request or a reply can be before nobody waits for it anymore.
  static const _lifetime = Duration(minutes: 2);

  File _file(String id, String extension) =>
      File(p.join(directory.path, '$id$extension'));

  /// Locked by the window for as long as it is open. The system unlocks it
  /// when the window ends in any way.
  File get _lock => File(p.join(directory.path, 'window.lock'));

  /// Locks the mailbox for this process, null when another one has it.
  RandomAccessFile? _take() {
    directory.createSync(recursive: true);
    final file = _lock.openSync(mode: FileMode.append);
    try {
      return file..lockSync();
    } on FileSystemException {
      file.closeSync();
      return null;
    }
  }

  /// Whether a window is open.
  bool get isAttended {
    final lock = _take();
    lock?.closeSync();
    return lock == null;
  }

  /// Writes [contents] under another name first, so that the other side never
  /// reads half of it.
  void _write(File file, Map<String, Object?> contents) {
    File('${file.path}.new')
      ..writeAsStringSync(jsonEncode(contents), flush: true)
      ..renameSync(file.path);
  }
}

/// Answers the requests in a [WindowMailbox] for as long as the window is
/// open. When there are several windows, the one that opened first does.
class WindowListener {
  WindowListener(
    this._mailbox,
    this._answer, {
    this._interval = const Duration(milliseconds: 500),
  });

  final WindowMailbox _mailbox;

  /// Returns the answer to a request, or throws a [FormatException].
  final Future<Map<String, Object?>> Function(Map<String, Object?> request)
  _answer;
  final Duration _interval;

  RandomAccessFile? _lock;
  Timer? _timer;

  void start() => _timer = Timer(_interval, _check);

  void stop() {
    _timer?.cancel();
    _timer = null;
    _lock?.closeSync();
    _lock = null;
  }

  Future<void> _check() async {
    try {
      if ((_lock ??= _mailbox._take()) != null) {
        await _answerAll();
      }
    } on FileSystemException {
      // Without a folder to write to, the window only listens to its user.
    }
    if (_timer != null) {
      start();
    }
  }

  Future<void> _answerAll() async {
    final files = [
      for (final entry in _mailbox.directory.listSync())
        if (entry is File && !p.equals(entry.path, _mailbox._lock.path)) entry,
    ]..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final stat = file.statSync();
      if (stat.type == FileSystemEntityType.notFound) {
        continue;
      }
      if (DateTime.now().difference(stat.modified) > WindowMailbox._lifetime) {
        deleteQuietly(file);
      } else if (p.extension(file.path) == WindowMailbox._request) {
        final contents = file.readAsStringSync();
        file.deleteSync();
        _mailbox._write(
          _mailbox._file(
            p.basenameWithoutExtension(file.path),
            WindowMailbox._reply,
          ),
          await _reply(contents),
        );
      }
    }
  }

  Future<Map<String, Object?>> _reply(String contents) async {
    try {
      return switch (jsonDecode(contents)) {
        final Map<String, Object?> request => {
          'result': await _answer(request),
        },
        _ => throw const FormatException('The request is not an object.'),
      };
    } on FormatException catch (error) {
      return {'error': error.message};
    } on Object catch (error) {
      return {'error': '$error'};
    }
  }
}

/// Why the window did not do what it was asked for.
class WindowException implements Exception {
  const WindowException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Asks the window for something from another process.
class WindowClient {
  WindowClient(
    this._mailbox, {
    this._openWindow = _openThisApplication,
    this._openingTime = const Duration(seconds: 45),
    this._answerTime = const Duration(seconds: 90),
  });

  factory WindowClient.standard() => WindowClient(WindowMailbox.standard());

  final WindowMailbox _mailbox;
  final Future<void> Function() _openWindow;
  final Duration _openingTime;
  final Duration _answerTime;

  static const _interval = Duration(milliseconds: 100);
  static final _random = Random();

  /// Sends [request] and returns the answer. Paths in it can be relative to
  /// the current directory. Only a request to queue movies opens the window.
  ///
  /// Throws a [WindowException] when the window refuses or does not answer.
  Future<Map<String, Object?>> send(Map<String, Object?> request) async {
    try {
      if (!_mailbox.isAttended) {
        switch (request['command']) {
          case 'queue':
            await _open();
          case 'status':
            return {'windowOpen': false, 'exports': const <Object?>[]};
          default:
            throw const WindowException('Open Video Enhancer is not open.');
        }
      }
      return await _ask(_withWholePaths(request));
    } on FileSystemException catch (error) {
      throw WindowException('The window can not be reached. $error');
    }
  }

  Future<void> _open() async {
    await _openWindow();
    if (!await _waitUntil(() => _mailbox.isAttended, _openingTime)) {
      throw const WindowException(
        'The window of Open Video Enhancer did not open. Open it and try '
        'again.',
      );
    }
  }

  Future<Map<String, Object?>> _ask(Map<String, Object?> request) async {
    final id =
        '${DateTime.now().microsecondsSinceEpoch}_${_random.nextInt(1 << 32)}';
    final asked = _mailbox._file(id, WindowMailbox._request);
    final reply = _mailbox._file(id, WindowMailbox._reply);
    _mailbox._write(asked, request);
    if (!await _waitUntil(reply.existsSync, _answerTime)) {
      deleteQuietly(asked);
      throw const WindowException(
        'The window of Open Video Enhancer did not answer. Look at the '
        'status before trying again.',
      );
    }
    final answer = jsonDecode(reply.readAsStringSync());
    deleteQuietly(reply);
    return switch (answer) {
      {'result': final Map<String, Object?> result} => result,
      {'error': final String error} => throw WindowException(error),
      _ => throw const WindowException('The answer can not be read.'),
    };
  }

  static Future<bool> _waitUntil(
    bool Function() condition,
    Duration longest,
  ) async {
    final waited = Stopwatch()..start();
    while (!condition()) {
      if (waited.elapsed > longest) {
        return false;
      }
      await Future<void>.delayed(_interval);
    }
    return true;
  }

  /// The window has another current directory than this process.
  static Map<String, Object?> _withWholePaths(Map<String, Object?> request) {
    Object? whole(Object? path) => path is String && path.isNotEmpty
        ? p.normalize(p.absolute(path))
        : path;
    return {
      for (final MapEntry(:key, :value) in request.entries)
        key: switch ((key, value)) {
          ('movies', final List<Object?> movies) => [
            for (final movie in movies) whole(movie),
          ],
          ('output' || 'directory', _) => whole(value),
          ('settings' || 'changes', final Map<String, Object?> settings)
              when settings.containsKey('customLut') =>
            {...settings, 'customLut': whole(settings['customLut'])},
          _ => value,
        },
    };
  }

  static Future<void> _openThisApplication() async {
    final executable = Platform.resolvedExecutable;
    if (p.basenameWithoutExtension(executable).startsWith('dart')) {
      throw const WindowException('Open the window first.');
    }
    if (Platform.isMacOS) {
      final bundle = p.dirname(p.dirname(p.dirname(executable)));
      // This process counts as the application too, so without -n macOS
      // would not start another one.
      await Process.run('open', ['-n', bundle]);
      return;
    }
    if (Platform.isWindows && startOutsideJob(executable)) {
      return;
    }
    // What runs inside an AppImage goes away when this process ends.
    final environment = Platform.environment;
    final image = switch ((environment['APPIMAGE'], environment['APPDIR'])) {
      (final image?, final directory?) when p.isWithin(directory, executable) =>
        image,
      _ => null,
    };
    await Process.start(
      image ?? executable,
      const [],
      workingDirectory: p.dirname(image ?? executable),
      mode: ProcessStartMode.detached,
    );
  }
}
