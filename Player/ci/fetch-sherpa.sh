#!/bin/bash
# 1.23.187 下载 sherpa-onnx iOS 动态库（SherpaOnnxC.xcframework，内含 onnxruntime，Apache-2.0）到 Player/Frameworks
# 太大不进 git；CI 和本地出包都在 xcodegen 之前跑一次
set -euo pipefail
cd "$(dirname "$0")/.."            # → Player/
bash ci/fetch-colorize.sh          # 1.23.197 漫画 AI 上色（ONNX Runtime；1.23.256 起模型 App 内下载）
V=2.0.4
URL="https://github.com/k2-fsa/sherpa-onnx/releases/download/xcframework/sherpa-onnx-v$V-ios-shared-onnxruntime-static.xcframework.zip"
if [ -f Frameworks/SherpaOnnxC.xcframework/.v$V ]; then echo "sherpa-onnx $V already present"; exit 0; fi
rm -rf Frameworks/SherpaOnnxC.xcframework; mkdir -p Frameworks
curl -fsSL --retry 3 -o /tmp/sherpa-ios.zip "$URL"
unzip -q -o /tmp/sherpa-ios.zip -d Frameworks
rm -f /tmp/sherpa-ios.zip
test -f Frameworks/SherpaOnnxC.xcframework/ios-arm64/SherpaOnnxC.framework/SherpaOnnxC
touch Frameworks/SherpaOnnxC.xcframework/.v$V
du -sh Frameworks/SherpaOnnxC.xcframework
