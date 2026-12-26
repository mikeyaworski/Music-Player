#ifndef RUNNER_PINNED_ICONS_H_
#define RUNNER_PINNED_ICONS_H_

#include <windows.h>

// Keeps the icons that the user pinned to the taskbar or the Start menu in the
// accent color. Windows shows what the shortcut behind a pin says, whatever icon
// the window has.
class PinnedIcons {
 public:
  // Shows the icon with this resource ID from now on.
  void Show(int icon);

  // Does the same for what was pinned since. Quick if nothing was.
  void Refresh();

 private:
  void Update(bool all);

  int icon_ = 0;
  // When something was last added to or removed from each of the folders.
  FILETIME changed_[2] = {};
};

#endif  // RUNNER_PINNED_ICONS_H_
