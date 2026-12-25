@echo off
rem Creates a "Music Player" shortcut in this folder to the built Windows app.
setlocal
set "APP_DIR=%~dp0build\windows\x64\runner\Release"
set "APP_LINK=%~dp0Music Player.lnk"

if not exist "%APP_DIR%\music_player.exe" (
  echo The app is not built yet. Run: flutter build windows --release
  pause
  exit /b 1
)

powershell -NoProfile -Command "$ErrorActionPreference = 'Stop'; $s = (New-Object -ComObject WScript.Shell).CreateShortcut($env:APP_LINK); $s.TargetPath = Join-Path $env:APP_DIR 'music_player.exe'; $s.WorkingDirectory = $env:APP_DIR; $s.Save()"
if errorlevel 1 (
  echo Could not create the shortcut.
  pause
  exit /b 1
)
echo Created "%APP_LINK%"
