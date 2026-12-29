#include "native_modal_host.h"

#include <dwmapi.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <cmath>
#include <memory>

namespace {

constexpr wchar_t kScrimClassName[] = L"KIMBOX_NATIVE_MODAL_SCRIM";
constexpr wchar_t kModalClassName[] = L"KIMBOX_NATIVE_MODAL_CARD";
#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif
#ifndef DWMWA_BORDER_COLOR
#define DWMWA_BORDER_COLOR 34
#endif
constexpr DWORD kDwmwcpRound = 2;

bool GetStringArgModal(const flutter::EncodableMap* args,
                       const char* key,
                       std::string* out) {
  if (!args || !out) return false;
  auto it = args->find(flutter::EncodableValue(key));
  if (it == args->end()) return false;
  if (const auto* s = std::get_if<std::string>(&it->second)) {
    *out = *s;
    return true;
  }
  return false;
}

bool GetBoolArgModal(const flutter::EncodableMap* args,
                     const char* key,
                     bool* out) {
  if (!args || !out) return false;
  auto it = args->find(flutter::EncodableValue(key));
  if (it == args->end()) return false;
  if (const auto* b = std::get_if<bool>(&it->second)) {
    *out = *b;
    return true;
  }
  return false;
}

bool GetDoubleArgModal(const flutter::EncodableMap* args,
                       const char* key,
                       double* out) {
  if (!args || !out) return false;
  auto it = args->find(flutter::EncodableValue(key));
  if (it == args->end()) return false;
  if (const auto* d = std::get_if<double>(&it->second)) {
    *out = *d;
    return true;
  }
  if (const auto* i = std::get_if<int32_t>(&it->second)) {
    *out = static_cast<double>(*i);
    return true;
  }
  if (const auto* l = std::get_if<int64_t>(&it->second)) {
    *out = static_cast<double>(*l);
    return true;
  }
  return false;
}

}  // namespace

NativeModalHost::NativeModalHost(HWND parent_hwnd,
                                 HWND coord_hwnd,
                                 const flutter::DartProject& base_project,
                                 std::function<void()> on_zorder_changed)
    : parent_hwnd_(parent_hwnd),
      coord_hwnd_(coord_hwnd),
      base_project_(base_project),
      on_zorder_changed_(std::move(on_zorder_changed)) {}

NativeModalHost::~NativeModalHost() {
  DetachAndDispose();
}

void NativeModalHost::AttachMainMessenger(flutter::BinaryMessenger* messenger) {
  if (!messenger) return;
  main_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "kimbox/overlay_bridge",
          &flutter::StandardMethodCodec::GetInstance());
  main_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) { HandleMainCall(call, std::move(result)); });
}

void NativeModalHost::DetachAndDispose() {
  if (disposed_) return;
  disposed_ = true;
  modal_visible_ = false;
  has_pending_open_ = false;
  overlay_ready_ = false;

  if (main_channel_) {
    main_channel_->SetMethodCallHandler(nullptr);
    main_channel_.reset();
  }
  if (overlay_channel_) {
    overlay_channel_->SetMethodCallHandler(nullptr);
    overlay_channel_.reset();
  }
  if (overlay_controller_) {
    overlay_controller_.reset();
  }
  if (modal_hwnd_) {
    ::DestroyWindow(modal_hwnd_);
    modal_hwnd_ = nullptr;
  }
  if (scrim_hwnd_) {
    ::DestroyWindow(scrim_hwnd_);
    scrim_hwnd_ = nullptr;
  }
  if (scrim_brush_) {
    ::DeleteObject(scrim_brush_);
    scrim_brush_ = nullptr;
  }
  if (modal_bg_brush_) {
    ::DeleteObject(modal_bg_brush_);
    modal_bg_brush_ = nullptr;
  }
}

bool NativeModalHost::EnsureScrimWindow() {
  if (disposed_ || !parent_hwnd_) return false;
  if (scrim_hwnd_) return true;

  if (!scrim_brush_) {
    scrim_brush_ = ::CreateSolidBrush(RGB(0, 0, 0));
  }

  static bool registered = false;
  if (!registered) {
    WNDCLASSW wc{};
    wc.lpfnWndProc = NativeModalHost::ScrimWndProc;
    wc.hInstance = ::GetModuleHandleW(nullptr);
    wc.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
    wc.hbrBackground = scrim_brush_;
    wc.lpszClassName = kScrimClassName;
    ::RegisterClassW(&wc);
    registered = true;
  }

  scrim_hwnd_ = ::CreateWindowExW(
      WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, kScrimClassName,
      L"", WS_POPUP, 0, 0, 1, 1, parent_hwnd_, nullptr,
      ::GetModuleHandleW(nullptr), this);
  if (!scrim_hwnd_) return false;
  ::SetLayeredWindowAttributes(scrim_hwnd_, 0, 186, LWA_ALPHA);
  return true;
}

bool NativeModalHost::EnsureOverlayCreated(int init_w, int init_h) {
  if (disposed_ || !parent_hwnd_) return false;
  if (modal_hwnd_ && overlay_controller_) return true;

  if (!modal_bg_brush_) {
    modal_bg_brush_ = ::CreateSolidBrush(RGB(22, 27, 34));  // KimTheme.toolbarBg
  }

  static bool modal_registered = false;
  if (!modal_registered) {
    WNDCLASSW wc{};
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = NativeModalHost::ModalWndProc;
    wc.hInstance = ::GetModuleHandleW(nullptr);
    wc.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
    wc.hbrBackground = modal_bg_brush_;
    wc.lpszClassName = kModalClassName;
    ::RegisterClassW(&wc);
    modal_registered = true;
  }

  const int w = std::max(200, init_w);
  const int h = std::max(200, init_h);
  if (!modal_hwnd_) {
    modal_hwnd_ = ::CreateWindowExW(
        WS_EX_TOOLWINDOW, kModalClassName, L"KimBoxModal",
        WS_POPUP | WS_CLIPCHILDREN, 0, 0, w, h, parent_hwnd_, nullptr,
        ::GetModuleHandleW(nullptr), this);
    if (!modal_hwnd_) return false;
  }

  if (!overlay_controller_) {
    const HWND prev_fg = ::GetForegroundWindow();
    const HWND prev_focus = ::GetFocus();

    flutter::DartProject overlay_proj = base_project_;
    overlay_proj.set_dart_entrypoint("overlayMain");
    overlay_proj.set_dart_entrypoint_arguments({});
    overlay_proj.set_impeller_switch(flutter::ImpellerSwitch::Disabled);
    overlay_controller_ =
        std::make_unique<flutter::FlutterViewController>(w, h, overlay_proj);
    if (!overlay_controller_->engine() || !overlay_controller_->view()) {
      overlay_controller_.reset();
      return false;
    }

    HWND view_hwnd = overlay_controller_->view()->GetNativeWindow();
    ::SetParent(view_hwnd, modal_hwnd_);
    ::MoveWindow(view_hwnd, 0, 0, w, h, TRUE);
    ::ShowWindow(view_hwnd, SW_SHOWNA);

    overlay_channel_ =
        std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
            overlay_controller_->engine()->messenger(), "kimbox/overlay_bridge",
            &flutter::StandardMethodCodec::GetInstance());
    overlay_channel_->SetMethodCallHandler(
        [this](const flutter::MethodCall<flutter::EncodableValue>& call,
               std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                   result) { HandleOverlayCall(call, std::move(result)); });
    if (on_overlay_messenger_ready_) {
      on_overlay_messenger_ready_(overlay_controller_->engine()->messenger());
    }

    overlay_controller_->ForceRedraw();

    if (!modal_visible_ && prev_fg == parent_hwnd_) {
      if (::GetForegroundWindow() != parent_hwnd_) {
        ::SetForegroundWindow(parent_hwnd_);
      }
      if (prev_focus && ::IsWindow(prev_focus)) {
        ::SetFocus(prev_focus);
      } else if (coord_hwnd_) {
        ::SetFocus(coord_hwnd_);
      }
      if (::IsWindowVisible(parent_hwnd_)) {
        ::PostMessageW(parent_hwnd_, WM_NCACTIVATE, TRUE, 0);
      }
    }
  }

  ApplyRoundedCorners(w, h);
  return true;
}

void NativeModalHost::ApplyRoundedCorners(int w, int h) {
  if (!modal_hwnd_ || w <= 0 || h <= 0) return;
  if (w == last_corner_w_ && h == last_corner_h_) return;
  last_corner_w_ = w;
  last_corner_h_ = h;
  const DWORD corner = kDwmwcpRound;
  ::DwmSetWindowAttribute(modal_hwnd_, DWMWA_WINDOW_CORNER_PREFERENCE, &corner,
                          sizeof(corner));
  const COLORREF border_color = RGB(48, 54, 61);  // KimTheme.border (#30363D)
  ::DwmSetWindowAttribute(modal_hwnd_, DWMWA_BORDER_COLOR, &border_color,
                          sizeof(border_color));
}

void NativeModalHost::ApplyModalBounds(bool show_now) {
  if (!modal_visible_ || parent_hidden_ || disposed_) return;
  HWND ref = coord_hwnd_ ? coord_hwnd_ : parent_hwnd_;
  if (!ref) return;

  RECT crc{};
  if (!::GetClientRect(ref, &crc)) return;
  POINT tl{crc.left, crc.top};
  POINT br{crc.right, crc.bottom};
  ::ClientToScreen(ref, &tl);
  ::ClientToScreen(ref, &br);

  const int host_w = std::max(1, static_cast<int>(br.x - tl.x));
  const int host_h = std::max(1, static_cast<int>(br.y - tl.y));
  const double scale = std::max(1.0, dpr_);

  const int max_w = std::max(240, host_w - static_cast<int>(std::lround(40.0 * scale)));
  const int max_h = std::max(200, host_h - static_cast<int>(std::lround(40.0 * scale)));
  const int mw =
      std::clamp(static_cast<int>(std::lround(modal_logical_w_ * scale)), 240, max_w);
  const int mh =
      std::clamp(static_cast<int>(std::lround(modal_logical_h_ * scale)), 200, max_h);
  int mx = tl.x + (host_w - mw) / 2;
  int my = tl.y + (host_h - mh) / 2;
  if (anchor_ == "topLeft") {
    const int margin_x = static_cast<int>(std::lround(16.0 * scale));
    const int margin_y = static_cast<int>(std::lround(52.0 * scale));
    mx = std::clamp(tl.x + margin_x, tl.x, std::max(tl.x, tl.x + host_w - mw));
    my = std::clamp(tl.y + margin_y, tl.y, std::max(tl.y, tl.y + host_h - mh));
  } else if (anchor_ == "topRight") {
    const int margin_x = static_cast<int>(std::lround(16.0 * scale));
    const int margin_y = static_cast<int>(std::lround(84.0 * scale));
    mx = std::clamp(tl.x + host_w - mw - margin_x, tl.x,
                    std::max(tl.x, tl.x + host_w - mw));
    my = std::clamp(tl.y + margin_y, tl.y, std::max(tl.y, tl.y + host_h - mh));
  }

  const RECT scrim_rect{tl.x, tl.y, tl.x + host_w, tl.y + host_h};
  const RECT modal_rect{mx, my, mx + mw, my + mh};

  const bool scrim_vis =
      scrim_hwnd_ != nullptr && ::IsWindowVisible(scrim_hwnd_) != FALSE;
  const bool modal_vis =
      modal_hwnd_ != nullptr && ::IsWindowVisible(modal_hwnd_) != FALSE;

  if (show_now) {
    const bool scrim_ok = use_scrim_ ? scrim_vis : !scrim_vis;
    if (has_applied_bounds_ && applied_shown_ && scrim_ok && modal_vis &&
        (!use_scrim_ || ::EqualRect(&last_scrim_rect_, &scrim_rect)) &&
        ::EqualRect(&last_modal_rect_, &modal_rect)) {
      return;
    }

    const bool revealing = !modal_vis;
    const bool modal_rect_changed =
        !has_applied_bounds_ || !::EqualRect(&last_modal_rect_, &modal_rect);
    const bool modal_size_changed =
        !has_applied_bounds_ ||
        (last_modal_rect_.right - last_modal_rect_.left) != mw ||
        (last_modal_rect_.bottom - last_modal_rect_.top) != mh;
    const bool scrim_rect_changed =
        !has_applied_bounds_ || !::EqualRect(&last_scrim_rect_, &scrim_rect);

    if (use_scrim_) {
      EnsureScrimWindow();
    } else if (scrim_hwnd_ && scrim_vis) {
      ::ShowWindow(scrim_hwnd_, SW_HIDE);
    }

    if (modal_hwnd_) {
      if (revealing) {
        UINT show_flags = SWP_SHOWWINDOW;
        if (!use_scrim_) show_flags |= SWP_NOACTIVATE;
        ::SetWindowPos(modal_hwnd_, HWND_TOP, mx, my, mw, mh, show_flags);
      } else if (modal_rect_changed) {
        ::SetWindowPos(
            modal_hwnd_, nullptr, mx, my, mw, mh,
            SWP_NOZORDER | SWP_NOACTIVATE |
                (modal_size_changed ? 0 : SWP_NOSIZE));
      }

      if (overlay_controller_ && overlay_controller_->view()) {
        HWND view_hwnd = overlay_controller_->view()->GetNativeWindow();
        if (modal_size_changed) {
          ::SetWindowPos(view_hwnd, nullptr, 0, 0, mw, mh,
                         SWP_NOZORDER | SWP_NOACTIVATE);
        }
        if (!::IsWindowVisible(view_hwnd)) {
          ::ShowWindow(view_hwnd, SW_SHOW);
        }
        if (revealing || modal_size_changed) {
          overlay_controller_->ForceRedraw();
        }
      }
      ApplyRoundedCorners(mw, mh);
      if (revealing && use_scrim_) {
        ::SetForegroundWindow(modal_hwnd_);
        if (overlay_controller_ && overlay_controller_->view()) {
          ::SetFocus(overlay_controller_->view()->GetNativeWindow());
        }
      }
    }

    if (use_scrim_ && scrim_hwnd_ &&
        (!scrim_vis || scrim_rect_changed || revealing)) {
      HWND insert_after = modal_hwnd_ ? modal_hwnd_ : HWND_TOP;
      UINT flags = SWP_NOACTIVATE;
      if (!scrim_vis) flags |= SWP_SHOWWINDOW;
      ::SetWindowPos(scrim_hwnd_, insert_after, tl.x, tl.y, host_w, host_h,
                     flags);
    }

    if ((revealing || (use_scrim_ && !scrim_vis) || (!use_scrim_ && scrim_vis)) &&
        on_zorder_changed_) {
      on_zorder_changed_();
    }
  } else {
    const bool modal_rect_changed =
        !has_applied_bounds_ || !::EqualRect(&last_modal_rect_, &modal_rect);
    const bool modal_size_changed =
        !has_applied_bounds_ ||
        (last_modal_rect_.right - last_modal_rect_.left) != mw ||
        (last_modal_rect_.bottom - last_modal_rect_.top) != mh;
    if (has_applied_bounds_ && !applied_shown_ && !scrim_vis && !modal_vis &&
        !modal_rect_changed) {
      return;
    }

    if (modal_hwnd_) {
      ::SetWindowPos(modal_hwnd_, nullptr, mx, my, mw, mh,
                     SWP_NOZORDER | SWP_NOACTIVATE | SWP_HIDEWINDOW);
      if (overlay_controller_ && overlay_controller_->view()) {
        HWND view_hwnd = overlay_controller_->view()->GetNativeWindow();
        if (modal_size_changed) {
          ::SetWindowPos(view_hwnd, nullptr, 0, 0, mw, mh,
                         SWP_NOZORDER | SWP_NOACTIVATE);
        }
        if (!::IsWindowVisible(view_hwnd)) {
          ::ShowWindow(view_hwnd, SW_SHOW);
        }
        if (modal_size_changed) {
          overlay_controller_->ForceRedraw();
        }
      }
      ApplyRoundedCorners(mw, mh);
    }
  }

  last_scrim_rect_ = scrim_rect;
  last_modal_rect_ = modal_rect;
  applied_shown_ = show_now;
  has_applied_bounds_ = true;
}

void NativeModalHost::UpdateBounds(bool parent_hidden) {
  parent_hidden_ = parent_hidden;
  if (parent_hidden_) {
    applied_shown_ = false;
    if (modal_hwnd_ && ::IsWindowVisible(modal_hwnd_)) {
      ::ShowWindow(modal_hwnd_, SW_HIDE);
    }
    if (scrim_hwnd_ && ::IsWindowVisible(scrim_hwnd_)) {
      ::ShowWindow(scrim_hwnd_, SW_HIDE);
    }
    return;
  }
  if (modal_visible_) {
    ApplyModalBounds(!awaiting_modal_frame_);
  }
}

void NativeModalHost::SetParentHidden(bool hidden) {
  UpdateBounds(hidden);
}

void NativeModalHost::HideModal(bool notify_main) {
  const bool was_visible = modal_visible_;
  modal_visible_ = false;
  awaiting_modal_frame_ = false;
  has_pending_open_ = false;
  has_applied_bounds_ = false;
  applied_shown_ = false;
  if (modal_hwnd_) {
    ::KillTimer(modal_hwnd_, kShowFallbackTimerId);
  }
  const bool was_fg = modal_hwnd_ && ::GetForegroundWindow() == modal_hwnd_;
  if (modal_hwnd_ && ::IsWindowVisible(modal_hwnd_)) {
    ::ShowWindow(modal_hwnd_, SW_HIDE);
  }
  if (scrim_hwnd_ && ::IsWindowVisible(scrim_hwnd_)) {
    ::ShowWindow(scrim_hwnd_, SW_HIDE);
  }
  if (overlay_channel_ && overlay_ready_) {
    overlay_channel_->InvokeMethod("closeModal", nullptr);
  }
  if (was_fg && parent_hwnd_) {
    ::SetForegroundWindow(parent_hwnd_);
  }
  if (coord_hwnd_ && !parent_hidden_) {
    ::SetFocus(coord_hwnd_);
  }
  if (on_zorder_changed_) {
    on_zorder_changed_();
  }
  if (was_visible && on_modal_hidden_) {
    on_modal_hidden_();
  }
  if (was_visible && notify_main && main_channel_) {
    main_channel_->InvokeMethod("onModalClosed", nullptr);
  }
}

void NativeModalHost::HandleMainCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto& method = call.method_name();
  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());

  if (method == "prepareOverlay") {
    EnsureScrimWindow();
    const bool ok = EnsureOverlayCreated(700, 460);
    result->Success(flutter::EncodableValue(ok));
    return;
  }

  if (method == "pushState") {
    std::string state_json;
    if (GetStringArgModal(args, "json", &state_json)) {
      last_state_json_ = std::move(state_json);
      if (overlay_ready_ && overlay_channel_) {
        overlay_channel_->InvokeMethod(
            "syncState", std::make_unique<flutter::EncodableValue>(last_state_json_));
      }
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "pushEvent") {
    if (overlay_ready_ && overlay_channel_ && args) {
      overlay_channel_->InvokeMethod(
          "onMainEvent",
          std::make_unique<flutter::EncodableValue>(*args));
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "openModal") {
    std::string kind, payload_json;
    std::string anchor = "center";
    bool scrim = true;
    double w = 700.0, h = 460.0, dpr = 1.0;
    GetStringArgModal(args, "kind", &kind);
    GetStringArgModal(args, "payloadJson", &payload_json);
    GetStringArgModal(args, "anchor", &anchor);
    GetBoolArgModal(args, "scrim", &scrim);
    GetDoubleArgModal(args, "width", &w);
    GetDoubleArgModal(args, "height", &h);
    GetDoubleArgModal(args, "dpr", &dpr);

    modal_logical_w_ = std::max(240.0, w);
    modal_logical_h_ = std::max(200.0, h);
    dpr_ = std::max(1.0, dpr);
    use_scrim_ = scrim;
    anchor_ = anchor.empty() ? "center" : anchor;

    const int init_w = static_cast<int>(std::lround(modal_logical_w_ * dpr_));
    const int init_h = static_cast<int>(std::lround(modal_logical_h_ * dpr_));
    if ((use_scrim_ && !EnsureScrimWindow()) ||
        !EnsureOverlayCreated(init_w, init_h)) {
      result->Success(flutter::EncodableValue(false));
      return;
    }
    if (!use_scrim_ && scrim_hwnd_ && ::IsWindowVisible(scrim_hwnd_)) {
      ::ShowWindow(scrim_hwnd_, SW_HIDE);
    }

    pending_kind_ = kind;
    pending_payload_json_ = payload_json;
    modal_visible_ = true;
    awaiting_modal_frame_ = true;

    ApplyModalBounds(false);
    if (modal_hwnd_) {
      ::SetTimer(modal_hwnd_, kShowFallbackTimerId, 220, nullptr);
    }

    if (overlay_ready_ && overlay_channel_) {
      has_pending_open_ = false;
      flutter::EncodableMap om;
      om[flutter::EncodableValue("kind")] = flutter::EncodableValue(kind);
      om[flutter::EncodableValue("payloadJson")] =
          flutter::EncodableValue(payload_json);
      overlay_channel_->InvokeMethod(
          "openModal", std::make_unique<flutter::EncodableValue>(om));
    } else {
      has_pending_open_ = true;
    }

    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "resizeModal") {
    double w = modal_logical_w_, h = modal_logical_h_, dpr = dpr_;
    GetDoubleArgModal(args, "width", &w);
    GetDoubleArgModal(args, "height", &h);
    GetDoubleArgModal(args, "dpr", &dpr);
    modal_logical_w_ = std::max(240.0, w);
    modal_logical_h_ = std::max(200.0, h);
    dpr_ = std::max(1.0, dpr);
    if (modal_visible_) {
      ApplyModalBounds(!awaiting_modal_frame_);
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "closeModal") {
    HideModal(false);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "updateHostBounds") {
    double dpr = dpr_;
    if (GetDoubleArgModal(args, "dpr", &dpr)) {
      dpr_ = std::max(1.0, dpr);
    }
    if (modal_visible_) {
      ApplyModalBounds(!awaiting_modal_frame_);
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }

  result->NotImplemented();
}

void NativeModalHost::HandleOverlayCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto& method = call.method_name();
  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());

  if (method == "overlayReady") {
    overlay_ready_ = true;
    if (!last_state_json_.empty() && overlay_channel_) {
      overlay_channel_->InvokeMethod(
          "syncState", std::make_unique<flutter::EncodableValue>(last_state_json_));
    }
    if (has_pending_open_ && modal_visible_ && overlay_channel_) {
      has_pending_open_ = false;
      flutter::EncodableMap om;
      om[flutter::EncodableValue("kind")] = flutter::EncodableValue(pending_kind_);
      om[flutter::EncodableValue("payloadJson")] =
          flutter::EncodableValue(pending_payload_json_);
      overlay_channel_->InvokeMethod(
          "openModal", std::make_unique<flutter::EncodableValue>(om));
    } else if (!modal_visible_ && !has_pending_open_ && parent_hwnd_ &&
               ::IsWindowVisible(parent_hwnd_) && !::IsIconic(parent_hwnd_)) {
      HWND fg = ::GetForegroundWindow();
      DWORD fg_pid = 0;
      if (fg) ::GetWindowThreadProcessId(fg, &fg_pid);
      if (fg == nullptr ||
          (fg_pid == ::GetCurrentProcessId() && fg != parent_hwnd_)) {
        ::SetForegroundWindow(parent_hwnd_);
        if (coord_hwnd_) {
          ::SetFocus(coord_hwnd_);
        }
        ::PostMessageW(parent_hwnd_, WM_NCACTIVATE, TRUE, 0);
      }
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "modalReady") {
    if (modal_hwnd_) {
      ::KillTimer(modal_hwnd_, kShowFallbackTimerId);
    }
    double w = modal_logical_w_, h = modal_logical_h_;
    const bool has_w = GetDoubleArgModal(args, "width", &w);
    const bool has_h = GetDoubleArgModal(args, "height", &h);
    const bool size_changed =
        (has_w && std::abs(w - modal_logical_w_) > 1.0) ||
        (has_h && std::abs(h - modal_logical_h_) > 1.0);
    if (has_w) modal_logical_w_ = std::max(240.0, w);
    if (has_h) modal_logical_h_ = std::max(200.0, h);

    if (modal_visible_ && !parent_hidden_ && !disposed_) {
      const bool was_awaiting = awaiting_modal_frame_;
      awaiting_modal_frame_ = false;
      if (was_awaiting && size_changed && overlay_controller_ &&
          overlay_controller_->engine()) {
        ApplyModalBounds(false);
        if (modal_hwnd_) {
          ::SetTimer(modal_hwnd_, kShowFallbackTimerId, 120, nullptr);
        }
        overlay_controller_->engine()->SetNextFrameCallback([this]() {
          if (disposed_ || !modal_visible_ || parent_hidden_ ||
              awaiting_modal_frame_) {
            return;
          }
          if (modal_hwnd_) {
            ::KillTimer(modal_hwnd_, kShowFallbackTimerId);
          }
          ApplyModalBounds(true);
        });
        overlay_controller_->ForceRedraw();
      } else {
        ApplyModalBounds(true);
      }
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "resizeSelf") {
    double w = modal_logical_w_, h = modal_logical_h_;
    GetDoubleArgModal(args, "width", &w);
    GetDoubleArgModal(args, "height", &h);
    if (std::abs(w - modal_logical_w_) > 1.0 || std::abs(h - modal_logical_h_) > 1.0) {
      modal_logical_w_ = std::max(240.0, w);
      modal_logical_h_ = std::max(200.0, h);
      if (modal_visible_) {
        ApplyModalBounds(!awaiting_modal_frame_);
      }
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "dismissModal") {
    HideModal(true);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "invokeMain") {
    if (!main_channel_) {
      result->Error("no_main", "Main bridge is unavailable");
      return;
    }
    auto shared_res = std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>(
        std::move(result));
    auto proxy_res = std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
        [shared_res](const flutter::EncodableValue* val) {
          if (val) {
            shared_res->Success(*val);
          } else {
            shared_res->Success();
          }
        },
        [shared_res](const std::string& code,
                     const std::string& msg,
                     const flutter::EncodableValue* details) {
          if (details) {
            shared_res->Error(code, msg, *details);
          } else {
            shared_res->Error(code, msg);
          }
        },
        [shared_res]() { shared_res->NotImplemented(); });

    std::unique_ptr<flutter::EncodableValue> fwd_args =
        call.arguments()
            ? std::make_unique<flutter::EncodableValue>(*call.arguments())
            : nullptr;
    main_channel_->InvokeMethod("invokeFromOverlay", std::move(fwd_args),
                                std::move(proxy_res));
    return;
  }

  result->NotImplemented();
}

LRESULT CALLBACK NativeModalHost::ScrimWndProc(HWND hwnd,
                                               UINT msg,
                                               WPARAM wp,
                                               LPARAM lp) {
  if (msg == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lp);
    auto* self = reinterpret_cast<NativeModalHost*>(cs->lpCreateParams);
    ::SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    return ::DefWindowProcW(hwnd, msg, wp, lp);
  }
  auto* self =
      reinterpret_cast<NativeModalHost*>(::GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (self) return self->HandleScrimMessage(hwnd, msg, wp, lp);
  return ::DefWindowProcW(hwnd, msg, wp, lp);
}

LRESULT NativeModalHost::HandleScrimMessage(HWND hwnd,
                                            UINT msg,
                                            WPARAM wp,
                                            LPARAM lp) {
  switch (msg) {
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_ERASEBKGND: {
      HDC hdc = reinterpret_cast<HDC>(wp);
      if (hdc && scrim_brush_) {
        RECT rc{};
        ::GetClientRect(hwnd, &rc);
        ::FillRect(hdc, &rc, scrim_brush_);
      }
      return 1;
    }
    case WM_LBUTTONDOWN:
    case WM_RBUTTONDOWN:
      return 0;
    case WM_LBUTTONUP:
    case WM_RBUTTONUP:
      HideModal(true);
      return 0;
  }
  return ::DefWindowProcW(hwnd, msg, wp, lp);
}

LRESULT CALLBACK NativeModalHost::ModalWndProc(HWND hwnd,
                                               UINT msg,
                                               WPARAM wp,
                                               LPARAM lp) {
  if (msg == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lp);
    auto* self = reinterpret_cast<NativeModalHost*>(cs->lpCreateParams);
    ::SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    return ::DefWindowProcW(hwnd, msg, wp, lp);
  }
  auto* self =
      reinterpret_cast<NativeModalHost*>(::GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (self) return self->HandleModalMessage(hwnd, msg, wp, lp);
  return ::DefWindowProcW(hwnd, msg, wp, lp);
}

LRESULT NativeModalHost::HandleModalMessage(HWND hwnd,
                                            UINT msg,
                                            WPARAM wp,
                                            LPARAM lp) {
  if (modal_visible_ && msg == WM_ACTIVATE && parent_hwnd_ &&
      ::IsWindowVisible(parent_hwnd_)) {
    const WORD act_state = LOWORD(wp);
    HWND other = reinterpret_cast<HWND>(lp);
    if (act_state == WA_INACTIVE) {
      if (other != parent_hwnd_ && other != modal_hwnd_ &&
          !(other && ::IsChild(parent_hwnd_, other))) {
        ::PostMessageW(parent_hwnd_, WM_NCACTIVATE, FALSE, lp);
      }
    } else {
      ::PostMessageW(parent_hwnd_, WM_NCACTIVATE, TRUE, 0);
    }
  }

  if (msg == WM_APPCOMMAND && on_app_command_) {
    if (auto handled = on_app_command_(msg, wp, lp)) {
      return *handled;
    }
  }

  if (overlay_controller_) {
    auto res = overlay_controller_->HandleTopLevelWindowProc(hwnd, msg, wp, lp);
    if (res) return *res;
  }

  switch (msg) {
    case WM_CLOSE:
      HideModal(true);
      return 0;
    case WM_ERASEBKGND: {
      HDC hdc = reinterpret_cast<HDC>(wp);
      if (hdc && modal_bg_brush_) {
        RECT rc{};
        ::GetClientRect(hwnd, &rc);
        ::FillRect(hdc, &rc, modal_bg_brush_);
      }
      return 1;
    }
    case WM_SIZE: {
      const int w = LOWORD(lp);
      const int h = HIWORD(lp);
      if (overlay_controller_ && overlay_controller_->view() && w > 0 && h > 0) {
        ::MoveWindow(overlay_controller_->view()->GetNativeWindow(), 0, 0, w, h,
                     TRUE);
        overlay_controller_->ForceRedraw();
      }
      return 0;
    }
    case WM_TIMER: {
      if (wp == kShowFallbackTimerId) {
        ::KillTimer(hwnd, kShowFallbackTimerId);
        if (modal_visible_ && !parent_hidden_ && !disposed_) {
          awaiting_modal_frame_ = false;
          ApplyModalBounds(true);
        }
        return 0;
      }
      break;
    }
    case WM_SETFOCUS: {
      if (modal_visible_ && overlay_controller_ &&
          overlay_controller_->view()) {
        ::SetFocus(overlay_controller_->view()->GetNativeWindow());
      }
      return 0;
    }
    case WM_ACTIVATE: {
      if (modal_visible_ && LOWORD(wp) != WA_INACTIVE &&
          overlay_controller_ && overlay_controller_->view()) {
        ::SetFocus(overlay_controller_->view()->GetNativeWindow());
      }
      return 0;
    }
  }
  return ::DefWindowProcW(hwnd, msg, wp, lp);
}
