#!/bin/bash
# HarkPlayer 本地出包（照搬 .github/workflows/build-player.yml），Apple 芯片和 Intel Mac 都能跑
# 用法：bash Player/ci/build-local.sh   （在仓库任意位置运行均可）
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1          # → Player/
P=$PWD
LOG=$P/build.log
fail() { echo ""; echo "❌ $1"; [ -f "$LOG" ] && { echo "—— error 行 ——"; grep -n "error:" "$LOG" | sort -u | head -80; grep -E -A3 "duplicate symbol|Undefined symbols" "$LOG" | head -60; grep "ld: " "$LOG" | head; }; echo "完整日志：$LOG"; exit 1; }

echo "▶ 1/7 检查 Xcode"
X=$(ls -d /Applications/Xcode_26*.app /Applications/Xcode-26*.app 2>/dev/null | sort -V | tail -1)
[ -z "$X" ] && X=$(ls -d /Applications/Xcode*.app 2>/dev/null | sort -V | tail -1)
[ -z "$X" ] && fail "没找到 Xcode，请先从 App Store 安装 Xcode 26"
CUR=$(xcode-select -p 2>/dev/null)
case "$CUR" in "$X"*) ;; *) echo "切换到 $X（需要输入 Mac 登录密码）"; sudo xcode-select -s "$X" || fail "xcode-select 失败";; esac
xcodebuild -version | head -1
V=$(xcodebuild -version | head -1 | awk '{print $2}' | cut -d. -f1)
[ "${V:-0}" -lt 26 ] && fail "Xcode 版本是 $V，需要 Xcode 26 或更新"
xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1 || { echo "首次运行 Xcode，初始化组件…"; sudo xcodebuild -runFirstLaunch || true; }
xcodebuild -showsdks 2>/dev/null | grep -q iphoneos || fail "没有 iOS SDK：打开 Xcode › 设置 › Components 下载 iOS 平台"

# 1.23.252 补 MusicCinematic.metal：Xcode 26 起 Metal 工具链要单独下载（已装会直接跳过）
xcodebuild -downloadComponent MetalToolchain >/dev/null 2>&1 || echo "  （Metal 工具链下载失败：Xcode › 设置 › Components 手动装 Metal Toolchain）"

echo "▶ 2/7 检查 Homebrew / XcodeGen"
if ! command -v brew >/dev/null; then
  for B in /opt/homebrew/bin/brew /usr/local/bin/brew; do [ -x "$B" ] && eval "$($B shellenv)"; done
fi
command -v brew >/dev/null || fail "没有 Homebrew，请先安装：/bin/bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""
command -v xcodegen >/dev/null || { echo "安装 xcodegen…"; brew install xcodegen || fail "brew install xcodegen 失败"; }

echo "▶ 3/7 生成工程"
bash ci/fetch-sherpa.sh || fail "下载 sherpa-onnx 失败"
xcodegen generate || fail "xcodegen generate 失败"

echo "▶ 4/7 解析 Swift 包（首次较慢，之后用 build/SourcePackages 缓存）"
xcodebuild -resolvePackageDependencies -project HarkPlayer.xcodeproj -scheme HarkPlayer -clonedSourcePackagesDirPath build/SourcePackages > "$P/resolve.log" 2>&1 \
  || { LOG=$P/resolve.log; fail "Swift 包解析失败（网络？）"; }

echo "▶ 5/7 找 MPVKit 静态库（force-load）"
FL=""; OUT=$P/build/mpvforce; rm -rf "$OUT"; mkdir -p "$OUT"
for N in Libavcodec Libavformat Libavutil Libswresample Libswscale Libass Libfreetype Libdav1d Libharfbuzz Libfribidi; do
  A=$(find build/SourcePackages/artifacts -path "*/$N/$N.xcframework/ios-arm64/$N.framework/$N" -type f | head -1)
  [ -z "$A" ] && { echo "  no $N"; continue; }
  W=$OUT/$N; mkdir -p "$W"
  lipo "$A" -thin arm64 -output "$W/thin.a" 2>/dev/null || cp "$A" "$W/thin.a"
  # vulkan.o 同时编进了 avutil、avcodec、swscale，只留 avutil 的
  if [ "$N" = Libavcodec ] || [ "$N" = Libswscale ]; then
    python3 ci/arx.py "$W/thin.a" "$W/o" vulkan.o && libtool -static -o "$OUT/$N.a" "$W"/o/*.o && rm -rf "$W" || fail "处理 $N 失败"
  else
    mv "$W/thin.a" "$OUT/$N.a" && rm -rf "$W"
  fi
  echo "  $N -> $OUT/$N.a"
  FL="$FL -Wl,-force_load,$OUT/$N.a"
done
MPV_FORCE_LOAD="$FL"

echo "▶ 6/7 编译（Release，无签名，约 10–25 分钟）"
xcodebuild -project HarkPlayer.xcodeproj -scheme HarkPlayer -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build \
  -clonedSourcePackagesDirPath build/SourcePackages \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" MPV_FORCE_LOAD="$MPV_FORCE_LOAD" build > "$LOG" 2>&1
grep -E "error:|BUILD" "$LOG" | tail -20
grep -q "BUILD SUCCEEDED" "$LOG" || fail "编译失败"
APP=build/Build/Products/Release-iphoneos/HarkPlayer.app
[ -f "$APP/HarkPlayer" ] || fail "没生成 HarkPlayer.app"

echo "▶ 7/7 打包 IPA"
VER=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Info.plist" 2>/dev/null || echo unknown)
rm -rf Payload; mkdir -p Payload
cp -R "$APP" Payload/
mkdir -p Payload/HarkPlayer.app/Frameworks
for F in build/Build/Products/Release-iphoneos/PackageFrameworks/*.framework; do
  [ -e "$F" ] || continue
  N=$(basename "$F")
  [ -e "Payload/HarkPlayer.app/Frameworks/$N" ] || { echo "  嵌入 $N"; cp -R "$F" Payload/HarkPlayer.app/Frameworks/; }
done
echo "== Frameworks:"; ls Payload/HarkPlayer.app/Frameworks
echo "== ffmpeg 绑到 VLCKit 的符号（应为 0）:"; xcrun dyld_info -fixups Payload/HarkPlayer.app/HarkPlayer 2>/dev/null | grep -E "MobileVLCKit.*_(av|ff_|sw|dav1d|hb_|fribidi|ass_|FT_)" || true
echo "== @rpath 依赖:"; otool -L Payload/HarkPlayer.app/HarkPlayer | grep rpath
for L in $(otool -L Payload/HarkPlayer.app/HarkPlayer | awk '/@rpath/{print $1}'); do
  F2="Payload/HarkPlayer.app/Frameworks/${L#@rpath/}"; [ -f "$F2" ] || fail "缺少 $L（没嵌入 Frameworks）"
done
IPA="$HOME/Desktop/HarkPlayer-$VER-unsigned.ipa"
rm -f "$IPA"
zip -qry "$IPA" Payload || fail "zip 失败"
rm -rf Payload
ls -la "$IPA"
echo "✅ 完成：$IPA（未签名，用 Sideloadly / 爱思助手 侧载）"
open -R "$IPA"
