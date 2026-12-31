// CoverBlur1037.swift
// HarkPlayer 播放页大海报「避开人脸的渐进模糊 + 雾化」B 版（用户 2026-12-31 发代码定版，
// 1052 结合现有 SeamlessCoverBackground/流动/律动层落地，律动层一律不动）。
//
// 效果：
//  · 脸保持清晰：用 Vision 找最低那张脸的下巴，模糊从下巴再往下 2% 开始；无脸默认 0.35
//  · 模糊带占封面高 25%，半径从 0 渐进到 12pt，模糊层饱和度 ×1.2 防发灰
//  · 雾化层：同一张封面 blur 40、最多 55% 不透明，把封面溶进下面的无缝流动背景
//  · 原有五段渐隐 mask、⑤ 压暗、SeamlessCoverBackground ①②③ 全部不动
//
// 调参（都在 CoverBlur1037 里）：
//  雾太重 → hazeOpacity 0.55 → 0.4；模糊带太长 → band 0.25 → 0.2；不够柔 → maxRadius 12 → 14
//  脸下留白 → faceMargin 0.02
//
// 1052 动态封面选路：TrackMotionOverlay 每份是独立 AVPlayer（MotionCoverView），
// 若带进 6 层渐进模糊 + 雾化 = 8 路视频解码，发热/掉帧。故按用户代码备选：
// 模糊层只放静态封面，动态封面只盖一次。1053 起动态封面在大海报态按模糊带淡出
// （起点全显 → 带尾全隐），下半露出模糊静态层，避脸不再被动态封面绕过，
// 也不新增视频解码路数；淡出带与模糊带同长，接缝被交叉淡化摊开。
//
// 1053 全修 C 路：
//  · 每份封面实例自己按 disp.cover 算起点（横滑进/出两份各用各的，不再共用
//    当前歌的起点错配）；缓存命中同步取，邻歌预取，异步落定不再下移模糊带。
//  · 8 层共用同一张已解码静态图（不再复制 8 份 MusicCoverFill 各自加载），
//    去 drawingGroup 逐帧重光栅；效果参数（6 层/半径 12/带 0.25/饱和 1.2/
//    雾 40·0.55）不变。
//  · 非方形封面 aspect-fill 裁剪后下巴坐标按可见矩形换算；误检加置信度门；
//    Vision 失败不缓存，下次重试。

import SwiftUI
import UIKit
import Vision
import ImageIO   // 1053 M9：CGImagePropertyOrientation 出处，不靠传递导入

// MARK: - 参数
enum CoverBlur1037 {
    static let fallbackStart: CGFloat = 0.35   // 无脸时的起点（封面高度比例，0=顶）
    static let faceMargin: CGFloat = 0.02      // 下巴往下留白
    static let maxStart: CGFloat = 0.80        // 脸再低也不晚于这里开始
    static let band: CGFloat = 0.25            // 模糊带长度
    static let maxRadius: CGFloat = 12
    static let steps = 6                       // 渐进层数（6 层够顺，再多只费 GPU）
    static let blurSaturation: Double = 1.2
    static let hazeRadius: CGFloat = 40
    static let hazeOpacity: Double = 0.55
    /// 1053 M15 误检置信度门：低于此值的「脸」（海报纹理/图案误检）不算。
    /// 真脸矩形置信度通常接近 1；门只挡低置信误检，不挡真脸。
    static let minFaceConfidence: Float = 0.5

    /// 1053 H9：图内下巴比例（0=图顶）→ 显示框内起点比例。
    /// 封面以 aspect-fill 居中裁剪进 frame，非方形图上下/左右被裁，
    /// 下巴在框里的位置 ≠ 图内比例，须按可见矩形换算：
    /// 显示图高 = 图高 × max(框宽/图宽, 框高/图高)，纵向居中偏移同理。
    static func displayStart(chin: FaceChin1037?, frameSize: CGSize) -> CGFloat {
        guard case let .chin(raw, imageSize) = chin,
              imageSize.width > 0, imageSize.height > 0,
              frameSize.width > 0, frameSize.height > 0 else {
            return fallbackStart
        }
        let scale = max(frameSize.width / imageSize.width,
                        frameSize.height / imageSize.height)
        let shownH = imageSize.height * scale
        let offsetY = (frameSize.height - shownH) / 2
        let shown = (offsetY + raw * shownH) / frameSize.height
        return min(maxStart, max(fallbackStart, shown + faceMargin))
    }
}

/// 1053 人脸检测结果：chin = 图内下巴比例 + 图尺寸（换算用）；
/// noFace = 确认无脸（可缓存）；检测失败用 nil 表示（不缓存，M16）。
enum FaceChin1037: Equatable, Sendable {
    case chin(CGFloat, CGSize)
    case noFace
}

// MARK: - 人脸起点缓存（同步可查 + 异步检测 + 预取）
/// 1053 M14：缓存命中必须同步拿到（init/body 首帧就是对的起点），
/// 故不用 actor，改锁保护的普通类；同键并发检测合并成一个任务。
final class FaceBlurStartCache1037: @unchecked Sendable {
    static let shared = FaceBlurStartCache1037()
    private let lock = NSLock()
    private var map: [String: FaceChin1037] = [:]
    private var order: [String] = []
    private var inflight: [String: Task<FaceChin1037?, Never>] = [:]

    /// 缓存键：封面字符串 + 图指纹，同 key 换图即新键（M17 同 key 换图重算）。
    static func key(cover: String, image: UIImage) -> String {
        cover + "|" + (image.cgImage.map { ArtworkFingerprint.of($0) } ?? "nocg")
    }

    /// 同步查缓存（只查表不检测，body/init 可调）；未命中返回 nil。
    func cached(key: String) -> FaceChin1037? {
        lock.withLock { map[key] }
    }

    /// 异步拿结果：命中直返；未命中检测一次并缓存。
    /// Vision 失败返回 nil 且不写缓存（M16），下次进入重试，不永久钉在 0.35。
    func chin(for image: UIImage, key: String) async -> FaceChin1037? {
        if let v = cached(key: key) { return v }
        let task: Task<FaceChin1037?, Never> = lock.withLock {
            if let t = inflight[key] { return t }
            let t = Task.detached(priority: .utility) { await Self.detect(image) }
            inflight[key] = t
            return t
        }
        let v = await task.value
        lock.withLock {
            inflight[key] = nil
            if let v, map[key] == nil {
                map[key] = v
                order.append(key)
                if order.count > 300 {
                    for old in order.prefix(50) { map[old] = nil }
                    order.removeFirst(50)
                }
            }
        }
        return v
    }

    /// 1053 M14 预取：邻歌封面缩略图 + 人脸起点提前算好，
    /// 横滑切过去时起点同步命中，模糊带不异步下移。
    func prefetch(cover: String) async {
        guard !cover.isEmpty else { return }
        var img = ArtworkManager.cached(cover, .thumb)
        if img == nil { img = await ArtworkManager.shared.image(cover, .thumb) }
        guard let img else { return }
        let k = Self.key(cover: cover, image: img)
        if cached(key: k) != nil { return }
        _ = await chin(for: img, key: k)
    }

    /// 返回 nil = 检测失败（无 cgImage / Vision 抛错），调用方不缓存。
    private static func detect(_ image: UIImage) async -> FaceChin1037? {
        guard let cg = image.cgImage else { return nil }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        let imageSize = image.size   // 已含方向校正，与 Vision 归一化坐标同系
        return await Task.detached(priority: .utility) { () -> FaceChin1037? in
            let req = VNDetectFaceRectanglesRequest()
            let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation)
            do { try handler.perform([req]) } catch { return nil }
            guard let faces = req.results, !faces.isEmpty else { return .noFace }
            // 太小的脸（背景路人、海报里的小照片）不算：面积 < 1.5% 忽略；
            // 1053 M15 再加置信度门，挡图案/纹理误检把起点拖偏。
            let real = faces.filter {
                $0.confidence >= CoverBlur1037.minFaceConfidence
                    && $0.boundingBox.width * $0.boundingBox.height >= 0.015
            }
            guard !real.isEmpty else { return .noFace }
            // Vision 原点在左下，minY 是脸的底边 → 换成从顶往下的图内比例。
            // 只存图内下巴，显示换算在 displayStart 按框尺寸做（H9）。
            guard let chin = real.map({ 1 - $0.boundingBox.minY }).max() else { return .noFace }
            return .chin(chin, imageSize)
        }.value
    }
}

extension CGImagePropertyOrientation {
    init(_ o: UIImage.Orientation) {
        switch o {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

// MARK: - 封面本体（清晰底 + 渐进模糊 + 雾化 + 动态封面）
/// 1053 起播放页封面唯一组件：卡片态/歌词小封面/iPad 宽屏/大海报/飞行封面
/// 共用同一身份，big653 分支切换不重置图与动态封面（M11）。
///  · 8 层共用同一张已解码静态图（H8），不再复制 MusicCoverFill。
///  · 起点按本实例 cover 算（H7），faceActive 只在大海报非 MV 时开（M17）。
///  · blurActive 关（MV/飞行隐藏期）时模糊 7 层不渲染（M10）；
///    visible 关时清晰底也不渲染，只留动态封面挂载保连续（父层 opacity 隐藏）。
///  · intensity 供飞行封面渐入模糊，落定 = 1 与 morphCover 无缝交接（M13）。
struct CoverBlurB1037: View {
    var cover: String?
    var size: CGSize
    var blurActive: Bool
    var faceActive: Bool
    var visible: Bool = true
    var intensity: CGFloat = 1
    var motionTrack: MusicTrack? = nil
    // 1056 歌手页头图复用同一套渐进模糊+雾化（此前只接播放页，歌手页没用，
    // 白底图露线）：参数可覆盖，默认全走 CoverBlur1037 定版值，播放页零变化。
    var bandOverride1056: CGFloat? = nil
    var radiusOverride1056: CGFloat? = nil
    var hazeRadiusOverride1056: CGFloat? = nil
    var hazeOpacityOverride1056: Double? = nil
    /// 1056 歌手页高清图拿不到时退回原图地址（同 MusicCoverFill fallback 口径）
    var fallback1056: String? = nil

    private var band1056: CGFloat { bandOverride1056 ?? CoverBlur1037.band }
    private var radius1056: CGFloat { radiusOverride1056 ?? CoverBlur1037.maxRadius }
    private var hazeRadius1056: CGFloat { hazeRadiusOverride1056 ?? CoverBlur1037.hazeRadius }
    private var hazeOpacity1056: Double { hazeOpacityOverride1056 ?? CoverBlur1037.hazeOpacity }

    private struct ImgState {
        var cover: String?
        var img: UIImage?
        var heroDone = false
    }
    private struct ChinState {
        var key: String
        var value: FaceChin1037
    }
    @State private var imgState: ImgState
    @State private var chinState: ChinState?

    init(cover: String?, size: CGSize, blurActive: Bool, faceActive: Bool,
         visible: Bool = true, intensity: CGFloat = 1, motionTrack: MusicTrack? = nil,
         bandOverride1056: CGFloat? = nil, radiusOverride1056: CGFloat? = nil,
         hazeRadiusOverride1056: CGFloat? = nil, hazeOpacityOverride1056: Double? = nil,
         fallback1056: String? = nil) {
        self.cover = cover
        self.size = size
        self.blurActive = blurActive
        self.faceActive = faceActive
        self.visible = visible
        self.intensity = intensity
        self.motionTrack = motionTrack
        self.bandOverride1056 = bandOverride1056
        self.radiusOverride1056 = radiusOverride1056
        self.hazeRadiusOverride1056 = hazeRadiusOverride1056
        self.hazeOpacityOverride1056 = hazeOpacityOverride1056
        self.fallback1056 = fallback1056
        _imgState = State(initialValue: Self.initialState(cover, fallback: fallback1056))
    }

    /// 首帧同步取已缓存图：大图 > 缩略图 > 模糊小图垫底（同 MusicCoverFill 口径）。
    /// 1056 fallback 只在主图缓存全空时垫底，异步加载仍先试主图。
    private static func initialState(_ cover: String?, fallback: String? = nil) -> ImgState {
        if let hero = ArtworkManager.cached(cover, .hero) {
            return ImgState(cover: cover, img: hero, heroDone: true)
        }
        if let thumb = ArtworkManager.cached(cover, .thumb) {
            return ImgState(cover: cover, img: thumb)
        }
        if let fb = ArtworkManager.cached(fallback, .hero) ?? ArtworkManager.cached(fallback, .thumb) {
            return ImgState(cover: cover, img: fb)
        }
        return ImgState(cover: cover, img: AlbumLook.cachedBlur(cover))
    }

    /// 当前缩略图指纹键（同 key 换图时键变，face 任务重算 M17）；
    /// 缩略图还没进缓存时为 pending，任务里加载后再算真键。
    private var faceKey: String {
        guard faceActive, let cover, !cover.isEmpty else { return "off" }
        guard let thumb = ArtworkManager.cached(cover, .thumb) else { return cover + "|pending" }
        return FaceBlurStartCache1037.key(cover: cover, image: thumb)
    }

    /// 有效下巴：本实例异步结果（键对得上）优先，否则同步查缓存（M14 首帧命中）。
    private func chin(forKey k: String) -> FaceChin1037? {
        if k == "off" { return nil }
        if let s = chinState, s.key == k { return s.value }
        return FaceBlurStartCache1037.shared.cached(key: k)
    }

    var body: some View {
        let fk = faceKey
        let start = CoverBlur1037.displayStart(chin: chin(forKey: fk), frameSize: size)
        ZStack {
            if visible {
                clearLayer
                if blurActive, let img = imgState.img {
                    blurLayers(img, start: start)
                    hazeLayer(img, start: start)
                }
            } else {
                Color.clear
            }
            if let motionTrack {
                motionLayer(motionTrack, start: start)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .animation(.easeOut(duration: 0.25), value: start)
        .task(id: cover ?? "") { await loadImage() }
        .task(id: fk) { await loadFace() }
        .onAppear { restore() }
        .onDisappear { release() }
    }

    // MARK: 各层（拆开防 morphCover 复杂表达式 type-check 超时）

    @ViewBuilder private var clearLayer: some View {
        if let img = imgState.img {
            Image(uiImage: img).resizable().scaledToFill()
                .frame(width: size.width, height: size.height)
                .id(ObjectIdentifier(img))
                .transition(.opacity)
        } else {
            ZStack {
                LinearGradient(colors: [Color(white: 0.25), Color(white: 0.1)],
                               startPoint: .top, endPoint: .bottom)
                Image(systemName: "music.note").font(.system(size: 70))
                    .foregroundStyle(.white.opacity(0.3))
            }
            .frame(width: size.width, height: size.height)
            .transition(.opacity)
        }
    }

    @ViewBuilder private func blurLayers(_ img: UIImage, start: CGFloat) -> some View {
        let end = min(1, start + band1056)
        let n = CoverBlur1037.steps
        ForEach(1...n, id: \.self) { i in
            let a = start + (end - start) * CGFloat(i - 1) / CGFloat(n)
            let b = start + (end - start) * CGFloat(i) / CGFloat(n)
            Image(uiImage: img).resizable().scaledToFill()
                .frame(width: size.width, height: size.height)
                .blur(radius: radius1056 * CGFloat(i) / CGFloat(n), opaque: true)
                .saturation(CoverBlur1037.blurSaturation)
                .mask(LinearGradient(stops: [.init(color: .clear, location: a),
                                             .init(color: .black, location: b)],
                                     startPoint: .top, endPoint: .bottom))
                .opacity(Double(intensity))
        }
    }

    private func hazeLayer(_ img: UIImage, start: CGFloat) -> some View {
        Image(uiImage: img).resizable().scaledToFill()
            .frame(width: size.width, height: size.height)
            .blur(radius: hazeRadius1056, opaque: true)
            .opacity(hazeOpacity1056 * Double(intensity))
            .mask(LinearGradient(stops: [
                .init(color: .clear,               location: max(0, start - 0.03)),
                .init(color: .black.opacity(0.25), location: start + band1056 * 0.45),
                .init(color: .black,               location: 1)
            ], startPoint: .top, endPoint: .bottom))
    }

    /// 动态封面只盖一次（不进模糊层复制，不增解码路数）。
    /// 大海报态按模糊带淡出（M12）：起点以上全显、带尾全隐，
    /// 下半露出模糊静态层，避脸不被绕过、接缝摊在整条带上；
    /// 非大海报态全显（原卡片/歌词小封面行为）。
    /// visible 关（飞行隐藏期）时淡到 0 但保持挂载播放，落定淡入不断流（M11）。
    private func motionLayer(_ track: MusicTrack, start: CGFloat) -> some View {
        let end = min(1, start + band1056)
        let stops: [Gradient.Stop] = blurActive
            ? [.init(color: .white, location: 0),
               .init(color: .white, location: start),
               .init(color: .clear, location: end),
               .init(color: .clear, location: 1)]
            : [.init(color: .white, location: 0),
               .init(color: .white, location: 1)]
        return TrackMotionOverlay(track: track)
            .frame(width: size.width, height: size.height)
            .mask(LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom))
            .opacity(visible ? 1 : 0)
            .animation(.easeInOut(duration: 0.4), value: visible)
    }

    // MARK: 加载

    /// 单图加载：缩略图先上、大图淡入（同 MusicCoverFill 节奏），8 层共用这一张。
    private func loadImage() async {
        let c = cover
        if imgState.cover != c {
            imgState = Self.initialState(c, fallback: fallback1056)
        }
        guard let c, !c.isEmpty, !imgState.heroDone else { return }
        if imgState.img == nil || imgState.img === AlbumLook.cachedBlur(c) {
            if let t = await ArtworkManager.shared.image(c, .thumb) {
                guard !Task.isCancelled, imgState.cover == c else { return }
                if imgState.img !== t {
                    withAnimation(.easeOut(duration: 0.25)) { imgState.img = t }
                }
            }
        }
        guard !Task.isCancelled, imgState.cover == c else { return }
        if let h = await ArtworkManager.shared.image(c, .hero) {
            guard !Task.isCancelled, imgState.cover == c else { return }
            if imgState.img !== h {
                withAnimation(.easeInOut(duration: 0.35)) {
                    imgState.img = h
                    imgState.heroDone = true
                }
            } else {
                imgState.heroDone = true
            }
            return
        }
        // 1056 主图（歌手页高清版）大图拿不到且当前只有垫底/缩略图时，
        // 退回原图地址的大图，不让头图停在占位。
        guard let fb = fallback1056, fb != c, !Task.isCancelled,
              imgState.cover == c,
              let h = await ArtworkManager.shared.image(fb, .hero) else { return }
        guard !Task.isCancelled, imgState.cover == c else { return }
        withAnimation(.easeInOut(duration: 0.35)) {
            imgState.img = h
            imgState.heroDone = true
        }
    }

    /// 人脸起点：只在 faceActive（大海报非 MV）时跑（M17）。
    /// 用缩略图检测（512px 足够定脸框，与预取同键）；缩略图拿不到退大图。
    private func loadFace() async {
        guard faceActive, let cover, !cover.isEmpty else { return }
        var img = ArtworkManager.cached(cover, .thumb)
        if img == nil { img = await ArtworkManager.shared.image(cover, .thumb) }
        if img == nil { img = ArtworkManager.cached(cover, .hero) }
        guard let img, !Task.isCancelled else { return }
        let k = FaceBlurStartCache1037.key(cover: cover, image: img)
        if let hit = FaceBlurStartCache1037.shared.cached(key: k) {
            chinState = ChinState(key: k, value: hit)
            return
        }
        guard let v = await FaceBlurStartCache1037.shared.chin(for: img, key: k),
              !Task.isCancelled else { return }   // 失败不钉值，下次重试（M16）
        chinState = ChinState(key: k, value: v)
    }

    /// 回到页面：缓存里还有大图就同步补回（同一帧，不淡入，同 MusicCoverFill）。
    private func restore() {
        guard imgState.cover == cover, !imgState.heroDone,
              let hero = ArtworkManager.cached(cover, .hero) else { return }
        imgState.img = hero
        imgState.heroDone = true
    }

    /// 页面消失：丢大图只留缩略图（缓存里那份还在，回来 restore 补回）。
    private func release() {
        guard imgState.heroDone else { return }
        imgState.img = ArtworkManager.cached(imgState.cover, .thumb)
            ?? AlbumLook.cachedBlur(imgState.cover)
        imgState.heroDone = false
    }
}
