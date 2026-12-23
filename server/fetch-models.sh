#!/bin/sh
# Pinned YuNet + SFace (OpenCV Zoo @47534e2, Apache-2.0), SHA-256 verified.
set -e; cd "$(dirname "$0")"; mkdir -p models
B=https://media.githubusercontent.com/media/opencv/opencv_zoo/47534e27c9851bb1128ccc0102f1145e27f23f98/models
verify() { # sha file (sha256sum on Linux/Docker, shasum on macOS)
  if command -v sha256sum >/dev/null 2>&1; then echo "$1  $2" | sha256sum -c -
  else echo "$1  $2" | shasum -a 256 -c -; fi
}
get() { # file url sha
  verify "$3" "models/$1" >/dev/null 2>&1 && return
  curl -fsSL --retry 3 -o "models/$1" "$2"
  verify "$3" "models/$1"
}
get yunet.onnx "$B/face_detection_yunet/face_detection_yunet_2023mar.onnx" \
  8f2383e4dd3cfbb4553ea8718107fc0423210dc964f9f4280604804ed2552fa4
get sface.onnx "$B/face_recognition_sface/face_recognition_sface_2021dec.onnx" \
  0ba9fbfa01b5270c96627c4ef784da859931e02f04419c829e83484087c34e79
echo "models ok"
