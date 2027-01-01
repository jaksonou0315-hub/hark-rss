import SwiftUI
import UIKit
import CoreImage
import CryptoKit

// MARK: - Local marks (favorite / watchlist / watched)

final class ItemMarks: ObservableObject {
    static let shared = ItemMarks()
    private let d = UserDefaults.standard
    @Published var favorites: Set<String> { didSet { d.set(Array(favorites), forKey: "marks.fav"); changed() } }
    @Published var watchlist: Set<String> { didSet { d.set(Array(watchlist), forKey: "marks.list"); changed() } }
    @Published var watched: Set<String> { didSet { d.set(Array(watched), forKey: "marks.watched"); changed() } }
    /// set while 多设备同步 writes another device's marks in (so that isn't counted as a local change)
    var syncing = false
    private func changed() {
        guard !syncing else { return }
        d.set(Date(), forKey: "sync.marksAt")
        NotificationCenter.default.post(name: .marksChanged, object: nil)
    }
    private init() {
        favorites = Set(d.stringArray(forKey: "marks.fav") ?? [])
        watchlist = Set(d.stringArray(forKey: "marks.list") ?? [])
        watched = Set(d.stringArray(forKey: "marks.watched") ?? [])
    }
    func toggle(_ set: ReferenceWritableKeyPath<ItemMarks, Set<String>>, _ id: String) {
        if self[keyPath: set].contains(id) { self[keyPath: set].remove(id) } else { self[keyPath: set].insert(id) }
    }
}

// MARK: - Poster tone (average color for the blended background)

@MainActor
final class PosterTone: ObservableObject {
    @Published var color: Color = Color(white: 0.16)
    @Published var isLight = false
    @Published var image: UIImage?
    /// small pre-blurred copy for the page background (blurring the full poster live on every frame heated the phone)
    @Published var blurred: UIImage?
    private static let blurCache = NSCache<NSURL, UIImage>()
    private var loaded: URL?
    private static let ctx = CIContext(options: [.workingColorSpace: NSNull()])

    nonisolated private static func makeBlurred(_ img: UIImage) -> UIImage? {
        // shrink to ~160 px first: a blur this strong loses nothing, and it is ~100× less work
        let w: CGFloat = 160, h = w * img.size.height / max(img.size.width, 1)
        let small = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
            .image { _ in img.draw(in: CGRect(x: 0, y: 0, width: w, height: h)) }
        guard let ci = CIImage(image: small) else { return nil }
        let blurred = ci.clampedToExtent().applyingGaussianBlur(sigma: 9).cropped(to: ci.extent)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.25])
        let ctx = CIContext(options: [.useSoftwareRenderer: false])
        guard let cg = ctx.createCGImage(blurred, from: ci.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    // MARK: 1.23.39 主色 + 模糊背景预算并落盘：进详情时同步读出来直接用，不再先灰后渐变
    nonisolated(unsafe) private static let bgCtx = CIContext(options: [.workingColorSpace: NSNull()])
    private static var toneMem: [URL: (UIImage, Color)] = [:]
    nonisolated private static let toneDir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("poster-tone", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    nonisolated private static func toneBase(_ u: URL) -> URL {
        let h = SHA256.hash(data: Data(u.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined().prefix(32)
        return toneDir.appendingPathComponent(String(h))
    }
    nonisolated static func hasTone(_ u: URL) -> Bool {
        FileManager.default.fileExists(atPath: toneBase(u).appendingPathExtension("rgb").path)
    }
    /// average of the bottom third (what the background continues from), muted so text stays readable
    nonisolated static func avgColor(_ img: UIImage) -> (Double, Double, Double)? {
        guard let ci = CIImage(image: img) else { return nil }
        let e = ci.extent
        let region = CGRect(x: e.minX, y: e.minY, width: e.width, height: e.height / 3)
        guard let f = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: ci, kCIInputExtentKey: CIVector(cgRect: region)]),
              let out = f.outputImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        bgCtx.render(out, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        var r = Double(px[0]) / 255, g = Double(px[1]) / 255, b = Double(px[2]) / 255
        let lum = 0.299 * r + 0.587 * g + 0.114 * b
        let k = 0.55
        r = r * k + lum * (1 - k); g = g * k + lum * (1 - k); b = b * k + lum * (1 - k)
        let dim = 0.62
        return (r * dim, g * dim, b * dim)
    }
    nonisolated private static func writeTone(_ u: URL, _ blurred: UIImage, _ c: (Double, Double, Double)) {
        let base = toneBase(u)
        if let j = blurred.jpegData(compressionQuality: 0.8) { try? j.write(to: base.appendingPathExtension("jpg"), options: .atomic) }
        try? "\(c.0),\(c.1),\(c.2)".data(using: .utf8)?.write(to: base.appendingPathExtension("rgb"), options: .atomic)
    }
    nonisolated private static func readTone(_ u: URL) -> (UIImage, (Double, Double, Double))? {
        let base = toneBase(u)
        guard let s = try? String(contentsOf: base.appendingPathExtension("rgb"), encoding: .utf8) else { return nil }
        let v = s.split(separator: ",").compactMap { Double($0) }
        guard v.count == 3, let img = UIImage(contentsOfFile: base.appendingPathExtension("jpg").path) else { return nil }
        return (img, (v[0], v[1], v[2]))
    }
    /// 预存海报时调用（后台、低优先）；1023 H8 查失败账本、本地假 URL 不发网络
    nonisolated static func prime(_ u: URL) async {
        guard !hasTone(u), !ScrapeFailures.shared.blocked(.image(u)) else { return }
        var img = PosterCache.readDisk(u)
        if img == nil, ["http", "https"].contains(u.scheme?.lowercased() ?? ""),
           (u.host ?? "").lowercased() != "local.hark" {
            img = await PosterCache.fetch(u, attempts: 1, background: true)
        }
        guard let img, let b = makeBlurred(img), let c = avgColor(img) else { return }
        writeTone(u, b, c)
    }
    /// 同步读缓存直接套用（不带动画）。有缓存返回 true。
    @discardableResult
    func applyCached(_ url: URL?) -> Bool {
        guard let url else { return false }
        var hit: (UIImage, Color)? = Self.toneMem[url]
        if hit == nil, let (img, c) = Self.readTone(url) {
            hit = (img, Color(red: c.0, green: c.1, blue: c.2))
            Self.toneMem[url] = hit
        }
        guard let (b, c) = hit else { return false }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            blurred = b; color = c; isLight = false
            if image == nil { image = PosterCache.shared.cached(url) }
        }
        return true
    }
    // 1023 H8 代际校验：换片/换图后旧请求完成不许套到新图上
    private var loadGen1023 = 0
    private var hiGen1023 = 0

    /// 1023 H8 统一走 PosterCache（内存→磁盘→网络/代理），查失败账本、
    /// 本地假 URL 只读盘；失败记账。原旁路直下全图、每次进详情重下。
    private func fetch1023(_ url: URL) async -> UIImage? {
        if let c = PosterCache.shared.cached(url) { return c }
        if let d = await PosterCache.shared.loadLocal(url) { return d }
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              (url.host ?? "").lowercased() != "local.hark",
              !ScrapeFailures.shared.blocked(.image(url)) else { return nil }
        if let img = await PosterCache.shared.load(url) { return img }
        ScrapeFailures.shared.fail(.image(url))
        return nil
    }

    /// 高清海报只换主图，不重算底色（原来会再渐变一次）
    func loadHiImage(_ url: URL) async {
        hiGen1023 += 1
        let gen = hiGen1023
        guard let img = await fetch1023(url), gen == hiGen1023 else { return }
        image = img
    }

    func load(_ url: URL?) async {
        guard let url, url != loaded else { return }
        loadGen1023 += 1
        let gen = loadGen1023
        let cached = applyCached(url)
        // 1023 H8 失败不设 loaded：下次进详情重试（原失败永不重试）
        guard let img = await fetch1023(url), gen == loadGen1023 else { return }
        loaded = url
        image = img
        if cached { return }
        let b: UIImage?
        if let c = Self.blurCache.object(forKey: url as NSURL) { b = c }
        else { b = await Task.detached(priority: .utility) { Self.makeBlurred(img) }.value }
        let c = await Task.detached(priority: .utility) { Self.avgColor(img) }.value
        guard gen == loadGen1023 else { return }
        if let b { Self.blurCache.setObject(b, forKey: url as NSURL); withAnimation(.easeOut(duration: 0.35)) { blurred = b } }
        if let c { withAnimation(.easeOut(duration: 0.4)) { color = Color(red: c.0, green: c.1, blue: c.2); isLight = false } }
        if let b, let c {
            Self.toneMem[url] = (b, Color(red: c.0, green: c.1, blue: c.2))
            Task.detached(priority: .utility) { Self.writeTone(url, b, c) }
        }
    }
}

// MARK: - Detail page

struct DetailView: View {
    // 1047 相关推荐竖海报统一尺寸（手机/iPad 全同，2:3）
    static let relW1047: CGFloat = 124
    static let relH1047: CGFloat = 186
    let itemId: String
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var sources: SourceStore
    @State private var rescanMsg: String?
    @State private var nfoBanner: (ok: Bool, msg: String)?
    @State private var nfoOpen = false
    @State private var nfoReading = false
    @EnvironmentObject var router: PlaybackRouter
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var marks = ItemMarks.shared
    @StateObject private var tone = PosterTone()
    @State private var season: Int?
    @State private var showVersions = false
    @ObservedObject private var seasonVersions = SeasonVersions.shared
    @State private var pickedEp: String?
    @State private var epOverview: [String: String] = [:]
    @State private var details: TMDBDetails?
    @State private var expanded = false
    @State private var showAllEpisodes = false
    @State private var showEdit = false
    @State private var askVersion = false
    @State private var editVersion: String?     // 版本 long-press › 编辑信息: that file only
    @State private var barsVisible = true
    @State private var confirmRemove = false
    @State private var confirmDeleteDownload933 = false
    @State private var deleteVersion: LibraryFile?
    @State private var deleteError: String?
    @ObservedObject private var dl = DownloadStore.shared
    // 1.23.252 Cinematic Transition：各区块渐次出现（一次性），顶部大图随滚动收缩（只动这一层，不重排整页）
    @State private var shown = false
    @State private var heroScroll = DetailHeroScroll()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var hSize1004   // 1004 iPad regular 左右版式闸门

    /// 1042 iPad 大海报闸门与首页统一按实际内容宽（>=600 走 PadHero，
    /// 分屏 2/3 窗同口径；<600 窄窗原上下版式），不再只看 sizeClass
    /// regular 造成 regular/compact 两张脸。首帧未测宽时 sizeClass 兜底。
    @State private var detailW1042: CGFloat = 0
    private var padDetail1004: Bool {
        Device.isPad && (detailW1042 > 0 ? padHeroActive1042(width: detailW1042) : hSize1004 == .regular)
    }
    @ObservedObject private var orient1036 = PadOrientation1036.shared   // 1038 头图方向

    private var item: LibraryItem? { library.item(library.resolve(itemId)) }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                backdrop(geo.size)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { v in
                        if abs(detailW1042 - v) > 0.5 { detailW1042 = v }
                    }
                if let item {
                    ScrollView {
                        VStack(spacing: 0) {
                            hero(item, width: geo.size.width, height: heroHeight1004(geo.size))
                            VStack(alignment: .leading, spacing: 26) {
                                // 1004 iPad regular 三图标已移进 hero 右组，海报下不再重复一排
                                if !padDetail1004 { actionRow(item).staggerIn(shown, 3, reduceMotion) }
                                overview(item).staggerIn(shown, 4, reduceMotion)
                                Group {
                                    if item.isTV { episodes(item) } else if item.files.count > 1 { versions(item) }
                                }.staggerIn(shown, 5, reduceMotion)
                                if let f = firstPlayable(item) { MediaInfoCards(file: f, runtimeMin: details?.runtime).staggerIn(shown, 6, reduceMotion) }
                                cast.staggerIn(shown, 6, reduceMotion)
                                genres.staggerIn(shown, 6, reduceMotion)
                                recent(item).staggerIn(shown, 6, reduceMotion)
                                locations(item).staggerIn(shown, 6, reduceMotion)
                            }
                            .padding(.top, 18)
                            .padding(.bottom, 50)
                            .frame(maxWidth: 1120)   // 978 iPad 内容列封顶居中（hero 全宽不变，手机宽<1120 原样）
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .scrollIndicators(.hidden)
                    .ignoresSafeArea(edges: .top)
                    // pull down = rescan only this title's folders
                    .refreshable {
                        withAnimation { rescanMsg = "正在重新扫描「\(item.title)」…" }
                        let r = await library.rescanItem(item.id)
                        withAnimation { rescanMsg = r }
                        Task {
                            try? await Task.sleep(nanoseconds: 3_000_000_000)
                            withAnimation { if rescanMsg == r { rescanMsg = nil } }
                        }
                    }
                    // 1.23.252 顶部大图收缩：滚动位置写进独立的小对象，只有大图那一层跟着变（scale / offset / opacity）
                    .onScrollGeometryChange(for: CGFloat.self) { g in
                        (g.contentOffset.y + g.contentInsets.top).rounded()
                    } action: { _, y in
                        heroScroll.y = y
                    }
                    .onScrollGeometryChange(for: Bool.self) { g in
                        g.contentOffset.y + g.contentInsets.top < 30
                    } action: { _, atTop in
                        if atTop != barsVisible { withAnimation(.easeInOut(duration: 0.2)) { barsVisible = atTop } }
                    }
                    topBar(item)
                        .padding(.top, Self.windowTopInset)
                        .ignoresSafeArea(edges: .top)
                        .opacity(barsVisible ? 1 : 0)
                        .offset(y: barsVisible ? 0 : -20)
                        .allowsHitTesting(barsVisible)
                } else {
                    // 661 空态出口：条目已移除/未加载时给返回，不整页空白
                    VStack(spacing: 14) {
                        Image(systemName: "film.stack").font(.system(size: 40)).foregroundStyle(.white.opacity(0.6))
                        Text("这个条目不在媒体库里了").foregroundStyle(.white.opacity(0.8))
                        Button("返回") { dismiss() }.glassButton(prominent: true)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .overlay(alignment: .top) {
            if let m = rescanMsg {
                HStack(spacing: 8) {
                    if m.hasPrefix("正在") { ProgressView().tint(.white) }
                    Text(m).font(.subheadline.weight(.medium)).lineLimit(2)
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .glass(in: Capsule())
                .padding(.top, 54).padding(.horizontal, 24)
                .transition(.move(edge: .top).combined(with: .opacity))
                .onTapGesture { rescanMsg = nil }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .toolbarVisibility(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .tabBar)
        .hidesPadBar979()   // 979 iPad 胶囊同藏
        .foregroundStyle(.white)
        .onChange(of: orient1036.portrait) { _, _ in
            // 1042 旋转后取色图跟头图方向走，渐隐交界不露缝
            if padDetail1004, let item { Task { await tone.load(heroArt1042(item)) } }
        }
        .task(id: "enrich|" + itemId) { await library.enrichOnDetail(itemId) }
        .onAppear {
            // 1.23.39：先同步套用缓存的底色 / 模糊背景 / 详情，进来就是最终样子
            if !shown { shown = true }      // 1.23.252 渐次出现（每个区块自带很短的错开延迟）
            guard let item else { return }
            tone.applyCached(heroArt1042(item))   // 1042 取色跟头图方向（竖屏竖图/横屏横图）
            if details == nil, let id = TMDB.detailsId(item) {
                details = TMDB.cachedDetails(id: id, tv: item.isTV) ?? ((item.tmdbId ?? 0) > 0 ? nil : TMDB.cachedDetails(id: id, tv: !item.isTV))
            }
        }
        .task(id: "\(itemId)|\(item?.poster?.absoluteString ?? "")|\(item?.backdrop?.absoluteString ?? "")") {
            if season == nil { season = item?.seasons.first }
            guard let item else { return }
            let channelArt = heroArt1042(item)   // 1042 同上
            Task { await tone.load(channelArt) }
            // 1.23.39：本地 NFO（tmdbId 为负）或没匹配时，用文件名里的 tmdbid；拉不到换类型再试，网络失败 3 秒后再试一次
            if let id = TMDB.detailsId(item) {
                let had = details != nil
                var d = await TMDB.details(id: id, tv: item.isTV)
                if d == nil, (item.tmdbId ?? 0) <= 0 { d = await TMDB.details(id: id, tv: !item.isTV) }     // 只对文件名里的 id 换类型试
                if d == nil {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    d = await TMDB.details(id: id, tv: item.isTV)
                }
                guard let d else { return }
                if had { details = d } else { withAnimation { details = d } }
                // 中文名缓存: cast names TMDB left in Latin letters
                let cast = d.cast
                if !cast.isEmpty {
                    let zh = await ZhNames.localizeCast(cast)
                    if zh != cast { details?.cast = zh }
                }
                // 1023 M10 本地 poster 不被 TMDB posterHi 顶掉（异图不换主图）
                // 1042 iPad 竖屏头图同口径：同图 posterHi 到位取色跟上
                if (!Device.isPad || (padDetail1004 && orient1036.portrait)),
                   let hi = d.posterHi, hi != item.poster, item.poster == nil || sameArt1023(hi, item.poster) {
                    await tone.loadHiImage(hi)
                }
            }
        }
        // 1023 M17 选集/相关推荐/演职图预取（只读盘解码），横滑不闪占位
        .task(id: "prefetch1023|\(itemId)|\(details?.cast.count ?? 0)|\(season ?? -1)") {
            guard let item else { return }
            var urls: [URL] = []
            urls += item.episodes(season: season ?? item.seasons.first).prefix(30)
                .compactMap { tmdbSize1023($0.still, "w780") ?? $0.still ?? itemArtURL1031(item) }
            urls += related(item).compactMap { itemArtURL1031($0) }
            urls += (details?.cast ?? []).compactMap { tmdbSize1023($0.photo, "w342") ?? $0.photo }
            if !urls.isEmpty { PosterCache.shared.prefetch(urls) }
        }
        .confirmationDialog("选择播放版本", isPresented: $askVersion, titleVisibility: .visible) {
            if let item {
                ForEach(item.files) { f in Button(f.file.name) { play(f, item) } }
            }
            Button("取消", role: .cancel) {}
        }
        .sheet(isPresented: $showEdit, onDismiss: { editVersion = nil }) { if let item { EditInfoView(item: item, splitFileId: editVersion).sheetSize623(.large) } }
        .confirmationDialog("删除下载？", isPresented: $confirmDeleteDownload933, titleVisibility: .visible) {
            if let item {
                Button("删除 \(downloadTargets(item).count) 个已下载文件", role: .destructive) {
                    for f in downloadTargets(item) { dl.delete(f.id) }
                }
            }
            Button("取消", role: .cancel) {}
        } message: { Text("只删本机离线副本，媒体库和网盘文件不受影响。") }
        .confirmationDialog("从媒体库中移除？", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("移除", role: .destructive) { library.removeItem(library.resolve(itemId)); dismiss() }
        } message: { Text("网盘里的文件不会被删除，可在 设置 › 媒体库 里恢复。") }
        .overlay(alignment: .bottom) { downloadBadge }
        // 1.23.487 相关推荐改 value 链接走栈根 detailRouteDestination() 单份注册（HomeView 影视/搜索两栈根），
        // 详情页递归推详情页时本页不再每层挂 item 推送；zoom 来源串不变
        .sheet(isPresented: $showVersions) {
            if let item { SeasonVersionSheet(item: item, season: season ?? item.seasons.first).environmentObject(sources) }
        }
        .sheet(isPresented: $showAllEpisodes) {
            if let item { AllEpisodesSheet(item: item, season: $season, play: { play($0, item) }).sheetSize623(.fixed) } // 608 无档位短列表补三分之一可上拉
        }
        .dynamicTypeSize(.large)   // 942 详情主干字号锁定（原搜索栈进锁、主页栈进不锁两张脸）
    }

    // MARK: hero

    /// 1.23.567 详情页背景读取该影视的主海报取色：同 565/566 引擎法
    /// （主色/辅助/点缀、模糊 38、自动暗罩、交叉淡入 0.8s、自有引擎
    /// 不抢主页共用色）。喂图口径同 566：iPad 用 backdrop、手机用
    /// poster（主海报），缺一补另一，TMDB backdrop 兜底；相关推荐进
    /// 新详情是新页面自有引擎随新片变色，无海报露原深色兜底。
    /// 1042 头图链首（背景喂图/取色共用）：iPad 大海报竖屏竖图链首、
    /// 横屏横图链首；手机/窄窗原 hero 链口径不变。
    private func heroArt1042(_ it: LibraryItem) -> URL? {
        if padDetail1004 {
            return firstArt1031(orient1036.portrait
                ? heroPosterChain1036(poster: it.poster, posterHi: details?.posterHi)
                : heroBackdropChain1042(backdrop: it.backdrop, detailsBackdrop: details?.backdrop))
        }
        return heroChain1023(poster: it.poster, backdrop: it.backdrop, posterHi: details?.posterHi,
                             detailsBackdrop: details?.backdrop).compactMap { $0 }.first
    }
    private var mainPosterURL567: URL? {
        guard let item else { return nil }
        return heroArt1042(item)
    }

    @ViewBuilder private func backdrop(_ size: CGSize) -> some View {
        VideoPosterBackdrop566(url: mainPosterURL567)
    }

    /// 1004 hero 高：iPad regular 横屏约 45% 屏高、竖屏约 30%（预览 v2，
    /// 11 寸横 1194×834≈375pt、竖 834×1194≈358pt）；原 iPad
    /// max(420,min(w*0.56,h*0.72)) 横≈600pt/竖≈467pt。手机与分屏窄窗原公式。
    private func heroHeight1004(_ size: CGSize) -> CGFloat {
        if padDetail1004 {
            // 1038 iPad 顶部大海报：竖屏高 = 宽×4/3（834≈1112）、
            // 横屏高 = 宽×9/16（1194≈672）。
            return padHeroHeight1042(width: size.width, portrait: orient1036.portrait)
        }
        return Device.isPad ? max(420, min(size.width * 0.56, size.height * 0.72)) : max(520, size.height * 0.72)
    }

    private func hero(_ item: LibraryItem, width: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            DetailHeroLayer(scroll: heroScroll, height: height, depth: 1) {
            if padDetail1004 {
                // 1038 iPad 顶部大海报（用户定版 PadHero1036）：竖屏竖图/
                // 横屏横图、底部渐隐到 tone.color（页面取色底）；
                // 文字层在下方 depth0 单独压渐隐区，滚动收缩不跟着缩放。
                PadHero1036(poster: item.poster, posterHi: details?.posterHi,
                            backdrop: item.backdrop, detailsBackdrop: details?.backdrop,
                            title: item.title, pageColor: tone.color, healItemID1053: item.id) { EmptyView() }   // 1053 M1
                    .frame(width: width, height: height)
            } else {
            // 1030 hero 原版口径：手机同图 posterHi（w780 竖海报）→poster→backdrop，
            // 比例失配完整显示+模糊铺底绝不 fill 裁人（1027/1029 fill 把 backdrop
            // 裁成一人，《冬季》截图），兜底上屏后仍重试竖海报换回；iPad regular
            // backdrop 优先完整显示（1003/1004 口径不变）。
            PosterChain1023(urls: heroChain1023(poster: item.poster, backdrop: item.backdrop,
                                                posterHi: details?.posterHi,
                                                detailsBackdrop: details?.backdrop),
                            bare1023: true, hero1030: !padDetail1004, healItemID1050: item.id)   // 1053 M1
            .frame(width: width, height: height)
            .clipped()
            // fade the poster out into the frosted backdrop below it instead of into a flat colour
            .mask(
                LinearGradient(stops: [.init(color: .black, location: 0.0), .init(color: .black, location: 0.55),
                                       .init(color: .black.opacity(0.55), location: 0.78), .init(color: .clear, location: 1.0)],
                               startPoint: .top, endPoint: .bottom)
            )
            }
            }

            DetailHeroLayer(scroll: heroScroll, height: height, depth: 0) {
            if padDetail1004 {
                heroPadRow1004(item, width: width)
            } else {
            VStack(spacing: 10) {
                // 1.23.39：标题区固定高度（标题图 / 文字都一样高），换成标题图时下面的内容不跳
                Group {
                    if let logo = item.logo ?? details?.logo, MetaPrefs.showLogo(tv: item.isTV) {   // 1.23.168 本地 clearlogo 优先
                        LogoImage(url: logo, healItemID1053: item.id) { titleText(item) }   // 1023 H5；1053 M1
                            .frame(maxWidth: width * 0.62, maxHeight: 110)
                            .shadow(color: .black.opacity(0.35), radius: 6)
                    } else {
                        titleText(item)
                    }
                }
                .frame(height: 110)
                .staggerIn(shown, 0, reduceMotion)
                metaLine(item).staggerIn(shown, 1, reduceMotion)
                if let sub = countLine(item) {
                    Text(sub).font(.subheadline).foregroundStyle(.white.opacity(0.85)).staggerIn(shown, 1, reduceMotion)
                }
                if let f = firstPlayable(item) {
                    Button { playMain(f, item) } label: {
                        Label(resumeLabel(item, f), systemImage: "play.fill")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity).frame(height: 58)
                            .background(.white.opacity(0.92), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 30).padding(.top, 8)
                    .staggerIn(shown, 2, reduceMotion)
                }
            }
            .padding(.bottom, 4)
            .frame(maxWidth: 1120)   // 978 hero 图全宽不变，标题/播放钮列封顶 1120 居中（iPad 播放钮不再拉满 ~1300）
            }
            }
        }
        .frame(width: width, height: height)
        .animation(.easeInOut(duration: 0.25), value: orient1036.portrait)   // 1042 旋转高度与图/文字同步动画
    }

    /// 1043 iPad regular 头图 overlay 尺寸定版（预览v2用户固定）：剧名40 bold；
    /// 竖屏左标题块+其下三圆钮38间距18、右播放胶囊196×38；横屏左标题块、
    /// 右播放212×40+三钮38行宽212两端分布。边距竖26横44、底距高×0.04
    /// 同 PadHero1036 口径。功能同一套，logo 偏好与原尺寸保留。
    private func heroPadRow1004(_ item: LibraryItem, width: CGFloat) -> some View {
        let portrait = orient1036.portrait
        let heroH = padHeroHeight1042(width: width, portrait: portrait)
        return HStack(alignment: .bottom, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                if let logo = item.logo ?? details?.logo, MetaPrefs.showLogo(tv: item.isTV) {
                    LogoImage(url: logo, healItemID1053: item.id) { titleText(item, size1004: 40) }   // 1053 M1
                        .frame(maxWidth: portrait ? 300 : 340, maxHeight: 64, alignment: .leading)
                        .shadow(color: .black.opacity(0.35), radius: 6)
                } else {
                    titleText(item, size1004: 40)
                }
                metaLine(item, pad1004: true)
                if let sub = countLine(item) {
                    Text(sub).font(.system(size: 13)).foregroundStyle(.white.opacity(0.85))
                        .shadow(color: .black.opacity(0.4), radius: 3)
                }
                if portrait {
                    HStack(spacing: 18) {
                        markButton(item, \.favorites, on: "heart.fill", off: "heart", size1043: 38)
                            .background(Circle().fill(Color.black.opacity(0.35)))
                        markButton(item, \.watchlist, on: "text.badge.checkmark", off: "text.badge.plus", size1043: 38)
                            .background(Circle().fill(Color.black.opacity(0.35)))
                        markButton(item, \.watched, on: "flag.fill", off: "flag", size1043: 38)
                            .background(Circle().fill(Color.black.opacity(0.35)))
                    }
                    .font(.system(size: 17))
                    .padding(.top, 10)
                }
            }
            .staggerIn(shown, 0, reduceMotion)
            Spacer(minLength: portrait ? 24 : 40)
            if portrait {
                if let f = firstPlayable(item) {
                    Button { playMain(f, item) } label: {
                        Label(resumeLabel(item, f), systemImage: "play.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.black)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(width: 196, height: 38)
                            .background(.white.opacity(0.92), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .staggerIn(shown, 2, reduceMotion)
                }
            } else {
                VStack(spacing: 14) {
                    if let f = firstPlayable(item) {
                        Button { playMain(f, item) } label: {
                            Label(resumeLabel(item, f), systemImage: "play.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.black)
                                .lineLimit(1).minimumScaleFactor(0.8)
                                .frame(width: 212, height: 40)
                                .background(.white.opacity(0.92), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    HStack {
                        markButton(item, \.favorites, on: "heart.fill", off: "heart", size1043: 38)
                            .background(Circle().fill(Color.black.opacity(0.35)))
                        Spacer()
                        markButton(item, \.watchlist, on: "text.badge.checkmark", off: "text.badge.plus", size1043: 38)
                            .background(Circle().fill(Color.black.opacity(0.35)))
                        Spacer()
                        markButton(item, \.watched, on: "flag.fill", off: "flag", size1043: 38)
                            .background(Circle().fill(Color.black.opacity(0.35)))
                    }
                    .font(.system(size: 17))
                    .frame(width: 212)
                }
                .staggerIn(shown, 2, reduceMotion)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, portrait ? 26 : 44)
        .padding(.bottom, heroH * 0.04)
        .animation(.easeInOut(duration: 0.25), value: portrait)
    }

    /// size1004 非 nil = iPad regular 左组标题（左对齐、1043定版40 bold）；
    /// nil = 手机原样（34 居中、左右 padding 24）。
    private func titleText(_ item: LibraryItem, size1004: CGFloat? = nil) -> some View {
        Text(details?.title.isEmpty == false ? details!.title : item.title)
            .font(.system(size: size1004 ?? 34, weight: size1004 == nil ? .heavy : .bold))
            .multilineTextAlignment(size1004 == nil ? .center : .leading).lineLimit(2)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, size1004 == nil ? 24 : 0)
            .shadow(color: .black.opacity(0.5), radius: 6)
    }

    /// pad1004 = iPad regular 左组元信息（13pt、无左右 padding）；默认手机原样。
    private func metaLine(_ item: LibraryItem, pad1004: Bool = false) -> some View {
        var parts: [String] = []
        if let d = details?.date { parts.append(d) } else if let y = item.year { parts.append(String(y)) }
        if let c = details?.countries, !c.isEmpty { parts.append(c.joined(separator: ",")) }
        if let g = details?.genres, !g.isEmpty { parts.append(g.prefix(2).joined(separator: ",")) }
        if !item.isTV, let rt = details?.runtime, rt > 0 { parts.append("\(rt / 60 > 0 ? "\(rt / 60)小时" : "")\(rt % 60)分钟") }
        let rating = !MetaPrefs.showRating(tv: item.isTV) ? nil : MetaSource.douban && (item.dbRating ?? 0) > 0 ? item.dbRating : (details?.rating ?? item.rating)
        let ps = parts
        return HStack(spacing: 8) {
            if let r = rating, r > 0 {
                HStack(spacing: 3) {
                    Image(systemName: "star.fill").foregroundStyle(.yellow)
                    Text(String(format: "%.1f", r))
                }
            }
            ForEach(Array(ps.enumerated()), id: \.offset) { i, p in
                if i > 0 || (rating ?? 0) > 0 { Text("|").foregroundStyle(.white.opacity(0.5)) }
                Text(p)
            }
        }
        .font(pad1004 ? .system(size: 13, weight: .semibold) : .subheadline.weight(.semibold))
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, pad1004 ? 0 : 20)
        .shadow(color: .black.opacity(0.4), radius: 3)
    }

    private func countLine(_ item: LibraryItem) -> String? {
        guard item.isTV else { return nil }
        let found = item.files.count
        if let total = details?.totalEpisodes, total > 0 {
            return total == found ? "共\(total)集" : "共\(total)集（找到\(found)集）"
        }
        return "找到\(found)集"
    }

    // MARK: actions

    private func actionRow(_ item: LibraryItem) -> some View {
        HStack(spacing: 70) {
            markButton(item, \.favorites, on: "heart.fill", off: "heart")
            markButton(item, \.watchlist, on: "text.badge.checkmark", off: "text.badge.plus")
            markButton(item, \.watched, on: "flag.fill", off: "flag")
        }
        .font(.system(size: 26))
        .frame(maxWidth: .infinity)
    }

    private func markButton(_ item: LibraryItem, _ kp: ReferenceWritableKeyPath<ItemMarks, Set<String>>, on: String, off: String, size1043: CGFloat = 44) -> some View {
        let active = marks[keyPath: kp].contains(item.id)
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            marks.toggle(kp, item.id)
        } label: {
            Image(systemName: active ? on : off).foregroundStyle(active ? Color.pink : .white)
                .frame(width: size1043, height: size1043)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on == "heart.fill" ? (active ? "取消收藏" : "收藏") : on == "flag.fill" ? (active ? "取消已观看" : "标记已观看") : (active ? "移出想看" : "加入想看"))
    }

    /// 读取本地 NFO 的结果，显示在剧情介绍上方：先是一个小胶囊，点一下展开说明，随后自己消失。
    @ViewBuilder private var nfoBannerView: some View {
        if nfoReading {
            HStack(spacing: 8) { ProgressView().tint(.white); Text("正在读取本地 NFO…").font(.subheadline.weight(.medium)) }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .glass(in: Capsule())
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
        } else if let b = nfoBanner {
            Button {
                withAnimation(.spring(duration: 0.35)) { nfoOpen = true }
                let msg = b.msg
                Task {
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    withAnimation(.easeInOut(duration: 0.4)) { if nfoBanner?.msg == msg { nfoBanner = nil; nfoOpen = false } }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: b.ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(b.ok ? Color.green : Color.yellow)
                    Text(nfoOpen ? b.msg : (b.ok ? "读取成功" : "读取失败"))
                        .font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .glass(in: Capsule())
            }
            .buttonStyle(.plain).hit44(4)   // 663 NFO胶囊约36高扩命中44
            .frame(maxWidth: .infinity, alignment: .leading)
            .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
        }
    }

    private func readNFO(_ item: LibraryItem) {
        withAnimation { nfoReading = true; nfoBanner = nil; nfoOpen = false }
        Task {
            let r = await library.readLocalNFO(item.id)
            withAnimation(.spring(duration: 0.4)) {
                nfoReading = false
                nfoBanner = r
                if r.ok { details = nil }
            }
            let msg = r.msg
            try? await Task.sleep(nanoseconds: 8_000_000_000)       // not tapped: leave by itself
            withAnimation(.easeInOut(duration: 0.4)) { if nfoBanner?.msg == msg, !nfoOpen { nfoBanner = nil } }
        }
    }

    private func overview(_ item: LibraryItem) -> some View {
        let text = (MetaSource.douban && item.dbIntro?.isEmpty == false ? item.dbIntro : details?.overview?.isEmpty == false ? details?.overview : item.overview) ?? ""
        let head: String = {
            var t = "「\(item.title)"
            if item.isTV, let s = season ?? item.seasons.first { t += " · " + Self.seasonName(s) }
            return t + "」"
        }()
        return VStack(spacing: 12) {
            nfoBannerView
            if !text.isEmpty {
                (Text(head).bold() + Text(text))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(expanded ? nil : 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onTapGesture { withAnimation(.easeInOut) { expanded.toggle() } }
            }
            // 1.23.103：豆瓣 / TMDB 评分放同一行
            HStack(spacing: 14) {
            if MetaPrefs.showRating(tv: item.isTV), let r = item.dbRating, r > 0, let id = item.dbId, !id.isEmpty {
                Link(destination: URL(string: "https://movie.douban.com/subject/\(id)/")!) {
                    HStack(spacing: 6) {
                        Text("豆瓣").font(.caption2.weight(.black)).padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Color(red: 0.0, green: 0.71, blue: 0.11), in: RoundedRectangle(cornerRadius: 3)).foregroundStyle(.white)
                        Text(String(format: "%.1f", r)).font(.subheadline).foregroundStyle(.white)
                    }
                }
            }
            if MetaPrefs.showRating(tv: item.isTV), let vc = details?.voteCount, vc > 0, let r = details?.rating, r > 0 {
                HStack(spacing: 6) {
                    Text("TMDB").font(.caption2.weight(.black)).padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Color(red: 0.0, green: 0.82, blue: 0.67), in: RoundedRectangle(cornerRadius: 3)).foregroundStyle(.black)
                    Text(String(format: "%.1f", r)).font(.subheadline)
                    Text("· \(vc) 人评分").font(.caption).foregroundStyle(.white.opacity(0.6))
                }
            }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20)
    }

    // MARK: episodes

    static func seasonName(_ n: Int) -> String { n == 0 ? "特别篇" : "第\(n)季" }

    private func seasonLabel(_ s: Int?) -> some View {
        HStack(spacing: 8) {
            Text(Self.seasonName(s ?? 1)).font(.title2.bold()).lineLimit(1).fixedSize()
            Image(systemName: "chevron.down").font(.subheadline.weight(.semibold))
        }
        .foregroundStyle(.white)
    }

    private func episodes(_ item: LibraryItem) -> some View {
        let s = season ?? item.seasons.first
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                // 1.23.161：可见标签自己决定宽度（不再被冻住的「第1季」宽度截断成「第…」）；菜单盖在上面只负责点按，
                // 并用 .id(s) 在换季后重建，冻住的勾和标签跟着当前季
                seasonLabel(s).fixedSize()
                    .overlay {
                        // 1.23.162：季很多时往下滑会秒跳回第1季——LockedMenu 在 MenuGate 关/flush 时会重建系统菜单。
                        // 改成只比较「季列表 + 当前季」的 Equatable 菜单，不挂 MenuGate，开着时任何父视图重绘都不会重建它
                        SeasonMenu(seasons: item.seasons, current: s ?? item.seasons.first ?? 1) { season = $0 }
                            .equatable().hit44(8)   // 663 季菜单约28高扩命中44
                    }
                if let v = item.pickedVersion(season: s)?.first {
                    Button { showVersions = true } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "square.stack.3d.up").font(.caption.weight(.semibold))
                            Text(v.versionName).lineLimit(1)
                        }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 10).frame(height: 28)
                        .glass(in: Capsule())
                    }
                    .hit44(8)   // 663 版本chip28扩命中44
                }
                Spacer()
                Button { showAllEpisodes = true } label: {
                    HStack(spacing: 4) { Text("查看全部"); Image(systemName: "chevron.right") }
                        .font(.headline).foregroundStyle(.white.opacity(0.9))
                }
                .hit44(11)   // 663 查看全部约22高扩命中44
            }
            .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(item.episodes(season: s)) { ep in
                        Button {
                            // 661 第一击选中看信息，第二击直接播放（原注释写第二下播放实际只选中）
                            if pickedEp == ep.id { play(ep, item) }
                            else { withAnimation(.easeInOut(duration: 0.15)) { pickedEp = ep.id } }
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                PosterChain1023(urls: episodeArtChain1031(still: ep.still, poster: item.poster, backdrop: item.backdrop), title: item.title, healItemID1050: item.id)   // 1055 选集卡补接自愈（原漏接）
                                    .frame(width: 232, height: 130)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay {
                                        if pickedEp == ep.id {
                                            ZStack {
                                                RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white, lineWidth: 3)
                                            }
                                        }
                                    }
                                    .overlay(alignment: .bottomLeading) {
                                        if marks.watched.contains(ep.id) {
                                            Image(systemName: "checkmark.circle.fill").padding(8)
                                        }
                                    }
                                Text(epTitle(ep)).font(.subheadline.weight(.medium)).lineLimit(1)
                                    .frame(width: 232, alignment: .leading)
                            }
                            .frame(width: 232)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .lockedContextMenu {
                            Button(marks.watched.contains(ep.id) ? "标为未看" : "标为已看") { marks.toggle(\.watched, ep.id) }
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
            episodeInfo(item)   // 661 原无调用点，选中集的信息卡真正显示
        }
    }

    @ViewBuilder private func episodeInfo(_ item: LibraryItem) -> some View {
        if let p = pickedEp, let ep = item.files.first(where: { $0.id == p }) {
            let g = locGroups(item).first
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Self.seasonName(ep.season ?? 1) + " · " + epTitle(ep)).font(.headline).lineLimit(2)
                    Spacer()
                    Button { withAnimation { pickedEp = nil } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.5)) }
                        .buttonStyle(.plain).accessibilityLabel("关闭").hit44(10)
                }
                if let o = ep.episodeOverview ?? epOverview[ep.id], !o.isEmpty {
                    Text(o).font(.subheadline).foregroundStyle(.white.opacity(0.85))
                }
                if let g {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(g.drive, systemImage: "externaldrive.connected.to.line.below").font(.caption.weight(.semibold))
                        if !g.path.isEmpty { Text(g.path).font(.caption.monospaced()).foregroundStyle(.white.opacity(0.8)).textSelection(.enabled) }
                        Text(ep.file.name + (ep.file.sizeText.isEmpty ? "" : " · " + ep.file.sizeText))
                            .font(.caption).foregroundStyle(.white.opacity(0.65)).textSelection(.enabled)
                    }
                    .lockedContextMenu {
                        Button { UIPasteboard.general.string = g.drive + "\n" + g.path + "/" + ep.file.name } label: { Label("复制路径", systemImage: "doc.on.doc") }
                    }
                }
            }
            .padding(14)
            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 20)
            .task(id: ep.id) {
                guard ep.episodeOverview == nil, epOverview[ep.id] == nil, let tv = item.tmdbId, tv > 0, let s = ep.season, let e = ep.episode else { return }
                let eps = await TMDB.season(tvId: tv, season: s)
                epOverview[ep.id] = eps[e]?.overview ?? ""
            }
        }
    }

    private func epTitle(_ ep: LibraryFile) -> String {
        let n = ep.episode.map { "\($0). " } ?? ""
        if let t = ep.episodeTitle, !t.isEmpty { return n + t }
        return n + (ep.episode.map { "第 \($0) 集" } ?? ep.file.baseName)
    }

    private func versions(_ item: LibraryItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("版本").font(.title2.bold())
                // 933 点选/再点播放/下载口径写明，不再点卡无反应、下载下错版
                Text("点选版本，再点一次播放；下载下的是选中的版本")
                    .font(.caption).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
            .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(item.files) { f in
                        let on = (pickedEp ?? firstPlayable(item)?.id) == f.id
                        Button {
                            if pickedEp == f.id { play(f, item) }
                            else { withAnimation(.easeInOut(duration: 0.15)) { pickedEp = f.id } }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    if on { Image(systemName: "play.circle.fill").font(.caption) }
                                    Text(f.file.name).font(.footnote.weight(.semibold)).lineLimit(2)
                                }
                                Text([sources.source(f.sourceId)?.name ?? "", f.file.sizeText].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption2).foregroundStyle(.white.opacity(0.7))
                            }
                            .padding(12).frame(width: 220, alignment: .leading)
                            .background(.white.opacity(on ? 0.22 : 0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay { if on { RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white, lineWidth: 2) } }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .lockedContextMenu {
                            Button { editVersion = f.id; showEdit = true } label: { Label("编辑这个版本的信息", systemImage: "square.and.pencil") }
                            Button(role: .destructive) { deleteVersion = f } label: { Label("删除这个版本", systemImage: "trash") }
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
        }
        .confirmationDialog("删除这个版本？", isPresented: Binding(get: { deleteVersion != nil }, set: { if !$0 { deleteVersion = nil } }), titleVisibility: .visible, presenting: deleteVersion) { f in
            Button("同时删除网盘里的文件", role: .destructive) { removeVersion(item, f, remote: true) }
            Button("只从媒体库移除") { removeVersion(item, f, remote: false) }
        } message: { f in Text(f.file.name) }
        .alert("没有删除网盘文件", isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) {
            Button("好") {}
        } message: { Text(deleteError ?? "") }
    }

    private func removeVersion(_ item: LibraryItem, _ f: LibraryFile, remote: Bool) {
        let last = item.files.count <= 1
        if !remote {
            library.removeFile(item.id, f.id); if pickedEp == f.id { pickedEp = nil }
            if last { dismiss() }
            return
        }
        Task {
            do {
                guard let src = sources.source(f.sourceId) else { throw AppError.message("找不到这个文件源") }
                try await sources.provider(for: src).deleteRemote(f.file)
                library.removeFile(item.id, f.id); if pickedEp == f.id { pickedEp = nil }
                if last { dismiss() }
            } catch {
                deleteError = error.localizedDescription + "，媒体库里也没有移除。"
            }
        }
    }

    // MARK: file locations

    private struct LocGroup: Identifiable { let id: String; let drive: String; let path: String; let files: [LibraryFile] }

    private func locGroups(_ item: LibraryItem) -> [LocGroup] {
        var order: [String] = []
        var map: [String: (String, String, [LibraryFile])] = [:]
        var files = item.files
        if item.isTV {
            let one = item.files.first { $0.id == pickedEp } ?? firstPlayable(item)
            files = one.map { [$0] } ?? []
        }
        for f in files {
            let src = sources.source(f.sourceId)
            let drive = src.map { $0.name == $0.kind.title || $0.name.isEmpty ? $0.kind.title : "\($0.kind.title) · \($0.name)" } ?? "未知来源"
            var path = f.file.meta["dirPath"] ?? ""
            if path.isEmpty {
                let folder = library.folders.first { $0.id.uuidString == f.file.meta["folder"] }
                if src?.kind == .local || src?.kind == .smb || src?.kind == .webdav || src?.kind == .cd2 {
                    path = (f.file.path as NSString).deletingLastPathComponent
                } else if let folder { path = "/" + folder.title + "/…" }
            }
            let key = f.sourceId.uuidString + "|" + path
            if map[key] == nil { map[key] = (drive, path, []); order.append(key) }
            map[key]!.2.append(f)
        }
        return order.map { LocGroup(id: $0, drive: map[$0]!.0, path: map[$0]!.1, files: map[$0]!.2) }
    }

    @ViewBuilder private func locations(_ item: LibraryItem) -> some View {
        let groups = locGroups(item)
        if !groups.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("文件位置").font(.title2.bold())
                    if item.isTV, let f = groups.first?.files.first {
                        Text(epTitle(f)).font(.subheadline).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    }
                }
                .padding(.horizontal, 20)
                ForEach(groups) { g in
                    VStack(alignment: .leading, spacing: 8) {
                        Label(g.drive, systemImage: "externaldrive.connected.to.line.below").font(.subheadline.weight(.semibold))
                        if !g.path.isEmpty {
                            Text(g.path).font(.footnote.monospaced()).foregroundStyle(.white.opacity(0.85)).textSelection(.enabled)
                        }
                        let shown = g.files.sorted { ($0.season ?? 0, $0.episode ?? 0, $0.file.name) < ($1.season ?? 0, $1.episode ?? 0, $1.file.name) }
                        ForEach(shown.prefix(8)) { f in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "film").font(.caption2).padding(.top, 2)
                                Text(f.file.name).font(.caption).lineLimit(3).textSelection(.enabled)
                                Spacer(minLength: 4)
                                Text(f.file.sizeText).font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.55))
                            }
                            .foregroundStyle(.white.opacity(0.75))
                        }
                        if shown.count > 8 {
                            Text("…等共 \(shown.count) 个文件").font(.caption2).foregroundStyle(.white.opacity(0.55))
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .lockedContextMenu {
                        Button { UIPasteboard.general.string = g.drive + "\n" + g.path } label: { Label("复制路径", systemImage: "doc.on.doc") }
                        Button { UIPasteboard.general.string = g.files.map(\.file.name).joined(separator: "\n") } label: { Label("复制文件名", systemImage: "doc.on.doc") }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
    }

    // MARK: cast / genres / recent

    @ViewBuilder private var cast: some View {
        if let c = details?.cast, !c.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("演职人员").font(.title2.bold()).padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(Array(c.enumerated()), id: \.offset) { _, p in
                            VStack(spacing: 6) {
                                // 1023 M9/M11 头像走缓存链（w185→w342，404 回 w185）、
                                // 方框顶对齐 fill 裁下不裁头；占位分加载/失败/无图
                                PosterChain1023(urls: [tmdbSize1023(p.photo, "w342"), p.photo],
                                                title: p.name, bare1023: true, fillTop1023: true)
                                .frame(width: 92, height: 92)
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                Text(p.name).font(.footnote.weight(.semibold)).multilineTextAlignment(.center).lineLimit(2)
                                if !p.role.isEmpty {
                                    Text(p.role).font(.footnote).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                                }
                            }
                            .frame(width: 96)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
    }

    @ViewBuilder private var genres: some View {
        if let g = details?.genres, !g.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("风格").font(.title2.bold()).padding(.horizontal, 20)   // 1.23.254 与其他标题对齐
                // 1.23.39：胶囊按文字宽度，不换行；放不下就横向滑动（原来两字标签被挤成竖排）
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(g, id: \.self) { x in
                            Text(x).font(.subheadline.weight(.medium))
                                .lineLimit(1).fixedSize()
                                .padding(.horizontal, 20).padding(.vertical, 10)
                                .background(.white.opacity(0.14), in: Capsule())
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
    }

    /// 相关推荐: library items TMDB lists as recommended/similar first, then items sharing the most genres.
    private func related(_ item: LibraryItem) -> [LibraryItem] {
        let others = library.items.filter { $0.id != item.id && $0.tmdbId != nil }
        var out: [LibraryItem] = []
        var used = Set<String>()
        if let ids = details?.related, !ids.isEmpty {
            let byTmdb = Dictionary(others.map { ($0.tmdbId!, $0) }, uniquingKeysWith: { a, _ in a })
            for id in ids { if let it = byTmdb[id], used.insert(it.id).inserted { out.append(it) } }
        }
        let g = Set(details?.genres ?? item.genres ?? [])
        if !g.isEmpty {
            var scored: [(item: LibraryItem, score: Int)] = []
            for it in others where !used.contains(it.id) {
                let shared = Set(it.genres ?? []).intersection(g).count
                guard shared > 0 else { continue }
                var sc = shared * 10
                if it.kind == item.kind { sc += 3 }
                if let a = it.year, let b = item.year, abs(a - b) <= 5 { sc += 1 }
                scored.append((it, sc))
            }
            scored.sort { l, r in
                if l.score != r.score { return l.score > r.score }
                return (l.item.shownRating ?? 0) > (r.item.shownRating ?? 0)
            }
            for e in scored { out.append(e.item) }
        }
        return Array(out.prefix(20))
    }

    @ViewBuilder private func recent(_ item: LibraryItem) -> some View {
        let list = related(item)
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("相关推荐").font(.title2.bold()).padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(list) { it in
                            NavigationLink(value: DetailRoute(it, "rel|\(itemId)")) {
                                VStack(alignment: .leading, spacing: 5) {
                                    // 1047 相关推荐竖海报统一大小：手机/iPad 全同 124×186 严格 2:3，只用竖海报（1046）
                                    PosterChain1023(urls: homeCardChain1036(it), title: it.title, fillOnly1027: true, strict1028: true, healItemID1050: it.id)
                                        .frame(width: Self.relW1047, height: Self.relH1047)
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .detailZoomSource("rel|\(itemId)|\(it.id)", cornerRadius: 14)
                                        .overlay(alignment: .bottomTrailing) {
                                            if let r = it.shownRating, r > 0 {
                                                Text(String(format: "%.1f", r)).font(.caption.weight(.heavy)).padding(6)
                                                    .shadow(color: .black, radius: 3)
                                            }
                                        }
                                    Text(it.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                        .frame(width: Self.relW1047, height: 20, alignment: .leading)
                                    Text(it.isTV ? "共\(max(1, it.seasons.count))季" : (it.year.map { String($0) } ?? "电影"))
                                        .font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                                        .frame(width: Self.relW1047, height: 16, alignment: .leading)
                                }
                                .frame(width: Self.relW1047, height: Self.relH1047 + 41, alignment: .top)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 3)
                }
            }
        }
    }

    // MARK: top bar

    private func topBar(_ item: LibraryItem) -> some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left").font(.body.weight(.semibold)).frame(width: 44, height: 44)
            }
            .glass(in: Circle(), interactive: true)
            .background { if Device.isPad { Circle().fill(Color.black.opacity(0.58)) } }   // 1004 同 1002 口径；1017 M9 不绑 regular，iPad 分屏窄窗也垫
            .accessibilityLabel("返回")
            Spacer()
            LockedMenu {
                // 1.23.50 菜单统一顺序：版本播放 → 观看状态 → 整理 → 扫描 → 下载·分享 → 移除（红色最后）
                if !item.isTV && item.files.count > 1 {
                    Section("选择版本播放") {
                        ForEach(item.files) { f in Button(f.file.name) { play(f, item) } }
                    }
                }
                Section {
                    if marks.watched.contains(item.id) {
                        Button { setWatched(item, false) } label: { Label("标记为未观看", systemImage: "flag") }
                    } else {
                        Button { setWatched(item, true) } label: { Label("标记为已观看", systemImage: "flag.fill") }
                    }
                }
                Section {
                    Button { showEdit = true } label: { Label("编辑信息", systemImage: "square.and.pencil") }
                    CategoryMenuItems(item: item)
                }
                Section {
                    Button {
                        withAnimation { rescanMsg = "正在重新扫描「\(item.title)」…" }
                        Task {
                            let r = await library.rescanItem(item.id)
                            withAnimation { rescanMsg = r }
                            try? await Task.sleep(nanoseconds: 3_000_000_000)
                            withAnimation { if rescanMsg == r { rescanMsg = nil } }
                        }
                    } label: { Label("重新扫描文件", systemImage: "arrow.clockwise") }
                    Button { readNFO(item) } label: { Label("读取本地 NFO", systemImage: "doc.text.magnifyingglass") }
                }
                Section {
                    let targets = downloadTargets(item)
                    if targets.isEmpty {
                        Button {} label: { Label("没有可下载的文件", systemImage: "arrow.down.to.line") }
                            .disabled(true)
                    } else if targets.allSatisfy({ dl.isDownloaded($0.id) }) {
                        Button(role: .destructive) { confirmDeleteDownload933 = true } label: { Label("删除下载", systemImage: "trash") }
                    } else if targets.contains(where: { dl.progress[$0.id] != nil }) {
                        Button { for f in targets { dl.cancel(f.id) } } label: { Label("取消下载", systemImage: "xmark.circle") }
                    } else {
                        Button { dl.enqueue(targets, title: item.title) } label: {
                            Label(item.isTV ? "下载本季（\(targets.count) 集）" : "下载", systemImage: "arrow.down.to.line")
                        }
                    }
                    ShareLink(item: shareText(item)) { Label("分享", systemImage: "square.and.arrow.up") }
                }
                Section {
                    Button(role: .destructive) { confirmRemove = true } label: { Label("从媒体库中移除", systemImage: "trash") }
                }
            } label: {
                Image(systemName: "ellipsis").font(.body.weight(.semibold)).frame(width: 44, height: 44)
            }
            .glass(in: Circle(), interactive: true)
            .background { if Device.isPad { Circle().fill(Color.black.opacity(0.58)) } }   // 1004 同 1002 口径；1017 M9 不绑 regular，iPad 分屏窄窗也垫
            .accessibilityLabel("更多")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, 6)   // 626 安全区顶+6、左右16（外层已加 windowTopInset）
    }

    /// Real status-bar inset of the window (ignores any hidden nav bar space).
    private static var windowTopInset: CGFloat {
        let w = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        return w?.safeAreaInsets.top ?? 47
    }

    // MARK: menu helpers

    private func downloadTargets(_ item: LibraryItem) -> [LibraryFile] {
        // 933 电影下载下选中的版本（原恒下第一个文件，选了别的版也下错）
        if item.isTV { return item.episodes(season: season ?? item.seasons.first) }
        if let f = firstPlayable(item) { return [f] }
        return Array(item.files.prefix(1))
    }

    private func setWatched(_ item: LibraryItem, _ on: Bool) {
        if on {
            marks.watched.insert(item.id)
            for f in item.files { marks.watched.insert(f.id) }
        } else {
            marks.watched.remove(item.id)
            for f in item.files { marks.watched.remove(f.id); Resume.clear(f.id) }
        }
    }

    private func shareText(_ item: LibraryItem) -> String {
        var s = item.title + (item.year.map { " (\($0))" } ?? "")
        if let id = item.tmdbId { s += "\nhttps://www.themoviedb.org/\(item.isTV ? "tv" : "movie")/\(id)" }
        return s
    }

    @ViewBuilder private var downloadBadge: some View {
        if let item {
            let ids = downloadTargets(item).map(\.id)
            let active = ids.compactMap { dl.progress[$0] }
            if !active.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(ids.allSatisfy { dl.queuedIds933.contains($0) }
                         ? "下载排队中…"
                         : "正在下载 \(Int(active.reduce(0, +) / Double(active.count) * 100))%" + (active.count > 1 ? "（剩 \(active.count) 个）" : ""))
                        .font(.footnote.monospacedDigit())
                }
                .padding(.horizontal, 16).frame(height: 40)
                .glass(in: Capsule())
                .padding(.bottom, 24)
            } else if let e = dl.lastError,
                      dl.lastErrorFileId933 == nil || item.files.contains(where: { $0.id == dl.lastErrorFileId933 }) {
                // 933 下载失败只挂对应影片详情，不再任意详情都挂
                Text(e).font(.footnote).lineLimit(2).padding(12)
                    .glass(in: RoundedRectangle(cornerRadius: 14))
                    .padding(.bottom, 24).padding(.horizontal, 16)
                    .onTapGesture { dl.lastError = nil; dl.lastErrorFileId933 = nil }
            } else if let note933 = dl.lastNotice933,
                      dl.lastNoticeFileId933 == nil || item.files.contains(where: { $0.id == dl.lastNoticeFileId933 }) {
                Text(note933).font(.footnote).lineLimit(2).padding(12)
                    .glass(in: RoundedRectangle(cornerRadius: 14))
                    .padding(.bottom, 24).padding(.horizontal, 16)
                    .onTapGesture { dl.lastNotice933 = nil; dl.lastNoticeFileId933 = nil }
            }
        }
    }

    // MARK: play

    private func firstPlayable(_ item: LibraryItem) -> LibraryFile? {
        if item.isTV {
            if let p = pickedEp, let f = item.files.first(where: { $0.id == p }) { return f }
            let eps = item.episodes(season: season ?? item.seasons.first)
            return eps.first { !marks.watched.contains($0.id) } ?? eps.first
        }
        if let p = pickedEp, let f = item.files.first(where: { $0.id == p }) { return f }
        return MetaPrefs.pick(item.files, mode: MetaPrefs.defaultVersion) ?? item.files.first     // 合并后默认选择版本
    }

    private func resumeLabel(_ item: LibraryItem, _ f: LibraryFile) -> String {
        if item.isTV, let e = f.episode { return "播放 第\(e)集" }   // 1.23.161 每一季都显示要播的集（之前切季后第1集只显示「播放」）
        return "播放"
    }

    /// the big 播放 button: 设置 › 系列与版本 › 播放版本 decides which version of a multi-version film plays
    private func playMain(_ f: LibraryFile, _ item: LibraryItem) {
        guard !item.isTV, item.files.count > 1, pickedEp == nil else { play(f, item); return }
        switch MetaPrefs.playVersion {
        case "ask": askVersion = true
        case "quality", "smooth": play(MetaPrefs.pick(item.files, mode: MetaPrefs.playVersion) ?? f, item)
        default: play(f, item)
        }
    }

    private func play(_ f: LibraryFile, _ item: LibraryItem) {
        // 661 来源已删不再静默吞掉，给可见反馈
        guard let src = sources.source(f.sourceId) else { rescanMsg = "找不到这个文件源，可能已被删除"; return }
        let t = item.isTV ? "\(item.title) 第\(f.episode ?? 0)集" : item.title
        router.play(PlayRequest(source: src, file: f.file, siblings: [], title: t, extraSubtitles: f.subtitles, itemId: item.id, fileId: f.id))
    }
}

struct AllEpisodesSheet: View {
    let item: LibraryItem
    @Binding var season: Int?
    let play: (LibraryFile) -> Void
    @Environment(\.dismiss) private var dismiss

    /// 942 当前集：本季里最近播放且有进度的一集（Resume 真数据）；没有则无标识不假标
    private func currentId942(_ eps: [LibraryFile]) -> String? {
        eps.filter { Resume.get($0.id) > 10_000 && Resume.playedAt($0.id) != nil }
            .max { (Resume.playedAt($0.id) ?? .distantPast) < (Resume.playedAt($1.id) ?? .distantPast) }?.id
    }
    private func progress942(_ ep: LibraryFile) -> Double {
        let total = Resume.total(ep.id)
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(Resume.get(ep.id)) / Double(total)))
    }

    var body: some View {
        let eps = item.episodes(season: season ?? item.seasons.first)
        let cur942 = currentId942(eps)
        NavigationStack {
            List { Group {
                if item.seasons.count > 1 {
                    Picker("季", selection: Binding(get: { season ?? item.seasons.first ?? 1 }, set: { season = $0 })) {
                        ForEach(item.seasons, id: \.self) { Text(DetailView.seasonName($0)).tag($0) }
                    }
                    .pickerStyle(.menu)   // 1.23.162：季多时分段控件挤不下，改菜单
                    .font(.system(size: 15))
                } else {
                    // 942 季信息行（预览口径 13 白 60%）
                    Text("\(DetailView.seasonName(season ?? item.seasons.first ?? 1)) · 共 \(eps.count) 集")
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                }
                ForEach(eps) { ep in
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { play(ep) }   // let the sheet finish closing first
                    } label: {
                        HStack(spacing: 12) {
                            // 942 缩略图 112×63 圆角 10，当前集白描边 2 + 正在播放胶囊 + 进度条（同 ATV 917）
                            ZStack(alignment: .topLeading) {
                                PosterChain1023(urls: episodeArtChain1031(still: ep.still, poster: item.poster, backdrop: item.backdrop), title: item.title, healItemID1050: item.id)   // 1055 选集卡补接自愈（原漏接）
                                    .frame(width: 112, height: 63)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                if ep.id == cur942 {
                                    Text("正在播放").font(.system(size: 11, weight: .medium))
                                        .padding(.horizontal, 7).frame(height: 18)
                                        .background(Capsule().fill(.black.opacity(0.6))).padding(6)
                                }
                                let prog = progress942(ep)
                                if prog > 0 {
                                    VStack { Spacer()
                                        GeometryReader { g in
                                            ZStack(alignment: .leading) {
                                                Capsule().fill(.white.opacity(0.3))
                                                Capsule().fill(.white).frame(width: g.size.width * prog)
                                            }
                                        }.frame(height: 3).padding(.horizontal, 8).padding(.bottom, 6)
                                    }
                                    .frame(width: 112, height: 63)
                                }
                            }
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(.white, lineWidth: ep.id == cur942 ? 2 : 0))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(ep.episode.map { "第 \($0) 集" } ?? "未知集数").font(.system(size: 15, weight: .bold))
                                Text(ep.episodeTitle ?? ep.file.name).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).lineLimit(2)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 87)   // 942 行高 87（预览口径）
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(ep.id == cur942 ? Color.white.opacity(0.14) : Color.white.opacity(0.075))   // 942 当前集整行提亮
                }
            }.glassRows() }.videoSheet942(poster: itemArtURL1031(item))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(item.title).font(.system(size: 17, weight: .bold)).lineLimit(1)   // 942 标题 17 粗居中
                }
                ToolbarItem(placement: .confirmationAction) {
                    // 942 完成玻璃胶囊高 38 字 15
                    Button { dismiss() } label: {
                        Text("完成").font(.system(size: 15))
                            .padding(.horizontal, 16).frame(height: 38)
                            .background(Capsule().fill(Color.white.opacity(0.12)))
                            .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.large)   // 942 字号锁定
    }
}


/// 1.23.39：详情页标题图。加载中留空，不先显示文字再换。
/// 1023 H5：init 不再主线程读盘解码（只查内存，磁盘/网络全异步）；
/// 换 URL 重置重载（原 img 非 nil 就永不换）；加载失败回文字标题
/// （fallback 由 hero 分支给同口径标题），不再留空标题。
/// M9：TMDB logo w500 在 hero 宽下发糊，先试 w780，404 回原档。
struct LogoImage<Fallback: View>: View {
    let url: URL
    var healItemID1053: String? = nil   // 1053 M1 logo 死图报自愈（Library 再验图状态）
    @ViewBuilder var fallback: () -> Fallback
    @State private var img: UIImage?
    @State private var failed1023 = false
    @State private var loadedURL1023: URL?

    init(url: URL, healItemID1053: String? = nil, @ViewBuilder fallback: @escaping () -> Fallback) {
        self.url = url
        self.healItemID1053 = healItemID1053
        self.fallback = fallback
        _img = State(initialValue: PosterCache.shared.cached(url))
    }

    var body: some View {
        Group {
            if let img {
                Image(uiImage: img).resizable().scaledToFit()
            } else if failed1023 {
                fallback()
            } else {
                Color.clear
            }
        }
        .task(id: url) {
            if loadedURL1023 != url {
                loadedURL1023 = url
                failed1023 = false
                img = PosterCache.shared.cached(url)
            }
            if img != nil { return }
            var chain: [URL] = []
            if let hi = tmdbSize1023(url, "w780"), hi != url { chain.append(hi) }
            chain.append(url)
            for u in chain {
                if Task.isCancelled { return }
                if let c = PosterCache.shared.cached(u) { img = c; return }
                if let d = await PosterCache.shared.loadLocal(u) {
                    if !Task.isCancelled { img = d }
                    return
                }
                guard ["http", "https"].contains(u.scheme?.lowercased() ?? ""),
                      (u.host ?? "").lowercased() != "local.hark",
                      !ScrapeFailures.shared.blocked(.image(u)) else { continue }
                if let i = await PosterCache.shared.load(u) {
                    if !Task.isCancelled { img = i }
                    return
                }
                if !Task.isCancelled { ScrapeFailures.shared.fail(.image(u)) }
            }
            if !Task.isCancelled {
                failed1023 = true
                // 1064 logo 全链真失败一律报恢复（含 TMDB logo，原只报
                // 非 TMDB 且不带 confirmedDead，TMDB 死 logo 永不恢复）
                if let healItemID1053 {
                    LibraryStore.shared.requestPosterHeal1050(healItemID1053, confirmedDead1055: true)
                }
            }
        }
    }
}

extension LogoImage where Fallback == EmptyView {
    init(url: URL) { self.init(url: url) { EmptyView() } }
}

/// 1.23.162 详情页季菜单：只在季列表或当前季变化时重建，菜单开着滚动时不会被父视图重绘重置
struct SeasonMenu: View, Equatable {
    let seasons: [Int]
    let current: Int
    let pick: (Int) -> Void
    static func == (a: Self, b: Self) -> Bool { a.seasons == b.seasons && a.current == b.current }
    var body: some View {
        Menu {
            Group {
                ForEach(seasons, id: \.self) { n in
                    Button { TimeMeshPause.shared.menu(false); pick(n) } label: {
                        if n == current { Label(DetailView.seasonName(n), systemImage: "checkmark") } else { Text(DetailView.seasonName(n)) }
                    }
                }
            }
            // 1.23.163 保险：菜单开着时暂停背景动画，关了恢复（只改背景，不会让本菜单重建）
            .onAppear { TimeMeshPause.shared.menu(true) }
            .onDisappear { TimeMeshPause.shared.menu(false) }
        } label: {
            Color.clear.contentShape(Rectangle()).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
