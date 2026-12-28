#!/bin/bash
set -euo pipefail
mkdir -p build/fenrir
cd build/fenrir
# Official release with included text phonemizer, before its removal in 2.0.
curl -fL --retry 3 -o sherpa.tar.bz2 https://github.com/k2-fsa/sherpa-onnx/releases/download/v1.12.20/sherpa-onnx-v1.12.20-ios.tar.bz2 ||
curl -fL --retry 3 -o sherpa.tar.bz2 https://huggingface.co/csukuangfj/sherpa-onnx-libs/resolve/main/sherpa-onnx-v1.12.20-ios.tar.bz2
mkdir -p sherpa
tar -xjf sherpa.tar.bz2 -C sherpa
rm sherpa.tar.bz2
find sherpa -name '*.a' -o -name c-api.h
if ! find sherpa -name 'onnxruntime.a' -o -name 'libonnxruntime.a' | grep -q .; then
  curl -fL --retry 3 -o ort.tar.bz2 https://github.com/csukuangfj/onnxruntime-libs/releases/download/v1.17.1/onnxruntime.xcframework-1.17.1.tar.bz2
  tar -xjf ort.tar.bz2 -C sherpa
  rm ort.tar.bz2
fi
curl -fL --retry 3 -o model.tar.bz2 https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/kokoro-multi-lang-v1_0.tar.bz2
tar -xjf model.tar.bz2
rm model.tar.bz2
mv kokoro-multi-lang-v1_0 Kokoro
for f in model.onnx voices.bin tokens.txt espeak-ng-data lexicon-us-en.txt lexicon-zh.txt; do test -e "Kokoro/$f"; done
# Keep full-precision model only, avoid shipping a duplicate quantized model.
find Kokoro -maxdepth 1 -name '*int8*.onnx' -delete
cat > Kokoro/THIRD-PARTY.txt <<'NOTICE'
Kokoro v1.0 weights and am_fenrir voice: https://huggingface.co/hexgrad/Kokoro-82M
Model packaging: https://github.com/k2-fsa/sherpa-onnx/releases/tag/tts-models
Sherpa-ONNX v1.12.20 source: https://github.com/k2-fsa/sherpa-onnx/tree/v1.12.20
ONNX Runtime: https://github.com/microsoft/onnxruntime
eSpeak NG source: https://github.com/espeak-ng/espeak-ng
NOTICE
curl -fL --retry 2 -o Kokoro/SHERPA-LICENSE.txt https://raw.githubusercontent.com/k2-fsa/sherpa-onnx/v1.12.20/LICENSE
curl -fL --retry 2 -o Kokoro/ONNXRUNTIME-LICENSE.txt https://raw.githubusercontent.com/microsoft/onnxruntime/v1.17.1/LICENSE
du -sh Kokoro
