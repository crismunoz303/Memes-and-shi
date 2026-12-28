#!/bin/bash
set -euo pipefail
sdk="$1"; target="$2"; app="$3"
sdkpath="$(xcrun --sdk "$sdk" --show-sdk-path)"
# Select matching Apple platform from official XCFramework layouts.
if [[ "$sdk" == iphoneos ]]; then
  pattern='*/ios-arm64/*'
else
  pattern='*/ios-*-simulator/*'
fi
header="$(find build/fenrir/sherpa -name c-api.h | head -1)"
sherpa="$(find build/fenrir/sherpa -path "$pattern" -name 'libsherpa-onnx.a' | head -1)"
ort="$(find build/fenrir/sherpa -path "$pattern" \( -name onnxruntime.a -o -name libonnxruntime.a \) | head -1)"
test -f "$header"; test -f "$sherpa"; test -f "$ort"
echo "Linking $sherpa and $ort for $target"
xcrun --sdk "$sdk" clang -target "$target" -isysroot "$sdkpath" -I"$(dirname "$header")" -c ios/FenrirBridge.c -O2 -o build/fenrir/bridge.o
xcrun --sdk "$sdk" swiftc -target "$target" -sdk "$sdkpath" -swift-version 5 -parse-as-library -O -import-objc-header ios/FenrirBridge.h ios/MemesStudio.swift build/fenrir/bridge.o "$sherpa" "$ort" -lc++ -framework CoreML -framework Accelerate -framework Foundation -framework CoreFoundation -framework Network -framework Metal -lz -o "$app/MemesStudio"
cp -R build/fenrir/Kokoro "$app/Kokoro"
