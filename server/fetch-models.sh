#!/bin/sh
# YuNet (OpenCV Zoo, Apache-2.0) + EdgeFace-XS + MobileCLIP2-S0.
# PERSONAL RESEARCH ONLY: MobileCLIP2 = Apple AMLR research-only weights;
# EdgeFace-XS weights CC-BY-NC-SA-4.0. Not for commercial/public product use.
set -e; cd "$(dirname "$0")"; mkdir -p models
verify() {
  if command -v sha256sum >/dev/null 2>&1; then echo "$1  $2" | sha256sum -c -
  else echo "$1  $2" | shasum -a 256 -c -; fi
}
get() { # file url sha
  verify "$3" "models/$1" >/dev/null 2>&1 && return
  curl -fsSL --retry 3 -o "models/$1" "$2"
  verify "$3" "models/$1"
}
get yunet.onnx "https://media.githubusercontent.com/media/opencv/opencv_zoo/47534e27c9851bb1128ccc0102f1145e27f23f98/models/face_detection_yunet/face_detection_yunet_2023mar.onnx" \
  8f2383e4dd3cfbb4553ea8718107fc0423210dc964f9f4280604804ed2552fa4
# EdgeFace-XS gamma_06 ONNX (yakhyo/uniface-weights), 512-d, 7.0MB
get edgeface-xs.onnx "https://huggingface.co/yakhyo/uniface-weights/resolve/main/edgeface_xs_gamma_06.onnx" \
  9206e2eb13a2761d7b5b76e13016d4b9acd3fa3535a9a09939f3adacd139a5ff
# MobileCLIP2-S0 ONNX hybrid: fp32 vision 256px + int8 text (felixhrdyn/mobileclip2-s0-onnx)
M=https://huggingface.co/felixhrdyn/mobileclip2-s0-onnx/resolve/main
get mobileclip2-vision.onnx "$M/vision_model.onnx" \
  13d20ebfa8a8f63890eb2727fe4dc63009ff970f43e0f7d9d2ed999659f70c8a
get mobileclip2-text-int8.onnx "$M/text_model_quantized.onnx" \
  4eac03c0dde9e1ed782b91ce9e50f2819e1f062eed0f19b9d4ca72154026cfee
get mobileclip2-tokenizer.json "$M/tokenizer.json" \
  b556ac8c99757ffb677208af34bc8c6721572114111a6e0aaf5fa69ff0b8d842
echo "models ok (research pair: MobileCLIP2-S0 + EdgeFace-XS)"
