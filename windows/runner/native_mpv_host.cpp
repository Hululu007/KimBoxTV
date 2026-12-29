#include "native_mpv_host.h"

#include <flutter/standard_method_codec.h>
#include <objidl.h>
#include <gdiplus.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <mutex>

namespace {

constexpr const wchar_t kHostClassName[] = L"KIMBOX_NATIVE_MPV_HOST";
constexpr const wchar_t kSurfaceClassName[] = L"KIMBOX_NATIVE_MPV_SURFACE";
constexpr const wchar_t kTooltipClassName[] = L"KIMBOX_NATIVE_TOOLTIP";
constexpr const wchar_t kMenuClassName[] = L"KIMBOX_NATIVE_MENU";

void AddRoundedRect(Gdiplus::GraphicsPath* path,
                    float x,
                    float y,
                    float w,
                    float h,
                    float radius) {
  const float d = std::min(radius * 2.0f, std::min(w, h));
  if (d <= 0.1f) {
    path->AddRectangle(Gdiplus::RectF(x, y, w, h));
    return;
  }
  path->AddArc(x, y, d, d, 180.0f, 90.0f);
  path->AddArc(x + w - d, y, d, d, 270.0f, 90.0f);
  path->AddArc(x + w - d, y + h - d, d, d, 0.0f, 90.0f);
  path->AddArc(x, y + h - d, d, d, 90.0f, 90.0f);
  path->CloseFigure();
}

void EnsureGdiplusInitialized() {
  static std::once_flag once;
  std::call_once(once, []() {
    Gdiplus::GdiplusStartupInput input;
    ULONG_PTR token = 0;
    Gdiplus::GdiplusStartup(&token, &input, nullptr);
  });
}

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return L"";
  const int needed = ::MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
  if (needed <= 0) return L"";
  std::wstring out(static_cast<size_t>(needed), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                        out.data(), needed);
  return out;
}
constexpr int kMpvFormatNone = 0;
constexpr int kMpvFormatString = 1;
constexpr int kMpvFormatFlag = 3;
constexpr int kMpvFormatInt64 = 4;
constexpr int kMpvFormatDouble = 5;
constexpr int kMpvFormatNodeArray = 7;
constexpr int kMpvFormatNodeMap = 8;
constexpr int kMpvFormatByteArray = 9;

constexpr int kMpvEventNone = 0;
constexpr int kMpvEventLogMessage = 2;
constexpr int kMpvEventStartFile = 6;
constexpr int kMpvEventEndFile = 7;
constexpr int kMpvEventPlaybackRestart = 21;

struct MpvNode;
struct MpvByteArray {
  void* data;
  size_t size;
};

struct MpvNodeList {
  int num;
  MpvNode* values;
  char** keys;
};

struct MpvNode {
  union {
    char* string;
    int flag;
    int64_t int64;
    double double_;
    MpvNodeList* list;
    MpvByteArray* ba;
  } u;
  int format;
};

struct MpvEventLogMessage {
  const char* prefix;
  const char* level;
  const char* text;
  int log_level;
};

struct MpvEventEndFile {
  int reason;
  int error;
  int64_t playlist_entry_id;
  int64_t playlist_insert_id;
  int playlist_insert_num_entries;
};

struct MpvEvent {
  int event_id;
  int error;
  uint64_t reply_userdata;
  void* data;
};

using FnMpvCreate = mpv_handle* (*)();
using FnMpvInitialize = int (*)(mpv_handle*);
using FnMpvTerminateDestroy = void (*)(mpv_handle*);
using FnMpvSetOption = int (*)(mpv_handle*, const char*, int, void*);
using FnMpvSetOptionString = int (*)(mpv_handle*, const char*, const char*);
using FnMpvSetProperty = int (*)(mpv_handle*, const char*, int, void*);
using FnMpvSetPropertyString = int (*)(mpv_handle*, const char*, const char*);
using FnMpvGetProperty = int (*)(mpv_handle*, const char*, int, void*);
using FnMpvGetPropertyString = char* (*)(mpv_handle*, const char*);
using FnMpvFree = void (*)(void*);
using FnMpvCommand = int (*)(mpv_handle*, const char**);
using FnMpvCommandNode = int (*)(mpv_handle*, MpvNode*, MpvNode*);
using FnMpvFreeNodeContents = void (*)(MpvNode*);
using FnMpvWaitEvent = MpvEvent* (*)(mpv_handle*, double);
using FnMpvWakeup = void (*)(mpv_handle*);
using FnMpvRequestLogMessages = int (*)(mpv_handle*, const char*);

struct MpvProcs {
  FnMpvCreate create = nullptr;
  FnMpvInitialize initialize = nullptr;
  FnMpvTerminateDestroy terminate_destroy = nullptr;
  FnMpvSetOption set_option = nullptr;
  FnMpvSetOptionString set_option_string = nullptr;
  FnMpvSetProperty set_property = nullptr;
  FnMpvSetPropertyString set_property_string = nullptr;
  FnMpvGetProperty get_property = nullptr;
  FnMpvGetPropertyString get_property_string = nullptr;
  FnMpvFree free = nullptr;
  FnMpvCommand command = nullptr;
  FnMpvCommandNode command_node = nullptr;
  FnMpvFreeNodeContents free_node_contents = nullptr;
  FnMpvWaitEvent wait_event = nullptr;
  FnMpvWakeup wakeup = nullptr;
  FnMpvRequestLogMessages request_log_messages = nullptr;

  bool Load(HMODULE mod) {
    if (!mod) return false;
#define LOAD_MPV(field, sym)                                     \
  field = reinterpret_cast<decltype(field)>(GetProcAddress(mod, sym)); \
  if (!field) return false;
    LOAD_MPV(create, "mpv_create");
    LOAD_MPV(initialize, "mpv_initialize");
    LOAD_MPV(terminate_destroy, "mpv_terminate_destroy");
    LOAD_MPV(set_option, "mpv_set_option");
    LOAD_MPV(set_option_string, "mpv_set_option_string");
    LOAD_MPV(set_property, "mpv_set_property");
    LOAD_MPV(set_property_string, "mpv_set_property_string");
    LOAD_MPV(get_property, "mpv_get_property");
    LOAD_MPV(get_property_string, "mpv_get_property_string");
    LOAD_MPV(free, "mpv_free");
    LOAD_MPV(command, "mpv_command");
    LOAD_MPV(wait_event, "mpv_wait_event");
    LOAD_MPV(wakeup, "mpv_wakeup");
    LOAD_MPV(request_log_messages, "mpv_request_log_messages");
#undef LOAD_MPV
    command_node = reinterpret_cast<FnMpvCommandNode>(
        GetProcAddress(mod, "mpv_command_node"));
    free_node_contents = reinterpret_cast<FnMpvFreeNodeContents>(
        GetProcAddress(mod, "mpv_free_node_contents"));
    return true;
  }
};

MpvProcs g_procs;

const char* HwdecValueForMode(const std::string& mode) {
  if (mode == "hw") return "d3d11va,d3d11va-copy,dxva2-copy";
  if (mode == "sw") return "no";
  return "auto-safe";
}

bool GetIntArg(const flutter::EncodableMap* args, const char* key, int* out) {
  if (!args) return false;
  auto it = args->find(flutter::EncodableValue(key));
  if (it == args->end()) return false;
  if (std::holds_alternative<int32_t>(it->second)) {
    *out = std::get<int32_t>(it->second);
    return true;
  }
  if (std::holds_alternative<int64_t>(it->second)) {
    *out = static_cast<int>(std::get<int64_t>(it->second));
    return true;
  }
  return false;
}

bool GetDoubleArg(const flutter::EncodableMap* args,
                  const char* key,
                  double* out) {
  if (!args) return false;
  auto it = args->find(flutter::EncodableValue(key));
  if (it == args->end()) return false;
  if (std::holds_alternative<double>(it->second)) {
    *out = std::get<double>(it->second);
    return true;
  }
  if (std::holds_alternative<int32_t>(it->second)) {
    *out = static_cast<double>(std::get<int32_t>(it->second));
    return true;
  }
  if (std::holds_alternative<int64_t>(it->second)) {
    *out = static_cast<double>(std::get<int64_t>(it->second));
    return true;
  }
  return false;
}

bool GetStringArg(const flutter::EncodableMap* args,
                  const char* key,
                  std::string* out) {
  if (!args) return false;
  auto it = args->find(flutter::EncodableValue(key));
  if (it == args->end()) return false;
  if (const auto* s = std::get_if<std::string>(&it->second)) {
    *out = *s;
    return true;
  }
  return false;
}

bool GetBoolArg(const flutter::EncodableMap* args,
                const char* key,
                bool* out) {
  if (!args) return false;
  auto it = args->find(flutter::EncodableValue(key));
  if (it == args->end()) return false;
  if (const auto* b = std::get_if<bool>(&it->second)) {
    *out = *b;
    return true;
  }
  return false;
}

}  // namespace

NativeMpvHost::NativeMpvHost(HWND parent_hwnd, HWND flutter_hwnd)
    : parent_hwnd_(parent_hwnd), flutter_hwnd_(flutter_hwnd) {}

NativeMpvHost::~NativeMpvHost() {
  DetachAndDispose();
}

void NativeMpvHost::AttachChannel(
    std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel) {
  channel_ = std::move(channel);
}

void NativeMpvHost::DetachAndDispose() {
  channel_.reset();
  HideTooltip();
  HideMenu(false);
  if (controls_overlay_) {
    controls_overlay_->Dispose();
    controls_overlay_.reset();
  }
  if (menu_hwnd_) {
    ::DestroyWindow(menu_hwnd_);
    menu_hwnd_ = nullptr;
  }
  if (tooltip_hwnd_) {
    ::DestroyWindow(tooltip_hwnd_);
    tooltip_hwnd_ = nullptr;
  }
  DestroyMpvInstance();
  if (mpv_hwnd_) {
    ::DestroyWindow(mpv_hwnd_);
    mpv_hwnd_ = nullptr;
  }
  if (host_hwnd_) {
    ::DestroyWindow(host_hwnd_);
    host_hwnd_ = nullptr;
  }
  if (black_brush_) {
    ::DeleteObject(black_brush_);
    black_brush_ = nullptr;
  }
}

bool NativeMpvHost::EnsureWindowCreated() {
  if (host_hwnd_ && mpv_hwnd_) return true;
  if (!parent_hwnd_) return false;

  HBRUSH black = static_cast<HBRUSH>(::GetStockObject(BLACK_BRUSH));

  static bool class_registered = false;
  if (!class_registered) {
    WNDCLASSW wc{};
    wc.style = CS_DBLCLKS | CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = NativeMpvHost::HostWndProc;
    wc.hInstance = ::GetModuleHandleW(nullptr);
    wc.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
    wc.hbrBackground = black;
    wc.lpszClassName = kHostClassName;
    ::RegisterClassW(&wc);

    WNDCLASSW swc{};
    swc.style = CS_HREDRAW | CS_VREDRAW;
    swc.lpfnWndProc = NativeMpvHost::SurfaceWndProc;
    swc.hInstance = ::GetModuleHandleW(nullptr);
    swc.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
    swc.hbrBackground = black;
    swc.lpszClassName = kSurfaceClassName;
    ::RegisterClassW(&swc);

    class_registered = true;
  }

  if (!host_hwnd_) {
    host_hwnd_ = ::CreateWindowExW(
        0, kHostClassName, L"",
        WS_CHILD | WS_CLIPCHILDREN | WS_CLIPSIBLINGS, 0, 0, 1, 1,
        parent_hwnd_, nullptr, ::GetModuleHandleW(nullptr), this);
    if (!host_hwnd_) return false;
  }

  if (!mpv_hwnd_) {
    // Dedicated black-backed class avoids white/gray STATIC background flashes before vo=gpu presents;
    // WS_DISABLED routes all mouse/focus events to host_hwnd_.
    mpv_hwnd_ = ::CreateWindowExW(
        0, kSurfaceClassName, L"", WS_CHILD | WS_VISIBLE | WS_DISABLED, 0, 0, 1,
        1, host_hwnd_, nullptr, ::GetModuleHandleW(nullptr), nullptr);
    if (!mpv_hwnd_) return false;
  }

  return true;
}

bool NativeMpvHost::EnsureMpvLoaded() {
  if (libmpv_) return true;
  libmpv_ = ::GetModuleHandleW(L"libmpv-2.dll");
  if (!libmpv_) {
    libmpv_ = ::LoadLibraryW(L"libmpv-2.dll");
  }
  if (!libmpv_) return false;
  if (!g_procs.Load(libmpv_)) {
    libmpv_ = nullptr;
    return false;
  }
  return true;
}

bool NativeMpvHost::EnsureMpvCreated() {
  if (!EnsureWindowCreated()) return false;
  if (!EnsureMpvLoaded()) return false;

  std::lock_guard<std::mutex> lock(mpv_mu_);
  if (ctx_) return true;

  auto tryInit = [&](const char* vo_name, const char* gpu_api) -> mpv_handle* {
    mpv_handle* c = g_procs.create();
    if (!c) return nullptr;

    int64_t wid = reinterpret_cast<intptr_t>(mpv_hwnd_);
    g_procs.set_option(c, "wid", kMpvFormatInt64, &wid);
    g_procs.set_option_string(c, "vo", vo_name);
    if (gpu_api != nullptr && gpu_api[0] != '\0') {
      g_procs.set_option_string(c, "gpu-api", gpu_api);
    }
    g_procs.set_option_string(c, "hwdec", HwdecValueForMode(hwdec_mode_));
    g_procs.set_option_string(c, "idle", "yes");
    g_procs.set_option_string(c, "keep-open", "no");
    g_procs.set_option_string(c, "keepaspect", "yes");
    g_procs.set_option_string(c, "input-default-bindings", "no");
    g_procs.set_option_string(c, "input-vo-keyboard", "no");
    g_procs.set_option_string(c, "input-cursor", "no");
    g_procs.set_option_string(c, "osc", "no");
    g_procs.set_option_string(c, "osd-level", "0");
    g_procs.set_option_string(c, "background", "#000000");
    g_procs.set_option_string(c, "audio-client-name", "KimBoxTV");
    g_procs.set_option_string(c, "audio-pitch-correction", "no");
    g_procs.set_option_string(c, "sub-auto", "fuzzy");
    g_procs.set_option_string(c, "cache", "yes");
    g_procs.set_option_string(c, "cache-on-disk", "yes");
    g_procs.set_option_string(c, "cache-pause-wait", "1");
    g_procs.set_option_string(c, "hr-seek", "yes");
    g_procs.set_option_string(c, "hr-seek-framedrop", "no");
    g_procs.set_option_string(c, "network-timeout", "60");
    g_procs.set_option_string(
        c, "demuxer-lavf-o",
        "seg_max_retry=5,strict=experimental,allowed_extensions=ALL,"
        "protocol_whitelist=[udp,rtp,tcp,tls,data,file,http,https,crypto,"
        "httpproxy]");
    g_procs.request_log_messages(c, "info");

    if (g_procs.initialize(c) < 0) {
      g_procs.terminate_destroy(c);
      return nullptr;
    }
    return c;
  };

  ctx_ = tryInit("gpu", "d3d11");
  {
    std::lock_guard<std::mutex> ml(meta_mu_);
    render_backend_ = ctx_ ? "native_d3d11" : "native_gpu";
  }
  if (!ctx_) {
    ctx_ = tryInit("gpu", "auto");
    if (ctx_) {
      std::lock_guard<std::mutex> ml(meta_mu_);
      render_backend_ = "native_gpu";
    }
  }
  if (!ctx_) {
    ctx_ = tryInit("direct3d", "");
    if (ctx_) {
      std::lock_guard<std::mutex> ml(meta_mu_);
      render_backend_ = "native_d3d";
    }
  }
  if (!ctx_) return false;
  ApplyAspectLocked();

  stop_events_.store(false);
  event_thread_ = std::thread(&NativeMpvHost::EventLoop, this);
  return true;
}

void NativeMpvHost::DestroyMpvInstance() {
  stop_events_.store(true);
  {
    std::lock_guard<std::mutex> lock(mpv_mu_);
    if (ctx_ && g_procs.wakeup) {
      g_procs.wakeup(ctx_);
    }
  }
  if (event_thread_.joinable()) {
    event_thread_.join();
  }
  std::lock_guard<std::mutex> lock(mpv_mu_);
  if (ctx_ && g_procs.terminate_destroy) {
    g_procs.terminate_destroy(ctx_);
    ctx_ = nullptr;
  }
  playback_started_.store(false);
  video_ready_.store(false);
  eof_reached_.store(false);
}

bool NativeMpvHost::HasVideoOutput() {
  std::lock_guard<std::mutex> lock(mpv_mu_);
  if (!ctx_) return false;
  int64_t w = 0;
  int64_t h = 0;
  GetPropInt64("width", &w);
  GetPropInt64("height", &h);
  return w > 0 && h > 0;
}

void NativeMpvHost::RevealHostViewportIfReady() {
  if (!host_hwnd_ || !visible_ || !video_ready_.load()) return;
  const int w = std::max(1, viewport_w_);
  const int h = std::max(1, viewport_h_);
  if (mpv_hwnd_) {
    RECT crc{};
    ::GetClientRect(mpv_hwnd_, &crc);
    if ((crc.right - crc.left) != w || (crc.bottom - crc.top) != h) {
      ::MoveWindow(mpv_hwnd_, 0, 0, w, h, FALSE);
    }
  }
  ::SetWindowPos(host_hwnd_, HWND_TOP, viewport_x_, viewport_y_, w, h,
                 SWP_NOACTIVATE | SWP_SHOWWINDOW);
  if (hide_cursor_) {
    POINT pt{};
    if (::GetCursorPos(&pt) && ::WindowFromPoint(pt) == host_hwnd_) {
      ::SetCursor(nullptr);
    }
  }
}

void NativeMpvHost::EventLoop() {
  while (!stop_events_.load()) {
    mpv_handle* c = nullptr;
    {
      std::lock_guard<std::mutex> lock(mpv_mu_);
      c = ctx_;
    }
    if (!c || !g_procs.wait_event) break;
    MpvEvent* ev = g_procs.wait_event(c, 0.25);
    if (!ev || stop_events_.load()) break;
    if (ev->event_id == kMpvEventNone) continue;

    if (ev->event_id == kMpvEventLogMessage && ev->data) {
      const auto* msg = static_cast<const MpvEventLogMessage*>(ev->data);
      if (msg->text && msg->prefix &&
          (std::strcmp(msg->prefix, "vo/gpu") == 0 ||
           std::strcmp(msg->prefix, "vo/gpu/d3d11") == 0 ||
           std::strcmp(msg->prefix, "vo/gpu/opengl") == 0)) {
        if (std::strstr(msg->text, "d3d11") != nullptr ||
            std::strcmp(msg->prefix, "vo/gpu/d3d11") == 0) {
          std::lock_guard<std::mutex> ml(meta_mu_);
          render_backend_ = "native_d3d11";
        } else if (std::strstr(msg->text, "opengl") != nullptr ||
                   std::strcmp(msg->prefix, "vo/gpu/opengl") == 0) {
          std::lock_guard<std::mutex> ml(meta_mu_);
          render_backend_ = "native_gl";
        }
      }
      if (!video_ready_.load() && playback_started_.load() && msg->prefix &&
          std::strcmp(msg->prefix, "cplayer") == 0 && msg->text &&
          std::strstr(msg->text, "first video frame after restart shown") !=
              nullptr) {
        const uint64_t gen = media_gen_.load();
        if (!video_ready_.exchange(true)) {
          if (g_procs.request_log_messages) {
            g_procs.request_log_messages(c, "info");
          }
          if (host_hwnd_) {
            ::PostMessageW(host_hwnd_, kWmVideoReady, 0,
                           static_cast<LPARAM>(gen));
          }
        }
      }
    } else if (ev->event_id == kMpvEventStartFile) {
      expecting_start_file_.store(false);
      eof_reached_.store(false);
    } else if (ev->event_id == kMpvEventPlaybackRestart) {
      if (!video_ready_.load() && playback_started_.load() && host_hwnd_) {
        const uint64_t gen = media_gen_.load();
        ::PostMessageW(host_hwnd_, kWmPlaybackRestart, 0,
                       static_cast<LPARAM>(gen));
      }
    } else if (ev->event_id == kMpvEventEndFile && ev->data) {
      const auto* ef = static_cast<const MpvEventEndFile*>(ev->data);
      if ((ef->reason == 0 /* EOF */ || ef->reason == 4 /* ERROR */) &&
          !expecting_start_file_.load() && playback_started_.load()) {
        const uint64_t gen = media_gen_.load();
        eof_reached_.store(true);
        if (host_hwnd_) {
          ::PostMessageW(host_hwnd_, kWmMpvEnded,
                         static_cast<WPARAM>(ef->reason),
                         static_cast<LPARAM>(gen));
        }
      }
    }
  }
}

LRESULT CALLBACK NativeMpvHost::HostWndProc(HWND hwnd,
                                            UINT msg,
                                            WPARAM wp,
                                            LPARAM lp) {
  if (msg == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lp);
    auto* self = static_cast<NativeMpvHost*>(cs->lpCreateParams);
    ::SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    return TRUE;
  }
  auto* self = reinterpret_cast<NativeMpvHost*>(
      ::GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (self) {
    return self->HandleHostMessage(hwnd, msg, wp, lp);
  }
  return ::DefWindowProcW(hwnd, msg, wp, lp);
}

LRESULT CALLBACK NativeMpvHost::SurfaceWndProc(HWND hwnd,
                                                UINT msg,
                                                WPARAM wp,
                                                LPARAM lp) {
  switch (msg) {
    case WM_ERASEBKGND: {
      HDC hdc = reinterpret_cast<HDC>(wp);
      if (hdc) {
        RECT rc{};
        ::GetClientRect(hwnd, &rc);
        ::FillRect(hdc, &rc, static_cast<HBRUSH>(::GetStockObject(BLACK_BRUSH)));
      }
      return 1;
    }
    case WM_PAINT: {
      PAINTSTRUCT ps{};
      HDC hdc = ::BeginPaint(hwnd, &ps);
      if (hdc) {
        ::FillRect(hdc, &ps.rcPaint,
                   static_cast<HBRUSH>(::GetStockObject(BLACK_BRUSH)));
      }
      ::EndPaint(hwnd, &ps);
      return 0;
    }
  }
  return ::DefWindowProcW(hwnd, msg, wp, lp);
}

LRESULT NativeMpvHost::HandleHostMessage(HWND hwnd,
                                           UINT msg,
                                           WPARAM wp,
                                           LPARAM lp) {
  switch (msg) {
    case WM_ERASEBKGND: {
      HDC hdc = reinterpret_cast<HDC>(wp);
      if (hdc) {
        RECT rc{};
        ::GetClientRect(hwnd, &rc);
        ::FillRect(hdc, &rc, static_cast<HBRUSH>(::GetStockObject(BLACK_BRUSH)));
      }
      return 1;
    }
    case WM_PAINT: {
      PAINTSTRUCT ps{};
      HDC hdc = ::BeginPaint(hwnd, &ps);
      if (hdc) {
        ::FillRect(hdc, &ps.rcPaint,
                   static_cast<HBRUSH>(::GetStockObject(BLACK_BRUSH)));
      }
      ::EndPaint(hwnd, &ps);
      return 0;
    }
    case WM_CTLCOLORSTATIC: {
      return reinterpret_cast<LRESULT>(::GetStockObject(BLACK_BRUSH));
    }
    case WM_SIZE: {
      const int w = LOWORD(lp);
      const int h = HIWORD(lp);
      if (mpv_hwnd_ && w > 0 && h > 0) {
        ::MoveWindow(mpv_hwnd_, 0, 0, w, h, FALSE);
      }
      return 0;
    }
    case WM_SETCURSOR: {
      if (LOWORD(lp) == HTCLIENT) {
        ::SetCursor(hide_cursor_ ? nullptr : ::LoadCursorW(nullptr, IDC_ARROW));
        return TRUE;
      }
      break;
    }
    case WM_LBUTTONDOWN: {
      if (menu_visible_) {
        HideMenu(true);
        suppress_next_lbutton_up_ = true;
        if (flutter_hwnd_) ::SetFocus(flutter_hwnd_);
        return 0;
      }
      suppress_next_lbutton_up_ = false;
      if (!visible_ || !playback_started_.load()) return 0;
      if (flutter_hwnd_) ::SetFocus(flutter_hwnd_);
      return 0;
    }
    case WM_RBUTTONDOWN: {
      if (menu_visible_) {
        HideMenu(true);
        return 0;
      }
      break;
    }
    case WM_LBUTTONUP: {
      if (suppress_next_lbutton_up_) {
        suppress_next_lbutton_up_ = false;
        ::KillTimer(hwnd, kTapTimerId);
        return 0;
      }
      if (!visible_ || !playback_started_.load()) {
        ::KillTimer(hwnd, kTapTimerId);
        return 0;
      }
      if (flutter_hwnd_) ::SetFocus(flutter_hwnd_);
      UINT delay = ::GetDoubleClickTime();
      if (delay > 260) delay = 260;
      ::SetTimer(hwnd, kTapTimerId, delay, nullptr);
      return 0;
    }
    case WM_LBUTTONDBLCLK: {
      if (menu_visible_) {
        HideMenu(true);
        suppress_next_lbutton_up_ = true;
        if (flutter_hwnd_) ::SetFocus(flutter_hwnd_);
        return 0;
      }
      suppress_next_lbutton_up_ = true;
      ::KillTimer(hwnd, kTapTimerId);
      if (!visible_ || !playback_started_.load()) return 0;
      if (flutter_hwnd_) ::SetFocus(flutter_hwnd_);
      if (channel_) {
        channel_->InvokeMethod("onDoubleTap", nullptr);
      }
      return 0;
    }
    case WM_TIMER: {
      if (wp == kTapTimerId) {
        ::KillTimer(hwnd, kTapTimerId);
        if (visible_ && playback_started_.load() && channel_) {
          channel_->InvokeMethod("onTap", nullptr);
        }
        return 0;
      }
      if (wp == kVideoReadyFallbackTimerId) {
        ::KillTimer(hwnd, kVideoReadyFallbackTimerId);
        if (playback_started_.load() && !video_ready_.load() &&
            HasVideoOutput()) {
          video_ready_.store(true);
          {
            std::lock_guard<std::mutex> lock(mpv_mu_);
            if (ctx_ && g_procs.request_log_messages) {
              g_procs.request_log_messages(ctx_, "info");
            }
          }
          RevealHostViewportIfReady();
          if (channel_) {
            channel_->InvokeMethod("onVideoReady", nullptr);
          }
        }
        return 0;
      }
      break;
    }
    case kWmPlaybackRestart: {
      if (static_cast<uint64_t>(lp) == media_gen_.load() &&
          playback_started_.load() && !video_ready_.load()) {
        ::SetTimer(hwnd, kVideoReadyFallbackTimerId, 300, nullptr);
      }
      return 0;
    }
    case kWmVideoReady: {
      ::KillTimer(hwnd, kVideoReadyFallbackTimerId);
      if (static_cast<uint64_t>(lp) == media_gen_.load() &&
          playback_started_.load()) {
        RevealHostViewportIfReady();
        if (channel_) {
          channel_->InvokeMethod("onVideoReady", nullptr);
        }
      }
      return 0;
    }
    case WM_MOUSEMOVE: {
      if (!visible_ || !playback_started_.load()) return 0;
      POINT pt{static_cast<short>(LOWORD(lp)), static_cast<short>(HIWORD(lp))};
      if (pt.x != last_mouse_pt_.x || pt.y != last_mouse_pt_.y) {
        last_mouse_pt_ = pt;
        const ULONGLONG now = ::GetTickCount64();
        if (now - last_move_tick_ >= 60) {
          last_move_tick_ = now;
          if (channel_) {
            channel_->InvokeMethod("onMouseMove", nullptr);
          }
        }
      }
      return 0;
    }
    case kWmMpvEnded: {
      if (channel_ && playback_started_.load() &&
          static_cast<uint64_t>(lp) == media_gen_.load()) {
        channel_->InvokeMethod(
            "onEndFile",
            std::make_unique<flutter::EncodableValue>(static_cast<int>(wp)));
      }
      return 0;
    }
  }
  return ::DefWindowProcW(hwnd, msg, wp, lp);
}

void NativeMpvHost::SetViewport(int x,
                                int y,
                                int w,
                                int h,
                                bool visible,
                                bool hide_cursor) {
  if (!EnsureWindowCreated()) return;
  hide_cursor_ = hide_cursor;
  if (!visible) suppress_next_lbutton_up_ = false;
  if (w < 1) w = 1;
  if (h < 1) h = 1;
  viewport_x_ = x;
  viewport_y_ = y;
  viewport_w_ = w;
  viewport_h_ = h;
  visible_ = visible;

  if (visible) {
    if (video_ready_.load()) {
      RevealHostViewportIfReady();
    } else {
      if (mpv_hwnd_) {
        ::MoveWindow(mpv_hwnd_, 0, 0, w, h, TRUE);
      }
      UINT flags = SWP_NOACTIVATE | SWP_NOZORDER;
      if (::IsWindowVisible(host_hwnd_)) {
        flags |= SWP_HIDEWINDOW;
      }
      ::SetWindowPos(host_hwnd_, nullptr, x, y, w, h, flags);
    }
  } else {
    HideTooltip();
    HideMenu(true);
    if (host_hwnd_) {
      ::KillTimer(host_hwnd_, kTapTimerId);
      ::ShowWindow(host_hwnd_, SW_HIDE);
    }
  }
}

bool NativeMpvHost::OpenMedia(const std::string& url,
                              const std::string& title,
                              double start_sec,
                              int cache_secs,
                              const std::vector<std::string>& headers,
                              const std::string& hwdec_mode,
                              bool has_http_proxy,
                              const std::string& http_proxy) {
  hwdec_mode_ = hwdec_mode.empty() ? "auto" : hwdec_mode;
  if (!EnsureMpvCreated()) return false;

  std::lock_guard<std::mutex> lock(mpv_mu_);
  if (!ctx_) return false;

  g_procs.set_property_string(ctx_, "hwdec", HwdecValueForMode(hwdec_mode_));
  g_procs.set_option_string(ctx_, "force-media-title",
                            title.empty() ? "" : title.c_str());

  const int secs = std::clamp(cache_secs, 5, 600);
  char secs_buf[32];
  std::snprintf(secs_buf, sizeof(secs_buf), "%d", secs);
  g_procs.set_property_string(ctx_, "cache", "yes");
  g_procs.set_property_string(ctx_, "cache-secs", secs_buf);
  const int64_t max_bytes = std::clamp<int64_t>(
      static_cast<int64_t>(secs * 0.75 * 1024 * 1024), 64LL * 1024 * 1024,
      512LL * 1024 * 1024);
  char bytes_buf[32];
  std::snprintf(bytes_buf, sizeof(bytes_buf), "%lld",
                static_cast<long long>(max_bytes));
  g_procs.set_property_string(ctx_, "demuxer-max-bytes", bytes_buf);
  std::snprintf(bytes_buf, sizeof(bytes_buf), "%lld",
                static_cast<long long>(max_bytes / 2));
  g_procs.set_property_string(ctx_, "demuxer-max-back-bytes", bytes_buf);
  g_procs.set_option_string(ctx_, "http-proxy",
                            has_http_proxy ? http_proxy.c_str() : "");

  // Set custom HTTP headers using MPV_FORMAT_NODE_ARRAY to safely preserve commas/colons.
  if (headers.empty()) {
    g_procs.set_property_string(ctx_, "http-header-fields", "");
  } else {
    std::vector<MpvNode> nodes(headers.size());
    for (size_t i = 0; i < headers.size(); ++i) {
      nodes[i].format = kMpvFormatString;
      nodes[i].u.string = const_cast<char*>(headers[i].c_str());
    }
    MpvNodeList list{};
    list.num = static_cast<int>(nodes.size());
    list.values = nodes.data();
    list.keys = nullptr;
    MpvNode root{};
    root.format = kMpvFormatNodeArray;
    root.u.list = &list;
    g_procs.set_property(ctx_, "http-header-fields", kMpvFormatNodeArray, &root);
  }

  int pause_flag = 0;
  g_procs.set_property(ctx_, "pause", kMpvFormatFlag, &pause_flag);

  media_gen_.fetch_add(1);
  expecting_start_file_.store(true);
  eof_reached_.store(false);
  video_ready_.store(false);
  playback_started_.store(true);
  if (host_hwnd_) {
    ::KillTimer(host_hwnd_, kVideoReadyFallbackTimerId);
    ::ShowWindow(host_hwnd_, SW_HIDE);
  }
  if (g_procs.request_log_messages) {
    g_procs.request_log_messages(ctx_, "v");
  }

  int cmd_rc = -1;
  if (start_sec > 0.5) {
    char opt_buf[64];
    std::snprintf(opt_buf, sizeof(opt_buf), "start=+%.3f",
                  std::clamp(start_sec, 0.0, 864000.0));
    const char* cmd[] = {"loadfile", url.c_str(), "replace", opt_buf, nullptr};
    cmd_rc = g_procs.command(ctx_, cmd);
  } else {
    const char* cmd[] = {"loadfile", url.c_str(), "replace", nullptr};
    cmd_rc = g_procs.command(ctx_, cmd);
  }
  if (cmd_rc < 0) {
    expecting_start_file_.store(false);
    playback_started_.store(false);
    return false;
  }
  return true;
}

void NativeMpvHost::ApplyHwdec(const std::string& mode) {
  hwdec_mode_ = mode.empty() ? "auto" : mode;
  std::lock_guard<std::mutex> lock(mpv_mu_);
  if (ctx_) {
    g_procs.set_property_string(ctx_, "hwdec", HwdecValueForMode(hwdec_mode_));
  }
}

void NativeMpvHost::StopPlayback() {
  HideTooltip();
  HideMenu(true);
  {
    std::lock_guard<std::mutex> lock(mpv_mu_);
    media_gen_.fetch_add(1);
    expecting_start_file_.store(false);
    playback_started_.store(false);
    video_ready_.store(false);
    eof_reached_.store(false);
    if (ctx_) {
      const char* cmd[] = {"stop", nullptr};
      g_procs.command(ctx_, cmd);
    }
  }
  visible_ = false;
  HideControls(true);
  if (host_hwnd_) {
    ::KillTimer(host_hwnd_, kTapTimerId);
    ::KillTimer(host_hwnd_, kVideoReadyFallbackTimerId);
    ::ShowWindow(host_hwnd_, SW_HIDE);
  }
}

void NativeMpvHost::HideControls(bool clear_layout) {
  if (clear_layout) {
    controls_layout_.visible = false;
  }
  if (controls_overlay_) {
    controls_overlay_->Hide();
  }
}

void NativeMpvHost::RestoreControlsIfVisible() {
  if (!controls_layout_.visible || controls_layout_.width <= 2 ||
      controls_layout_.height <= 2) {
    return;
  }
  if (EnsureControlsOverlay()) {
    controls_overlay_->SetLayout(controls_layout_);
    controls_overlay_->SetState(controls_state_);
    SyncZOrder(modal_scrim_hwnd_);
  }
}

void NativeMpvHost::UpdateControlsPosition() {
  if (controls_overlay_) {
    controls_overlay_->UpdatePosition();
  }
}

void NativeMpvHost::SetModalScrimHwnd(HWND scrim_hwnd) {
  modal_scrim_hwnd_ = scrim_hwnd;
}

void NativeMpvHost::SyncZOrder(HWND modal_scrim_hwnd) {
  modal_scrim_hwnd_ = modal_scrim_hwnd;
  if (controls_overlay_) {
    controls_overlay_->SyncZOrder(modal_scrim_hwnd_);
  }
  HWND insert_after =
      (modal_scrim_hwnd_ && ::IsWindowVisible(modal_scrim_hwnd_))
          ? modal_scrim_hwnd_
          : HWND_TOP;
  if (menu_visible_ && menu_hwnd_) {
    ::SetWindowPos(menu_hwnd_, insert_after, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  }
  if (tooltip_hwnd_ && ::IsWindowVisible(tooltip_hwnd_)) {
    ::SetWindowPos(tooltip_hwnd_, insert_after, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  }
}

void NativeMpvHost::NotifyControlAction(const std::string& action, double value) {
  if (!channel_) return;
  flutter::EncodableMap m;
  m[flutter::EncodableValue("action")] = flutter::EncodableValue(action);
  m[flutter::EncodableValue("value")] = flutter::EncodableValue(value);
  channel_->InvokeMethod(
      "onControlAction",
      std::make_unique<flutter::EncodableValue>(std::move(m)));
}

bool NativeMpvHost::EnsureControlsOverlay() {
  if (controls_overlay_) return true;
  if (!parent_hwnd_) return false;
  NativeControlsOverlay::Callbacks cb;
  cb.on_action = [this](const std::string& action, double value) {
    NotifyControlAction(action, value);
  };
  cb.on_seek = [this](double seconds) {
    SeekAbsolute(seconds);
    controls_state_.position = seconds;
    if (controls_overlay_) controls_overlay_->SetState(controls_state_);
    NotifyControlAction("seek", seconds);
  };
  cb.on_volume = [this](double volume) {
    SetVolume(volume);
    controls_state_.volume = volume;
    if (volume > 0.1 && controls_state_.muted) {
      SetMute(false);
      controls_state_.muted = false;
    }
    if (controls_overlay_) controls_overlay_->SetState(controls_state_);
    NotifyControlAction("volume", volume);
  };
  cb.on_toggle_pause = [this]() {
    TogglePause();
    controls_state_.paused = !controls_state_.paused;
    if (controls_overlay_) controls_overlay_->SetState(controls_state_);
    NotifyControlAction("togglePause", controls_state_.paused ? 1.0 : 0.0);
  };
  cb.on_open_speed_menu = [this](const RECT& anchor_rc, double dpr) {
    static constexpr double kRates[] = {0.5, 0.75, 1.0, 1.25, 1.5, 2.0};
    static constexpr const char* kLabels[] = {"0.5x", "0.75x", "1.0x",
                                              "1.25x", "1.5x", "2.0x"};
    int best = 2;
    double best_diff = 999.0;
    for (int i = 0; i < 6; ++i) {
      const double d = std::abs(kRates[i] - controls_state_.speed);
      if (d < best_diff) {
        best_diff = d;
        best = i;
      }
    }
    std::vector<NativeMenuItem> items;
    items.reserve(6);
    for (int i = 0; i < 6; ++i) {
      NativeMenuItem mi;
      mi.label = kLabels[i];
      mi.enabled = true;
      mi.selected = (i == best);
      items.push_back(std::move(mi));
    }
    controls_menu_kind_ = ControlsMenuKind::kSpeed;
    ShowMenu(std::move(items), anchor_rc.left, anchor_rc.top,
             anchor_rc.right - anchor_rc.left, anchor_rc.bottom - anchor_rc.top,
             dpr, 96.0);
    if (controls_overlay_) controls_overlay_->SetState(controls_state_);
  };
  cb.on_open_aspect_menu = [this](const RECT& anchor_rc, double dpr) {
    static constexpr const char* kKeys[] = {"fit", "fill", "crop", "16:9", "4:3"};
    static constexpr const char* kLabels[] = {"适应", "填充", "裁剪", "16:9", "4:3"};
    std::string cur = controls_state_.aspect_mode;
    if (cur.empty()) cur = "fit";
    std::vector<NativeMenuItem> items;
    items.reserve(5);
    for (int i = 0; i < 5; ++i) {
      NativeMenuItem mi;
      mi.label = kLabels[i];
      mi.enabled = true;
      mi.selected = (cur == kKeys[i]);
      items.push_back(std::move(mi));
    }
    controls_menu_kind_ = ControlsMenuKind::kAspect;
    ShowMenu(std::move(items), anchor_rc.left, anchor_rc.top,
             anchor_rc.right - anchor_rc.left, anchor_rc.bottom - anchor_rc.top,
             dpr, 96.0);
    if (controls_overlay_) controls_overlay_->SetState(controls_state_);
  };
  cb.on_show_tooltip = [this](const std::string& text, const RECT& anchor_rc,
                              double dpr) {
    ShowTooltip(text, anchor_rc.left, anchor_rc.top,
                anchor_rc.right - anchor_rc.left,
                anchor_rc.bottom - anchor_rc.top, dpr);
  };
  cb.on_hide_tooltip = [this]() { HideTooltip(); };
  cb.on_hide_menu = [this]() { HideMenu(true); };
  cb.is_menu_visible = [this]() { return menu_visible_; };
  cb.on_mouse_activity = [this]() {
    const ULONGLONG now = ::GetTickCount64();
    if (now - last_move_tick_ >= 80 && channel_) {
      last_move_tick_ = now;
      channel_->InvokeMethod("onMouseMove", nullptr);
    }
  };
  HWND coord = flutter_hwnd_ ? flutter_hwnd_ : parent_hwnd_;
  controls_overlay_ = std::make_unique<NativeControlsOverlay>(
      parent_hwnd_, coord, std::move(cb));
  return true;
}

void NativeMpvHost::SetPaused(bool paused) {
  std::lock_guard<std::mutex> lock(mpv_mu_);
  if (!ctx_) return;
  int flag = paused ? 1 : 0;
  g_procs.set_property(ctx_, "pause", kMpvFormatFlag, &flag);
}

void NativeMpvHost::TogglePause() {
  std::lock_guard<std::mutex> lock(mpv_mu_);
  if (!ctx_) return;
  const char* cmd[] = {"cycle", "pause", nullptr};
  g_procs.command(ctx_, cmd);
}

void NativeMpvHost::SeekAbsolute(double seconds) {
  std::lock_guard<std::mutex> lock(mpv_mu_);
  if (!ctx_) return;
  char pos_buf[48];
  std::snprintf(pos_buf, sizeof(pos_buf), "%.3f", std::max(0.0, seconds));
  const char* cmd[] = {"seek", pos_buf, "absolute", nullptr};
  g_procs.command(ctx_, cmd);
}

void NativeMpvHost::SetVolume(double volume) {
  std::lock_guard<std::mutex> lock(mpv_mu_);
  if (!ctx_) return;
  double v = std::clamp(volume, 0.0, 100.0);
  g_procs.set_property(ctx_, "volume", kMpvFormatDouble, &v);
}

void NativeMpvHost::SetMute(bool muted) {
  std::lock_guard<std::mutex> lock(mpv_mu_);
  if (!ctx_) return;
  int flag = muted ? 1 : 0;
  g_procs.set_property(ctx_, "mute", kMpvFormatFlag, &flag);
}

void NativeMpvHost::SetRate(double rate) {
  std::lock_guard<std::mutex> lock(mpv_mu_);
  if (!ctx_) return;
  double r = std::clamp(rate, 0.25, 4.0);
  g_procs.set_property(ctx_, "speed", kMpvFormatDouble, &r);
}

void NativeMpvHost::SetAspectMode(const std::string& mode) {
  std::string norm = "fit";
  if (mode == "fill" || mode == "crop" || mode == "16:9" || mode == "4:3") {
    norm = mode;
  }
  {
    std::lock_guard<std::mutex> lock(mpv_mu_);
    aspect_mode_ = norm;
    ApplyAspectLocked();
  }
  controls_state_.aspect_mode = norm;
  if (controls_overlay_) controls_overlay_->SetState(controls_state_);
}

void NativeMpvHost::ApplyAspectLocked() {
  if (!ctx_) return;
  if (aspect_mode_ == "fill") {
    g_procs.set_property_string(ctx_, "keepaspect", "no");
    g_procs.set_property_string(ctx_, "panscan", "0.0");
    g_procs.set_property_string(ctx_, "video-aspect-override", "-1");
  } else if (aspect_mode_ == "crop") {
    g_procs.set_property_string(ctx_, "keepaspect", "yes");
    g_procs.set_property_string(ctx_, "panscan", "1.0");
    g_procs.set_property_string(ctx_, "video-aspect-override", "-1");
  } else if (aspect_mode_ == "16:9") {
    g_procs.set_property_string(ctx_, "keepaspect", "yes");
    g_procs.set_property_string(ctx_, "panscan", "0.0");
    g_procs.set_property_string(ctx_, "video-aspect-override", "16:9");
  } else if (aspect_mode_ == "4:3") {
    g_procs.set_property_string(ctx_, "keepaspect", "yes");
    g_procs.set_property_string(ctx_, "panscan", "0.0");
    g_procs.set_property_string(ctx_, "video-aspect-override", "4:3");
  } else {
    g_procs.set_property_string(ctx_, "keepaspect", "yes");
    g_procs.set_property_string(ctx_, "panscan", "0.0");
    g_procs.set_property_string(ctx_, "video-aspect-override", "-1");
  }
}

void NativeMpvHost::SetSubTrack(const std::string& id) {
  std::lock_guard<std::mutex> lock(mpv_mu_);
  if (!ctx_) return;
  const char* val = (id.empty() || id == "0") ? "no" : id.c_str();
  g_procs.set_property_string(ctx_, "sid", val);
}

void NativeMpvHost::SetAudioTrack(const std::string& id) {
  std::lock_guard<std::mutex> lock(mpv_mu_);
  if (!ctx_ || id.empty()) return;
  g_procs.set_property_string(ctx_, "aid", id.c_str());
}

void NativeMpvHost::AddExternalSubtitle(const std::string& path) {
  std::lock_guard<std::mutex> lock(mpv_mu_);
  if (!ctx_ || path.empty()) return;
  const char* cmd[] = {"sub-add", path.c_str(), "select", nullptr};
  g_procs.command(ctx_, cmd);
}

void NativeMpvHost::SetOsdOverlay(int id,
                                  const std::string& ass_data,
                                  int res_x,
                                  int res_y) {
  std::lock_guard<std::mutex> lock(mpv_mu_);
  if (!ctx_) return;
  char id_buf[16];
  char rx_buf[16];
  char ry_buf[16];
  std::snprintf(id_buf, sizeof(id_buf), "%d", id);
  if (ass_data.empty()) {
    const char* cmd[] = {"osd-overlay", id_buf, "none", "", "0",
                         "0",           "0",    "no",   "no", nullptr};
    g_procs.command(ctx_, cmd);
    return;
  }
  std::snprintf(rx_buf, sizeof(rx_buf), "%d", res_x > 0 ? res_x : 1280);
  std::snprintf(ry_buf, sizeof(ry_buf), "%d", res_y > 0 ? res_y : 720);
  const char* cmd[] = {"osd-overlay",   id_buf,  "ass-events", ass_data.c_str(),
                       rx_buf,          ry_buf,  "0",          "no",
                       "no",            nullptr};
  g_procs.command(ctx_, cmd);
}

LRESULT CALLBACK NativeMpvHost::TooltipWndProc(HWND hwnd,
                                               UINT msg,
                                               WPARAM wp,
                                               LPARAM lp) {
  switch (msg) {
    case WM_NCHITTEST:
      return HTTRANSPARENT;
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_ERASEBKGND:
      return 1;
  }
  return ::DefWindowProcW(hwnd, msg, wp, lp);
}

bool NativeMpvHost::EnsureTooltipWindow() {
  if (tooltip_hwnd_) return true;
  if (!parent_hwnd_) return false;
  EnsureGdiplusInitialized();

  static bool tooltip_registered = false;
  if (!tooltip_registered) {
    WNDCLASSW wc{};
    wc.lpfnWndProc = NativeMpvHost::TooltipWndProc;
    wc.hInstance = ::GetModuleHandleW(nullptr);
    wc.lpszClassName = kTooltipClassName;
    ::RegisterClassW(&wc);
    tooltip_registered = true;
  }

  tooltip_hwnd_ = ::CreateWindowExW(
      WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TRANSPARENT,
      kTooltipClassName, L"", WS_POPUP, 0, 0, 1, 1, parent_hwnd_, nullptr,
      ::GetModuleHandleW(nullptr), nullptr);
  return tooltip_hwnd_ != nullptr;
}

void NativeMpvHost::HideTooltip() {
  if (tooltip_hwnd_ && ::IsWindowVisible(tooltip_hwnd_)) {
    ::ShowWindow(tooltip_hwnd_, SW_HIDE);
  }
}

void NativeMpvHost::ShowTooltip(const std::string& text,
                                int anchor_x,
                                int anchor_y,
                                int anchor_w,
                                int anchor_h,
                                double dpr) {
  const bool any_visible =
      visible_ || (controls_overlay_ && controls_overlay_->IsVisible());
  if (text.empty() || !any_visible || !EnsureTooltipWindow()) {
    HideTooltip();
    return;
  }

  const std::wstring wtext = Utf8ToWide(text);
  if (wtext.empty()) {
    HideTooltip();
    return;
  }

  HWND coord_hwnd = flutter_hwnd_ ? flutter_hwnd_ : parent_hwnd_;
  RECT client_rc{};
  if (!::GetClientRect(coord_hwnd, &client_rc)) {
    HideTooltip();
    return;
  }
  POINT client_tl{client_rc.left, client_rc.top};
  POINT client_br{client_rc.right, client_rc.bottom};
  ::ClientToScreen(coord_hwnd, &client_tl);
  ::ClientToScreen(coord_hwnd, &client_br);

  POINT anchor_tl{anchor_x, anchor_y};
  POINT anchor_br{anchor_x + std::max(1, anchor_w),
                  anchor_y + std::max(1, anchor_h)};
  ::ClientToScreen(coord_hwnd, &anchor_tl);
  ::ClientToScreen(coord_hwnd, &anchor_br);

  const float scale = static_cast<float>(std::max(1.0, dpr));
  const float font_px = 12.0f * scale;
  const float pad_x = 10.0f * scale;
  const float pad_y = 5.0f * scale;
  const float radius = 6.0f * scale;
  const int gap = static_cast<int>(std::lround(6.0f * scale));
  const int margin = static_cast<int>(std::lround(8.0f * scale));
  const float client_w =
      static_cast<float>(std::max(120L, client_br.x - client_tl.x));
  const float max_text_w =
      std::max(80.0f, client_w - 2.0f * (pad_x + static_cast<float>(margin)));

  std::unique_ptr<Gdiplus::FontFamily> family =
      std::make_unique<Gdiplus::FontFamily>(L"Microsoft YaHei UI");
  if (!family->IsAvailable()) {
    family = std::make_unique<Gdiplus::FontFamily>(L"Microsoft YaHei");
  }
  const Gdiplus::FontFamily* use_family =
      family->IsAvailable() ? family.get()
                            : Gdiplus::FontFamily::GenericSansSerif();
  Gdiplus::Font font(use_family, font_px, Gdiplus::FontStyleRegular,
                     Gdiplus::UnitPixel);

  Gdiplus::StringFormat fmt;
  fmt.SetAlignment(Gdiplus::StringAlignmentCenter);
  fmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
  fmt.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);

  Gdiplus::RectF measured;
  {
    Gdiplus::Bitmap probe(1, 1, PixelFormat32bppPARGB);
    Gdiplus::Graphics mg(&probe);
    mg.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
    mg.MeasureString(wtext.c_str(), static_cast<INT>(wtext.size()), &font,
                     Gdiplus::RectF(0, 0, max_text_w, 1000.0f), &fmt,
                     &measured);
  }

  const int tip_w =
      std::max(24, static_cast<int>(std::ceil(measured.Width + 2.0f * pad_x)) + 2);
  const int tip_h =
      std::max(20, static_cast<int>(std::ceil(measured.Height + 2.0f * pad_y)) + 2);

  HDC screen_dc = ::GetDC(nullptr);
  HDC mem_dc = ::CreateCompatibleDC(screen_dc);
  BITMAPINFO bi{};
  bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bi.bmiHeader.biWidth = tip_w;
  bi.bmiHeader.biHeight = -tip_h;
  bi.bmiHeader.biPlanes = 1;
  bi.bmiHeader.biBitCount = 32;
  bi.bmiHeader.biCompression = BI_RGB;
  void* bits = nullptr;
  HBITMAP dib =
      ::CreateDIBSection(mem_dc, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (!dib || !bits) {
    if (dib) ::DeleteObject(dib);
    ::DeleteDC(mem_dc);
    ::ReleaseDC(nullptr, screen_dc);
    return;
  }
  std::memset(bits, 0, static_cast<size_t>(tip_w) * static_cast<size_t>(tip_h) * 4);
  HGDIOBJ old_bmp = ::SelectObject(mem_dc, dib);

  {
    Gdiplus::Bitmap bmp(tip_w, tip_h, tip_w * 4, PixelFormat32bppPARGB,
                        static_cast<BYTE*>(bits));
    Gdiplus::Graphics g(&bmp);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);

    const float rx = 0.5f;
    const float ry = 0.5f;
    const float rw = static_cast<float>(tip_w) - 1.0f;
    const float rh = static_cast<float>(tip_h) - 1.0f;
    Gdiplus::GraphicsPath path;
    AddRoundedRect(&path, rx, ry, rw, rh, radius);

    Gdiplus::SolidBrush bg(Gdiplus::Color(238, 24, 28, 34));
    Gdiplus::Pen border(Gdiplus::Color(255, 48, 54, 61), 1.0f);
    Gdiplus::SolidBrush fg(Gdiplus::Color(255, 230, 237, 243));

    g.FillPath(&bg, &path);
    g.DrawPath(&border, &path);
    Gdiplus::RectF text_rc(1.0f, 1.0f, static_cast<float>(tip_w) - 2.0f,
                           static_cast<float>(tip_h) - 2.0f);
    g.DrawString(wtext.c_str(), static_cast<INT>(wtext.size()), &font, text_rc,
                 &fmt, &fg);
    g.Flush();
  }

  const int anchor_cx = (anchor_tl.x + anchor_br.x) / 2;
  const int min_x = client_tl.x + margin;
  const int max_x = std::max(min_x, static_cast<int>(client_br.x) - tip_w - margin);
  const int dst_x = std::clamp(anchor_cx - tip_w / 2, min_x, max_x);
  int dst_y = anchor_tl.y - tip_h - gap;
  if (dst_y < client_tl.y + margin) {
    dst_y = std::min(static_cast<int>(client_br.y) - tip_h - margin,
                     static_cast<int>(anchor_br.y) + gap);
  }

  POINT dst_pt{dst_x, dst_y};
  SIZE sz{tip_w, tip_h};
  POINT src_pt{0, 0};
  BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
  ::UpdateLayeredWindow(tooltip_hwnd_, screen_dc, &dst_pt, &sz, mem_dc, &src_pt,
                        0, &blend, ULW_ALPHA);
  HWND insert_after =
      (modal_scrim_hwnd_ && ::IsWindowVisible(modal_scrim_hwnd_))
          ? modal_scrim_hwnd_
          : HWND_TOP;
  ::SetWindowPos(tooltip_hwnd_, insert_after, dst_pt.x, dst_pt.y, sz.cx, sz.cy,
                 SWP_NOACTIVATE | SWP_SHOWWINDOW);

  ::SelectObject(mem_dc, old_bmp);
  ::DeleteObject(dib);
  ::DeleteDC(mem_dc);
  ::ReleaseDC(nullptr, screen_dc);
}

LRESULT CALLBACK NativeMpvHost::MenuWndProc(HWND hwnd,
                                            UINT msg,
                                            WPARAM wp,
                                            LPARAM lp) {
  if (msg == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lp);
    auto* self = static_cast<NativeMpvHost*>(cs->lpCreateParams);
    ::SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    return TRUE;
  }
  auto* self = reinterpret_cast<NativeMpvHost*>(
      ::GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (self) {
    return self->HandleMenuMessage(hwnd, msg, wp, lp);
  }
  return ::DefWindowProcW(hwnd, msg, wp, lp);
}

bool NativeMpvHost::EnsureMenuWindow() {
  if (menu_hwnd_) return true;
  if (!parent_hwnd_) return false;
  EnsureGdiplusInitialized();

  static bool menu_registered = false;
  if (!menu_registered) {
    WNDCLASSW wc{};
    wc.lpfnWndProc = NativeMpvHost::MenuWndProc;
    wc.hInstance = ::GetModuleHandleW(nullptr);
    wc.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
    wc.lpszClassName = kMenuClassName;
    ::RegisterClassW(&wc);
    menu_registered = true;
  }

  menu_hwnd_ = ::CreateWindowExW(
      WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, kMenuClassName, L"",
      WS_POPUP, 0, 0, 1, 1, parent_hwnd_, nullptr, ::GetModuleHandleW(nullptr),
      this);
  return menu_hwnd_ != nullptr;
}

int NativeMpvHost::HitTestMenu(int x, int y) const {
  POINT pt{x, y};
  for (size_t i = 0; i < menu_item_rects_.size(); ++i) {
    if (::PtInRect(&menu_item_rects_[i], pt)) {
      return static_cast<int>(i);
    }
  }
  return -1;
}

void NativeMpvHost::HideMenu(bool notify_dismiss) {
  const bool was_visible = menu_visible_;
  const bool from_controls = controls_menu_kind_ != ControlsMenuKind::kNone;
  menu_visible_ = false;
  controls_menu_kind_ = ControlsMenuKind::kNone;
  menu_hovered_idx_ = -1;
  menu_pressed_idx_ = -1;
  menu_tracking_leave_ = false;
  if (menu_hwnd_ && ::IsWindowVisible(menu_hwnd_)) {
    ::ShowWindow(menu_hwnd_, SW_HIDE);
  }
  if (from_controls && controls_overlay_) {
    controls_overlay_->SetState(controls_state_);
  }
  if (was_visible && notify_dismiss && !from_controls && channel_) {
    channel_->InvokeMethod("onMenuDismissed", nullptr);
  }
}

void NativeMpvHost::RenderMenu() {
  if (!menu_hwnd_ || menu_width_ <= 0 || menu_height_ <= 0 ||
      menu_items_.empty()) {
    return;
  }

  const float scale = static_cast<float>(std::max(1.0, menu_dpr_));
  const float radius = 6.0f * scale;
  const float item_radius = 5.0f * scale;
  const float font_px = 13.0f * scale;
  const float item_pad_x = 10.0f * scale;
  const float border_w = std::max(1.0f, 1.5f * scale);

  std::unique_ptr<Gdiplus::FontFamily> family =
      std::make_unique<Gdiplus::FontFamily>(L"Microsoft YaHei UI");
  if (!family->IsAvailable()) {
    family = std::make_unique<Gdiplus::FontFamily>(L"Microsoft YaHei");
  }
  const Gdiplus::FontFamily* use_family =
      family->IsAvailable() ? family.get()
                            : Gdiplus::FontFamily::GenericSansSerif();
  Gdiplus::Font regular_font(use_family, font_px, Gdiplus::FontStyleRegular,
                             Gdiplus::UnitPixel);
  Gdiplus::Font bold_font(use_family, font_px, Gdiplus::FontStyleBold,
                          Gdiplus::UnitPixel);

  Gdiplus::StringFormat fmt;
  fmt.SetAlignment(Gdiplus::StringAlignmentNear);
  fmt.SetLineAlignment(Gdiplus::StringAlignmentCenter);
  fmt.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
  fmt.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);

  HDC screen_dc = ::GetDC(nullptr);
  HDC mem_dc = ::CreateCompatibleDC(screen_dc);
  BITMAPINFO bi{};
  bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bi.bmiHeader.biWidth = menu_width_;
  bi.bmiHeader.biHeight = -menu_height_;
  bi.bmiHeader.biPlanes = 1;
  bi.bmiHeader.biBitCount = 32;
  bi.bmiHeader.biCompression = BI_RGB;
  void* bits = nullptr;
  HBITMAP dib =
      ::CreateDIBSection(mem_dc, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (!dib || !bits) {
    if (dib) ::DeleteObject(dib);
    ::DeleteDC(mem_dc);
    ::ReleaseDC(nullptr, screen_dc);
    return;
  }
  std::memset(bits, 0,
              static_cast<size_t>(menu_width_) *
                  static_cast<size_t>(menu_height_) * 4);
  HGDIOBJ old_bmp = ::SelectObject(mem_dc, dib);

  {
    Gdiplus::Bitmap bmp(menu_width_, menu_height_, menu_width_ * 4,
                        PixelFormat32bppPARGB, static_cast<BYTE*>(bits));
    Gdiplus::Graphics g(&bmp);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);

    Gdiplus::GraphicsPath card_path;
    AddRoundedRect(&card_path, 0.5f, 0.5f,
                   static_cast<float>(menu_width_) - 1.0f,
                   static_cast<float>(menu_height_) - 1.0f, radius);
    Gdiplus::SolidBrush card_bg(Gdiplus::Color(246, 27, 31, 36));
    Gdiplus::Pen card_border(Gdiplus::Color(255, 44, 50, 57), 1.0f);
    g.FillPath(&card_bg, &card_path);
    g.DrawPath(&card_border, &card_path);

    for (size_t i = 0; i < menu_items_.size() && i < menu_item_rects_.size();
         ++i) {
      const auto& item = menu_items_[i];
      const RECT& rc = menu_item_rects_[i];
      const bool hovered = (static_cast<int>(i) == menu_hovered_idx_) && item.enabled;

      const float ix = static_cast<float>(rc.left);
      const float iy = static_cast<float>(rc.top);
      const float iw = static_cast<float>(rc.right - rc.left);
      const float ih = static_cast<float>(rc.bottom - rc.top);

      if (item.selected || hovered) {
        Gdiplus::GraphicsPath item_path;
        AddRoundedRect(&item_path, ix + 0.5f, iy + 0.5f, iw - 1.0f, ih - 1.0f,
                       item_radius);
        if (item.selected) {
          Gdiplus::SolidBrush sel_bg(Gdiplus::Color(255, 229, 9, 20));
          g.FillPath(&sel_bg, &item_path);
        } else {
          Gdiplus::SolidBrush hover_bg(Gdiplus::Color(22, 255, 255, 255));
          g.FillPath(&hover_bg, &item_path);
        }
        if (hovered) {
          Gdiplus::Pen hover_border(Gdiplus::Color(255, 255, 255, 255), border_w);
          g.DrawPath(&hover_border, &item_path);
        }
      }

      const std::wstring wlabel = Utf8ToWide(item.label);
      const Gdiplus::Color text_color = !item.enabled
          ? Gdiplus::Color(255, 122, 135, 148)
          : ((item.selected || hovered)
                 ? Gdiplus::Color(255, 255, 255, 255)
                 : Gdiplus::Color(255, 230, 237, 243));
      Gdiplus::SolidBrush fg(text_color);
      Gdiplus::RectF text_rc(ix + item_pad_x, iy,
                             std::max(10.0f, iw - 2.0f * item_pad_x), ih);
      g.DrawString(wlabel.c_str(), static_cast<INT>(wlabel.size()),
                   item.selected ? &bold_font : &regular_font, text_rc, &fmt,
                   &fg);
    }
    g.Flush();
  }

  POINT src_pt{0, 0};
  SIZE sz{menu_width_, menu_height_};
  BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
  ::UpdateLayeredWindow(menu_hwnd_, screen_dc, nullptr, &sz, mem_dc, &src_pt, 0,
                        &blend, ULW_ALPHA);

  ::SelectObject(mem_dc, old_bmp);
  ::DeleteObject(dib);
  ::DeleteDC(mem_dc);
  ::ReleaseDC(nullptr, screen_dc);
}

bool NativeMpvHost::ShowMenu(std::vector<NativeMenuItem> items,
                             int anchor_x,
                             int anchor_y,
                             int anchor_w,
                             int anchor_h,
                             double dpr,
                             double min_width) {
  const bool any_visible =
      visible_ || (controls_overlay_ && controls_overlay_->IsVisible());
  if (items.empty() || !any_visible || !EnsureMenuWindow()) {
    HideMenu(false);
    return false;
  }

  HideTooltip();

  HWND coord_hwnd = flutter_hwnd_ ? flutter_hwnd_ : parent_hwnd_;
  RECT client_rc{};
  if (!::GetClientRect(coord_hwnd, &client_rc)) {
    HideMenu(false);
    return false;
  }
  POINT client_tl{client_rc.left, client_rc.top};
  POINT client_br{client_rc.right, client_rc.bottom};
  ::ClientToScreen(coord_hwnd, &client_tl);
  ::ClientToScreen(coord_hwnd, &client_br);

  POINT anchor_tl{anchor_x, anchor_y};
  POINT anchor_br{anchor_x + std::max(1, anchor_w),
                  anchor_y + std::max(1, anchor_h)};
  ::ClientToScreen(coord_hwnd, &anchor_tl);
  ::ClientToScreen(coord_hwnd, &anchor_br);

  const float scale = static_cast<float>(std::max(1.0, dpr));
  const float outer_pad = 6.0f * scale;
  const float row_h = 30.0f * scale;
  const float row_gap = 2.0f * scale;
  const float item_pad_x = 10.0f * scale;
  const float font_px = 13.0f * scale;
  const int gap = static_cast<int>(std::lround(6.0f * scale));
  const int margin = static_cast<int>(std::lround(8.0f * scale));

  std::unique_ptr<Gdiplus::FontFamily> family =
      std::make_unique<Gdiplus::FontFamily>(L"Microsoft YaHei UI");
  if (!family->IsAvailable()) {
    family = std::make_unique<Gdiplus::FontFamily>(L"Microsoft YaHei");
  }
  const Gdiplus::FontFamily* use_family =
      family->IsAvailable() ? family.get()
                            : Gdiplus::FontFamily::GenericSansSerif();
  Gdiplus::Font bold_font(use_family, font_px, Gdiplus::FontStyleBold,
                          Gdiplus::UnitPixel);
  Gdiplus::StringFormat fmt;
  fmt.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);

  float max_label_w = 0.0f;
  {
    Gdiplus::Bitmap probe(1, 1, PixelFormat32bppPARGB);
    Gdiplus::Graphics mg(&probe);
    mg.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
    for (const auto& item : items) {
      const std::wstring wlabel = Utf8ToWide(item.label);
      Gdiplus::RectF measured;
      mg.MeasureString(wlabel.c_str(), static_cast<INT>(wlabel.size()),
                       &bold_font, Gdiplus::PointF(0, 0), &fmt, &measured);
      if (measured.Width > max_label_w) {
        max_label_w = measured.Width;
      }
    }
  }

  const float requested_min_w =
      std::max(static_cast<float>(anchor_br.x - anchor_tl.x),
               static_cast<float>(min_width) * scale);
  const float content_w = std::max(
      std::max(72.0f * scale, requested_min_w - 2.0f * outer_pad),
      max_label_w + 2.0f * item_pad_x + 8.0f * scale);
  const int max_win_w = std::max(100, static_cast<int>(client_br.x - client_tl.x) - 2 * margin);
  const int menu_w = std::min(
      max_win_w,
      static_cast<int>(std::ceil(content_w + 2.0f * outer_pad)) + 2);
  const int row_h_px = std::max(24, static_cast<int>(std::lround(row_h)));
  const int row_gap_px = std::max(1, static_cast<int>(std::lround(row_gap)));
  const int pad_px = std::max(4, static_cast<int>(std::lround(outer_pad)));
  const int menu_h =
      2 * pad_px + 2 +
      static_cast<int>(items.size()) * row_h_px +
      std::max(0, static_cast<int>(items.size()) - 1) * row_gap_px;

  menu_items_ = std::move(items);
  menu_item_rects_.clear();
  menu_item_rects_.reserve(menu_items_.size());
  for (size_t i = 0; i < menu_items_.size(); ++i) {
    const int top =
        1 + pad_px + static_cast<int>(i) * (row_h_px + row_gap_px);
    RECT rc{1 + pad_px, top, menu_w - 1 - pad_px, top + row_h_px};
    menu_item_rects_.push_back(rc);
  }
  menu_width_ = menu_w;
  menu_height_ = menu_h;
  menu_dpr_ = dpr;
  menu_hovered_idx_ = -1;
  menu_pressed_idx_ = -1;
  menu_tracking_leave_ = false;
  menu_visible_ = true;

  const int anchor_cx = (anchor_tl.x + anchor_br.x) / 2;
  const int client_cx = (client_tl.x + client_br.x) / 2;
  const int min_x = client_tl.x + margin;
  const int max_x = std::max(min_x, static_cast<int>(client_br.x) - menu_w - margin);
  const int preferred_x =
      (anchor_cx > client_cx) ? (anchor_br.x - menu_w) : anchor_tl.x;
  const int dst_x = std::clamp(preferred_x, min_x, max_x);
  int dst_y = anchor_tl.y - menu_h - gap;
  if (dst_y < client_tl.y + margin) {
    dst_y = std::min(static_cast<int>(client_br.y) - menu_h - margin,
                     static_cast<int>(anchor_br.y) + gap);
  }

  RenderMenu();
  HWND insert_after =
      (modal_scrim_hwnd_ && ::IsWindowVisible(modal_scrim_hwnd_))
          ? modal_scrim_hwnd_
          : HWND_TOP;
  ::SetWindowPos(menu_hwnd_, insert_after, dst_x, dst_y, menu_w, menu_h,
                 SWP_NOACTIVATE | SWP_SHOWWINDOW);
  return true;
}

LRESULT NativeMpvHost::HandleMenuMessage(HWND hwnd,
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
        const bool hand = menu_hovered_idx_ >= 0 &&
                          menu_hovered_idx_ < static_cast<int>(menu_items_.size()) &&
                          menu_items_[menu_hovered_idx_].enabled;
        ::SetCursor(::LoadCursorW(nullptr, hand ? IDC_HAND : IDC_ARROW));
        return TRUE;
      }
      break;
    }
    case WM_MOUSEMOVE: {
      if (!menu_tracking_leave_) {
        TRACKMOUSEEVENT tme{};
        tme.cbSize = sizeof(tme);
        tme.dwFlags = TME_LEAVE;
        tme.hwndTrack = hwnd;
        ::TrackMouseEvent(&tme);
        menu_tracking_leave_ = true;
      }
      const int x = static_cast<int>(static_cast<short>(LOWORD(lp)));
      const int y = static_cast<int>(static_cast<short>(HIWORD(lp)));
      const int next_hover = HitTestMenu(x, y);
      if (next_hover != menu_hovered_idx_) {
        menu_hovered_idx_ = next_hover;
        RenderMenu();
      }
      return 0;
    }
    case WM_MOUSELEAVE: {
      menu_tracking_leave_ = false;
      if (menu_hovered_idx_ != -1 || menu_pressed_idx_ != -1) {
        menu_hovered_idx_ = -1;
        menu_pressed_idx_ = -1;
        RenderMenu();
      }
      return 0;
    }
    case WM_LBUTTONDOWN: {
      const int x = static_cast<int>(static_cast<short>(LOWORD(lp)));
      const int y = static_cast<int>(static_cast<short>(HIWORD(lp)));
      menu_pressed_idx_ = HitTestMenu(x, y);
      return 0;
    }
    case WM_LBUTTONUP: {
      const int x = static_cast<int>(static_cast<short>(LOWORD(lp)));
      const int y = static_cast<int>(static_cast<short>(HIWORD(lp)));
      const int idx = HitTestMenu(x, y);
      const int pressed = menu_pressed_idx_;
      menu_pressed_idx_ = -1;
      if (idx >= 0 && idx == pressed &&
          idx < static_cast<int>(menu_items_.size()) &&
          menu_items_[idx].enabled) {
        const ControlsMenuKind menu_kind = controls_menu_kind_;
        HideMenu(false);
        if (menu_kind == ControlsMenuKind::kSpeed) {
          static constexpr double kRates[] = {0.5, 0.75, 1.0, 1.25, 1.5, 2.0};
          if (idx >= 0 && idx < 6) {
            const double rate = kRates[idx];
            SetRate(rate);
            controls_state_.speed = rate;
            if (controls_overlay_) controls_overlay_->SetState(controls_state_);
            NotifyControlAction("speed", rate);
          }
        } else if (menu_kind == ControlsMenuKind::kAspect) {
          static constexpr const char* kKeys[] = {"fit", "fill", "crop", "16:9", "4:3"};
          if (idx >= 0 && idx < 5) {
            SetAspectMode(kKeys[idx]);
            NotifyControlAction("aspect", static_cast<double>(idx));
          }
        } else if (channel_) {
          flutter::EncodableMap payload;
          payload[flutter::EncodableValue("index")] =
              flutter::EncodableValue(idx);
          channel_->InvokeMethod(
              "onMenuSelected",
              std::make_unique<flutter::EncodableValue>(std::move(payload)));
        }
      }
      return 0;
    }
  }
  return ::DefWindowProcW(hwnd, msg, wp, lp);
}

std::string NativeMpvHost::GetPropString(const char* name) {
  if (!ctx_ || !g_procs.get_property_string) return "";
  char* p = g_procs.get_property_string(ctx_, name);
  if (!p) return "";
  std::string out(p);
  g_procs.free(p);
  return out;
}

bool NativeMpvHost::GetPropDouble(const char* name, double* out) {
  if (!ctx_ || !g_procs.get_property) return false;
  return g_procs.get_property(ctx_, name, kMpvFormatDouble, out) >= 0;
}

bool NativeMpvHost::GetPropInt64(const char* name, int64_t* out) {
  if (!ctx_ || !g_procs.get_property) return false;
  return g_procs.get_property(ctx_, name, kMpvFormatInt64, out) >= 0;
}

bool NativeMpvHost::GetPropFlag(const char* name, bool* out) {
  if (!ctx_ || !g_procs.get_property) return false;
  int v = 0;
  if (g_procs.get_property(ctx_, name, kMpvFormatFlag, &v) < 0) return false;
  *out = (v != 0);
  return true;
}

flutter::EncodableMap NativeMpvHost::PollState() {
  std::lock_guard<std::mutex> lock(mpv_mu_);
  flutter::EncodableMap m;
  if (!ctx_) {
    m[flutter::EncodableValue("running")] = flutter::EncodableValue(false);
    return m;
  }
  double dur = 0;
  double pos = -1;
  bool has_pos = GetPropDouble("time-pos", &pos);
  GetPropDouble("duration", &dur);
  bool paused = false;
  GetPropFlag("pause", &paused);
  double volume = 100;
  GetPropDouble("volume", &volume);
  bool muted = false;
  GetPropFlag("mute", &muted);
  bool idle = false;
  GetPropFlag("idle-active", &idle);
  bool eof = eof_reached_.load();
  bool eof_prop = false;
  if (GetPropFlag("eof-reached", &eof_prop) && eof_prop) eof = true;
  int64_t w = 0, h = 0;
  GetPropInt64("width", &w);
  GetPropInt64("height", &h);
  double cache_speed = 0;
  GetPropDouble("cache-speed", &cache_speed);
  double cache_dur = 0;
  GetPropDouble("demuxer-cache-duration", &cache_dur);
  double speed = 1.0;
  GetPropDouble("speed", &speed);

  m[flutter::EncodableValue("running")] =
      flutter::EncodableValue(playback_started_.load());
  m[flutter::EncodableValue("hasPosition")] = flutter::EncodableValue(has_pos);
  m[flutter::EncodableValue("position")] =
      flutter::EncodableValue(has_pos ? pos : 0.0);
  m[flutter::EncodableValue("duration")] = flutter::EncodableValue(dur);
  m[flutter::EncodableValue("paused")] = flutter::EncodableValue(paused);
  m[flutter::EncodableValue("volume")] = flutter::EncodableValue(volume);
  m[flutter::EncodableValue("muted")] = flutter::EncodableValue(muted);
  m[flutter::EncodableValue("idle")] = flutter::EncodableValue(idle);
  m[flutter::EncodableValue("eof")] = flutter::EncodableValue(eof);
  m[flutter::EncodableValue("width")] =
      flutter::EncodableValue(static_cast<int>(w));
  m[flutter::EncodableValue("height")] =
      flutter::EncodableValue(static_cast<int>(h));
  m[flutter::EncodableValue("cacheSpeed")] =
      flutter::EncodableValue(cache_speed);
  m[flutter::EncodableValue("cacheDuration")] =
      flutter::EncodableValue(cache_dur);
  m[flutter::EncodableValue("speed")] = flutter::EncodableValue(speed);
  return m;
}

flutter::EncodableMap NativeMpvHost::ReadProps() {
  std::lock_guard<std::mutex> lock(mpv_mu_);
  std::string backend;
  {
    std::lock_guard<std::mutex> ml(meta_mu_);
    backend = render_backend_;
  }
  flutter::EncodableMap m;
  m[flutter::EncodableValue("renderBackend")] =
      flutter::EncodableValue(backend);
  if (!ctx_ || !playback_started_.load()) {
    m[flutter::EncodableValue("running")] = flutter::EncodableValue(false);
    return m;
  }

  int64_t w = 0, h = 0, dropped = 0, cache_secs = 0;
  GetPropInt64("width", &w);
  GetPropInt64("height", &h);
  GetPropInt64("frame-drop-count", &dropped);
  GetPropInt64("cache-secs", &cache_secs);
  double speed = 1.0, cache_speed = 0.0, cache_dur = 0.0;
  GetPropDouble("speed", &speed);
  GetPropDouble("cache-speed", &cache_speed);
  GetPropDouble("demuxer-cache-duration", &cache_dur);

  m[flutter::EncodableValue("running")] = flutter::EncodableValue(true);
  m[flutter::EncodableValue("hwdecCurrent")] =
      flutter::EncodableValue(GetPropString("hwdec-current"));
  m[flutter::EncodableValue("width")] =
      flutter::EncodableValue(static_cast<int>(w));
  m[flutter::EncodableValue("height")] =
      flutter::EncodableValue(static_cast<int>(h));
  m[flutter::EncodableValue("renderWidth")] =
      flutter::EncodableValue(viewport_w_);
  m[flutter::EncodableValue("renderHeight")] =
      flutter::EncodableValue(viewport_h_);
  m[flutter::EncodableValue("format")] =
      flutter::EncodableValue(GetPropString("video-format"));
  m[flutter::EncodableValue("dropped")] =
      flutter::EncodableValue(static_cast<int>(dropped));
  m[flutter::EncodableValue("cacheSecs")] =
      flutter::EncodableValue(static_cast<int>(cache_secs));
  m[flutter::EncodableValue("speed")] = flutter::EncodableValue(speed);
  m[flutter::EncodableValue("cacheSpeed")] =
      flutter::EncodableValue(cache_speed);
  m[flutter::EncodableValue("cacheDuration")] =
      flutter::EncodableValue(cache_dur);
  return m;
}

flutter::EncodableMap NativeMpvHost::GetTracks() {
  std::lock_guard<std::mutex> lock(mpv_mu_);
  flutter::EncodableMap m;
  if (!ctx_) {
    m[flutter::EncodableValue("trackListJson")] = flutter::EncodableValue("[]");
    m[flutter::EncodableValue("sid")] = flutter::EncodableValue("no");
    m[flutter::EncodableValue("aid")] = flutter::EncodableValue("");
    return m;
  }
  std::string track_json = GetPropString("track-list");
  if (track_json.empty()) track_json = "[]";
  m[flutter::EncodableValue("trackListJson")] =
      flutter::EncodableValue(track_json);
  m[flutter::EncodableValue("sid")] =
      flutter::EncodableValue(GetPropString("sid"));
  m[flutter::EncodableValue("aid")] =
      flutter::EncodableValue(GetPropString("aid"));
  return m;
}

void NativeMpvHost::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());

  if (method == "setViewport") {
    int x = 0, y = 0, w = 1, h = 1;
    bool visible = false;
    bool hide_cursor = false;
    GetIntArg(args, "x", &x);
    GetIntArg(args, "y", &y);
    GetIntArg(args, "w", &w);
    GetIntArg(args, "h", &h);
    GetBoolArg(args, "visible", &visible);
    GetBoolArg(args, "hideCursor", &hide_cursor);
    SetViewport(x, y, w, h, visible, hide_cursor);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "open") {
    std::string url, title, hwdec_mode = "auto";
    double start = 0.0;
    int cache_secs = 120;
    GetStringArg(args, "url", &url);
    GetStringArg(args, "title", &title);
    GetStringArg(args, "hwdecMode", &hwdec_mode);
    GetDoubleArg(args, "start", &start);
    GetIntArg(args, "cacheSecs", &cache_secs);
    std::vector<std::string> hdrs;
    if (args) {
      auto it = args->find(flutter::EncodableValue("headers"));
      if (it != args->end()) {
        if (const auto* list =
                std::get_if<flutter::EncodableList>(&it->second)) {
          for (const auto& item : *list) {
            if (const auto* s = std::get_if<std::string>(&item)) {
              hdrs.push_back(*s);
            }
          }
        }
      }
    }
    std::string http_proxy;
    const bool has_http_proxy = GetStringArg(args, "httpProxy", &http_proxy);
    bool ok = OpenMedia(url, title, start, cache_secs, hdrs, hwdec_mode,
                        has_http_proxy, http_proxy);
    result->Success(flutter::EncodableValue(ok));
    return;
  }
  if (method == "stop") {
    StopPlayback();
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "pause") {
    SetPaused(true);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "play") {
    SetPaused(false);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "playOrPause") {
    TogglePause();
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "seekAbsolute") {
    double s = 0.0;
    GetDoubleArg(args, "seconds", &s);
    SeekAbsolute(s);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "setVolume") {
    double v = 100.0;
    GetDoubleArg(args, "volume", &v);
    SetVolume(v);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "setMute") {
    bool muted = false;
    GetBoolArg(args, "muted", &muted);
    SetMute(muted);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "setRate") {
    double r = 1.0;
    GetDoubleArg(args, "rate", &r);
    SetRate(r);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "setAspectMode") {
    std::string mode = "fit";
    GetStringArg(args, "mode", &mode);
    SetAspectMode(mode);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "setHwdecMode") {
    std::string mode = "auto";
    GetStringArg(args, "mode", &mode);
    ApplyHwdec(mode);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "setSubTrack") {
    std::string id = "no";
    GetStringArg(args, "id", &id);
    SetSubTrack(id);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "setAudioTrack") {
    std::string id;
    GetStringArg(args, "id", &id);
    SetAudioTrack(id);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "addExternalSubtitle") {
    std::string path;
    GetStringArg(args, "path", &path);
    AddExternalSubtitle(path);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "setOsdOverlay") {
    int id = 1, rx = 1280, ry = 720;
    std::string data;
    GetIntArg(args, "id", &id);
    GetStringArg(args, "data", &data);
    GetIntArg(args, "resX", &rx);
    GetIntArg(args, "resY", &ry);
    SetOsdOverlay(id, data, rx, ry);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "showTooltip") {
    std::string text;
    int x = 0, y = 0, w = 1, h = 1;
    double dpr = 1.0;
    GetStringArg(args, "text", &text);
    GetIntArg(args, "x", &x);
    GetIntArg(args, "y", &y);
    GetIntArg(args, "w", &w);
    GetIntArg(args, "h", &h);
    GetDoubleArg(args, "dpr", &dpr);
    ShowTooltip(text, x, y, w, h, dpr);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "hideTooltip") {
    HideTooltip();
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "showMenu") {
    std::vector<NativeMenuItem> items;
    if (args) {
      auto it = args->find(flutter::EncodableValue("items"));
      if (it != args->end()) {
        if (const auto* list =
                std::get_if<flutter::EncodableList>(&it->second)) {
          for (const auto& entry : *list) {
            const auto* m = std::get_if<flutter::EncodableMap>(&entry);
            if (!m) continue;
            NativeMenuItem item;
            GetStringArg(m, "label", &item.label);
            GetBoolArg(m, "enabled", &item.enabled);
            GetBoolArg(m, "selected", &item.selected);
            items.push_back(std::move(item));
          }
        }
      }
    }
    int x = 0, y = 0, w = 1, h = 1;
    double dpr = 1.0, min_w = 0.0;
    GetIntArg(args, "x", &x);
    GetIntArg(args, "y", &y);
    GetIntArg(args, "w", &w);
    GetIntArg(args, "h", &h);
    GetDoubleArg(args, "dpr", &dpr);
    GetDoubleArg(args, "minWidth", &min_w);
    const bool shown = ShowMenu(std::move(items), x, y, w, h, dpr, min_w);
    result->Success(flutter::EncodableValue(shown));
    return;
  }
  if (method == "hideMenu") {
    HideMenu(false);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "setControlsLayout") {
    if (EnsureControlsOverlay()) {
      NativeControlsLayout layout = controls_layout_;
      GetIntArg(args, "x", &layout.x);
      GetIntArg(args, "y", &layout.y);
      GetIntArg(args, "w", &layout.width);
      GetIntArg(args, "h", &layout.height);
      GetDoubleArg(args, "dpr", &layout.dpr);
      GetBoolArg(args, "visible", &layout.visible);
      GetBoolArg(args, "fullscreenFloating", &layout.fullscreen_floating);
      controls_layout_ = layout;
      controls_overlay_->SetLayout(layout);
      SyncZOrder(modal_scrim_hwnd_);
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "setControlsState") {
    if (EnsureControlsOverlay()) {
      NativeControlsState st = controls_state_;
      GetDoubleArg(args, "position", &st.position);
      GetDoubleArg(args, "duration", &st.duration);
      GetDoubleArg(args, "cacheDuration", &st.cache_duration);
      GetBoolArg(args, "paused", &st.paused);
      GetDoubleArg(args, "volume", &st.volume);
      GetBoolArg(args, "muted", &st.muted);
      GetDoubleArg(args, "speed", &st.speed);
      GetStringArg(args, "aspectMode", &st.aspect_mode);
      GetBoolArg(args, "canPrev", &st.can_prev);
      GetBoolArg(args, "canNext", &st.can_next);
      GetDoubleArg(args, "introSec", &st.intro_sec);
      GetDoubleArg(args, "outroSec", &st.outro_sec);
      GetBoolArg(args, "favorited", &st.favorited);
      GetBoolArg(args, "osdVisible", &st.osd_visible);
      GetBoolArg(args, "adDebugVisible", &st.ad_debug_visible);
      GetBoolArg(args, "isFullscreen", &st.is_fullscreen);
      GetBoolArg(args, "playbackStarted", &st.playback_started);
      controls_state_ = st;
      controls_overlay_->SetState(st);
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "focusControlsEnter") {
    bool ok = false;
    if (controls_overlay_) {
      ok = controls_overlay_->FocusEnter();
    }
    result->Success(flutter::EncodableValue(ok));
    return;
  }
  if (method == "focusControlsMove") {
    int delta = 1;
    GetIntArg(args, "delta", &delta);
    bool ok = false;
    if (controls_overlay_) {
      ok = controls_overlay_->FocusMove(delta);
    }
    result->Success(flutter::EncodableValue(ok));
    return;
  }
  if (method == "focusControlsActivate") {
    bool ok = false;
    if (controls_overlay_) {
      ok = controls_overlay_->FocusActivate();
    }
    result->Success(flutter::EncodableValue(ok));
    return;
  }
  if (method == "focusControlsClear") {
    if (controls_overlay_) {
      controls_overlay_->FocusClear();
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "hideControls") {
    HideControls();
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "pollState") {
    result->Success(flutter::EncodableValue(PollState()));
    return;
  }
  if (method == "readProps") {
    result->Success(flutter::EncodableValue(ReadProps()));
    return;
  }
  if (method == "getTracks") {
    result->Success(flutter::EncodableValue(GetTracks()));
    return;
  }
  if (method == "disposeEngine") {
    HideControls();
    SetViewport(0, 0, 1, 1, false, false);
    DestroyMpvInstance();
    result->Success(flutter::EncodableValue(true));
    return;
  }
  result->NotImplemented();
}

std::unique_ptr<NativeMpvHost> RegisterNativeMpvHost(
    flutter::BinaryMessenger* messenger,
    HWND parent_hwnd,
    HWND flutter_hwnd) {
  auto host = std::make_unique<NativeMpvHost>(parent_hwnd, flutter_hwnd);
  auto channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "kimbox/native_mpv",
          &flutter::StandardMethodCodec::GetInstance());
  NativeMpvHost* raw = host.get();
  channel->SetMethodCallHandler(
      [raw](const flutter::MethodCall<flutter::EncodableValue>& call,
            std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                result) { raw->HandleMethodCall(call, std::move(result)); });
  host->AttachChannel(std::move(channel));
  return host;
}
