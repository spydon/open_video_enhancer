import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

/// The `STARTUPINFOW` of Windows.
final class _StartupInfo extends Struct {
  @Uint32()
  external int size;

  external Pointer<Utf16> reserved;
  external Pointer<Utf16> desktop;
  external Pointer<Utf16> title;

  @Array(8)
  external Array<Uint32> window;

  @Array(2)
  external Array<Uint16> showWindow;

  external Pointer<Uint8> reservedBytes;

  @Array(3)
  external Array<IntPtr> standardStreams;
}

/// The `PROCESS_INFORMATION` of Windows.
final class _ProcessInformation extends Struct {
  @IntPtr()
  external int process;

  @IntPtr()
  external int thread;

  @Uint32()
  external int processId;

  @Uint32()
  external int threadId;
}

/// Starts [executable] so that it keeps running when the console launcher in
/// `windows/launcher` ends, which takes everything else that was started
/// through it down. Returns false when Windows does not allow that.
bool startOutsideJob(String executable) {
  const detachedProcess = 0x00000008;
  const breakawayFromJob = 0x01000000;
  final kernel = DynamicLibrary.open('kernel32.dll');
  final create = kernel
      .lookupFunction<
        Int32 Function(
          Pointer<Utf16>,
          Pointer<Utf16>,
          Pointer<Void>,
          Pointer<Void>,
          Int32,
          Uint32,
          Pointer<Void>,
          Pointer<Utf16>,
          Pointer<_StartupInfo>,
          Pointer<_ProcessInformation>,
        ),
        int Function(
          Pointer<Utf16>,
          Pointer<Utf16>,
          Pointer<Void>,
          Pointer<Void>,
          int,
          int,
          Pointer<Void>,
          Pointer<Utf16>,
          Pointer<_StartupInfo>,
          Pointer<_ProcessInformation>,
        )
      >('CreateProcessW');
  final close = kernel
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
  return using((arena) {
    final startup = arena<_StartupInfo>()..ref.size = sizeOf<_StartupInfo>();
    final information = arena<_ProcessInformation>();
    final started = create(
      executable.toNativeUtf16(allocator: arena),
      '"$executable"'.toNativeUtf16(allocator: arena),
      nullptr,
      nullptr,
      0,
      detachedProcess | breakawayFromJob,
      nullptr,
      p.dirname(executable).toNativeUtf16(allocator: arena),
      startup,
      information,
    );
    if (started == 0) {
      return false;
    }
    close(information.ref.thread);
    close(information.ref.process);
    return true;
  });
}
