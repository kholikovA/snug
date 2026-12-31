#!/bin/zsh
# Builds Snug.app. `./build.sh` installs it into /Applications and opens it;
# `./build.sh --no-install` only builds into ./build; `--release` makes the public zip.
set -e
cd "$(dirname "$0")"
APP=build/Snug.app
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 -target arm64-apple-macosx13.0 Sources/*.swift -o "$APP/Contents/MacOS/Snug"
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

# `./build.sh --release` makes the public download: signed ad hoc, so it carries nobody's
# name, and zipped into ./dist. People who download it open it once through
# System Settings > Privacy & Security > Open Anyway.
if [[ "$1" == "--release" ]]; then
  VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
  codesign --force --sign - "$APP"
  mkdir -p dist
  rm -f "dist/Snug-$VERSION.zip" dist/Snug.zip
  ditto -c -k --keepParent "$APP" "dist/Snug.zip"
  echo "Release: dist/Snug.zip (version $VERSION)"
  exit 0
fi

# A stable signing identity keeps the folder permission across rebuilds.
IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')
codesign --force --sign "${IDENTITY:--}" "$APP"

if [[ "$1" != "--no-install" ]]; then
  pkill -x Snug 2>/dev/null || true
  sleep 1.5   # let it quit properly: it switches hidden icons back on first
  rm -rf /Applications/Snug.app
  cp -R "$APP" /Applications/Snug.app
  open /Applications/Snug.app || { sleep 2; open /Applications/Snug.app; }
  echo "Installed /Applications/Snug.app"
fi
