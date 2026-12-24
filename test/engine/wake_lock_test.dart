import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_video_enhancer/src/engine/wake_lock.dart';

void main() {
  test('acquires once and releases what it acquired', () async {
    final log = <String>[];
    final lock = WakeLock(() async {
      log.add('acquire');
      return () async => log.add('release');
    });

    await lock.hold();
    await lock.hold();
    expect(log, ['acquire']);

    await lock.release();
    await lock.release();
    expect(log, ['acquire', 'release']);
  });

  test('releases a lock that was still being acquired', () async {
    final acquired = Completer<ReleaseWakeLock?>();
    var isReleased = false;
    final lock = WakeLock(() => acquired.future);

    unawaited(lock.hold());
    await pumpEventQueue();
    final released = lock.release();
    acquired.complete(() async => isReleased = true);
    await released;

    expect(isReleased, isTrue);
  });

  test('goes on when the computer cannot be kept awake', () async {
    final unsupported = WakeLock(() async => null);
    final failing = WakeLock(() => throw const OSError('no such program'));

    for (final lock in [unsupported, failing]) {
      await lock.hold();
      await lock.release();
    }
  });

  test('keeps macOS awake until it is released', () async {
    Future<bool> isAwake() async {
      final result = await Process.run('pmset', ['-g', 'assertions']);
      return '${result.stdout}'.contains('on behalf of Process ID $pid');
    }

    final lock = WakeLock.ofThisComputer();
    await lock.hold();
    addTearDown(lock.release);
    for (var i = 0; i < 50 && !await isAwake(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(await isAwake(), isTrue);

    await lock.release();
    expect(await isAwake(), isFalse);
  }, testOn: 'mac-os');
}
