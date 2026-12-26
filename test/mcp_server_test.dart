import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';
import 'package:open_video_enhancer/src/mcp_server.dart';
import 'package:open_video_enhancer/src/movie_previews.dart';
import 'package:open_video_enhancer/src/settings_choice.dart';
import 'package:open_video_enhancer/src/window_mailbox.dart';

class _FakeWindow implements WindowClient {
  final requests = <Map<String, Object?>>[];

  @override
  Future<Map<String, Object?>> send(Map<String, Object?> request) async {
    requests.add(request);
    if (request['command'] == 'pause') {
      throw const WindowException('No export is running.');
    }
    return {'windowOpen': true, 'exports': const <Object?>[]};
  }
}

class _FakePreviews implements MoviePreviews {
  SettingsChoice? choice;
  List<Duration>? times;

  @override
  Future<MoviePreview> render(
    String path, {
    SettingsChoice choice = const SettingsChoice(),
    List<Duration>? times,
  }) async {
    if (path == '/missing.mov') {
      throw const FormatException('Could not open /missing.mov.');
    }
    this.choice = choice;
    this.times = times;
    return MoviePreview(
      info: VideoInfo(
        path: path,
        duration: const Duration(seconds: 90),
        width: 720,
        height: 576,
        frameRateNumerator: 25,
        frameRateDenominator: 1,
      ),
      settings: const EnhanceSettings(denoise: 60),
      frames: [
        ComparedFrame(
          time: const Duration(milliseconds: 1500),
          before: Uint8List.fromList([1, 2]),
          after: Uint8List.fromList([3, 4]),
        ),
      ],
    );
  }
}

void main() {
  late _FakeWindow window;
  late _FakePreviews previews;

  setUp(() {
    window = _FakeWindow();
    previews = _FakePreviews();
  });

  Future<List<Map<String, Object?>>> talk(
    List<Object> messages, {
    bool hasTools = true,
  }) async {
    final output = StringBuffer();
    final input = [
      for (final message in messages)
        message is String ? message : jsonEncode(message),
    ].map((line) => utf8.encode('$line\n'));
    await McpServer(
      window: window,
      presets: () => const [SavedPreset('Mine', EnhanceSettings())],
      previews: hasTools ? previews : null,
      version: '1.2.3',
    ).serve(Stream.fromIterable(input), output);
    return [
      for (final line in const LineSplitter().convert('$output'))
        jsonDecode(line) as Map<String, Object?>,
    ];
  }

  Map<String, Object?> request(String method, [Map<String, Object?>? params]) =>
      {'jsonrpc': '2.0', 'id': 7, 'method': method, 'params': ?params};

  Map<String, Object?> meta(String version) => {
    '_meta': {
      'io.modelcontextprotocol/protocolVersion': version,
      'io.modelcontextprotocol/clientCapabilities': <String, Object?>{},
    },
  };

  test('greets clients that begin with a handshake', () async {
    final answers = await talk([
      request('initialize', {'protocolVersion': '2025-06-18'}),
      {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
      request('initialize', {'protocolVersion': '1999-01-01'}),
      request('ping'),
      request('tools/list'),
    ]);
    expect(answers, hasLength(4));
    final [known, unknown, ping, list] = [
      for (final answer in answers) answer['result']! as Map<String, Object?>,
    ];
    expect(known['protocolVersion'], '2025-06-18');
    expect(known['serverInfo'], containsPair('version', '1.2.3'));
    expect(unknown['protocolVersion'], '2025-11-25');
    expect(ping, isEmpty);
    expect(list.keys, ['tools']);
  });

  test('answers clients without a handshake', () async {
    final [discovered, listed, refused, incomplete] = await talk([
      request('server/discover', meta('2026-07-28')),
      request('tools/list', meta('2026-07-28')),
      request('tools/list', meta('2999-01-01')),
      request('server/discover'),
    ]);
    expect(discovered['result'], containsPair('resultType', 'complete'));
    expect(
      (discovered['result']! as Map)['supportedVersions'],
      contains('2026-07-28'),
    );
    expect(listed['result'], containsPair('cacheScope', 'public'));
    expect((refused['error']! as Map)['code'], -32022);
    expect((incomplete['error']! as Map)['code'], -32602);
  });

  test('passes the tools on to the window', () async {
    final answers = await talk([
      request('tools/call', {
        'name': 'queue_movies',
        'arguments': {
          'movies': ['/a.mov'],
          'settings': {'denoise': 60},
          'command': 'remove',
        },
      }),
      request('tools/call', {'name': 'pause_export'}),
      request('tools/call', {'name': 'list_templates'}),
    ]);
    expect(window.requests.first, {
      'movies': ['/a.mov'],
      'changes': {'denoise': 60},
      'command': 'queue',
    });
    final [queued, paused, templates] = [
      for (final answer in answers) answer['result']! as Map<String, Object?>,
    ];
    expect(queued['isError'], isFalse);
    expect(queued['structuredContent'], containsPair('windowOpen', true));
    expect(paused['isError'], isTrue);
    expect('${paused['content']}', contains('No export is running.'));
    expect(
      templates['structuredContent'],
      containsPair('savedPresets', ['Mine']),
    );
  });

  Map<String, Object?> preview(Map<String, Object?> arguments) =>
      request('tools/call', {'name': 'preview_movie', 'arguments': arguments});

  test('shows a movie before and after', () async {
    final [answer] = await talk([
      preview({
        'movie': '/a.mov',
        'times': [1.5],
        'template': 'vhs',
        'strength': 'gentle',
        'settings': {'denoise': 60},
      }),
    ]);
    expect(previews.times, [const Duration(milliseconds: 1500)]);
    expect(previews.choice?.toJson(), {
      'template': 'vhs',
      'strength': 'gentle',
      'changes': {'denoise': 60},
    });
    final result = answer['result']! as Map<String, Object?>;
    expect(result['isError'], isFalse);
    final content = (result['content']! as List).cast<Map<String, Object?>>();
    expect(
      [for (final part in content) part['type']],
      ['text', 'text', 'image', 'text', 'image'],
    );
    final facts =
        jsonDecode('${content.first['text']}') as Map<String, Object?>;
    expect(facts, containsPair('seconds', 90));
    expect(facts['settings'], containsPair('denoise', 60));
    expect(content[1]['text'], 'At 1.5 seconds, original:');
    expect(content[2], containsPair('data', base64Encode([1, 2])));
    expect(content[4], containsPair('data', base64Encode([3, 4])));
    expect(content[4], containsPair('mimeType', 'image/jpeg'));
    expect(window.requests, isEmpty);
  });

  test('tells why there is no preview', () async {
    final failures = [
      ...await talk([
        preview({'movie': '/missing.mov'}),
        preview({}),
        preview({
          'movie': '/a.mov',
          'times': ['start'],
        }),
        preview({'movie': '/a.mov', 'strength': 'brutal'}),
      ]),
      ...await talk([
        preview({'movie': '/a.mov'}),
      ], hasTools: false),
    ].map((answer) => answer['result']! as Map<String, Object?>);
    expect(failures.map((result) => result['isError']), everyElement(isTrue));
    expect(failures.map((result) => '${result['content']}'), [
      contains('Could not open /missing.mov.'),
      contains('movie has to be'),
      contains('times has to list'),
      contains('strength has to be'),
      contains('ffmpeg was not found'),
    ]);
  });

  test('reports what it does not understand', () async {
    final answers = await talk([
      'not json',
      '[]',
      request('resources/list'),
      request('tools/call', {'name': 'dance'}),
    ]);
    expect(
      [for (final answer in answers) (answer['error']! as Map)['code']],
      [-32700, -32600, -32601, -32602],
    );
    expect(answers.last['id'], 7);
  });
}
