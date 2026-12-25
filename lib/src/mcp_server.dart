import 'dart:async';
import 'dart:convert';

import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/output_file.dart';
import 'package:open_video_enhancer/src/settings_choice.dart';
import 'package:open_video_enhancer/src/window_mailbox.dart';

/// Lets AI assistants use the queue of the window through the Model Context
/// Protocol, with one JSON-RPC message per line.
class McpServer {
  McpServer({
    required this._window,
    required this._presets,
    required this._version,
  });

  final WindowClient _window;
  final List<SavedPreset> Function() _presets;
  final String _version;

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
      'something particular.';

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
        'content': [
          {'type': 'text', 'text': jsonEncode(result)},
        ],
        'structuredContent': result,
        'isError': false,
      };
    } on WindowException catch (error) {
      return {
        'content': [
          {'type': 'text', 'text': error.message},
        ],
        'isError': true,
      };
    }
  }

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

  static const _tools = [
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
          'template': {
            'type': 'string',
            'description':
                'A template or a saved preset from list_templates. Leave it '
                'out to use the template that fits each movie best.',
          },
          'strength': {
            'type': 'string',
            'enum': ['gentle', 'balanced', 'strong'],
            'description':
                'How strongly a template is applied, balanced by default.',
          },
          'settings': {
            'type': 'object',
            'description':
                'Single settings to change on top of the template, by the '
                'names in list_templates, such as {"denoise": 60}. Amounts go '
                'from 0 to 100, warmth, brightness, contrast, saturation and '
                'midtones from -100 to 100, and trims from 0 to 15 percent.',
          },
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
