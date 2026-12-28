#include "native_controls_overlay.h"

#include <gdiplus.h>
#include <windowsx.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <mutex>

namespace {

constexpr wchar_t kControlsClassName[] = L"KIMBOX_NATIVE_CONTROLS_BAR";

void EnsureControlsGdiplusInitialized() {
  static std::once_flag once;
  std::call_once(once, []() {
    Gdiplus::GdiplusStartupInput input;
    ULONG_PTR token = 0;
    Gdiplus::GdiplusStartup(&token, &input, nullptr);
  });
}

std::wstring Utf8ToWideLocal(const std::string& utf8) {
  if (utf8.empty()) return L"";
  const int needed = ::MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
  if (needed <= 0) return L"";
  std::wstring out(static_cast<size_t>(needed), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                        out.data(), needed);
  return out;
}

void AddRoundedRectPath(Gdiplus::GraphicsPath* path,
                        float x,
                        float y,
                        float w,
                        float h,
                        float radius) {
  const float d = std::min(radius * 2.0f, std::min(w, h));
  if (d <= 0.5f) {
    path->AddRectangle(Gdiplus::RectF(x, y, w, h));
    return;
  }
  path->AddArc(x, y, d, d, 180.0f, 90.0f);
  path->AddArc(x + w - d, y, d, d, 270.0f, 90.0f);
  path->AddArc(x + w - d, y + h - d, d, d, 0.0f, 90.0f);
  path->AddArc(x, y + h - d, d, d, 90.0f, 90.0f);
  path->CloseFigure();
}

int Px(double logical, double dpr) {
  return static_cast<int>(std::lround(logical * std::max(1.0, dpr)));
}

void DrawPlayIcon(Gdiplus::Graphics& g, float cx, float cy, float s, const Gdiplus::Color& c) {
  Gdiplus::SolidBrush br(c);
  Gdiplus::PointF pts[3] = {
      {cx - s * 0.35f, cy - s * 0.48f},
      {cx + s * 0.50f, cy},
      {cx - s * 0.35f, cy + s * 0.48f},
  };
  g.FillPolygon(&br, pts, 3);
}

void DrawPauseIcon(Gdiplus::Graphics& g, float cx, float cy, float s, const Gdiplus::Color& c) {
  Gdiplus::SolidBrush br(c);
  const float bw = std::max(2.0f, s * 0.24f);
  const float bh = s * 0.88f;
  const float gap = std::max(2.0f, s * 0.20f);
  g.FillRectangle(&br, cx - gap * 0.5f - bw, cy - bh * 0.5f, bw, bh);
  g.FillRectangle(&br, cx + gap * 0.5f, cy - bh * 0.5f, bw, bh);
}

void DrawPrevNextIcon(Gdiplus::Graphics& g,
                      float cx,
                      float cy,
                      float s,
                      bool is_next,
                      const Gdiplus::Color& c) {
  Gdiplus::SolidBrush br(c);
  const float bw = std::max(1.8f, s * 0.18f);
  const float bh = s * 0.84f;
  if (is_next) {
    Gdiplus::PointF pts[3] = {
        {cx - s * 0.42f, cy - s * 0.42f},
        {cx + s * 0.20f, cy},
        {cx - s * 0.42f, cy + s * 0.42f},
    };
    g.FillPolygon(&br, pts, 3);
    g.FillRectangle(&br, cx + s * 0.24f, cy - bh * 0.5f, bw, bh);
  } else {
    g.FillRectangle(&br, cx - s * 0.42f, cy - bh * 0.5f, bw, bh);
    Gdiplus::PointF pts[3] = {
        {cx + s * 0.42f, cy - s * 0.42f},
        {cx - s * 0.20f, cy},
        {cx + s * 0.42f, cy + s * 0.42f},
    };
    g.FillPolygon(&br, pts, 3);
  }
}

void DrawSeek30Icon(Gdiplus::Graphics& g,
                    float cx,
                    float cy,
                    float s,
                    bool forward,
                    const Gdiplus::FontFamily* ff,
                    const Gdiplus::Color& c) {
  const float r = s * 0.48f;
  const float pw = std::max(1.4f, s * 0.11f);
  Gdiplus::Pen pen(c, pw);
  pen.SetStartCap(Gdiplus::LineCapRound);
  pen.SetEndCap(Gdiplus::LineCapRound);
  if (forward) {
    g.DrawArc(&pen, cx - r, cy - r, r * 2.0f, r * 2.0f, -60.0f, 290.0f);
    Gdiplus::SolidBrush br(c);
    Gdiplus::PointF tri[3] = {
        {cx + r * 0.28f, cy - r * 1.18f},
        {cx + r * 0.72f, cy - r * 0.76f},
        {cx + r * 0.14f, cy - r * 0.54f},
    };
    g.FillPolygon(&br, tri, 3);
  } else {
    g.DrawArc(&pen, cx - r, cy - r, r * 2.0f, r * 2.0f, -120.0f, -290.0f);
    Gdiplus::SolidBrush br(c);
    Gdiplus::PointF tri[3] = {
        {cx - r * 0.28f, cy - r * 1.18f},
        {cx - r * 0.72f, cy - r * 0.76f},
        {cx - r * 0.14f, cy - r * 0.54f},
    };
    g.FillPolygon(&br, tri, 3);
  }
  Gdiplus::Font f(ff, s * 0.46f, Gdiplus::FontStyleBold, Gdiplus::UnitPixel);
  Gdiplus::StringFormat sf;
  sf.SetAlignment(Gdiplus::StringAlignmentCenter);
  sf.SetLineAlignment(Gdiplus::StringAlignmentCenter);
  Gdiplus::SolidBrush br(c);
  g.DrawString(L"30", 2, &f, Gdiplus::RectF(cx - r, cy - r * 0.55f, r * 2.0f, r * 1.45f), &sf, &br);
}

void DrawVolumeIcon(Gdiplus::Graphics& g,
                    float cx,
                    float cy,
                    float s,
                    bool muted,
                    const Gdiplus::Color& c) {
  Gdiplus::SolidBrush br(c);
  Gdiplus::PointF spk[6] = {
      {cx - s * 0.46f, cy - s * 0.20f},
      {cx - s * 0.18f, cy - s * 0.20f},
      {cx + s * 0.10f, cy - s * 0.46f},
      {cx + s * 0.10f, cy + s * 0.46f},
      {cx - s * 0.18f, cy + s * 0.20f},
      {cx - s * 0.46f, cy + s * 0.20f},
  };
  g.FillPolygon(&br, spk, 6);
  const float pw = std::max(1.4f, s * 0.11f);
  Gdiplus::Pen pen(c, pw);
  pen.SetStartCap(Gdiplus::LineCapRound);
  pen.SetEndCap(Gdiplus::LineCapRound);
  if (muted) {
    g.DrawLine(&pen, cx + s * 0.20f, cy - s * 0.22f, cx + s * 0.52f, cy + s * 0.22f);
    g.DrawLine(&pen, cx + s * 0.52f, cy - s * 0.22f, cx + s * 0.20f, cy + s * 0.22f);
  } else {
    g.DrawArc(&pen, cx - s * 0.04f, cy - s * 0.28f, s * 0.36f, s * 0.56f, -55.0f, 110.0f);
    g.DrawArc(&pen, cx - s * 0.04f, cy - s * 0.44f, s * 0.54f, s * 0.88f, -55.0f, 110.0f);
  }
}

void DrawRefreshIcon(Gdiplus::Graphics& g, float cx, float cy, float s, const Gdiplus::Color& c) {
  const float r = s * 0.42f;
  const float pw = std::max(1.5f, s * 0.12f);
  Gdiplus::Pen pen(c, pw);
  pen.SetStartCap(Gdiplus::LineCapRound);
  pen.SetEndCap(Gdiplus::LineCapRound);
  g.DrawArc(&pen, cx - r, cy - r, r * 2.0f, r * 2.0f, -40.0f, 290.0f);
  Gdiplus::SolidBrush br(c);
  Gdiplus::PointF tri[3] = {
      {cx + r * 0.35f, cy - r * 1.05f},
      {cx + r * 1.05f, cy - r * 0.25f},
      {cx + r * 0.20f, cy - r * 0.22f},
  };
  g.FillPolygon(&br, tri, 3);
}

void DrawBugIcon(Gdiplus::Graphics& g,
                 float cx,
                 float cy,
                 float s,
                 bool filled,
                 const Gdiplus::Color& c) {
  const float pw = std::max(1.3f, s * 0.10f);
  Gdiplus::Pen pen(c, pw);
  pen.SetStartCap(Gdiplus::LineCapRound);
  pen.SetEndCap(Gdiplus::LineCapRound);
  const float bw = s * 0.50f;
  const float bh = s * 0.62f;
  Gdiplus::GraphicsPath body;
  AddRoundedRectPath(&body, cx - bw * 0.5f, cy - bh * 0.38f, bw, bh, bw * 0.45f);
  if (filled) {
    Gdiplus::SolidBrush br(c);
    g.FillPath(&br, &body);
  } else {
    g.DrawPath(&pen, &body);
  }
  // Head & antennae
  g.DrawArc(&pen, cx - bw * 0.32f, cy - bh * 0.56f, bw * 0.64f, bh * 0.36f, 180.0f, 180.0f);
  g.DrawLine(&pen, cx - bw * 0.24f, cy - bh * 0.54f, cx - bw * 0.48f, cy - bh * 0.72f);
  g.DrawLine(&pen, cx + bw * 0.24f, cy - bh * 0.54f, cx + bw * 0.48f, cy - bh * 0.72f);
  // Legs
  for (int row = -1; row <= 1; ++row) {
    const float ly = cy + row * s * 0.18f;
    g.DrawLine(&pen, cx - bw * 0.52f, ly, cx - bw * 0.85f, ly + row * s * 0.08f);
    g.DrawLine(&pen, cx + bw * 0.52f, ly, cx + bw * 0.85f, ly + row * s * 0.08f);
  }
}

void DrawStarIcon(Gdiplus::Graphics& g,
                  float cx,
                  float cy,
                  float s,
                  bool filled,
                  const Gdiplus::Color& c) {
  Gdiplus::PointF pts[10];
  const float r_out = s * 0.48f;
  const float r_in = s * 0.21f;
  constexpr double kPi = 3.14159265358979323846;
  for (int i = 0; i < 10; ++i) {
    const double ang = -kPi / 2.0 + i * (kPi / 5.0);
    const float r = (i % 2 == 0) ? r_out : r_in;
    pts[i].X = cx + static_cast<float>(std::cos(ang)) * r;
    pts[i].Y = cy + static_cast<float>(std::sin(ang)) * r;
  }
  if (filled) {
    Gdiplus::SolidBrush br(c);
    g.FillPolygon(&br, pts, 10);
  } else {
    Gdiplus::Pen pen(c, std::max(1.3f, s * 0.10f));
    pen.SetLineJoin(Gdiplus::LineJoinRound);
    g.DrawPolygon(&pen, pts, 10);
  }
}

void DrawInfoIcon(Gdiplus::Graphics& g,
                  float cx,
                  float cy,
                  float s,
                  const Gdiplus::Color& c) {
  const float r = s * 0.44f;
  const float pw = std::max(1.3f, s * 0.10f);
  Gdiplus::Pen pen(c, pw);
  g.DrawEllipse(&pen, cx - r, cy - r, r * 2.0f, r * 2.0f);
  Gdiplus::SolidBrush br(c);
  const float dot_r = std::max(1.1f, s * 0.075f);
  g.FillEllipse(&br, cx - dot_r, cy - r * 0.55f, dot_r * 2.0f, dot_r * 2.0f);
  g.FillRectangle(&br, cx - dot_r, cy - r * 0.14f, dot_r * 2.0f, r * 0.68f);
}

void DrawTuneIcon(Gdiplus::Graphics& g,
                  float cx,
                  float cy,
                  float s,
                  const Gdiplus::Color& c) {
  const float pw = std::max(1.4f, s * 0.10f);
  Gdiplus::Pen pen(c, pw);
  pen.SetStartCap(Gdiplus::LineCapRound);
  pen.SetEndCap(Gdiplus::LineCapRound);
  const float half = s * 0.44f;
  const float dy = s * 0.28f;
  const float knob_x[3] = {cx + s * 0.14f, cx - s * 0.18f, cx + s * 0.10f};
  const float ys[3] = {cy - dy, cy, cy + dy};
  const float tick = s * 0.14f;
  for (int i = 0; i < 3; ++i) {
    g.DrawLine(&pen, cx - half, ys[i], cx + half, ys[i]);
    g.DrawLine(&pen, knob_x[i], ys[i] - tick, knob_x[i], ys[i] + tick);
  }
}

void DrawFullscreenIcon(Gdiplus::Graphics& g,
                        float cx,
                        float cy,
                        float s,
                        bool exit_fs,
                        const Gdiplus::Color& c) {
  const float pw = std::max(1.5f, s * 0.11f);
  Gdiplus::Pen pen(c, pw);
  pen.SetStartCap(Gdiplus::LineCapRound);
  pen.SetEndCap(Gdiplus::LineCapRound);
  const float half = s * 0.42f;
  const float arm = s * 0.26f;
  if (!exit_fs) {
    // 4 outward corners
    g.DrawLine(&pen, cx - half, cy - half + arm, cx - half, cy - half);
    g.DrawLine(&pen, cx - half, cy - half, cx - half + arm, cy - half);

    g.DrawLine(&pen, cx + half - arm, cy - half, cx + half, cy - half);
    g.DrawLine(&pen, cx + half, cy - half, cx + half, cy - half + arm);

    g.DrawLine(&pen, cx - half, cy + half - arm, cx - half, cy + half);
    g.DrawLine(&pen, cx - half, cy + half, cx - half + arm, cy + half);

    g.DrawLine(&pen, cx + half - arm, cy + half, cx + half, cy + half);
    g.DrawLine(&pen, cx + half, cy + half, cx + half, cy + half - arm);
  } else {
    // 4 inward corners
    const float in = s * 0.14f;
    g.DrawLine(&pen, cx - half, cy - in, cx - in, cy - in);
    g.DrawLine(&pen, cx - in, cy - in, cx - in, cy - half);

    g.DrawLine(&pen, cx + half, cy - in, cx + in, cy - in);
    g.DrawLine(&pen, cx + in, cy - in, cx + in, cy - half);

    g.DrawLine(&pen, cx - half, cy + in, cx - in, cy + in);
    g.DrawLine(&pen, cx - in, cy + in, cx - in, cy + half);

    g.DrawLine(&pen, cx + half, cy + in, cx + in, cy + in);
    g.DrawLine(&pen, cx + in, cy + in, cx + in, cy + half);
  }
}

void DrawChevronDown(Gdiplus::Graphics& g,
                     float cx,
                     float cy,
                     float s,
                     const Gdiplus::Color& c) {
  Gdiplus::Pen pen(c, std::max(1.3f, s * 0.13f));
  pen.SetStartCap(Gdiplus::LineCapRound);
  pen.SetEndCap(Gdiplus::LineCapRound);
  pen.SetLineJoin(Gdiplus::LineJoinRound);
  Gdiplus::PointF pts[3] = {
      {cx - s * 0.34f, cy - s * 0.14f},
      {cx, cy + s * 0.22f},
      {cx + s * 0.34f, cy - s * 0.14f},
  };
  g.DrawLines(&pen, pts, 3);
}

std::string NearestRateLabel(double speed) {
  static constexpr double kRates[] = {0.5, 0.75, 1.0, 1.25, 1.5, 2.0};
  static constexpr const char* kLabels[] = {"0.5x", "0.75x", "1.0x", "1.25x", "1.5x", "2.0x"};
  int best = 2;
  double best_diff = 999.0;
  for (int i = 0; i < 6; ++i) {
    const double d = std::abs(kRates[i] - speed);
    if (d < best_diff) {
      best_diff = d;
      best = i;
    }
  }
  return kLabels[best];
}

std::string AspectButtonLabel(const std::string& mode) {
  if (mode == "fill") return "填充";
  if (mode == "crop") return "裁剪";
  if (mode == "16:9") return "16:9";
  if (mode == "4:3") return "4:3";
  return "适应";
}

std::string AspectMenuLabel(const std::string& mode) {
  if (mode == "fill") return "填充";
  if (mode == "crop") return "裁剪";
  if (mode == "16:9") return "16:9";
  if (mode == "4:3") return "4:3";
  return "适应窗口";
}

}  // namespace

std::string NativeControlsOverlay::FormatTime(double seconds) {
  if (!std::isfinite(seconds) || seconds < 0) seconds = 0;
  const int total = static_cast<int>(std::floor(seconds));
  const int h = total / 3600;
  const int m = (total % 3600) / 60;
  const int s = total % 60;
  char buf[32];
  if (h > 0) {
    std::snprintf(buf, sizeof(buf), "%d:%02d:%02d", h, m, s);
  } else {
    std::snprintf(buf, sizeof(buf), "%02d:%02d", m, s);
  }
  return std::string(buf);
}

NativeControlsOverlay::NativeControlsOverlay(HWND parent_hwnd,
                                             HWND coord_hwnd,
                                             Callbacks callbacks)
    : parent_hwnd_(parent_hwnd),
      coord_hwnd_(coord_hwnd),
      callbacks_(std::move(callbacks)) {}

NativeControlsOverlay::~NativeControlsOverlay() {
  Dispose();
}

void NativeControlsOverlay::Dispose() {
  disposed_ = true;
  CancelTooltipTimer();
  if (hwnd_) {
    ::KillTimer(hwnd_, kLongPressTimerId);
    ::DestroyWindow(hwnd_);
    hwnd_ = nullptr;
  }
}

bool NativeControlsOverlay::EnsureWindow() {
  if (disposed_) return false;
  if (hwnd_) return true;
  if (!parent_hwnd_) return false;
  EnsureControlsGdiplusInitialized();

  static bool registered = false;
  if (!registered) {
    WNDCLASSW wc{};
    wc.lpfnWndProc = NativeControlsOverlay::WndProc;
    wc.hInstance = ::GetModuleHandleW(nullptr);
    wc.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
    wc.lpszClassName = kControlsClassName;
    ::RegisterClassW(&wc);
    registered = true;
  }

  hwnd_ = ::CreateWindowExW(
      WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
      kControlsClassName, L"", WS_POPUP, 0, 0, 1, 1, parent_hwnd_, nullptr,
      ::GetModuleHandleW(nullptr), this);
  return hwnd_ != nullptr;
}

void NativeControlsOverlay::SetLayout(const NativeControlsLayout& layout) {
  if (disposed_) return;
  const bool geom_changed =
      layout.x != layout_.x || layout.y != layout_.y ||
      layout.width != layout_.width || layout.height != layout_.height ||
      std::abs(layout.dpr - layout_.dpr) > 0.01 ||
      layout.fullscreen_floating != layout_.fullscreen_floating;
  layout_ = layout;

  if (!layout.visible || layout.width <= 2 || layout.height <= 2) {
    Hide();
    return;
  }

  if (!EnsureWindow()) return;

  const int pad_top = layout.fullscreen_floating ? Px(18.0, layout.dpr) : 0;
  top_pad_px_ = pad_top;
  win_w_ = layout.width;
  win_h_ = layout.height + pad_top;

  POINT tl{layout.x, layout.y - pad_top};
  HWND ref = coord_hwnd_ ? coord_hwnd_ : parent_hwnd_;
  ::ClientToScreen(ref, &tl);

  const bool was_visible = visible_;
  visible_ = true;
  if (geom_changed || !was_visible || !::IsWindowVisible(hwnd_)) {
    RecomputeLayout();
    ::SetWindowPos(hwnd_, nullptr, tl.x, tl.y, win_w_, win_h_,
                   SWP_NOZORDER | SWP_NOACTIVATE);
    Render();
    if (!::IsWindowVisible(hwnd_)) {
      ::ShowWindow(hwnd_, SW_SHOWNOACTIVATE);
    }
  }
}

void NativeControlsOverlay::SetState(const NativeControlsState& state) {
  if (disposed_) return;
  const bool label_changed =
      (state.intro_sec > 0) != (state_.intro_sec > 0) ||
      static_cast<int>(std::lround(state.intro_sec)) !=
          static_cast<int>(std::lround(state_.intro_sec)) ||
      (state.outro_sec > 0) != (state_.outro_sec > 0) ||
      static_cast<int>(std::lround(state.outro_sec)) !=
          static_cast<int>(std::lround(state_.outro_sec)) ||
      NearestRateLabel(state.speed) != NearestRateLabel(state_.speed) ||
      AspectButtonLabel(state.aspect_mode) != AspectButtonLabel(state_.aspect_mode) ||
      state.is_fullscreen != state_.is_fullscreen ||
      state.can_prev != state_.can_prev ||
      state.can_next != state_.can_next ||
      state.favorited != state_.favorited ||
      (FormatTime(state.position).size() != FormatTime(state_.position).size()) ||
      (FormatTime(state.duration).size() != FormatTime(state_.duration).size());
  state_ = state;
  if (!visible_ || !hwnd_) return;
  if (label_changed) {
    RecomputeLayout();
  }
  if (focused_id_ != ControlId::kNone) {
    const HitItem* f = FindItem(focused_id_);
    if (!f || !f->enabled) {
      FocusEnter(ControlId::kPlayPause);
      return;
    }
  }
  Render();
}

void NativeControlsOverlay::Hide() {
  visible_ = false;
  tracking_leave_ = false;
  hovered_id_ = ControlId::kNone;
  focused_id_ = ControlId::kNone;
  pressed_id_ = ControlId::kNone;
  dragging_id_ = ControlId::kNone;
  CancelTooltipTimer();
  if (tooltip_shown_ && callbacks_.on_hide_tooltip) {
    callbacks_.on_hide_tooltip();
  }
  tooltip_shown_ = false;
  if (hwnd_) {
    ::KillTimer(hwnd_, kLongPressTimerId);
    if (::IsWindowVisible(hwnd_)) {
      ::ShowWindow(hwnd_, SW_HIDE);
    }
  }
}

void NativeControlsOverlay::UpdatePosition() {
  if (disposed_ || !visible_ || !hwnd_ || !layout_.visible) return;
  POINT tl{layout_.x, layout_.y - top_pad_px_};
  HWND ref = coord_hwnd_ ? coord_hwnd_ : parent_hwnd_;
  ::ClientToScreen(ref, &tl);
  ::SetWindowPos(hwnd_, nullptr, tl.x, tl.y, win_w_, win_h_,
                 SWP_NOZORDER | SWP_NOSIZE | SWP_NOACTIVATE);
}

void NativeControlsOverlay::SyncZOrder(HWND modal_scrim_hwnd) {
  if (!hwnd_ || !visible_) return;
  HWND insert_after =
      (modal_scrim_hwnd && ::IsWindowVisible(modal_scrim_hwnd))
          ? modal_scrim_hwnd
          : HWND_TOP;
  ::SetWindowPos(hwnd_, insert_after, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
}

void NativeControlsOverlay::RecomputeLayout() {
  items_.clear();
  if (win_w_ <= 0 || win_h_ <= 0) return;

  const double dpr = std::max(1.0, layout_.dpr);
  const int bar_top = top_pad_px_;
  const int bar_h = std::max(24, win_h_ - top_pad_px_);
  const int cy = bar_top + bar_h / 2;

  auto measureWidth = [&](const std::string& text, double font_sz, bool bold) -> int {
    std::wstring w = Utf8ToWideLocal(text);
    if (w.empty()) return 0;
    EnsureControlsGdiplusInitialized();
    std::unique_ptr<Gdiplus::FontFamily> ff =
        std::make_unique<Gdiplus::FontFamily>(L"Microsoft YaHei UI");
    if (!ff->IsAvailable()) ff = std::make_unique<Gdiplus::FontFamily>(L"Microsoft YaHei");
    const Gdiplus::FontFamily* use_ff =
        ff->IsAvailable() ? ff.get() : Gdiplus::FontFamily::GenericSansSerif();
    Gdiplus::Font font(use_ff, static_cast<float>(font_sz * dpr),
                       bold ? Gdiplus::FontStyleBold : Gdiplus::FontStyleRegular,
                       Gdiplus::UnitPixel);
    Gdiplus::Bitmap probe(1, 1, PixelFormat32bppPARGB);
    Gdiplus::Graphics g(&probe);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
    Gdiplus::RectF box;
    g.MeasureString(w.c_str(), static_cast<INT>(w.size()), &font,
                    Gdiplus::PointF(0, 0), &box);
    return static_cast<int>(std::ceil(box.Width));
  };

  auto addBox = [&](ControlId id, int x, int w, int h, bool enabled,
                    const std::string& tip) {
    HitItem item;
    item.id = id;
    item.rc = {x, cy - h / 2, x + w, cy - h / 2 + h};
    item.enabled = enabled;
    item.tooltip = tip;
    items_.push_back(std::move(item));
  };

  const int h_pill = Px(28.0, dpr);
  const int s_icon = Px(32.0, dpr);
  const int pad_lr = Px(16.0, dpr);

  // Left block
  int lx = pad_lr;
  const int home_w = std::max(Px(44.0, dpr), measureWidth("主页", 12.0, true) + Px(20.0, dpr));
  addBox(ControlId::kHome, lx, home_w, h_pill, true, "返回列表主页 (Esc)");
  lx += home_w + Px(6.0, dpr);

  const int ep_w = std::max(Px(44.0, dpr), measureWidth("选集", 12.0, true) + Px(20.0, dpr));
  addBox(ControlId::kEpisodes, lx, ep_w, h_pill, true, "选集与换源 (E)");
  lx += ep_w + Px(4.0, dpr);

  addBox(ControlId::kPrev, lx, s_icon, s_icon, state_.can_prev, "上一集");
  lx += s_icon;
  addBox(ControlId::kBack30, lx, s_icon, s_icon, true, "后退 30 秒");
  lx += s_icon;
  addBox(ControlId::kPlayPause, lx, s_icon, s_icon, true, "播放/暂停 (空格)");
  lx += s_icon;
  addBox(ControlId::kFwd30, lx, s_icon, s_icon, true, "快进 30 秒");
  lx += s_icon;
  addBox(ControlId::kNext, lx, s_icon, s_icon, state_.can_next, "下一集");
  lx += s_icon + Px(8.0, dpr);

  const std::string time_str =
      FormatTime(state_.position) + " / " +
      (state_.duration > 0 ? FormatTime(state_.duration) : "--:--");
  const int time_w = std::max(Px(92.0, dpr), measureWidth(time_str, 12.0, false) + Px(6.0, dpr));
  lx += time_w + Px(12.0, dpr);

  // Right block (measured right-to-left)
  int rx = win_w_ - pad_lr;
  auto pushRight = [&](ControlId id, int w, int h, const std::string& tip) {
    rx -= w;
    addBox(id, rx, w, h, true, tip);
  };

  pushRight(ControlId::kFullscreen, s_icon, s_icon,
            state_.is_fullscreen ? "退出全屏 (F)" : "全屏 (F)");
  pushRight(ControlId::kSettings, s_icon, s_icon, "播放设置与功能 (S)");
  pushRight(ControlId::kOsd, s_icon, s_icon, "信息层 (I)");
  pushRight(ControlId::kFavorite, s_icon, s_icon,
            state_.favorited ? "已收藏（点击取消）" : "收藏本片");
  pushRight(ControlId::kAdDebug, s_icon, s_icon, "广告与渲染调试 (D)");
  pushRight(ControlId::kReload, s_icon, s_icon, "重新加载当前集（从当前位置继续）");

  rx -= Px(6.0, dpr);
  const std::string speed_label = NearestRateLabel(state_.speed);
  const int speed_w = std::max(
      Px(52.0, dpr), measureWidth(speed_label, 12.0, false) + Px(28.0, dpr));
  pushRight(ControlId::kSpeed, speed_w, Px(26.0, dpr), "倍速");

  rx -= Px(6.0, dpr);
  const std::string aspect_label = AspectButtonLabel(state_.aspect_mode);
  const int aspect_w = std::max(
      Px(52.0, dpr), measureWidth(aspect_label, 12.0, false) + Px(28.0, dpr));
  pushRight(ControlId::kAspect, aspect_w, Px(26.0, dpr),
            "画面比例：" + AspectMenuLabel(state_.aspect_mode));

  rx -= Px(6.0, dpr);
  const std::string outro_label = state_.outro_sec > 0
      ? ("片尾 " + std::to_string(static_cast<int>(std::lround(state_.outro_sec))) + "s")
      : "片尾";
  const int outro_w = measureWidth(outro_label, 12.0, false) + Px(16.0, dpr);
  pushRight(ControlId::kOutro, outro_w, Px(28.0, dpr),
            "按一下：记录当前位置为片尾；长按或右键：清除片尾");

  const std::string intro_label = state_.intro_sec > 0
      ? ("片头 " + std::to_string(static_cast<int>(std::lround(state_.intro_sec))) + "s")
      : "片头";
  const int intro_w = measureWidth(intro_label, 12.0, false) + Px(16.0, dpr);
  pushRight(ControlId::kIntro, intro_w, Px(28.0, dpr),
            "按一下：记录当前位置为片头；长按或右键：清除片头");

  const int vol_w = Px(92.0, dpr);
  pushRight(ControlId::kVolumeSlider, vol_w, Px(22.0, dpr), "");
  pushRight(ControlId::kMute, s_icon, s_icon, "静音");

  rx -= Px(12.0, dpr);
  const int seek_w = std::max(Px(40.0, dpr), rx - lx);
  addBox(ControlId::kSeekSlider, lx, seek_w, Px(22.0, dpr), true, "");
}

const NativeControlsOverlay::HitItem* NativeControlsOverlay::FindItem(
    ControlId id) const {
  for (const auto& item : items_) {
    if (item.id == id) return &item;
  }
  return nullptr;
}

RECT NativeControlsOverlay::ToCoordClientRect(const RECT& bar_rc) const {
  POINT tl{bar_rc.left, bar_rc.top};
  POINT br{bar_rc.right, bar_rc.bottom};
  ::ClientToScreen(hwnd_, &tl);
  ::ClientToScreen(hwnd_, &br);
  HWND ref = coord_hwnd_ ? coord_hwnd_ : parent_hwnd_;
  ::ScreenToClient(ref, &tl);
  ::ScreenToClient(ref, &br);
  return RECT{tl.x, tl.y, br.x, br.y};
}

int NativeControlsOverlay::HitTest(int x, int y) const {
  for (size_t i = 0; i < items_.size(); ++i) {
    const RECT& rc = items_[i].rc;
    if (x >= rc.left && x < rc.right && y >= rc.top && y < rc.bottom) {
      return static_cast<int>(i);
    }
  }
  return -1;
}

double NativeControlsOverlay::SliderPctFromX(ControlId id, int x) const {
  const HitItem* item = FindItem(id);
  if (!item) return 0.0;
  const int w = item->rc.right - item->rc.left;
  if (w <= 0) return 0.0;
  return std::clamp(static_cast<double>(x - item->rc.left) / w, 0.0, 1.0);
}

void NativeControlsOverlay::CancelTooltipTimer() {
  pending_tooltip_id_ = ControlId::kNone;
  if (hwnd_) {
    ::KillTimer(hwnd_, kTooltipTimerId);
  }
}

void NativeControlsOverlay::ScheduleTooltip(ControlId id) {
  CancelTooltipTimer();
  if (id == ControlId::kNone || !hwnd_) return;
  if (callbacks_.is_menu_visible && callbacks_.is_menu_visible()) return;
  const HitItem* item = FindItem(id);
  if (!item) return;
  if (id != ControlId::kSeekSlider && item->tooltip.empty()) return;
  pending_tooltip_id_ = id;
  ::SetTimer(hwnd_, kTooltipTimerId,
             id == ControlId::kSeekSlider ? 120 : 450, nullptr);
}

void NativeControlsOverlay::ShowTooltipNow(ControlId id, int mouse_x) {
  if (!visible_ || !hwnd_ || !callbacks_.on_show_tooltip) return;
  if (callbacks_.is_menu_visible && callbacks_.is_menu_visible()) return;
  const HitItem* item = FindItem(id);
  if (!item) return;

  const double dpr = std::max(1.0, layout_.dpr);
  if (id == ControlId::kSeekSlider) {
    if (state_.duration <= 0) return;
    const double pct = SliderPctFromX(ControlId::kSeekSlider, mouse_x);
    const std::string tip = FormatTime(pct * state_.duration);
    const int half = Px(8.0, dpr);
    const int cx = std::clamp(mouse_x, static_cast<int>(item->rc.left),
                              static_cast<int>(item->rc.right));
    RECT bar_anchor{cx - half, item->rc.top, cx + half, item->rc.bottom};
    tooltip_shown_ = true;
    callbacks_.on_show_tooltip(tip, ToCoordClientRect(bar_anchor), dpr);
    return;
  }

  if (item->tooltip.empty()) return;
  tooltip_shown_ = true;
  callbacks_.on_show_tooltip(item->tooltip, ToCoordClientRect(item->rc), dpr);
}

void NativeControlsOverlay::UpdateHover(int x, int y) {
  last_mouse_x_ = x;
  last_mouse_y_ = y;
  if (focused_id_ != ControlId::kNone) {
    focused_id_ = ControlId::kNone;
    dirty_ = true;
  }

  if (dragging_id_ != ControlId::kNone) {
    drag_pct_ = SliderPctFromX(dragging_id_, x);
    if (dragging_id_ == ControlId::kSeekSlider && state_.duration > 0) {
      ShowTooltipNow(ControlId::kSeekSlider, x);
    } else if (dragging_id_ == ControlId::kVolumeSlider && callbacks_.on_volume) {
      callbacks_.on_volume(drag_pct_ * 100.0);
    }
    Render();
    return;
  }

  const int idx = HitTest(x, y);
  const ControlId next =
      idx >= 0 ? items_[static_cast<size_t>(idx)].id : ControlId::kNone;

  if (next != hovered_id_) {
    hovered_id_ = next;
    if (tooltip_shown_ && callbacks_.on_hide_tooltip) {
      callbacks_.on_hide_tooltip();
      tooltip_shown_ = false;
    }
    ScheduleTooltip(next);
    Render();
  } else if (next == ControlId::kSeekSlider && tooltip_shown_) {
    ShowTooltipNow(ControlId::kSeekSlider, x);
  }
}

bool NativeControlsOverlay::FocusEnter(ControlId preferred) {
  if (disposed_ || !visible_ || items_.empty()) return false;
  auto is_focusable = [](const HitItem& it) {
    return it.enabled && it.id != ControlId::kSeekSlider &&
           it.id != ControlId::kVolumeSlider && it.id != ControlId::kNone;
  };
  ControlId target = ControlId::kNone;
  if (const HitItem* pref = FindItem(preferred); pref && is_focusable(*pref)) {
    target = pref->id;
  } else {
    for (const auto& it : items_) {
      if (is_focusable(it)) {
        target = it.id;
        break;
      }
    }
  }
  if (target == ControlId::kNone) return false;
  focused_id_ = target;
  if (const HitItem* f = FindItem(focused_id_)) {
    ShowTooltipNow(focused_id_, (f->rc.left + f->rc.right) / 2);
  }
  Render();
  return true;
}

bool NativeControlsOverlay::FocusMove(int delta) {
  if (disposed_ || !visible_ || items_.empty()) return false;
  std::vector<const HitItem*> focusables;
  focusables.reserve(items_.size());
  for (const auto& it : items_) {
    if (it.enabled && it.id != ControlId::kSeekSlider &&
        it.id != ControlId::kVolumeSlider && it.id != ControlId::kNone) {
      focusables.push_back(&it);
    }
  }
  if (focusables.empty()) return false;
  std::sort(focusables.begin(), focusables.end(),
            [](const HitItem* a, const HitItem* b) {
              return a->rc.left < b->rc.left;
            });
  int cur_idx = -1;
  for (int i = 0; i < static_cast<int>(focusables.size()); ++i) {
    if (focusables[static_cast<size_t>(i)]->id == focused_id_) {
      cur_idx = i;
      break;
    }
  }
  const int n = static_cast<int>(focusables.size());
  const int next_idx =
      cur_idx < 0 ? 0 : ((cur_idx + delta) % n + n) % n;
  focused_id_ = focusables[static_cast<size_t>(next_idx)]->id;
  if (const HitItem* f = FindItem(focused_id_)) {
    ShowTooltipNow(focused_id_, (f->rc.left + f->rc.right) / 2);
  }
  Render();
  return true;
}

bool NativeControlsOverlay::FocusActivate() {
  if (disposed_ || !visible_ || focused_id_ == ControlId::kNone) return false;
  const HitItem* f = FindItem(focused_id_);
  if (!f || !f->enabled) return false;
  if (focused_id_ == ControlId::kSpeed) {
    if (callbacks_.on_action) {
      callbacks_.on_action("speedCycle", 0);
    }
    return true;
  }
  if (focused_id_ == ControlId::kAspect) {
    if (callbacks_.on_action) {
      callbacks_.on_action("aspectCycle", 0);
    }
    return true;
  }
  ExecuteControlClick(focused_id_);
  return true;
}

void NativeControlsOverlay::FocusClear() {
  if (focused_id_ == ControlId::kNone) return;
  focused_id_ = ControlId::kNone;
  CancelTooltipTimer();
  if (tooltip_shown_ && callbacks_.on_hide_tooltip) {
    callbacks_.on_hide_tooltip();
    tooltip_shown_ = false;
  }
  if (visible_ && hwnd_) {
    Render();
  }
}

void NativeControlsOverlay::ExecuteControlClick(ControlId id) {
  if (!callbacks_.on_action) return;
  switch (id) {
    case ControlId::kHome:
      callbacks_.on_action("home", 0);
      break;
    case ControlId::kEpisodes:
      callbacks_.on_action("episodes", 0);
      break;
    case ControlId::kPrev:
      callbacks_.on_action("prev", 0);
      break;
    case ControlId::kBack30:
      callbacks_.on_action("seekBy", -30.0);
      break;
    case ControlId::kPlayPause:
      if (callbacks_.on_toggle_pause) {
        callbacks_.on_toggle_pause();
      } else {
        callbacks_.on_action("togglePause", 0);
      }
      break;
    case ControlId::kFwd30:
      callbacks_.on_action("seekBy", 30.0);
      break;
    case ControlId::kNext:
      callbacks_.on_action("next", 0);
      break;
    case ControlId::kMute:
      callbacks_.on_action("toggleMute", 0);
      break;
    case ControlId::kIntro:
      callbacks_.on_action("markIntro", 0);
      break;
    case ControlId::kOutro:
      callbacks_.on_action("markOutro", 0);
      break;
    case ControlId::kAspect: {
      if (menu_suppress_guard_ == ControlId::kAspect) {
        menu_suppress_guard_ = ControlId::kNone;
        return;
      }
      const HitItem* item = FindItem(ControlId::kAspect);
      if (item && callbacks_.on_open_aspect_menu) {
        active_menu_id_ = ControlId::kAspect;
        callbacks_.on_open_aspect_menu(ToCoordClientRect(item->rc),
                                       std::max(1.0, layout_.dpr));
      }
      break;
    }
    case ControlId::kSpeed: {
      if (menu_suppress_guard_ == ControlId::kSpeed) {
        menu_suppress_guard_ = ControlId::kNone;
        return;
      }
      const HitItem* item = FindItem(ControlId::kSpeed);
      if (item && callbacks_.on_open_speed_menu) {
        active_menu_id_ = ControlId::kSpeed;
        callbacks_.on_open_speed_menu(ToCoordClientRect(item->rc),
                                      std::max(1.0, layout_.dpr));
      }
      break;
    }
    case ControlId::kReload:
      callbacks_.on_action("reload", 0);
      break;
    case ControlId::kAdDebug:
      callbacks_.on_action("toggleAdDebug", 0);
      break;
    case ControlId::kFavorite:
      callbacks_.on_action("toggleFavorite", 0);
      break;
    case ControlId::kOsd:
      callbacks_.on_action("toggleOsd", 0);
      break;
    case ControlId::kSettings:
      callbacks_.on_action("settings", 0);
      break;
    case ControlId::kFullscreen:
      callbacks_.on_action("toggleFullscreen", 0);
      break;
    default:
      break;
  }
}

void NativeControlsOverlay::Render() {
  if (!hwnd_ || !visible_ || win_w_ <= 0 || win_h_ <= 0) return;

  const double dpr = std::max(1.0, layout_.dpr);
  const float scale = static_cast<float>(dpr);

  std::unique_ptr<Gdiplus::FontFamily> ff =
      std::make_unique<Gdiplus::FontFamily>(L"Microsoft YaHei UI");
  if (!ff->IsAvailable()) ff = std::make_unique<Gdiplus::FontFamily>(L"Microsoft YaHei");
  const Gdiplus::FontFamily* use_ff =
      ff->IsAvailable() ? ff.get() : Gdiplus::FontFamily::GenericSansSerif();
  Gdiplus::Font bold_12(use_ff, 12.0f * scale, Gdiplus::FontStyleBold, Gdiplus::UnitPixel);
  Gdiplus::Font reg_12(use_ff, 12.0f * scale, Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);

  HDC screen_dc = ::GetDC(nullptr);
  HDC mem_dc = ::CreateCompatibleDC(screen_dc);
  BITMAPINFO bi{};
  bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bi.bmiHeader.biWidth = win_w_;
  bi.bmiHeader.biHeight = -win_h_;
  bi.bmiHeader.biPlanes = 1;
  bi.bmiHeader.biBitCount = 32;
  bi.bmiHeader.biCompression = BI_RGB;
  void* bits = nullptr;
  HBITMAP dib = ::CreateDIBSection(mem_dc, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (!dib || !bits) {
    if (dib) ::DeleteObject(dib);
    ::DeleteDC(mem_dc);
    ::ReleaseDC(nullptr, screen_dc);
    return;
  }
  std::memset(bits, 0, static_cast<size_t>(win_w_) * static_cast<size_t>(win_h_) * 4);
  HGDIOBJ old_bmp = ::SelectObject(mem_dc, dib);

  {
    Gdiplus::Bitmap bmp(win_w_, win_h_, win_w_ * 4, PixelFormat32bppPARGB,
                        static_cast<BYTE*>(bits));
    Gdiplus::Graphics g(&bmp);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);

    if (layout_.fullscreen_floating) {
      Gdiplus::LinearGradientBrush grad(
          Gdiplus::Point(0, 0), Gdiplus::Point(0, win_h_),
          Gdiplus::Color(0, 0, 0, 0), Gdiplus::Color(235, 0, 0, 0));
      Gdiplus::REAL factors[3] = {0.0f, 0.72f, 1.0f};
      Gdiplus::REAL positions[3] = {0.0f, 0.36f, 1.0f};
      grad.SetBlend(factors, positions, 3);
      g.FillRectangle(&grad, 0, 0, win_w_, win_h_);
    } else {
      Gdiplus::SolidBrush bar_bg(Gdiplus::Color(255, 0, 0, 0));
      g.FillRectangle(&bar_bg, 0, top_pad_px_, win_w_, win_h_ - top_pad_px_);
      Gdiplus::Pen top_border(Gdiplus::Color(255, 24, 24, 24), 1.0f);
      g.DrawLine(&top_border, 0.0f, static_cast<float>(top_pad_px_) + 0.5f,
                 static_cast<float>(win_w_), static_cast<float>(top_pad_px_) + 0.5f);
    }

    Gdiplus::StringFormat center_fmt;
    center_fmt.SetAlignment(Gdiplus::StringAlignmentCenter);
    center_fmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    center_fmt.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);

    // Draw time text between kNext and kSeekSlider
    const HitItem* next_item = FindItem(ControlId::kNext);
    const HitItem* seek_item = FindItem(ControlId::kSeekSlider);
    if (next_item && seek_item) {
      const double display_pos =
          (dragging_id_ == ControlId::kSeekSlider && state_.duration > 0)
              ? drag_pct_ * state_.duration
              : state_.position;
      const std::string t =
          FormatTime(display_pos) + " / " +
          (state_.duration > 0 ? FormatTime(state_.duration) : "--:--");
      const std::wstring wt = Utf8ToWideLocal(t);
      const float tx = static_cast<float>(next_item->rc.right + Px(8.0, dpr));
      const float tw = static_cast<float>(seek_item->rc.left - Px(12.0, dpr)) - tx;
      if (tw > 10.0f) {
        Gdiplus::SolidBrush tb(Gdiplus::Color(255, 185, 196, 205));
        g.DrawString(wt.c_str(), static_cast<INT>(wt.size()), &reg_12,
                     Gdiplus::RectF(tx, static_cast<float>(top_pad_px_), tw,
                                    static_cast<float>(win_h_ - top_pad_px_)),
                     &center_fmt, &tb);
      }
    }

    for (const auto& item : items_) {
      const float x = static_cast<float>(item.rc.left);
      const float y = static_cast<float>(item.rc.top);
      const float w = static_cast<float>(item.rc.right - item.rc.left);
      const float h = static_cast<float>(item.rc.bottom - item.rc.top);
      const float cx = x + w * 0.5f;
      const float cy = y + h * 0.5f;
      const bool hov = (hovered_id_ == item.id) && item.enabled;

      if (item.id == ControlId::kHome) {
        Gdiplus::GraphicsPath p;
        AddRoundedRectPath(&p, x + 0.5f, y + 0.5f, w - 1.0f, h - 1.0f, 6.0f * scale);
        Gdiplus::SolidBrush bg(hov ? Gdiplus::Color(255, 244, 6, 18)
                                   : Gdiplus::Color(255, 229, 9, 20));
        g.FillPath(&bg, &p);
        Gdiplus::Pen bd(hov ? Gdiplus::Color(255, 255, 255, 255)
                            : Gdiplus::Color(255, 244, 6, 18),
                        hov ? std::max(1.0f, 1.5f * scale) : 1.0f);
        g.DrawPath(&bd, &p);
        Gdiplus::SolidBrush fg(Gdiplus::Color(255, 255, 255, 255));
        g.DrawString(L"主页", 2, &bold_12, Gdiplus::RectF(x, y, w, h), &center_fmt, &fg);
        continue;
      }

      if (item.id == ControlId::kEpisodes) {
        Gdiplus::GraphicsPath p;
        AddRoundedRectPath(&p, x + 0.5f, y + 0.5f, w - 1.0f, h - 1.0f, 6.0f * scale);
        Gdiplus::SolidBrush bg(hov ? Gdiplus::Color(46, 255, 255, 255)
                                   : Gdiplus::Color(20, 255, 255, 255));
        g.FillPath(&bg, &p);
        Gdiplus::Pen bd(hov ? Gdiplus::Color(255, 255, 255, 255)
                            : Gdiplus::Color(36, 255, 255, 255),
                        hov ? std::max(1.0f, 1.5f * scale) : 1.0f);
        g.DrawPath(&bd, &p);
        Gdiplus::SolidBrush fg(Gdiplus::Color(255, 255, 255, 255));
        g.DrawString(L"选集", 2, &bold_12, Gdiplus::RectF(x, y, w, h), &center_fmt, &fg);
        continue;
      }

      if (item.id == ControlId::kIntro || item.id == ControlId::kOutro) {
        if (hov) {
          Gdiplus::GraphicsPath p;
          AddRoundedRectPath(&p, x, y, w, h, 6.0f * scale);
          Gdiplus::SolidBrush bg(Gdiplus::Color(36, 255, 255, 255));
          g.FillPath(&bg, &p);
        }
        const std::string lbl = (item.id == ControlId::kIntro)
            ? (state_.intro_sec > 0
                   ? ("片头 " + std::to_string(static_cast<int>(std::lround(state_.intro_sec))) + "s")
                   : "片头")
            : (state_.outro_sec > 0
                   ? ("片尾 " + std::to_string(static_cast<int>(std::lround(state_.outro_sec))) + "s")
                   : "片尾");
        const std::wstring wl = Utf8ToWideLocal(lbl);
        Gdiplus::SolidBrush fg(Gdiplus::Color(255, 255, 255, 255));
        g.DrawString(wl.c_str(), static_cast<INT>(wl.size()), &reg_12,
                     Gdiplus::RectF(x, y, w, h), &center_fmt, &fg);
        continue;
      }

      if (item.id == ControlId::kSpeed || item.id == ControlId::kAspect) {
        Gdiplus::GraphicsPath p;
        AddRoundedRectPath(&p, x + 0.5f, y + 0.5f, w - 1.0f, h - 1.0f, 6.0f * scale);
        Gdiplus::SolidBrush bg(Gdiplus::Color(255, 27, 31, 36));
        g.FillPath(&bg, &p);
        const bool menu_vis =
            callbacks_.is_menu_visible && callbacks_.is_menu_visible();
        const bool open = menu_vis && active_menu_id_ == item.id;
        Gdiplus::Pen bd((hov || open) ? Gdiplus::Color(190, 255, 255, 255)
                                      : Gdiplus::Color(255, 36, 42, 50),
                        1.0f);
        g.DrawPath(&bd, &p);
        const std::string lbl = (item.id == ControlId::kSpeed)
                                    ? NearestRateLabel(state_.speed)
                                    : AspectButtonLabel(state_.aspect_mode);
        const std::wstring wl = Utf8ToWideLocal(lbl);
        Gdiplus::SolidBrush fg(Gdiplus::Color(255, 230, 237, 243));
        const float chev_w = 14.0f * scale;
        g.DrawString(wl.c_str(), static_cast<INT>(wl.size()), &reg_12,
                     Gdiplus::RectF(x + 4.0f * scale, y, std::max(8.0f, w - chev_w - 4.0f * scale), h),
                     &center_fmt, &fg);
        DrawChevronDown(g, x + w - 9.0f * scale, cy, 10.0f * scale,
                        Gdiplus::Color(255, 139, 152, 165));
        continue;
      }

      if (item.id == ControlId::kSeekSlider || item.id == ControlId::kVolumeSlider) {
        const bool is_seek = (item.id == ControlId::kSeekSlider);
        const bool active = hov || (dragging_id_ == item.id);
        const float track_h = (active ? 6.0f : 4.0f) * scale;
        const float ty = cy - track_h * 0.5f;
        const float radius = 3.0f * scale;

        double val = 0.0;
        double buf = 0.0;
        if (is_seek) {
          if (dragging_id_ == ControlId::kSeekSlider) {
            val = drag_pct_;
          } else if (state_.duration > 0) {
            val = std::clamp(state_.position / state_.duration, 0.0, 1.0);
          }
          if (state_.duration > 0 && state_.cache_duration > 0) {
            buf = std::clamp((state_.position + state_.cache_duration) / state_.duration, 0.0, 1.0);
          }
        } else {
          val = (dragging_id_ == ControlId::kVolumeSlider)
                    ? drag_pct_
                    : (state_.muted ? 0.0 : std::clamp(state_.volume / 100.0, 0.0, 1.0));
        }

        Gdiplus::GraphicsPath track_p;
        AddRoundedRectPath(&track_p, x, ty, w, track_h, radius);
        Gdiplus::SolidBrush track_br(Gdiplus::Color(56, 255, 255, 255));
        g.FillPath(&track_br, &track_p);

        if (is_seek && buf > 0.0) {
          const float bw = std::max(track_h, w * static_cast<float>(buf));
          Gdiplus::GraphicsPath bp;
          AddRoundedRectPath(&bp, x, ty, std::min(w, bw), track_h, radius);
          Gdiplus::SolidBrush buf_br(Gdiplus::Color(76, 255, 255, 255));
          g.FillPath(&buf_br, &bp);
        }

        if (val > 0.0) {
          const float vw = std::max(track_h, w * static_cast<float>(val));
          Gdiplus::GraphicsPath vp;
          AddRoundedRectPath(&vp, x, ty, std::min(w, vw), track_h, radius);
          Gdiplus::SolidBrush val_br(Gdiplus::Color(255, 229, 9, 20));
          g.FillPath(&val_br, &vp);
        }

        if (active) {
          const float knob_d = 12.0f * scale;
          const float kx = std::clamp(x + w * static_cast<float>(val) - knob_d * 0.5f,
                                      x, std::max(x, x + w - knob_d));
          const float ky = cy - knob_d * 0.5f;
          Gdiplus::SolidBrush sh(Gdiplus::Color(140, 0, 0, 0));
          g.FillEllipse(&sh, kx, ky + 1.0f * scale, knob_d, knob_d);
          Gdiplus::SolidBrush kb(Gdiplus::Color(255, 255, 255, 255));
          g.FillEllipse(&kb, kx, ky, knob_d, knob_d);
        }
        continue;
      }

      // 32x32 Icon button hover pill
      if (hov) {
        Gdiplus::GraphicsPath hp;
        AddRoundedRectPath(&hp, x, y, w, h, 6.0f * scale);
        Gdiplus::SolidBrush hbg(Gdiplus::Color(36, 255, 255, 255));
        g.FillPath(&hbg, &hp);
      }

      Gdiplus::Color fg(255, 255, 255, 255);
      if (item.id == ControlId::kAdDebug && state_.ad_debug_visible) {
        fg = Gdiplus::Color(255, 103, 232, 249);
      } else if (item.id == ControlId::kFavorite && state_.favorited) {
        fg = Gdiplus::Color(255, 251, 191, 36);
      } else if (item.id == ControlId::kOsd && state_.osd_visible) {
        fg = Gdiplus::Color(255, 103, 232, 249);
      }
      if (!item.enabled) {
        fg = Gdiplus::Color(90, 255, 255, 255);
      }

      const float icon_s = 18.0f * scale;
      switch (item.id) {
        case ControlId::kPrev:
          DrawPrevNextIcon(g, cx, cy, icon_s, false, fg);
          break;
        case ControlId::kBack30:
          DrawSeek30Icon(g, cx, cy, icon_s, false, use_ff, fg);
          break;
        case ControlId::kPlayPause:
          if (state_.paused) {
            DrawPlayIcon(g, cx, cy, icon_s, fg);
          } else {
            DrawPauseIcon(g, cx, cy, icon_s, fg);
          }
          break;
        case ControlId::kFwd30:
          DrawSeek30Icon(g, cx, cy, icon_s, true, use_ff, fg);
          break;
        case ControlId::kNext:
          DrawPrevNextIcon(g, cx, cy, icon_s, true, fg);
          break;
        case ControlId::kMute:
          DrawVolumeIcon(g, cx, cy, icon_s,
                         state_.muted || state_.volume <= 0.1, fg);
          break;
        case ControlId::kReload:
          DrawRefreshIcon(g, cx, cy, icon_s, fg);
          break;
        case ControlId::kAdDebug:
          DrawBugIcon(g, cx, cy, icon_s, state_.ad_debug_visible, fg);
          break;
        case ControlId::kFavorite:
          DrawStarIcon(g, cx, cy, icon_s, state_.favorited, fg);
          break;
        case ControlId::kOsd:
          DrawInfoIcon(g, cx, cy, icon_s, fg);
          break;
        case ControlId::kSettings:
          DrawTuneIcon(g, cx, cy, icon_s, fg);
          break;
        case ControlId::kFullscreen:
          DrawFullscreenIcon(g, cx, cy, icon_s, state_.is_fullscreen, fg);
          break;
        default:
          break;
      }
    }

    if (focused_id_ != ControlId::kNone) {
      if (const HitItem* f = FindItem(focused_id_)) {
        const float fx = static_cast<float>(f->rc.left);
        const float fy = static_cast<float>(f->rc.top);
        const float fw = static_cast<float>(f->rc.right - f->rc.left);
        const float fh = static_cast<float>(f->rc.bottom - f->rc.top);
        Gdiplus::GraphicsPath glow_path;
        AddRoundedRectPath(&glow_path, fx - 1.5f * scale, fy - 1.5f * scale,
                           fw + 3.0f * scale, fh + 3.0f * scale, 8.0f * scale);
        Gdiplus::Pen glow_pen(Gdiplus::Color(90, 34, 211, 238), 4.0f * scale);
        g.DrawPath(&glow_pen, &glow_path);

        Gdiplus::GraphicsPath ring_path;
        AddRoundedRectPath(&ring_path, fx - 0.5f * scale, fy - 0.5f * scale,
                           fw + 1.0f * scale, fh + 1.0f * scale, 7.0f * scale);
        Gdiplus::Pen ring_pen(Gdiplus::Color(255, 34, 211, 238),
                              std::max(2.0f, 2.2f * scale));
        g.DrawPath(&ring_pen, &ring_path);
      }
    }

    g.Flush();
  }

  POINT src_pt{0, 0};
  SIZE sz{win_w_, win_h_};
  BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
  ::UpdateLayeredWindow(hwnd_, screen_dc, nullptr, &sz, mem_dc, &src_pt, 0,
                        &blend, ULW_ALPHA);

  ::SelectObject(mem_dc, old_bmp);
  ::DeleteObject(dib);
  ::DeleteDC(mem_dc);
  ::ReleaseDC(nullptr, screen_dc);
}

LRESULT CALLBACK NativeControlsOverlay::WndProc(HWND hwnd,
                                                UINT msg,
                                                WPARAM wp,
                                                LPARAM lp) {
  if (msg == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lp);
    auto* self = reinterpret_cast<NativeControlsOverlay*>(cs->lpCreateParams);
    ::SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    return ::DefWindowProcW(hwnd, msg, wp, lp);
  }
  auto* self = reinterpret_cast<NativeControlsOverlay*>(
      ::GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (self) {
    return self->HandleMessage(hwnd, msg, wp, lp);
  }
  return ::DefWindowProcW(hwnd, msg, wp, lp);
}

LRESULT NativeControlsOverlay::HandleMessage(HWND hwnd,
                                             UINT msg,
                                             WPARAM wp,
                                             LPARAM lp) {
  switch (msg) {
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_ERASEBKGND:
      return 1;
    case WM_SETCURSOR: {
      if (LOWORD(lp) == HTCLIENT) {
        const HitItem* item = FindItem(hovered_id_);
        const bool pointer = item && item->enabled;
        ::SetCursor(::LoadCursorW(nullptr, pointer ? IDC_HAND : IDC_ARROW));
        return TRUE;
      }
      break;
    }
    case WM_MOUSEMOVE: {
      if (!tracking_leave_) {
        TRACKMOUSEEVENT tme{sizeof(tme), TME_LEAVE, hwnd, 0};
        ::TrackMouseEvent(&tme);
        tracking_leave_ = true;
      }
      if (callbacks_.on_mouse_activity) {
        callbacks_.on_mouse_activity();
      }
      UpdateHover(GET_X_LPARAM(lp), GET_Y_LPARAM(lp));
      return 0;
    }
    case WM_MOUSELEAVE: {
      tracking_leave_ = false;
      CancelTooltipTimer();
      if (tooltip_shown_ && callbacks_.on_hide_tooltip) {
        callbacks_.on_hide_tooltip();
        tooltip_shown_ = false;
      }
      if (dragging_id_ == ControlId::kNone && hovered_id_ != ControlId::kNone) {
        hovered_id_ = ControlId::kNone;
        Render();
      }
      return 0;
    }
    case WM_LBUTTONDOWN: {
      if (callbacks_.on_mouse_activity) {
        callbacks_.on_mouse_activity();
      }
      const int x = GET_X_LPARAM(lp);
      const int y = GET_Y_LPARAM(lp);
      const int idx = HitTest(x, y);
      const ControlId id =
          idx >= 0 ? items_[static_cast<size_t>(idx)].id : ControlId::kNone;

      const bool menu_open =
          callbacks_.is_menu_visible && callbacks_.is_menu_visible();
      if (menu_open) {
        const ControlId open_id = active_menu_id_;
        if (callbacks_.on_hide_menu) callbacks_.on_hide_menu();
        if (id == open_id &&
            (id == ControlId::kSpeed || id == ControlId::kAspect)) {
          menu_suppress_guard_ = id;
        } else {
          menu_suppress_guard_ = ControlId::kNone;
        }
        active_menu_id_ = ControlId::kNone;
      } else {
        menu_suppress_guard_ = ControlId::kNone;
      }

      if (tooltip_shown_ && callbacks_.on_hide_tooltip) {
        callbacks_.on_hide_tooltip();
        tooltip_shown_ = false;
      }
      CancelTooltipTimer();

      if (idx >= 0 && items_[static_cast<size_t>(idx)].enabled) {
        pressed_id_ = id;
        if (id == ControlId::kSeekSlider || id == ControlId::kVolumeSlider) {
          dragging_id_ = id;
          drag_pct_ = SliderPctFromX(id, x);
          if (id == ControlId::kVolumeSlider && callbacks_.on_volume) {
            callbacks_.on_volume(drag_pct_ * 100.0);
          }
          ::SetCapture(hwnd);
          Render();
        } else if (id == ControlId::kIntro || id == ControlId::kOutro) {
          long_press_fired_ = false;
          ::SetTimer(hwnd, kLongPressTimerId, 520, nullptr);
          ::SetCapture(hwnd);
        } else {
          ::SetCapture(hwnd);
        }
      }
      return 0;
    }
    case WM_LBUTTONUP: {
      ::KillTimer(hwnd, kLongPressTimerId);
      const int x = GET_X_LPARAM(lp);
      const int y = GET_Y_LPARAM(lp);

      // Snapshot and clear drag/press state BEFORE ReleaseCapture, because
      // Win32 ReleaseCapture synchronously sends WM_CAPTURECHANGED.
      const ControlId d_id = dragging_id_;
      const ControlId was_pressed = pressed_id_;
      const bool lp_fired = long_press_fired_;
      dragging_id_ = ControlId::kNone;
      pressed_id_ = ControlId::kNone;
      long_press_fired_ = false;

      if (::GetCapture() == hwnd) {
        releasing_capture_ = true;
        ::ReleaseCapture();
        releasing_capture_ = false;
      }

      if (d_id != ControlId::kNone) {
        const double pct = SliderPctFromX(d_id, x);
        if (d_id == ControlId::kSeekSlider) {
          if (state_.duration > 0) {
            if (callbacks_.on_seek) callbacks_.on_seek(pct * state_.duration);
          } else if (callbacks_.on_action) {
            callbacks_.on_action("noDurationToast", 0);
          }
        } else if (d_id == ControlId::kVolumeSlider && callbacks_.on_volume) {
          callbacks_.on_volume(pct * 100.0);
        }
        UpdateHover(x, y);
        Render();
        return 0;
      }

      const int idx = HitTest(x, y);
      const ControlId id =
          idx >= 0 ? items_[static_cast<size_t>(idx)].id : ControlId::kNone;

      if (was_pressed != ControlId::kNone && id == was_pressed &&
          idx >= 0 && items_[static_cast<size_t>(idx)].enabled &&
          !lp_fired) {
        ExecuteControlClick(id);
      }
      Render();
      return 0;
    }
    case WM_RBUTTONUP: {
      ::KillTimer(hwnd, kLongPressTimerId);
      const int x = GET_X_LPARAM(lp);
      const int y = GET_Y_LPARAM(lp);
      const int idx = HitTest(x, y);
      const ControlId id =
          idx >= 0 ? items_[static_cast<size_t>(idx)].id : ControlId::kNone;
      if (id == ControlId::kIntro && callbacks_.on_action) {
        callbacks_.on_action("clearIntro", 0);
      } else if (id == ControlId::kOutro && callbacks_.on_action) {
        callbacks_.on_action("clearOutro", 0);
      }
      return 0;
    }
    case WM_CAPTURECHANGED: {
      if (releasing_capture_) return 0;
      ::KillTimer(hwnd, kLongPressTimerId);
      dragging_id_ = ControlId::kNone;
      pressed_id_ = ControlId::kNone;
      long_press_fired_ = false;
      Render();
      return 0;
    }
    case WM_TIMER: {
      if (wp == kTooltipTimerId) {
        ::KillTimer(hwnd, kTooltipTimerId);
        const ControlId id = pending_tooltip_id_;
        pending_tooltip_id_ = ControlId::kNone;
        if (id != ControlId::kNone && id == hovered_id_) {
          ShowTooltipNow(id, last_mouse_x_);
        }
        return 0;
      }
      if (wp == kLongPressTimerId) {
        ::KillTimer(hwnd, kLongPressTimerId);
        if ((pressed_id_ == ControlId::kIntro || pressed_id_ == ControlId::kOutro) &&
            !long_press_fired_) {
          long_press_fired_ = true;
          if (callbacks_.on_action) {
            callbacks_.on_action(
                pressed_id_ == ControlId::kIntro ? "clearIntro" : "clearOutro", 0);
          }
        }
        return 0;
      }
      break;
    }
  }
  return ::DefWindowProcW(hwnd, msg, wp, lp);
}
