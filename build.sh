#!/bin/zsh
# Builds Tuck.app. `./build.sh` installs it into /Applications and opens it;
# `./build.sh --no-install` only builds into ./build.
set -e
cd "$(dirname "$0")"
APP=build/Tuck.app
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 -target arm64-apple-macosx13.0 Sources/*.swift -o "$APP/Contents/MacOS/Tuck"
cp Info.plist "$APP/Contents/Info.plist"

# App icon: draw the 1024px master, then every size macOS wants.
swiftc -target arm64-apple-macosx13.0 tools/icon.swift -o build/icon-tool
build/icon-tool build/icon-1024.png
SET=build/AppIcon.iconset
mkdir -p "$SET"
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon-1024.png --out "$SET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) build/icon-1024.png --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o "$APP/Contents/Resources/AppIcon.icns"

# A stable signing identity keeps the Accessibility permission across rebuilds.
IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')
codesign --force --sign "${IDENTITY:--}" "$APP"

if [[ "$1" != "--no-install" ]]; then
  pkill -x Tuck 2>/dev/null || true
  sleep 1.5   # let it quit properly: it switches hidden icons back on first
  rm -rf /Applications/Tuck.app
  cp -R "$APP" /Applications/Tuck.app
  open /Applications/Tuck.app || { sleep 2; open /Applications/Tuck.app; }
  echo "Installed /Applications/Tuck.app"
fi
