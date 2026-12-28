#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <windowsx.h>
#include <wtsapi32.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "fonts.h"
#include "resource.h"

namespace {

constexpr UINT kTrayIconId = 1;
constexpr UINT kTrayMessage = WM_APP + 1;

// Commands of the tray icon menu. tool/prova_area_notifica.ps1 sends kTrayQuit.
constexpr UINT kTrayOpen = 40001;
constexpr UINT kTrayQuit = 40002;

// Marks the window while it is hidden, for ShowHiddenInstance.
constexpr wchar_t kHiddenProperty[] = L"OpenSessionForge.nascosta";

UINT ShowMessage() {
  static const UINT message =
      RegisterWindowMessageW(L"OpenSessionForge.mostra");
  return message;
}

// Explorer sends it when the taskbar is created again and the icons are lost.
UINT TaskbarCreatedMessage() {
  static const UINT message = RegisterWindowMessageW(L"TaskbarCreated");
  return message;
}

NOTIFYICONDATAW TrayIconData(HWND window) {
  NOTIFYICONDATAW data = {sizeof(data)};
  data.hWnd = window;
  data.uID = kTrayIconId;
  return data;
}

}  // namespace

bool ShowHiddenInstance() {
  HWND hidden = nullptr;
  EnumWindows(
      [](HWND window, LPARAM found) -> BOOL {
        if (!GetPropW(window, kHiddenProperty)) {
          return TRUE;
        }
        *reinterpret_cast<HWND*>(found) = window;
        return FALSE;
      },
      reinterpret_cast<LPARAM>(&hidden));
  if (!hidden) {
    return false;
  }
  // Only the program the user has just started may hand over the foreground.
  DWORD process = 0;
  GetWindowThreadProcessId(hidden, &process);
  AllowSetForegroundWindow(process);
  return PostMessageW(hidden, ShowMessage(), 0, 0) != FALSE;
}

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

// The base destructor no longer reaches OnDestroy of this class.
FlutterWindow::~FlutterWindow() { RemoveTrayIcon(); }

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
  system_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "osf/sistema",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "osf/finestra",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "caratteri") {
          result->Success(flutter::EncodableValue(InstalledFonts()));
          return;
        }
        if (call.method_name() == "riduci") {
          ShowWindow(GetHandle(), SW_MINIMIZE);
          result->Success();
          return;
        }
        if (call.method_name() == "mostra") {
          ShowFromTray();
          result->Success();
          return;
        }
        const auto* flag = std::get_if<bool>(call.arguments());
        if (call.method_name() == "nascondi" && flag) {
          HideToTray(*flag);
          result->Success();
          return;
        }
        if (call.method_name() != "schermoIntero" || !flag) {
          result->NotImplemented();
          return;
        }
        SetFullScreen(*flag);
        result->Success();
      });
  WTSRegisterSessionNotification(GetHandle(), NOTIFY_FOR_THIS_SESSION);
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
  WTSUnRegisterSessionNotification(GetHandle());
  system_channel_ = nullptr;
  window_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::SetFullScreen(bool full_screen) {
  HWND window = GetHandle();
  if (!window || full_screen == full_screen_) {
    return;
  }
  if (full_screen) {
    MONITORINFO monitor = {sizeof(MONITORINFO)};
    placement_before_.length = sizeof(WINDOWPLACEMENT);
    if (!GetWindowPlacement(window, &placement_before_) ||
        !GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
                        &monitor)) {
      return;
    }
    style_before_ = GetWindowLongPtr(window, GWL_STYLE);
    SetWindowLongPtr(
        window, GWL_STYLE,
        style_before_ & ~static_cast<LONG_PTR>(WS_OVERLAPPEDWINDOW));
    const RECT& area = monitor.rcMonitor;
    SetWindowPos(window, HWND_TOP, area.left, area.top, area.right - area.left,
                 area.bottom - area.top, SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
  } else {
    SetWindowLongPtr(window, GWL_STYLE, style_before_);
    SetWindowPlacement(window, &placement_before_);
    SetWindowPos(window, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                     SWP_FRAMECHANGED);
  }
  full_screen_ = full_screen;
}

bool FlutterWindow::AddTrayIcon(bool notify) {
  HWND window = GetHandle();
  NOTIFYICONDATAW data = TrayIconData(window);
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kTrayMessage;
  data.hIcon = static_cast<HICON>(LoadImageW(
      GetModuleHandle(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON),
      LR_SHARED));
  wcscpy_s(data.szTip, L"OpenSessionForge");
  if (!Shell_NotifyIconW(NIM_ADD, &data)) {
    return false;
  }
  data.uVersion = NOTIFYICON_VERSION_4;
  Shell_NotifyIconW(NIM_SETVERSION, &data);
  if (notify) {
    data.uFlags = NIF_INFO;
    data.dwInfoFlags = NIIF_INFO;
    wcscpy_s(data.szInfoTitle, L"OpenSessionForge \u00e8 ancora aperta");
    wcscpy_s(data.szInfo,
             L"Le sessioni restano collegate. Un clic sull'icona riapre la "
             L"finestra, il tasto destro permette di uscire.");
    Shell_NotifyIconW(NIM_MODIFY, &data);
  }
  return true;
}

void FlutterWindow::RemoveTrayIcon() {
  if (!in_tray_) {
    return;
  }
  in_tray_ = false;
  HWND window = GetHandle();
  if (window) {
    RemovePropW(window, kHiddenProperty);
    NOTIFYICONDATAW data = TrayIconData(window);
    Shell_NotifyIconW(NIM_DELETE, &data);
  }
}

void FlutterWindow::HideToTray(bool notify) {
  HWND window = GetHandle();
  if (!window || in_tray_) {
    return;
  }
  if (!AddTrayIcon(notify)) {
    ShowWindow(window, SW_MINIMIZE);
    return;
  }
  in_tray_ = true;
  SetPropW(window, kHiddenProperty, reinterpret_cast<HANDLE>(1));
  ShowWindow(window, SW_HIDE);
}

void FlutterWindow::ShowFromTray() {
  HWND window = GetHandle();
  if (!window || !in_tray_) {
    return;
  }
  // SW_SHOW keeps the window maximized or full screen, as it was.
  ShowWindow(window, IsIconic(window) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(window);
  RemoveTrayIcon();
  flutter_controller_->ForceRedraw();
}

void FlutterWindow::ShowTrayMenu(int x, int y) {
  HWND window = GetHandle();
  HMENU menu = CreatePopupMenu();
  if (!menu) {
    return;
  }
  AppendMenuW(menu, MF_STRING, kTrayOpen, L"Apri OpenSessionForge");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kTrayQuit, L"Esci");
  SetMenuDefaultItem(menu, kTrayOpen, FALSE);
  // Without the foreground the menu would stay open when clicking elsewhere.
  SetForegroundWindow(window);
  TrackPopupMenu(menu, TPM_RIGHTBUTTON | TPM_BOTTOMALIGN, x, y, 0, window,
                 nullptr);
  PostMessageW(window, WM_NULL, 0, 0);
  DestroyMenu(menu);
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

  if (message == ShowMessage()) {
    ShowFromTray();
    return 0;
  }
  if (message == TaskbarCreatedMessage() && in_tray_) {
    if (!AddTrayIcon(false)) {
      ShowFromTray();
    }
    return 0;
  }

  switch (message) {
    case WM_DESTROY:
      // The base class forgets the handle before calling OnDestroy.
      RemoveTrayIcon();
      break;
    case kTrayMessage:
      switch (LOWORD(lparam)) {
        case NIN_SELECT:
        case NIN_KEYSELECT:
        case NIN_BALLOONUSERCLICK:
          ShowFromTray();
          break;
        case WM_CONTEXTMENU:
          ShowTrayMenu(GET_X_LPARAM(wparam), GET_Y_LPARAM(wparam));
          break;
      }
      return 0;
    case WM_COMMAND:
      if (LOWORD(wparam) == kTrayOpen) {
        ShowFromTray();
        return 0;
      }
      if (LOWORD(wparam) == kTrayQuit && window_channel_) {
        // Dart stops the recordings and sends the last changes, then quits.
        window_channel_->InvokeMethod("esci", nullptr);
        return 0;
      }
      break;
    case WM_WTSSESSION_CHANGE:
      if (wparam == WTS_SESSION_LOCK && system_channel_) {
        system_channel_->InvokeMethod("bloccato", nullptr);
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
