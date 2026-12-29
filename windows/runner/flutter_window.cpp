#include "flutter_window.h"

#include <algorithm>
#include <optional>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {
  flutter_controller_.reset();
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  auto* messenger = flutter_controller_->engine()->messenger();
  process_job_channel_ = RegisterProcessJobChannel(messenger);
  fullscreen_ = std::make_unique<WindowFullscreen>(GetHandle());
  fullscreen_channel_ =
      RegisterWindowFullscreenChannel(messenger, fullscreen_.get());
  boss_key_ = std::make_unique<BossKeyHandler>(GetHandle());
  boss_key_channel_ = RegisterBossKeyChannel(messenger, boss_key_.get());
  windows_tls_handler_ = RegisterWindowsTlsChannel(messenger, GetHandle());

  HWND flutter_hwnd = flutter_controller_->view()->GetNativeWindow();
  SetChildContent(flutter_hwnd);
  native_mpv_host_ = RegisterNativeMpvHost(messenger, GetHandle(), flutter_hwnd);
  native_modal_host_ = std::make_unique<NativeModalHost>(
      GetHandle(), flutter_hwnd, project_, [this]() {
        if (native_mpv_host_ && native_modal_host_) {
          native_mpv_host_->SyncZOrder(native_modal_host_->ZOrderAnchorHwnd());
        }
      });
  native_modal_host_->AttachMainMessenger(messenger);
  remote_input_host_ = std::make_unique<RemoteInputHost>(
      GetHandle(), messenger, [this]() {
        return native_modal_host_ && native_modal_host_->IsBlockingModal();
      });
  native_modal_host_->SetOnOverlayMessengerReady(
      [this](flutter::BinaryMessenger* overlay_messenger) {
        if (remote_input_host_) {
          remote_input_host_->AttachOverlayMessenger(overlay_messenger);
        }
      });
  native_modal_host_->SetOnAppCommand(
      [this](UINT msg, WPARAM wp, LPARAM lp) -> std::optional<LRESULT> {
        if (remote_input_host_) {
          return remote_input_host_->HandleMessage(msg, wp, lp);
        }
        return std::nullopt;
      });
  native_modal_host_->SetOnModalHidden([this]() {
    if (remote_input_host_) {
      remote_input_host_->SuppressBackForMs(260);
    }
  });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (remote_input_host_) {
    remote_input_host_->Dispose();
    remote_input_host_.reset();
  }
  if (windows_tls_handler_) {
    windows_tls_handler_->Detach();
    windows_tls_handler_.reset();
  }
  if (native_modal_host_) {
    native_modal_host_->DetachAndDispose();
    native_modal_host_.reset();
  }
  if (native_mpv_host_) {
    native_mpv_host_->DetachAndDispose();
    native_mpv_host_.reset();
  }
  process_job_channel_ = nullptr;
  fullscreen_channel_ = nullptr;
  if (boss_key_) {
    boss_key_->SetChannel(nullptr);
  }
  boss_key_channel_ = nullptr;
  boss_key_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (windows_tls_handler_) {
    if (auto handled =
            windows_tls_handler_->HandleMessage(message, wparam, lparam)) {
      return *handled;
    }
  }

  if (fullscreen_) {
    if (auto handled = fullscreen_->HandleMessage(message, wparam, lparam)) {
      return *handled;
    }
  }

  if (boss_key_) {
    if (auto handled = boss_key_->HandleMessage(message, wparam, lparam)) {
      return *handled;
    }
  }

  if (remote_input_host_) {
    if (auto handled =
            remote_input_host_->HandleMessage(message, wparam, lparam)) {
      return *handled;
    }
  }

  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_ACTIVATE:
      if (LOWORD(wparam) != WA_INACTIVE && native_modal_host_ &&
          native_modal_host_->IsBlockingModal()) {
        HWND modal = native_modal_host_->ModalHwnd();
        if (modal && ::IsWindowVisible(modal)) {
          ::SetForegroundWindow(modal);
          return 0;
        }
      }
      break;
    case WM_NCACTIVATE:
      if (!wparam && native_modal_host_ && native_modal_host_->IsVisible()) {
        HWND other = reinterpret_cast<HWND>(lparam);
        HWND modal = native_modal_host_->ModalHwnd();
        HWND fg = ::GetForegroundWindow();
        if (modal && (other == modal || fg == modal ||
                      (other && ::IsChild(modal, other)))) {
          return Win32Window::MessageHandler(hwnd, message, TRUE, lparam);
        }
      }
      break;
    case WM_ACTIVATEAPP:
      if (!wparam && native_mpv_host_) {
        native_mpv_host_->HideTooltip();
        native_mpv_host_->HideMenu(true);
      }
      if (native_modal_host_ && native_modal_host_->IsVisible()) {
        ::PostMessageW(hwnd, WM_NCACTIVATE, wparam ? TRUE : FALSE, 0);
      }
      break;
    case WM_SHOWWINDOW:
      if (!wparam) {
        if (native_mpv_host_) {
          native_mpv_host_->HideTooltip();
          native_mpv_host_->HideMenu(true);
          native_mpv_host_->HideControls(/*clear_layout=*/false);
        }
        if (native_modal_host_) {
          native_modal_host_->SetParentHidden(true);
        }
      } else {
        if (native_modal_host_) {
          native_modal_host_->SetParentHidden(false);
        }
        if (native_mpv_host_) {
          native_mpv_host_->RestoreControlsIfVisible();
        }
      }
      break;
    case WM_SIZE:
      if (wparam == SIZE_MINIMIZED) {
        if (native_mpv_host_) {
          native_mpv_host_->HideTooltip();
          native_mpv_host_->HideMenu(true);
          native_mpv_host_->HideControls(/*clear_layout=*/false);
        }
        if (native_modal_host_) {
          native_modal_host_->SetParentHidden(true);
        }
      } else if (!::IsIconic(hwnd) && ::IsWindowVisible(hwnd)) {
        if (native_modal_host_) {
          native_modal_host_->SetParentHidden(false);
          native_modal_host_->UpdateBounds(false);
        }
        if (native_mpv_host_) {
          native_mpv_host_->RestoreControlsIfVisible();
        }
      }
      break;
    case WM_ENTERSIZEMOVE:
      if (native_mpv_host_) {
        native_mpv_host_->HideTooltip();
        native_mpv_host_->HideMenu(true);
      }
      break;
    case WM_MOVE:
      if (native_mpv_host_) {
        native_mpv_host_->HideTooltip();
        native_mpv_host_->HideMenu(true);
        native_mpv_host_->UpdateControlsPosition();
      }
      if (native_modal_host_ && !::IsIconic(hwnd) && ::IsWindowVisible(hwnd)) {
        native_modal_host_->UpdateBounds(false);
      }
      break;
    case WM_NCHITTEST: {
      LRESULT hit = Win32Window::MessageHandler(hwnd, message, wparam, lparam);
      if (hit == HTCLIENT && !(fullscreen_ && fullscreen_->IsFullScreen()) &&
          !::IsZoomed(hwnd)) {
        RECT crc{};
        if (::GetClientRect(hwnd, &crc)) {
          POINT tl{crc.left, crc.top};
          POINT br{crc.right, crc.bottom};
          ::ClientToScreen(hwnd, &tl);
          ::ClientToScreen(hwnd, &br);
          const int x = static_cast<int>(static_cast<short>(LOWORD(lparam)));
          const int y = static_cast<int>(static_cast<short>(HIWORD(lparam)));
          HMONITOR mon =
              ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
          const UINT dpi = mon ? FlutterDesktopGetDpiForMonitor(mon) : 96;
          const int border =
              (std::max)(4, static_cast<int>(5.0 * dpi / 96.0));
          const int corner =
              (std::max)(8, static_cast<int>(10.0 * dpi / 96.0));
          if (y >= tl.y && y < tl.y + border) {
            if (x < tl.x + corner) return HTTOPLEFT;
            if (x >= br.x - corner) return HTTOPRIGHT;
            return HTTOP;
          }
        }
      }
      return hit;
    }
    case WM_FONTCHANGE:
      if (flutter_controller_) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
