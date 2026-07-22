#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
APP_PATH="build/TranslatorPopupDemo.app"
CONTENTS_PATH="$APP_PATH/Contents"
MACOS_PATH="$CONTENTS_PATH/MacOS"
RESOURCES_PATH="$CONTENTS_PATH/Resources"

pkill -f "$MACOS_PATH/TranslatorPopupDemo" 2>/dev/null || true

rm -rf "$APP_PATH"
mkdir -p "$MACOS_PATH" "$RESOURCES_PATH"

swiftc \
  Sources/TranslatorPopupDemo/main.swift \
  -o "$MACOS_PATH/TranslatorPopupDemo" \
  -framework AppKit \
  -framework ApplicationServices \
  -framework Carbon

cp Info.plist "$CONTENTS_PATH/Info.plist"
if [ -d Resources ]; then
  cp -R Resources/. "$RESOURCES_PATH/"
fi
xattr -cr build
find "$APP_PATH" -print0 | xargs -0 xattr -c
xattr -c "$APP_PATH"
for attr in com.apple.FinderInfo com.apple.ResourceFork com.apple.provenance "com.apple.fileprovider.fpfs#P"; do
  xattr -dr "$attr" "$APP_PATH" 2>/dev/null || true
done
while IFS= read -r -d '' path; do
  xattr -d com.apple.FinderInfo "$path" 2>/dev/null || true
  xattr -d com.apple.ResourceFork "$path" 2>/dev/null || true
  xattr -d com.apple.provenance "$path" 2>/dev/null || true
  xattr -d "com.apple.fileprovider.fpfs#P" "$path" 2>/dev/null || true
done < <(find "$APP_PATH" -print0)
rm -rf "$CONTENTS_PATH/_CodeSignature"
while IFS= read -r -d '' path; do
  xattr -d com.apple.FinderInfo "$path" 2>/dev/null || true
  xattr -d com.apple.ResourceFork "$path" 2>/dev/null || true
  xattr -d com.apple.provenance "$path" 2>/dev/null || true
  xattr -d "com.apple.fileprovider.fpfs#P" "$path" 2>/dev/null || true
done < <(find "$APP_PATH" -print0)
codesign --force --deep --sign - "$APP_PATH" >/dev/null
open -n "$APP_PATH"
