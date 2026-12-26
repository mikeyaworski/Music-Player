#include "media_controls.h"

#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <systemmediatransportcontrolsinterop.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.h>

using winrt::Windows::Media::MediaPlaybackStatus;
using winrt::Windows::Media::MediaPlaybackType;
using winrt::Windows::Media::SystemMediaTransportControls;
using winrt::Windows::Media::SystemMediaTransportControlsButton;
using winrt::Windows::Media::
    SystemMediaTransportControlsButtonPressedEventArgs;

struct MediaControls::Impl {
  SystemMediaTransportControls controls{nullptr};
  winrt::event_token token{};
  HWND window = nullptr;
  bool claimed = false;
};

// Media controls are optional (some Windows editions lack them), so failures
// leave the player working without them.
MediaControls::MediaControls(HWND window) : impl_(std::make_unique<Impl>()) {
  impl_->window = window;
  try {
    auto interop =
        winrt::get_activation_factory<SystemMediaTransportControls,
                                      ISystemMediaTransportControlsInterop>();
    winrt::check_hresult(interop->GetForWindow(
        window, winrt::guid_of<SystemMediaTransportControls>(),
        winrt::put_abi(impl_->controls)));
    auto& c = impl_->controls;
    c.IsPlayEnabled(true);
    c.IsPauseEnabled(true);
    c.IsNextEnabled(true);
    c.IsPreviousEnabled(true);
    c.IsEnabled(false);
    // Arrives on another thread, so hand it over to the window's thread.
    impl_->token = c.ButtonPressed(
        [window](const SystemMediaTransportControls&,
                 const SystemMediaTransportControlsButtonPressedEventArgs& e) {
          Button button;
          switch (e.Button()) {
            case SystemMediaTransportControlsButton::Play:
              button = kPlay;
              break;
            case SystemMediaTransportControlsButton::Pause:
              button = kPause;
              break;
            case SystemMediaTransportControlsButton::Next:
              button = kNext;
              break;
            case SystemMediaTransportControlsButton::Previous:
              button = kPrevious;
              break;
            default:
              return;
          }
          ::PostMessage(window, kButtonMessage, button, 0);
        });
  } catch (const winrt::hresult_error&) {
    impl_->controls = nullptr;
  }
}

MediaControls::~MediaControls() {
  ClaimKeys(false);
  if (!impl_->controls) return;
  try {
    impl_->controls.ButtonPressed(impl_->token);
    impl_->controls.IsEnabled(false);
  } catch (const winrt::hresult_error&) {
  }
}

void MediaControls::Update(const std::wstring& title,
                           const std::wstring& artist,
                           const std::wstring& album, bool playing) {
  auto& c = impl_->controls;
  if (!c) return;
  try {
    c.IsEnabled(!title.empty());
    c.PlaybackStatus(title.empty() ? MediaPlaybackStatus::Closed
                     : playing     ? MediaPlaybackStatus::Playing
                                   : MediaPlaybackStatus::Paused);
    auto display = c.DisplayUpdater();
    display.ClearAll();
    if (!title.empty()) {
      display.Type(MediaPlaybackType::Music);
      display.MusicProperties().Title(title);
      display.MusicProperties().Artist(artist);
      display.MusicProperties().AlbumTitle(album);
    }
    display.Update();
  } catch (const winrt::hresult_error&) {
  }
}

void MediaControls::ClaimKeys(bool claim) {
  if (claim == impl_->claimed) return;
  impl_->claimed = claim;
  constexpr int kKeys[][2] = {{kPlayPauseKey, VK_MEDIA_PLAY_PAUSE},
                              {kNextKey, VK_MEDIA_NEXT_TRACK},
                              {kPreviousKey, VK_MEDIA_PREV_TRACK}};
  for (const auto& key : kKeys) {
    if (claim) {
      // Fails if another app claimed the key. It then still arrives through
      // the system media controls whenever Windows picks this app.
      ::RegisterHotKey(impl_->window, key[0], MOD_NOREPEAT, key[1]);
    } else {
      ::UnregisterHotKey(impl_->window, key[0]);
    }
  }
}

namespace {

// Returns the chosen path, or an empty string if cancelled.
std::wstring ShowDialog(IFileDialog* dialog, HWND owner) {
  DWORD options = 0;
  dialog->GetOptions(&options);
  dialog->SetOptions(options | FOS_FORCEFILESYSTEM);
  winrt::com_ptr<IShellItem> item;
  if (FAILED(dialog->Show(owner)) || FAILED(dialog->GetResult(item.put()))) {
    return L"";
  }
  PWSTR path = nullptr;
  if (FAILED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) return L"";
  std::wstring result(path);
  ::CoTaskMemFree(path);
  return result;
}

}  // namespace

std::wstring PickZip(HWND owner, const std::wstring& save_as) {
  winrt::com_ptr<IFileDialog> dialog;
  if (FAILED(::CoCreateInstance(
          save_as.empty() ? CLSID_FileOpenDialog : CLSID_FileSaveDialog,
          nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(dialog.put())))) {
    return L"";
  }
  const COMDLG_FILTERSPEC types[] = {{L"ZIP", L"*.zip"}};
  dialog->SetFileTypes(1, types);
  dialog->SetDefaultExtension(L"zip");
  if (!save_as.empty()) dialog->SetFileName(save_as.c_str());
  return ShowDialog(dialog.get(), owner);
}

std::wstring PickSongList(HWND owner) {
  winrt::com_ptr<IFileDialog> dialog;
  if (FAILED(::CoCreateInstance(CLSID_FileOpenDialog, nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(dialog.put())))) {
    return L"";
  }
  const COMDLG_FILTERSPEC types[] = {{L"CSV, ZIP", L"*.csv;*.zip"}};
  dialog->SetFileTypes(1, types);
  return ShowDialog(dialog.get(), owner);
}

std::wstring PickFolder(HWND owner) {
  winrt::com_ptr<IFileOpenDialog> dialog;
  if (FAILED(::CoCreateInstance(CLSID_FileOpenDialog, nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(dialog.put())))) {
    return L"";
  }
  DWORD options = 0;
  dialog->GetOptions(&options);
  dialog->SetOptions(options | FOS_PICKFOLDERS);
  dialog->SetTitle(L"Choose your music folder");
  return ShowDialog(dialog.get(), owner);
}

bool ShowInFolder(const std::wstring& file) {
  PIDLIST_ABSOLUTE item = ::ILCreateFromPathW(file.c_str());
  if (!item) return false;
  HRESULT hr = ::SHOpenFolderAndSelectItems(item, 0, nullptr, 0);
  ::ILFree(item);
  return SUCCEEDED(hr);
}

void RefreshIcons() {
  wchar_t program[MAX_PATH];
  const DWORD length = ::GetModuleFileNameW(nullptr, program, MAX_PATH);
  if (length > 0 && length < MAX_PATH) {
    ::SHChangeNotify(SHCNE_UPDATEITEM, SHCNF_PATHW, program, nullptr);
  }
  ::SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, nullptr, nullptr);
}

bool OpenFolder(HWND owner, const std::wstring& folder) {
  // "explore" only ever opens folders; it can't run a program.
  auto result = reinterpret_cast<INT_PTR>(::ShellExecuteW(
      owner, L"explore", folder.c_str(), nullptr, nullptr, SW_SHOWNORMAL));
  return result > 32;
}

bool OpenLink(HWND owner, const std::wstring& link) {
  // "open" could also run a program, so accept nothing but web pages.
  if (link.rfind(L"https://", 0) != 0) return false;
  auto result = reinterpret_cast<INT_PTR>(::ShellExecuteW(
      owner, L"open", link.c_str(), nullptr, nullptr, SW_SHOWNORMAL));
  return result > 32;
}
