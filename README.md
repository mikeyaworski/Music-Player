# Music Player

An offline music player for Windows and Android. Pick a folder; it reads the
tags in the files, and plays them. No account, no artwork, no online lookups.

## What to know

- **Playlists** are plain `.m3u8` files in `<music folder>/Playlists`, with
  relative paths, so syncing the music folder (for example with Syncthing)
  syncs them too. If two devices change the same playlist, the app offers to
  merge the versions or keep one. The order you drag playlists into is kept in
  `order.txt` next to them.
- **The song index, queue and settings** are small JSON files in the app's own
  data folder on each device. They are not synced and can be rebuilt with
  Refresh.
- **Normalization** measures each song once (EBU R128) and adjusts its volume
  while playing. Music files are never changed.
- **Internet**: the Android app has no internet permission, so it cannot go
  online. On Windows the app makes no connections itself; Windows has no such
  permission to withhold, so block `music_player.exe` in the firewall if you
  want it enforced. The one online feature is the Windows-only YouTube
  importer, which runs your own `yt-dlp`.
- **The importer** takes a link to a video or a playlist. It needs `yt-dlp` and `ffmpeg` on the PATH. Files are named
  `Artist - Title [video id]`, and videos whose id is already in the library
  are skipped.
- **Media keys** on Windows are claimed while a song is loaded, so other
  players don't get them. This can be turned off in Settings.

## Building

Needs [Flutter](https://docs.flutter.dev/install) 3.50 or later.

Windows also needs the Visual Studio 2022 C++ build tools. The first build
downloads the official libmpv release from the mpv project and checks its
SHA-256.

    flutter build windows --release

The result is the whole folder `build/windows/x64/runner/Release`; keep its
files together.

Run `create-shortcut.bat` to get a `Music Player` shortcut to it in this folder.

Android also needs the Android SDK and JDK 17 or later:

    flutter build apk --release

The result is `build/app/outputs/flutter-apk/app-release.apk`. It is signed with
this computer's debug key. An update must be signed with the same key, so an APK
built on another computer won't install over it without uninstalling first.

macOS is not supported yet.

## Code

- `lib/core` – tags, library, playlists, queue, loudness, importer
- `lib/engine` – playback: libmpv on Windows, Media3 on Android
- `lib/ui` – screens
- `windows/runner/media_controls.cpp` – media keys, folder dialogs
- `android/app/src/main/kotlin` – Android playback service and file access
- `tool/make_icons.py` – draws the app icons

Run the tests with `flutter test`. They make no sound.
