#ifndef RUNNER_WINDOWS_TLS_CHANNEL_H_
#define RUNNER_WINDOWS_TLS_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <optional>

class WindowsTlsHandler {
 public:
  explicit WindowsTlsHandler(HWND hwnd);
  ~WindowsTlsHandler();

  void AttachChannel(
      std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel);
  void Detach();
  std::optional<LRESULT> HandleMessage(UINT message,
                                       WPARAM wparam,
                                       LPARAM lparam);

 private:
  friend std::unique_ptr<WindowsTlsHandler> RegisterWindowsTlsChannel(
      flutter::BinaryMessenger* messenger,
      HWND hwnd);
  struct Impl;
  std::shared_ptr<Impl> impl_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

std::unique_ptr<WindowsTlsHandler> RegisterWindowsTlsChannel(
    flutter::BinaryMessenger* messenger,
    HWND hwnd);

#endif  // RUNNER_WINDOWS_TLS_CHANNEL_H_
