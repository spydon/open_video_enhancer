import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/mcp_server.dart';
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

void main() {
  late _FakeWindow window;

  setUp(() => window = _FakeWindow());

  Future<List<Map<String, Object?>>> talk(List<Object> messages) async {
    final output = StringBuffer();
    final input = [
      for (final message in messages)
        message is String ? message : jsonEncode(message),
    ].map((line) => utf8.encode('$line\n'));
    await McpServer(
      window: window,
      presets: () => const [SavedPreset('Mine', EnhanceSettings())],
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
