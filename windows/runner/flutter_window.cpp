#include "flutter_window.h"

#include <optional>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include "resource.h"

#include "flutter/generated_plugin_registrant.h"

namespace {
constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kActivateStorageWindow = WM_APP + 2;
constexpr wchar_t kRunKey[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr wchar_t kRunValue[] = L"NoteVibe";

std::optional<std::wstring> StorageWindowProperty(
    const flutter::EncodableValue* arguments) {
  const auto* key = arguments ? std::get_if<std::string>(arguments) : nullptr;
  if (!key || key->size() != 64 ||
      key->find_first_not_of("0123456789abcdef") != std::string::npos) {
    return std::nullopt;
  }
  return L"NoteVibe.Storage." + std::wstring(key->begin(), key->end());
}

HWND FindStorageWindow(const std::wstring& property) {
  struct Search {
    const wchar_t* property;
    HWND found;
  } search{property.c_str(), nullptr};
  EnumWindows([](HWND hwnd, LPARAM param) -> BOOL {
    auto& search = *reinterpret_cast<Search*>(param);
    if (!GetPropW(hwnd, search.property)) return TRUE;
    search.found = hwnd;
    return FALSE;
  }, reinterpret_cast<LPARAM>(&search));
  return search.found;
}

LSTATUS SetAutoStart(const std::optional<std::wstring>& command) {
  HKEY key;
  const auto opened = RegOpenKeyExW(HKEY_CURRENT_USER, kRunKey, 0,
                                    KEY_SET_VALUE, &key);
  if (opened != ERROR_SUCCESS) return opened;
  const auto status = command
      ? RegSetValueExW(key, kRunValue, 0, REG_SZ,
                       reinterpret_cast<const BYTE*>(command->c_str()),
                       static_cast<DWORD>((command->size() + 1) * sizeof(wchar_t)))
      : RegDeleteValueW(key, kRunValue);
  RegCloseKey(key);
  return !command && status == ERROR_FILE_NOT_FOUND ? ERROR_SUCCESS : status;
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project, bool start_in_tray)
    : project_(project), start_in_tray_(start_in_tray) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::AddTrayIcon() {
  NOTIFYICONDATAW icon{};
  icon.cbSize = sizeof(icon);
  icon.hWnd = GetHandle();
  icon.uID = 1;
  icon.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  icon.uCallbackMessage = kTrayMessage;
  icon.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  wcscpy_s(icon.szTip, L"NoteVibe");
  tray_visible_ = Shell_NotifyIconW(NIM_ADD, &icon) != FALSE;
  return tray_visible_;
}

void FlutterWindow::RemoveTrayIcon() {
  if (!tray_visible_) return;
  NOTIFYICONDATAW icon{};
  icon.cbSize = sizeof(icon);
  icon.hWnd = GetHandle();
  icon.uID = 1;
  Shell_NotifyIconW(NIM_DELETE, &icon);
  tray_visible_ = false;
}

void FlutterWindow::OpenFromTray() {
  start_in_tray_ = false;
  const auto hwnd = GetHandle();
  if (IsIconic(hwnd)) {
    ShowWindow(hwnd, SW_RESTORE);
  } else if (!IsWindowVisible(hwnd)) {
    Show();
  }
  if (!SetForegroundWindow(hwnd)) FlashWindow(hwnd, TRUE);
  RemoveTrayIcon();
}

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
  taskbar_created_ = RegisterWindowMessageW(L"TaskbarCreated");
  close_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "notehub/lifecycle",
      &flutter::StandardMethodCodec::GetInstance());
  close_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "registerStorageWindow" ||
        call.method_name() == "findStorageWindow" ||
        call.method_name() == "activateStorageWindow") {
      const auto property = StorageWindowProperty(call.arguments());
      bool success = false;
      if (property) {
        if (call.method_name() == "registerStorageWindow") {
          if (!storage_property_.empty()) {
            RemovePropW(GetHandle(), storage_property_.c_str());
          }
          storage_property_ = *property;
          success = SetPropW(GetHandle(), property->c_str(), GetHandle()) != FALSE;
        } else if (const auto hwnd = FindStorageWindow(*property); hwnd && hwnd != GetHandle()) {
          success = true;
          if (call.method_name() == "activateStorageWindow") {
            DWORD pid = 0;
            GetWindowThreadProcessId(hwnd, &pid);
            if (pid) AllowSetForegroundWindow(pid);
            success = PostMessageW(hwnd, kActivateStorageWindow, 0, 0) != FALSE;
          }
        }
      }
      result->Success(flutter::EncodableValue(success));
    } else if (call.method_name() == "enableCloseGuard") {
      close_guard_enabled_ = true;
      close_pending_ = false;
      result->Success();
    } else if (call.method_name() == "closeReady") {
      close_allowed_ = true;
      result->Success();
      PostMessage(GetHandle(), WM_CLOSE, 0, 0);
    } else if (call.method_name() == "hideToTray") {
      close_pending_ = false;
      if (tray_visible_ || AddTrayIcon()) {
        ShowWindow(GetHandle(), SW_HIDE);
        result->Success();
      } else {
        result->Error("tray_unavailable");
      }
    } else if (call.method_name() == "closeCancelled") {
      close_pending_ = false;
      result->Success();
    } else if (call.method_name() == "getAutoStart") {
      const auto status = RegGetValueW(HKEY_CURRENT_USER, kRunKey, kRunValue,
                                       RRF_RT_REG_SZ, nullptr, nullptr, nullptr);
      if (status == ERROR_SUCCESS || status == ERROR_FILE_NOT_FOUND) {
        result->Success(flutter::EncodableValue(status == ERROR_SUCCESS));
      } else {
        result->Error("autostart_read", std::to_string(status));
      }
    } else if (call.method_name() == "setAutoStart") {
      if (!call.arguments()) {
        result->Error("invalid_arguments");
        return;
      }
      const auto* command = std::get_if<std::string>(call.arguments());
      std::optional<std::wstring> wide;
      if (command) {
        const int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                              command->c_str(), -1, nullptr, 0);
        // Windows limits a Run value command line to 260 characters.
        if (count <= 1 || count > 261) {
          result->Error("invalid_autostart_command");
          return;
        }
        wide.emplace(count, L'\0');
        MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, command->c_str(),
                            -1, wide->data(), count);
        wide->pop_back();
      } else if (!std::holds_alternative<bool>(*call.arguments()) ||
                 std::get<bool>(*call.arguments())) {
        result->Error("invalid_arguments");
        return;
      }
      const auto status = SetAutoStart(wide);
      if (status == ERROR_SUCCESS) {
        result->Success();
      } else {
        result->Error("autostart_write", std::to_string(status));
      }
    } else {
      result->NotImplemented();
    }
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([this]() {
    if (!start_in_tray_ || !AddTrayIcon()) Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (!storage_property_.empty()) {
    RemovePropW(GetHandle(), storage_property_.c_str());
  }
  RemoveTrayIcon();
  close_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == kActivateStorageWindow) {
    if (!close_allowed_) OpenFromTray();
    return 0;
  }
  if (taskbar_created_ != 0 && message == taskbar_created_ && tray_visible_) {
    if (!AddTrayIcon()) OpenFromTray();
    return 0;
  }
  if (message == kTrayMessage) {
    if (lparam == WM_LBUTTONUP) {
      OpenFromTray();
    } else if (lparam == WM_RBUTTONUP) {
      POINT cursor{};
      GetCursorPos(&cursor);
      HMENU menu = CreatePopupMenu();
      if (!menu) return 0;
      AppendMenuW(menu, MF_STRING, 1, L"\u041e\u0442\u043a\u0440\u044b\u0442\u044c NoteVibe");
      AppendMenuW(menu, MF_STRING, 2, L"\u0412\u044b\u0439\u0442\u0438");
      SetForegroundWindow(hwnd);
      const auto choice = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON,
                                         cursor.x, cursor.y, 0, hwnd, nullptr);
      DestroyMenu(menu);
      PostMessageW(hwnd, WM_NULL, 0, 0);
      if (choice == 1) OpenFromTray();
      if (choice == 2) PostMessageW(hwnd, WM_CLOSE, 1, 0);
    }
    return 0;
  }
  // Hold the native close until Dart has flushed editor buffers and encrypted
  // snapshots. Do not destroy the engine while asynchronous writes are pending.
  if (message == WM_CLOSE && close_guard_enabled_ && !close_allowed_ && close_channel_) {
    if (!close_pending_) {
      close_pending_ = true;
      close_channel_->InvokeMethod(wparam == 1 ? "requestExit" : "requestClose", nullptr);
    }
    return 0;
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
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
