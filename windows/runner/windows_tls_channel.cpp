#include "windows_tls_channel.h"

#include <flutter/standard_method_codec.h>
#include <wincrypt.h>
#include <winhttp.h>

#include <algorithm>
#include <atomic>
#include <cctype>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <unordered_map>
#include <utility>
#include <vector>

#ifndef WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY
#define WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY 4
#endif

#ifndef WINHTTP_FLAG_SECURE_PROTOCOL_TLS1_3
#define WINHTTP_FLAG_SECURE_PROTOCOL_TLS1_3 0x00002000
#endif

namespace {

constexpr UINT kWmWinHttpDone = WM_APP + 0x41;
constexpr size_t kMaxWinHttpBodyBytes = 16 * 1024 * 1024;  // 16 MB

std::wstring Utf8ToWide(const std::string& s) {
  if (s.empty()) return {};
  const int needed = ::MultiByteToWideChar(
      CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  if (needed <= 0) return {};
  std::wstring out(static_cast<size_t>(needed), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                        out.data(), needed);
  return out;
}

std::string DerToPem(const BYTE* bytes, DWORD len) {
  if (!bytes || len == 0) return {};
  DWORD pem_len = 0;
  if (!::CryptBinaryToStringA(bytes, len, CRYPT_STRING_BASE64HEADER, nullptr,
                              &pem_len) ||
      pem_len == 0) {
    return {};
  }
  std::string raw(pem_len, '\0');
  if (!::CryptBinaryToStringA(bytes, len, CRYPT_STRING_BASE64HEADER, raw.data(),
                              &pem_len)) {
    return {};
  }
  if (!raw.empty() && raw.back() == '\0') {
    raw.resize(pem_len);
  }
  std::string clean;
  clean.reserve(raw.size());
  for (char ch : raw) {
    if (ch != '\r' && ch != '\0') {
      clean.push_back(ch);
    }
  }
  if (!clean.empty() && clean.back() != '\n') {
    clean.push_back('\n');
  }
  return clean;
}

void CollectRootStore(HCERTSTORE store,
                      std::set<std::vector<uint8_t>>& seen,
                      flutter::EncodableList& out) {
  if (!store) return;
  PCCERT_CONTEXT cert = nullptr;
  while ((cert = ::CertEnumCertificatesInStore(store, cert)) != nullptr) {
    if (!cert->pbCertEncoded || cert->cbCertEncoded == 0 || !cert->pCertInfo) {
      continue;
    }
    if (::CertVerifyTimeValidity(nullptr, cert->pCertInfo) != 0) {
      continue;
    }
    std::vector<uint8_t> der(cert->pbCertEncoded,
                             cert->pbCertEncoded + cert->cbCertEncoded);
    if (!seen.insert(der).second) {
      continue;
    }
    std::string pem = DerToPem(cert->pbCertEncoded, cert->cbCertEncoded);
    if (!pem.empty()) {
      out.emplace_back(std::move(pem));
    }
  }
}

flutter::EncodableList ReadWindowsRootCertificatesPem() {
  flutter::EncodableList out;
  std::set<std::vector<uint8_t>> seen;

  HCERTSTORE user_root = ::CertOpenSystemStoreW(0, L"ROOT");
  if (user_root) {
    CollectRootStore(user_root, seen, out);
    ::CertCloseStore(user_root, 0);
  }

  HCERTSTORE machine_root = ::CertOpenStore(
      CERT_STORE_PROV_SYSTEM_W, 0, 0,
      CERT_SYSTEM_STORE_LOCAL_MACHINE | CERT_STORE_READONLY_FLAG, L"ROOT");
  if (machine_root) {
    CollectRootStore(machine_root, seen, out);
    ::CertCloseStore(machine_root, 0);
  }
  return out;
}

struct WinHttpHandle {
  HINTERNET handle = nullptr;
  WinHttpHandle() = default;
  explicit WinHttpHandle(HINTERNET h) : handle(h) {}
  ~WinHttpHandle() {
    if (handle) ::WinHttpCloseHandle(handle);
  }
  WinHttpHandle(const WinHttpHandle&) = delete;
  WinHttpHandle& operator=(const WinHttpHandle&) = delete;
  operator HINTERNET() const { return handle; }
};

std::string FormatWinHttpError(const char* stage, DWORD err) {
  char buf[128] = {};
  ::snprintf(buf, sizeof(buf), "WinHTTP %s failed (error=%lu)", stage,
             static_cast<unsigned long>(err));
  return std::string(buf);
}

struct WinHttpRequestSpec {
  bool is_download = false;
  std::wstring url;
  std::wstring save_path;
  std::wstring user_agent = L"KimBoxTV-WinHTTP/1.0";
  std::wstring headers;
  int timeout_ms = 20000;
};

struct WinHttpResponse {
  bool ok = false;
  int status_code = 0;
  std::vector<uint8_t> body;
  int64_t bytes_written = 0;
  std::string error;
};

WinHttpResponse ExecuteWinHttp(const WinHttpRequestSpec& spec) {
  WinHttpResponse resp;
  if (spec.url.empty()) {
    resp.error = "Empty URL";
    return resp;
  }

  const size_t buf_cap = spec.url.size() + 1;
  std::vector<wchar_t> host_buf(buf_cap, L'\0');
  std::vector<wchar_t> path_buf(buf_cap, L'\0');
  std::vector<wchar_t> extra_buf(buf_cap, L'\0');

  URL_COMPONENTS uc = {};
  uc.dwStructSize = sizeof(uc);
  uc.lpszHostName = host_buf.data();
  uc.dwHostNameLength = static_cast<DWORD>(host_buf.size());
  uc.lpszUrlPath = path_buf.data();
  uc.dwUrlPathLength = static_cast<DWORD>(path_buf.size());
  uc.lpszExtraInfo = extra_buf.data();
  uc.dwExtraInfoLength = static_cast<DWORD>(extra_buf.size());

  if (!::WinHttpCrackUrl(spec.url.c_str(), static_cast<DWORD>(spec.url.size()),
                         0, &uc)) {
    resp.error = FormatWinHttpError("WinHttpCrackUrl", ::GetLastError());
    return resp;
  }

  if (uc.nScheme != INTERNET_SCHEME_HTTP &&
      uc.nScheme != INTERNET_SCHEME_HTTPS) {
    resp.error = "Unsupported URL scheme";
    return resp;
  }

  std::wstring host(uc.lpszHostName, uc.dwHostNameLength);
  std::wstring path(uc.lpszUrlPath, uc.dwUrlPathLength);
  if (uc.dwExtraInfoLength > 0) {
    path.append(uc.lpszExtraInfo, uc.dwExtraInfoLength);
  }
  if (path.empty()) {
    path = L"/";
  }

  WinHttpHandle session(::WinHttpOpen(spec.user_agent.c_str(),
                                      WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
                                      WINHTTP_NO_PROXY_NAME,
                                      WINHTTP_NO_PROXY_BYPASS, 0));
  if (!session) {
    session.handle = ::WinHttpOpen(spec.user_agent.c_str(),
                                   WINHTTP_ACCESS_TYPE_DEFAULT_PROXY,
                                   WINHTTP_NO_PROXY_NAME,
                                   WINHTTP_NO_PROXY_BYPASS, 0);
  }
  if (!session) {
    resp.error = FormatWinHttpError("WinHttpOpen", ::GetLastError());
    return resp;
  }

  const int recv_timeout = std::max(3000, spec.timeout_ms);
  ::WinHttpSetTimeouts(session, 10000, 10000, 15000, recv_timeout);

  DWORD protos =
      WINHTTP_FLAG_SECURE_PROTOCOL_TLS1_2 | WINHTTP_FLAG_SECURE_PROTOCOL_TLS1_3;
  if (!::WinHttpSetOption(session, WINHTTP_OPTION_SECURE_PROTOCOLS, &protos,
                          sizeof(protos))) {
    protos = WINHTTP_FLAG_SECURE_PROTOCOL_TLS1_2;
    ::WinHttpSetOption(session, WINHTTP_OPTION_SECURE_PROTOCOLS, &protos,
                       sizeof(protos));
  }

  WinHttpHandle connect(::WinHttpConnect(session, host.c_str(), uc.nPort, 0));
  if (!connect) {
    resp.error = FormatWinHttpError("WinHttpConnect", ::GetLastError());
    return resp;
  }

  const DWORD req_flags =
      (uc.nScheme == INTERNET_SCHEME_HTTPS) ? WINHTTP_FLAG_SECURE : 0;
  WinHttpHandle request(::WinHttpOpenRequest(
      connect, L"GET", path.c_str(), nullptr, WINHTTP_NO_REFERER,
      WINHTTP_DEFAULT_ACCEPT_TYPES, req_flags));
  if (!request) {
    resp.error = FormatWinHttpError("WinHttpOpenRequest", ::GetLastError());
    return resp;
  }

  DWORD redirect_policy = WINHTTP_OPTION_REDIRECT_POLICY_ALWAYS;
  ::WinHttpSetOption(request, WINHTTP_OPTION_REDIRECT_POLICY, &redirect_policy,
                     sizeof(redirect_policy));

  LPCWSTR hdr_ptr = spec.headers.empty() ? WINHTTP_NO_ADDITIONAL_HEADERS
                                         : spec.headers.c_str();
  const DWORD hdr_len =
      spec.headers.empty() ? 0 : static_cast<DWORD>(spec.headers.size());

  if (!::WinHttpSendRequest(request, hdr_ptr, hdr_len, WINHTTP_NO_REQUEST_DATA,
                            0, 0, 0)) {
    resp.error = FormatWinHttpError("WinHttpSendRequest", ::GetLastError());
    return resp;
  }

  if (!::WinHttpReceiveResponse(request, nullptr)) {
    resp.error = FormatWinHttpError("WinHttpReceiveResponse", ::GetLastError());
    return resp;
  }

  DWORD status_code = 0;
  DWORD status_size = sizeof(status_code);
  if (!::WinHttpQueryHeaders(
          request, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
          WINHTTP_HEADER_NAME_BY_INDEX, &status_code, &status_size,
          WINHTTP_NO_HEADER_INDEX)) {
    resp.error = FormatWinHttpError("WinHttpQueryHeaders", ::GetLastError());
    return resp;
  }
  resp.status_code = static_cast<int>(status_code);

  if (spec.is_download) {
    if (status_code < 200 || status_code >= 300) {
      resp.ok = true;
      return resp;
    }
    HANDLE file = ::CreateFileW(
        spec.save_path.c_str(), GENERIC_WRITE, FILE_SHARE_READ, nullptr,
        CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) {
      resp.error = FormatWinHttpError("CreateFileW", ::GetLastError());
      return resp;
    }

    std::vector<uint8_t> chunk(65536);
    int64_t total_written = 0;
    bool io_ok = true;
    while (true) {
      DWORD avail = 0;
      if (!::WinHttpQueryDataAvailable(request, &avail)) {
        resp.error =
            FormatWinHttpError("WinHttpQueryDataAvailable", ::GetLastError());
        io_ok = false;
        break;
      }
      if (avail == 0) break;
      DWORD to_read =
          std::min<DWORD>(avail, static_cast<DWORD>(chunk.size()));
      DWORD read = 0;
      if (!::WinHttpReadData(request, chunk.data(), to_read, &read)) {
        resp.error = FormatWinHttpError("WinHttpReadData", ::GetLastError());
        io_ok = false;
        break;
      }
      if (read == 0) break;
      DWORD written = 0;
      if (!::WriteFile(file, chunk.data(), read, &written, nullptr) ||
          written != read) {
        resp.error = FormatWinHttpError("WriteFile", ::GetLastError());
        io_ok = false;
        break;
      }
      total_written += written;
    }
    ::CloseHandle(file);
    if (!io_ok) {
      ::DeleteFileW(spec.save_path.c_str());
      return resp;
    }
    resp.ok = true;
    resp.bytes_written = total_written;
    return resp;
  }

  std::vector<uint8_t> body;
  while (true) {
    DWORD avail = 0;
    if (!::WinHttpQueryDataAvailable(request, &avail)) {
      resp.error =
          FormatWinHttpError("WinHttpQueryDataAvailable", ::GetLastError());
      return resp;
    }
    if (avail == 0) break;
    if (body.size() + avail > kMaxWinHttpBodyBytes) {
      resp.error = "Response body exceeded 16 MB limit";
      return resp;
    }
    const size_t prev_size = body.size();
    body.resize(prev_size + avail);
    DWORD read = 0;
    if (!::WinHttpReadData(request, body.data() + prev_size, avail, &read)) {
      resp.error = FormatWinHttpError("WinHttpReadData", ::GetLastError());
      return resp;
    }
    body.resize(prev_size + read);
    if (read == 0) break;
  }
  resp.ok = true;
  resp.body = std::move(body);
  return resp;
}

std::wstring BuildHeaderString(const flutter::EncodableMap* args,
                               std::wstring* out_user_agent) {
  if (!args) return {};
  auto it = args->find(flutter::EncodableValue("headers"));
  if (it == args->end()) return {};
  const auto* hmap = std::get_if<flutter::EncodableMap>(&it->second);
  if (!hmap) return {};
  std::wstring out;
  for (const auto& kv : *hmap) {
    const auto* k = std::get_if<std::string>(&kv.first);
    const auto* v = std::get_if<std::string>(&kv.second);
    if (!k || !v || k->empty()) continue;
    std::string lower = *k;
    std::transform(lower.begin(), lower.end(), lower.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    if (lower == "user-agent" && out_user_agent && !v->empty()) {
      *out_user_agent = Utf8ToWide(*v);
      continue;
    }
    out.append(Utf8ToWide(*k));
    out.append(L": ");
    out.append(Utf8ToWide(*v));
    out.append(L"\r\n");
  }
  return out;
}

}  // namespace

struct WindowsTlsHandler::Impl {
  struct Task {
    bool is_download = false;
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result;
    WinHttpResponse response;
  };

  std::mutex mu;
  HWND hwnd = nullptr;
  bool alive = true;
  std::unordered_map<Task*, std::unique_ptr<Task>> pending;

  explicit Impl(HWND target) : hwnd(target) {}
};

WindowsTlsHandler::WindowsTlsHandler(HWND hwnd)
    : impl_(std::make_shared<Impl>(hwnd)) {}

WindowsTlsHandler::~WindowsTlsHandler() {
  Detach();
}

void WindowsTlsHandler::AttachChannel(
    std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel) {
  channel_ = std::move(channel);
}

void WindowsTlsHandler::Detach() {
  channel_.reset();
  if (!impl_) return;
  std::unordered_map<Impl::Task*, std::unique_ptr<Impl::Task>> leftover;
  {
    std::lock_guard<std::mutex> lock(impl_->mu);
    impl_->alive = false;
    impl_->hwnd = nullptr;
    leftover.swap(impl_->pending);
  }
}

std::optional<LRESULT> WindowsTlsHandler::HandleMessage(UINT message,
                                                        WPARAM wparam,
                                                        LPARAM lparam) {
  if (message != kWmWinHttpDone || !impl_) {
    return std::nullopt;
  }
  auto* raw_task = reinterpret_cast<Impl::Task*>(lparam);
  std::unique_ptr<Impl::Task> task;
  {
    std::lock_guard<std::mutex> lock(impl_->mu);
    auto it = impl_->pending.find(raw_task);
    if (it != impl_->pending.end()) {
      task = std::move(it->second);
      impl_->pending.erase(it);
    }
  }
  if (!task || !task->result) {
    return 0;
  }

  if (!task->response.ok) {
    task->result->Error("winhttp_error", task->response.error);
    return 0;
  }

  flutter::EncodableMap map;
  map[flutter::EncodableValue("statusCode")] =
      flutter::EncodableValue(task->response.status_code);
  if (task->is_download) {
    map[flutter::EncodableValue("bytesWritten")] =
        flutter::EncodableValue(task->response.bytes_written);
  } else {
    map[flutter::EncodableValue("body")] =
        flutter::EncodableValue(task->response.body);
  }
  task->result->Success(flutter::EncodableValue(std::move(map)));
  return 0;
}

std::unique_ptr<WindowsTlsHandler> RegisterWindowsTlsChannel(
    flutter::BinaryMessenger* messenger,
    HWND hwnd) {
  auto handler = std::make_unique<WindowsTlsHandler>(hwnd);
  auto channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "kimbox/windows_tls",
      &flutter::StandardMethodCodec::GetInstance());

  std::weak_ptr<WindowsTlsHandler::Impl> weak_impl = handler->impl_;
  channel->SetMethodCallHandler(
      [weak_impl](
          const flutter::MethodCall<flutter::EncodableValue>& call,
          std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
              result) {
        const auto& method = call.method_name();
        if (method == "getRootCertificatesPem") {
          result->Success(
              flutter::EncodableValue(ReadWindowsRootCertificatesPem()));
          return;
        }

        if (method != "winHttpGet" && method != "winHttpDownload") {
          result->NotImplemented();
          return;
        }

        const auto* args =
            std::get_if<flutter::EncodableMap>(call.arguments());
        if (!args) {
          result->Error("bad_args", "arguments must be a map");
          return;
        }
        auto url_it = args->find(flutter::EncodableValue("url"));
        const auto* url_str =
            url_it != args->end()
                ? std::get_if<std::string>(&url_it->second)
                : nullptr;
        if (!url_str || url_str->empty()) {
          result->Error("bad_args", "url must be a non-empty string");
          return;
        }

        WinHttpRequestSpec spec;
        spec.is_download = (method == "winHttpDownload");
        spec.url = Utf8ToWide(*url_str);
        spec.headers = BuildHeaderString(args, &spec.user_agent);

        if (auto to_it = args->find(flutter::EncodableValue("timeoutMs"));
            to_it != args->end()) {
          if (const auto* t32 = std::get_if<int32_t>(&to_it->second)) {
            spec.timeout_ms = *t32;
          } else if (const auto* t64 = std::get_if<int64_t>(&to_it->second)) {
            spec.timeout_ms = static_cast<int>(*t64);
          }
        }

        if (spec.is_download) {
          auto path_it = args->find(flutter::EncodableValue("savePath"));
          const auto* path_str =
              path_it != args->end()
                  ? std::get_if<std::string>(&path_it->second)
                  : nullptr;
          if (!path_str || path_str->empty()) {
            result->Error("bad_args", "savePath must be a non-empty string");
            return;
          }
          spec.save_path = Utf8ToWide(*path_str);
        }

        auto impl = weak_impl.lock();
        if (!impl) {
          result->Error("shutdown", "window destroyed");
          return;
        }

        auto task = std::make_unique<WindowsTlsHandler::Impl::Task>();
        task->is_download = spec.is_download;
        task->result = std::move(result);
        auto* raw_task = task.get();
        {
          std::lock_guard<std::mutex> lock(impl->mu);
          if (!impl->alive || !impl->hwnd) {
            task->result->Error("shutdown", "window destroyed");
            return;
          }
          impl->pending.emplace(raw_task, std::move(task));
        }

        std::thread([weak_impl, raw_task, spec = std::move(spec)]() {
          WinHttpResponse response = ExecuteWinHttp(spec);
          auto impl_locked = weak_impl.lock();
          if (!impl_locked) return;
          HWND target_hwnd = nullptr;
          {
            std::lock_guard<std::mutex> lock(impl_locked->mu);
            if (!impl_locked->alive || !impl_locked->hwnd) {
              impl_locked->pending.erase(raw_task);
              return;
            }
            auto it = impl_locked->pending.find(raw_task);
            if (it == impl_locked->pending.end()) {
              return;
            }
            it->second->response = std::move(response);
            target_hwnd = impl_locked->hwnd;
          }
          if (!::PostMessageW(target_hwnd, kWmWinHttpDone, 0,
                              reinterpret_cast<LPARAM>(raw_task))) {
            std::lock_guard<std::mutex> lock(impl_locked->mu);
            impl_locked->pending.erase(raw_task);
          }
        }).detach();
      });

  handler->AttachChannel(std::move(channel));
  return handler;
}
