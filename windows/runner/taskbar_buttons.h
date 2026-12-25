#ifndef RUNNER_TASKBAR_BUTTONS_H_
#define RUNNER_TASKBAR_BUTTONS_H_

#include <windows.h>

#include <shobjidl.h>
#include <winrt/base.h>

#include <optional>

// The previous, play/pause and next buttons under the window's preview that
// appears when the mouse is over the taskbar button.
class TaskbarButtons {
 public:
  enum Button { kPrevious = 1, kPlayPause, kNext };

  explicit TaskbarButtons(HWND window);
  ~TaskbarButtons();

  // Without a song the buttons are grayed out.
  void Update(bool has_song, bool playing);

  // To be called with every message of the window. Returns the button if the
  // message was a click on one.
  std::optional<Button> Handle(UINT message, WPARAM wparam);

 private:
  bool Send();

  HWND window_;
  UINT created_message_;
  winrt::com_ptr<ITaskbarList3> taskbar_;
  HICON previous_, play_, pause_, next_;
  bool added_ = false, has_song_ = false, playing_ = false;
};

#endif  // RUNNER_TASKBAR_BUTTONS_H_
