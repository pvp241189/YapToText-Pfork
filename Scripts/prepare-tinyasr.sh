#!/bin/bash
# Fetch the pinned TinyASR sources, build the C API static library, and unpack the
# bundled en-ru-uk recognizer plus Silero VAD. Safe to re-run: each step is skipped
# when its outputs already match the pin.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PIN="c2e03f26442ab2e4b9e14c3919a85eede2f86d84"
REPO="https://github.com/dkaraush/tinyasr.git"
SRC="$ROOT/Vendor/tinyasr"
OUT="$ROOT/Vendor/tinyasr-build"
MODELS="$ROOT/Vendor/tinyasr-models"
RAW_BASE="https://raw.githubusercontent.com/dkaraush/tinyasr/${PIN}/models"

export PATH="$HOME/.cargo/bin:/usr/local/cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || { echo "error: missing $1" >&2; exit 1; }
}

need_cmd git
need_cmd cargo
need_cmd curl
need_cmd gzip

mkdir -p "$ROOT/Vendor" "$OUT" "$MODELS"

if [ ! -d "$SRC/.git" ]; then
  rm -rf "$SRC"
  git clone --filter=blob:none --sparse "$REPO" "$SRC"
  git -C "$SRC" sparse-checkout set src include Cargo.toml LICENSE README.md
fi
git -C "$SRC" fetch --depth 1 origin "$PIN"
git -C "$SRC" checkout --force "$PIN"
ACTUAL="$(git -C "$SRC" rev-parse HEAD)"
if [ "$ACTUAL" != "$PIN" ]; then
  echo "error: TinyASR checkout is $ACTUAL, expected $PIN" >&2
  exit 1
fi

# Host arch: CI and the user's Mac are arm64; keep the local machine arch otherwise.
ARCH="$(uname -m)"
TARGET=""
case "$ARCH" in
  arm64|aarch64) TARGET="aarch64-apple-darwin" ;;
  x86_64)
    if [ "$(uname -s)" = "Darwin" ]; then TARGET="x86_64-apple-darwin"; fi
    ;;
esac

if [ -n "$TARGET" ] && [ "$(uname -s)" = "Darwin" ]; then
  rustup target add "$TARGET" >/dev/null
  (cd "$SRC" && cargo build --release --features c-api --target "$TARGET")
  LIB="$SRC/target/$TARGET/release/libtinyasr.a"
else
  (cd "$SRC" && cargo build --release --features c-api)
  LIB="$SRC/target/release/libtinyasr.a"
fi

if [ ! -f "$LIB" ]; then
  echo "error: TinyASR static library was not produced at $LIB" >&2
  exit 1
fi
cp -f "$LIB" "$OUT/libtinyasr.a"
mkdir -p "$OUT/include"
cp -f "$SRC/include/tinyasr.h" "$OUT/include/tinyasr.h"
cp -f "$SRC/LICENSE" "$OUT/TINYASR-LICENSE"

fetch_gz() {
  local name="$1"
  local dest="$MODELS/$name"
  if [ ! -f "$dest" ]; then
    echo "Downloading $name"
    curl -fsSL "$RAW_BASE/$name" -o "$dest.tmp"
    mv "$dest.tmp" "$dest"
  fi
}

fetch_gz "en-ru-uk.tzf.gz"
fetch_gz "silero_vad.onnx.gz"

if [ ! -f "$MODELS/en-ru-uk.tzf" ] || [ "$MODELS/en-ru-uk.tzf.gz" -nt "$MODELS/en-ru-uk.tzf" ]; then
  gzip -dc "$MODELS/en-ru-uk.tzf.gz" > "$MODELS/en-ru-uk.tzf"
fi
if [ ! -f "$MODELS/silero_vad.onnx" ] || [ "$MODELS/silero_vad.onnx.gz" -nt "$MODELS/silero_vad.onnx" ]; then
  gzip -dc "$MODELS/silero_vad.onnx.gz" > "$MODELS/silero_vad.onnx"
fi

echo "TinyASR ready: $OUT/libtinyasr.a"
echo "Models ready: $MODELS/en-ru-uk.tzf $MODELS/silero_vad.onnx"
