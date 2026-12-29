#!/bin/bash
# Copy unpacked TinyASR models and license notices into the built app bundle.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODELS_SRC="$ROOT/Vendor/tinyasr-models"
DEST_MODELS="${TARGET_BUILD_DIR:?}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:?}/Models"
DEST_LIC="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/Licenses"

if [ ! -f "$MODELS_SRC/en-ru-uk.tzf" ] || [ ! -f "$MODELS_SRC/silero_vad.onnx" ]; then
  echo "error: TinyASR models missing. Run Scripts/prepare-tinyasr.sh first." >&2
  exit 1
fi

mkdir -p "$DEST_MODELS" "$DEST_LIC"
cp -f "$MODELS_SRC/en-ru-uk.tzf" "$DEST_MODELS/en-ru-uk.tzf"
cp -f "$MODELS_SRC/silero_vad.onnx" "$DEST_MODELS/silero_vad.onnx"
cp -f "$ROOT/ThirdParty/TinyASR/LICENSE" "$DEST_LIC/TinyASR-LICENSE"
cp -f "$ROOT/ThirdParty/TinyASR/SILERO-VAD-LICENSE" "$DEST_LIC/Silero-VAD-LICENSE"
cp -f "$ROOT/ThirdParty/TinyASR/NOTICE" "$DEST_LIC/TinyASR-NOTICE"
xattr -cr "$DEST_MODELS" 2>/dev/null || true
xattr -cr "$DEST_LIC" 2>/dev/null || true
echo "Bundled TinyASR models into $DEST_MODELS"
