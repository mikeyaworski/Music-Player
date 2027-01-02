# Music Player

An offline music player for Windows, macOS and Android. Pick a folder; it reads the
tags in the files, and plays them. No account, no artwork, no online lookups of songs.

## What to know

- **Playlists** are plain `.m3u8` files in `<music folder>/Playlists`, with
  relative paths, so syncing the music folder (for example with Syncthing)
  syncs them too. If two devices change the same playlist, the app offers to
  merge the versions or keep one. The order you drag playlists into is kept in
  `order.txt` next to them. The heart on a song puts it in the playlist
  `Liked`, which is a file like the others.
- **Sorting**: click a column's title to sort by it, again for the other way, and
  a third time for the playlist's own order. The sort button does the same where
  there are no columns. It is only for looking and playing: it doesn't change the
  playlist, and is forgotten when the app closes. When a song was added is kept in
  the playlist's file, in an `#ADDED:` line that other players skip. Songs added
  before the app did this, or by another program, have no date and go last.
- **Folders** group playlists, one level deep. They are folders on disk too, in
  `Playlists`. Drag a playlist onto one, or use **Move to folder…** in its menu.
  Folders can be dragged to any place among the playlists. Removing one keeps
  the playlists in it.
- **Archive** in a playlist's menu puts it out of the way, in
  `Playlists/Archive`. The archive is at the end of the list; playlists in it can
  be played, and restored to the folder they were in. Devices need version 1.9 or
  later to show playlists that are in a folder or the archive.
- **Android Auto** shows the playlists and songs, and can search them. Because the
  app isn't from Google Play, it has to be allowed once: in Android Auto's settings
  on the phone, tap the version ten times, then turn on **Unknown sources** in the
  developer settings in the menu at the top. After that it can be chosen under
  **Customize launcher**.
- **Edit details** in a song's menu changes its title, artist and album in the
  file itself. The new file is checked before it replaces the old one, and the
  audio stays as it is.
- **Clear player** leaves no song active, also after a restart. It empties the
  queue too, and can be undone right after. It is there while the music is paused:
  the ✕ next to the volume, or on a phone, swipe the bar at the bottom down or
  touch and hold it.
- **The app's icon** has the accent color. Android changes it once you leave the
  app, and may take it off the home screen; it is still among all apps then. On
  Windows and macOS it is the icon in the taskbar and the Dock while the app runs,
  and on Windows also what you pin to the taskbar or the Start menu. The program
  file itself is always purple.
- **YouTube**: a song's menu can search for alternatives by its title and artist,
  and open the video it came from if the file name ends in the video's ID, as in
  `Artist - Title [video id].m4a`. Both open in the browser.
- **The song index, queue and settings** are small JSON files in the app's own
  data folder on each device. They are not synced and can be rebuilt with
  Refresh.
- **Download later** is a list of songs to look for some other time. Each one
  opens a YouTube search in the browser. The button next to it
  searches YouTube or YouTube Music in the app instead, and imports the result
  you choose. You can change the text there and search again. The list is kept in
  `Config/download-later.txt` in the music folder, so it syncs too.
- **Keyboard**: the arrows, Page Up, Page Down, Home and End move through a list,
  Shift selects along the way, and Enter plays. When adding songs to playlists, the
  arrows move through the playlists and Enter ticks one. Shortcuts such as Ctrl+Up, which
  moves songs up in a playlist for as long as it is held, can be changed under
  Settings > Keyboard shortcuts. Changes are kept in `Config/shortcuts.txt` in
  the music folder, so they sync too. On a Mac, Cmd takes the place of Ctrl.
- **Export and import** in the menu put the playlists, their order, the settings
  and the loudness measurements in a ZIP, and bring them back. Songs, the queue
  and the volume aren't in it. Importing never deletes a playlist; for one that
  differs you choose between merging and replacing.
- **Control other devices**: turn this on in Settings on each of your devices, and
  those on the same Wi-Fi find each other. The button with the devices, next to the
  volume or on a phone in the player at the bottom, chooses the one to control. The
  player and the queue then show what that one plays, and songs you play or queue are
  played there. It needs to have the songs too, at the same place in its music
  folder. The app has to be open there, and a phone that isn't playing can't be
  found once its screen is off or the app is closed. **Refresh** in the list of
  devices asks them all again, and removes those that don't answer.
  The other device's song is also where the system shows music: on the lock screen
  and in the notifications of a phone, in Control Center on a Mac, and in the media
  overlay on Windows. The buttons there and the media keys then control that
  device. A phone's volume buttons do too, unless that is a phone as well.
  Only devices with the same secret find each other. The first one makes it, in
  `Config/remote-secret.txt` in the music folder, so devices that sync that folder
  share it. Whoever can read that file can control your players while on your
  network, so don't share the folder `Config` with others. If someone may have seen
  it, make a new one in Settings. They still can't read what they recorded of
  earlier connections. The secret is never sent, and all that is sent is encrypted.
  Nothing goes over the internet, and connections from there are refused. Others can
  only do what the player's buttons do, with songs that are in the music folder.
  All devices need a version after 1.20.0 to find each other.
  Windows may ask whether to allow the app on your network, which it needs.
- **Normalization** measures each song once (EBU R128) and adjusts its volume
  while playing. Music files are never changed.
- **Skipping silence**: the same measurement finds silence of a second or more at
  the start and end of songs, which is then left out of playback and the
  timeline. Both can be turned off in Settings.
- **Updates**: the app looks for a newer release on GitHub when it starts and
  twice a day, and shows a button if there is one. It only downloads and installs
  it once you confirm, and shows the links to the release and the file. Looking for updates is the only thing the app does online
  by itself, and can be turned off in Settings. On macOS the app has to be in the
  Applications folder for this, or another one that you can change.
- **The importer** takes links to videos, songs and playlists, several at a time if you like. It
  needs `yt-dlp` and `ffmpeg`: on Windows on the PATH, on a Mac
  for example from Homebrew, with `brew install yt-dlp ffmpeg`, and on Android in
  Termux, as below. Files are named
  `Artist - Title [video id]`, without quotes around the title, and videos whose id is already in the library
  are skipped.
- **Importing on Android** uses `yt-dlp`, `ffmpeg` and `deno` in
  [Termux](https://f-droid.org/packages/com.termux/), a separate app with a command
  line. The first time you import, the app shows what to do, and it is under
  **Set up importing** in Settings later. An import goes on with the screen off, but
  some phones only allow that once you turn battery optimization off for Termux.
  The setup installs `yt-dlp` from its `master` branch. To update it, run this in
  Termux; without `--force-reinstall` nothing happens between two releases, as the
  version stays the same:

      U=https://github.com/yt-dlp/yt-dlp/archive/master.tar.gz
      pip install --no-cache-dir --force-reinstall --no-deps $U && pip install "yt-dlp[default] @ $U"

  The `yt-dlp` that Termux packages itself works too:
  `pkg install python-yt-dlp yt-dlp-ejs`.
- **Spotify playlists** can be given to the importer too, by their link. They have
  to be public, but needn't be on your profile. Each song that isn't in your
  library yet, going by its artist and title, is looked up on YouTube Music and
  then YouTube, and only imported if the artist, title and length fit. The rest
  can go on the Download later list. Without an account, Spotify shows no more than
  100 songs of a playlist. For a longer one, use a CSV file as below, or connect your
  own account, for which you register a free app with Spotify. The account that
  registers it needs Premium.
  Spotify's own playlists stop at 100 songs even then.
- **Single songs on Spotify** can be imported by their link in the same way, which
  never needs an account.
- **CSV files** of playlists can be imported in the same way, whatever their length:
  those that [Exportify](https://exportify.app) and
  [TuneMyMusic](https://www.tunemymusic.com) make, also with several playlists in
  one file or as a ZIP, and others with columns for the title and artist.
- **Search for a song to import**, the globe at the top, searches
  YouTube or YouTube Music for whatever you type, and imports the result you choose.
  The result then has buttons to play the song and to show it in your library.
- **Replace…** in a song's menu looks for another version of it and
  imports the one you choose. You can then listen to both, and either keep the
  new one, which deletes the original and takes its place in your playlists and
  the queue, or discard it, which deletes the new one again.
- **Searches** in the app use `yt-dlp` too, only happen when you ask for one, and
  read a single page of results.
- **Hide song outside the app** in Settings keeps the title, artist and album off
  the lock screen, the notifications, Control Center and the Windows media
  overlay. They show "Music Player" and the buttons instead. On Android, the
  screen in the car doesn't show the current song then either, and from Android 13
  on the recent apps show no picture of the app. It is set on each device, so one
  that controls this one goes by its own setting.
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

    flutter build apk --release --target-platform android-arm64

This is for 64-bit ARM phones only. Without `--target-platform` the APK also holds
copies for old 32-bit phones and x86 emulators, and is almost three times as big.

The result is `build/app/outputs/flutter-apk/app-release.apk`. It is signed for
testing only: Android won't install it over a release, or the other way around.

macOS needs Xcode, and the build is for Apple Silicon only:

    flutter build macos --release

## Releases

To release, change the version in `pubspec.yaml` (also the number after the `+`)
and `lib/version.dart`, and push that to `master`. GitHub then builds everything,
runs the tests, and if all goes well creates the tag and the release. Commits that
leave the version alone don't build anything, except that a version whose build
failed is tried again with the next commit.

Only GitHub signs the APK. It gets the key from two repository secrets:
`ANDROID_KEY`, which is the keystore file as Base64 text with the key under the
alias `release`, and `ANDROID_KEY_PASSWORD`. Android only installs an update that
has the same signature, so never lose that key.

The Windows download is a zip: unpack it and start `music_player.exe`, keeping
the files together. The Mac app isn't notarized by Apple, so macOS blocks it the
first time; allow it under System Settings > Privacy & Security.

## Code

- `lib/core` – tags, library, playlists, queue, loudness, importer, Spotify
- `lib/engine` – playback: libmpv on Windows, Media3 on Android,
  AVAudioEngine on macOS
- `lib/controls.dart` – what the screens control: the player here or on another device
- `lib/remote.dart` – devices controlling each other; `lib/core/nearby.dart` finds
  them and `lib/core/secure_link.dart` encrypts
- `lib/system_controls.dart` – another device's song on the lock screen, in Control
  Center or in the Windows media overlay
- `lib/ui` – screens
- `windows/runner/media_controls.cpp` – media keys, folder dialogs
- `macos/Runner` – Mac playback, media keys, folder access
- `macos/Installer` – helper that replaces the sandboxed Mac app when updating
- `macos/Tools` – helper that runs yt-dlp and ffmpeg outside of the Mac app's sandbox
- `lib/termux.dart` – runs yt-dlp and ffmpeg in Termux on Android
- `android/app/src/main/kotlin` – Android playback service and file access
- `tool/make_icons.py` – draws the app icons

Run the tests with `flutter test`. They make no sound.
