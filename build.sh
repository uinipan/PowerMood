#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
MODE="${1:-}"
if [[ "$MODE" != "" && "$MODE" != "--test" ]]; then
  echo "用法: ./build.sh [--test]" >&2
  exit 2
fi
mkdir -p build
STAGE=$(mktemp -d "$PWD/build/.stage.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/PowerMood.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
echo "▶ 编译 PowerMood…"
swiftc -O -target "$(uname -m)-apple-macos12.0" -o "$APP/Contents/MacOS/PowerMood" main.swift EnergyCheck.swift -framework AppKit -framework IOKit -framework UserNotifications
cp Info.plist "$APP/Contents/Info.plist"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
plutil -lint "$APP/Contents/Info.plist"
codesign --force -s - "$APP"
codesign --verify --strict "$APP"
if [[ "$MODE" == "--test" ]]; then
  "$APP/Contents/MacOS/PowerMood" --self-test
fi
rm -rf build/PowerMood.app
mv "$APP" build/PowerMood.app
echo "构建完成，运行 open build/PowerMood.app"
