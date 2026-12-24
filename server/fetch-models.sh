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

# TinyCLIP-ViT-40M-32-Text-19M-LAION400M (Microsoft, MIT weights) ONNX export
# onnx-community @737108a. Int8 vision + fp32 text: int8 text loses ~15pt R@1.
# MobileCLIP2 rejected: Apple AMLR research-only. SigLIP2 Apache but ~354MB quant.
if [ ! -f models/tinyclip-vision-int8.onnx ] || [ ! -f models/tinyclip-text-fp32.onnx ]; then
  T=https://huggingface.co/onnx-community/TinyCLIP-ViT-40M-32-Text-19M-LAION400M-ONNX/resolve/737108a175dc6c043d9e64cf738baa91a272f7cb
  get tinyclip-model-int8.onnx "$T/onnx/model_int8.onnx" 0843578fa3e1c386a3be5250ccb13cc8836d062876a34756f380a2e371e86a75
  get tinyclip-model-fp32.onnx "$T/onnx/model.onnx" 893cc6ae59654fb23d22747d3af35442bab5ed995a493834f65a58fc4af4cf84
  python3 - << 'PY'
import onnx
onnx.utils.extract_model('models/tinyclip-model-int8.onnx','models/tinyclip-vision-int8.onnx',['pixel_values'],['image_embeds'])
onnx.utils.extract_model('models/tinyclip-model-fp32.onnx','models/tinyclip-text-fp32.onnx',['input_ids','attention_mask'],['text_embeds'])
PY
  rm -f models/tinyclip-model-int8.onnx models/tinyclip-model-fp32.onnx
fi
get tinyclip-tokenizer.json "https://huggingface.co/onnx-community/TinyCLIP-ViT-40M-32-Text-19M-LAION400M-ONNX/resolve/737108a175dc6c043d9e64cf738baa91a272f7cb/tokenizer.json" 6d9109cc838977f3ca94a379eec36aecc7c807e1785cd729660ca2fc0171fb35
verify 4752caf381efec6cf53d42f4191637ff1b48a06e4bdd4d277328e3e7dd4add9d models/tinyclip-vision-int8.onnx
verify fff7dd47ff2ae0fadccc7bb662e51e476993a23b74db3bf70e9ed0075f372711 models/tinyclip-text-fp32.onnx
echo "semantic models ok"
