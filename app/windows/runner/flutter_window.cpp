#include "flutter_window.h"

#include <shellapi.h>

#include <flutter/standard_method_codec.h>

#include <optional>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include "firewall_elevation.h"
#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

namespace {

constexpr UINT_PTR kShowFallbackTimer = 1;
constexpr UINT kFirewallDoneMessage = WM_APP + 102;
constexpr char kWindowsChannelName[] = "dsh/windows";
constexpr char kDesktopDropChannelName[] = "dsh/desktop_drop";

const flutter::EncodableValue* FindValue(const flutter::EncodableMap* map,
                                         const char* key) {
  if (map == nullptr) {
    return nullptr;
  }
  auto it = map->find(flutter::EncodableValue(key));
  return it == map->end() ? nullptr : &it->second;
}

const std::string* FindString(const flutter::EncodableMap* map,
                              const char* key) {
  const auto* value = FindValue(map, key);
  return value ? std::get_if<std::string>(value) : nullptr;
}

bool ParseTrayItems(const flutter::EncodableValue* raw_items,
                    std::vector<WindowsTrayMenuItem>* out) {
  out->clear();
  if (raw_items == nullptr) {
    return true;
  }
  const auto* list = std::get_if<flutter::EncodableList>(raw_items);
  if (list == nullptr) {
    return false;
  }
  for (const auto& entry : *list) {
    const auto* map = std::get_if<flutter::EncodableMap>(&entry);
    if (map == nullptr) {
      return false;
    }
    WindowsTrayMenuItem item;
    if (const auto* sep = FindValue(map, "separator")) {
      if (const auto* b = std::get_if<bool>(sep)) {
        item.separator = *b;
      }
    }
    if (const auto* disabled = FindValue(map, "disabled")) {
      if (const auto* b = std::get_if<bool>(disabled)) {
        item.disabled = *b;
      }
    }
    if (!item.separator) {
      const auto* key = FindString(map, "key");
      const auto* label = FindString(map, "label");
      if (key == nullptr || label == nullptr) {
        return false;
      }
      item.key = *key;
      if (!Utf16FromUtf8(*label, &item.label)) {
        return false;
      }
    }
    out->push_back(std::move(item));
  }
  return true;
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
  alive_->store(true, std::memory_order_release);
  RegisterPlugins(flutter_controller_->engine());
  RegisterWindowsChannel();
  RegisterDesktopDropChannel();
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Dart shows the window once it has put it where it was last (lib/desktop/window.dart);
  // showing it here would flash it at the default place first. If Dart never does, the
  // timer below does, so a start-up failure leaves a window with the error, not nothing.
  auto alive = alive_;
  HWND hwnd = GetHandle();
  flutter_controller_->engine()->SetNextFrameCallback([alive, hwnd, this]() {
    if (alive->load(std::memory_order_acquire) && !shown_ && hwnd != nullptr) {
      ::SetTimer(hwnd, kShowFallbackTimer, 6000, nullptr);
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  alive_->store(false, std::memory_order_release);
  HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    ::KillTimer(hwnd, kShowFallbackTimer);
    MSG msg{};
    while (::PeekMessageW(&msg, hwnd, kFirewallDoneMessage,
                          kFirewallDoneMessage, PM_REMOVE)) {
      delete reinterpret_cast<firewall::ElevationResult*>(msg.lParam);
    }
  }
  tray_.Destroy();
  if (desk_small_) ::DestroyIcon(desk_small_);
  if (desk_large_) ::DestroyIcon(desk_large_);
  desk_small_ = desk_large_ = nullptr;
  pending_firewall_result_.reset();
  if (windows_channel_) {
    windows_channel_->SetMethodCallHandler(nullptr);
    windows_channel_.reset();
  }
  if (desktop_drop_enabled_) {
    SetDesktopDropEnabled(false);
  }
  if (desktop_drop_channel_) {
    desktop_drop_channel_->SetMethodCallHandler(nullptr);
    desktop_drop_channel_.reset();
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::RegisterWindowsChannel() {
  windows_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), kWindowsChannelName,
          &flutter::StandardMethodCodec::GetInstance());
  windows_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        HandleWindowsCall(call, std::move(result));
      });
}

void FlutterWindow::RegisterDesktopDropChannel() {
  desktop_drop_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), kDesktopDropChannelName,
          &flutter::StandardMethodCodec::GetInstance());
  // Keep Explorer drag acceptance off until Dart activates a foreground EDU
  // drop zone so non-EDU builds and non-drop screens never intercept drags.
  desktop_drop_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        HandleDesktopDropCall(call, std::move(result));
      });
}

void FlutterWindow::SetDesktopDropEnabled(bool enabled) {
  desktop_drop_enabled_ = enabled;
  HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    ::DragAcceptFiles(hwnd, enabled ? TRUE : FALSE);
  }
}

void FlutterWindow::HandleDesktopDropCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (call.method_name() == "setEnabled") {
    bool enabled = false;
    if (const auto* args =
            call.arguments()
                ? std::get_if<flutter::EncodableMap>(call.arguments())
                : nullptr) {
      if (const auto* raw = FindValue(args, "enabled")) {
        if (const auto* value = std::get_if<bool>(raw)) {
          enabled = *value;
        }
      }
    } else if (call.arguments()) {
      if (const auto* value = std::get_if<bool>(call.arguments())) {
        enabled = *value;
      }
    }
    SetDesktopDropEnabled(enabled);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  result->NotImplemented();
}

void FlutterWindow::HandleDropFiles(HWND hwnd, HDROP hdrop) {
  if (hdrop == nullptr) return;
  if (!desktop_drop_enabled_ || !desktop_drop_channel_) {
    ::DragFinish(hdrop);
    return;
  }
  POINT pt{0, 0};
  const BOOL has_point = ::DragQueryPoint(hdrop, &pt);
  const UINT count = ::DragQueryFileW(hdrop, 0xFFFFFFFF, nullptr, 0);
  flutter::EncodableList paths;
  paths.reserve(count);
  for (UINT i = 0; i < count; ++i) {
    const UINT len = ::DragQueryFileW(hdrop, i, nullptr, 0);
    if (len == 0) continue;
    std::wstring buf(len + 1, L'\0');
    const UINT copied = ::DragQueryFileW(hdrop, i, buf.data(), len + 1);
    if (copied > 0) {
      buf.resize(copied);
      const std::string utf8 = Utf8FromUtf16(buf.c_str());
      if (!utf8.empty()) {
        paths.emplace_back(utf8);
      }
    }
  }
  ::DragFinish(hdrop);

  if (!desktop_drop_channel_ || paths.empty()) return;
  flutter::EncodableMap payload;
  if (has_point) {
    const UINT dpi = ::GetDpiForWindow(hwnd);
    const double scale = dpi > 0 ? static_cast<double>(dpi) / 96.0 : 1.0;
    payload[flutter::EncodableValue("x")] =
        flutter::EncodableValue(static_cast<double>(pt.x) / scale);
    payload[flutter::EncodableValue("y")] =
        flutter::EncodableValue(static_cast<double>(pt.y) / scale);
  }
  payload[flutter::EncodableValue("paths")] = flutter::EncodableValue(paths);
  desktop_drop_channel_->InvokeMethod(
      "dropped",
      std::make_unique<flutter::EncodableValue>(std::move(payload)));
}

void FlutterWindow::HandleWindowsCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* args =
      call.arguments()
          ? std::get_if<flutter::EncodableMap>(call.arguments())
          : nullptr;
  const std::string& method = call.method_name();
  if (method == "allowFirewall") {
    HandleAllowFirewall(args, std::move(result));
  } else if (method == "deskIcon") {
    const auto* path = FindString(args, "iconPath");
    std::wstring file;
    if (!path || !Utf16FromUtf8(*path, &file)) {
      result->Error("invalid_args", "Invalid desk icon path");
      return;
    }
    auto load = [&file](int size) {
      return static_cast<HICON>(::LoadImageW(nullptr, file.c_str(), IMAGE_ICON,
                                            size, size, LR_LOADFROMFILE));
    };
    HICON small_icon = load(::GetSystemMetrics(SM_CXSMICON));
    HICON large_icon = load(::GetSystemMetrics(SM_CXICON));
    if (!small_icon || !large_icon) {
      if (small_icon) ::DestroyIcon(small_icon);
      if (large_icon) ::DestroyIcon(large_icon);
      result->Error("unavailable", "Cannot load desk icon");
      return;
    }
    ::SendMessageW(GetHandle(), WM_SETICON, ICON_SMALL, reinterpret_cast<LPARAM>(small_icon));
    ::SendMessageW(GetHandle(), WM_SETICON, ICON_BIG, reinterpret_cast<LPARAM>(large_icon));
    // Only release handles loaded here. The initial class icon is shared.
    if (desk_small_) ::DestroyIcon(desk_small_);
    if (desk_large_) ::DestroyIcon(desk_large_);
    desk_small_ = small_icon;
    desk_large_ = large_icon;
    tray_.SetIconPath(file);
    result->Success(flutter::EncodableValue(true));
  } else if (method == "trayInit") {
    HandleTrayInit(args, std::move(result));
  } else if (method == "trayUpdate") {
    HandleTrayUpdate(args, std::move(result));
  } else if (method == "trayDestroy") {
    tray_.Destroy();
    result->Success(flutter::EncodableValue(true));
  } else {
    result->NotImplemented();
  }
}

void FlutterWindow::HandleAllowFirewall(
    const flutter::EncodableMap* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (pending_firewall_result_) {
    result->Error("busy", "firewall elevation is already in progress");
    return;
  }

  std::wstring exe_path = GetExecutablePath();
  if (exe_path.empty()) {
    result->Error("failed", "could not resolve executable path");
    return;
  }

  std::wstring raw_program;
  if (const auto* arg_program = FindString(args, "program")) {
    if (!arg_program->empty()) {
      if (!Utf16FromUtf8(*arg_program, &raw_program)) {
        result->Error("invalid_program", "program path is not valid UTF-8");
        return;
      }
    }
  }
  if (raw_program.empty()) {
    raw_program = firewall::DefaultBundledNodePath(exe_path);
  }

  firewall::PathValidation checked =
      firewall::ValidateNodeProgramPath(raw_program);
  if (!checked.ok) {
    result->Error(checked.error_code, checked.error_message);
    return;
  }
  if (!firewall::IsRegularFile(checked.normalized)) {
    result->Error("not_found", "bundled node.exe was not found");
    return;
  }

  pending_firewall_result_ = std::move(result);
  HWND hwnd = GetHandle();
  auto alive = alive_;
  std::wstring normalized = std::move(checked.normalized);
  std::thread([alive, hwnd, exe = std::move(exe_path),
               program = std::move(normalized)]() {
    auto outcome = firewall::LaunchElevatedUpdate(hwnd, exe, program);
    if (!alive->load(std::memory_order_acquire) || hwnd == nullptr) {
      return;
    }
    auto* payload = new firewall::ElevationResult(std::move(outcome));
    if (!::PostMessageW(hwnd, kFirewallDoneMessage, 0,
                        reinterpret_cast<LPARAM>(payload))) {
      delete payload;
    }
  }).detach();
}

void FlutterWindow::HandleTrayInit(
    const flutter::EncodableMap* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  std::wstring icon_path;
  if (const auto* icon_utf8 = FindString(args, "iconPath")) {
    if (!Utf16FromUtf8(*icon_utf8, &icon_path)) {
      result->Error("invalid_args", "iconPath is not valid UTF-8");
      return;
    }
  }
  std::wstring tooltip;
  if (const auto* tip_utf8 = FindString(args, "toolTip")) {
    if (!Utf16FromUtf8(*tip_utf8, &tooltip)) {
      result->Error("invalid_args", "toolTip is not valid UTF-8");
      return;
    }
  }
  std::vector<WindowsTrayMenuItem> items;
  if (!ParseTrayItems(FindValue(args, "items"), &items)) {
    result->Error("invalid_args", "invalid tray menu items");
    return;
  }

  auto alive = alive_;
  bool ok = tray_.Init(
      GetHandle(), icon_path, tooltip, items,
      [this, alive](const std::string& key) {
        if (!alive->load(std::memory_order_acquire) || !windows_channel_) {
          return;
        }
        windows_channel_->InvokeMethod(
            "onTrayAction",
            std::make_unique<flutter::EncodableValue>(key));
      });
  if (!ok) {
    result->Error("tray_unavailable", "could not initialize Windows tray icon");
    return;
  }
  result->Success(flutter::EncodableValue(true));
}

void FlutterWindow::HandleTrayUpdate(
    const flutter::EncodableMap* args,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (!tray_.IsActive()) {
    result->Success(flutter::EncodableValue(false));
    return;
  }
  if (const auto* tip_utf8 = FindString(args, "toolTip")) {
    std::wstring tooltip;
    if (!Utf16FromUtf8(*tip_utf8, &tooltip)) {
      result->Error("invalid_args", "toolTip is not valid UTF-8");
      return;
    }
    tray_.SetToolTip(tooltip);
  }
  if (const auto* raw_items = FindValue(args, "items")) {
    std::vector<WindowsTrayMenuItem> items;
    if (!ParseTrayItems(raw_items, &items)) {
      result->Error("invalid_args", "invalid tray menu items");
      return;
    }
    tray_.SetMenu(items);
  }
  result->Success(flutter::EncodableValue(true));
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == kFirewallDoneMessage) {
    std::unique_ptr<firewall::ElevationResult> payload(
        reinterpret_cast<firewall::ElevationResult*>(lparam));
    auto pending = std::move(pending_firewall_result_);
    if (pending && payload) {
      if (payload->status == firewall::ElevationStatus::kAllowed ||
          payload->status == firewall::ElevationStatus::kCancelled) {
        flutter::EncodableMap map;
        map[flutter::EncodableValue("status")] =
            flutter::EncodableValue(payload->code);
        pending->Success(flutter::EncodableValue(map));
      } else {
        pending->Error(payload->code, payload->message);
      }
    }
    return 0;
  }

  if (auto tray_result = tray_.HandleMessage(hwnd, message, wparam, lparam)) {
    return *tray_result;
  }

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
    case WM_DESTROY:
      alive_->store(false, std::memory_order_release);
      ::KillTimer(hwnd, kShowFallbackTimer);
      {
        MSG msg{};
        while (::PeekMessageW(&msg, hwnd, kFirewallDoneMessage,
                              kFirewallDoneMessage, PM_REMOVE)) {
          delete reinterpret_cast<firewall::ElevationResult*>(msg.lParam);
        }
      }
      break;
    case WM_SHOWWINDOW:
      if (wparam) {
        shown_ = true;
        ::KillTimer(hwnd, kShowFallbackTimer);
      }
      break;
    case WM_TIMER:
      if (wparam == kShowFallbackTimer) {
        ::KillTimer(hwnd, kShowFallbackTimer);
        if (!shown_) Show();
        return 0;
      }
      break;
    case WM_DROPFILES:
      HandleDropFiles(hwnd, reinterpret_cast<HDROP>(wparam));
      return 0;
    case WM_FONTCHANGE:
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
