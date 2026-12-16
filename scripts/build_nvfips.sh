#!/bin/bash
# Builds libnvfips.a, the FIPS mesh engine Nostr Vault uses (crate
# fips-v2-android in btcforplebs/nostr-vault), for this app's platform.
# Xcode runs it before Sources. Source: $NV_REPO_DIR if set, else a clone of
# NV_REPO at NV_REV under build/nostr-vault. Skips when nothing changed.
set -euo pipefail

NV_REPO="${NV_REPO:-https://github.com/btcforplebs/nostr-vault.git}"
NV_REV="${NV_REV:-$(cat "$(dirname "$0")/nvfips.rev")}"

if [ -z "${PROJECT_DIR:-}" ]; then
    PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi
export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

SRC="${NV_REPO_DIR:-$PROJECT_DIR/build/nostr-vault}"
if [ -z "${NV_REPO_DIR:-}" ]; then
    if [ ! -d "$SRC/.git" ]; then
        git clone --filter=blob:none --no-checkout "$NV_REPO" "$SRC"
    fi
    if [ "$(git -C "$SRC" rev-parse HEAD 2>/dev/null || true)" != "$(git -C "$SRC" rev-parse "$NV_REV^{commit}" 2>/dev/null || echo x)" ]; then
        git -C "$SRC" fetch --quiet origin "$NV_REV" || git -C "$SRC" fetch --quiet origin
        git -C "$SRC" checkout --quiet --detach "$NV_REV"
    fi
fi
CRATE="$SRC/fips-v2-android"

if [[ "${PLATFORM_NAME:-iphonesimulator}" == "iphonesimulator" ]]; then
    TARGET="aarch64-apple-ios-sim"; PLAT=iphonesimulator
else
    TARGET="aarch64-apple-ios"; PLAT=iphoneos
fi
OUT="$PROJECT_DIR/build/nvfips/$PLAT"
mkdir -p "$OUT"
cp "$CRATE/nvfips.h" "$PROJECT_DIR/build/nvfips/nvfips.h"

SUM=$(cd "$SRC" && cat fips-v2-android/Cargo.toml fips-v2-android/Cargo.lock fips-v2-android/src/*.rs \
    fips-v2/src/stack.rs web-relay-vault/Cargo.toml web-relay-vault/src/*.rs | shasum -a 256 | awk '{print $1}')
STAMP="$OUT/.stamp"
if [ -f "$OUT/libnvfips.a" ] && [ "$(cat "$STAMP" 2>/dev/null)" = "$SUM-$TARGET" ]; then
    echo "libnvfips.a unchanged for $TARGET"; exit 0
fi
cd "$CRATE"
rustup target add "$TARGET" >/dev/null
export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-17.6}"
env -u SDKROOT -u LIBRARY_PATH -u CPATH \
    cargo rustc --release --lib --crate-type staticlib --target "$TARGET"
cp "target/$TARGET/release/libnvfips.a" "$OUT/libnvfips.a"
echo "$SUM-$TARGET" > "$STAMP"
echo "libnvfips.a -> $OUT"
