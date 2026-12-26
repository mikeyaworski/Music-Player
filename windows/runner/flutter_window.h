#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

#include "media_controls.h"
#include "pinned_icons.h"
#include "taskbar_buttons.h"
#include "win32_window.h"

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

  // Folder picker, media keys and now-playing info for the Dart side.
  void SetUpChannel();
  // Starts [program], a newer version of this one, and closes the window.
  bool Restart(const std::wstring& program);
  void SendButton(const char* name);
  // Shows the app's icon in this accent color on the window, the
  // taskbar and what is pinned.
  void ShowIcon(const std::string& color);
  HICON big_icon_ = nullptr, small_icon_ = nullptr;
  PinnedIcons pinned_icons_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::unique_ptr<MediaControls> media_controls_;
  std::unique_ptr<TaskbarButtons> taskbar_buttons_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
