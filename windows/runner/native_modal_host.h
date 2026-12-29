#ifndef RUNNER_NATIVE_MODAL_HOST_H_
#define RUNNER_NATIVE_MODAL_HOST_H_

#include <flutter/binary_messenger.h>
#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <functional>
#include <memory>
#include <optional>
#include <string>

class NativeModalHost {
 public:
  NativeModalHost(HWND parent_hwnd,
                  HWND coord_hwnd,
                  const flutter::DartProject& base_project,
                  std::function<void()> on_zorder_changed);
  ~NativeModalHost();

  void AttachMainMessenger(flutter::BinaryMessenger* messenger);
  void SetOnOverlayMessengerReady(
      std::function<void(flutter::BinaryMessenger*)> cb) {
    on_overlay_messenger_ready_ = std::move(cb);
  }
  void SetOnAppCommand(
      std::function<std::optional<LRESULT>(UINT, WPARAM, LPARAM)> cb) {
    on_app_command_ = std::move(cb);
  }
  void SetOnModalHidden(std::function<void()> cb) {
    on_modal_hidden_ = std::move(cb);
  }
  void DetachAndDispose();

  bool IsVisible() const { return modal_visible_; }
  bool IsBlockingModal() const { return modal_visible_ && use_scrim_; }
  HWND ScrimHwnd() const { return scrim_hwnd_; }
  HWND ModalHwnd() const { return modal_hwnd_; }
  HWND ZOrderAnchorHwnd() const { return use_scrim_ ? scrim_hwnd_ : modal_hwnd_; }

  void UpdateBounds(bool parent_hidden);
  void SetParentHidden(bool hidden);
  void HideModal(bool notify_main);

 private:
  static constexpr UINT_PTR kShowFallbackTimerId = 0x7101;
  bool EnsureScrimWindow();
  bool EnsureOverlayCreated(int init_w, int init_h);
  void ApplyModalBounds(bool show_now = true);
  void ApplyRoundedCorners(int w, int h);

  void HandleMainCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleOverlayCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  static LRESULT CALLBACK ScrimWndProc(HWND hwnd,
                                       UINT msg,
                                       WPARAM wp,
                                       LPARAM lp);
  static LRESULT CALLBACK ModalWndProc(HWND hwnd,
                                       UINT msg,
                                       WPARAM wp,
                                       LPARAM lp);
  LRESULT HandleScrimMessage(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
  LRESULT HandleModalMessage(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);

  HWND parent_hwnd_ = nullptr;
  HWND coord_hwnd_ = nullptr;
  flutter::DartProject base_project_;
  std::function<void()> on_zorder_changed_;
  std::function<void(flutter::BinaryMessenger*)> on_overlay_messenger_ready_;
  std::function<std::optional<LRESULT>(UINT, WPARAM, LPARAM)> on_app_command_;
  std::function<void()> on_modal_hidden_;

  HWND scrim_hwnd_ = nullptr;
  HWND modal_hwnd_ = nullptr;
  HBRUSH scrim_brush_ = nullptr;
  HBRUSH modal_bg_brush_ = nullptr;

  std::unique_ptr<flutter::FlutterViewController> overlay_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      main_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      overlay_channel_;

  bool disposed_ = false;
  bool parent_hidden_ = false;
  bool overlay_ready_ = false;
  bool modal_visible_ = false;
  bool awaiting_modal_frame_ = false;
  bool has_applied_bounds_ = false;
  bool applied_shown_ = false;
  RECT last_scrim_rect_{};
  RECT last_modal_rect_{};
  int last_corner_w_ = 0;
  int last_corner_h_ = 0;
  double modal_logical_w_ = 700.0;
  double modal_logical_h_ = 460.0;
  double dpr_ = 1.0;
  bool use_scrim_ = true;
  std::string anchor_ = "center";

  std::string last_state_json_;
  bool has_pending_open_ = false;
  std::string pending_kind_;
  std::string pending_payload_json_;
};

#endif  // RUNNER_NATIVE_MODAL_HOST_H_
