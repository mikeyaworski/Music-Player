#include "taskbar_buttons.h"

#include <cmath>
#include <vector>

namespace {

enum class Shape { kPrevious, kPlay, kPause, kNext };

// Coordinates go from 0 to 1.
bool Covers(Shape shape, double x, double y) {
  if (y < 0.15 || y > 0.85) return false;
  // A triangle pointing right, from its upright side at x0 to its tip at x1.
  auto triangle = [&](double x0, double x1) {
    return x >= x0 && std::abs(y - 0.5) <= 0.35 * (x1 - x) / (x1 - x0);
  };
  auto bar = [&](double x0, double x1) { return x >= x0 && x <= x1; };
  switch (shape) {
    case Shape::kPlay:
      return triangle(0.24, 0.86);
    case Shape::kPause:
      return bar(0.22, 0.41) || bar(0.59, 0.78);
    case Shape::kPrevious:
      x = 1 - x;
      [[fallthrough]];
    case Shape::kNext:
      return triangle(0.16, 0.7) || bar(0.7, 0.84);
  }
  return false;
}

// Drawn here in the size that the screen needs.
HICON Draw(Shape shape, int size, bool light_taskbar) {
  constexpr int kSamples = 8;
  const DWORD color = light_taskbar ? 0x000000 : 0xFFFFFF;
  std::vector<DWORD> pixels(size * size);
  for (int i = 0; i < size * size; i++) {
    int hits = 0;
    for (int s = 0; s < kSamples * kSamples; s++) {
      hits += Covers(shape, (i % size + (s % kSamples + 0.5) / kSamples) / size,
                     (i / size + (s / kSamples + 0.5) / kSamples) / size);
    }
    DWORD alpha = hits * 255 / (kSamples * kSamples);
    pixels[i] = alpha << 24 | color;
  }
  std::vector<BYTE> mask((size + 15) / 16 * 2 * size);
  ICONINFO info{};
  info.fIcon = TRUE;
  info.hbmColor = ::CreateBitmap(size, size, 1, 32, pixels.data());
  info.hbmMask = ::CreateBitmap(size, size, 1, 1, mask.data());
  HICON icon = ::CreateIconIndirect(&info);
  ::DeleteObject(info.hbmColor);
  ::DeleteObject(info.hbmMask);
  return icon;
}

bool LightTaskbar() {
  DWORD light = 0, size = sizeof(light);
  ::RegGetValueW(
      HKEY_CURRENT_USER,
      L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
      L"SystemUsesLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &size);
  return light != 0;
}

}  // namespace

TaskbarButtons::TaskbarButtons(HWND window)
    : window_(window),
      created_message_(::RegisterWindowMessageW(L"TaskbarButtonCreated")) {
  int size = ::GetSystemMetricsForDpi(SM_CXSMICON, ::GetDpiForWindow(window));
  bool light = LightTaskbar();
  previous_ = Draw(Shape::kPrevious, size, light);
  play_ = Draw(Shape::kPlay, size, light);
  pause_ = Draw(Shape::kPause, size, light);
  next_ = Draw(Shape::kNext, size, light);
}

TaskbarButtons::~TaskbarButtons() {
  for (HICON icon : {previous_, play_, pause_, next_}) ::DestroyIcon(icon);
}

void TaskbarButtons::Update(bool has_song, bool playing) {
  if (has_song == has_song_ && playing == playing_) return;
  has_song_ = has_song;
  playing_ = playing;
  if (added_) Send();
}

std::optional<TaskbarButtons::Button> TaskbarButtons::Handle(UINT message,
                                                             WPARAM wparam) {
  if (message == created_message_) {
    // Also sent when Explorer restarts, which forgets the buttons.
    added_ = false;
    taskbar_ = nullptr;
    if (SUCCEEDED(::CoCreateInstance(CLSID_TaskbarList, nullptr,
                                     CLSCTX_INPROC_SERVER,
                                     IID_PPV_ARGS(taskbar_.put()))) &&
        SUCCEEDED(taskbar_->HrInit())) {
      added_ = Send();
    }
  } else if (message == WM_COMMAND && HIWORD(wparam) == THBN_CLICKED) {
    int id = LOWORD(wparam);
    if (id >= kPrevious && id <= kNext) return static_cast<Button>(id);
  }
  return std::nullopt;
}

bool TaskbarButtons::Send() {
  auto button = [&](Button id, HICON icon, const wchar_t* tip) {
    THUMBBUTTON b{};
    b.dwMask = THB_ICON | THB_TOOLTIP | THB_FLAGS;
    b.iId = id;
    b.hIcon = icon;
    ::wcscpy_s(b.szTip, tip);
    b.dwFlags = has_song_ ? THBF_ENABLED : THBF_DISABLED;
    return b;
  };
  THUMBBUTTON buttons[] = {
      button(kPrevious, previous_, L"Previous"),
      playing_ ? button(kPlayPause, pause_, L"Pause")
               : button(kPlayPause, play_, L"Play"),
      button(kNext, next_, L"Next"),
  };
  return SUCCEEDED(added_ ? taskbar_->ThumbBarUpdateButtons(window_, 3, buttons)
                          : taskbar_->ThumbBarAddButtons(window_, 3, buttons));
}
