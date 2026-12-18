#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
test "$(uname -m)" = arm64
export MACOSX_DEPLOYMENT_TARGET=14.0
cargo build --locked --release
APP=build/PasteAnything.app
BIN="$APP/Contents/MacOS/PasteAnything"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp App/Info.plist "$APP/Contents/Info.plist"
xcrun swift scripts/Icon.swift
iconutil -c icns build/PasteAnything.iconset -o "$APP/Contents/Resources/PasteAnything.icns"
xcrun clang -Os -c App/System.c -o build/system.o
xcrun swiftc -swift-version 5 -Osize -whole-module-optimization -import-objc-header App/Core.h App/*.swift \
  build/system.o target/release/libpasteanything.a -framework Carbon -framework AppKit \
  -framework ServiceManagement -framework ApplicationServices -Xlinker -dead_strip -o "$BIN"
strip -x "$BIN"
codesign --force --sign - --identifier app.serenbuild.PasteAnything "$APP"
codesign --verify --strict --verbose=2 "$APP"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto "$APP" "$stage/PasteAnything.app"
ln -s /Applications "$stage/Applications"
hdiutil create -ov -srcfolder "$stage" -volname PasteAnything -format UDZO build/PasteAnything-0.1.0-arm64.dmg
hdiutil verify build/PasteAnything-0.1.0-arm64.dmg
