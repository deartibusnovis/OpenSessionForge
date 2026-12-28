#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "win32_window.h"

// Brings back the window of a copy of the app that is hidden next to the clock.
// Returns false when there is none, so a new copy can start.
bool ShowHiddenInstance();

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Tells Dart when the Windows session is locked, so it can lock the vault.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      system_channel_;

  // Lets Dart switch the window to full screen and back.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_channel_;

  // Removes the frame and covers the whole monitor, or restores the window
  // exactly as it was.
  void SetFullScreen(bool full_screen);

  // Hides the window and leaves an icon next to the clock. If Windows refuses
  // the icon the window is minimized instead, so it can always be reached.
  void HideToTray(bool notify);

  // Shows the window again, in front, and removes the icon.
  void ShowFromTray();

  bool AddTrayIcon(bool notify);
  void RemoveTrayIcon();
  void ShowTrayMenu(int x, int y);

  bool in_tray_ = false;

  bool full_screen_ = false;
  LONG_PTR style_before_ = 0;
  WINDOWPLACEMENT placement_before_ = {sizeof(WINDOWPLACEMENT)};
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
