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
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$APP_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"
PACKAGE_ARCHIVE="$DIST_DIR/${APP_NAME}-0.1.0-macos.zip"
DMG_STAGING_DIR="$DIST_DIR/dmg-staging"
DMG_IMAGE="$DIST_DIR/${APP_NAME}-0.1.0-macos.dmg"
APP_ICON_SOURCE="$ROOT_DIR/Resources/AppIcon.icns"
APP_ICON_NAME="AppIcon.icns"
SWIFTTERM_SOURCE_DIR="$ROOT_DIR/Vendor/SwiftTerm/Sources/SwiftTerm"
SWIFTTERM_BUILD_DIR="$ROOT_DIR/.build/direct/SwiftTerm"
LOCAL_CONNECTIONS_FILE="$HOME/Library/Application Support/$APP_NAME/connections.json"

clear_local_server_info_for_package() {
  mkdir -p "$(dirname "$LOCAL_CONNECTIONS_FILE")"
  printf '[]\n' >"$LOCAL_CONNECTIONS_FILE"
}

if [[ "$MODE" != "package" && "$MODE" != "--package" && "$MODE" != "archive" && "$MODE" != "--archive" && "$MODE" != "dmg" && "$MODE" != "--dmg" ]]; then
  pkill -x "$APP_NAME" >/dev/null 2>&1 || true
else
  clear_local_server_info_for_package
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS" "$APP_RESOURCES"

build_app_binary() {
  if swift build; then
    BUILD_BINARY="$(swift build --show-bin-path)/$APP_NAME"
    cp "$BUILD_BINARY" "$APP_BINARY"
    return
  fi

  echo "swift build failed; trying direct swiftc fallback for the current Command Line Tools setup." >&2

  SDK_PATH="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null || true)"
  if [[ ! -d "$SDK_PATH" ]]; then
    SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX13.3.sdk"
  fi

  ARCH="$(uname -m)"
  SWIFT_TARGET="$ARCH-apple-macos13.0"

  DIRECT_BUILD_DIR="$ROOT_DIR/.build/direct"
  MODULE_CACHE_DIR="$ROOT_DIR/.build/module-cache"
  mkdir -p "$DIRECT_BUILD_DIR" "$MODULE_CACHE_DIR"

  SWIFTTERM_LINK_FLAGS=()
  if [[ -d "$SWIFTTERM_SOURCE_DIR" ]]; then
    mkdir -p "$SWIFTTERM_BUILD_DIR"
    SWIFTTERM_SOURCES=()
    while IFS= read -r -d '' source_file; do
      SWIFTTERM_SOURCES+=("$source_file")
    done < <(find "$SWIFTTERM_SOURCE_DIR" \
      -path "$SWIFTTERM_SOURCE_DIR/iOS/*" -prune -o \
      -type f -name '*.swift' -print0)

    swiftc \
      -parse-as-library \
      -emit-module \
      -emit-module-path "$SWIFTTERM_BUILD_DIR/SwiftTerm.swiftmodule" \
      -emit-library \
      -static \
      -module-name SwiftTerm \
      -module-cache-path "$MODULE_CACHE_DIR" \
      -sdk "$SDK_PATH" \
      -target "$SWIFT_TARGET" \
      -o "$SWIFTTERM_BUILD_DIR/libSwiftTerm.a" \
      "${SWIFTTERM_SOURCES[@]}"

    SWIFTTERM_LINK_FLAGS=(-I "$SWIFTTERM_BUILD_DIR" -L "$SWIFTTERM_BUILD_DIR" -lSwiftTerm)
  fi

  swiftc \
    -module-cache-path "$MODULE_CACHE_DIR" \
    -sdk "$SDK_PATH" \
    -target "$SWIFT_TARGET" \
    "${SWIFTTERM_LINK_FLAGS[@]}" \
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

if [[ -f "$APP_ICON_SOURCE" ]]; then
  cp "$APP_ICON_SOURCE" "$APP_RESOURCES/$APP_ICON_NAME"
fi

cat >"$INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>CFBundleName</key>
  <string>$APP_NAME</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.developer-tools</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>NSLocalNetworkUsageDescription</key>
  <string>SShell needs local network access to connect to SSH servers on private IP addresses.</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

/usr/bin/codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true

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
  --package|package|--archive|archive)
    rm -f "$PACKAGE_ARCHIVE"
    (cd "$DIST_DIR" && /usr/bin/ditto -c -k --keepParent "$APP_NAME.app" "$PACKAGE_ARCHIVE")
    echo "Packaged $APP_BUNDLE"
    echo "Archive $PACKAGE_ARCHIVE"
    ;;
  --dmg|dmg)
    rm -rf "$DMG_STAGING_DIR"
    mkdir -p "$DMG_STAGING_DIR"
    /usr/bin/ditto "$APP_BUNDLE" "$DMG_STAGING_DIR/$APP_NAME.app"
    ln -s /Applications "$DMG_STAGING_DIR/Applications"
    rm -f "$DMG_IMAGE"
    /usr/bin/hdiutil create \
      -volname "$APP_NAME" \
      -srcfolder "$DMG_STAGING_DIR" \
      -ov \
      -format UDZO \
      "$DMG_IMAGE"
    rm -rf "$DMG_STAGING_DIR"
    echo "Packaged $APP_BUNDLE"
    echo "DMG $DMG_IMAGE"
    ;;
  *)
    echo "usage: $0 [run|--debug|--logs|--telemetry|--verify|--package|--dmg]" >&2
    exit 2
    ;;
esac
