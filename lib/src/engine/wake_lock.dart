import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:ffi/ffi.dart';

/// Lets the computer fall asleep on its own again.
typedef ReleaseWakeLock = Future<void> Function();

/// Keeps the computer from falling asleep on its own while it is held. The
/// screen may still turn off, and the user can still put the computer to
/// sleep.
class WakeLock {
  WakeLock(this._acquire);

  /// The wake lock of the system this runs on. Where the system offers none,
  /// holding it does nothing.
  factory WakeLock.ofThisComputer() =>
      WakeLock(switch (Platform.operatingSystem) {
        'macos' => _caffeinate,
        'windows' => _powerRequest,
        'linux' => _inhibitSuspend,
        _ => () async => null,
      });

  /// Keeps the computer awake, or returns null when that is not possible.
  final Future<ReleaseWakeLock?> Function() _acquire;

  ReleaseWakeLock? _release;
  var _isWanted = false;
  Future<void> _changes = Future.value();

  /// Keeps the computer awake until [release]. A computer that cannot be
  /// kept awake is no reason to fail, so this never throws.
  Future<void> hold() => _change(isWanted: true);

  Future<void> release() => _change(isWanted: false);

  /// Applies the changes one after the other, so that a release waits for
  /// the hold before it, and skips those that are outdated by then.
  Future<void> _change({required bool isWanted}) {
    _isWanted = isWanted;
    return _changes = _changes.then((_) async {
      try {
        if (_isWanted) {
          _release ??= await _acquire();
        } else {
          final release = _release;
          _release = null;
          await release?.call();
        }
      } on Object {
        return;
      }
    });
  }
}

const _application = 'Open Video Enhancer';
const _reason = 'Exporting a movie';

/// Ends on its own together with this process.
Future<ReleaseWakeLock?> _caffeinate() async {
  final process = await Process.start('/usr/bin/caffeinate', [
    '-i',
    '-w',
    '$pid',
  ]);
  return () async {
    process.kill();
    await process.exitCode;
  };
}

/// Asks the desktop portal, which also works inside a Flatpak or a Snap, and
/// systemd where there is no portal.
Future<ReleaseWakeLock?> _inhibitSuspend() async {
  try {
    return await _inhibitWithPortal();
  } on Object {
    return _inhibitWithSystemd();
  }
}

/// The portal lets go when the connection closes, also when this process
/// ends without closing it.
Future<ReleaseWakeLock> _inhibitWithPortal() async {
  const suspend = 4;
  final client = DBusClient.session();
  try {
    await client
        .callMethod(
          destination: 'org.freedesktop.portal.Desktop',
          path: DBusObjectPath('/org/freedesktop/portal/desktop'),
          interface: 'org.freedesktop.portal.Inhibit',
          name: 'Inhibit',
          values: [
            const DBusString(''),
            const DBusUint32(suspend),
            DBusDict.stringVariant({'reason': const DBusString(_reason)}),
          ],
          replySignature: DBusSignature('o'),
        )
        .timeout(const Duration(seconds: 5));
  } on Object {
    await client.close();
    rethrow;
  }
  return client.close;
}

/// Holds the lock for as long as `cat` runs, which ends when its input is
/// closed, also when this process ends without closing it.
Future<ReleaseWakeLock?> _inhibitWithSystemd() async {
  final process = await Process.start('systemd-inhibit', [
    '--what=idle',
    '--who=$_application',
    '--why=$_reason',
    '--mode=block',
    'cat',
  ]);
  unawaited(process.stdout.drain<void>());
  unawaited(process.stderr.drain<void>());
  unawaited(process.stdin.done.then<void>((_) {}, onError: (Object _) {}));
  return () async {
    await process.stdin.close();
    await process.exitCode;
  };
}

/// The `REASON_CONTEXT` of Windows with a simple reason. The union it ends
/// with has room for a localized reason, which is larger.
final class _ReasonContext extends Struct {
  @Uint32()
  external int version;

  @Uint32()
  external int flags;

  external Pointer<Utf16> reason;

  @Array(2)
  external Array<Uint64> unused;
}

/// Windows drops the request when this process ends.
Future<ReleaseWakeLock?> _powerRequest() async {
  const simpleReason = 1;
  const systemRequired = 1;
  const invalidHandle = -1;
  final kernel = DynamicLibrary.open('kernel32.dll');
  final create = kernel
      .lookupFunction<
        IntPtr Function(Pointer<_ReasonContext>),
        int Function(Pointer<_ReasonContext>)
      >('PowerCreateRequest');
  final set = kernel
      .lookupFunction<Int32 Function(IntPtr, Int32), int Function(int, int)>(
        'PowerSetRequest',
      );
  final close = kernel
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
  final request = using((arena) {
    final context = arena<_ReasonContext>();
    context.ref
      ..version = 0
      ..flags = simpleReason
      ..reason = '$_application: $_reason'.toNativeUtf16(allocator: arena);
    return create(context);
  });
  if (request == invalidHandle) {
    return null;
  }
  if (set(request, systemRequired) == 0) {
    close(request);
    return null;
  }
  return () async {
    close(request);
  };
}
