#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
TEST=0
ARCHES=("$(uname -m)")
for arg in "$@"; do
  case "$arg" in
    --test) TEST=1 ;;
    --universal) ARCHES=(arm64 x86_64) ;;
    *) echo "Usage: ./build.sh [--test] [--universal]" >&2; exit 2 ;;
  esac
done
mkdir -p build
STAGE=$(mktemp -d "$PWD/build/.stage.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/PowerMood.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
echo "▶ 编译 PowerMood…"
BIN="$APP/Contents/MacOS/PowerMood"
SLICES=()
for arch in "${ARCHES[@]}"; do
  swiftc -O -whole-module-optimization -target "$arch-apple-macos12.0" -o "$STAGE/$arch" Sources/*.swift Tests/*.swift -framework AppKit -framework IOKit -framework UserNotifications
  SLICES+=("$STAGE/$arch")
done
lipo -create "${SLICES[@]}" -output "$BIN"
lipo "$BIN" -verify_arch "${ARCHES[@]}"
cp Info.plist "$APP/Contents/Info.plist"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
plutil -lint "$APP/Contents/Info.plist"
codesign --force -s - "$APP"
codesign --verify --strict "$APP"
if (( TEST )); then
  "$BIN" --self-test --zh
  "$BIN" --self-test --en
fi
rm -rf build/PowerMood.app
mv "$APP" build/PowerMood.app
echo "构建完成，运行 open build/PowerMood.app"
