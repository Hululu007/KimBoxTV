#ifndef RUNNER_REMOTE_INPUT_CHANNEL_H_
#define RUNNER_REMOTE_INPUT_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>
#include <xinput.h>

#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>

class RemoteInputHost {
 public:
  RemoteInputHost(HWND parent_hwnd,
                  flutter::BinaryMessenger* main_messenger,
                  std::function<bool()> is_overlay_active);
  ~RemoteInputHost();

  void AttachOverlayMessenger(flutter::BinaryMessenger* overlay_messenger);
  void DetachOverlayMessenger();
  void SuppressBackForMs(ULONGLONG ms = 260);
  void Dispose();

  std::optional<LRESULT> HandleMessage(UINT message,
                                       WPARAM wparam,
                                       LPARAM lparam);

 private:
  static constexpr UINT_PTR kPollTimerId = 0x7901;
  static constexpr UINT kPollIntervalMs = 16;
  static constexpr ULONGLONG kRepeatInitialDelayMs = 380;
  static constexpr ULONGLONG kRepeatIntervalMs = 110;
  static constexpr int kActionCount = 16;

  using XInputGetStateFn = DWORD(WINAPI*)(DWORD, XINPUT_STATE*);

  void LoadXInput();
  void PollGamepads();
  bool IsAppForeground() const;
  void DispatchAction(const char* action, const char* source, bool repeat);

  HWND parent_hwnd_ = nullptr;
  std::function<bool()> is_overlay_active_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      main_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      overlay_channel_;

  HMODULE xinput_module_ = nullptr;
  XInputGetStateFn xinput_get_state_ = nullptr;
  bool disposed_ = false;
  bool timer_started_ = false;

  uint32_t prev_mask_ = 0;
  ULONGLONG hold_start_ms_[kActionCount]{};
  ULONGLONG last_repeat_ms_[kActionCount]{};
  ULONGLONG suppress_back_until_ms_ = 0;
};

#endif  // RUNNER_REMOTE_INPUT_CHANNEL_H_
