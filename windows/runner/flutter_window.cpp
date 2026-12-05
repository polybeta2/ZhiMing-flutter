#include "flutter_window.h"

#include <windows.h>

#include <flutter/standard_method_codec.h>

#include <optional>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"

namespace {

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return "";
  int size = WideCharToMultiByte(
      CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()), nullptr, 0,
      nullptr, nullptr);
  if (size <= 0) return "";
  std::string out(static_cast<size_t>(size), '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()),
                      out.data(), size, nullptr, nullptr);
  return out;
}

std::string QueryRegString(HKEY key, const wchar_t* value_name) {
  DWORD type = 0;
  DWORD byte_len = 0;
  if (RegQueryValueExW(key, value_name, nullptr, &type, nullptr, &byte_len) !=
          ERROR_SUCCESS ||
      (type != REG_SZ && type != REG_EXPAND_SZ) || byte_len == 0) {
    return "";
  }
  std::vector<wchar_t> buf((byte_len / sizeof(wchar_t)) + 2, L'\0');
  DWORD actual_bytes =
      static_cast<DWORD>(buf.size() * sizeof(wchar_t));
  if (RegQueryValueExW(key, value_name, nullptr, &type,
                       reinterpret_cast<LPBYTE>(buf.data()),
                       &actual_bytes) != ERROR_SUCCESS) {
    return "";
  }
  return WideToUtf8(std::wstring(buf.data()));
}

flutter::EncodableMap ReadWindowsSystemProxy() {
  bool enabled = false;
  std::string server;
  std::string override_list;
  std::string pac_url;

  HKEY hkey = nullptr;
  const wchar_t* subkey =
      L"Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings";
  if (RegOpenKeyExW(HKEY_CURRENT_USER, subkey, 0, KEY_READ, &hkey) ==
      ERROR_SUCCESS) {
    DWORD enable_val = 0;
    DWORD dword_size = sizeof(DWORD);
    DWORD type = 0;
    if (RegQueryValueExW(hkey, L"ProxyEnable", nullptr, &type,
                         reinterpret_cast<LPBYTE>(&enable_val),
                         &dword_size) == ERROR_SUCCESS &&
        type == REG_DWORD) {
      enabled = (enable_val != 0);
    }
    server = QueryRegString(hkey, L"ProxyServer");
    override_list = QueryRegString(hkey, L"ProxyOverride");
    pac_url = QueryRegString(hkey, L"AutoConfigURL");
    RegCloseKey(hkey);
  }

  flutter::EncodableMap map;
  map[flutter::EncodableValue("enabled")] = flutter::EncodableValue(enabled);
  map[flutter::EncodableValue("proxyServer")] = flutter::EncodableValue(server);
  map[flutter::EncodableValue("proxyOverride")] =
      flutter::EncodableValue(override_list);
  map[flutter::EncodableValue("pacUrl")] = flutter::EncodableValue(pac_url);
  return map;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetupSystemProxyChannel();
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  system_proxy_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::SetupSystemProxyChannel() {
  if (!flutter_controller_ || !flutter_controller_->engine()) return;
  system_proxy_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "zhiming/system_proxy",
          &flutter::StandardMethodCodec::GetInstance());
  system_proxy_channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        if (call.method_name() == "getSystemProxy") {
          result->Success(flutter::EncodableValue(ReadWindowsSystemProxy()));
        } else {
          result->NotImplemented();
        }
      });
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
