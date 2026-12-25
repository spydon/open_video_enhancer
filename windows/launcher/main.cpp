// The open-video-enhancer command: a console program that runs
// open_video_enhancer.exe, which is a windowed program, from a terminal.
//
// cmd and PowerShell do not wait for windowed programs, so on its own the
// application would return the prompt at once and write its progress over it.
// This launcher starts the application in the same console with the same
// arguments and standard streams, waits for it and returns its exit code, so
// that redirection, pipes and %ERRORLEVEL% work as for any command line tool.
#include <windows.h>

#include <cwchar>
#include <string>

namespace {

// The file name of the application, next to this launcher.
constexpr wchar_t kApplication[] = L"open_video_enhancer.exe";

// The arguments of this launcher as they were typed, without its own name, so
// that they reach the application with their quoting untouched.
const wchar_t* ArgumentsAfterProgramName(const wchar_t* command_line) {
  const wchar_t* cursor = command_line;
  if (*cursor == L'"') {
    ++cursor;
    while (*cursor != L'\0' && *cursor != L'"') {
      ++cursor;
    }
    if (*cursor == L'"') {
      ++cursor;
    }
  } else {
    while (*cursor != L'\0' && *cursor != L' ' && *cursor != L'\t') {
      ++cursor;
    }
  }
  while (*cursor == L' ' || *cursor == L'\t') {
    ++cursor;
  }
  return cursor;
}

std::wstring ApplicationPath() {
  std::wstring path(MAX_PATH, L'\0');
  for (;;) {
    DWORD length = ::GetModuleFileNameW(nullptr, path.data(),
                                        static_cast<DWORD>(path.size()));
    if (length == 0) {
      return std::wstring();
    }
    if (length < path.size()) {
      path.resize(length);
      break;
    }
    path.resize(path.size() * 2);
  }
  size_t separator = path.find_last_of(L"\\/");
  return path.substr(0, separator + 1) + kApplication;
}

// Ctrl+C reaches every process in the console. The application stops its
// export and exits on it, and the launcher keeps waiting for that exit
// instead of ending first. A handler is not inherited, unlike ignoring the
// signal with SetConsoleCtrlHandler(nullptr, TRUE), which would stop the
// application from seeing it.
BOOL WINAPI KeepWaiting(DWORD signal) {
  return signal == CTRL_C_EVENT || signal == CTRL_BREAK_EVENT;
}

void MakeInheritable(DWORD stream) {
  HANDLE handle = ::GetStdHandle(stream);
  if (handle != nullptr && handle != INVALID_HANDLE_VALUE) {
    ::SetHandleInformation(handle, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT);
  }
}

void PrintError(const wchar_t* message) {
  HANDLE stream = ::GetStdHandle(STD_ERROR_HANDLE);
  DWORD written;
  if (::WriteConsoleW(stream, message, static_cast<DWORD>(wcslen(message)),
                      &written, nullptr)) {
    return;
  }
  // The messages are plain ASCII, which a file or a pipe takes as it is.
  std::string text;
  for (const wchar_t* character = message; *character != L'\0'; ++character) {
    text.push_back(static_cast<char>(*character));
  }
  ::WriteFile(stream, text.data(), static_cast<DWORD>(text.size()), &written,
              nullptr);
}

}  // namespace

int wmain() {
  std::wstring application = ApplicationPath();
  if (application.empty() ||
      ::GetFileAttributesW(application.c_str()) == INVALID_FILE_ATTRIBUTES) {
    PrintError(L"open_video_enhancer.exe was not found next to this command.\n");
    return 1;
  }

  const wchar_t* arguments = ArgumentsAfterProgramName(::GetCommandLineW());
  std::wstring command_line = L"\"" + application + L"\" " + arguments;

  // Without arguments the application opens its window, which the terminal
  // should neither wait for nor take down when it is closed.
  if (*arguments == L'\0') {
    STARTUPINFOW startup = {};
    startup.cb = sizeof(startup);
    PROCESS_INFORMATION process = {};
    if (!::CreateProcessW(application.c_str(), command_line.data(), nullptr,
                          nullptr, FALSE, 0, nullptr, nullptr, &startup,
                          &process)) {
      PrintError(L"Open Video Enhancer could not be started.\n");
      return 1;
    }
    ::CloseHandle(process.hThread);
    ::CloseHandle(process.hProcess);
    return 0;
  }

  for (DWORD stream : {STD_INPUT_HANDLE, STD_OUTPUT_HANDLE, STD_ERROR_HANDLE}) {
    MakeInheritable(stream);
  }
  STARTUPINFOW startup = {};
  startup.cb = sizeof(startup);
  startup.dwFlags = STARTF_USESTDHANDLES;
  startup.hStdInput = ::GetStdHandle(STD_INPUT_HANDLE);
  startup.hStdOutput = ::GetStdHandle(STD_OUTPUT_HANDLE);
  startup.hStdError = ::GetStdHandle(STD_ERROR_HANDLE);

  // The application ends with the launcher, also when the terminal is closed
  // or the launcher is stopped from the task manager. Only the window that
  // --queue and --mcp open asks to be left out, see windows_process.dart.
  HANDLE job = ::CreateJobObjectW(nullptr, nullptr);
  if (job != nullptr) {
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {};
    limits.BasicLimitInformation.LimitFlags =
        JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_BREAKAWAY_OK;
    ::SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limits,
                              sizeof(limits));
  }

  PROCESS_INFORMATION process = {};
  if (!::CreateProcessW(application.c_str(), command_line.data(), nullptr,
                        nullptr, TRUE, CREATE_SUSPENDED, nullptr, nullptr,
                        &startup, &process)) {
    PrintError(L"Open Video Enhancer could not be started.\n");
    return 1;
  }
  if (job != nullptr) {
    ::AssignProcessToJobObject(job, process.hProcess);
  }
  ::SetConsoleCtrlHandler(KeepWaiting, TRUE);
  // The application writes UTF-8.
  const UINT code_page = ::GetConsoleOutputCP();
  ::SetConsoleOutputCP(CP_UTF8);
  ::ResumeThread(process.hThread);
  ::CloseHandle(process.hThread);

  ::WaitForSingleObject(process.hProcess, INFINITE);
  if (code_page != 0) {
    ::SetConsoleOutputCP(code_page);
  }
  DWORD exit_code = 1;
  ::GetExitCodeProcess(process.hProcess, &exit_code);
  ::CloseHandle(process.hProcess);
  if (job != nullptr) {
    ::CloseHandle(job);
  }
  return static_cast<int>(exit_code);
}
