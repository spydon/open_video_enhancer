import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_runner.dart';
import 'package:open_video_enhancer/src/engine/output_file.dart';
import 'package:open_video_enhancer/src/json_fields.dart';
import 'package:open_video_enhancer/src/movie_previews.dart';
import 'package:open_video_enhancer/src/settings_choice.dart';
import 'package:open_video_enhancer/src/window_mailbox.dart';

/// Lets AI assistants use the queue of the window through the Model Context
/// Protocol, with one JSON-RPC message per line.
class McpServer {
  McpServer({
    required this._window,
    required this._presets,
    required this._version,
    this._previews,
  });

  final WindowClient _window;
  final List<SavedPreset> Function() _presets;
  final String _version;

  /// Null when ffmpeg was not found.
  final MoviePreviews? _previews;

  /// The version in which every request carries the version of the protocol.
  static const _statelessVersion = '2026-07-28';

  /// The versions that begin with a handshake, the latest first.
  static const _handshakeVersions = [
    '2025-11-25',
    '2025-06-18',
    '2025-03-26',
    '2024-11-05',
  ];

  static const _versions = [_statelessVersion, ..._handshakeVersions];

  static const _metaPrefix = 'io.modelcontextprotocol/';

  static const _instructions =
      'Open Video Enhancer cleans up the picture and the sound of movies. '
      'Movies are added to a queue in its window, where the user sees them '
      'and their progress and can also add, pause and remove exports. The '
      'original movies are never changed. Exports run one after the other and '
      'can take longer than the movie plays, so call queue_movies once and '
      'look at queue_status now and then. Without a template, the one that '
      'fits each movie best is chosen, which is right unless the user wants '
      'something particular. To choose settings by eye, look at '
      'preview_movie, change them and look again before the movie is queued.';

  Map<String, Object?> get _serverInfo => {
    'name': 'open-video-enhancer',
    'title': 'Open Video Enhancer',
    'version': _version,
  };

  static const _capabilities = {'tools': <String, Object?>{}};

  /// Answers the messages of [input] on [output] until [input] ends.
  Future<void> serve(Stream<List<int>> input, StringSink output) async {
    final lines = input
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());
    await for (final line in lines) {
      if (line.trim().isEmpty) {
        continue;
      }
      if (await _answer(line) case final answer?) {
        output.writeln(jsonEncode(answer));
      }
    }
  }

  Future<Map<String, Object?>?> _answer(String line) async {
    Object? id;
    try {
      final Object? message;
      try {
        message = jsonDecode(line);
      } on FormatException {
        throw const _McpError(-32700, 'The message is not JSON.');
      }
      if (message is! Map<String, Object?>) {
        throw const _McpError(-32600, 'The message is not an object.');
      }
      id = message['id'];
      final method = message['method'];
      if (id == null || method is! String) {
        // A notification, or an answer to something that was never asked.
        return null;
      }
      final params = switch (message['params']) {
        final Map<String, Object?> params => params,
        null => const <String, Object?>{},
        _ => throw const _McpError(-32602, 'params is not an object.'),
      };
      final isStateless = _checkVersion(method, params);
      return {
        'jsonrpc': '2.0',
        'id': id,
        'result': {
          if (isStateless) 'resultType': 'complete',
          ...await _result(method, params, isStateless: isStateless),
        },
      };
    } on _McpError catch (error) {
      return {
        'jsonrpc': '2.0',
        'id': id,
        'error': {
          'code': error.code,
          'message': error.message,
          'data': ?error.data,
        },
      };
    }
  }

  /// Whether the request says which version it uses, as those without a
  /// handshake do.
  bool _checkVersion(String method, Map<String, Object?> params) {
    final meta = params['_meta'];
    final version = meta is Map<String, Object?>
        ? meta['${_metaPrefix}protocolVersion']
        : null;
    if (version == null) {
      if (method == 'server/discover') {
        throw const _McpError(-32602, 'The protocol version is missing.');
      }
      return false;
    }
    if (!_versions.contains(version)) {
      throw _McpError(-32022, 'Unsupported protocol version', {
        'supported': _versions,
        'requested': version,
      });
    }
    if ((meta! as Map)['${_metaPrefix}clientCapabilities'] is! Map) {
      throw const _McpError(-32602, 'The client capabilities are missing.');
    }
    return true;
  }

  Future<Map<String, Object?>> _result(
    String method,
    Map<String, Object?> params, {
    required bool isStateless,
  }) async {
    const cached = {'ttlMs': 3600000, 'cacheScope': 'public'};
    return switch (method) {
      'server/discover' => {
        'supportedVersions': _versions,
        'capabilities': _capabilities,
        'instructions': _instructions,
        '_meta': {'${_metaPrefix}serverInfo': _serverInfo},
        ...cached,
      },
      'initialize' => {
        'protocolVersion':
            _handshakeVersions.contains(params['protocolVersion'])
            ? params['protocolVersion']
            : _handshakeVersions.first,
        'capabilities': _capabilities,
        'serverInfo': _serverInfo,
        'instructions': _instructions,
      },
      'ping' => const {},
      'tools/list' => {'tools': _tools, if (isStateless) ...cached},
      'tools/call' => await _call(params),
      _ => throw _McpError(-32601, 'Unknown method: $method'),
    };
  }

  Future<Map<String, Object?>> _call(Map<String, Object?> params) async {
    final arguments = switch (params['arguments']) {
      final Map<String, Object?> arguments => arguments,
      null => const <String, Object?>{},
      _ => throw const _McpError(-32602, 'arguments is not an object.'),
    };
    if (params['name'] == 'preview_movie') {
      return _preview(arguments);
    }
    final command = switch (params['name']) {
      'queue_movies' => 'queue',
      'queue_status' => 'status',
      'pause_export' => 'pause',
      'resume_export' => 'resume',
      'remove_export' => 'remove',
      'list_templates' => null,
      final name => throw _McpError(-32602, 'Unknown tool: $name'),
    };
    try {
      final result = command == null
          ? _templates()
          : await _window.send({
              for (final MapEntry(:key, :value) in arguments.entries)
                key == 'settings' ? 'changes' : key: value,
              'command': command,
            });
      return {
        'content': [_text(jsonEncode(result))],
        'structuredContent': result,
        'isError': false,
      };
    } on WindowException catch (error) {
      return _failure(error.message);
    }
  }

  static Map<String, Object?> _failure(String message) => {
    'content': [_text(message)],
    'isError': true,
  };

  Future<Map<String, Object?>> _preview(Map<String, Object?> arguments) async {
    final previews = _previews;
    if (previews == null) {
      return _failure(
        'ffmpeg was not found. Choose where it is in the window first.',
      );
    }
    try {
      final movie = arguments.field<String>('movie');
      if (movie == null) {
        throw const FormatException('movie has to be the path of a movie.');
      }
      final times = arguments.field<List<Object?>>('times');
      if (times != null && times.any((time) => time is! num)) {
        throw const FormatException('times has to list seconds.');
      }
      final preview = await previews.render(
        movie,
        choice: SettingsChoice.fromJson({
          'template': arguments['template'],
          'strength': arguments['strength'],
          'changes': arguments['settings'],
        }),
        times: times
            ?.cast<num>()
            .map((time) => Duration(microseconds: (time * 1e6).round()))
            .toList(),
      );
      return {
        'content': [
          _text(
            jsonEncode({
              'movie': movie,
              'seconds': _inSeconds(preview.info.duration),
              'width': preview.info.width,
              'height': preview.info.height,
              'settings': preview.settings.toJson(),
            }),
          ),
          for (final frame in preview.frames) ...[
            _text('At ${_inSeconds(frame.time)} seconds, original:'),
            _picture(frame.before),
            _text('At ${_inSeconds(frame.time)} seconds, enhanced:'),
            _picture(frame.after),
          ],
        ],
        'isError': false,
      };
    } on FormatException catch (error) {
      return _failure(error.message);
    } on FfmpegException catch (error) {
      return _failure('The preview could not be rendered. $error');
    }
  }

  static double _inSeconds(Duration time) => time.inMilliseconds / 1000;

  static Map<String, Object?> _text(String text) => {
    'type': 'text',
    'text': text,
  };

  static Map<String, Object?> _picture(Uint8List jpeg) => {
    'type': 'image',
    'data': base64Encode(jpeg),
    'mimeType': 'image/jpeg',
  };

  Map<String, Object?> _templates() => {
    'templates': [
      for (final medium in Medium.values)
        {'name': medium.name, 'description': medium.label},
    ],
    'savedPresets': [for (final preset in _presets()) preset.name],
    'strengths': [for (final strength in Strength.values) strength.name],
    'settings': {
      for (final MapEntry(:key, :value)
          in const EnhanceSettings().toJson().entries)
        key: {'default': value, 'values': ?settingValues[key]},
    },
  };

  static const _noArguments = {
    'type': 'object',
    'properties': <String, Object?>{},
    'additionalProperties': false,
  };

  static const _settingsProperties = {
    'template': {
      'type': 'string',
      'description':
          'A template or a saved preset from list_templates. Leave it '
          'out to use the template that fits each movie best.',
    },
    'strength': {
      'type': 'string',
      'enum': ['gentle', 'balanced', 'strong'],
      'description': 'How strongly a template is applied, balanced by default.',
    },
    'settings': {
      'type': 'object',
      'description':
          'Single settings to change on top of the template, by the '
          'names in list_templates, such as {"denoise": 60}. Amounts go '
          'from 0 to 100, warmth, brightness, contrast, saturation and '
          'midtones from -100 to 100, and trims from 0 to 15 percent.',
    },
  };

  static const _tools = [
    {
      'name': 'preview_movie',
      'title': 'Preview a movie',
      'description':
          'Shows frames of a movie, each one untouched and as it is exported '
          'with a template and settings, to judge the settings by eye. Also '
          'returns every setting that was used. The first preview of a movie '
          'takes longest, because the movie is measured. Nothing is queued '
          'or written.',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'movie': {
            'type': 'string',
            'description': 'The absolute path of the movie.',
          },
          'times': {
            'type': 'array',
            'items': {'type': 'number'},
            'minItems': 1,
            'maxItems': MoviePreviews.maximumFrames,
            'description':
                'Where to look in the movie, in seconds. Three spots across '
                'the movie when left out.',
          },
          ..._settingsProperties,
        },
        'required': ['movie'],
        'additionalProperties': false,
      },
      'annotations': {'readOnlyHint': true, 'openWorldHint': false},
    },
    {
      'name': 'queue_movies',
      'title': 'Queue movies',
      'description':
          'Adds movies to the export queue in the window of Open Video '
          'Enhancer, which is opened when it is not, and returns at once. '
          'Nothing is added when one of the movies can not be read. Existing '
          'files are never replaced.',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'movies': {
            'type': 'array',
            'items': {'type': 'string'},
            'minItems': 1,
            'description': 'The absolute paths of the movies.',
          },
          ..._settingsProperties,
          'directory': {
            'type': 'string',
            'description':
                'The absolute path of an existing folder to write to. '
                'Defaults to the folder of each movie.',
          },
          'suffix': {
            'type': 'string',
            'description':
                'What is added to the names of the movies, $defaultSuffix by '
                'default.',
          },
          'output': {
            'type': 'string',
            'description':
                'The absolute path of the file to write, only for a single '
                'movie and instead of directory and suffix.',
          },
          'start': {
            'type': 'number',
            'description': 'Where to start in the movies, in seconds.',
          },
          'end': {
            'type': 'number',
            'description': 'Where to stop in the movies, in seconds.',
          },
        },
        'required': ['movies'],
        'additionalProperties': false,
      },
      'annotations': {
        'readOnlyHint': false,
        'destructiveHint': false,
        'idempotentHint': false,
        'openWorldHint': false,
      },
    },
    {
      'name': 'queue_status',
      'title': 'Show the queue',
      'description':
          'Returns every export in the queue with its id, status (waiting, '
          'running, paused, done or failed), percent, remaining seconds and '
          'error, including those the user added.',
      'inputSchema': _noArguments,
      'annotations': {'readOnlyHint': true, 'openWorldHint': false},
    },
    {
      'name': 'pause_export',
      'title': 'Pause',
      'description':
          'Pauses the running export. The ones after it keep waiting. Not '
          'possible on Windows.',
      'inputSchema': _noArguments,
      'annotations': {
        'readOnlyHint': false,
        'destructiveHint': false,
        'openWorldHint': false,
      },
    },
    {
      'name': 'resume_export',
      'title': 'Resume',
      'description': 'Lets the paused export go on.',
      'inputSchema': _noArguments,
      'annotations': {
        'readOnlyHint': false,
        'destructiveHint': false,
        'openWorldHint': false,
      },
    },
    {
      'name': 'remove_export',
      'title': 'Remove an export',
      'description':
          'Removes an export from the queue. One that is running is stopped '
          'and what was written of it is deleted, a finished movie is kept. '
          'Only remove what the user wants removed.',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'id': {
            'type': 'integer',
            'description': 'The id of the export in queue_status.',
          },
        },
        'required': ['id'],
        'additionalProperties': false,
      },
      'annotations': {
        'readOnlyHint': false,
        'destructiveHint': true,
        'openWorldHint': false,
      },
    },
    {
      'name': 'list_templates',
      'title': 'List the templates',
      'description':
          'Returns the built-in templates, the presets the user saved, and '
          'every setting with its default and the values it takes.',
      'inputSchema': _noArguments,
      'annotations': {'readOnlyHint': true, 'openWorldHint': false},
    },
  ];
}

class _McpError implements Exception {
  const _McpError(this.code, this.message, [this.data]);

  final int code;
  final String message;
  final Map<String, Object?>? data;
}
