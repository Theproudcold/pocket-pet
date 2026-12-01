#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "pocket_pet_bridge.h"
#include "utils.h"

namespace {

// RAII 单实例互斥锁保护：确保多路径退出均释放并关闭句柄（兼容 _HAS_EXCEPTIONS=0）
struct ScopedSingleInstanceMutex {
  HANDLE handle = nullptr;
  bool owns_lock = false;

  ~ScopedSingleInstanceMutex() {
    if (handle != nullptr) {
      if (owns_lock) {
        ::ReleaseMutex(handle);
      }
      ::CloseHandle(handle);
    }
  }
};

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // 单实例互斥锁：防止双开竞争读写 pocket_pet_state.json，重复启动自动唤起并前置已有实例
  ScopedSingleInstanceMutex single_instance;
  single_instance.handle =
      ::CreateMutexW(nullptr, TRUE, kSingleInstanceMutexName);
  if (single_instance.handle != nullptr &&
      ::GetLastError() == ERROR_ALREADY_EXISTS) {
    const UINT activate_msg =
        ::RegisterWindowMessageW(kActivateInstanceMessageName);
    HWND existing_hwnd =
        ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"Pocket Pet");
    if (existing_hwnd != nullptr) {
      DWORD existing_pid = 0;
      ::GetWindowThreadProcessId(existing_hwnd, &existing_pid);
      if (existing_pid != 0) {
        ::AllowSetForegroundWindow(existing_pid);
      }
      ::PostMessageW(existing_hwnd, activate_msg, 0, 0);
    } else if (activate_msg != 0) {
      ::PostMessageW(HWND_BROADCAST, activate_msg, 0, 0);
    }
    return EXIT_SUCCESS;
  }
  single_instance.owns_lock = (single_instance.handle != nullptr);

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(48, 48);
  Win32Window::Size size(980, 680);
  if (!window.Create(L"Pocket Pet", origin, size)) {
    ::CoUninitialize();
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
