#ifndef RUNNER_NATIVE_MPV_HOST_H_
#define RUNNER_NATIVE_MPV_HOST_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "native_controls_overlay.h"

struct mpv_handle;

class NativeMpvHost {
 public:
  NativeMpvHost(HWND parent_hwnd, HWND flutter_hwnd);
  ~NativeMpvHost();

  void AttachChannel(
      std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel);
  void DetachAndDispose();
  void HideTooltip();
  void HideMenu(bool notify_dismiss = true);
  void HideControls(bool clear_layout = true);
  void RestoreControlsIfVisible();
  void UpdateControlsPosition();
  void SetModalScrimHwnd(HWND scrim_hwnd);
  void SyncZOrder(HWND modal_scrim_hwnd);
  bool IsMenuVisible() const { return menu_visible_; }

  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

 private:
  static constexpr UINT kWmMpvBackend = WM_APP + 0x41;
  static constexpr UINT kWmMpvEnded = WM_APP + 0x42;
  static constexpr UINT kWmVideoReady = WM_APP + 0x43;
  static constexpr UINT kWmPlaybackRestart = WM_APP + 0x44;
  static constexpr UINT_PTR kTapTimerId = 0x5101;
  static constexpr UINT_PTR kVideoReadyFallbackTimerId = 0x5102;

  bool EnsureWindowCreated();
  bool EnsureMpvLoaded();
  bool EnsureMpvCreated();
  void DestroyMpvInstance();
  bool HasVideoOutput();
  void RevealHostViewportIfReady();

  void SetViewport(int x, int y, int w, int h, bool visible, bool hide_cursor);
  bool OpenMedia(const std::string& url,
                 const std::string& title,
                 double start_sec,
                 int cache_secs,
                 const std::vector<std::string>& headers,
                 const std::string& hwdec_mode,
                 bool has_http_proxy,
                 const std::string& http_proxy);
  void ApplyHwdec(const std::string& mode);
  void StopPlayback();
  void SetPaused(bool paused);
  void TogglePause();
  void SeekAbsolute(double seconds);
  void SetVolume(double volume);
  void SetMute(bool muted);
  void SetRate(double rate);
  void SetAspectMode(const std::string& mode);
  void ApplyAspectLocked();
  void SetSubTrack(const std::string& id);
  void SetAudioTrack(const std::string& id);
  void AddExternalSubtitle(const std::string& path);
  void SetOsdOverlay(int id, const std::string& ass_data, int res_x, int res_y);
  void ShowTooltip(const std::string& text,
                   int anchor_x,
                   int anchor_y,
                   int anchor_w,
                   int anchor_h,
                   double dpr);
  bool EnsureTooltipWindow();

  struct NativeMenuItem {
    std::string label;
    bool enabled = true;
    bool selected = false;
  };
  bool ShowMenu(std::vector<NativeMenuItem> items,
                int anchor_x,
                int anchor_y,
                int anchor_w,
                int anchor_h,
                double dpr,
                double min_width);
  bool EnsureMenuWindow();
  void RenderMenu();
  int HitTestMenu(int x, int y) const;
  LRESULT HandleMenuMessage(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
  bool EnsureControlsOverlay();
  void NotifyControlAction(const std::string& action, double value = 0.0);

  flutter::EncodableMap PollState();
  flutter::EncodableMap ReadProps();
  flutter::EncodableMap GetTracks();

  void EventLoop();
  std::string GetPropString(const char* name);
  bool GetPropDouble(const char* name, double* out);
  bool GetPropInt64(const char* name, int64_t* out);
  bool GetPropFlag(const char* name, bool* out);

  static LRESULT CALLBACK HostWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
  static LRESULT CALLBACK SurfaceWndProc(HWND hwnd,
                                         UINT msg,
                                         WPARAM wp,
                                         LPARAM lp);
  static LRESULT CALLBACK TooltipWndProc(HWND hwnd,
                                         UINT msg,
                                         WPARAM wp,
                                         LPARAM lp);
  static LRESULT CALLBACK MenuWndProc(HWND hwnd,
                                      UINT msg,
                                      WPARAM wp,
                                      LPARAM lp);
  LRESULT HandleHostMessage(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);

  HWND parent_hwnd_ = nullptr;
  HWND flutter_hwnd_ = nullptr;
  HWND host_hwnd_ = nullptr;
  HWND mpv_hwnd_ = nullptr;
  HWND tooltip_hwnd_ = nullptr;
  HWND menu_hwnd_ = nullptr;
  HBRUSH black_brush_ = nullptr;

  std::vector<NativeMenuItem> menu_items_;
  std::vector<RECT> menu_item_rects_;
  int menu_hovered_idx_ = -1;
  int menu_pressed_idx_ = -1;
  int menu_width_ = 0;
  int menu_height_ = 0;
  double menu_dpr_ = 1.0;
  bool menu_visible_ = false;
  bool menu_tracking_leave_ = false;
  enum class ControlsMenuKind { kNone, kSpeed, kAspect };
  ControlsMenuKind controls_menu_kind_ = ControlsMenuKind::kNone;
  HWND modal_scrim_hwnd_ = nullptr;
  std::unique_ptr<NativeControlsOverlay> controls_overlay_;
  NativeControlsState controls_state_{};
  NativeControlsLayout controls_layout_{};

  HMODULE libmpv_ = nullptr;
  mpv_handle* ctx_ = nullptr;
  std::mutex mpv_mu_;

  std::thread event_thread_;
  std::atomic<bool> stop_events_{false};
  std::atomic<bool> playback_started_{false};
  std::atomic<bool> video_ready_{false};
  std::atomic<bool> eof_reached_{false};
  std::atomic<bool> expecting_start_file_{false};
  std::atomic<uint64_t> media_gen_{0};

  std::mutex meta_mu_;
  std::string render_backend_ = "native_gpu";
  std::string hwdec_mode_ = "auto";
  std::string aspect_mode_ = "fit";
  int viewport_x_ = 0;
  int viewport_y_ = 0;
  int viewport_w_ = 0;
  int viewport_h_ = 0;
  bool visible_ = false;
  bool hide_cursor_ = false;
  bool suppress_next_lbutton_up_ = false;
  POINT last_mouse_pt_{-1, -1};
  ULONGLONG last_move_tick_ = 0;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

std::unique_ptr<NativeMpvHost> RegisterNativeMpvHost(
    flutter::BinaryMessenger* messenger,
    HWND parent_hwnd,
    HWND flutter_hwnd);

#endif  // RUNNER_NATIVE_MPV_HOST_H_
