# 在 Mac 上本地出包

Apple 芯片和 Intel Mac 都可以，需要 Xcode 26（App Store 安装后打开一次）和 Homebrew。

1. 下载仓库：`git clone https://github.com/jaksonou0315-hub/HarkPlayer.git`（已有就 `cd HarkPlayer && git pull`）
2. 运行：`bash Player/ci/build-local.sh`（第一次会装 xcodegen、下载依赖，较慢；可能要输入 Mac 密码切换 Xcode）
3. 完成后桌面出现 `HarkPlayer-<版本号>-unsigned.ipa`，Finder 自动选中，用 Sideloadly 签名安装。

出错时脚本会打印 `error:` 行和日志路径（`Player/build.log`），把这些发过来即可。
