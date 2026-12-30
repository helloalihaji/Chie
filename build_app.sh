#!/bin/zsh
set -euo pipefail

PROJECT_DIR="${0:A:h}"
BUILD_DIR="$PROJECT_DIR/Build"
APP_BUNDLE="$BUILD_DIR/Chie.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICONSET_DIR="$PROJECT_DIR/work/AppIcon.iconset"
MASTER_ICON="$PROJECT_DIR/work/AppIcon-1024.png"
ARM_BUILD_DIR="$PROJECT_DIR/.build/arm64"
INTEL_BUILD_DIR="$PROJECT_DIR/.build/x86_64"
ARM_BINARY="$ARM_BUILD_DIR/out/Products/Release/PromptFloat"
INTEL_BINARY="$INTEL_BUILD_DIR/out/Products/Release/PromptFloat"

export CLANG_MODULE_CACHE_PATH="$PROJECT_DIR/work/clang-module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PROJECT_DIR/work/swiftpm-module-cache"

cd "$PROJECT_DIR"

if [[ ! -d "$PROJECT_DIR/Vendor/TinyTranslate.xcframework" ]]; then
    "$PROJECT_DIR/Scripts/build_tinytranslate.sh"
fi

XCFRAMEWORK_LIB=$(find "$PROJECT_DIR/Vendor/TinyTranslate.xcframework" -name "libtinytranslate.a" | head -n 1)
BUILD_UNIVERSAL=0
if [[ -n "$XCFRAMEWORK_LIB" ]] && lipo -info "$XCFRAMEWORK_LIB" 2>/dev/null | grep -q "x86_64"; then
    BUILD_UNIVERSAL=1
fi

# Release scratch directories can outlive source changes when SwiftPM's build
# database is restored or has a future timestamp. Recreate them so the app
# bundle can never ship stale executables under new version metadata.
rm -rf "$ARM_BUILD_DIR" "$INTEL_BUILD_DIR"

CLANG_MODULE_CACHE_PATH="$PROJECT_DIR/work/clang-module-cache-arm64" \
SWIFTPM_MODULECACHE_OVERRIDE="$PROJECT_DIR/work/swiftpm-module-cache-arm64" \
swift build --disable-sandbox -c release \
    --triple arm64-apple-macosx14.0 \
    --scratch-path "$ARM_BUILD_DIR"

if [[ "$BUILD_UNIVERSAL" -eq 1 ]]; then
    CLANG_MODULE_CACHE_PATH="$PROJECT_DIR/work/clang-module-cache-x86_64" \
    SWIFTPM_MODULECACHE_OVERRIDE="$PROJECT_DIR/work/swiftpm-module-cache-x86_64" \
    swift build --disable-sandbox -c release \
        --triple x86_64-apple-macosx14.0 \
        --scratch-path "$INTEL_BUILD_DIR"
fi

rm -rf "$APP_BUNDLE" "$BUILD_DIR/Hover.app" "$BUILD_DIR/PromptFloat.app" "$ICONSET_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$PROJECT_DIR/work"
touch "$BUILD_DIR/.metadata_never_index" "$PROJECT_DIR/work/.metadata_never_index"

if [[ "$BUILD_UNIVERSAL" -eq 1 ]]; then
    lipo -create \
        "$ARM_BINARY" \
        "$INTEL_BINARY" \
        -output "$MACOS_DIR/Chie"
else
    cp "$ARM_BINARY" "$MACOS_DIR/Chie"
fi
cp "Packaging/Info.plist" "$CONTENTS_DIR/Info.plist"
cp "$PROJECT_DIR/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
if [[ -d "$PROJECT_DIR/Resources/TinyTranslate" ]]; then
    rm -rf "$RESOURCES_DIR/TinyTranslate"
    cp -R "$PROJECT_DIR/Resources/TinyTranslate" "$RESOURCES_DIR/TinyTranslate"
fi
if [[ -f "$PROJECT_DIR/Resources/dictionary.sqlite" ]]; then
    cp "$PROJECT_DIR/Resources/dictionary.sqlite" "$RESOURCES_DIR/dictionary.sqlite"
fi

SIGN_IDENTITY="${PROMPTFLOAT_SIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
    SIGN_IDENTITY="$("$PROJECT_DIR/Scripts/ensure_local_signing_cert.sh" "Hover Local Dev")"
fi

if [[ "$SIGN_IDENTITY" == "-" ]]; then
    codesign --force --deep --sign - "$APP_BUNDLE"
elif [[ "$SIGN_IDENTITY" == *"Developer ID"* ]]; then
    codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
else
    codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
fi

echo "$APP_BUNDLE"
