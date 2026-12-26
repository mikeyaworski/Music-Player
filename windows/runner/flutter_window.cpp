#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"
#include "utils.h"

namespace {

std::wstring ToWide(const std::string& s) {
  int size = ::MultiByteToWideChar(CP_UTF8, 0, s.data(),
                                   static_cast<int>(s.size()), nullptr, 0);
  std::wstring out(size, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                        out.data(), size);
  return out;
}

template <typename T>
T Get(const flutter::EncodableMap& map, const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return T{};
  const T* value = std::get_if<T>(&it->second);
  return value ? *value : T{};
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {
  if (big_icon_) ::DestroyIcon(big_icon_);
  if (small_icon_) ::DestroyIcon(small_icon_);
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
  SetUpChannel();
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

void FlutterWindow::SetUpChannel() {
  media_controls_ = std::make_unique<MediaControls>(GetHandle());
  taskbar_buttons_ = std::make_unique<TaskbarButtons>(GetHandle());
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "music_player/windows",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "pickFolder" ||
        call.method_name() == "pickFile" ||
        call.method_name() == "pickSongList" ||
        call.method_name() == "pickSaveFile") {
      const auto* name = std::get_if<std::string>(call.arguments());
      std::wstring path = call.method_name() == "pickFolder"
                              ? PickFolder(GetHandle())
                          : call.method_name() == "pickSongList"
                              ? PickSongList(GetHandle())
                              : PickZip(GetHandle(), name ? ToWide(*name) : L"");
      if (path.empty()) {
        result->Success();
      } else {
        result->Success(
            flutter::EncodableValue(Utf8FromUtf16(path.c_str())));
      }
    } else if (call.method_name() == "showInFolder" ||
               call.method_name() == "openFolder") {
      const auto* path = std::get_if<std::string>(call.arguments());
      bool ok = path && (call.method_name() == "openFolder"
                             ? OpenFolder(GetHandle(), ToWide(*path))
                             : ShowInFolder(ToWide(*path)));
      result->Success(flutter::EncodableValue(ok));
    } else if (call.method_name() == "openLink") {
      const auto* link = std::get_if<std::string>(call.arguments());
      bool ok = link && OpenLink(GetHandle(), ToWide(*link));
      result->Success(flutter::EncodableValue(ok));
    } else if (call.method_name() == "nowPlaying") {
      const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
      if (args) {
        media_controls_->Update(ToWide(Get<std::string>(*args, "title")),
                                ToWide(Get<std::string>(*args, "artist")),
                                ToWide(Get<std::string>(*args, "album")),
                                Get<bool>(*args, "playing"));
        taskbar_buttons_->Update(!Get<std::string>(*args, "title").empty(),
                                 Get<bool>(*args, "playing"));
      }
      result->Success();
    } else if (call.method_name() == "restart") {
      const auto* path = std::get_if<std::string>(call.arguments());
      bool ok = path && Restart(ToWide(*path));
      result->Success(flutter::EncodableValue(ok));
    } else if (call.method_name() == "showIcon") {
      const auto* color = std::get_if<std::string>(call.arguments());
      if (color) ShowIcon(*color);
      result->Success();
    } else if (call.method_name() == "refreshIcons") {
      RefreshIcons();
      result->Success();
    } else if (call.method_name() == "claimKeys") {
      const auto* claim = std::get_if<bool>(call.arguments());
      media_controls_->ClaimKeys(claim && *claim);
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
}

bool FlutterWindow::Restart(const std::wstring& program) {
  // The new copy gives way to a visible window, but waits for a hidden one.
  ::ShowWindow(GetHandle(), SW_HIDE);
  STARTUPINFOW startup = {sizeof(startup)};
  PROCESS_INFORMATION process = {};
  if (!::CreateProcessW(program.c_str(), nullptr, nullptr, nullptr, FALSE, 0,
                        nullptr, nullptr, &startup, &process)) {
    ::ShowWindow(GetHandle(), SW_SHOW);
    return false;
  }
  // Lets it come to the front once it has a window.
  ::AllowSetForegroundWindow(process.dwProcessId);
  ::CloseHandle(process.hThread);
  ::CloseHandle(process.hProcess);
  ::PostMessage(GetHandle(), WM_CLOSE, 0, 0);
  return true;
}

void FlutterWindow::ShowIcon(const std::string& color) {
  const int id = color == "blue"    ? IDI_BLUE_ICON
                 : color == "green" ? IDI_GREEN_ICON
                 : color == "red"   ? IDI_RED_ICON
                                    : IDI_APP_ICON;
  const UINT dpi = ::GetDpiForWindow(GetHandle());
  auto show = [&](WPARAM kind, int metric, HICON& icon) {
    const int size = ::GetSystemMetricsForDpi(metric, dpi);
    auto fresh = static_cast<HICON>(
        ::LoadImageW(::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(id),
                     IMAGE_ICON, size, size, LR_DEFAULTCOLOR));
    if (!fresh) return;
    ::SendMessageW(GetHandle(), WM_SETICON, kind,
                   reinterpret_cast<LPARAM>(fresh));
    if (icon) ::DestroyIcon(icon);
    icon = fresh;
  };
  show(ICON_BIG, SM_CXICON, big_icon_);
  show(ICON_SMALL, SM_CXSMICON, small_icon_);
  pinned_icons_.Show(id);
}

void FlutterWindow::SendButton(const char* name) {
  if (!channel_) return;
  channel_->InvokeMethod(
      "button",
      std::make_unique<flutter::EncodableValue>(std::string(name)));
}

void FlutterWindow::OnDestroy() {
  channel_ = nullptr;
  media_controls_ = nullptr;
  taskbar_buttons_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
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

  if (taskbar_buttons_) {
    if (auto button = taskbar_buttons_->Handle(message, wparam)) {
      SendButton(*button == TaskbarButtons::kPlayPause ? "toggle"
                 : *button == TaskbarButtons::kNext    ? "next"
                                                       : "previous");
      return 0;
    }
  }

  switch (message) {
    case WM_HOTKEY:
      SendButton(wparam == MediaControls::kPlayPauseKey ? "toggle"
                 : wparam == MediaControls::kNextKey    ? "next"
                                                        : "previous");
      return 0;
    case MediaControls::kButtonMessage: {
      static constexpr const char* kNames[] = {"play", "pause", "next",
                                               "previous"};
      if (wparam < 4) SendButton(kNames[wparam]);
      return 0;
    }
    case WM_GETMINMAXINFO: {
      double scale = ::GetDpiForWindow(hwnd) / 96.0;
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      info->ptMinTrackSize.x = static_cast<LONG>(380 * scale);
      info->ptMinTrackSize.y = static_cast<LONG>(480 * scale);
      return 0;
    }
    case WM_ACTIVATEAPP:
      // Pinning the app takes a click outside of it.
      if (wparam) pinned_icons_.Refresh();
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
