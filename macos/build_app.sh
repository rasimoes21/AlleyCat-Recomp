#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Rodrigo Simoes (macOS 27 port)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

SDKROOT="$(xcrun --sdk macosx27.3 --show-sdk-path)"
if [[ ! -d "$SDKROOT" ]]; then
  echo "error: macOS 27.3 SDK not found" >&2
  exit 1
fi

PYTHON_BIN="python3"
if command -v /opt/homebrew/bin/python3 >/dev/null 2>&1; then
  PYTHON_BIN="/opt/homebrew/bin/python3"
fi

BUILD_DIR="$ROOT/build"
APP_DIR="$BUILD_DIR/AlleyCat.app"
CACHE_DIR="${TMPDIR:-/tmp}/alleycat-build-cache"
mkdir -p "$BUILD_DIR" "$CACHE_DIR/clang" "$CACHE_DIR/metal" "$CACHE_DIR/spm-cache" "$CACHE_DIR/spm-config" "$CACHE_DIR/spm-sec" "$CACHE_DIR/tmp"

echo "==> [1/6] Generating hand_entries.c (260 routines)"
"$PYTHON_BIN" "$ROOT/tools/hand_entries.py" "$ROOT/src/game" "$ROOT/src/macos_bridge/hand_entries.c"

echo "==> [2/6] Compiling Metal 4 shaders -> default.metallib (SDK 27.3)"
xcrun -sdk macosx27.3 metal \
  -std=metal4.0 \
  -mmacosx-version-min=27.0 \
  -fmodules-cache-path="$CACHE_DIR/metal" \
  -c "$ROOT/macos/Sources/AlleyCatEngine/Shaders/CGAShaders.metal" \
  -o "$BUILD_DIR/CGAShaders.air"

mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
xcrun -sdk macosx27.3 metallib \
  "$BUILD_DIR/CGAShaders.air" \
  -o "$APP_DIR/Contents/Resources/default.metallib"
rm -f "$BUILD_DIR/CGAShaders.air"

echo "==> [3/6] Generating AppIcon.icns"
"$PYTHON_BIN" "$ROOT/macos/generate_icon.py" "$APP_DIR/Contents/Resources/AppIcon.icns"

echo "==> [4/6] Building SwiftPM release executable (arm64-apple-macosx27.0)"
SPM_FLAGS=(
  --disable-sandbox
  --cache-path "$CACHE_DIR/spm-cache"
  --config-path "$CACHE_DIR/spm-config"
  --security-path "$CACHE_DIR/spm-sec"
  -c release
  --arch arm64
  -Xswiftc -target -Xswiftc arm64-apple-macosx27.0
  -Xcc -target -Xcc arm64-apple-macosx27.0
  -Xcc -mmacosx-version-min=27.0
)

TMPDIR="$CACHE_DIR/tmp" CLANG_MODULE_CACHE_PATH="$CACHE_DIR/clang" \
  swift build "${SPM_FLAGS[@]}"

BIN_PATH="$(TMPDIR="$CACHE_DIR/tmp" CLANG_MODULE_CACHE_PATH="$CACHE_DIR/clang" swift build "${SPM_FLAGS[@]}" --show-bin-path)"
cp "$BIN_PATH/AlleyCat" "$APP_DIR/Contents/MacOS/AlleyCat"
chmod +x "$APP_DIR/Contents/MacOS/AlleyCat"

if [[ -d "$BIN_PATH/AlleyCat_AlleyCatEngine.bundle" ]]; then
  rm -rf "$APP_DIR/Contents/Resources/AlleyCat_AlleyCatEngine.bundle"
  cp -R "$BIN_PATH/AlleyCat_AlleyCatEngine.bundle" "$APP_DIR/Contents/Resources/"
fi

echo "==> [5/6] Writing Info.plist & compiling headless cat_test_release"
cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>pt_BR</string>
    <key>CFBundleDisplayName</key>
    <string>Alley Cat</string>
    <key>CFBundleExecutable</key>
    <string>AlleyCat</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.rasimoes21.alleycat</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Alley Cat</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>27.0</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.arcade-games</string>
    <key>LSSupportsGameMode</key>
    <true/>
    <key>GCSupportsControllerUserInteraction</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <false/>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>exe</string>
                <string>EXE</string>
            </array>
            <key>CFBundleTypeName</key>
            <string>DOS Executable (CAT.EXE)</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
        </dict>
    </array>
</dict>
</plist>
PLIST

clang -std=c11 -O2 -arch arm64 \
  -isysroot "$SDKROOT" \
  -mmacosx-version-min=27.0 \
  -fmodules-cache-path="$CACHE_DIR/clang" \
  -include stddef.h \
  -DCAT_RELEASE \
  -Wno-unused-label -Wno-unused-variable \
  -I"$ROOT/src/cpu" -I"$ROOT/src/pc" -I"$ROOT/src/game" -I"$ROOT/src/app" \
  "$ROOT/src/cpu/"*.c \
  "$ROOT/src/pc/"*.c \
  "$ROOT/src/game/"*.c \
  "$ROOT/src/macos_bridge/hand_entries.c" \
  "$ROOT/src/app/test_main.c" \
  "$ROOT/src/app/game_file.c" \
  "$ROOT/src/app/png_write.c" \
  -o "$BUILD_DIR/cat_test_release"

echo "==> [6/6] Code signing AlleyCat.app (Hardened Runtime)"
codesign --force --deep --sign - --options runtime "$APP_DIR"
codesign --verify --deep --strict --verbose=2 "$APP_DIR"

echo "Done:"
echo "  App bundle : $APP_DIR"
echo "  CLI test   : $BUILD_DIR/cat_test_release"
