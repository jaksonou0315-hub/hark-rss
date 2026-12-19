import SwiftUI
import UIKit

/// 1.23.502 拖动 Preview 预览色：只叠颜色渐变，不切背景图片。
public struct ArtworkPreviewColors: Identifiable {
    public let id: String
    public let primary: Color
    public let secondary: Color
}

public struct ArtworkBackgroundFrame: Identifiable {
    public let id: String
    public let image: UIImage
    public let primary: Color
    public let secondary: Color
    public let darkness: Double
}

@MainActor
public final class CinematicArtworkBackgroundEngine: ObservableObject {
    @Published public private(set) var previous: ArtworkBackgroundFrame?
    @Published public private(set) var current: ArtworkBackgroundFrame?
    @Published public private(set) var isLoading = false
    @Published public private(set) var isTransitioning = false
    @Published public private(set) var lastError: String?
    /// 双状态 Preview 层颜色（Commit 安装新封面后清除淡出）。
    @Published public private(set) var previewColors: ArtworkPreviewColors?

    public var transitionDuration: Double = 0.72
    /// 1.23.565 背景模糊半径：音乐默认 22；影视海报文字人脸多，影视主页实例传 38
    public let blurRadius: Double
    private let processor = ArtworkProcessor()
    private var activeTask: Task<Void, Never>?
    private var transitionTask: Task<Void, Never>?
    private var requestID = UUID()
    private var currentSourceKey: String?
    private var pendingSourceKey: String? // 496 同封面加载中重复请求（专辑页→播放器）不取消重来
    private var previewToken = UUID() // 502 预览 latest-wins，旧预览不覆盖新预览/Commit

    /// 1.23.511 根视图创建的共享引擎弱引用：首页只取引用喂图，
    /// 不用 @EnvironmentObject 订阅引擎发布（预览色/切换状态每变
    /// 一次整页玻璃胶囊就重绘抖动）。背景视图仍正常观察引擎。
    public static weak var shared: CinematicArtworkBackgroundEngine?

    // 524 shared 只认根视图先建的共享引擎；播客专辑页等自有实例不劫持首页喂图
    public init(blurRadius: Double = 22) { self.blurRadius = blurRadius; if Self.shared == nil { Self.shared = self } }

    /// Preview：拖动中只更新预览颜色层。从已缓存取色结果拿主辅色，
    /// 未缓存不下载、不处理、不切背景图片（保留当前背景图）。
    public func previewArtwork(_ source: ArtworkSource) async {
        let key = source.cacheKey
        guard key != currentSourceKey else { clearPreview(); return }
        let token = UUID(); previewToken = token
        guard let colors = await processor.cachedColors(source, blurRadius: blurRadius),
              previewToken == token else { return }
        previewColors = ArtworkPreviewColors(
            id: key,
            primary: Color(red: colors.primary.red, green: colors.primary.green, blue: colors.primary.blue),
            secondary: Color(red: colors.secondary.red, green: colors.secondary.green, blue: colors.secondary.blue))
    }

    /// 1.23.565 预热取色+模糊进缓存（不切背景）：影视轮播 8 张海报先备好，
    /// 滑动 Preview 才有缓存色可叠；失败静默，Commit 时引擎自会重试/保留旧背景。
    public func warmArtwork(_ source: ArtworkSource) async {
        _ = try? await processor.process(source, assetData: nil, blurRadius: blurRadius)
    }

    public func clearPreview() {
        previewToken = UUID()
        if previewColors != nil { previewColors = nil }
    }

    /// Commit：吸附/播放后正式切换背景封面交叉淡入。
    /// 同一资源不会重复加载；新请求会使旧请求失效（latest-wins）。
    public func setArtwork(_ source: ArtworkSource, fallback: ArtworkSource? = nil, duration: Double = 0.8) async {
        let key = source.cacheKey
        guard key != currentSourceKey, key != pendingSourceKey else {
            clearPreview() // 拖回当前封面吸附：预览色层淡出，图片不重播
            return
        }
        previewToken = UUID() // Commit 后旧预览结果不再写入
        transitionDuration = duration // 496 页面切换 0.8 秒、播放器切歌传 0.65（用户最终切换参数）
        pendingSourceKey = key
        let id = UUID()
        requestID = id
        activeTask?.cancel()
        isLoading = true
        lastError = nil

        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let assetData: Data? = await MainActor.run { () -> Data? in
                    if case let .asset(name, _) = source, let image = UIImage(named: name),
                       let data = image.jpegData(compressionQuality: 0.95) { return data }
                    return nil
                }
                let processed: ProcessedArtwork
                do {
                    processed = try await processor.process(source, assetData: assetData, blurRadius: blurRadius)
                } catch {
                    // 主图失败退回兜底图（歌手页：大歌手图片失败 → 专辑封面）
                    guard let fallback, fallback.cacheKey != source.cacheKey else { throw error }
                    processed = try await processor.process(fallback, assetData: nil, blurRadius: blurRadius)
                }
                try Task.checkCancellation()
                guard requestID == id else { return }
                guard let image = UIImage(data: processed.blurredJPEG) else { throw ArtworkEngineError.invalidImage }
                let frame = ArtworkBackgroundFrame(
                    id: key,
                    image: image,
                    primary: Color(red: processed.primary.red, green: processed.primary.green, blue: processed.primary.blue),
                    secondary: Color(red: processed.secondary.red, green: processed.secondary.green, blue: processed.secondary.blue),
                    darkness: processed.darkness
                )
                install(frame)
                clearPreview() // Commit 完成：预览色层淡出/清除
                currentSourceKey = key
                if pendingSourceKey == key { pendingSourceKey = nil }
                isLoading = false
            } catch is CancellationError {
                // 新请求已经接管，不显示旧请求的错误。
            } catch {
                guard requestID == id else { return }
                if pendingSourceKey == key { pendingSourceKey = nil }
                lastError = error.localizedDescription
                isLoading = false
                // 失败时保留当前背景，不闪黑。
            }
        }
        await activeTask?.value
    }

    private func install(_ frame: ArtworkBackgroundFrame) {
        transitionTask?.cancel()
        previous = current
        current = frame
        guard previous != nil else { isTransitioning = false; return }
        isTransitioning = true
        transitionTask = Task { [weak self] in
            guard let self else { return }
            await Task.yield() // 先让 SwiftUI 绘制旧图，再触发淡入淡出动画。
            guard !Task.isCancelled else { return }
            isTransitioning = false
            try? await Task.sleep(for: .seconds(transitionDuration))
            guard !Task.isCancelled else { return }
            previous = nil
        }
    }

    public func clear() {
        requestID = UUID()
        activeTask?.cancel()
        transitionTask?.cancel()
        previous = nil
        current = nil
        previewColors = nil
        isTransitioning = false
        currentSourceKey = nil
        pendingSourceKey = nil
        isLoading = false
        lastError = nil
    }
}


extension ArtworkSource {
    /// 现有封面字符串 → 引擎资源：http(s) 网络地址 / 本地封面文件名；
    /// 电台生成台标键（radioart:）和空字符串返回 nil（调用方保留旧背景）。
    static func fromCover(_ cover: String?) -> ArtworkSource? {
        guard let cover, !cover.isEmpty, !RadioArtImage.isKey(cover) else { return nil }
        if cover.hasPrefix("http"), let url = URL(string: cover) {
            return .remote(url)
        }
        return .localFile(MusicStore.coverURL(cover))
    }
}
