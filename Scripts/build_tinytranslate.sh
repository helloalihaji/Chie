#!/bin/zsh
set -euo pipefail

PROJECT_DIR="${0:A:h:h}"
SRC_DIR="$PROJECT_DIR/work/tinytranslate-src"
OUT_XCFRAMEWORK="$PROJECT_DIR/Vendor/TinyTranslate.xcframework"
HEADERS_STAGE="$PROJECT_DIR/work/tinytranslate-headers"
LIB_STAGE="$PROJECT_DIR/work/tinytranslate-lib"
REPO_URL="https://github.com/dkaraush/tinytranslate.git"

mkdir -p "$PROJECT_DIR/work" "$PROJECT_DIR/Vendor"

if [[ ! -d "$SRC_DIR/.git" ]]; then
    rm -rf "$SRC_DIR"
    git clone --depth 1 --filter=blob:none --sparse "$REPO_URL" "$SRC_DIR"
fi
git -C "$SRC_DIR" sparse-checkout set include src

RUST_SYSROOT="$(rustc --print sysroot)"
HAS_ARM64=0
HAS_X86_64=0
[[ -d "$RUST_SYSROOT/lib/rustlib/aarch64-apple-darwin" ]] && HAS_ARM64=1
[[ -d "$RUST_SYSROOT/lib/rustlib/x86_64-apple-darwin" ]] && HAS_X86_64=1

if [[ "$HAS_ARM64" -eq 0 && "$HAS_X86_64" -eq 0 ]]; then
    echo "error: no macOS rustlib target found in $RUST_SYSROOT/lib/rustlib" >&2
    exit 1
fi

rm -rf "$LIB_STAGE" "$HEADERS_STAGE" "$OUT_XCFRAMEWORK"
mkdir -p "$LIB_STAGE" "$HEADERS_STAGE"

LIBS=()

if [[ "$HAS_ARM64" -eq 1 ]]; then
    echo "Building tinytranslate for aarch64-apple-darwin..."
    MACOSX_DEPLOYMENT_TARGET=14.0 cargo build \
        --manifest-path "$SRC_DIR/Cargo.toml" \
        --release \
        --features c-api \
        --target aarch64-apple-darwin
    ARM_LIB="$SRC_DIR/target/aarch64-apple-darwin/release/libtinytranslate.a"
    cp "$ARM_LIB" "$LIB_STAGE/libtinytranslate-arm64.a"
    LIBS+=("$LIB_STAGE/libtinytranslate-arm64.a")
fi

if [[ "$HAS_X86_64" -eq 1 ]]; then
    echo "Building tinytranslate for x86_64-apple-darwin..."
    MACOSX_DEPLOYMENT_TARGET=14.0 cargo build \
        --manifest-path "$SRC_DIR/Cargo.toml" \
        --release \
        --features c-api \
        --target x86_64-apple-darwin
    X86_LIB="$SRC_DIR/target/x86_64-apple-darwin/release/libtinytranslate.a"
    cp "$X86_LIB" "$LIB_STAGE/libtinytranslate-x86_64.a"
    LIBS+=("$LIB_STAGE/libtinytranslate-x86_64.a")
fi

if [[ "${#LIBS[@]}" -eq 2 ]]; then
    lipo -create "${LIBS[@]}" -output "$LIB_STAGE/libtinytranslate.a"
else
    cp "${LIBS[1]}" "$LIB_STAGE/libtinytranslate.a"
fi

cp "$SRC_DIR/include/tinytranslate.h" "$HEADERS_STAGE/tinytranslate.h"
cat > "$HEADERS_STAGE/module.modulemap" <<'EOF'
module CTinyTranslate {
    header "tinytranslate.h"
    export *
}
EOF

xcodebuild -create-xcframework \
    -library "$LIB_STAGE/libtinytranslate.a" \
    -headers "$HEADERS_STAGE" \
    -output "$OUT_XCFRAMEWORK"

cp "$SRC_DIR/LICENSE" "$OUT_XCFRAMEWORK/LICENSE-APACHE-2.0"

echo "Built $OUT_XCFRAMEWORK"
lipo -info "$LIB_STAGE/libtinytranslate.a"
ls -lh "$LIB_STAGE/libtinytranslate.a"
