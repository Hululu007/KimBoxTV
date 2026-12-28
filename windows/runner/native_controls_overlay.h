#ifndef RUNNER_NATIVE_CONTROLS_OVERLAY_H_
#define RUNNER_NATIVE_CONTROLS_OVERLAY_H_

#include <windows.h>

#include <functional>
#include <string>
#include <vector>

struct NativeControlsState {
  double position = 0.0;
  double duration = 0.0;
  double cache_duration = 0.0;
  bool paused = false;
  double volume = 100.0;
  bool muted = false;
  double speed = 1.0;
  std::string aspect_mode = "fit";
  bool can_prev = false;
  bool can_next = false;
  double intro_sec = -1.0;
  double outro_sec = -1.0;
  bool favorited = false;
  bool osd_visible = false;
  bool ad_debug_visible = false;
  bool is_fullscreen = false;
  bool playback_started = false;
};

struct NativeControlsLayout {
  int x = 0;       // client physical X relative to coord_hwnd
  int y = 0;       // client physical Y relative to coord_hwnd (top edge of bar)
  int width = 0;   // physical width
  int height = 0;  // physical height (typically 54 * dpr)
  double dpr = 1.0;
  bool visible = false;
  bool fullscreen_floating = false;
};

class NativeControlsOverlay {
 public:
  enum class ControlId {
    kNone = -1,
    kHome = 0,
    kEpisodes,
    kPrev,
    kBack30,
    kPlayPause,
    kFwd30,
    kNext,
    kSeekSlider,
    kMute,
    kVolumeSlider,
    kIntro,
    kOutro,
    kAspect,
    kSpeed,
    kReload,
    kAdDebug,
    kFavorite,
    kOsd,
    kSettings,
    kFullscreen,
  };

  struct Callbacks {
    std::function<void(const std::string& action, double value)> on_action;
    std::function<void(double seconds)> on_seek;
    std::function<void(double volume)> on_volume;
    std::function<void()> on_toggle_pause;
    std::function<void(const RECT& client_anchor_rect, double dpr)> on_open_speed_menu;
    std::function<void(const RECT& client_anchor_rect, double dpr)> on_open_aspect_menu;
    std::function<void(const std::string& text, const RECT& client_anchor_rect, double dpr)> on_show_tooltip;
    std::function<void()> on_hide_tooltip;
    std::function<void()> on_hide_menu;
    std::function<bool()> is_menu_visible;
    std::function<void()> on_mouse_activity;
  };

  NativeControlsOverlay(HWND parent_hwnd, HWND coord_hwnd, Callbacks callbacks);
  ~NativeControlsOverlay();

  void Dispose();
  void SetLayout(const NativeControlsLayout& layout);
  void SetState(const NativeControlsState& state);
  void Hide();
  void UpdatePosition();
  void SyncZOrder(HWND modal_scrim_hwnd);
  bool FocusEnter(ControlId preferred = ControlId::kPlayPause);
  bool FocusMove(int delta);
  bool FocusActivate();
  void FocusClear();
  bool HasFocus() const { return focused_id_ != ControlId::kNone; }
  bool IsVisible() const { return visible_ && hwnd_ != nullptr && ::IsWindowVisible(hwnd_); }
  bool IsDragging() const { return dragging_id_ != ControlId::kNone; }
  HWND hwnd() const { return hwnd_; }

  static std::string FormatTime(double seconds);

 private:
  static constexpr UINT_PTR kTooltipTimerId = 0x6201;
  static constexpr UINT_PTR kLongPressTimerId = 0x6202;

  struct HitItem {
    ControlId id = ControlId::kNone;
    RECT rc{};
    bool enabled = true;
    std::string tooltip;
  };

  bool EnsureWindow();
  void Render();
  void RecomputeLayout();
  int HitTest(int x, int y) const;
  const HitItem* FindItem(ControlId id) const;
  RECT ToCoordClientRect(const RECT& bar_rc) const;
  double SliderPctFromX(ControlId id, int x) const;
  void UpdateHover(int x, int y);
  void ScheduleTooltip(ControlId id);
  void CancelTooltipTimer();
  void ShowTooltipNow(ControlId id, int mouse_x);
  void ExecuteControlClick(ControlId id);
  LRESULT HandleMessage(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);

  static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);

  HWND parent_hwnd_ = nullptr;
  HWND coord_hwnd_ = nullptr;
  HWND hwnd_ = nullptr;
  Callbacks callbacks_;

  NativeControlsLayout layout_{};
  NativeControlsState state_{};
  bool visible_ = false;
  bool disposed_ = false;
  bool tracking_leave_ = false;
  bool tooltip_shown_ = false;
  int win_w_ = 0;
  int win_h_ = 0;
  int top_pad_px_ = 0;

  std::vector<HitItem> items_;
  ControlId hovered_id_ = ControlId::kNone;
  ControlId focused_id_ = ControlId::kNone;
  ControlId pressed_id_ = ControlId::kNone;
  ControlId dragging_id_ = ControlId::kNone;
  ControlId pending_tooltip_id_ = ControlId::kNone;
  ControlId menu_suppress_guard_ = ControlId::kNone;
  ControlId active_menu_id_ = ControlId::kNone;
  int last_mouse_x_ = 0;
  int last_mouse_y_ = 0;
  double drag_pct_ = 0.0;
  bool long_press_fired_ = false;
  bool releasing_capture_ = false;
  bool dirty_ = false;
};

#endif  // RUNNER_NATIVE_CONTROLS_OVERLAY_H_
