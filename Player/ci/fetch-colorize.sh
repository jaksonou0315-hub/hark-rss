#!/bin/bash
# 1.23.197 漫画 AI 上色：ONNX Runtime 1.30.0 iOS 静态 xcframework（MIT，csukuangfj/onnxruntime-libs 预编译；官方 download.onnxruntime.ai 证书坏）+ ColorUNet-Manga-61M fp16 模型（MIT）
# 都不进 git；CI / 本地出包在 xcodegen 之前跑（由 fetch-sherpa.sh 末尾调用）
set -euo pipefail
cd "$(dirname "$0")/.."            # → Player/
OV=1.30.0
if [ ! -f Frameworks/ort/.v$OV ]; then
  rm -rf Frameworks/ort /tmp/ort-x; mkdir -p Frameworks/ort /tmp/ort-x
  curl -fsSL --retry 3 -o /tmp/ort.zip "https://github.com/csukuangfj/onnxruntime-libs/releases/download/v$OV/onnxruntime-ios-static-xcframework-$OV.xcframework.zip"
  unzip -q -o /tmp/ort.zip -d /tmp/ort-x
  XF=$(find /tmp/ort-x -maxdepth 3 -name "onnxruntime.xcframework" -type d | head -1)
  mv "$XF" Frameworks/ort/onnxruntime.xcframework
  H=$(dirname "$(find Frameworks/ort/onnxruntime.xcframework/ios-arm64 -name onnxruntime_c_api.h | head -1)")
  mkdir -p Frameworks/ort/Headers; cp "$H"/*.h Frameworks/ort/Headers/
  rm -rf /tmp/ort.zip /tmp/ort-x
  touch Frameworks/ort/.v$OV
fi
ls Frameworks/ort/Headers
M=Frameworks/colorize/colorizer-fp16.onnx
SHA=6635a423146e10d3e253fd15c118b187c159a7916fa29b8c2c49ccc1c472a552
SIZE=66146262
mkdir -p Frameworks/colorize
if [ "$(stat -f%z "$M" 2>/dev/null || stat -c%s "$M" 2>/dev/null || echo 0)" != "$SIZE" ]; then
  curl -fsSL --retry 3 -o "$M" "https://huggingface.co/PianoNic/ColorUNet-Manga-61M/resolve/main/onnx/colorizer-fp16.onnx"
fi
GOT=$( (shasum -a 256 "$M" 2>/dev/null || sha256sum "$M") | cut -d' ' -f1)
[ "$GOT" = "$SHA" ] || { echo "colorizer sha mismatch $GOT"; rm -f "$M"; exit 1; }
du -sh Frameworks/ort Frameworks/colorize
