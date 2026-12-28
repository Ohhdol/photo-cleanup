#!/bin/bash
# Installs Photo Cleanup, or updates it to the newest release.
#
# It downloads the app from this project's GitHub Releases, checks the file, puts the app in
# Applications and opens it. It never asks for a password and does not touch your photos.
#
# To install somewhere else, set PHOTO_CLEANUP_DIR to a folder.
set -euo pipefail

FROM="https://github.com/Ohhdol/photo-cleanup/releases/latest/download"
ID="io.github.ohhdol.photocleanup"
NAME="Photo Cleanup.app"

korean() { case "$(defaults read -g AppleLanguages 2>/dev/null | tr -d ' "\n(')" in ko*) return 0 ;; *) return 1 ;; esac; }
if korean; then KO=1; else KO=0; fi
say() { if [ "$KO" = 1 ]; then echo "$2"; else echo "$1"; fi; }
stop() { say "$1" "$2" >&2; exit 1; }
id_of() { /usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$1/Contents/Info.plist" 2>/dev/null || true; }

# Everything is inside a function, so a download that is cut off half way runs nothing.
main() {
  [ "$(uname -s)" = Darwin ] || stop "Photo Cleanup is a Mac app." "사진 정리는 Mac용 앱입니다."
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ] || stop "Photo Cleanup needs macOS 15 or later." "macOS 15 이상이 필요합니다."
  ! pgrep -x CleanApp >/dev/null || stop "Photo Cleanup is open. Quit it and run this again." "사진 정리가 열려 있습니다. 종료한 뒤 다시 실행해 주세요."

  local dir="${PHOTO_CLEANUP_DIR:-/Applications}"
  if [ -z "${PHOTO_CLEANUP_DIR:-}" ] && [ ! -w "$dir" ]; then dir="$HOME/Applications"; fi
  mkdir -p "$dir"
  local app="$dir/$NAME"
  if [ -e "$app" ] && [ "$(id_of "$app")" != "$ID" ]; then
    stop "There is a different app at $app. Nothing was changed." "$app 에 다른 앱이 있습니다. 아무것도 바꾸지 않았습니다."
  fi

  WORK="$(mktemp -d "$dir/.photo-cleanup.XXXXXX")"
  trap 'rm -rf "$WORK"' EXIT

  say "Downloading Photo Cleanup..." "사진 정리를 받는 중..."
  local f
  for f in Photo-Cleanup.zip Photo-Cleanup.zip.sha256; do
    curl --proto '=https' --tlsv1.2 -fsSL --retry 2 -o "$WORK/$f" "$FROM/$f" ||
      stop "The download failed. Check your internet connection and try again." "받지 못했습니다. 인터넷 연결을 확인하고 다시 해 주세요."
  done
  (cd "$WORK" && shasum -a 256 -c Photo-Cleanup.zip.sha256 >/dev/null 2>&1) ||
    stop "The downloaded file is damaged. Nothing was installed." "받은 파일이 손상되었습니다. 아무것도 설치하지 않았습니다."
  ditto -x -k "$WORK/Photo-Cleanup.zip" "$WORK/new"
  { [ "$(id_of "$WORK/new/$NAME")" = "$ID" ] && codesign --verify --strict "$WORK/new/$NAME" 2>/dev/null; } ||
    stop "The downloaded app is not complete. Nothing was installed." "받은 앱이 온전하지 않습니다. 아무것도 설치하지 않았습니다."

  # The old version is only removed once the new one is in place.
  if [ -e "$app" ]; then mv "$app" "$WORK/old.app"; fi
  if ! mv "$WORK/new/$NAME" "$app"; then
    if [ -e "$WORK/old.app" ]; then mv "$WORK/old.app" "$app"; fi
    stop "The app could not be put in $dir." "$dir 에 앱을 넣지 못했습니다."
  fi
  say "Installed: $app" "설치했습니다: $app"
  open "$app" || true
}
main "$@"
