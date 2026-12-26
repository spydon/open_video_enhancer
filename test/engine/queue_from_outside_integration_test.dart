@Tags(['ffmpeg'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_video_enhancer/src/app_controller.dart';
import 'package:open_video_enhancer/src/app_preferences.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_runner.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_tools.dart';
import 'package:open_video_enhancer/src/engine/video_analyzer.dart';
import 'package:open_video_enhancer/src/export_queue.dart';
import 'package:open_video_enhancer/src/window_mailbox.dart';
import 'package:open_video_enhancer/src/window_requests.dart';
import 'package:path/path.dart' as p;

/// Lets other processes queue movies in the queue of this one, which stands
/// in for the window.
void main() {
  final tools = FfmpegTools.locate();
  if (tools == null) {
    test('needs ffmpeg', () {}, skip: 'ffmpeg is not installed');
    return;
  }

  late Directory directory;
  late Map<String, String> environment;
  late WindowMailbox mailbox;
  late AppController controller;
  late WindowListener listener;

  String path(String name) => p.join(directory.path, name);

  setUp(() async {
    directory = Directory(
      Directory.systemTemp
          .createTempSync('queue_from_outside')
          .resolveSymbolicLinksSync(),
    );
    environment = {
      for (final name in ['HOME', 'XDG_CONFIG_HOME', 'APPDATA'])
        name: path('home'),
    };
    mailbox = WindowMailbox(
      Directory(
        p.join(
          AppPreferences.directoryFor(environment: environment),
          'requests',
        ),
      ),
    );
    controller = AppController(
      workDirectory: Directory(path('work'))..createSync(),
      analyzer: VideoAnalyzer(tools),
      runner: FfmpegRunner(tools),
    );
    listener = WindowListener(
      mailbox,
      WindowRequests(controller).answer,
      interval: const Duration(milliseconds: 50),
    );
    final result = await Process.run(tools.ffmpeg, [
      ...['-v', 'error', '-f', 'lavfi', '-i', 'testsrc2=s=320x240:r=25:d=1'],
      path('tåpe.mp4'),
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  });

  tearDown(() {
    listener.stop();
    controller.dispose();
    directory.deleteSync(recursive: true);
  });

  final dart = p.join(
    p.dirname(p.dirname(p.dirname(p.dirname(Platform.resolvedExecutable)))),
    'dart-sdk',
    'bin',
    Platform.isWindows ? 'dart.exe' : 'dart',
  );
  final script = p.absolute('bin', 'enhance.dart');

  Future<Process> start(List<String> arguments) => Process.start(
    dart,
    [
      '--packages=${p.absolute('.dart_tool', 'package_config.json')}',
      script,
      ...arguments,
    ],
    environment: environment,
    workingDirectory: directory.path,
  );

  Future<(int, String, String)> run(List<String> arguments) async {
    final process = await start(arguments);
    final (code, out, error) = await (
      process.exitCode,
      process.stdout.transform(utf8.decoder).join(),
      process.stderr.transform(utf8.decoder).join(),
    ).wait;
    return (code, out, error);
  }

  Future<void> waitForWindow() async {
    listener.start();
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }

  test('from the command line', () async {
    final (closedCode, closed, _) = await run(['--status']);
    expect(closedCode, 0);
    expect(jsonDecode(closed), {'windowOpen': false, 'exports': <Object>[]});
    expect((await run(['--pause'])).$1, 1);
    expect(
      (await run(['--queue', 'tåpe.mp4'])).$3,
      contains('Open the window'),
    );

    await waitForWindow();
    final (code, out, error) = await run([
      ...['--queue', '-t', 'vhs', '--suffix', ' new', 'tåpe.mp4'],
    ]);
    expect(code, 0, reason: error);
    expect(jsonDecode(out), containsPair('added', [1]));
    final export = controller.queue.items.single;
    expect(export.outputPath, path('tåpe new.mp4'));
    await export.done;
    expect(export.status, ExportStatus.done, reason: export.error);
    expect(File(export.outputPath).lengthSync(), isPositive);

    final (_, status, _) = await run(['--status']);
    expect((jsonDecode(status) as Map)['exports'], [
      allOf(containsPair('status', 'done'), containsPair('percent', 100)),
    ]);
    final (missingCode, _, missing) = await run(['--queue', 'missing.mp4']);
    expect(missingCode, 1);
    expect(missing, contains(path('missing.mp4')));
    expect((await run(['--queue'])).$1, 64);
    expect((await run(['--status', '--pause'])).$1, 64);
    expect((await run(['--suffix', 'x', 'tåpe.mp4'])).$1, 64);
  });

  test('from an AI assistant', () async {
    final server = await start(['--mcp']);
    final answers = server.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .map((line) => jsonDecode(line) as Map<String, Object?>)
        .asBroadcastStream();
    Future<Map<String, Object?>> ask(
      String method,
      Map<String, Object?> params,
    ) async {
      final answer = answers.first;
      server.stdin.add(
        utf8.encode(
          '${jsonEncode({'jsonrpc': '2.0', 'id': 1, 'method': method, 'params': params})}\n',
        ),
      );
      return (await answer)['result']! as Map<String, Object?>;
    }

    await ask('initialize', {'protocolVersion': '2025-11-25'});
    final preview = await ask('tools/call', {
      'name': 'preview_movie',
      'arguments': {
        'movie': path('tåpe.mp4'),
        'times': [0.5],
      },
    });
    expect(preview['isError'], isFalse, reason: '$preview');
    final pictures = [
      for (final part in preview['content']! as List)
        if (part case {'type': 'image', 'data': final String data})
          base64Decode(data),
    ];
    expect(pictures, hasLength(2));
    expect(pictures, everyElement(containsAllInOrder([0xff, 0xd8])));

    await waitForWindow();
    final queued = await ask('tools/call', {
      'name': 'queue_movies',
      'arguments': {
        'movies': [path('tåpe.mp4')],
        'settings': {'grain': 4},
      },
    });
    expect(queued['isError'], isFalse, reason: '$queued');
    final export = controller.queue.items.single;
    await export.done;
    expect(export.status, ExportStatus.done, reason: export.error);
    final status = await ask('tools/call', {'name': 'queue_status'});
    expect('${status['structuredContent']}', contains('status: done'));
    await server.stdin.close();
    expect(await server.exitCode, 0);
  });

  test('not with requests that nobody waits for anymore', () async {
    mailbox.directory.createSync(recursive: true);
    final old = File(p.join(mailbox.directory.path, '1_1.request'))
      ..writeAsStringSync(
        jsonEncode({
          'command': 'queue',
          'movies': [path('tåpe.mp4')],
        }),
      )
      ..setLastModifiedSync(
        DateTime.now().subtract(const Duration(minutes: 5)),
      );
    await waitForWindow();
    expect(old.existsSync(), isFalse);
    expect(controller.queue.items, isEmpty);
  });
}
