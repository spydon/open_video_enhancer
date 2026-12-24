import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_video_enhancer/src/engine/ffmpeg_plan.dart';
import 'package:open_video_enhancer/src/engine/wake_lock.dart';
import 'package:open_video_enhancer/src/export_queue.dart';
import 'package:path/path.dart' as p;

import 'fakes.dart';

void main() {
  late Directory directory;
  late FakeRunner runner;
  late List<String> log;
  late ExportQueue queue;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('export_queue_test');
    runner = FakeRunner()..completesRuns = false;
    log = [];
    queue = ExportQueue(
      runner: () => runner,
      onFailed: (_, _) {},
      wakeLock: WakeLock(() async {
        log.add('awake');
        return () async => log.add('asleep');
      }),
    );
  });

  tearDown(() => directory.deleteSync(recursive: true));

  QueuedExport add(String name) {
    final outputPath = p.join(directory.path, name);
    const total = Duration(seconds: 100);
    return queue.add(
      sourcePath: '/movies/tape.mov',
      outputPath: outputPath,
      total: total,
      plan: () async => FfmpegPlan.single(
        FfmpegStep(label: 'Export', arguments: [outputPath], duration: total),
      ),
    );
  }

  group('keeping the computer awake', () {
    test('lasts from the first export to the last', () async {
      expect(log, isEmpty);
      add('first.mp4');
      add('second.mp4');
      await pumpEventQueue();
      expect(log, ['awake']);

      runner.runs.first.complete();
      await pumpEventQueue();
      expect(runner.runs, hasLength(2));
      expect(log, ['awake']);

      runner.runs.last.complete();
      await pumpEventQueue();
      expect(log, ['awake', 'asleep']);
      queue.dispose();
    });

    test('stops while the export is paused', () async {
      add('movie.mp4');
      await pumpEventQueue();

      queue.pause();
      await pumpEventQueue();
      expect(log, ['awake', 'asleep']);

      queue.resume();
      await pumpEventQueue();
      expect(log, ['awake', 'asleep', 'awake']);
      queue.dispose();
    });

    test('stops when the export fails', () async {
      add('movie.mp4');
      await pumpEventQueue();

      runner.runs.single.fail('broken');
      await pumpEventQueue();
      expect(log, ['awake', 'asleep']);
      queue.dispose();
    });

    test('stops when the export is removed', () async {
      final export = add('movie.mp4');
      await pumpEventQueue();

      queue.remove(export);
      await pumpEventQueue();
      expect(log, ['awake', 'asleep']);
      queue.dispose();
    });

    test('stops when the queue is disposed', () async {
      add('movie.mp4');
      await pumpEventQueue();

      queue.dispose();
      await pumpEventQueue();
      expect(log, ['awake', 'asleep']);
    });
  });
}
