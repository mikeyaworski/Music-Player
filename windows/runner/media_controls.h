#ifndef RUNNER_MEDIA_CONTROLS_H_
#define RUNNER_MEDIA_CONTROLS_H_

#include <windows.h>

#include <memory>
#include <string>

// Shows the current song in the Windows media overlay and receives media keys.
class MediaControls {
 public:
  // Posted to the window when a button is pressed; wparam is a Button.
  static constexpr UINT kButtonMessage = WM_APP + 1;
  enum Button { kPlay, kPause, kNext, kPrevious };

  explicit MediaControls(HWND window);
  ~MediaControls();

  void Update(const std::wstring& title, const std::wstring& artist,
              const std::wstring& album, bool playing);

  // While claimed, the media keys reach this window even if Windows would
  // rather give them to another player.
  void ClaimKeys(bool claim);
  static constexpr int kPlayPauseKey = 1, kNextKey = 2, kPreviousKey = 3;

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

// Shows the system folder picker. Returns an empty string if cancelled.
std::wstring PickFolder(HWND owner);

// Asks for a ZIP to open, or with a |save_as| name for where to save one.
// Returns an empty string if cancelled.
std::wstring PickZip(HWND owner, const std::wstring& save_as);

// Asks for a CSV file, or a ZIP of those. Returns an empty string if cancelled.
std::wstring PickSongList(HWND owner);

// Opens Explorer in the file's folder with the file selected.
bool ShowInFolder(const std::wstring& file);

// Makes Explorer read the icons of programs again, such as this one's.
void RefreshIcons();

// Opens a folder in Explorer.
bool OpenFolder(HWND owner, const std::wstring& folder);

// Opens a web page in the browser.
bool OpenLink(HWND owner, const std::wstring& link);

#endif  // RUNNER_MEDIA_CONTROLS_H_
