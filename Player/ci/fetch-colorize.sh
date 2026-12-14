#!/bin/bash
# 1.23.197 漫画 AI 上色：ONNX Runtime 1.30.0 iOS 静态 xcframework（MIT，csukuangfj/onnxruntime-libs 预编译；官方 download.onnxruntime.ai 证书坏）
# 1.23.256 起模型不随包（App 第一次用时下载到 Caches/myz-models），这里只下 ONNX Runtime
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
# 1.23.255 及以前随包的模型目录：本地出包时清掉，免得旧文件夹残留
rm -rf Frameworks/colorize
du -sh Frameworks/ort
