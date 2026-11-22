#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="NoTahoe"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

EXTRA_FLAGS=()
if [[ -n "${SWIFT_BUILD_FLAGS:-}" ]]; then
    # shellcheck disable=SC2206
    EXTRA_FLAGS=(${SWIFT_BUILD_FLAGS})
fi

cd "$ROOT_DIR"

echo "Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

if [[ "${1:-}" == "--native" ]]; then
    echo "Building $APP_NAME (native release)..."
    swift build -c release ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"}
    BIN_PATH="$(swift build -c release ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"} --show-bin-path)/$APP_NAME"
    cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
else
    echo "Building $APP_NAME (universal: arm64 + x86_64)..."
    swift build -c release --arch arm64 ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"}
    ARM64_BIN="$(swift build -c release --arch arm64 ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"} --show-bin-path)/$APP_NAME"

    swift build -c release --arch x86_64 ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"}
    X86_64_BIN="$(swift build -c release --arch x86_64 ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"} --show-bin-path)/$APP_NAME"

    lipo -create "$ARM64_BIN" "$X86_64_BIN" -output "$MACOS_DIR/$APP_NAME"
fi

cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
if [[ -n "${APP_VERSION:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VERSION" "$CONTENTS_DIR/Info.plist"
fi
if [[ -n "${APP_BUILD:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $APP_BUILD" "$CONTENTS_DIR/Info.plist"
fi
if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi
printf "APPL????" > "$CONTENTS_DIR/PkgInfo"

echo "Signing $APP_BUNDLE (ad-hoc, non-sandboxed)..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "Done: $APP_BUNDLE"
file "$MACOS_DIR/$APP_NAME"
