#ifndef RUNNER_POCKET_PET_BRIDGE_H_
#define RUNNER_POCKET_PET_BRIDGE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>
#include <mmsystem.h>

#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <vector>

inline constexpr wchar_t kSingleInstanceMutexName[] =
    L"Local\\PocketPet_SingleInstance_Mutex";
inline constexpr wchar_t kActivateInstanceMessageName[] =
    L"PocketPet_Activate_Instance_Message";

// Windows 原生硬件与桌面宿主桥接通道（com.pocketpet/native_bridge）
// 提供系统托盘常驻与右键菜单、Win32 通知中心 Toast 与定时提醒、
// 无边框置顶迷你桌宠模式、60fps 全局拖拽、外链安全打开与窑瓷 WAV 音效播放，零第三方 DLL 依赖。
class PocketPetWindowsBridge {
 public:
  PocketPetWindowsBridge(flutter::BinaryMessenger* messenger, HWND hwnd);
  ~PocketPetWindowsBridge();

  PocketPetWindowsBridge(const PocketPetWindowsBridge&) = delete;
  PocketPetWindowsBridge& operator=(const PocketPetWindowsBridge&) = delete;

  // 关闭按钮是否应拦截为「最小化到系统托盘」
  bool ShouldInterceptClose() const;

  // 隐藏窗口至系统托盘（不退出进程）
  void HideToTray();

  // 处理来自 FlutterWindow 的托盘、单实例激活、最小窗口尺寸与定时器消息
  std::optional<LRESULT> HandleWindowMessage(HWND hwnd,
                                               UINT message,
                                               WPARAM wparam,
                                               LPARAM lparam);

 private:
  struct ScheduledNotification {
    std::string id;
    std::wstring title;
    std::wstring body;
    std::string route;
    int64_t trigger_at_ms = 0;
    bool is_high_risk = false;
  };

  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  void InitTrayIcon();
  bool EnsureTrayIconAdded();
  void RemoveTrayIcon();
  void ShowTrayContextMenu();
  void RestoreAndFocusWindow();
  void QuitApplication();

  bool ShowBalloonNotification(const std::wstring& title,
                               const std::wstring& body,
                               const std::string& route,
                               bool is_high_risk);
  void ClearBalloonNotification();
  void CheckScheduledNotifications();
  void DispatchNotificationRoute(const std::string& route);
  void SendDesktopCommand(const std::string& command);

  bool SetDesktopWindowMode(const std::string& mode,
                            std::optional<double> scale,
                            std::optional<bool> pet_always_on_top);
  void EnterMiniMode();
  void EnterStandardMode();
  void ApplyCurrentTopmost();
  bool SetDesktopAlwaysOnTop(bool always_on_top, const std::string& target);
  bool SetDesktopPetScale(double scale);
  bool MoveDesktopWindow(double lx, double ly, bool clamp_to_screen);
  flutter::EncodableMap BuildDesktopScreenMetrics() const;
  bool TeleportDesktopPet(const std::string& anchor);
  bool ShowPetContextMenu(const flutter::EncodableMap* args);

  bool BeginDesktopPetDrag();
  void TickDesktopPetDrag();
  void EndDesktopPetDrag(bool notify_flutter);
  void StartPetMouseMonitor();
  void StopPetMouseMonitor();
  void TickPetMouseMonitor();

  bool OpenExternalUrl(const std::string& raw_url) const;
  bool RevealFileInExplorer(const std::string& raw_path) const;
  bool OpenWindowsNotificationSettings() const;
  bool PlayCeramicSoundCue(const std::string& cue_key) const;
  std::optional<std::string> ReadSecureSecret(const std::string& key) const;
  bool WriteSecureSecret(const std::string& key,
                         const std::string& value) const;
  bool DeleteSecureSecret(const std::string& key) const;
  std::string GetAppDataDirectory() const;
  flutter::EncodableMap StartAudioRecording(int max_duration_sec);
  flutter::EncodableMap StopAudioRecording(bool cancel);
  void RunAudioCaptureLoop();
  static DWORD WINAPI AudioCaptureThreadProc(LPVOID param);

  static constexpr size_t kWaveBufferCount = 4;
  static constexpr DWORD kWaveChunkBytes = 1600;

  HWND hwnd_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  HICON tray_icon_ = nullptr;
  bool tray_added_ = false;
  bool tray_menu_open_ = false;
  bool pet_menu_open_ = false;
  bool allow_exit_ = false;
  UINT taskbar_created_msg_ = 0;
  UINT activate_instance_msg_ = 0;

  bool is_mini_mode_ = false;
  bool standard_always_on_top_ = false;
  bool pet_always_on_top_ = true;
  double pet_scale_ = 1.0;
  bool follow_cursor_enabled_ = true;
  bool close_workbench_to_tray_ = true;
  bool roaming_enabled_ = true;

  bool has_saved_standard_rect_ = false;
  RECT saved_standard_rect_{};
  bool has_saved_pet_origin_ = false;
  POINT saved_pet_origin_{};

  bool is_dragging_pet_ = false;
  POINT drag_start_cursor_{};
  POINT drag_start_window_{};
  POINT last_drag_cursor_{};
  double smooth_drag_vx_ = 0.0;
  double smooth_drag_vy_ = 0.0;
  double last_sent_drag_tilt_ = 0.0;
  double last_sent_drag_vx_ = 0.0;
  double last_sent_drag_vy_ = 0.0;

  bool mouse_monitor_active_ = false;
  bool last_hover_state_ = false;
  double last_look_x_ = 0.0;
  double last_look_y_ = 0.0;

  std::string pending_notification_route_;
  std::string last_notification_route_;
  std::vector<ScheduledNotification> scheduled_notifications_;

  CRITICAL_SECTION audio_lock_{};
  bool audio_recording_ = false;
  HWAVEIN wave_in_ = nullptr;
  HANDLE audio_event_ = nullptr;
  HANDLE audio_thread_ = nullptr;
  WAVEHDR wave_headers_[kWaveBufferCount]{};
  std::vector<uint8_t> wave_chunks_[kWaveBufferCount];
  std::vector<uint8_t> audio_pcm_bytes_;
  size_t audio_max_bytes_ = 16000 * 2 * 15;
};

#endif  // RUNNER_POCKET_PET_BRIDGE_H_
