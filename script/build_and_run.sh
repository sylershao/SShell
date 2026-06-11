#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="SShell"
BUNDLE_ID="com.sshell.app"
MIN_SYSTEM_VERSION="13.0"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_BINARY="$APP_MACOS/$APP_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"

pkill -x "$APP_NAME" >/dev/null 2>&1 || true

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS"

build_app_binary() {
  if swift build; then
    BUILD_BINARY="$(swift build --show-bin-path)/$APP_NAME"
    cp "$BUILD_BINARY" "$APP_BINARY"
    return
  fi

  echo "swift build failed; trying direct swiftc fallback for the current Command Line Tools setup." >&2

  SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX13.3.sdk"
  if [[ ! -d "$SDK_PATH" ]]; then
    SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
  fi

  ARCH="$(uname -m)"
  if [[ "$ARCH" == "arm64" && -f "$SDK_PATH/usr/lib/swift/Swift.swiftmodule/arm64e-apple-macos.swiftinterface" ]]; then
    SWIFT_TARGET="arm64e-apple-macos13.0"
  else
    SWIFT_TARGET="$ARCH-apple-macos13.0"
  fi

  DIRECT_BUILD_DIR="$ROOT_DIR/.build/direct"
  MODULE_CACHE_DIR="$ROOT_DIR/.build/module-cache"
  mkdir -p "$DIRECT_BUILD_DIR" "$MODULE_CACHE_DIR"

  swiftc \
    -module-cache-path "$MODULE_CACHE_DIR" \
    -sdk "$SDK_PATH" \
    -target "$SWIFT_TARGET" \
    -o "$DIRECT_BUILD_DIR/$APP_NAME" \
    "$ROOT_DIR"/Sources/SShell/App/*.swift \
    "$ROOT_DIR"/Sources/SShell/Models/*.swift \
    "$ROOT_DIR"/Sources/SShell/Stores/*.swift \
    "$ROOT_DIR"/Sources/SShell/Services/*.swift \
    "$ROOT_DIR"/Sources/SShell/Support/*.swift \
    "$ROOT_DIR"/Sources/SShell/Views/*.swift

  cp "$DIRECT_BUILD_DIR/$APP_NAME" "$APP_BINARY"
}

build_app_binary
chmod +x "$APP_BINARY"

cat >"$INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleName</key>
  <string>$APP_NAME</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

open_app() {
  /usr/bin/open -n "$APP_BUNDLE"
}

case "$MODE" in
  run)
    open_app
    ;;
  --debug|debug)
    lldb -- "$APP_BINARY"
    ;;
  --logs|logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
    ;;
  --telemetry|telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify|verify)
    open_app
    sleep 1
    pgrep -x "$APP_NAME" >/dev/null
    ;;
  *)
    echo "usage: $0 [run|--debug|--logs|--telemetry|--verify]" >&2
    exit 2
    ;;
esac
