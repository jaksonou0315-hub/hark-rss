# Cinematic Player · iOS Studio

这是一个原生 SwiftUI / AVKit 横屏播放器 MVP，目标 iOS 17+。项目包含可直接由 Xcode 打开的 `.xcodeproj`。

## 打开项目
1. 解压 ZIP。
2. 双击 `CinematicPlayer.xcodeproj`。
3. 选择 iPhone 或 iPad 模拟器 / 真机。
4. 将 Target 的 Bundle Identifier 改成自己的值，并配置签名。
5. 运行。默认示例 HLS 地址位于 `PlayerViewModel.swift` 的 `mediaURLString`，可替换为自己的媒体 URL。

## 已实现的 UI 与基础能力
- 全屏横屏视频画面与玻璃拟态控制层。
- 顶部影片信息、弹幕 / 字幕 / 音轨 / 设置快捷入口。
- 中央播放暂停、前后跳转 10 秒，底部时间轴与倍速。
- 右侧独立字幕面板：内封字幕、AI 实时字幕入口、AI 翻译、本地翻译、关闭字幕、搜索字幕、手机文件导入、字幕显示设置。
- 右侧音轨面板：关闭音轨、列出媒体实际提供的音轨。
- 弹幕面板：自建社区 / 外部来源筛选、影院 / 经典风格、关键词屏蔽、搜索结果跳转。
- AI 观影助手面板 UI。
- 媒体信息读取：视频尺寸、FourCC 编码、部分色彩元数据、设备 HDR 显示资格。
- SRT / WebVTT 基础解析。

## 需要接入后端 / 进一步开发的部分
- 弹幕目前为演示数据；生产版需接自建社区与外部弹幕 API、时间轴同步和碰撞检测。
- AI 助手、AI 实时字幕、AI 翻译、本地翻译目前提供界面和状态入口；需接入 Speech / Translation 能力或自己的模型服务。
- 在线字幕搜索、网盘导入需接入字幕源与网盘后端。
- ASS / SSA 字幕需集成 libass 等渲染引擎。
- 杜比格式不能仅凭 UI 或设备 HDR 资格判定。Dolby Vision / Atmos 需要按片源 Profile、编码、系统解码、设备及音频输出链路验证。
- 示例播放器没有内置真实内容授权、DRM、账号体系、播放历史或生产级错误恢复。

## 代码结构
- `CinematicPlayerApp.swift`：应用入口
- `PlayerScreen.swift`：视频层、覆盖层、文件导入与弹窗容器
- `PlayerControls.swift`：播放器控制栏与右侧快捷面板
- `PlayerViewModel.swift`：AVPlayer、媒体轨道、弹幕搜索、字幕搜索与状态
- `PlayerModels.swift`：数据模型
- `PlayerOverlays.swift`：弹幕、字幕、AI 助手面板
- `PlayerSettings.swift`：详细设置页
- `SubtitleParsers.swift`：SRT / VTT 解析器

注意：本源码包尚未在 Xcode / 真机环境完成编译与验收；请在目标 iOS 版本和设备上测试。
