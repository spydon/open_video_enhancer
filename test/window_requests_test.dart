import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_video_enhancer/src/app_controller.dart';
import 'package:open_video_enhancer/src/engine/enhance_settings.dart';
import 'package:open_video_enhancer/src/engine/video_info.dart';
import 'package:open_video_enhancer/src/window_requests.dart';
import 'package:path/path.dart' as p;

import 'fakes.dart';

void main() {
  late Directory directory;
  late FakeRunner runner;
  late FakeAnalyzer analyzer;
  late AppController controller;
  late WindowRequests requests;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('window_requests');
    runner = FakeRunner()..completesRuns = false;
    analyzer = FakeAnalyzer(tapeAnalysis);
    controller = AppController(
      workDirectory: directory,
      analyzer: analyzer,
      runner: runner,
    );
    requests = WindowRequests(controller);
  });

  tearDown(() {
    controller.dispose();
    directory.deleteSync(recursive: true);
  });

  Future<Map<String, Object?>> queue([Map<String, Object?> more = const {}]) =>
      requests.answer({
        'command': 'queue',
        'movies': ['/movies/a.mov', '/movies/b.mov'],
        'directory': directory.path,
        ...more,
      });

  List<Map<String, Object?>> exports(Map<String, Object?> answer) =>
      (answer['exports']! as List).cast();

  Matcher refuses(String reason) => throwsA(
    isFormatException.having((e) => e.message, 'message', contains(reason)),
  );

  test('queue movies and tell how far they are', () async {
    final answer = await queue({
      'changes': {'saturation': 42},
      'start': 10,
      'end': 40.5,
    });
    expect(answer['added'], [1, 2]);
    expect(
      [for (final export in exports(answer)) export['output']],
      [
        p.join(directory.path, 'a_enhanced.mp4'),
        p.join(directory.path, 'b_enhanced.mp4'),
      ],
    );
    await pumpEventQueue();
    expect(
      analyzer.ranges.single,
      const TimeRange(
        start: Duration(seconds: 10),
        end: Duration(milliseconds: 40500),
      ),
    );
    expect(runner.runs.single.arguments.join(' '), contains('s=1.42'));
    runner.runs.single.report(0.25);
    await pumpEventQueue();
    final [first, second] = exports(
      await requests.answer({'command': 'status'}),
    );
    expect(first, containsPair('status', 'running'));
    expect(first, containsPair('percent', 25));
    expect(first, containsPair('remainingSeconds', 37));
    expect(second, containsPair('status', 'waiting'));
    expect(controller.sourcePath, isNull);
    expect(controller.settings, const EnhanceSettings());
  });

  test('pause, resume and remove exports', () async {
    expect(requests.answer({'command': 'pause'}), refuses('No export'));
    await queue();
    await pumpEventQueue();
    Future<Object?> firstStatus(Map<String, Object?> request) async =>
        exports(await requests.answer(request)).first['status'];
    expect(await firstStatus({'command': 'pause'}), 'paused');
    expect(runner.runs.single.isPaused, isTrue);
    expect(await firstStatus({'command': 'resume'}), 'running');
    final left = exports(await requests.answer({'command': 'remove', 'id': 1}));
    expect(left.single['id'], 2);
    expect(runner.runs.first.isCancelled, isTrue);
    expect(
      requests.answer({'command': 'remove', 'id': 1}),
      refuses('no export with the id 1'),
    );
  });

  test('add nothing when something is wrong', () async {
    analyzer.unreadable = {'/movies/b.mov'};
    await expectLater(queue(), refuses('Could not open /movies/b.mov'));
    analyzer.unreadable = const {};
    final existing = File(p.join(directory.path, 'there.mp4'))
      ..writeAsStringSync('earlier');
    for (final (more, reason) in [
      ({'template': 'betamax'}, 'no template'),
      ({'movies': <String>[]}, 'movies'),
      (
        {
          'movies': [3],
        },
        'movies',
      ),
      ({'folder': '/movies'}, 'folder'),
      ({'start': 5, 'end': 5}, 'end has to come after start'),
      ({'start': -1}, 'end has to come after start'),
      ({'start': 6000}, 'past the end'),
      ({'directory': p.join(directory.path, 'missing')}, 'does not exist'),
      ({'output': existing.path}, 'single movie'),
      (
        {
          'movies': ['/movies/a.mov'],
          'directory': null,
          'output': existing.path,
        },
        'exists already',
      ),
    ]) {
      await expectLater(queue(more), refuses(reason), reason: '$more');
    }
    expect(requests.answer({'command': 'dance'}), refuses('dance'));
    expect(controller.queue.items, isEmpty);
    expect(existing.readAsStringSync(), 'earlier');
  });
}
