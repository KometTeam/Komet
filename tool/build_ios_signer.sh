#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MANIFEST="$ROOT/native/komet_ios_installer/Cargo.toml"
CRATE="$ROOT/native/komet_ios_installer"

if ! command -v cargo >/dev/null 2>&1; then
  echo "note: cargo not found; skipping the iOS signing helper" >&2
  exit 0
fi

VERSION=$(sed -n 's/^version:[[:space:]]*\([0-9][^+[:space:]]*\).*/\1/p' "$ROOT/pubspec.yaml" | head -1)
export KOMET_VERSION="${VERSION:-}"

case "$(uname -m)" in
  x86_64|amd64) ARCH=x64 ;;
  arm64|aarch64) ARCH=arm64 ;;
  *) echo "note: unsupported architecture $(uname -m); skipping the iOS signing helper" >&2; exit 0 ;;
esac

case "$(uname -s)" in
  Darwin) HOST=apple-darwin; EXE= ;;
  Linux) HOST=unknown-linux-gnu; EXE= ;;
  MINGW*|MSYS*|CYGWIN*) HOST=pc-windows-msvc; EXE=.exe ;;
  *) echo "note: unsupported system $(uname -s); skipping the iOS signing helper" >&2; exit 0 ;;
esac

case "$ARCH-$HOST" in
  x64-apple-darwin) TARGET=x86_64-apple-darwin ;;
  arm64-apple-darwin) TARGET=aarch64-apple-darwin ;;
  x64-unknown-linux-gnu) TARGET=x86_64-unknown-linux-gnu ;;
  arm64-unknown-linux-gnu) TARGET=aarch64-unknown-linux-gnu ;;
  x64-pc-windows-msvc) TARGET=x86_64-pc-windows-msvc ;;
  arm64-pc-windows-msvc) TARGET=aarch64-pc-windows-msvc ;;
esac

if [ "$HOST" = apple-darwin ] && command -v lipo >/dev/null 2>&1; then
  X86=x86_64-apple-darwin
  ARM=aarch64-apple-darwin
  if cargo build --release --locked --features any-ipa --manifest-path "$MANIFEST" --target "$X86" \
    && cargo build --release --locked --features any-ipa --manifest-path "$MANIFEST" --target "$ARM"; then
    mkdir -p "$CRATE/bin/x64" "$CRATE/bin/arm64"
    for ARCH_DIR in x64 arm64; do
      lipo -create \
        "$CRATE/target/$X86/release/komet-ios-signer" \
        "$CRATE/target/$ARM/release/komet-ios-signer" \
        -output "$CRATE/bin/$ARCH_DIR/komet-ios-signer"
    done
    echo "ios-signer: native/komet_ios_installer/bin/{x64,arm64}/komet-ios-signer (universal)"
    exit 0
  fi
  echo "note: universal build unavailable; building the host architecture only" >&2
fi

cargo build --release --locked --features any-ipa \
  --manifest-path "$MANIFEST" \
  --target "$TARGET"

mkdir -p "$CRATE/bin/$ARCH"
cp "$CRATE/target/$TARGET/release/komet-ios-signer$EXE" \
  "$CRATE/bin/$ARCH/"
echo "ios-signer: native/komet_ios_installer/bin/$ARCH/komet-ios-signer$EXE"
