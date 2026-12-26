#include "pinned_icons.h"

#include <shlobj.h>
#include <shobjidl.h>
#include <winrt/base.h>

#include <string>

namespace {

std::wstring FolderPath(REFKNOWNFOLDERID id) {
  PWSTR path = nullptr;
  std::wstring result;
  if (SUCCEEDED(::SHGetKnownFolderPath(id, KF_FLAG_DEFAULT, nullptr, &path))) {
    result = path;
  }
  ::CoTaskMemFree(path);
  return result;
}

bool SamePath(const wchar_t* a, const wchar_t* b) {
  return ::CompareStringOrdinal(a, -1, b, -1, TRUE) == CSTR_EQUAL;
}

// Sets the icon of a shortcut to |program|. Leaves those to anything else alone,
// and those for which the user chose an icon from another file.
bool SetIcon(const std::wstring& shortcut, const wchar_t* program, int icon) {
  auto link = winrt::try_create_instance<IShellLinkW>(CLSID_ShellLink);
  if (!link) return false;
  auto file = link.try_as<IPersistFile>();
  if (!file || FAILED(file->Load(shortcut.c_str(), STGM_READWRITE))) {
    return false;
  }
  wchar_t target[MAX_PATH] = L"", from[MAX_PATH] = L"";
  int index = 0;
  if (FAILED(link->GetPath(target, MAX_PATH, nullptr, 0)) ||
      !SamePath(target, program) ||
      FAILED(link->GetIconLocation(from, MAX_PATH, &index))) {
    return false;
  }
  if (from[0] && !SamePath(from, program)) return false;
  // A negative number is a resource ID.
  if (from[0] && index == -icon) return false;
  if (FAILED(link->SetIconLocation(program, -icon)) ||
      FAILED(file->Save(shortcut.c_str(), TRUE))) {
    return false;
  }
  ::SHChangeNotify(SHCNE_UPDATEITEM, SHCNF_PATHW, shortcut.c_str(), nullptr);
  return true;
}

}  // namespace

void PinnedIcons::Show(int icon) {
  icon_ = icon;
  Update(true);
}

void PinnedIcons::Refresh() {
  if (icon_) Update(false);
}

void PinnedIcons::Update(bool all) {
  wchar_t program[MAX_PATH];
  const DWORD length = ::GetModuleFileNameW(nullptr, program, MAX_PATH);
  if (length == 0 || length >= MAX_PATH) return;

  // Pinning to the Start menu puts a shortcut among the user's programs.
  std::wstring folders[] = {FolderPath(FOLDERID_UserPinned),
                            FolderPath(FOLDERID_Programs)};
  if (!folders[0].empty()) folders[0] += L"\\TaskBar";
  bool any = false;
  for (int i = 0; i < 2; i++) {
    WIN32_FILE_ATTRIBUTE_DATA info;
    if (folders[i].empty() ||
        !::GetFileAttributesExW(folders[i].c_str(), GetFileExInfoStandard,
                                &info)) {
      continue;
    }
    if (!all && ::CompareFileTime(&info.ftLastWriteTime, &changed_[i]) == 0) {
      continue;
    }
    changed_[i] = info.ftLastWriteTime;
    WIN32_FIND_DATAW found;
    HANDLE search =
        ::FindFirstFileW((folders[i] + L"\\*.lnk").c_str(), &found);
    if (search == INVALID_HANDLE_VALUE) continue;
    do {
      any |= SetIcon(folders[i] + L"\\" + found.cFileName, program, icon_);
    } while (::FindNextFileW(search, &found));
    ::FindClose(search);
  }
  // The taskbar otherwise goes on showing the icon that it has in memory.
  if (any) {
    ::SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, nullptr, nullptr);
  }
}
