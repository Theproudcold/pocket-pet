#include "pocket_pet_bridge.h"

#include <flutter/standard_method_codec.h>
#include <mmsystem.h>
#include <shellapi.h>

#include <algorithm>
#include <cctype>
#include <string>

namespace {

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

std::string GetStringArg(const flutter::EncodableMap* args,
                         const char* key_name) {
  if (!args) return std::string();
  const auto it = args->find(flutter::EncodableValue(std::string(key_name)));
  if (it == args->end()) return std::string();
  const auto* val = std::get_if<std::string>(&it->second);
  return val ? *val : std::string();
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
}

PocketPetWindowsBridge::~PocketPetWindowsBridge() {
  if (channel_) {
    channel_->SetMethodCallHandler(nullptr);
    channel_.reset();
  }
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

  if (method == "playSoundCue") {
    const std::string cue_key = GetStringArg(args, "cueKey");
    result->Success(flutter::EncodableValue(PlayCeramicSoundCue(cue_key)));
    return;
  }

  if (method == "setDesktopAlwaysOnTop") {
    const bool always_on_top = GetBoolArg(args, "alwaysOnTop", false);
    result->Success(
        flutter::EncodableValue(SetWindowAlwaysOnTop(always_on_top)));
    return;
  }

  if (method == "getNotificationPermissionStatus") {
    result->Success(flutter::EncodableValue(std::string("unsupported")));
    return;
  }

  if (method == "drainPendingRearActions") {
    result->Success(flutter::EncodableValue(flutter::EncodableList{}));
    return;
  }

  if (method == "playLinearHaptic" || method == "speakText" ||
      method == "showLocalNotification") {
    result->Success(flutter::EncodableValue(false));
    return;
  }

  if (method == "notifySnapshotChanged" || method == "syncIosLiveActivity" ||
      method == "saveBridgeCredentials" || method == "preloadSoundCues" ||
      method == "syncScheduledNotifications" ||
      method == "cancelLocalNotification" ||
      method == "cancelAllLocalNotifications" ||
      method == "consumeInitialNotificationRoute" ||
      method == "syncDesktopPetNativeConfig") {
    result->Success();
    return;
  }

  result->NotImplemented();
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

bool PocketPetWindowsBridge::SetWindowAlwaysOnTop(bool always_on_top) const {
  if (!hwnd_ || !::IsWindow(hwnd_)) {
    return false;
  }
  return ::SetWindowPos(hwnd_, always_on_top ? HWND_TOPMOST : HWND_NOTOPMOST, 0,
                        0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE) !=
         FALSE;
}
