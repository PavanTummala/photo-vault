#!/bin/sh
# Fetch + convert the SFace face-embedding model at build time.
#
# SFace (MobileFaceNet, OpenCV Zoo, Apache-2.0) is a binary asset and
# cannot live in git via every push route, so — like the OFL fonts —
# it is fetched from a pinned upstream URL, SHA-256 verified, then
# converted ONNX -> int8 CoreML (~9.4 MB) by ios/convert_sface.py.
# Build-time only: the shipped app contains no network code and the
# model runs entirely on-device.
#
#     sh ios/fetch-model.sh
#
# Needs python3; conversion deps (coremltools, onnx, scikit-learn)
# are installed into a local venv on first run and reused after.
set -eu
DIR="$(cd "$(dirname "$0")" && pwd)"
OUT="$DIR/PhotoVault/Resources/SFace.mlpackage"
URL="https://media.githubusercontent.com/media/opencv/opencv_zoo/47534e27c9851bb1128ccc0102f1145e27f23f98/models/face_recognition_sface/face_recognition_sface_2021dec.onnx"
SHA="0ba9fbfa01b5270c96627c4ef784da859931e02f04419c829e83484087c34e79"
CACHE="$DIR/.model-cache"
ONNX="$CACHE/face_recognition_sface_2021dec.onnx"
mkdir -p "$CACHE" "$DIR/PhotoVault/Resources"

if [ -f "$OUT/Data/com.apple.CoreML/weights/weight.bin" ] && \
   [ -f "$CACHE/.converted-$SHA" ]; then
    echo "have SFace.mlpackage (converted from pinned ONNX)"
    exit 0
fi

verify() { echo "$SHA  $1" | shasum -a 256 -c - >/dev/null 2>&1; }
if ! verify "$ONNX" 2>/dev/null; then
    echo "fetching SFace ONNX (OpenCV Zoo, Apache-2.0)"
    TMP="$ONNX.tmp"; rm -f "$TMP"
    curl -fsSL --retry 3 -o "$TMP" "$URL" || {
        echo "error: could not download SFace model" >&2; rm -f "$TMP"; exit 1; }
    if ! verify "$TMP"; then
        echo "error: CHECKSUM MISMATCH for SFace model — refusing." >&2
        rm -f "$TMP"; exit 1
    fi
    mv "$TMP" "$ONNX"
fi
echo "SFace ONNX SHA-256 ok"

VENV="$CACHE/venv"
if [ ! -x "$VENV/bin/python" ]; then
    python3 -m venv "$VENV"
    "$VENV/bin/python" -m pip install -q --no-cache-dir \
        "coremltools==9.0" "onnx>=1.17" "numpy>=2" scikit-learn
fi
rm -rf "$OUT"
"$VENV/bin/python" "$DIR/convert_sface.py" "$ONNX" "$OUT"
touch "$CACHE/.converted-$SHA"
echo "SFace.mlpackage ready in $OUT"
