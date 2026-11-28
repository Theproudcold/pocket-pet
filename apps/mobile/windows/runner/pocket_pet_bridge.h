#ifndef RUNNER_POCKET_PET_BRIDGE_H_
#define RUNNER_POCKET_PET_BRIDGE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

// Windows 原生极薄硬件桥接通道（com.pocketpet/native_bridge）
// 提供默认浏览器外链打开、窗口置顶、窑瓷 WAV 音效播放与能力探测，保持零第三方 DLL 依赖。
class PocketPetWindowsBridge {
 public:
  PocketPetWindowsBridge(flutter::BinaryMessenger* messenger, HWND hwnd);
  ~PocketPetWindowsBridge();

  PocketPetWindowsBridge(const PocketPetWindowsBridge&) = delete;
  PocketPetWindowsBridge& operator=(const PocketPetWindowsBridge&) = delete;

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  bool OpenExternalUrl(const std::string& raw_url) const;
  bool PlayCeramicSoundCue(const std::string& cue_key) const;
  bool SetWindowAlwaysOnTop(bool always_on_top) const;

  HWND hwnd_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_POCKET_PET_BRIDGE_H_
