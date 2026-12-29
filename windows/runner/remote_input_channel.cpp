#include "remote_input_channel.h"

#include <flutter/standard_method_codec.h>

namespace {

enum ActionBit : int {
  kBitUp = 0,
  kBitDown = 1,
  kBitLeft = 2,
  kBitRight = 3,
  kBitConfirm = 4,
  kBitBack = 5,
  kBitEpisodes = 6,
  kBitSettings = 7,
  kBitPrev = 8,
  kBitNext = 9,
  kBitSeekBack30 = 10,
  kBitSeekFwd30 = 11,
  kBitFullscreen = 12,
  kBitOsd = 13,
  kBitVolUp = 14,
  kBitVolDown = 15,
};

constexpr const char* kActionNames[16] = {
    "up",       "down",     "left",       "right",
    "confirm",  "back",     "episodes",   "settings",
    "prev",     "next",     "seekBack30", "seekFwd30",
    "fullscreen", "osd",    "volUp",      "volDown",
};

constexpr bool IsRepeatableAction(int bit) {
  return bit == kBitUp || bit == kBitDown || bit == kBitLeft ||
         bit == kBitRight || bit == kBitVolUp || bit == kBitVolDown;
}

constexpr SHORT kLeftStickDeadzone = 12000;
constexpr SHORT kRightStickDeadzone = 16000;
constexpr BYTE kTriggerThreshold = 128;

}  // namespace

RemoteInputHost::RemoteInputHost(HWND parent_hwnd,
                                 flutter::BinaryMessenger* main_messenger,
                                 std::function<bool()> is_overlay_active)
    : parent_hwnd_(parent_hwnd),
      is_overlay_active_(std::move(is_overlay_active)) {
  if (main_messenger) {
    main_channel_ =
        std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
            main_messenger, "kimbox/remote_input",
            &flutter::StandardMethodCodec::GetInstance());
  }
  LoadXInput();
  if (parent_hwnd_ && xinput_get_state_) {
    if (::SetTimer(parent_hwnd_, kPollTimerId, kPollIntervalMs, nullptr) != 0) {
      timer_started_ = true;
    }
  }
}

RemoteInputHost::~RemoteInputHost() {
  Dispose();
}

void RemoteInputHost::LoadXInput() {
  xinput_module_ = ::LoadLibraryW(L"xinput1_4.dll");
  if (!xinput_module_) {
    xinput_module_ = ::LoadLibraryW(L"xinput9_1_0.dll");
  }
  if (!xinput_module_) return;
  xinput_get_state_ = reinterpret_cast<XInputGetStateFn>(
      ::GetProcAddress(xinput_module_, "XInputGetState"));
  if (!xinput_get_state_) {
    ::FreeLibrary(xinput_module_);
    xinput_module_ = nullptr;
  }
}

void RemoteInputHost::AttachOverlayMessenger(
    flutter::BinaryMessenger* overlay_messenger) {
  if (disposed_ || !overlay_messenger) return;
  overlay_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          overlay_messenger, "kimbox/remote_input",
          &flutter::StandardMethodCodec::GetInstance());
}

void RemoteInputHost::DetachOverlayMessenger() {
  overlay_channel_.reset();
}

void RemoteInputHost::SuppressBackForMs(ULONGLONG ms) {
  const ULONGLONG until = ::GetTickCount64() + ms;
  if (until > suppress_back_until_ms_) {
    suppress_back_until_ms_ = until;
  }
}

void RemoteInputHost::Dispose() {
  if (disposed_) return;
  disposed_ = true;
  if (timer_started_ && parent_hwnd_ && ::IsWindow(parent_hwnd_)) {
    ::KillTimer(parent_hwnd_, kPollTimerId);
  }
  timer_started_ = false;
  overlay_channel_.reset();
  main_channel_.reset();
  xinput_get_state_ = nullptr;
  if (xinput_module_) {
    ::FreeLibrary(xinput_module_);
    xinput_module_ = nullptr;
  }
}

bool RemoteInputHost::IsAppForeground() const {
  HWND fg = ::GetForegroundWindow();
  if (!fg) return false;
  DWORD fg_pid = 0;
  ::GetWindowThreadProcessId(fg, &fg_pid);
  return fg_pid == ::GetCurrentProcessId();
}

void RemoteInputHost::DispatchAction(const char* action,
                                     const char* source,
                                     bool repeat) {
  if (disposed_ || !action) return;
  const bool is_back = std::string(action) == "back";
  const ULONGLONG now = ::GetTickCount64();
  if (is_back && !repeat && now < suppress_back_until_ms_) {
    return;
  }

  auto* target = main_channel_.get();
  const bool to_overlay =
      is_overlay_active_ && is_overlay_active_() && overlay_channel_;
  if (to_overlay) {
    target = overlay_channel_.get();
  }
  if (!target) return;

  if (is_back && !repeat) {
    suppress_back_until_ms_ = now + 260;
  }

  flutter::EncodableMap payload;
  payload[flutter::EncodableValue("action")] =
      flutter::EncodableValue(std::string(action));
  payload[flutter::EncodableValue("source")] =
      flutter::EncodableValue(std::string(source ? source : "gamepad"));
  payload[flutter::EncodableValue("repeat")] = flutter::EncodableValue(repeat);
  target->InvokeMethod(
      "remoteAction",
      std::make_unique<flutter::EncodableValue>(std::move(payload)));
}

void RemoteInputHost::PollGamepads() {
  if (disposed_ || !xinput_get_state_) return;
  if (!IsAppForeground()) {
    prev_mask_ = 0;
    return;
  }

  uint32_t cur_mask = 0;
  for (DWORD idx = 0; idx < XUSER_MAX_COUNT; ++idx) {
    XINPUT_STATE state{};
    if (xinput_get_state_(idx, &state) != ERROR_SUCCESS) {
      continue;
    }
    const auto& gp = state.Gamepad;
    const WORD btn = gp.wButtons;

    if (btn & XINPUT_GAMEPAD_DPAD_UP) cur_mask |= (1u << kBitUp);
    if (btn & XINPUT_GAMEPAD_DPAD_DOWN) cur_mask |= (1u << kBitDown);
    if (btn & XINPUT_GAMEPAD_DPAD_LEFT) cur_mask |= (1u << kBitLeft);
    if (btn & XINPUT_GAMEPAD_DPAD_RIGHT) cur_mask |= (1u << kBitRight);

    // 左摇杆采用主轴优先，避免斜推时同一帧同时触发上下+左右导致焦点斜跳两格
    const int lx = static_cast<int>(gp.sThumbLX);
    const int ly = static_cast<int>(gp.sThumbLY);
    const int abs_lx = lx < 0 ? -lx : lx;
    const int abs_ly = ly < 0 ? -ly : ly;
    if (abs_lx > kLeftStickDeadzone || abs_ly > kLeftStickDeadzone) {
      if (abs_lx >= abs_ly) {
        cur_mask |= (lx > 0) ? (1u << kBitRight) : (1u << kBitLeft);
      } else {
        cur_mask |= (ly > 0) ? (1u << kBitUp) : (1u << kBitDown);
      }
    }

    if (btn & XINPUT_GAMEPAD_A) cur_mask |= (1u << kBitConfirm);
    if (btn & XINPUT_GAMEPAD_B) cur_mask |= (1u << kBitBack);
    if (btn & XINPUT_GAMEPAD_X) cur_mask |= (1u << kBitEpisodes);
    if (btn & XINPUT_GAMEPAD_Y) cur_mask |= (1u << kBitSettings);
    if (btn & XINPUT_GAMEPAD_LEFT_SHOULDER) cur_mask |= (1u << kBitPrev);
    if (btn & XINPUT_GAMEPAD_RIGHT_SHOULDER) cur_mask |= (1u << kBitNext);
    if (gp.bLeftTrigger > kTriggerThreshold) cur_mask |= (1u << kBitSeekBack30);
    if (gp.bRightTrigger > kTriggerThreshold) cur_mask |= (1u << kBitSeekFwd30);
    if (btn & XINPUT_GAMEPAD_START) cur_mask |= (1u << kBitFullscreen);
    if (btn & XINPUT_GAMEPAD_BACK) cur_mask |= (1u << kBitOsd);

    if (gp.sThumbRY > kRightStickDeadzone) cur_mask |= (1u << kBitVolUp);
    if (gp.sThumbRY < -kRightStickDeadzone) cur_mask |= (1u << kBitVolDown);
  }

  const ULONGLONG now = ::GetTickCount64();
  for (int bit = 0; bit < kActionCount; ++bit) {
    const uint32_t flag = (1u << bit);
    const bool is_down = (cur_mask & flag) != 0;
    const bool was_down = (prev_mask_ & flag) != 0;
    if (is_down && !was_down) {
      hold_start_ms_[bit] = now;
      last_repeat_ms_[bit] = now;
      DispatchAction(kActionNames[bit], "gamepad", false);
    } else if (is_down && was_down && IsRepeatableAction(bit)) {
      if (now - hold_start_ms_[bit] >= kRepeatInitialDelayMs &&
          now - last_repeat_ms_[bit] >= kRepeatIntervalMs) {
        last_repeat_ms_[bit] = now;
        DispatchAction(kActionNames[bit], "gamepad", true);
      }
    }
  }
  prev_mask_ = cur_mask;
}

std::optional<LRESULT> RemoteInputHost::HandleMessage(UINT message,
                                                      WPARAM wparam,
                                                      LPARAM lparam) {
  if (disposed_) return std::nullopt;
  if (message == WM_TIMER && wparam == kPollTimerId) {
    PollGamepads();
    return 0;
  }
  if (message == WM_APPCOMMAND) {
    const UINT cmd = GET_APPCOMMAND_LPARAM(lparam);
    const char* action = nullptr;
    switch (cmd) {
      case APPCOMMAND_BROWSER_BACKWARD:
        action = "back";
        break;
      case APPCOMMAND_MEDIA_PLAY_PAUSE:
      case APPCOMMAND_MEDIA_PLAY:
      case APPCOMMAND_MEDIA_PAUSE:
        action = "playPause";
        break;
      case APPCOMMAND_MEDIA_NEXTTRACK:
        action = "next";
        break;
      case APPCOMMAND_MEDIA_PREVIOUSTRACK:
        action = "prev";
        break;
      case APPCOMMAND_MEDIA_FAST_FORWARD:
        action = "seekFwd30";
        break;
      case APPCOMMAND_MEDIA_REWIND:
        action = "seekBack30";
        break;
      default:
        break;
    }
    if (action) {
      DispatchAction(action, "appCommand", false);
      return TRUE;
    }
  }
  return std::nullopt;
}
