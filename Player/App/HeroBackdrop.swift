import SwiftUI
import Observation
import CoreImage
import CoreImage.CIFilterBuiltins

// 1.23.252 Dynamic Background Sync Carousel：大海报左右滑，背景曾同步换成当前作品的模糊图。
// 1.23.447 背景极光/封面色全清：统一中性深海军蓝渐变，不再随海报换色、不再预模糊；
// HeroSync 的 urls / pos / set 接口保留兼容（轮播仍在写），海报本体照常显示。
// 1.23.565 影视主页背景改用音乐同一套 CinematicArtworkBackgroundEngine 取色
// （主色/辅助色渐变、模糊扩散、自动暗罩、交叉淡入），喂图不随机：
// 顶部大海报轮播当前张（HeroSync.urls/pos），滑动预览色、停稳后定版。

@MainActor @Observable
final class HeroSync {
    /// 每张海报对应的背景图地址（和海报同一张图）
    var urls: [URL?] = []
    /// 当前位置：2.3 = 从第 3 张往第 4 张滑了 30%
    var pos: CGFloat = 0
    /// 旧版预模糊小图缓存（1.23.447 起不再填充，保留属性兼容）
    var blurred: [URL: UIImage] = [:]

    func set(_ new: [URL?]) {
        if new != urls { urls = new; if pos > CGFloat(max(0, new.count - 1)) { pos = 0 } }
    }

    /// 缩到 180 宽再做高斯模糊：放大铺满时很柔和，滑动时只是叠两张小图，不卡
    nonisolated static func blur(_ img: UIImage) -> UIImage? {
        guard let cg = img.cgImage else { return nil }
        let scale = 180 / CGFloat(max(cg.width, 1))
        let ci = CIImage(cgImage: cg).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let f = CIFilter.gaussianBlur()
        f.inputImage = ci.clampedToExtent()
        f.radius = 9
        guard let o = f.outputImage?.cropped(to: ci.extent) else { return nil }
        let ctx = CIContext(options: [.useSoftwareRenderer: false])
        guard let r = ctx.createCGImage(o, from: ci.extent) else { return nil }
        return UIImage(cgImage: r)
    }
}

/// 1.23.565 独立背景层：影视自有引擎实例（不抢音乐共享引擎，
/// init 只在 shared 为空时登记，根视图音乐引擎先建），模糊半径 38
/// （海报文字人脸多，比音乐 22 更糊）；无海报/加载失败时引擎层透明，
/// 露出底下原深色 VideoBackdrop 兜底，不闪黑。
/// 1.23.565 影视共用背景引擎单例：主页轮播喂图，文件源/服务器/设置
/// 三个底栏页挂同一引擎层同色同步（主页变色三页跟着变、进三页不跳色）。
@MainActor enum VideoArtwork565 {
    static let engine = CinematicArtworkBackgroundEngine(blurRadius: 38)
}

struct HeroBlurBackdrop: View {
    let sync: HeroSync
    /// true = 影视主页（共用引擎）；品牌页传 false 用自有引擎，
    /// 浏览品牌海报不改主页/三页的共用色。
    var sharedEngine = true
    @StateObject private var ownEngine = CinematicArtworkBackgroundEngine(blurRadius: 38)
    private var engine: CinematicArtworkBackgroundEngine {
        sharedEngine ? VideoArtwork565.engine : ownEngine
    }

    var body: some View {
        ZStack {
            VideoSharedBackdrop565(engine: engine)
            HeroBackdropFeeder565(sync: sync, engine: engine)
        }
        .allowsHitTesting(false)
    }
}

/// 海报 URL → 引擎资源（轮播喂图与 566 静态代表海报共用）：
/// 本地文件走 localFile，http(s) 走 remote，其余 scheme 返回 nil 露深色兜底。
private func artworkSource565(_ url: URL) -> ArtworkSource? {
    if url.isFileURL { return .localFile(url) }
    guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
    return .remote(url)
}

/// 1.23.566 无轮播的分类/子分类/全部页静态背景：自有引擎（模糊 38，
/// 不抢主页共用色），喂该页第一张/代表海报取色，url 变（进子分类、
/// 换排序后首张变）交叉淡入 0.8s；无海报清引擎露原深色兜底。
struct VideoPosterBackdrop566: View {
    let url: URL?
    @StateObject private var engine = CinematicArtworkBackgroundEngine(blurRadius: 38)
    var body: some View {
        ZStack {
            VideoSharedBackdrop565(engine: engine)
            Color.clear.task(id: url) {
                guard let url, let s = artworkSource565(url) else { engine.clear(); return }
                await engine.setArtwork(s, duration: 0.8)
            }
        }
        .allowsHitTesting(false)
    }
}

extension View {
    /// 758 文件源/服务器/设置全线（含子页/弹窗）白底简洁：纯白底 + 浅色外观，
    /// 系统字色/玻璃/Form 自动深字；影视主页海报底不动（HeroBlurBackdrop 仍走引擎）。
    /// 685 旧名保留兼容全部调用点，语义已改为白底。
    func videoHomeBackdrop685() -> some View { whitePage758() }
    /// 942 影视弹窗统一（选集预览口径）：海报模糊底（566 引擎，poster 为 nil 用主页共用引擎
    /// 当前海报色）+ 暗罩渐变，分组卡白 7.5%（glassRows 走 isSheetGlass787 分支）圆角随
    /// 系统分组、分隔白 10%、边距 16；主字 15（ATV 菜单 917 条目字）、行高至少 48、字号锁定。
    /// 取代旧 glassPage 海军蓝 #171937 底 + 逐行大玻璃行；
    /// 1001 无海报时兜底为 VideoBackdrop 中性深灰，不再露海军蓝。
    func videoSheet942(poster: URL? = nil) -> some View {
        scrollContentBackground(.hidden)
            .background {
                ZStack {
                    if let poster { VideoPosterBackdrop566(url: poster) } else { VideoSharedBackdrop565() }
                    LinearGradient(colors: [.black.opacity(0.25), .black.opacity(0.55)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .ignoresSafeArea()
            }
            .environment(\.colorScheme, .dark)
            .environment(\.isWhitePage758, false)
            .environment(\.isSheetGlass787, true)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .preferredColorScheme(.dark)
            .tint(.white)
            .font(.system(size: 15))
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(18)
            .dynamicTypeSize(.large)   // 942 字号锁定不跟系统文字大小变
    }
    func whitePage758() -> some View {
        scrollContentBackground(.hidden)
            .background { Color.white.ignoresSafeArea() }
            .environment(\.colorScheme, .light)
            .environment(\.isWhitePage758, true)   // 764 给 glassRows 认：这是白底页
            .tint(.black)   // 808 白底页工具栏/控件深字：显式黑（primary 在深色窗口工具栏解析成白，白压白）
            .preferredColorScheme(.light)
            .toolbarColorScheme(.light, for: .navigationBar, .tabBar)
            .dynamicTypeSize(.large)   // 字号锁定不跟系统文字大小变（scaffold 经 videoHomeBackdrop685 同享）
    }
}

private struct WhitePage758Key: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var isWhitePage758: Bool {
        get { self[WhitePage758Key.self] }
        set { self[WhitePage758Key.self] = newValue }
    }
}

/// 共用背景层本体（无喂图）：深色兜底 + 引擎当前帧/预览色，
/// 引擎无帧时透明露深色。文件源/服务器/设置三页直接挂它。
struct VideoSharedBackdrop565: View {
    var engine: CinematicArtworkBackgroundEngine
    @ObservedObject private var observed: CinematicArtworkBackgroundEngine
    @MainActor init(engine: CinematicArtworkBackgroundEngine? = nil) {
        let e = engine ?? VideoArtwork565.engine
        self.engine = e
        _observed = ObservedObject(wrappedValue: e)
    }
    private var hasFrame: Bool { observed.current != nil || observed.previewColors != nil }
    var body: some View {
        ZStack {
            VideoBackdrop()
            CinematicArtworkBackground(engine: engine)
                .opacity(hasFrame ? 1 : 0)
                .animation(.easeInOut(duration: 0.5), value: hasFrame)
        }
        .allowsHitTesting(false)
    }
}

/// 喂图点：只读 HeroSync.pos/urls 的小视图，拖动每帧重绘只重绘它，
/// 不连带背景渐变层。滑动中最近张走 Preview 预览色（节流 0.12s，
/// 同音乐 previewAlbum：窗口内只留最新、尾随补发；只读缓存色不切图），
/// 位置停稳 280ms 后 Commit 当前张交叉淡入（自动轮播同路）。
private struct HeroBackdropFeeder565: View {
    let sync: HeroSync
    let engine: CinematicArtworkBackgroundEngine
    @State private var committed: Int? = nil
    @State private var lastPreview: Int? = nil
    @State private var lastPreviewAt = Date.distantPast
    @State private var previewTask: Task<Void, Never>? = nil
    @State private var commitTask: Task<Void, Never>? = nil
    @State private var warmTask: Task<Void, Never>? = nil
    @State private var warmedKey = ""

    var body: some View {
        Color.clear
            .onAppear { urlsChanged() }
            .onChange(of: sync.urls) { _, _ in urlsChanged() }
            .onChange(of: sync.pos) { _, _ in posChanged() }
    }

    private var nearest: Int? {
        guard !sync.urls.isEmpty else { return nil }
        return min(max(Int(sync.pos.rounded()), 0), sync.urls.count - 1)
    }

    private func source(at i: Int) -> ArtworkSource? {
        guard sync.urls.indices.contains(i), let url = sync.urls[i] else { return nil }
        return artworkSource565(url)
    }

    /// 轮播海报组变化：预热全部取色（滑动 Preview 才有色可叠），
    /// 当前张立即 Commit（首次进主页背景直接是当前大海报色）。
    private func urlsChanged() {
        let key = sync.urls.map { $0?.absoluteString ?? "-" }.joined(separator: "|")
        guard key != warmedKey else { return }
        warmedKey = key
        warmTask?.cancel()
        let sources = sync.urls.indices.compactMap { source(at: $0) }
        warmTask = Task {
            for s in sources {
                if Task.isCancelled { return }
                await engine.warmArtwork(s)
            }
        }
        if let i = nearest { commit(i) }
    }

    private func posChanged() {
        guard let i = nearest else { return }
        if i != committed { preview(i) }
        // 停稳定版：每次位置变化重置计时，280ms 不再动才 Commit 最近张
        commitTask?.cancel()
        commitTask = Task {
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled, let j = nearest, j != committed else { return }
            commit(j)
        }
    }

    private func preview(_ i: Int) {
        guard lastPreview != i else { return }
        let elapsed = Date().timeIntervalSince(lastPreviewAt)
        if elapsed < 0.12 {
            previewTask?.cancel()
            previewTask = Task {
                try? await Task.sleep(for: .milliseconds(Int((0.12 - elapsed) * 1000)))
                guard !Task.isCancelled else { return }
                applyPreview(i)
            }
            return
        }
        applyPreview(i)
    }

    private func applyPreview(_ i: Int) {
        guard i != committed else { engine.clearPreview(); return }
        lastPreview = i
        lastPreviewAt = Date()
        guard let s = source(at: i) else { engine.clearPreview(); return }
        Task { await engine.previewArtwork(s) }
    }

    private func commit(_ i: Int) {
        guard i != committed else { engine.clearPreview(); return }
        committed = i
        lastPreview = nil
        guard let s = source(at: i) else {
            engine.clear()   // 当前张无海报：清引擎层，露原深色背景，不留上一张色
            return
        }
        Task { await engine.setArtwork(s, duration: 0.8) }
    }
}
