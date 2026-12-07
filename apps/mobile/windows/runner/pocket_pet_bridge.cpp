#include "pocket_pet_bridge.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <mmsystem.h>
#include <shellapi.h>
#include <wincrypt.h>

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <string>
#include <utility>
#include <vector>

#include "resource.h"
#include "utils.h"

namespace {

#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif
#ifndef DWMWA_BORDER_COLOR
#define DWMWA_BORDER_COLOR 34
#endif
#ifndef DWMWA_COLOR_DEFAULT
#define DWMWA_COLOR_DEFAULT 0xFFFFFFFF
#endif

constexpr UINT kTrayIconId = 1;
constexpr UINT kTrayCallbackMessage = WM_APP + 101;
constexpr UINT_PTR kDragTimerId = 201;
constexpr UINT_PTR kMouseMonitorTimerId = 202;
constexpr UINT_PTR kScheduleTimerId = 203;
constexpr UINT kDragTimerIntervalMs = 16;
constexpr UINT kMouseMonitorIntervalMs = 33;
constexpr UINT kScheduleTimerIntervalMs = 15000;
constexpr UINT kMenuCommandIdBase = 1001;

// UTF-8 转 UTF-16（无异常安全实现，兼容 MSVC /W4 /WX 与 _HAS_EXCEPTIONS=0）
std::wstring Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) {
    return std::wstring();
  }
  const int src_len = static_cast<int>(utf8.size());
  const int target_len =
      ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), src_len, nullptr, 0);
  if (target_len <= 0) {
    return std::wstring();
  }
  std::wstring wide(static_cast<size_t>(target_len), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), src_len, wide.data(),
                        target_len);
  return wide;
}

// 安全复制并截断 UTF-16 文本至定长数组，保证末尾严格 NUL 结尾且不触发 CRT 安全警告
void CopyWideTruncated(wchar_t* dest, size_t capacity, const std::wstring& src) {
  if (!dest || capacity == 0) return;
  const size_t copy_len = std::min(src.size(), capacity - 1);
  for (size_t i = 0; i < copy_len; ++i) {
    dest[i] = src[i];
  }
  dest[copy_len] = L'\0';
}

std::string TrimAscii(const std::string& input) {
  size_t start = 0;
  while (start < input.size() &&
         std::isspace(static_cast<unsigned char>(input[start]))) {
    ++start;
  }
  size_t end = input.size();
  while (end > start &&
         std::isspace(static_cast<unsigned char>(input[end - 1]))) {
    --end;
  }
  return input.substr(start, end - start);
}

bool HasHttpOrHttpsScheme(const std::string& url) {
  auto starts_with_ci = [&url](const char* prefix, size_t len) {
    if (url.size() < len) return false;
    for (size_t i = 0; i < len; ++i) {
      if (std::tolower(static_cast<unsigned char>(url[i])) != prefix[i]) {
        return false;
      }
    }
    return true;
  };
  return starts_with_ci("https://", 8) || starts_with_ci("http://", 7);
}

bool IsSafeCueKey(const std::string& key) {
  if (key.empty() || key.size() > 64) return false;
  return std::all_of(key.begin(), key.end(), [](unsigned char ch) {
    return (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '_';
  });
}

// 校验原生安全凭据键名（仅允许 ASCII 小写字母、数字、_ . -，禁止 .. 回溯）
bool IsSafeSecretKey(const std::string& key) {
  if (key.empty() || key.size() > 64) return false;
  if (key.find("..") != std::string::npos) return false;
  return std::all_of(key.begin(), key.end(), [](unsigned char ch) {
    return (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') ||
           ch == '_' || ch == '.' || ch == '-';
  });
}

std::wstring GetWideEnvVar(const wchar_t* name) {
  const DWORD len = ::GetEnvironmentVariableW(name, nullptr, 0);
  if (len == 0) {
    return std::wstring();
  }
  std::wstring value(static_cast<size_t>(len), L'\0');
  const DWORD written = ::GetEnvironmentVariableW(name, value.data(), len);
  if (written == 0 || written >= len) {
    return std::wstring();
  }
  value.resize(static_cast<size_t>(written));
  return value;
}

bool EnsureDirectoryExists(const std::wstring& dir_path) {
  if (dir_path.empty()) return false;
  if (::CreateDirectoryW(dir_path.c_str(), nullptr) != FALSE) {
    return true;
  }
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    const DWORD attrs = ::GetFileAttributesW(dir_path.c_str());
    return attrs != INVALID_FILE_ATTRIBUTES &&
           (attrs & FILE_ATTRIBUTE_DIRECTORY) != 0;
  }
  return false;
}

std::wstring GetSecureVaultFilePath(const std::string& key, bool ensure_dirs) {
  if (!IsSafeSecretKey(key)) {
    return std::wstring();
  }
  std::wstring base_dir = GetWideEnvVar(L"LOCALAPPDATA");
  if (base_dir.empty()) {
    base_dir = GetWideEnvVar(L"APPDATA");
  }
  if (base_dir.empty()) {
    base_dir = GetWideEnvVar(L"USERPROFILE");
  }
  if (base_dir.empty()) {
    return std::wstring();
  }
  while (!base_dir.empty() &&
         (base_dir.back() == L'\\' || base_dir.back() == L'/')) {
    base_dir.pop_back();
  }
  if (base_dir.empty()) {
    return std::wstring();
  }
  const std::wstring app_dir = base_dir + L"\\PocketPet";
  const std::wstring vault_dir = app_dir + L"\\vault";
  if (ensure_dirs) {
    if (!EnsureDirectoryExists(app_dir) || !EnsureDirectoryExists(vault_dir)) {
      return std::wstring();
    }
  }
  const std::wstring wide_key = Utf16FromUtf8(key);
  if (wide_key.empty()) {
    return std::wstring();
  }
  return vault_dir + L"\\" + wide_key + L".dpapi";
}

bool WriteBytesAtomically(const std::wstring& target_path,
                          const BYTE* data,
                          DWORD size) {
  if (!data || size == 0) return false;
  const std::wstring tmp_path = target_path + L".tmp";
  HANDLE file_handle = ::CreateFileW(tmp_path.c_str(), GENERIC_WRITE, 0,
                                     nullptr, CREATE_ALWAYS,
                                     FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file_handle == INVALID_HANDLE_VALUE) {
    return false;
  }
  DWORD total_written = 0;
  bool write_ok = true;
  while (total_written < size) {
    DWORD chunk = 0;
    if (!::WriteFile(file_handle, data + total_written, size - total_written,
                     &chunk, nullptr) ||
        chunk == 0) {
      write_ok = false;
      break;
    }
    total_written += chunk;
  }
  if (write_ok) {
    ::FlushFileBuffers(file_handle);
  }
  ::CloseHandle(file_handle);
  if (!write_ok) {
    ::DeleteFileW(tmp_path.c_str());
    return false;
  }
  if (::MoveFileExW(tmp_path.c_str(), target_path.c_str(),
                    MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH) ==
      FALSE) {
    ::DeleteFileW(tmp_path.c_str());
    return false;
  }
  return true;
}

bool ReadBytesFromFile(const std::wstring& file_path,
                       std::vector<BYTE>* out_bytes) {
  if (!out_bytes) return false;
  out_bytes->clear();
  HANDLE file_handle = ::CreateFileW(file_path.c_str(), GENERIC_READ,
                                     FILE_SHARE_READ, nullptr, OPEN_EXISTING,
                                     FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file_handle == INVALID_HANDLE_VALUE) {
    return false;
  }
  LARGE_INTEGER file_size{};
  if (::GetFileSizeEx(file_handle, &file_size) == FALSE ||
      file_size.QuadPart <= 0 || file_size.QuadPart > 131072LL) {
    ::CloseHandle(file_handle);
    return false;
  }
  const DWORD expected = static_cast<DWORD>(file_size.QuadPart);
  out_bytes->resize(static_cast<size_t>(expected));
  DWORD total_read = 0;
  bool read_ok = true;
  while (total_read < expected) {
    DWORD chunk = 0;
    if (!::ReadFile(file_handle, out_bytes->data() + total_read,
                    expected - total_read, &chunk, nullptr)) {
      read_ok = false;
      break;
    }
    if (chunk == 0) {
      break;
    }
    total_read += chunk;
  }
  ::CloseHandle(file_handle);
  if (!read_ok || total_read != expected) {
    out_bytes->clear();
    return false;
  }
  return true;
}

std::string GetStringArg(const flutter::EncodableMap* args,
                         const char* key_name,
                         const std::string& default_value = std::string()) {
  if (!args) return default_value;
  const auto it = args->find(flutter::EncodableValue(std::string(key_name)));
  if (it == args->end()) return default_value;
  const auto* val = std::get_if<std::string>(&it->second);
  return val ? *val : default_value;
}

bool GetBoolArg(const flutter::EncodableMap* args,
                const char* key_name,
                bool default_value) {
  if (!args) return default_value;
  const auto it = args->find(flutter::EncodableValue(std::string(key_name)));
  if (it == args->end()) return default_value;
  const auto* val = std::get_if<bool>(&it->second);
  return val ? *val : default_value;
}

std::optional<bool> GetOptionalBoolArg(const flutter::EncodableMap* args,
                                       const char* key_name) {
  if (!args) return std::nullopt;
  const auto it = args->find(flutter::EncodableValue(std::string(key_name)));
  if (it == args->end()) return std::nullopt;
  if (const auto* val = std::get_if<bool>(&it->second)) {
    return *val;
  }
  return std::nullopt;
}

int GetIntArg(const flutter::EncodableMap* args,
              const char* key_name,
              int default_value) {
  if (!args) return default_value;
  const auto it = args->find(flutter::EncodableValue(std::string(key_name)));
  if (it == args->end()) return default_value;
  if (const auto* val32 = std::get_if<int32_t>(&it->second)) {
    return static_cast<int>(*val32);
  }
  if (const auto* val64 = std::get_if<int64_t>(&it->second)) {
    return static_cast<int>(*val64);
  }
  if (const auto* vald = std::get_if<double>(&it->second)) {
    return static_cast<int>(std::lround(*vald));
  }
  return default_value;
}

int64_t GetInt64Arg(const flutter::EncodableMap* args,
                    const char* key_name,
                    int64_t default_value) {
  if (!args) return default_value;
  const auto it = args->find(flutter::EncodableValue(std::string(key_name)));
  if (it == args->end()) return default_value;
  if (const auto* val64 = std::get_if<int64_t>(&it->second)) {
    return *val64;
  }
  if (const auto* val32 = std::get_if<int32_t>(&it->second)) {
    return static_cast<int64_t>(*val32);
  }
  if (const auto* vald = std::get_if<double>(&it->second)) {
    return static_cast<int64_t>(std::llround(*vald));
  }
  return default_value;
}

std::optional<double> GetOptionalDoubleArg(const flutter::EncodableMap* args,
                                           const char* key_name) {
  if (!args) return std::nullopt;
  const auto it = args->find(flutter::EncodableValue(std::string(key_name)));
  if (it == args->end()) return std::nullopt;
  if (const auto* vald = std::get_if<double>(&it->second)) {
    return *vald;
  }
  if (const auto* val32 = std::get_if<int32_t>(&it->second)) {
    return static_cast<double>(*val32);
  }
  if (const auto* val64 = std::get_if<int64_t>(&it->second)) {
    return static_cast<double>(*val64);
  }
  return std::nullopt;
}

double GetDoubleArg(const flutter::EncodableMap* args,
                    const char* key_name,
                    double default_value) {
  return GetOptionalDoubleArg(args, key_name).value_or(default_value);
}

std::wstring GetExecutableDirectory() {
  std::wstring buffer(MAX_PATH, L'\0');
  DWORD length = 0;
  for (;;) {
    length = ::GetModuleFileNameW(nullptr, buffer.data(),
                                  static_cast<DWORD>(buffer.size()));
    if (length == 0) {
      return std::wstring();
    }
    if (length < buffer.size()) {
      buffer.resize(length);
      break;
    }
    buffer.resize(buffer.size() * 2);
  }
  const size_t slash = buffer.find_last_of(L"\\/");
  if (slash == std::wstring::npos) {
    return std::wstring();
  }
  return buffer.substr(0, slash);
}

int64_t CurrentEpochMs() {
  FILETIME ft{};
  ::GetSystemTimeAsFileTime(&ft);
  ULARGE_INTEGER uli{};
  uli.LowPart = ft.dwLowDateTime;
  uli.HighPart = ft.dwHighDateTime;
  constexpr uint64_t kEpochDiff100Ns = 116444736000000000ULL;
  if (uli.QuadPart <= kEpochDiff100Ns) {
    return 0;
  }
  return static_cast<int64_t>((uli.QuadPart - kEpochDiff100Ns) / 10000ULL);
}

double GetScaleFactorForMonitor(HMONITOR monitor) {
  if (!monitor) return 1.0;
  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  return dpi > 0 ? static_cast<double>(dpi) / 96.0 : 1.0;
}

double GetWindowScaleFactor(HWND hwnd) {
  HMONITOR monitor = nullptr;
  if (hwnd && ::IsWindow(hwnd)) {
    monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  }
  if (!monitor) {
    const POINT pt{0, 0};
    monitor = ::MonitorFromPoint(pt, MONITOR_DEFAULTTOPRIMARY);
  }
  return GetScaleFactorForMonitor(monitor);
}

RECT GetWorkAreaForWindow(HWND hwnd) {
  HMONITOR monitor = nullptr;
  if (hwnd && ::IsWindow(hwnd)) {
    monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  }
  if (!monitor) {
    const POINT pt{0, 0};
    monitor = ::MonitorFromPoint(pt, MONITOR_DEFAULTTOPRIMARY);
  }
  MONITORINFO mi{};
  mi.cbSize = sizeof(mi);
  if (monitor && ::GetMonitorInfoW(monitor, &mi)) {
    return mi.rcWork;
  }
  RECT fallback{0, 0, 1440, 900};
  ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &fallback, 0);
  return fallback;
}

RECT GetWorkAreaContainingPoint(POINT pt) {
  HMONITOR monitor = ::MonitorFromPoint(pt, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi{};
  mi.cbSize = sizeof(mi);
  if (monitor && ::GetMonitorInfoW(monitor, &mi)) {
    return mi.rcWork;
  }
  RECT fallback{0, 0, 1440, 900};
  ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &fallback, 0);
  return fallback;
}

// 与 Flutter DesktopPetScalePreset 严格等比对齐的逻辑窗口尺寸
SIZE GetMiniLogicalSizeForScale(double scale) {
  if (scale <= 0.90) {
    return SIZE{256, 292};
  }
  if (scale >= 1.12) {
    return SIZE{336, 376};
  }
  return SIZE{296, 332};
}

// 将物理窗口原点安全钳位至对应显示器的工作区（允许透明边缘微贴屏边，保持宠物主体完全可见）
POINT ClampMiniOriginPhysical(POINT origin, SIZE size, const RECT& work) {
  const int inset_x = static_cast<int>(std::lround(size.cx * 0.14));
  const int inset_bottom = static_cast<int>(std::lround(size.cy * 0.11));
  const int inset_top = static_cast<int>(std::lround(size.cy * 0.12));

  const int raw_min_x = work.left - inset_x;
  const int raw_max_x = work.right - size.cx + inset_x;
  const int raw_min_y = work.top - inset_top;
  const int raw_max_y = work.bottom - size.cy + inset_bottom;

  const int min_x = std::min(raw_min_x, raw_max_x);
  const int max_x = std::max(raw_min_x, raw_max_x);
  const int min_y = std::min(raw_min_y, raw_max_y);
  const int max_y = std::max(raw_min_y, raw_max_y);

  return POINT{
      std::clamp(static_cast<int>(origin.x), min_x, max_x),
      std::clamp(static_cast<int>(origin.y), min_y, max_y),
  };
}

// 将标准窗口矩形限制在工作区可见范围内（至少保证标题栏可拖动）
RECT ClampStandardRectToWork(const RECT& rect, const RECT& work) {
  const int work_w = std::max(320, static_cast<int>(work.right - work.left));
  const int work_h = std::max(240, static_cast<int>(work.bottom - work.top));
  const int width = std::min(static_cast<int>(rect.right - rect.left), work_w);
  const int height = std::min(static_cast<int>(rect.bottom - rect.top), work_h);
  const int left = std::clamp(static_cast<int>(rect.left),
                              static_cast<int>(work.left),
                              static_cast<int>(work.right) - width);
  const int top = std::clamp(static_cast<int>(rect.top),
                             static_cast<int>(work.top),
                             static_cast<int>(work.bottom) - height);
  return RECT{left, top, left + width, top + height};
}

bool IsPrimaryMouseButtonPressed() {
  const int vk =
      ::GetSystemMetrics(SM_SWAPBUTTON) != 0 ? VK_RBUTTON : VK_LBUTTON;
  return (::GetAsyncKeyState(vk) & 0x8000) != 0;
}

double ClampDouble(double v, double lo, double hi) {
  return std::max(lo, std::min(hi, v));
}

struct EnumMonitorContext {
  flutter::EncodableList* screens = nullptr;
  double primary_height = 900.0;
};

BOOL CALLBACK CollectMonitorRectProc(HMONITOR monitor,
                                     HDC /*hdc*/,
                                     LPRECT /*rect*/,
                                     LPARAM data) {
  auto* ctx = reinterpret_cast<EnumMonitorContext*>(data);
  if (!ctx || !ctx->screens) return TRUE;
  MONITORINFO mi{};
  mi.cbSize = sizeof(mi);
  if (!::GetMonitorInfoW(monitor, &mi)) return TRUE;

  const double scale = GetScaleFactorForMonitor(monitor);
  flutter::EncodableMap entry;
  entry[flutter::EncodableValue("x")] =
      flutter::EncodableValue(static_cast<double>(mi.rcWork.left) / scale);
  entry[flutter::EncodableValue("y")] = flutter::EncodableValue(
      (ctx->primary_height - static_cast<double>(mi.rcWork.bottom)) / scale);
  entry[flutter::EncodableValue("width")] = flutter::EncodableValue(
      static_cast<double>(mi.rcWork.right - mi.rcWork.left) / scale);
  entry[flutter::EncodableValue("height")] = flutter::EncodableValue(
      static_cast<double>(mi.rcWork.bottom - mi.rcWork.top) / scale);
  ctx->screens->push_back(flutter::EncodableValue(entry));
  return TRUE;
}

void AppendCommandMenuItem(HMENU menu,
                           std::vector<std::string>& commands,
                           const std::wstring& title,
                           const std::string& command,
                           bool checked = false) {
  const UINT id =
      kMenuCommandIdBase + static_cast<UINT>(commands.size());
  commands.push_back(command);
  const UINT flags = MF_STRING | (checked ? MF_CHECKED : MF_UNCHECKED);
  ::AppendMenuW(menu, flags, id, title.c_str());
}

void AppendSubmenu(HMENU parent, HMENU submenu, const std::wstring& title) {
  ::AppendMenuW(parent, MF_POPUP, reinterpret_cast<UINT_PTR>(submenu),
                title.c_str());
}

void ApplyDwmMiniStyling(HWND hwnd, bool mini_mode) {
  if (!hwnd || !::IsWindow(hwnd)) return;
  if (mini_mode) {
    const DWORD corner_pref = 2;  // DWMWCP_ROUND (Windows 11+)
    ::DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, &corner_pref,
                            sizeof(corner_pref));
    const COLORREF border_color = RGB(0xE7, 0xE3, 0xDC);
    ::DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, &border_color,
                            sizeof(border_color));
  } else {
    const DWORD corner_pref = 0;  // DWMWCP_DEFAULT
    ::DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, &corner_pref,
                            sizeof(corner_pref));
    const COLORREF border_color = DWMWA_COLOR_DEFAULT;
    ::DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, &border_color,
                            sizeof(border_color));
  }
}

}  // namespace

PocketPetWindowsBridge::PocketPetWindowsBridge(
    flutter::BinaryMessenger* messenger,
    HWND hwnd)
    : hwnd_(hwnd) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "com.pocketpet/native_bridge",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) { HandleMethodCall(call, std::move(result)); });

  taskbar_created_msg_ = ::RegisterWindowMessageW(L"TaskbarCreated");
  activate_instance_msg_ =
      ::RegisterWindowMessageW(kActivateInstanceMessageName);
  ::InitializeCriticalSection(&audio_lock_);
  InitTrayIcon();
}

PocketPetWindowsBridge::~PocketPetWindowsBridge() {
  StopAudioRecording(true);
  ::DeleteCriticalSection(&audio_lock_);
  StopPetMouseMonitor();
  if (hwnd_ && ::IsWindow(hwnd_)) {
    ::KillTimer(hwnd_, kDragTimerId);
    ::KillTimer(hwnd_, kScheduleTimerId);
  }
  RemoveTrayIcon();
  if (channel_) {
    channel_->SetMethodCallHandler(nullptr);
    channel_.reset();
  }
}

bool PocketPetWindowsBridge::ShouldInterceptClose() const {
  return !allow_exit_ && close_workbench_to_tray_ && tray_added_;
}

void PocketPetWindowsBridge::HideToTray() {
  if (!hwnd_ || !::IsWindow(hwnd_)) return;
  EndDesktopPetDrag(true);
  StopPetMouseMonitor();
  ::ShowWindow(hwnd_, SW_HIDE);
  if (!is_mini_mode_) {
    SendDesktopCommand("workbench_hidden");
  }
}

std::optional<LRESULT> PocketPetWindowsBridge::HandleWindowMessage(
    HWND hwnd,
    UINT message,
    WPARAM wparam,
    LPARAM lparam) {
  if (taskbar_created_msg_ != 0 && message == taskbar_created_msg_) {
    tray_added_ = false;
    EnsureTrayIconAdded();
    return 0;
  }

  if (activate_instance_msg_ != 0 && message == activate_instance_msg_) {
    RestoreAndFocusWindow();
    return 0;
  }

  if (message == kTrayCallbackMessage) {
    const UINT event_id = LOWORD(static_cast<DWORD>(lparam));
    if (event_id == NIN_SELECT || event_id == NIN_KEYSELECT ||
        event_id == WM_LBUTTONDBLCLK) {
      RestoreAndFocusWindow();
      return 0;
    }
    if (event_id == WM_CONTEXTMENU) {
      if (!tray_menu_open_) {
        tray_menu_open_ = true;
        ShowTrayContextMenu();
        tray_menu_open_ = false;
      }
      return 0;
    }
    if (event_id == NIN_BALLOONUSERCLICK) {
      const std::string route = last_notification_route_.empty()
                                    ? std::string("pocketpet://inbox")
                                    : last_notification_route_;
      last_notification_route_.clear();
      DispatchNotificationRoute(route);
      return 0;
    }
    return 0;
  }

  if (message == WM_TIMER) {
    if (wparam == kDragTimerId) {
      TickDesktopPetDrag();
      return 0;
    }
    if (wparam == kMouseMonitorTimerId) {
      TickPetMouseMonitor();
      return 0;
    }
    if (wparam == kScheduleTimerId) {
      CheckScheduledNotifications();
      return 0;
    }
  }

  if (message == WM_GETMINMAXINFO) {
    ::DefWindowProcW(hwnd, message, wparam, lparam);
    auto* mmi = reinterpret_cast<MINMAXINFO*>(lparam);
    if (mmi) {
      const double scale = GetWindowScaleFactor(hwnd);
      const int min_w = static_cast<int>(
          std::lround((is_mini_mode_ ? 200.0 : 760.0) * scale));
      const int min_h = static_cast<int>(
          std::lround((is_mini_mode_ ? 220.0 : 540.0) * scale));
      mmi->ptMinTrackSize.x =
          std::max(mmi->ptMinTrackSize.x, static_cast<LONG>(min_w));
      mmi->ptMinTrackSize.y =
          std::max(mmi->ptMinTrackSize.y, static_cast<LONG>(min_h));
    }
    return 0;
  }

  return std::nullopt;
}

void PocketPetWindowsBridge::InitTrayIcon() {
  tray_icon_ = reinterpret_cast<HICON>(::LoadImageW(
      ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      0, 0, LR_DEFAULTSIZE | LR_SHARED));
  EnsureTrayIconAdded();
}

bool PocketPetWindowsBridge::EnsureTrayIconAdded() {
  if (tray_added_ || !hwnd_ || !::IsWindow(hwnd_)) {
    return tray_added_;
  }
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(NOTIFYICONDATAW);
  nid.hWnd = hwnd_;
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  nid.uCallbackMessage = kTrayCallbackMessage;
  nid.hIcon = tray_icon_;
  CopyWideTruncated(nid.szTip, ARRAYSIZE(nid.szTip), L"Pocket Pet · 釉丸");

  if (!::Shell_NotifyIconW(NIM_ADD, &nid)) {
    return false;
  }
  nid.uVersion = NOTIFYICON_VERSION_4;
  ::Shell_NotifyIconW(NIM_SETVERSION, &nid);
  tray_added_ = true;
  return true;
}

void PocketPetWindowsBridge::RemoveTrayIcon() {
  if (!tray_added_ || !hwnd_) return;
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(NOTIFYICONDATAW);
  nid.hWnd = hwnd_;
  nid.uID = kTrayIconId;
  ::Shell_NotifyIconW(NIM_DELETE, &nid);
  tray_added_ = false;
}

void PocketPetWindowsBridge::ShowTrayContextMenu() {
  if (!hwnd_ || !::IsWindow(hwnd_)) return;
  HMENU menu = ::CreatePopupMenu();
  if (!menu) return;

  std::vector<std::string> commands;
  const bool current_topmost =
      is_mini_mode_ ? pet_always_on_top_ : standard_always_on_top_;

  AppendCommandMenuItem(menu, commands, L"打开工作台", "tray_open_workbench");
  AppendCommandMenuItem(menu, commands, L"迷你桌宠模式", "tray_toggle_mini",
                        is_mini_mode_);
  AppendCommandMenuItem(menu, commands, L"始终置顶", "tray_toggle_topmost",
                        current_topmost);
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendCommandMenuItem(menu, commands, L"打开待拍板信箱", "open_inbox");
  AppendCommandMenuItem(menu, commands, L"打开设置", "open_settings");
  AppendCommandMenuItem(menu, commands, L"打开 Web 控制台", "open_console");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendCommandMenuItem(menu, commands, L"退出 Pocket Pet", "quit_app");

  POINT pt{};
  ::GetCursorPos(&pt);
  ::SetForegroundWindow(hwnd_);
  const UINT selected = static_cast<UINT>(::TrackPopupMenuEx(
      menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, pt.x, pt.y, hwnd_,
      nullptr));
  ::PostMessageW(hwnd_, WM_NULL, 0, 0);
  ::DestroyMenu(menu);

  if (selected < kMenuCommandIdBase) return;
  const size_t idx = static_cast<size_t>(selected - kMenuCommandIdBase);
  if (idx >= commands.size()) return;
  const std::string& cmd = commands[idx];

  if (cmd == "tray_open_workbench") {
    EnterStandardMode();
    RestoreAndFocusWindow();
    SendDesktopCommand("open_workbench");
    return;
  }
  if (cmd == "tray_toggle_mini") {
    if (is_mini_mode_) {
      EnterStandardMode();
      RestoreAndFocusWindow();
      SendDesktopCommand("window_mode_standard");
    } else {
      EnterMiniMode();
      RestoreAndFocusWindow();
      SendDesktopCommand("window_mode_pet");
    }
    return;
  }
  if (cmd == "tray_toggle_topmost") {
    const bool next_top = !current_topmost;
    if (is_mini_mode_) {
      pet_always_on_top_ = next_top;
    } else {
      standard_always_on_top_ = next_top;
    }
    ApplyCurrentTopmost();
    SendDesktopCommand(next_top ? "always_on_top_on" : "always_on_top_off");
    return;
  }
  if (cmd == "open_inbox" || cmd == "open_settings") {
    EnterStandardMode();
    RestoreAndFocusWindow();
    SendDesktopCommand(cmd);
    return;
  }
  if (cmd == "open_console") {
    SendDesktopCommand("open_console");
    return;
  }
  if (cmd == "quit_app") {
    QuitApplication();
  }
}

void PocketPetWindowsBridge::RestoreAndFocusWindow() {
  if (!hwnd_ || !::IsWindow(hwnd_)) return;
  if (::IsIconic(hwnd_)) {
    ::ShowWindow(hwnd_, SW_RESTORE);
  } else {
    ::ShowWindow(hwnd_, SW_SHOW);
  }
  ApplyCurrentTopmost();
  ::SetForegroundWindow(hwnd_);
  if (!is_mini_mode_) {
    SendDesktopCommand("workbench_shown");
  } else {
    StartPetMouseMonitor();
  }
}

void PocketPetWindowsBridge::QuitApplication() {
  allow_exit_ = true;
  EndDesktopPetDrag(false);
  StopPetMouseMonitor();
  if (hwnd_ && ::IsWindow(hwnd_)) {
    ::KillTimer(hwnd_, kScheduleTimerId);
  }
  RemoveTrayIcon();
  if (hwnd_ && ::IsWindow(hwnd_)) {
    ::DestroyWindow(hwnd_);
  }
}

bool PocketPetWindowsBridge::ShowBalloonNotification(const std::wstring& title,
                                                     const std::wstring& body,
                                                     const std::string& route,
                                                     bool is_high_risk) {
  if (!EnsureTrayIconAdded()) {
    return false;
  }
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(NOTIFYICONDATAW);
  nid.hWnd = hwnd_;
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_INFO;
  const std::wstring safe_title = title.empty() ? L"Pocket Pet" : title;
  const std::wstring safe_body = body.empty() ? L"点击回到 Pocket Pet 查看详情" : body;
  CopyWideTruncated(nid.szInfoTitle, ARRAYSIZE(nid.szInfoTitle), safe_title);
  CopyWideTruncated(nid.szInfo, ARRAYSIZE(nid.szInfo), safe_body);
  nid.dwInfoFlags = is_high_risk ? (NIIF_WARNING | NIIF_LARGE_ICON)
                                 : (NIIF_USER | NIIF_LARGE_ICON);
  nid.hBalloonIcon = tray_icon_;

  if (!::Shell_NotifyIconW(NIM_MODIFY, &nid)) {
    return false;
  }
  last_notification_route_ =
      route.empty() ? std::string("pocketpet://inbox") : route;
  return true;
}

void PocketPetWindowsBridge::ClearBalloonNotification() {
  if (!tray_added_ || !hwnd_ || !::IsWindow(hwnd_)) return;
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(NOTIFYICONDATAW);
  nid.hWnd = hwnd_;
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_INFO;
  nid.szInfo[0] = L'\0';
  nid.szInfoTitle[0] = L'\0';
  ::Shell_NotifyIconW(NIM_MODIFY, &nid);
}

void PocketPetWindowsBridge::CheckScheduledNotifications() {
  if (scheduled_notifications_.empty()) {
    if (hwnd_ && ::IsWindow(hwnd_)) {
      ::KillTimer(hwnd_, kScheduleTimerId);
    }
    return;
  }
  const int64_t now_ms = CurrentEpochMs();
  std::vector<ScheduledNotification> remaining;
  remaining.reserve(scheduled_notifications_.size());
  for (const auto& item : scheduled_notifications_) {
    if (item.trigger_at_ms <= now_ms) {
      ShowBalloonNotification(item.title, item.body, item.route,
                              item.is_high_risk);
    } else {
      remaining.push_back(item);
    }
  }
  scheduled_notifications_.swap(remaining);
  if (scheduled_notifications_.empty() && hwnd_ && ::IsWindow(hwnd_)) {
    ::KillTimer(hwnd_, kScheduleTimerId);
  }
}

void PocketPetWindowsBridge::DispatchNotificationRoute(
    const std::string& route) {
  const bool was_mini = is_mini_mode_;
  EnterStandardMode();
  RestoreAndFocusWindow();
  if (was_mini) {
    SendDesktopCommand("window_mode_standard");
  }
  if (channel_) {
    flutter::EncodableMap payload;
    payload[flutter::EncodableValue("route")] = flutter::EncodableValue(route);
    channel_->InvokeMethod(
        "onNotificationTapped",
        std::make_unique<flutter::EncodableValue>(std::move(payload)));
  } else {
    pending_notification_route_ = route;
  }
}

void PocketPetWindowsBridge::SendDesktopCommand(const std::string& command) {
  if (!channel_ || command.empty()) return;
  flutter::EncodableMap payload;
  payload[flutter::EncodableValue("command")] =
      flutter::EncodableValue(command);
  channel_->InvokeMethod(
      "onDesktopCommand",
      std::make_unique<flutter::EncodableValue>(std::move(payload)));
}

void PocketPetWindowsBridge::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());

  if (method == "getDeviceCapabilities") {
    flutter::EncodableMap caps;
    caps[flutter::EncodableValue("platform")] =
        flutter::EncodableValue(std::string("windows"));
    caps[flutter::EncodableValue("hasShizukuInstalled")] =
        flutter::EncodableValue(false);
    caps[flutter::EncodableValue("hasMiFitnessInstalled")] =
        flutter::EncodableValue(false);
    caps[flutter::EncodableValue("bandInterconnectSdkAvailable")] =
        flutter::EncodableValue(false);
    caps[flutter::EncodableValue("bandConnectionStatus")] =
        flutter::EncodableValue(std::string("sdk_unavailable"));
    caps[flutter::EncodableValue("providerAuthority")] =
        flutter::EncodableValue(std::string("local://windows"));
    caps[flutter::EncodableValue("iosLiveActivitySupported")] =
        flutter::EncodableValue(false);
    caps[flutter::EncodableValue("macBridgeConfigured")] =
        flutter::EncodableValue(false);
    caps[flutter::EncodableValue("desktopMultiWindowSupported")] =
        flutter::EncodableValue(false);
    result->Success(flutter::EncodableValue(caps));
    return;
  }

  if (method == "openExternalUrl") {
    const std::string raw_url = GetStringArg(args, "url");
    result->Success(flutter::EncodableValue(OpenExternalUrl(raw_url)));
    return;
  }

  if (method == "revealFileInExplorer") {
    const std::string raw_path = GetStringArg(args, "path");
    result->Success(flutter::EncodableValue(RevealFileInExplorer(raw_path)));
    return;
  }

  if (method == "playSoundCue") {
    const std::string cue_key = GetStringArg(args, "cueKey");
    result->Success(flutter::EncodableValue(PlayCeramicSoundCue(cue_key)));
    return;
  }

  if (method == "setDesktopWindowMode") {
    const std::string mode = GetStringArg(args, "mode", "standard");
    const auto scale = GetOptionalDoubleArg(args, "scale");
    const auto pet_top = GetOptionalBoolArg(args, "petAlwaysOnTop");
    result->Success(
        flutter::EncodableValue(SetDesktopWindowMode(mode, scale, pet_top)));
    return;
  }

  if (method == "showDesktopWorkbench") {
    EnterStandardMode();
    RestoreAndFocusWindow();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "hideDesktopWorkbench") {
    HideToTray();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "setDesktopAlwaysOnTop") {
    const bool always_on_top = GetBoolArg(args, "alwaysOnTop", false);
    const std::string target = GetStringArg(args, "target", "workbench");
    result->Success(
        flutter::EncodableValue(SetDesktopAlwaysOnTop(always_on_top, target)));
    return;
  }

  if (method == "setDesktopPetScale") {
    const double scale = GetDoubleArg(args, "scale", 1.0);
    result->Success(flutter::EncodableValue(SetDesktopPetScale(scale)));
    return;
  }

  if (method == "setDesktopPetHitRegions") {
    result->Success();
    return;
  }

  if (method == "syncDesktopPetNativeConfig") {
    if (const auto follow = GetOptionalBoolArg(args, "followCursor")) {
      follow_cursor_enabled_ = *follow;
      if (!follow_cursor_enabled_ && channel_) {
        last_look_x_ = 0.0;
        last_look_y_ = 0.0;
        flutter::EncodableMap payload;
        payload[flutter::EncodableValue("nx")] = flutter::EncodableValue(0.0);
        payload[flutter::EncodableValue("ny")] = flutter::EncodableValue(0.0);
        channel_->InvokeMethod(
            "onDesktopCursorLook",
            std::make_unique<flutter::EncodableValue>(std::move(payload)));
      }
    }
    if (const auto close_to_pet =
            GetOptionalBoolArg(args, "closeWorkbenchToPet")) {
      close_workbench_to_tray_ = *close_to_pet;
    }
    if (const auto roaming = GetOptionalBoolArg(args, "roamingEnabled")) {
      roaming_enabled_ = *roaming;
    }
    if (const auto pin_pet = GetOptionalBoolArg(args, "petAlwaysOnTop")) {
      pet_always_on_top_ = *pin_pet;
      if (is_mini_mode_) {
        ApplyCurrentTopmost();
      }
    }
    result->Success();
    return;
  }

  if (method == "beginDesktopPetDrag") {
    result->Success(flutter::EncodableValue(BeginDesktopPetDrag()));
    return;
  }

  if (method == "endDesktopPetDrag") {
    EndDesktopPetDrag(false);
    result->Success();
    return;
  }

  if (method == "moveDesktopWindow") {
    const double x = GetDoubleArg(args, "x", 0.0);
    const double y = GetDoubleArg(args, "y", 0.0);
    const bool clamp = GetBoolArg(args, "clampToScreen", true);
    result->Success(flutter::EncodableValue(MoveDesktopWindow(x, y, clamp)));
    return;
  }

  if (method == "getDesktopScreenMetrics") {
    if (!hwnd_ || !::IsWindow(hwnd_)) {
      result->Success();
      return;
    }
    result->Success(flutter::EncodableValue(BuildDesktopScreenMetrics()));
    return;
  }

  if (method == "teleportDesktopPet") {
    const std::string anchor = GetStringArg(args, "anchor", "bottom_right");
    result->Success(flutter::EncodableValue(TeleportDesktopPet(anchor)));
    return;
  }

  if (method == "showDesktopPetContextMenu") {
    result->Success(flutter::EncodableValue(ShowPetContextMenu(args)));
    return;
  }

  if (method == "getNotificationPermissionStatus" ||
      method == "requestNotificationPermission") {
    const bool ready = EnsureTrayIconAdded();
    result->Success(flutter::EncodableValue(
        std::string(ready ? "granted" : "unsupported")));
    return;
  }

  if (method == "openNotificationSettings") {
    result->Success(flutter::EncodableValue(OpenWindowsNotificationSettings()));
    return;
  }

  if (method == "showLocalNotification") {
    const std::wstring title = Utf16FromUtf8(GetStringArg(args, "title"));
    const std::wstring body = Utf16FromUtf8(GetStringArg(args, "body"));
    const std::string route =
        GetStringArg(args, "route", "pocketpet://inbox");
    const bool is_high_risk = GetBoolArg(args, "isHighRisk", false);
    result->Success(flutter::EncodableValue(
        ShowBalloonNotification(title, body, route, is_high_risk)));
    return;
  }

  if (method == "syncScheduledNotifications") {
    scheduled_notifications_.clear();
    if (args) {
      const auto it = args->find(flutter::EncodableValue(std::string("items")));
      if (it != args->end()) {
        if (const auto* items =
                std::get_if<flutter::EncodableList>(&it->second)) {
          for (const auto& raw_item : *items) {
            const auto* item_map = std::get_if<flutter::EncodableMap>(&raw_item);
            if (!item_map) continue;
            const int64_t trigger_at_ms =
                GetInt64Arg(item_map, "triggerAtMs", 0);
            if (trigger_at_ms <= 0) continue;
            ScheduledNotification entry;
            entry.id = GetStringArg(item_map, "id");
            entry.title = Utf16FromUtf8(GetStringArg(item_map, "title"));
            entry.body = Utf16FromUtf8(GetStringArg(item_map, "body"));
            entry.route =
                GetStringArg(item_map, "route", "pocketpet://care");
            entry.trigger_at_ms = trigger_at_ms;
            entry.is_high_risk = GetBoolArg(item_map, "isHighRisk", false);
            scheduled_notifications_.push_back(std::move(entry));
          }
        }
      }
    }
    if (hwnd_ && ::IsWindow(hwnd_)) {
      if (scheduled_notifications_.empty()) {
        ::KillTimer(hwnd_, kScheduleTimerId);
      } else {
        ::SetTimer(hwnd_, kScheduleTimerId, kScheduleTimerIntervalMs, nullptr);
      }
    }
    result->Success();
    return;
  }

  if (method == "cancelLocalNotification") {
    const std::string target_id = GetStringArg(args, "id");
    if (!target_id.empty()) {
      scheduled_notifications_.erase(
          std::remove_if(scheduled_notifications_.begin(),
                         scheduled_notifications_.end(),
                         [&target_id](const ScheduledNotification& item) {
                           return item.id == target_id;
                         }),
          scheduled_notifications_.end());
      if (scheduled_notifications_.empty() && hwnd_ && ::IsWindow(hwnd_)) {
        ::KillTimer(hwnd_, kScheduleTimerId);
      }
    }
    ClearBalloonNotification();
    result->Success();
    return;
  }

  if (method == "cancelAllLocalNotifications") {
    scheduled_notifications_.clear();
    if (hwnd_ && ::IsWindow(hwnd_)) {
      ::KillTimer(hwnd_, kScheduleTimerId);
    }
    ClearBalloonNotification();
    result->Success();
    return;
  }

  if (method == "consumeInitialNotificationRoute") {
    if (pending_notification_route_.empty()) {
      result->Success();
    } else {
      const std::string route = pending_notification_route_;
      pending_notification_route_.clear();
      result->Success(flutter::EncodableValue(route));
    }
    return;
  }

  if (method == "drainPendingRearActions") {
    result->Success(flutter::EncodableValue(flutter::EncodableList{}));
    return;
  }

  if (method == "readSecureSecret") {
    const std::string key = GetStringArg(args, "key");
    const auto secret = ReadSecureSecret(key);
    if (secret.has_value()) {
      result->Success(flutter::EncodableValue(*secret));
    } else {
      result->Success();
    }
    return;
  }

  if (method == "writeSecureSecret") {
    const std::string key = GetStringArg(args, "key");
    const std::string value = GetStringArg(args, "value");
    result->Success(flutter::EncodableValue(WriteSecureSecret(key, value)));
    return;
  }

  if (method == "deleteSecureSecret") {
    const std::string key = GetStringArg(args, "key");
    result->Success(flutter::EncodableValue(DeleteSecureSecret(key)));
    return;
  }

  if (method == "getAppDataDirectory") {
    const std::string dir = GetAppDataDirectory();
    if (dir.empty()) {
      result->Success();
    } else {
      result->Success(flutter::EncodableValue(dir));
    }
    return;
  }

  if (method == "startAudioRecording") {
    const int max_sec = GetIntArg(args, "maxDurationSec", 15);
    result->Success(flutter::EncodableValue(StartAudioRecording(max_sec)));
    return;
  }

  if (method == "stopAudioRecording") {
    const bool cancel = GetBoolArg(args, "cancel", false);
    result->Success(flutter::EncodableValue(StopAudioRecording(cancel)));
    return;
  }

  if (method == "playLinearHaptic" || method == "speakText" ||
      method == "setDesktopPetVisible") {
    result->Success(flutter::EncodableValue(false));
    return;
  }

  if (method == "notifySnapshotChanged" || method == "syncIosLiveActivity" ||
      method == "saveBridgeCredentials" || method == "preloadSoundCues" ||
      method == "pushDesktopPetOverlayState" ||
      method == "triggerDesktopPetTeleport") {
    result->Success();
    return;
  }

  result->NotImplemented();
}

bool PocketPetWindowsBridge::SetDesktopWindowMode(
    const std::string& mode,
    std::optional<double> scale,
    std::optional<bool> pet_always_on_top) {
  if (!hwnd_ || !::IsWindow(hwnd_)) return false;
  if (scale.has_value() && std::isfinite(*scale)) {
    pet_scale_ = *scale;
  }
  if (pet_always_on_top.has_value()) {
    pet_always_on_top_ = *pet_always_on_top;
  }
  if (mode == "pet" || mode == "mini") {
    EnterMiniMode();
  } else {
    EnterStandardMode();
  }
  return true;
}

void PocketPetWindowsBridge::EnterMiniMode() {
  if (!hwnd_ || !::IsWindow(hwnd_)) return;

  if (!is_mini_mode_) {
    if (::IsZoomed(hwnd_)) {
      WINDOWPLACEMENT wp{};
      wp.length = sizeof(wp);
      if (::GetWindowPlacement(hwnd_, &wp)) {
        saved_standard_rect_ = wp.rcNormalPosition;
        has_saved_standard_rect_ = true;
      }
      ::ShowWindow(hwnd_, SW_SHOWNORMAL);
    } else if (::GetWindowRect(hwnd_, &saved_standard_rect_)) {
      has_saved_standard_rect_ = true;
    }
  }

  const double dpi_scale = GetWindowScaleFactor(hwnd_);
  const SIZE logical_size = GetMiniLogicalSizeForScale(pet_scale_);
  const SIZE phys_size{
      static_cast<LONG>(std::lround(logical_size.cx * dpi_scale)),
      static_cast<LONG>(std::lround(logical_size.cy * dpi_scale)),
  };

  RECT work = GetWorkAreaForWindow(hwnd_);
  POINT origin{};
  if (has_saved_pet_origin_) {
    const POINT probe{
        saved_pet_origin_.x + phys_size.cx / 2,
        saved_pet_origin_.y + phys_size.cy / 2,
    };
    work = GetWorkAreaContainingPoint(probe);
    origin = ClampMiniOriginPhysical(saved_pet_origin_, phys_size, work);
  } else {
    const int margin_x = static_cast<int>(std::lround(18.0 * dpi_scale));
    const int margin_y = static_cast<int>(std::lround(16.0 * dpi_scale));
    origin = POINT{
        work.right - phys_size.cx - margin_x,
        work.bottom - phys_size.cy - margin_y,
    };
    origin = ClampMiniOriginPhysical(origin, phys_size, work);
  }

  is_mini_mode_ = true;
  saved_pet_origin_ = origin;
  has_saved_pet_origin_ = true;

  const LONG_PTR new_style = static_cast<LONG_PTR>(WS_POPUP) |
                             static_cast<LONG_PTR>(WS_VISIBLE) |
                             static_cast<LONG_PTR>(WS_CLIPCHILDREN) |
                             static_cast<LONG_PTR>(WS_CLIPSIBLINGS);
  ::SetWindowLongPtrW(hwnd_, GWL_STYLE, new_style);
  ApplyDwmMiniStyling(hwnd_, true);

  HWND insert_after = pet_always_on_top_ ? HWND_TOPMOST : HWND_NOTOPMOST;
  ::SetWindowPos(hwnd_, insert_after, origin.x, origin.y, phys_size.cx,
                 phys_size.cy, SWP_FRAMECHANGED | SWP_SHOWWINDOW);
  StartPetMouseMonitor();
}

void PocketPetWindowsBridge::EnterStandardMode() {
  if (!hwnd_ || !::IsWindow(hwnd_)) return;

  EndDesktopPetDrag(false);
  StopPetMouseMonitor();

  if (is_mini_mode_) {
    RECT cur_rect{};
    if (::GetWindowRect(hwnd_, &cur_rect)) {
      saved_pet_origin_ = POINT{cur_rect.left, cur_rect.top};
      has_saved_pet_origin_ = true;
    }
  }

  const bool was_mini = is_mini_mode_;
  is_mini_mode_ = false;

  const LONG_PTR std_style = static_cast<LONG_PTR>(WS_OVERLAPPEDWINDOW) |
                             static_cast<LONG_PTR>(WS_VISIBLE);
  ::SetWindowLongPtrW(hwnd_, GWL_STYLE, std_style);
  ApplyDwmMiniStyling(hwnd_, false);

  HWND insert_after = standard_always_on_top_ ? HWND_TOPMOST : HWND_NOTOPMOST;
  if (was_mini) {
    RECT target{};
    if (has_saved_standard_rect_) {
      const POINT center{
          (saved_standard_rect_.left + saved_standard_rect_.right) / 2,
          (saved_standard_rect_.top + saved_standard_rect_.bottom) / 2,
      };
      const RECT work = GetWorkAreaContainingPoint(center);
      target = ClampStandardRectToWork(saved_standard_rect_, work);
    } else {
      const RECT work = GetWorkAreaForWindow(hwnd_);
      const double dpi_scale = GetWindowScaleFactor(hwnd_);
      const int def_w = static_cast<int>(std::lround(980.0 * dpi_scale));
      const int def_h = static_cast<int>(std::lround(680.0 * dpi_scale));
      const int left =
          work.left + std::max(0, static_cast<int>((work.right - work.left) - def_w) / 2);
      const int top =
          work.top + std::max(0, static_cast<int>((work.bottom - work.top) - def_h) / 2);
      target = RECT{left, top, left + def_w, top + def_h};
    }
    ::SetWindowPos(hwnd_, insert_after, target.left, target.top,
                   target.right - target.left, target.bottom - target.top,
                   SWP_FRAMECHANGED | SWP_SHOWWINDOW);
  } else {
    ::SetWindowPos(hwnd_, insert_after, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_FRAMECHANGED | SWP_NOACTIVATE);
  }
}

void PocketPetWindowsBridge::ApplyCurrentTopmost() {
  if (!hwnd_ || !::IsWindow(hwnd_)) return;
  const bool topmost =
      is_mini_mode_ ? pet_always_on_top_ : standard_always_on_top_;
  ::SetWindowPos(hwnd_, topmost ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
}

bool PocketPetWindowsBridge::SetDesktopAlwaysOnTop(bool always_on_top,
                                                   const std::string& target) {
  if (!hwnd_ || !::IsWindow(hwnd_)) return false;
  if (target == "pet" || is_mini_mode_) {
    pet_always_on_top_ = always_on_top;
  } else {
    standard_always_on_top_ = always_on_top;
  }
  ApplyCurrentTopmost();
  return true;
}

bool PocketPetWindowsBridge::SetDesktopPetScale(double scale) {
  if (!std::isfinite(scale)) return false;
  pet_scale_ = scale;
  if (!is_mini_mode_ || !hwnd_ || !::IsWindow(hwnd_)) {
    return true;
  }
  RECT cur{};
  if (!::GetWindowRect(hwnd_, &cur)) return false;
  const double dpi_scale = GetWindowScaleFactor(hwnd_);
  const SIZE logical = GetMiniLogicalSizeForScale(pet_scale_);
  const SIZE phys{
      static_cast<LONG>(std::lround(logical.cx * dpi_scale)),
      static_cast<LONG>(std::lround(logical.cy * dpi_scale)),
  };
  // 保持底部中心锚点不跳变
  const int raw_x = (cur.left + cur.right) / 2 - phys.cx / 2;
  const int raw_y = cur.bottom - phys.cy;
  const POINT probe{raw_x + phys.cx / 2, raw_y + phys.cy / 2};
  const RECT work = GetWorkAreaContainingPoint(probe);
  const POINT clamped =
      ClampMiniOriginPhysical(POINT{raw_x, raw_y}, phys, work);
  saved_pet_origin_ = clamped;
  has_saved_pet_origin_ = true;
  return ::SetWindowPos(hwnd_, nullptr, clamped.x, clamped.y, phys.cx, phys.cy,
                        SWP_NOZORDER | SWP_NOACTIVATE) != FALSE;
}

bool PocketPetWindowsBridge::MoveDesktopWindow(double lx,
                                               double ly,
                                               bool clamp_to_screen) {
  if (!hwnd_ || !::IsWindow(hwnd_) || !is_mini_mode_ || is_dragging_pet_) {
    return false;
  }
  RECT cur{};
  if (!::GetWindowRect(hwnd_, &cur)) return false;
  const SIZE phys_size{cur.right - cur.left, cur.bottom - cur.top};
  const double dpi_scale = GetWindowScaleFactor(hwnd_);
  const double primary_h = static_cast<double>(::GetSystemMetrics(SM_CYSCREEN));

  const int raw_x = static_cast<int>(std::lround(lx * dpi_scale));
  const int raw_bottom =
      static_cast<int>(std::lround(primary_h - ly * dpi_scale));
  const int raw_y = raw_bottom - phys_size.cy;

  POINT target{raw_x, raw_y};
  if (clamp_to_screen) {
    const POINT center{target.x + phys_size.cx / 2,
                       target.y + phys_size.cy / 2};
    const RECT work = GetWorkAreaContainingPoint(center);
    target = ClampMiniOriginPhysical(target, phys_size, work);
  }
  saved_pet_origin_ = target;
  has_saved_pet_origin_ = true;
  return ::SetWindowPos(hwnd_, nullptr, target.x, target.y, 0, 0,
                        SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE) != FALSE;
}

flutter::EncodableMap PocketPetWindowsBridge::BuildDesktopScreenMetrics()
    const {
  RECT win_rect{};
  ::GetWindowRect(hwnd_, &win_rect);
  const POINT center{
      (win_rect.left + win_rect.right) / 2,
      (win_rect.top + win_rect.bottom) / 2,
  };
  HMONITOR active_mon =
      ::MonitorFromPoint(center, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi{};
  mi.cbSize = sizeof(mi);
  RECT work{0, 0, 1440, 900};
  if (active_mon && ::GetMonitorInfoW(active_mon, &mi)) {
    work = mi.rcWork;
  } else {
    ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  }

  const double dpi_scale = GetScaleFactorForMonitor(active_mon);
  const double primary_h = static_cast<double>(::GetSystemMetrics(SM_CYSCREEN));

  flutter::EncodableList screens;
  EnumMonitorContext ctx{&screens, primary_h};
  ::EnumDisplayMonitors(nullptr, nullptr, CollectMonitorRectProc,
                        reinterpret_cast<LPARAM>(&ctx));

  flutter::EncodableMap metrics;
  metrics[flutter::EncodableValue("windowX")] =
      flutter::EncodableValue(static_cast<double>(win_rect.left) / dpi_scale);
  metrics[flutter::EncodableValue("windowY")] = flutter::EncodableValue(
      (primary_h - static_cast<double>(win_rect.bottom)) / dpi_scale);
  metrics[flutter::EncodableValue("windowW")] = flutter::EncodableValue(
      static_cast<double>(win_rect.right - win_rect.left) / dpi_scale);
  metrics[flutter::EncodableValue("windowH")] = flutter::EncodableValue(
      static_cast<double>(win_rect.bottom - win_rect.top) / dpi_scale);
  metrics[flutter::EncodableValue("screenX")] =
      flutter::EncodableValue(static_cast<double>(work.left) / dpi_scale);
  metrics[flutter::EncodableValue("screenY")] = flutter::EncodableValue(
      (primary_h - static_cast<double>(work.bottom)) / dpi_scale);
  metrics[flutter::EncodableValue("screenW")] = flutter::EncodableValue(
      static_cast<double>(work.right - work.left) / dpi_scale);
  metrics[flutter::EncodableValue("screenH")] = flutter::EncodableValue(
      static_cast<double>(work.bottom - work.top) / dpi_scale);
  metrics[flutter::EncodableValue("screens")] =
      flutter::EncodableValue(std::move(screens));
  return metrics;
}

bool PocketPetWindowsBridge::TeleportDesktopPet(const std::string& anchor) {
  if (!hwnd_ || !::IsWindow(hwnd_) || !is_mini_mode_) return false;
  RECT win_rect{};
  if (!::GetWindowRect(hwnd_, &win_rect)) return false;
  const SIZE phys_size{win_rect.right - win_rect.left,
                       win_rect.bottom - win_rect.top};

  POINT cursor{};
  ::GetCursorPos(&cursor);
  const RECT work = GetWorkAreaContainingPoint(cursor);
  const double dpi_scale = GetWindowScaleFactor(hwnd_);

  const int inset_x = static_cast<int>(std::lround(phys_size.cx * 0.14));
  const int inset_bottom = static_cast<int>(std::lround(phys_size.cy * 0.11));
  const int inset_top = static_cast<int>(std::lround(phys_size.cy * 0.12));

  const int min_x = std::min(static_cast<int>(work.left) - inset_x,
                             static_cast<int>(work.right) - phys_size.cx + inset_x);
  const int max_x = std::max(static_cast<int>(work.left) - inset_x,
                             static_cast<int>(work.right) - phys_size.cx + inset_x);
  const int min_y = std::min(static_cast<int>(work.top) - inset_top,
                             static_cast<int>(work.bottom) - phys_size.cy + inset_bottom);
  const int max_y = std::max(static_cast<int>(work.top) - inset_top,
                             static_cast<int>(work.bottom) - phys_size.cy + inset_bottom);

  const int pad_x = static_cast<int>(std::lround(18.0 * dpi_scale));
  const int pad_y = static_cast<int>(std::lround(16.0 * dpi_scale));
  const int left_x = std::min(max_x, min_x + pad_x);
  const int right_x = std::max(min_x, max_x - pad_x);
  const int top_y = std::min(max_y, min_y + pad_y);
  const int bottom_y = std::max(min_y, max_y - pad_y);

  POINT target{};
  if (anchor == "top_left") {
    target = POINT{left_x, top_y};
  } else if (anchor == "top_right") {
    target = POINT{right_x, top_y};
  } else if (anchor == "bottom_left") {
    target = POINT{left_x, bottom_y};
  } else if (anchor == "center") {
    target = POINT{(min_x + max_x) / 2, (min_y + max_y) / 2};
  } else {
    target = POINT{right_x, bottom_y};
  }

  saved_pet_origin_ = target;
  has_saved_pet_origin_ = true;
  return ::SetWindowPos(hwnd_, nullptr, target.x, target.y, 0, 0,
                        SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE) != FALSE;
}

bool PocketPetWindowsBridge::ShowPetContextMenu(
    const flutter::EncodableMap* args) {
  if (!hwnd_ || !::IsWindow(hwnd_) || pet_menu_open_) return false;

  const std::wstring summary =
      Utf16FromUtf8(GetStringArg(args, "summary", "釉丸 · 桌面伴侣"));
  const int food_count = GetIntArg(args, "foodCount", 0);
  const int snack_count = GetIntArg(args, "snackCount", 0);
  const int medicine_count = GetIntArg(args, "medicineCount", 0);
  const int poop_count = GetIntArg(args, "poopCount", 0);
  const int coin_drop = GetIntArg(args, "coinDrop", 0);
  const bool is_sick = GetBoolArg(args, "isSick", false);
  const bool is_busy_activity = GetBoolArg(args, "isBusyActivity", false);
  const std::wstring activity_label =
      Utf16FromUtf8(GetStringArg(args, "activityLabel"));
  const bool roaming_enabled = GetBoolArg(args, "roamingEnabled", roaming_enabled_);
  const std::string roaming_style =
      GetStringArg(args, "roamingStyle", "free_screen");
  const bool follow_cursor =
      GetBoolArg(args, "followCursorEnabled", follow_cursor_enabled_);
  const bool always_on_top =
      GetBoolArg(args, "alwaysOnTop", pet_always_on_top_);
  const double scale = GetDoubleArg(args, "scale", pet_scale_);
  const int pending_count = GetIntArg(args, "pendingDecisionCount", 0);

  HMENU menu = ::CreatePopupMenu();
  if (!menu) return false;
  HMENU tricks_menu = ::CreatePopupMenu();
  HMENU schedule_menu = ::CreatePopupMenu();
  HMENU roam_style_menu = ::CreatePopupMenu();
  HMENU scale_menu = ::CreatePopupMenu();
  HMENU move_menu = ::CreatePopupMenu();

  std::vector<std::string> commands;

  ::AppendMenuW(menu, MF_STRING | MF_GRAYED | MF_DISABLED, 0, summary.c_str());
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);

  if (coin_drop > 0) {
    AppendCommandMenuItem(
        menu, commands,
        L"拾取掉落釉币 (+" + std::to_wstring(coin_drop) + L")",
        "pet_collect_coins");
  }
  AppendCommandMenuItem(
      menu, commands,
      L"喂一顿正餐（余 " + std::to_wstring(food_count) + L"）", "pet_feed");
  AppendCommandMenuItem(
      menu, commands,
      L"递颗小零食（余 " + std::to_wstring(snack_count) + L"）", "pet_snack");
  AppendCommandMenuItem(
      menu, commands,
      poop_count > 0
          ? L"清理打理（待清理 ×" + std::to_wstring(poop_count) + L"）"
          : L"轻刷打理",
      "pet_clean");
  AppendCommandMenuItem(
      menu, commands,
      (is_sick ? L"轻声用药 · 恢复精神（余 " : L"轻声用药（余 ") +
          std::to_wstring(medicine_count) + L"）",
      "pet_medicine");

  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);

  if (tricks_menu) {
    AppendCommandMenuItem(tricks_menu, commands, L"随机表演一个",
                          "pet_trick:random");
    ::AppendMenuW(tricks_menu, MF_SEPARATOR, 0, nullptr);
    AppendCommandMenuItem(tricks_menu, commands, L"摸摸头", "pet_trick:headpat");
    AppendCommandMenuItem(tricks_menu, commands, L"伸大懒腰",
                          "pet_trick:stretch");
    AppendCommandMenuItem(tricks_menu, commands, L"打大哈欠", "pet_trick:yawn");
    AppendCommandMenuItem(tricks_menu, commands, L"打盹小憩", "pet_trick:doze");
    AppendCommandMenuItem(tricks_menu, commands, L"小喷嚏", "pet_trick:sneeze");
    AppendCommandMenuItem(tricks_menu, commands, L"哼着小曲", "pet_trick:hum");
    AppendCommandMenuItem(tricks_menu, commands, L"扑棱小飞",
                          "pet_trick:flutter");
    AppendCommandMenuItem(tricks_menu, commands, L"东张西望",
                          "pet_trick:look_around");
    AppendCommandMenuItem(tricks_menu, commands, L"原地踱步",
                          "pet_trick:wander");
    AppendCommandMenuItem(tricks_menu, commands, L"歪头沉思",
                          "pet_trick:ponder");
    AppendCommandMenuItem(tricks_menu, commands, L"暖心撒娇",
                          "pet_trick:nuzzle");
    AppendCommandMenuItem(tricks_menu, commands, L"跳小舞步", "pet_trick:dance");
    AppendCommandMenuItem(tricks_menu, commands, L"俏皮打滚", "pet_trick:roll");
    AppendCommandMenuItem(tricks_menu, commands, L"蓬松抖羽", "pet_trick:fluff");
    AppendCommandMenuItem(tricks_menu, commands, L"旋风转圈", "pet_trick:twirl");
    AppendCommandMenuItem(tricks_menu, commands, L"礼貌鞠躬", "pet_trick:bow");
    AppendSubmenu(menu, tricks_menu, L"互动表演");
  }

  if (schedule_menu) {
    if (is_busy_activity) {
      const std::wstring info = activity_label.empty()
                                    ? L"当前外出日程进行中"
                                    : L"进行中：" + activity_label;
      ::AppendMenuW(schedule_menu, MF_STRING | MF_GRAYED | MF_DISABLED, 0,
                    info.c_str());
      ::AppendMenuW(schedule_menu, MF_SEPARATOR, 0, nullptr);
      AppendCommandMenuItem(schedule_menu, commands, L"提前召回身边",
                            "pet_activity_cancel");
    } else {
      AppendCommandMenuItem(schedule_menu, commands,
                            L"咖啡馆打工（2h · 赚釉币）",
                            "pet_activity:work");
      AppendCommandMenuItem(schedule_menu, commands,
                            L"窗边安静学习（2h · 涨经验）",
                            "pet_activity:study");
      AppendCommandMenuItem(schedule_menu, commands,
                            L"轻装小旅行（3h · 带明信片）",
                            "pet_activity:travel");
    }
    AppendSubmenu(menu, schedule_menu, L"外出日程");
  }

  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);

  AppendCommandMenuItem(menu, commands, L"桌面自主漫步",
                        roaming_enabled ? "pet_roam_off" : "pet_roam_on",
                        roaming_enabled);
  if (roam_style_menu) {
    AppendCommandMenuItem(roam_style_menu, commands, L"全屏自由巡游",
                          "pet_roam_style:free_screen",
                          roaming_style != "dock_stroll");
    AppendCommandMenuItem(roam_style_menu, commands, L"贴底任务栏漫步",
                          "pet_roam_style:dock_stroll",
                          roaming_style == "dock_stroll");
    AppendSubmenu(menu, roam_style_menu, L"漫步方式");
  }
  AppendCommandMenuItem(
      menu, commands, L"目光追随鼠标",
      follow_cursor ? "pet_follow_cursor_off" : "pet_follow_cursor_on",
      follow_cursor);
  AppendCommandMenuItem(
      menu, commands, L"始终置顶浮于应用之上",
      always_on_top ? "pet_always_on_top_off" : "pet_always_on_top_on",
      always_on_top);

  if (scale_menu) {
    AppendCommandMenuItem(scale_menu, commands, L"小巧（82%）",
                          "pet_scale:0.82", scale <= 0.90);
    AppendCommandMenuItem(scale_menu, commands, L"标准（100%）",
                          "pet_scale:1.0", scale > 0.90 && scale < 1.12);
    AppendCommandMenuItem(scale_menu, commands, L"大只（122%）",
                          "pet_scale:1.22", scale >= 1.12);
    AppendSubmenu(menu, scale_menu, L"宠物大小");
  }

  if (move_menu) {
    AppendCommandMenuItem(move_menu, commands, L"左上角",
                          "pet_teleport:top_left");
    AppendCommandMenuItem(move_menu, commands, L"右上角",
                          "pet_teleport:top_right");
    AppendCommandMenuItem(move_menu, commands, L"左下角",
                          "pet_teleport:bottom_left");
    AppendCommandMenuItem(move_menu, commands, L"右下角（默认）",
                          "pet_teleport:bottom_right");
    AppendCommandMenuItem(move_menu, commands, L"屏幕正中",
                          "pet_teleport:center");
    AppendSubmenu(menu, move_menu, L"瞬移到…");
  }

  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);

  if (pending_count > 0) {
    AppendCommandMenuItem(
        menu, commands,
        L"打开待拍板决策（" + std::to_wstring(pending_count) + L"）",
        "open_inbox");
  }
  AppendCommandMenuItem(menu, commands, L"语音对话", "open_voice");
  AppendCommandMenuItem(menu, commands, L"成长档案与换装", "open_archive");
  AppendCommandMenuItem(menu, commands, L"展开控制台工作台",
                        "open_workbench");
  AppendCommandMenuItem(menu, commands, L"隐藏到系统托盘", "hide_to_tray");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendCommandMenuItem(menu, commands, L"退出 Pocket Pet", "quit_app");

  pet_menu_open_ = true;
  POINT pt{};
  ::GetCursorPos(&pt);
  ::SetForegroundWindow(hwnd_);
  const UINT selected = static_cast<UINT>(::TrackPopupMenuEx(
      menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, pt.x, pt.y, hwnd_,
      nullptr));
  ::PostMessageW(hwnd_, WM_NULL, 0, 0);
  ::DestroyMenu(menu);
  pet_menu_open_ = false;

  if (selected < kMenuCommandIdBase) return true;
  const size_t idx = static_cast<size_t>(selected - kMenuCommandIdBase);
  if (idx >= commands.size()) return true;
  const std::string& cmd = commands[idx];

  if (cmd == "hide_to_tray") {
    HideToTray();
    return true;
  }
  if (cmd == "quit_app") {
    QuitApplication();
    return true;
  }
  if (cmd == "open_workbench") {
    EnterStandardMode();
    RestoreAndFocusWindow();
    SendDesktopCommand("open_workbench");
    return true;
  }
  if (cmd == "pet_always_on_top_on" || cmd == "pet_always_on_top_off") {
    pet_always_on_top_ = (cmd == "pet_always_on_top_on");
    ApplyCurrentTopmost();
    SendDesktopCommand(cmd);
    return true;
  }
  if (cmd == "open_inbox" || cmd == "open_voice" || cmd == "open_archive" ||
      cmd == "open_settings") {
    EnterStandardMode();
    RestoreAndFocusWindow();
    SendDesktopCommand(cmd);
    return true;
  }

  SendDesktopCommand(cmd);
  return true;
}

bool PocketPetWindowsBridge::BeginDesktopPetDrag() {
  if (!hwnd_ || !::IsWindow(hwnd_) || !is_mini_mode_ ||
      !::IsWindowVisible(hwnd_)) {
    return false;
  }
  if (!IsPrimaryMouseButtonPressed()) {
    if (channel_) {
      flutter::EncodableMap payload;
      payload[flutter::EncodableValue("dragging")] =
          flutter::EncodableValue(false);
      payload[flutter::EncodableValue("tilt")] = flutter::EncodableValue(0.0);
      payload[flutter::EncodableValue("vx")] = flutter::EncodableValue(0.0);
      payload[flutter::EncodableValue("vy")] = flutter::EncodableValue(0.0);
      channel_->InvokeMethod(
          "onDesktopPetDragState",
          std::make_unique<flutter::EncodableValue>(std::move(payload)));
    }
    return false;
  }

  RECT win_rect{};
  if (!::GetWindowRect(hwnd_, &win_rect)) return false;
  POINT cursor{};
  ::GetCursorPos(&cursor);

  ::KillTimer(hwnd_, kDragTimerId);
  is_dragging_pet_ = true;
  drag_start_cursor_ = cursor;
  drag_start_window_ = POINT{win_rect.left, win_rect.top};
  last_drag_cursor_ = cursor;
  smooth_drag_vx_ = 0.0;
  smooth_drag_vy_ = 0.0;
  last_sent_drag_tilt_ = 0.0;
  last_sent_drag_vx_ = 0.0;
  last_sent_drag_vy_ = 0.0;

  ::SetTimer(hwnd_, kDragTimerId, kDragTimerIntervalMs, nullptr);
  return true;
}

void PocketPetWindowsBridge::TickDesktopPetDrag() {
  if (!is_dragging_pet_ || !is_mini_mode_ || !hwnd_ || !::IsWindow(hwnd_)) {
    EndDesktopPetDrag(true);
    return;
  }
  if (!IsPrimaryMouseButtonPressed()) {
    EndDesktopPetDrag(true);
    return;
  }

  RECT win_rect{};
  if (!::GetWindowRect(hwnd_, &win_rect)) {
    EndDesktopPetDrag(true);
    return;
  }
  const SIZE phys_size{win_rect.right - win_rect.left,
                       win_rect.bottom - win_rect.top};

  POINT cursor{};
  ::GetCursorPos(&cursor);

  const POINT raw_origin{
      drag_start_window_.x + (cursor.x - drag_start_cursor_.x),
      drag_start_window_.y + (cursor.y - drag_start_cursor_.y),
  };
  const POINT center{raw_origin.x + phys_size.cx / 2,
                     raw_origin.y + phys_size.cy / 2};
  const RECT work = GetWorkAreaContainingPoint(center);
  const POINT clamped = ClampMiniOriginPhysical(raw_origin, phys_size, work);
  ::SetWindowPos(hwnd_, nullptr, clamped.x, clamped.y, 0, 0,
                 SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
  saved_pet_origin_ = clamped;
  has_saved_pet_origin_ = true;

  const double dpi_scale = GetWindowScaleFactor(hwnd_);
  const double dx =
      static_cast<double>(cursor.x - last_drag_cursor_.x) / dpi_scale;
  const double dy =
      static_cast<double>(cursor.y - last_drag_cursor_.y) / dpi_scale;
  last_drag_cursor_ = cursor;

  smooth_drag_vx_ = smooth_drag_vx_ * 0.60 + dx * 0.40;
  smooth_drag_vy_ = smooth_drag_vy_ * 0.60 + dy * 0.40;
  if (std::abs(smooth_drag_vx_) < 0.08) smooth_drag_vx_ = 0.0;
  if (std::abs(smooth_drag_vy_) < 0.08) smooth_drag_vy_ = 0.0;

  const double raw_tilt = ClampDouble(smooth_drag_vx_ * 0.017, -0.32, 0.32);
  const double next_tilt = std::abs(raw_tilt) < 0.004 ? 0.0 : raw_tilt;

  const bool tilt_changed =
      std::abs(next_tilt - last_sent_drag_tilt_) > 0.01 ||
      (next_tilt == 0.0 && last_sent_drag_tilt_ != 0.0);
  const bool vx_changed =
      std::abs(smooth_drag_vx_ - last_sent_drag_vx_) > 0.45 ||
      (smooth_drag_vx_ == 0.0 && last_sent_drag_vx_ != 0.0);
  const bool vy_changed =
      std::abs(smooth_drag_vy_ - last_sent_drag_vy_) > 0.45 ||
      (smooth_drag_vy_ == 0.0 && last_sent_drag_vy_ != 0.0);

  if (channel_ && (tilt_changed || vx_changed || vy_changed)) {
    last_sent_drag_tilt_ = next_tilt;
    last_sent_drag_vx_ = smooth_drag_vx_;
    last_sent_drag_vy_ = smooth_drag_vy_;
    flutter::EncodableMap payload;
    payload[flutter::EncodableValue("dragging")] =
        flutter::EncodableValue(true);
    payload[flutter::EncodableValue("tilt")] =
        flutter::EncodableValue(next_tilt);
    payload[flutter::EncodableValue("vx")] =
        flutter::EncodableValue(smooth_drag_vx_);
    payload[flutter::EncodableValue("vy")] =
        flutter::EncodableValue(smooth_drag_vy_);
    channel_->InvokeMethod(
        "onDesktopPetDragState",
        std::make_unique<flutter::EncodableValue>(std::move(payload)));
  }
}

void PocketPetWindowsBridge::EndDesktopPetDrag(bool notify_flutter) {
  const bool was_dragging = is_dragging_pet_;
  is_dragging_pet_ = false;
  if (hwnd_ && ::IsWindow(hwnd_)) {
    ::KillTimer(hwnd_, kDragTimerId);
    RECT win_rect{};
    if (is_mini_mode_ && ::GetWindowRect(hwnd_, &win_rect)) {
      saved_pet_origin_ = POINT{win_rect.left, win_rect.top};
      has_saved_pet_origin_ = true;
    }
  }
  smooth_drag_vx_ = 0.0;
  smooth_drag_vy_ = 0.0;
  last_sent_drag_tilt_ = 0.0;
  last_sent_drag_vx_ = 0.0;
  last_sent_drag_vy_ = 0.0;

  if (notify_flutter && was_dragging && channel_) {
    flutter::EncodableMap payload;
    payload[flutter::EncodableValue("dragging")] =
        flutter::EncodableValue(false);
    payload[flutter::EncodableValue("tilt")] = flutter::EncodableValue(0.0);
    payload[flutter::EncodableValue("vx")] = flutter::EncodableValue(0.0);
    payload[flutter::EncodableValue("vy")] = flutter::EncodableValue(0.0);
    channel_->InvokeMethod(
        "onDesktopPetDragState",
        std::make_unique<flutter::EncodableValue>(std::move(payload)));
  }
}

void PocketPetWindowsBridge::StartPetMouseMonitor() {
  if (!hwnd_ || !::IsWindow(hwnd_)) return;
  if (!mouse_monitor_active_) {
    ::SetTimer(hwnd_, kMouseMonitorTimerId, kMouseMonitorIntervalMs, nullptr);
    mouse_monitor_active_ = true;
  }
}

void PocketPetWindowsBridge::StopPetMouseMonitor() {
  if (mouse_monitor_active_ && hwnd_ && ::IsWindow(hwnd_)) {
    ::KillTimer(hwnd_, kMouseMonitorTimerId);
  }
  mouse_monitor_active_ = false;
  if (last_hover_state_ && channel_) {
    last_hover_state_ = false;
    flutter::EncodableMap payload;
    payload[flutter::EncodableValue("hovering")] =
        flutter::EncodableValue(false);
    channel_->InvokeMethod(
        "onDesktopPetHover",
        std::make_unique<flutter::EncodableValue>(std::move(payload)));
  }
  last_look_x_ = 0.0;
  last_look_y_ = 0.0;
}

void PocketPetWindowsBridge::TickPetMouseMonitor() {
  if (!is_mini_mode_ || !hwnd_ || !::IsWindow(hwnd_) ||
      !::IsWindowVisible(hwnd_)) {
    StopPetMouseMonitor();
    return;
  }
  if (is_dragging_pet_ || pet_menu_open_ || tray_menu_open_) {
    return;
  }

  RECT win_rect{};
  if (!::GetWindowRect(hwnd_, &win_rect)) return;
  POINT cursor{};
  ::GetCursorPos(&cursor);

  const bool inside = ::PtInRect(&win_rect, cursor) != FALSE;
  if (inside != last_hover_state_) {
    last_hover_state_ = inside;
    if (channel_) {
      flutter::EncodableMap payload;
      payload[flutter::EncodableValue("hovering")] =
          flutter::EncodableValue(inside);
      channel_->InvokeMethod(
          "onDesktopPetHover",
          std::make_unique<flutter::EncodableValue>(std::move(payload)));
    }
  }

  if (follow_cursor_enabled_ && channel_) {
    const double dpi_scale = GetWindowScaleFactor(hwnd_);
    const double center_x = (win_rect.left + win_rect.right) * 0.5;
    const double center_y =
        win_rect.top + (win_rect.bottom - win_rect.top) * 0.48;
    const double dx = static_cast<double>(cursor.x) - center_x;
    const double dy = static_cast<double>(cursor.y) - center_y;
    const double denom_ref = 190.0 * dpi_scale;
    const double nx = ClampDouble(dx / (std::abs(dx) + denom_ref), -1.0, 1.0);
    const double ny = ClampDouble(dy / (std::abs(dy) + denom_ref), -1.0, 1.0);
    if (std::abs(nx - last_look_x_) > 0.035 ||
        std::abs(ny - last_look_y_) > 0.035) {
      last_look_x_ = nx;
      last_look_y_ = ny;
      flutter::EncodableMap payload;
      payload[flutter::EncodableValue("nx")] = flutter::EncodableValue(nx);
      payload[flutter::EncodableValue("ny")] = flutter::EncodableValue(ny);
      channel_->InvokeMethod(
          "onDesktopCursorLook",
          std::make_unique<flutter::EncodableValue>(std::move(payload)));
    }
  }
}

bool PocketPetWindowsBridge::OpenExternalUrl(const std::string& raw_url) const {
  const std::string trimmed = TrimAscii(raw_url);
  if (!HasHttpOrHttpsScheme(trimmed)) {
    return false;
  }
  const std::wstring wide_url = Utf16FromUtf8(trimmed);
  if (wide_url.empty()) {
    return false;
  }
  const HINSTANCE launched =
      ::ShellExecuteW(hwnd_, L"open", wide_url.c_str(), nullptr, nullptr,
                      SW_SHOWNORMAL);
  return reinterpret_cast<INT_PTR>(launched) > 32;
}

bool PocketPetWindowsBridge::RevealFileInExplorer(
    const std::string& raw_path) const {
  const std::string trimmed = TrimAscii(raw_path);
  if (trimmed.empty()) {
    return false;
  }
  for (const unsigned char ch : trimmed) {
    if (ch < 0x20 || ch == '"') {
      return false;
    }
  }
  const std::wstring wide_path = Utf16FromUtf8(trimmed);
  if (wide_path.empty()) {
    return false;
  }
  const DWORD attrs = ::GetFileAttributesW(wide_path.c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES) {
    return false;
  }
  const std::wstring param = L"/select,\"" + wide_path + L"\"";
  const HINSTANCE launched = ::ShellExecuteW(
      hwnd_, L"open", L"explorer.exe", param.c_str(), nullptr, SW_SHOWNORMAL);
  return reinterpret_cast<INT_PTR>(launched) > 32;
}

bool PocketPetWindowsBridge::OpenWindowsNotificationSettings() const {
  const HINSTANCE launched = ::ShellExecuteW(
      hwnd_, L"open", L"ms-settings:notifications", nullptr, nullptr,
      SW_SHOWNORMAL);
  return reinterpret_cast<INT_PTR>(launched) > 32;
}

bool PocketPetWindowsBridge::PlayCeramicSoundCue(
    const std::string& cue_key) const {
  if (!IsSafeCueKey(cue_key)) {
    return false;
  }
  const std::wstring exe_dir = GetExecutableDirectory();
  if (exe_dir.empty()) {
    return false;
  }
  const std::wstring wav_path =
      exe_dir + L"\\data\\flutter_assets\\assets\\sounds\\sfx_" +
      Utf16FromUtf8(cue_key) + L".wav";
  const DWORD attrs = ::GetFileAttributesW(wav_path.c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES ||
      (attrs & FILE_ATTRIBUTE_DIRECTORY) != 0) {
    return false;
  }
  return ::PlaySoundW(wav_path.c_str(), nullptr,
                      SND_FILENAME | SND_ASYNC | SND_NODEFAULT) != FALSE;
}

std::optional<std::string> PocketPetWindowsBridge::ReadSecureSecret(
    const std::string& key) const {
  if (!IsSafeSecretKey(key)) {
    return std::nullopt;
  }
  const std::wstring file_path = GetSecureVaultFilePath(key, false);
  if (file_path.empty()) {
    return std::nullopt;
  }
  std::vector<BYTE> cipher_buf;
  if (!ReadBytesFromFile(file_path, &cipher_buf) || cipher_buf.empty()) {
    return std::nullopt;
  }
  DATA_BLOB in_blob{};
  in_blob.cbData = static_cast<DWORD>(cipher_buf.size());
  in_blob.pbData = cipher_buf.data();
  DATA_BLOB out_blob{};
  const BOOL ok =
      ::CryptUnprotectData(&in_blob, nullptr, nullptr, nullptr, nullptr,
                           CRYPTPROTECT_UI_FORBIDDEN, &out_blob);
  if (ok == FALSE || !out_blob.pbData) {
    if (out_blob.pbData) {
      ::LocalFree(out_blob.pbData);
    }
    return std::nullopt;
  }
  std::string result_str(reinterpret_cast<const char*>(out_blob.pbData),
                         static_cast<size_t>(out_blob.cbData));
  ::SecureZeroMemory(out_blob.pbData, out_blob.cbData);
  ::LocalFree(out_blob.pbData);
  return result_str;
}

bool PocketPetWindowsBridge::WriteSecureSecret(
    const std::string& key,
    const std::string& value) const {
  if (!IsSafeSecretKey(key)) {
    return false;
  }
  if (value.empty()) {
    return DeleteSecureSecret(key);
  }
  if (value.size() > 65536) {
    return false;
  }
  const std::wstring file_path = GetSecureVaultFilePath(key, true);
  if (file_path.empty()) {
    return false;
  }
  std::vector<BYTE> plain_buf(value.size());
  std::memcpy(plain_buf.data(), value.data(), value.size());
  DATA_BLOB in_blob{};
  in_blob.cbData = static_cast<DWORD>(plain_buf.size());
  in_blob.pbData = plain_buf.data();
  DATA_BLOB out_blob{};
  const BOOL ok = ::CryptProtectData(&in_blob, L"PocketPetSecret", nullptr,
                                     nullptr, nullptr,
                                     CRYPTPROTECT_UI_FORBIDDEN, &out_blob);
  if (!plain_buf.empty()) {
    ::SecureZeroMemory(plain_buf.data(), plain_buf.size());
  }
  if (ok == FALSE || !out_blob.pbData || out_blob.cbData == 0) {
    if (out_blob.pbData) {
      ::LocalFree(out_blob.pbData);
    }
    return false;
  }
  const bool written =
      WriteBytesAtomically(file_path, out_blob.pbData, out_blob.cbData);
  ::SecureZeroMemory(out_blob.pbData, out_blob.cbData);
  ::LocalFree(out_blob.pbData);
  return written;
}

bool PocketPetWindowsBridge::DeleteSecureSecret(const std::string& key) const {
  if (!IsSafeSecretKey(key)) {
    return false;
  }
  const std::wstring file_path = GetSecureVaultFilePath(key, false);
  if (file_path.empty()) {
    return false;
  }
  if (::DeleteFileW(file_path.c_str()) != FALSE) {
    return true;
  }
  const DWORD err = ::GetLastError();
  return err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND;
}

std::string PocketPetWindowsBridge::GetAppDataDirectory() const {
  std::wstring base_dir = GetWideEnvVar(L"LOCALAPPDATA");
  if (base_dir.empty()) {
    base_dir = GetWideEnvVar(L"APPDATA");
  }
  if (base_dir.empty()) {
    base_dir = GetWideEnvVar(L"USERPROFILE");
  }
  if (base_dir.empty()) {
    base_dir = GetExecutableDirectory();
  }
  while (!base_dir.empty() &&
         (base_dir.back() == L'\\' || base_dir.back() == L'/')) {
    base_dir.pop_back();
  }
  if (base_dir.empty()) {
    return std::string();
  }
  const std::wstring app_dir = base_dir + L"\\PocketPet";
  if (!EnsureDirectoryExists(app_dir)) {
    return std::string();
  }
  return Utf8FromUtf16(app_dir.c_str());
}

DWORD WINAPI PocketPetWindowsBridge::AudioCaptureThreadProc(LPVOID param) {
  auto* self = reinterpret_cast<PocketPetWindowsBridge*>(param);
  if (self) {
    self->RunAudioCaptureLoop();
  }
  return 0;
}

void PocketPetWindowsBridge::RunAudioCaptureLoop() {
  for (;;) {
    ::WaitForSingleObject(audio_event_, 100);
    ::EnterCriticalSection(&audio_lock_);
    const bool active = audio_recording_;
    HWAVEIN handle = wave_in_;
    if (!active || !handle) {
      ::LeaveCriticalSection(&audio_lock_);
      break;
    }
    for (size_t i = 0; i < kWaveBufferCount; ++i) {
      WAVEHDR& hdr = wave_headers_[i];
      if ((hdr.dwFlags & WHDR_DONE) == 0) {
        continue;
      }
      if (hdr.dwBytesRecorded > 0 && audio_recording_) {
        const size_t remaining = audio_max_bytes_ > audio_pcm_bytes_.size()
                                     ? audio_max_bytes_ - audio_pcm_bytes_.size()
                                     : 0;
        const size_t to_copy = std::min(
            static_cast<size_t>(hdr.dwBytesRecorded), remaining);
        if (to_copy > 0 && hdr.lpData) {
          const uint8_t* ptr = reinterpret_cast<const uint8_t*>(hdr.lpData);
          audio_pcm_bytes_.insert(audio_pcm_bytes_.end(), ptr, ptr + to_copy);
        }
        hdr.dwBytesRecorded = 0;
        if (audio_pcm_bytes_.size() >= audio_max_bytes_) {
          audio_recording_ = false;
        }
      }
      if (audio_recording_) {
        hdr.dwFlags &= ~static_cast<DWORD>(WHDR_DONE);
        hdr.dwBytesRecorded = 0;
        ::waveInAddBuffer(handle, &hdr, sizeof(WAVEHDR));
      }
    }
    const bool keep_going = audio_recording_;
    ::LeaveCriticalSection(&audio_lock_);
    if (!keep_going) {
      break;
    }
  }
}

flutter::EncodableMap PocketPetWindowsBridge::StartAudioRecording(
    int max_duration_sec) {
  flutter::EncodableMap res;
  const int safe_sec = std::clamp(max_duration_sec, 1, 30);

  ::EnterCriticalSection(&audio_lock_);
  const bool busy = audio_recording_ || wave_in_ != nullptr;
  ::LeaveCriticalSection(&audio_lock_);
  if (busy) {
    res[flutter::EncodableValue("ok")] = flutter::EncodableValue(false);
    res[flutter::EncodableValue("errorCode")] =
        flutter::EncodableValue(std::string("busy"));
    res[flutter::EncodableValue("message")] = flutter::EncodableValue(
        std::string("正在录音中，请先完成或取消当前收音。"));
    return res;
  }

  HANDLE ev = ::CreateEventW(nullptr, FALSE, FALSE, nullptr);
  if (!ev) {
    res[flutter::EncodableValue("ok")] = flutter::EncodableValue(false);
    res[flutter::EncodableValue("errorCode")] =
        flutter::EncodableValue(std::string("audio_error"));
    res[flutter::EncodableValue("message")] =
        flutter::EncodableValue(std::string("创建音频事件句柄失败。"));
    return res;
  }

  WAVEFORMATEX wfx{};
  wfx.wFormatTag = WAVE_FORMAT_PCM;
  wfx.nChannels = 1;
  wfx.nSamplesPerSec = 16000;
  wfx.wBitsPerSample = 16;
  wfx.nBlockAlign = 2;
  wfx.nAvgBytesPerSec = 32000;
  wfx.cbSize = 0;

  HWAVEIN handle = nullptr;
  const MMRESULT open_rc = ::waveInOpen(
      &handle, WAVE_MAPPER, &wfx, reinterpret_cast<DWORD_PTR>(ev), 0,
      CALLBACK_EVENT);
  if (open_rc != MMSYSERR_NOERROR || !handle) {
    ::CloseHandle(ev);
    res[flutter::EncodableValue("ok")] = flutter::EncodableValue(false);
    res[flutter::EncodableValue("errorCode")] =
        flutter::EncodableValue(std::string("audio_error"));
    res[flutter::EncodableValue("message")] = flutter::EncodableValue(
        std::string("打开 Windows 麦克风失败，请检查录音设备与系统隐私权限。"));
    return res;
  }

  ::EnterCriticalSection(&audio_lock_);
  wave_in_ = handle;
  audio_event_ = ev;
  audio_pcm_bytes_.clear();
  audio_pcm_bytes_.reserve(static_cast<size_t>(safe_sec) * 32000);
  audio_max_bytes_ = static_cast<size_t>(safe_sec) * 32000;
  audio_recording_ = true;

  bool prep_ok = true;
  for (size_t i = 0; i < kWaveBufferCount; ++i) {
    wave_chunks_[i].assign(kWaveChunkBytes, 0);
    std::memset(&wave_headers_[i], 0, sizeof(WAVEHDR));
    wave_headers_[i].lpData = reinterpret_cast<LPSTR>(wave_chunks_[i].data());
    wave_headers_[i].dwBufferLength = kWaveChunkBytes;
    if (::waveInPrepareHeader(handle, &wave_headers_[i], sizeof(WAVEHDR)) !=
            MMSYSERR_NOERROR ||
        ::waveInAddBuffer(handle, &wave_headers_[i], sizeof(WAVEHDR)) !=
            MMSYSERR_NOERROR) {
      prep_ok = false;
      break;
    }
  }
  ::LeaveCriticalSection(&audio_lock_);

  if (!prep_ok || ::waveInStart(handle) != MMSYSERR_NOERROR) {
    StopAudioRecording(true);
    res[flutter::EncodableValue("ok")] = flutter::EncodableValue(false);
    res[flutter::EncodableValue("errorCode")] =
        flutter::EncodableValue(std::string("audio_error"));
    res[flutter::EncodableValue("message")] =
        flutter::EncodableValue(std::string("启动 Windows 麦克风录音失败。"));
    return res;
  }

  HANDLE thread_handle = ::CreateThread(
      nullptr, 0, &PocketPetWindowsBridge::AudioCaptureThreadProc, this, 0,
      nullptr);
  if (!thread_handle) {
    StopAudioRecording(true);
    res[flutter::EncodableValue("ok")] = flutter::EncodableValue(false);
    res[flutter::EncodableValue("errorCode")] =
        flutter::EncodableValue(std::string("audio_error"));
    res[flutter::EncodableValue("message")] =
        flutter::EncodableValue(std::string("启动录音采集线程失败。"));
    return res;
  }

  ::EnterCriticalSection(&audio_lock_);
  audio_thread_ = thread_handle;
  ::LeaveCriticalSection(&audio_lock_);

  res[flutter::EncodableValue("ok")] = flutter::EncodableValue(true);
  return res;
}

flutter::EncodableMap PocketPetWindowsBridge::StopAudioRecording(bool cancel) {
  flutter::EncodableMap res;

  ::EnterCriticalSection(&audio_lock_);
  audio_recording_ = false;
  HANDLE ev = audio_event_;
  HANDLE th = audio_thread_;
  HWAVEIN handle = wave_in_;
  audio_thread_ = nullptr;
  audio_event_ = nullptr;
  wave_in_ = nullptr;
  ::LeaveCriticalSection(&audio_lock_);

  if (ev) {
    ::SetEvent(ev);
  }
  if (th) {
    ::WaitForSingleObject(th, 1500);
    ::CloseHandle(th);
  }

  if (handle) {
    ::waveInStop(handle);
    ::waveInReset(handle);
    if (!cancel) {
      ::EnterCriticalSection(&audio_lock_);
      for (size_t i = 0; i < kWaveBufferCount; ++i) {
        const WAVEHDR& hdr = wave_headers_[i];
        if ((hdr.dwFlags & WHDR_DONE) != 0 && hdr.dwBytesRecorded > 0 &&
            hdr.lpData) {
          const size_t remaining = audio_max_bytes_ > audio_pcm_bytes_.size()
                                       ? audio_max_bytes_ -
                                             audio_pcm_bytes_.size()
                                       : 0;
          const size_t to_copy =
              std::min(static_cast<size_t>(hdr.dwBytesRecorded), remaining);
          if (to_copy > 0) {
            const uint8_t* ptr = reinterpret_cast<const uint8_t*>(hdr.lpData);
            audio_pcm_bytes_.insert(audio_pcm_bytes_.end(), ptr, ptr + to_copy);
          }
        }
      }
      ::LeaveCriticalSection(&audio_lock_);
    }
    for (size_t i = 0; i < kWaveBufferCount; ++i) {
      if ((wave_headers_[i].dwFlags & WHDR_PREPARED) != 0) {
        ::waveInUnprepareHeader(handle, &wave_headers_[i], sizeof(WAVEHDR));
      }
      std::memset(&wave_headers_[i], 0, sizeof(WAVEHDR));
      wave_chunks_[i].clear();
    }
    ::waveInClose(handle);
  }
  if (ev) {
    ::CloseHandle(ev);
  }

  std::vector<uint8_t> pcm;
  ::EnterCriticalSection(&audio_lock_);
  if (!cancel) {
    pcm.swap(audio_pcm_bytes_);
  } else {
    audio_pcm_bytes_.clear();
  }
  ::LeaveCriticalSection(&audio_lock_);

  if (cancel) {
    res[flutter::EncodableValue("ok")] = flutter::EncodableValue(true);
    res[flutter::EncodableValue("cancelled")] = flutter::EncodableValue(true);
    return res;
  }

  if (pcm.empty()) {
    res[flutter::EncodableValue("ok")] = flutter::EncodableValue(false);
    res[flutter::EncodableValue("errorCode")] =
        flutter::EncodableValue(std::string("empty"));
    res[flutter::EncodableValue("message")] = flutter::EncodableValue(
        std::string("未采集到有效音频，请检查系统麦克风权限。"));
    return res;
  }

  const uint32_t data_size = static_cast<uint32_t>(pcm.size());
  const uint32_t riff_size = 36u + data_size;
  const uint32_t sample_rate = 16000u;
  const uint32_t byte_rate = 32000u;
  const uint16_t pcm_fmt = 1u;
  const uint16_t channels = 1u;
  const uint16_t block_align = 2u;
  const uint16_t bits = 16u;
  const uint32_t fmt_size = 16u;

  std::vector<uint8_t> wav(44 + pcm.size());
  std::memcpy(wav.data() + 0, "RIFF", 4);
  std::memcpy(wav.data() + 4, &riff_size, 4);
  std::memcpy(wav.data() + 8, "WAVE", 4);
  std::memcpy(wav.data() + 12, "fmt ", 4);
  std::memcpy(wav.data() + 16, &fmt_size, 4);
  std::memcpy(wav.data() + 20, &pcm_fmt, 2);
  std::memcpy(wav.data() + 22, &channels, 2);
  std::memcpy(wav.data() + 24, &sample_rate, 4);
  std::memcpy(wav.data() + 28, &byte_rate, 4);
  std::memcpy(wav.data() + 32, &block_align, 2);
  std::memcpy(wav.data() + 34, &bits, 2);
  std::memcpy(wav.data() + 36, "data", 4);
  std::memcpy(wav.data() + 40, &data_size, 4);
  std::memcpy(wav.data() + 44, pcm.data(), pcm.size());

  const int duration_ms =
      static_cast<int>((static_cast<uint64_t>(pcm.size()) * 1000ULL) / 32000ULL);
  res[flutter::EncodableValue("ok")] = flutter::EncodableValue(true);
  res[flutter::EncodableValue("cancelled")] = flutter::EncodableValue(false);
  res[flutter::EncodableValue("wavBytes")] =
      flutter::EncodableValue(std::move(wav));
  res[flutter::EncodableValue("durationMs")] =
      flutter::EncodableValue(duration_ms);
  res[flutter::EncodableValue("sampleRate")] = flutter::EncodableValue(16000);
  return res;
}
