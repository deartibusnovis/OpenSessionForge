#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>
#include <string>

#include "flutter_window.h"
#include "utils.h"

// Centra la finestra nell'area di lavoro del monitor che la contiene, riducendola se non ci sta.
static void CentraFinestra(HWND finestra) {
  MONITORINFO info = {sizeof(info)};
  if (!::GetMonitorInfo(::MonitorFromWindow(finestra, MONITOR_DEFAULTTOPRIMARY), &info)) {
    return;
  }
  RECT rett;
  ::GetWindowRect(finestra, &rett);
  const RECT& area = info.rcWork;
  const LONG area_l = area.right - area.left;
  const LONG area_a = area.bottom - area.top;
  const LONG l = (std::min)(rett.right - rett.left, area_l * 95 / 100);
  const LONG a = (std::min)(rett.bottom - rett.top, area_a * 95 / 100);
  ::SetWindowPos(finestra, nullptr, area.left + (area_l - l) / 2,
                 area.top + (area_a - a) / 2, l, a,
                 SWP_NOZORDER | SWP_NOACTIVATE);
}

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Nascosta vicino all'orologio: chi rilancia l'app vuole quella finestra, non una seconda copia.
  if (ShowHiddenInstance()) {
    return EXIT_SUCCESS;
  }

  // Finche' l'app e' aperta esiste questo nome: installer e disinstallatore (installer/) chiedono di
  // chiuderla prima di toccarne i file. Lo libera Windows alla fine del processo.
  ::CreateMutexW(nullptr, FALSE, L"OpenSessionForge-in-uso");

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1440, 880);
  // Il numero arriva da pubspec.yaml tramite la build, senza il contatore dopo il "+".
  const std::wstring titolo = L"OpenSessionForge " +
                              std::to_wstring(FLUTTER_VERSION_MAJOR) + L"." +
                              std::to_wstring(FLUTTER_VERSION_MINOR) + L"." +
                              std::to_wstring(FLUTTER_VERSION_PATCH);
  if (!window.Create(titolo, origin, size)) {
    return EXIT_FAILURE;
  }
  CentraFinestra(window.GetHandle());
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
