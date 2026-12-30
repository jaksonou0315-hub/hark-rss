import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import ImageIO
import PDFKit

// 墨与纸 · 漫画导入阅读
// 米白纸感 + 墨黑 + 朱红。导入你自己的漫画：ZIP / CBZ、RAR / CBR、EPUB、PDF、图片文件夹，
// 来源支持「文件」App、分享/用本 App 打开、拖放（iPad）、共享文件夹自动导入、WebDAV。
// iOS 18+。同一 target 里还有：Importer.swift（书库与解析）、WebDAV.swift、ReaderPro.swift（画质增强 / 智能裁边 / 本机上色 / 翻译）。
// 需要的 Swift Package 和 Info.plist 配置写在 Importer.swift 开头。

// MARK: - 主题

enum Ink {
    // 1.23.454 漫画恢复分镜纸底：色板回 452 前（白纸 + 深色墨字），452 石墨/白字撤销
    static let paper   = Color(red: 0.961, green: 0.941, blue: 0.910)   // #F5F0E8
    static let surface = Color(red: 1.000, green: 0.992, blue: 0.976)   // #FFFDF9
    static let ink     = Color(red: 0.106, green: 0.102, blue: 0.090)   // #1B1A17
    static let muted   = Color(red: 0.420, green: 0.392, blue: 0.357)   // #6B645B
    static let line    = Color(red: 0.894, green: 0.863, blue: 0.812)   // #E4DCCF
    static let seal    = Color(red: 0.761, green: 0.212, blue: 0.122)   // #C2361F 朱红
    // MARK: 字号表（全 App 统一，只用这 6 档）
    // 大标题 28 · 标题 20 · 小标题 15 粗 · 正文 15 · 辅助 13 · 说明/角标 12
    static let large    = Font.system(size: 25, weight: .bold)   // 1.23.460 收一档
    static let title    = Font.system(size: 18, weight: .semibold)
    static let headline = Font.system(size: 15, weight: .semibold)
    static let body     = Font.system(size: 15)
    static let sub      = Font.system(size: 13)
    static let caption  = Font.system(size: 12)
    static let tiny     = Font.system(size: 12, weight: .medium)  // 角标，与说明同号、略粗

    /// 标题字：系统苹方（PingFang SC）。中文粗宋体在手机上发闷，和正文的黑体也不搭，统一用一套字体，靠字号和字重分层。
    /// 名字保留 serif 是为了少改调用处。
    static func serif(_ size: CGFloat, _ w: Font.Weight = .bold) -> Font {
        .system(size: size, weight: w == .heavy || w == .black ? .bold : w == .bold ? .semibold : w)
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        HStack(spacing: 8) {
            Rectangle().fill(Ink.seal).frame(width: 8, height: 8)
            Text(text).font(Ink.title).foregroundStyle(.white) // 1.23.447 作者页海军蓝底，白字；朱红方块保留
            Spacer()
        }
    }
}

// MARK: - 液态玻璃 2.0（墨与纸版）
// 真 Glass.clear 清玻璃（via Glass.swift 的 .glass(in:)）在内容之下，带一点暖纸染色，
// 顶边一道高光描边；不用 Material 毛玻璃模拟（iOS < 26 由 .glass(in:) 内部回退）。

extension View {
    /// 卡片玻璃：真 Glass.clear + 暖纸染色 + 高光描边 + 柔和投影
    func glass(_ radius: CGFloat = 16, tint: Double = 0.38) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self
            .glass(in: shape, tint: Ink.surface.opacity(tint))
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.15), Color.white.opacity(0.10)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
            }
            .shadow(color: Color.black.opacity(0.10), radius: 18, y: 10)
    }

    /// 圆形玻璃按钮：真 Glass.clear 在内容之下
    func glassCircle(_ size: CGFloat = 44) -> some View {
        self.frame(width: size, height: size)
            .glass(in: Circle(), interactive: true)
            .overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.08), radius: 8, y: 4)
    }
}

/// sheet 背景真清玻璃：iOS 26 Glass.clear 带染色（玻璃在内容之下），旧系统回退 ultraThinMaterial
struct MYZSheetGlassBackground: View {
    var tint: Color
    var backing849: Color = .black.opacity(0.72)   // 849 实色衬：清玻璃透白页会让白字发糊（843 同型）
    var body: some View {
        ZStack {
            backing849.ignoresSafeArea()
            if #available(iOS 26.0, *) {
                Color.clear.glassEffect(Glass.clear.tint(tint), in: Rectangle()).ignoresSafeArea()
            } else {
                Rectangle().fill(.ultraThinMaterial).opacity(0.35).ignoresSafeArea()
            }
        }
    }
}

enum ReadMode: String, CaseIterable, Identifiable {
    case manga = "日漫", comic = "美漫", webtoon = "条漫"
    var id: String { rawValue }
    var isPaged: Bool { self != .webtoon }
    var isRightToLeft: Bool { self == .manga }
    var arrow: String {
        switch self { case .manga: "arrow.left"; case .comic: "arrow.right"; case .webtoon: "arrow.down" }
    }
    var footer: String {
        switch self {
        case .manga:   return "日漫：从右往左翻，点左侧是下一页。"
        case .comic:   return "美漫：从左往右翻，点右侧是下一页。"
        case .webtoon: return "条漫：上下连续滑动。"
        }
    }
}

/// 940 删除文案说真话：网盘书删源 = 网盘文件一起删；本机导入只删 App 内副本，
/// 原文件（「文件」/共享文件夹里那份）App 动不了，不再写「源文件一起删掉」骗人
@MainActor private func mangaDeleteSourceLabel940(_ b: Book?) -> String {
    guard let b, MYZBridge.isBridged(b.id) else { return "删除 App 内副本" }
    return "从源文件删除"
}
@MainActor private func mangaDeleteSourceSub940(_ b: Book) -> String {
    MYZBridge.isBridged(b.id) ? "网盘上的源文件一起删掉" : "只删 App 内副本，原文件保留"
}
@MainActor private func mangaRemoveSub940(_ b: Book) -> String {
    MYZBridge.isBridged(b.id) ? "源文件保留，漫画页面不再显示" : "删 App 内副本，原文件保留，页面不再显示"
}
@MainActor private func mangaDeleteMessage940(_ b: Book?) -> String {
    guard let b, MYZBridge.isBridged(b.id) else {
        return "只在漫画页面移除：删掉 App 内副本，原文件保留，漫画页面不再显示。删除 App 内副本：副本和阅读进度一起删，原文件不在 App 里、不会被删除。"
    }
    return "只在漫画页面移除：网盘源文件保留，漫画页面不再显示。从源文件删除：网盘上的源文件一起删掉。"
}

// MARK: - App 入口

/// 1.23.579 漫画自绘底部弹窗（首页三点/长按菜单/详情菜单）打开时隐藏根底栏。
/// 根因：底栏是 MYZRootView 的 safeAreaInset，弹窗 overlay 在子页
/// （ShelfView/BookDetailView）内，层级上底栏压在弹窗+暗幕之上，
/// 真机三点弹窗下半截被底栏盖住。子页开/关弹窗时同步此状态，
/// 根视图把底栏淡出（占高不变）；关弹窗/离页恢复。
/// 联网匹配/编辑是系统 sheet、收藏长按是系统 contextMenu，
/// 本就在呈现层之上盖过底栏，不走这里。
@MainActor
final class MangaPopup579: ObservableObject {
    static let shared = MangaPopup579()
    @Published var bottomBarHidden = false
    /// 1.23.659 当前页是否深底（我的海军蓝/作者引擎取色）：根底栏据此切白字，
    /// 纸面页（主页/更多/收藏/详情）深字。底栏挂在根视图 safeAreaInset、
    /// 拿不到导航栈内当前页，故各页 onAppear 同步此状态（同 579 弹窗藏栏口径）。
    @Published var darkBar659 = false
    /// 940 删源确认当前页弹：各页出现时登记、消失时注销，只有栈顶页
    /// 呈现 ReadDeleteCenter 的确认/结果，栈底页不抢弹、不留过期弹窗
    @Published var deleteStack940: [UUID] = []
    func pushDelete940(_ token: UUID) {
        if !deleteStack940.contains(token) { deleteStack940.append(token) }
    }
    func popDelete940(_ token: UUID) { deleteStack940.removeAll { $0 == token } }
}

/// 940 删源确认挂当前页（主页/更多/继续/收藏/详情共用）：
/// 网盘删源走 ReadDeleteCenter，确认只在栈顶可见页弹，
/// 不再先退回主页、也不压在栈底等返回时过期误点。
private struct MangaDeleteDialogs940: ViewModifier {
    @ObservedObject private var center = ReadDeleteCenter.shared
    @ObservedObject private var popup = MangaPopup579.shared
    @State private var token = UUID()
    private var isTop: Bool { popup.deleteStack940.last == token }
    func body(content: Content) -> some View {
        content
            .confirmationDialog("删除「\(center.pending?.title ?? "")」的源文件？",
                                isPresented: Binding(
                                    get: { isTop && center.pending != nil },
                                    set: { if !$0, isTop { center.pending = nil } }),
                                titleVisibility: .visible) {
                if let b = center.pending {
                    Button("删除源文件", role: .destructive) { center.run(b) }
                }
                Button("取消", role: .cancel) {}
            } message: {
                if let b = center.pending { Text(center.note(b)) }
            }
            .alert(center.result ?? "",
                   isPresented: Binding(
                       get: { isTop && center.result != nil },
                       set: { if !$0, isTop { center.result = nil } })) {
                Button("好", role: .cancel) {}
            }
            .overlay(alignment: .bottom) {
                if isTop, center.busy {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在删除源文件…").font(.footnote)
                    }
                    .padding(.horizontal, 14).frame(height: 36)
                    .glass(in: Capsule()).padding(.bottom, 100)
                }
            }
            .onAppear { popup.pushDelete940(token) }
            .onDisappear { popup.popDelete940(token) }
    }
}

extension View {
    func mangaDeleteDialogs940() -> some View { modifier(MangaDeleteDialogs940()) }
}

/// 940 派生列表缓存：书架/收藏/作者页 body 每帧重算时，
/// 指纹没变就复用上次排序结果，不每帧全量排序
final class MangaMemo940 {
    private var store: [String: (key: String, value: Any)] = [:]
    func get<T>(_ slot: String, key: String, _ make: () -> T) -> T {
        if let hit = store[slot], hit.key == key, let v = hit.value as? T { return v }
        let v = make()
        store[slot] = (key, v)
        return v
    }
}

/// 书单指纹：只揉便宜字段（不遍历每页），够判断排序/筛选结果是否过期
func mangaFingerprint940(_ books: [Book]) -> String {
    var h: UInt64 = 1469598103934665603
    func mix(_ v: UInt64) { h ^= v; h &*= 1099511628211 }
    mix(UInt64(books.count))
    for b in books {
        mix(UInt64(bitPattern: Int64(b.id.hashValue)))
        mix(UInt64(bitPattern: Int64(b.title.hashValue)))
        mix(UInt64(bitPattern: Int64((b.author ?? "").hashValue)))
        mix(b.favorite ? 1 : 0)
        mix(UInt64(bitPattern: Int64(b.coverVersion ?? 0)))
        mix(UInt64(bitPattern: Int64((b.score ?? 0).hashValue)))
        mix(UInt64(b.chapters.count))
        mix(UInt64(max(b.pageCount, 0)))
        mix(UInt64(bitPattern: Int64(b.progress?.chapter ?? -1)))
        mix(UInt64(bitPattern: Int64(b.progress?.page ?? -1)))
        mix(UInt64(bitPattern: Int64((b.tags ?? []).joined().hashValue)))
        mix(UInt64(bitPattern: Int64(b.lastReadAt?.timeIntervalSince1970.hashValue ?? 0)))
        mix(UInt64(bitPattern: Int64(b.addedAt.timeIntervalSince1970.hashValue)))
    }
    return String(h)
}

// 1.23.250 Hark 影音：App 入口去掉，MYZRootView 作为漫画频道根视图（MYZBridge.swift 里的 MYZComicChannel 挂载）

struct MYZRootView: View {
    /// 1.23.270 封面 → 详情页 zoom 转场的 Namespace（书架栈根，经环境值 detailZoomNS 传下去）
    @Namespace private var zoomNS
    /// 1.23.490 底部菜单统一影视同款：原书架/我的系统 TabView 换共享玻璃胶囊菜单，
    /// 书架/我的功能项保留，另加媒体库/文件源/搜索根项（点按退出全屏切根 tab；服务器/设置经媒体库进根菜单）
    @State private var tab490 = 0
    @ObservedObject private var popup579 = MangaPopup579.shared   // 579 弹窗开时藏底栏
    @State private var showComicSearch790 = false   // 790 底栏搜索按当前态：漫画态只搜漫画
    @Environment(\.dismiss) private var dismiss490
    // 1.23.490 原 TabView 的 UITabBarAppearance 设置随 TabView 一并删除（底部菜单已换共享玻璃胶囊）
    var body: some View {
        // 846 底栏换影视同款真系统 TabView 壳（前四媒体库/直播/来源/设置
        // +搜索圆，与 RootView 一模一样）：原自绘胶囊整条套 interactive
        // 玻璃吞内层按钮点按，点了没反应。媒体库为阅读父级选中，点四项
        // 切根 tab 退出全屏，搜索仍只搜漫画（790），弹窗开时藏栏（579），
        // 深底页（我的/作者）选中项白字、纸面页深字（659）。
        HarkRootTabShell846(
            hidden: popup579.bottomBarHidden,
            bottomBarOnPad928: true,   // 928 iPad 媒体库菜单回底部（同手机）
            tint: popup579.darkBar659 ? .white : Color(red: 0.16, green: 0.13, blue: 0.11),
            onSearch: { showComicSearch790 = true },
            onSelectRoot: { t in HarkRootMenu490.switchTab(t); dismiss490() }
        ) {
            Group {
                if tab490 == 0 {
                    // 1.23.575 首页左上返回钮：退出漫画全屏回媒体库（同底栏媒体库项）
                    NavigationStack {
                        ShelfView(onExit575: { HarkRootMenu490.switchTab(0); dismiss490() },
                                  onOpenMe589: { tab490 = 1 })
                            // 790 阅读频道胶囊只在漫画主页显示，推入子页/切我的页藏
                            .onAppear { ReadingRoot790.shared.comicAtRoot = true }
                            .onDisappear { ReadingRoot790.shared.comicAtRoot = false }
                    }
                    .environment(\.detailZoomNS, zoomNS)
                } else {
                    NavigationStack { MeView(onBack589: { tab490 = 0 }) }
                }
            }
            .tint(Ink.seal)
        }
        .fullScreenCover(isPresented: $showComicSearch790) {
            ComicSearch940().environment(MYZBridge.library)   // 940 与主页同口径
        }
    }
}

// MARK: - 底栏漫画搜索（940 与主页同口径）
// 书名+作者简繁折叠、同一排序、同一「隐藏已读完」口径；
// 原790版搜索不吃排序/隐藏已读，与主页结果对不上（978 死分叉已删）。
struct ComicSearch940: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @AppStorage("shelfSort") private var sort: ShelfSort = .recent
    @AppStorage("mangaHideFinished576") private var hideFinished = false
    @State private var query = ""
    @FocusState private var focused: Bool
    @State private var memo940 = MangaMemo940()

    private var matched940: [Book] {
        memo940.get("search", key: mangaFingerprint940(library.books) + "|" + query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { return library.books }
            return library.books.filter { YUEZhFold.contains([$0.title, $0.author ?? ""], query: q) }
        }
    }
    private var results: [Book] {
        memo940.get("results", key: mangaFingerprint940(matched940) + "|\(sort.rawValue)|\(hideFinished)") {
            let base = hideFinished
                ? matched940.filter { !($0.pageCount > 0 && library.fraction($0) >= 1) }
                : matched940
            return library.sorted(base, by: sort)
        }
    }
    private var hiddenDoneCount940: Int {
        hideFinished ? matched940.count - results.count : 0
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    searchField
                    if results.isEmpty {
                        VStack(spacing: 8) {
                            Text(query.isEmpty ? "书架里还没有漫画" : "没有找到「\(query)」")
                                .font(.system(size: 15)).foregroundStyle(Ink.muted)
                            if hiddenDoneCount940 > 0 {
                                Text("有 \(hiddenDoneCount940) 部已读完的被「隐藏已读完」藏起来了")
                                    .font(Ink.caption).foregroundStyle(Ink.muted)
                                Button("显示已读完的漫画") {
                                    withAnimation(.snappy) { hideFinished = false }
                                }
                                .font(Ink.caption.bold()).foregroundStyle(Ink.seal).hit44(14)
                            }
                        }
                        .frame(maxWidth: .infinity).padding(.top, 60)
                    } else {
                        Text(query.isEmpty ? "全部漫画 · \(results.count)" : "找到 \(results.count) 部")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.ink)
                        if hiddenDoneCount940 > 0 {
                            Text("另有 \(hiddenDoneCount940) 部已读完的已隐藏")
                                .font(Ink.caption).foregroundStyle(Ink.muted)
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 150), spacing: 16, alignment: .top)],
                                  alignment: .leading, spacing: 20) {
                            ForEach(results) { b in
                                NavigationLink { BookDetailView(bookID: b.id) } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Cover(book: b, radius: 12)
                                        Text(b.title)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(Ink.ink)
                                            .lineLimit(2).multilineTextAlignment(.leading)
                                        if let a = b.author, !a.isEmpty {
                                            Text(a).font(.system(size: 12)).foregroundStyle(Ink.muted)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20).padding(.top, 64).padding(.bottom, 40)
                .frame(maxWidth: Device.isPad ? 1120 : .infinity)
                .frame(maxWidth: .infinity)
            }
            .background(MangaPaperBackground())
            .scrollDismissesKeyboard(.interactively)
            .tapBlankDismissKeyboard801()
            .overlay(alignment: .top) {
                HStack {
                    Button { dismiss() } label: {
                        MangaTopCircle580 { MangaTopBack580() }
                    }
                    .buttonStyle(.plain).hit44(2).accessibilityLabel("返回")
                    Spacer()
                    Text("搜索漫画").font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.ink)
                    Spacer()
                    Color.clear.frame(width: 40, height: 40)
                }
                .padding(.horizontal, 16).padding(.top, 6)
            }
            .toolbar(.hidden, for: .navigationBar)
            .searchSwipeBackCover813 { dismiss() }
            .navigationDestination(for: MYZPersonRoute.self) { r in MYZPersonView(name: r.name) }
            .navigationDestination(for: MYZBookRoute.self) { r in BookDetailView(bookID: r.id) }
        }
        .preferredColorScheme(.light)
        .dynamicTypeSize(.large)
        .task {
            try? await Task.sleep(for: .seconds(0.35))
            focused = true
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium))
                .foregroundStyle(Ink.muted)
            TextField("搜索书名 / 作者", text: $query).tint(.textSelection833)
                .font(.system(size: 15)).foregroundStyle(Ink.ink)
                .focused($focused).submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.muted)
                }
                .buttonStyle(.plain).hit44(12).accessibilityLabel("清空")
            }
        }
        .padding(.horizontal, 14).frame(height: 44)
        .background(Color.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - 封面（导入时从第一页生成；没有就用墨色书脊）

struct Cover: View {
    let book: Book
    var radius: CGFloat = 8
    var progress: Double? = nil      // 0…1，书架上在封面底部画一条朱红进度
    var badge = false                // 右上角格式角标
    /// 593 封面内存缓存+后台解码：原 body 每帧同步 UIImage(contentsOfFile) 读盘解码，滚动/切页卡
    private static let cache593 = NSCache<NSString, UIImage>()
    @State private var loaded593: UIImage?
    /// 725 缓存键带 coverVersion：换封面后版本+1，旧图不再命中（原只按书 id，换了封面界面永远显旧图）
    private var cacheKey725: NSString { "\(book.id.uuidString)|\(book.coverVersion ?? 0)" as NSString }
    var body: some View {
        // 1.23.254 修：原来 scaledToFill 的图直接套 aspectRatio，封面不是 2:3 时会报出比格子大的尺寸，
        // 书架被撑宽、整页内容被推到左边；详情页封面也超出 120pt。改为 2:3 的透明底定尺寸、图片放 overlay 裁切
        Color.clear
        .aspectRatio(2/3, contentMode: .fit)
        .overlay {
            if let img = loaded593 ?? Self.cache593.object(forKey: cacheKey725) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                ZStack {
                    Ink.ink
                    Text(book.title).font(Ink.headline).foregroundStyle(Ink.paper)
                        .multilineTextAlignment(.center).padding(10)
                }
            }
        }
        .clipped()
        .overlay(alignment: .topTrailing) {
            if badge {
                Text(book.format.rawValue).font(Ink.tiny.weight(.bold)).foregroundStyle(Ink.paper)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Color.black.opacity(0.60), in: RoundedRectangle(cornerRadius: 3))
                    .padding(5)
            }
        }
        .overlay(alignment: .bottom) {
            if let progress, progress > 0 {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.black.opacity(0.35))
                        Rectangle().fill(Ink.seal).frame(width: g.size.width * progress)
                    }
                }
                .frame(height: 3)
            }
        }
        .overlay(alignment: .topLeading) {
            // 刚导入、还没翻开过的书：朱红小圆点
            if badge, book.progress == nil, Date().timeIntervalSince(book.addedAt) < 86_400 * 3 {
                Circle().fill(Ink.seal).frame(width: 8, height: 8).padding(6)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .shadow(color: Color.black.opacity(0.18), radius: 12, y: 8)
        .task(id: cacheKey725 as String) {
            if let hit = Self.cache593.object(forKey: cacheKey725) { loaded593 = hit; return }
            loaded593 = nil   // 725 版本变了先清旧图，等新图读出
            let path = Store.cover(book.id).path
            let img = await Task.detached(priority: .utility) { UIImage(contentsOfFile: path) }.value
            if let img { Self.cache593.setObject(img, forKey: cacheKey725); loaded593 = img }
        }
    }
}

/// 1.23.473 话数角标：封面右上角显示（如 42话 / 单卷 34页）。
/// 原来话数胶囊在封面下方和评分挤一行，格子窄时胶囊/评分折行、各格高低不齐没法对齐；
/// 挪到封面右上角后下方只剩评分一行定高，网格整齐对齐。
struct MangaCountBadge473: View {
    let book: Book
    var body: some View {
        Text(book.isSingleChapter ? "\(book.pageCount)页" : "\(book.chapters.count)话")
            .font(.system(size: 10, weight: .bold).monospacedDigit())
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.black.opacity(0.55), in: Capsule())
            .padding(7)
    }
}

struct TagChip: View {
    let text: String
    var body: some View {
        Text(text).font(Ink.caption).foregroundStyle(Ink.ink)
            .padding(.horizontal, 9).frame(height: 28)
            .background { MangaSoftGlass533(shape: Capsule()) }   // 1.23.534 弱折射同详情533
    }
}

// MARK: - 导入进度卡片

struct ImportJobsCard: View {
    @Environment(Library.self) private var library
    var body: some View {
        VStack(spacing: 10) {
            ForEach(library.jobs) { job in
                HStack(spacing: 12) {
                    Image(systemName: job.error == nil ? "tray.and.arrow.down" : "exclamationmark.circle")
                        .foregroundStyle(Ink.seal).frame(width: 22)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(job.name).font(Ink.body.bold()).foregroundStyle(Ink.ink).lineLimit(1)
                        if let e = job.error {
                            Text(e).font(Ink.caption).foregroundStyle(Ink.seal).lineLimit(2)
                        } else {
                            ProgressView(value: job.fraction).tint(Ink.seal)
                            Text(job.status).font(Ink.tiny).foregroundStyle(Ink.muted)
                        }
                    }
                    // 940 导入队列可取消/失败重试（原队列的任务不给假钮）
                    let state940 = library.importJobState940(job)
                    if state940.canRetry {
                        Button { library.retryImport940(job) } label: {
                            Text("重试").font(Ink.caption.bold()).foregroundStyle(Ink.seal)
                                .padding(.horizontal, 10).frame(height: 28)
                                .background { MangaSoftGlass533(shape: Capsule()) }
                        }
                        .buttonStyle(.plain).hit44(8)
                        .accessibilityLabel("重试导入\(job.name)")
                    }
                    if state940.canCancel {
                        Button { library.cancelImport940(job) } label: {
                            Text("取消").font(Ink.caption.bold()).foregroundStyle(Ink.ink)
                                .padding(.horizontal, 10).frame(height: 28)
                                .background { MangaSoftGlass533(shape: Capsule()) }
                        }
                        .buttonStyle(.plain).hit44(8)
                        .accessibilityLabel("取消导入\(job.name)")
                    }
                    if job.error != nil {
                        Button { withAnimation { library.dismissJob(job) } } label: {
                            Image(systemName: "xmark").font(Ink.caption.bold()).foregroundStyle(Ink.muted).frame(width: 32, height: 32)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("关闭导入提示")
                        .hit44(6)
                    }
                }
            }
        }
        .padding(14)
        .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 14, style: .continuous)) }
    }
}

// MARK: - 书架（Apple Books 式木纹书架）

enum ImportPicker { case files }   // 882 folder 改走 UIKit 原地选（fileImporter 拷贝语义选文件夹点打开没反应）


/// 1.23.461 漫画背景用用户找到的原图（MangaPaperBg，1125×2438），
/// 1.23.472 换用户新图（同 1125×2438，base64 文本随包、字节未改）：
/// 替换 426/454 的 Canvas 自绘分镜纸底（网点/速度线/分镜框线不再自绘，图里本身就有）。
/// 不要扩大变小：不拉伸、不加额外缩放倍率，按原图比例铺满整屏（scaledToFill 居中裁切），
/// iPhone 屏比与原图几乎一致、基本不裁；宽屏只裁边不压扁。图下垫近白纸色兜底。
/// 透明清玻璃在内容之下照旧（各卡 Color.clear.glass），深色墨字走 Ink 色板。
/// 用在主页/收藏/详情/选卷/联网匹配/编辑信息/更换封面（原 MangaPaperBackground 全部调用点）；
/// 「我的」/作者页 447 海军蓝底未动，漫画阅读器不改。
struct MangaPaperBackground: View {
    @Environment(\.horizontalSizeClass) private var hSize981
    var body: some View {
        GeometryReader { g in
            ZStack {
                Color(red: 0.985, green: 0.980, blue: 0.965)
                if Device.isPad, hSize981 == .regular,   // 983 手机横屏 regular 不换 iPad 素材，手机分镜纸不动
                   let ui981 = g.size.width > g.size.height
                       ? BgImages467.mangaPadBgLandscape981
                       : BgImages467.mangaPadBgPortrait981 {
                    // 981 iPad 换用户竖/横分镜纸素材：原比例 scaledToFill 居中
                    // 裁切铺满，绝不拉伸变形；素材本身即 iPad 比例，基本不裁。
                    Image(uiImage: ui981)
                        .resizable()
                        .scaledToFill()
                        .frame(width: g.size.width, height: g.size.height)
                        .clipped()
                } else if let ui = BgImages467.manga {
                    // 927 iPad 宽屏不按整宽放大原图（线条粗大错位）：图宽封顶
                    // 高×0.52（原图比0.461，略宽裁边）居中，两侧纸色兜底+边缘渐隐，
                    // 图案保持手机同等比例；手机窄屏仍整屏 scaledToFill 不变。
                    let w927 = min(g.size.width, g.size.height * 0.52)
                    Image(uiImage: ui)
                        .resizable()
                        .scaledToFill()
                        .frame(width: w927, height: g.size.height)
                        .clipped()
                        .mask {
                            LinearGradient(stops: [.init(color: .clear, location: 0),
                                                   .init(color: .black, location: w927 >= g.size.width ? 0 : 0.06),
                                                   .init(color: .black, location: w927 >= g.size.width ? 1 : 0.94),
                                                   .init(color: .clear, location: 1)],
                                           startPoint: .leading, endPoint: .trailing)
                        }
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}


/// 533 漫画详情背景：线稿降到18%只留右上/左下氛围，文字区浅纸遮罩
struct MangaDetailBackground533: View {
    @Environment(\.horizontalSizeClass) private var hSize981
    var body: some View {
        GeometryReader { g in
            ZStack {
                Color(red: 0.985, green: 0.980, blue: 0.965)
                if Device.isPad, hSize981 == .regular,   // 983 手机横屏 regular 不换 iPad 素材，手机分镜纸不动
                   let ui981 = g.size.width > g.size.height
                       ? BgImages467.mangaPadBgLandscape981
                       : BgImages467.mangaPadBgPortrait981 {
                    // 981 iPad 详情同步新分镜纸素材，原比例居中裁切不拉伸，
                    // 弱化 18% 口径不变。
                    Image(uiImage: ui981).resizable().scaledToFill()
                        .frame(width: g.size.width, height: g.size.height)
                        .clipped().opacity(0.18)
                } else if let ui = BgImages467.manga {
                    // 927 同 MangaPaperBackground：iPad 图宽封顶高×0.52居中不放大
                    Image(uiImage: ui).resizable().scaledToFill()
                        .frame(width: min(g.size.width, g.size.height * 0.52), height: g.size.height)
                        .clipped().opacity(0.18)
                }
                // 中部文字区浅遮罩，右上/左下角氛围透出
                RadialGradient(colors: [Color(red:0.985,green:0.98,blue:0.965).opacity(0.88),
                                        Color(red:0.985,green:0.98,blue:0.965).opacity(0.25)],
                               center: .center, startRadius: 60, endRadius: max(g.size.width, g.size.height) * 0.72)
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// 533/534 弱折射玻璃，571 降通透：88%白底衬 + 清玻璃，背景线条不透进来干扰文字数字；
/// 选卷/详情/主页/书架/收藏共用同一数值（570 编辑/匹配实色不在此列）
struct MangaSoftGlass533<S: Shape>: View {
    let shape: S
    var body: some View {
        ZStack { shape.fill(.white.opacity(0.88)); Color.clear.glass(in: shape, interactive: true) }
    }
}

/// 1.23.580 漫画全页顶角钮统一设计（576 首页顶栏 + 579 双层重影修正，抽共用组件）：
/// 40 正圆、白 95% 底、1.2 黑描边、#1a1a1a 实心圆垫底偏移 2,2 硬阴影只露右下月牙
/// （不用 .shadow，免描边环整圈复制成双层按钮观感）、图标 20 框居中。
/// 首页/更多/收藏/详情/选卷/作者/我的/换封面各页左上返回与右上图标钮全走此组件；
/// 文字胶囊钮（取消/保存/排序/网格竖排切换）走同皮肤 mangaTopCapsule580。
/// 阅读器顶栏深色清玻璃不动（阅读器设计不变），弹窗头关闭钮照各自代码包不动。
struct MangaTopCircle580<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        let ink580 = Color(red: 0.102, green: 0.102, blue: 0.102)   // #1a1a1a
        return ZStack {
            Circle().fill(ink580).offset(x: 2, y: 2)                  // 硬阴影剪影
            Circle().fill(Color.white.opacity(0.95))
            content()
        }
        .frame(width: 40, height: 40)
        .overlay { Circle().strokeBorder(ink580, lineWidth: 1.2) }
        .contentShape(Circle())
        .fixedSize()
    }
}

/// 顶角返回箭头（20 框居中，照 576 代码包）
struct MangaTopBack580: View {
    var body: some View {
        Image(systemName: "chevron.left")
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(Color(red: 0.078, green: 0.078, blue: 0.078))
            .frame(width: 20, height: 20)
    }
}

/// 顶角三点（照代码包 SVG 自绘三圆：直径 3.2、圆心距 5.8、20 框居中）
struct MangaTopDots580: View {
    var body: some View {
        HStack(spacing: 2.6) {
            ForEach(0..<3, id: \.self) { _ in
                Circle().fill(Color(red: 0.078, green: 0.078, blue: 0.078))
                    .frame(width: 3.2, height: 3.2)
            }
        }
        .frame(width: 20, height: 20)
    }
}

extension View {
    /// 1.23.580 顶栏文字胶囊同皮肤：白 95%（filled 黑底）+ 1.2 黑描边 +
    /// 实心胶囊垫底偏移 2,2 硬阴影只露右下月牙，同 MangaTopCircle580 一套
    func mangaTopCapsule580(filled: Bool = false) -> some View {
        let ink580 = Color(red: 0.102, green: 0.102, blue: 0.102)   // #1a1a1a
        return self
            .background {
                ZStack {
                    Capsule().fill(ink580).offset(x: 2, y: 2)
                    Capsule().fill(filled ? ink580 : Color.white.opacity(0.95))
                }
            }
            .overlay { Capsule().strokeBorder(ink580, lineWidth: 1.2) }
            .contentShape(Capsule())
    }
}

/// 1.23.442 iPad 适配：漫画网格按实测内容宽算列数（regular 且宽 ≥560 才多列，
/// 封面不再被三列拉到 400pt+）；手机 / 分屏窄窗口回手机列数，原样不变
enum MangaGridLayout {
    static func count(width: CGFloat, regular: Bool, phone: Int, target: CGFloat, spacing: CGFloat) -> Int {
        guard regular, width >= 560 else { return phone }
        return max(phone, Int((width + spacing) / (target + spacing)))
    }
    static func columns(width: CGFloat, regular: Bool, phone: Int, target: CGFloat, spacing: CGFloat) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: spacing),
              count: count(width: width, regular: regular, phone: phone, target: target, spacing: spacing))
    }
}

/// 1.23.470 漫画主页三区「更多」各自新页面：继续阅读 / 我的漫画复用 ShelfView
/// 的卡片、长按菜单、导入与删除确认，只换页面内容；收藏走既有 MangaFavoritesView。
enum MangaShelfMode470 { case home, continueMore, myMangaMore }

/// 940 网盘删源确认改挂当前页：每页都挂 MangaDeleteDialogs940，
/// 靠栈顶登记防双弹（原 470 只挂主页、子页删源先退回主页已废弃）
private struct MangaReadDelete470: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.mangaDeleteDialogs940() } else { content }
    }
}

/// 1.23.486 修大 bug（用户真机视频：更多→我的漫画页点封面无限重复推本页）：
/// 根源是 ShelfView 在同一导航栈出现两次（主页 home + 更多页 myMangaMore/continueMore），
/// 两实例各注册一份 .navigationDestination(for: MYZBookRoute.self)，同栈重复注册行为未定义，
/// 点封面 NavigationLink(value:) 时推错页。收藏页不自注册、只靠主页那份，所以一直正常。
/// 修：详情 destination 只挂 home 实例一份，更多页靠栈根那份进详情，zoom 转场不变。
/// 1.23.488 真机证伪：486 装机后更多页点封面仍无限重复本页，与修前一模一样——
/// 重复注册不是（或不只是）根源。488 换机制：更多页封面改直接 NavigationLink
/// 推 BookDetailView（不走 value 路由查表、不登记 zoom 源），见 continueRow471 /
/// mangaGridCell(direct488) / list470。本 modifier 保留：主页/收藏/作者页的 value
/// 链接与 487 的 MYZPersonRoute 仍靠它在栈根单份注册。
private struct MangaBookRoute486: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled {
            content
                .navigationDestination(for: MYZBookRoute.self) { r in
                    BookDetailView(bookID: r.id).readingZoomDestination(r.src)
                }
                // 1.23.487 作者页同样只在 home 栈根注册一份，详情↔作者互推递归靠这份
                .navigationDestination(for: MYZPersonRoute.self) { r in
                    MYZPersonView(name: r.name)
                }
        } else { content }
    }
}

/// 1.23.488 网格/竖排封面 zoom 源开关：主页格子登记（zoom 转场），更多页直接推页不登记，
/// 避免同栈多处 matchedTransitionSource 与 value 路由一起参与推页判定。
private struct MangaGridZoom488: ViewModifier {
    let enabled: Bool
    let src: String
    var corner: CGFloat = 10
    func body(content: Content) -> some View {
        if enabled { content.bookZoomSource(src, corner: corner) } else { content }
    }
}

/// 1.23.572 长按菜单手势：原 .onLongPressGesture 挂在 NavigationLink（Button）外层，
/// 被按钮自身按压手势吞掉，真机长按无反应。改 simultaneousGesture 与按钮并行识别；
/// maximumDistance 12 让滚动滑动取消长按不误触。菜单打开后卡片
/// .disabled(menuBook != nil)，松手不再误跳详情。
/// 1.23.578 修正：LongPressGesture.onChanged 在手指刚按下时就回调（不是按满时），
/// 572 用 onChanged 导致点一下就弹菜单。改 onEnded：按满 0.45s 手势成功才触发，
/// 短点按只进详情不弹菜单。
private struct MangaLongPress572: ViewModifier {
    let action: () -> Void
    func body(content: Content) -> some View {
        content.simultaneousGesture(
            LongPressGesture(minimumDuration: 0.45, maximumDistance: 12)
                .onEnded { _ in action() }
        )
    }
}

private extension View {
    func mangaLongPress572(_ action: @escaping () -> Void) -> some View {
        modifier(MangaLongPress572(action: action))
    }
}

/// 940 继续读直达阅读器目标（书 + 话 + 页）
struct ReaderTarget940: Identifiable {
    let id = UUID()
    let bookID: UUID
    let chapter: Int
    let page: Int
}

struct ShelfView: View {
    let mode470: MangaShelfMode470
    /// 1.23.575 仅主页（根页）左上返回钮用：退出漫画回媒体库；更多页推入不用，走 dismiss470
    var onExit575: (() -> Void)? = nil
    /// 1.23.589 主页三点弹窗「我的」入口：切根页到我的页（底栏已去掉书架/我的）
    var onOpenMe589: (() -> Void)? = nil
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss470
    @State private var tab = 0
    @AppStorage("shelfSort") private var sort: ShelfSort = .recent
    @State private var query = ""
    @State private var picker: ImportPicker?
    @State private var importPickError881: String?   // 881 fileImporter 真失败明说（取消静默）
    @State private var menuBook: Book?          // 1.23.439 长按自绘菜单
    @State private var menuDeleteOpen = false   // 长按菜单里「删除」展开两种删法
    @State private var removeAsk: Book?         // 只在漫画页面移除确认
    @State private var sourceAsk: Book?         // 本机从源文件删除确认（网盘走 ReadDeleteCenter 自己的确认）
    @State private var dropTargeted = false
    @State private var showSearch = false   // 1.23.426 主页无搜索框，更多菜单里打开
    @AppStorage("shelfList") private var listLayout = false
    @Environment(\.horizontalSizeClass) private var hSize442
    @State private var shelfWidth442: CGFloat = 0
    @State private var contFilter471 = 0   // 1.23.471 继续阅读页筛选：0全部 1在读 2已读完（真实进度）
    // 1.23.576 首页右上三点底部弹窗 + 批量管理（更多页多选）
    @State private var showTopMenu576 = false
    // 1.23.584 三点弹窗先弹三分之一、抓手上拖展开
    @State private var importOpen576 = false
    @State private var sortOpen576 = false
    @State private var layoutOpen576 = false
    @State private var goBatch576 = false
    @State private var goWebDAV623 = false   // 623 三点菜单 WebDAV 关弹窗后推页
    @AppStorage("mangaHideFinished576") private var hideFinished576 = false
    @State private var managing576 = false
    @State private var selected576: Set<UUID> = []
    @State private var confirmBatchRemove576 = false
    @State private var scrolled797 = false   // 797 滚动后顶部衬底渐显，封面残片不露状态栏/胶囊下
    @State private var memo940 = MangaMemo940()          // 940 派生列表缓存，不每帧全量排序
    @State private var reader940: ReaderTarget940?       // 940 继续读直达阅读器
    @State private var batchMsg940: String?              // 940 批量收藏反馈
    @State private var batchMsgSeq940 = 0

    init(mode470: MangaShelfMode470 = .home, initialTab470: Int = 0,
         initialQuery470: String = "", initialShowSearch470: Bool = false,
         onExit575: (() -> Void)? = nil, initialManaging576: Bool = false,
         onOpenMe589: (() -> Void)? = nil) {
        self.mode470 = mode470
        self.onExit575 = onExit575
        self.onOpenMe589 = onOpenMe589
        _tab = State(initialValue: initialTab470)
        _query = State(initialValue: initialQuery470)
        _showSearch = State(initialValue: initialShowSearch470)
        _managing576 = State(initialValue: initialManaging576)
    }

    private let tabs = ["全部", "在读", "收藏"]
    private func hideDone576(_ xs: [Book]) -> [Book] {
        hideFinished576 ? xs.filter { !($0.pageCount > 0 && library.fraction($0) >= 1) } : xs
    }
    var items: [Book] {
        let key = mangaFingerprint940(library.books) + "|\(tab)|\(sort.rawValue)|\(hideFinished576)|" + query
        return memo940.get("items", key: key) {
            let base = hideDone576([library.books, library.reading, library.favorited][tab])
            let q = query.trimmingCharacters(in: .whitespaces)
            return library.sorted(q.isEmpty ? base : base.filter { YUEZhFold.contains([$0.title, $0.author ?? ""], query: q) }, by: sort)   // 926 与真入口同口径书名+作者+简繁折叠
        }
    }

    // 1.23.426 漫画主页照定版图：分镜网点速度线白纸底，漫格大标题中间偏下，
    // 大封面开始阅读、继续阅读双卡、我的漫画全部书架（434 三列网格/竖排切换）；无搜索/分类/图中底部菜单，
    // 导入/排序/筛选/搜索收进「更多」菜单，功能不变。玻璃真 Glass.clear 在内容之下。
    /// 1.23.485 修 bug：主页我的漫画不再吃更多页的筛选/搜索/竖排状态——483 去掉主页工具行后，
    /// 若在更多页选了在读/收藏筛选或竖排，主页会被悄悄过滤/只剩一条且无处改回。主页恒全部书、恒网格一行。
    private var homeMangaItems485: [Book] {
        memo940.get("home", key: mangaFingerprint940(library.books) + "|\(sort.rawValue)|\(hideFinished576)") {
            library.sorted(hideDone576(library.books), by: sort)
        }
    }
    private var featured: Book? {
        memo940.get("featured", key: mangaFingerprint940(library.books) + "|\(sort.rawValue)") {
            library.lastRead ?? library.sorted(library.books, by: sort).first
        }
    }
    private var readingItems: [Book] {
        memo940.get("reading", key: mangaFingerprint940(library.books)) {
            library.sorted(library.reading, by: .recent)
        }
    }
    private var favoriteItems: [Book] {
        memo940.get("fav", key: mangaFingerprint940(library.books) + "|\(sort.rawValue)") {
            library.sorted(library.favorited, by: sort)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if mode470 == .home {
                    mangaHeader
                    if showSearch, !library.books.isEmpty { searchBar }
                    if !library.jobs.isEmpty { ImportJobsCard() }
                    if library.books.isEmpty && library.jobs.isEmpty {
                        emptyState
                    } else if showSearch, !query.trimmingCharacters(in: .whitespaces).isEmpty {
                        // 926 主页搜索原输入零反应（三区不读 query）；有词整页切结果网格，同更多页口径
                        myMangaSection(full470: true)
                    } else {
                        if let f = featured { heroCard(f) }
                        if !readingItems.isEmpty { continueSection }
                        favoriteSection
                        myMangaSection(full470: false)
                    }
                } else {
                    // 1.23.484 我的漫画页和收藏页一样：去掉「我的漫画」上面的漫格/MANGA/用漫画装下整个世界/共N本页头文字，直接从我的漫画区头开始；漫画主页页头不动
                    if mode470 == .myMangaMore, showSearch, !library.books.isEmpty { searchBar }
                    if !library.jobs.isEmpty { ImportJobsCard() }
                    if mode470 == .continueMore {
                        continueMoreSection470
                    } else {
                        myMangaSection(full470: true)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 64).padding(.bottom, 22)   // 626 固定顶钮底46+18间距
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                if abs(w - shelfWidth442) > 0.5 { shelfWidth442 = w }
            }
        }
        .onScrollGeometryChange(for: CGFloat.self) { g in
            min(max((g.contentOffset.y + g.contentInsets.top).rounded(), 0), 64)
        } action: { _, y in
            // 797 胶囊随滚动同速上移（ReadingChannel 读偏移），衬底滚过40渐显；只主页报
            if mode470 == .home, ReadingRoot790.shared.comicScroll797 != y {
                ReadingRoot790.shared.comicScroll797 = y
            }
            let scrolled = y > 40
            if scrolled != scrolled797 { withAnimation(.easeOut(duration: 0.2)) { scrolled797 = scrolled } }
        }
        .scrollDismissesKeyboard(.interactively)   // 801 滚动收键盘
        .tapBlankDismissKeyboard801()   // 801 点空白收键盘
        .overlay(alignment: .top) {   // 626 主页/更多顶钮固定安全区顶+6、左右16，不随滚动
            ZStack(alignment: .top) {
                // 797 滚动顶部衬底：纸面色渐隐盖住滚到状态栏/顶钮/胶囊下的封面残片；
                // 未滚动全透明不遮页头，衬在顶钮之下（钮与胶囊清晰），不吃点击
                LinearGradient(stops: [
                    .init(color: Color(red: 0.985, green: 0.980, blue: 0.965).opacity(0.96), location: 0),
                    .init(color: Color(red: 0.985, green: 0.980, blue: 0.965).opacity(0.92), location: 0.55),
                    .init(color: Color(red: 0.985, green: 0.980, blue: 0.965).opacity(0), location: 1)
                ], startPoint: .top, endPoint: .bottom)
                .frame(height: 120)
                .opacity(scrolled797 ? 1 : 0)
                .allowsHitTesting(false)
                .ignoresSafeArea(edges: .top)
                Group {
                    if mode470 == .home { homeTopBar575 } else { moreTopBar470 }
                }
                .padding(.horizontal, 16).padding(.top, 6)
            }
        }
        .background(MangaPaperBackground())
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 20).stroke(Ink.seal, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                    .padding(8).allowsHitTesting(false)
            }
        }
        .dropDestination(for: DroppedFile.self) { files, _ in
            library.importItems940(files.map(\.url), source: "拖放", deleteSource: true); return true
        } isTargeted: { dropTargeted = $0 }
        .toolbar(.hidden, for: .navigationBar)
        // 1.23.486 详情 destination 同栈只注册一份（home）；原 Book.self 那份无任何
        // NavigationLink(value: Book) 调用、zoom Namespace 无 matchedTransitionSource，一并删死代码。
        // WebDAV 不再用 isPresented destination（同样会同栈重复），入口改直接 NavigationLink 推页。
        .modifier(MangaBookRoute486(enabled: mode470 == .home))
        .fileImporter(isPresented: Binding(get: { picker != nil }, set: { if !$0 { picker = nil } }),
                      allowedContentTypes: Importer.fileTypes,
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                library.importItems940(urls, source: "文件")
            case .failure(let e):
                // 881 用户取消静默；真失败明说，不再无声吞掉
                if !isReadingImportCancel881(e) {
                    importPickError881 = "导入失败：\(e.localizedDescription)"
                }
            }
        }
        .alert("导入漫画失败", isPresented: Binding(get: { importPickError881 != nil },
                                                  set: { if !$0 { importPickError881 = nil } })) {
            Button("好") { importPickError881 = nil }
        } message: { Text(importPickError881 ?? "") }
        // 1.23.439 长按自绘玻璃面板（定版图）：收藏 / 删除（展开只移除 / 删源文件两种），无箭头、无查看详情
        // 623 长按菜单改底部系统 sheet .fit（原右侧锚定面板退役）
        .overlay {
            if let b = menuBook {
                SystemSheet623(size: .fit, background: MangaBg570.color,
                               onClose: { closeLongMenu() }) {
                    shelfLongMenu(b).padding(.horizontal, 8).padding(.top, 18).padding(.bottom, 16)
                }
            }
        }
        .confirmationDialog("只在漫画页面移除「\(removeAsk?.title ?? "")」？",
                            isPresented: Binding(get: { removeAsk != nil }, set: { if !$0 { removeAsk = nil } }),
                            titleVisibility: .visible) {
            Button("只在漫画页面移除") { if let b = removeAsk { withAnimation { library.removeOnly(b) } } }
            Button("取消", role: .cancel) {}
        } message: { Text(mangaDeleteMessage940(removeAsk)) }
        .confirmationDialog("删除「\(sourceAsk?.title ?? "")」的 App 内副本？",
                            isPresented: Binding(get: { sourceAsk != nil }, set: { if !$0 { sourceAsk = nil } }),
                            titleVisibility: .visible) {
            Button("删除 App 内副本", role: .destructive) { if let b = sourceAsk { withAnimation { library.deleteSource(b) } } }
            Button("取消", role: .cancel) {}
        } message: { Text("只删 App 内的副本和阅读进度，删了找不回来；原文件不在 App 里，不会被删除。") }
        .modifier(MangaReadDelete470(enabled: true))   // 940 删源确认在当前页弹（主页/更多/继续都弹）
        .navigationDestination(isPresented: $goBatch576) {
            ShelfView(mode470: .myMangaMore, initialManaging576: true)
        }
        .navigationDestination(isPresented: $goWebDAV623) { WebDAVServersView() }
        .overlay { if showTopMenu576 { topMenuSheet576 } }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if let batchMsg940 {
                    Text(batchMsg940).font(Ink.caption.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 34)
                        .background(Capsule().fill(Ink.ink))
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if managing576 { batchBar576 }
            }
        }
        // 940 继续读直达阅读器
        .fullScreenCover(item: $reader940) { t in
            if let b = library.books.first(where: { $0.id == t.bookID }) {
                ReaderView(book: b, chapterIndex: t.chapter, startPage: t.page)
            } else {
                VStack(spacing: 12) {
                    Text("这本书已经不在书架里了").font(Ink.headline).foregroundStyle(Ink.ink)
                    Button("返回") { reader940 = nil }.font(Ink.headline).foregroundStyle(Ink.seal)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(MangaPaperBackground())
            }
        }
        .confirmationDialog("只在漫画页面移除 \(batchExisting940) 部？", isPresented: $confirmBatchRemove576, titleVisibility: .visible) {
            Button("只在漫画页面移除", role: .destructive) {
                let ids = selected576
                let n940 = batchExisting940
                withAnimation {
                    for b in library.books where ids.contains(b.id) { library.removeOnly(b) }
                    selected576.removeAll(); managing576 = false
                }
                showBatchMsg940("已移除 \(n940) 部，原文件保留")
            }
            Button("取消", role: .cancel) {}
        } message: { Text("只是漫画页面不再显示这几部：网盘源文件保留；本机书删 App 内副本，原文件保留。") }
        // 579 三点弹窗/长按菜单打开时藏根底栏，弹窗+暗幕盖满底部；关/离页恢复
        .onChange(of: library.books.map(\.id)) { _, ids in
            selected576.formIntersection(Set(ids))   // 940 选中只留还存在的书
        }
        .onChange(of: showTopMenu576) { _, _ in syncPopup579() }
        .onChange(of: menuBook?.id) { _, _ in syncPopup579() }
        .onAppear {
            syncPopup579(); MangaPopup579.shared.darkBar659 = false   // 659 纸面深字
            if mode470 == .home { library.recordScanIgnored940() }   // 940 扫描忽略有记录
        }
        .onDisappear { MangaPopup579.shared.bottomBarHidden = false }
    }

    private func syncPopup579() {
        MangaPopup579.shared.bottomBarHidden = menuBook != nil   // 592 三点弹窗底边在底栏上方，底栏不藏
    }

    /// 1.23.576 首页顶栏照代码包、580 抽共用 MangaTopCircle580：左返回 + 右三点，40 圆钮白 95% 底、
    /// 1.2 黑描边、2,2 硬阴影（575 玻璃圆钮对齐此设计）；子页原有返回钮不重复加。
    /// 1.23.579 修双层重影：原 .shadow(radius:0, x:2, y:2) 把描边环整圈
    /// 复制偏移，看着像两个按钮叠在一起、圆被压成椭圆。改照 CSS box-shadow
    /// 的实心剪影：一枚 #1a1a1a 实心圆垫底偏移 2,2，只露右下月牙，
    /// 上面单层白圆 + 单圈描边；容器定死 40x40 正圆 + fixedSize 不被
    /// HStack/Spacer 压变形。每角只此一个按钮（全仓核过：漫画各页顶栏
    /// 均为单个自绘钮、系统 navigationBar 已 hidden，无 toolbar 钮叠加）。
    private var homeTopBar575: some View {
        HStack {
            Button { onExit575?() } label: {
                MangaTopCircle580 { MangaTopBack580() }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回媒体库")
            .hit44(2)
            Spacer(minLength: 0)
            Button {
                importOpen576 = false; sortOpen576 = false; layoutOpen576 = false
                withAnimation(.snappy(duration: 0.25)) { showTopMenu576 = true }
            } label: {
                MangaTopCircle580 { MangaTopDots580() }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("书架菜单")
            .hit44(2)
        }
    }   // 626 位置由固定 overlay 给：安全区顶+6、左右16

    /// 1.23.576 三点底部弹窗照代码包：暗幕点外关、左右底距 8、圆角 34、
    /// #fbfbfb 底 1.2 黑描边、抓手 38x5 下滑关、头书架+共 N 本+关闭圆钮；
    /// 快捷排导入（黑）/批量管理/刷新书库，组卡排序/显示方式/隐藏已读完开关
    private var topMenuSheet576: some View {
        // 623 首页三点改底部系统 sheet .fit（原自绘暗幕/卡框/拖动退役），
        // 主题底保留 #fbfbfb，内层白卡黑描边不变
        SystemSheet623(size: .fit, background: Color(red: 0.98, green: 0.98, blue: 0.98),
                       onClose: { showTopMenu576 = false }) {

            VStack(spacing: 0) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("书架").font(.system(size: 19, weight: .bold)).foregroundStyle(Ink.ink)
                        Text("共 \(library.books.count) 本").font(.system(size: 12.5)).foregroundStyle(Color(red: 0.47, green: 0.47, blue: 0.47))
                    }
                    Spacer(minLength: 0)
                    Button { withAnimation(.snappy(duration: 0.25)) { showTopMenu576 = false } } label: {   // 608 滑出中不重复关
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color(red: 0.33, green: 0.33, blue: 0.33))
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color(red: 0.89, green: 0.89, blue: 0.89)))
                    }
                    .buttonStyle(.plain).accessibilityLabel("关闭").hit44(8)
                }
                .padding(.horizontal, 4).padding(.bottom, 12)
                HStack(spacing: 8) {
                    quick576("square.and.arrow.down", "导入漫画", filled: true) {
                        withAnimation(.snappy(duration: 0.2)) { importOpen576.toggle() }
                    }
                    quick576("checkmark.circle", library.books.isEmpty ? "批量管理（书架为空）" : "批量管理", filled: false) {
                        showTopMenu576 = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { goBatch576 = true }   // 623 等 sheet 收完再推页
                    }
                    .disabled(library.books.isEmpty)
                    .opacity(library.books.isEmpty ? 0.45 : 1)
                    quick576("arrow.clockwise", "刷新书库", filled: false) {
                        library.scanDocuments940()   // 940 扫描忽略文件有记录
                        withAnimation(.snappy(duration: 0.25)) { showTopMenu576 = false }
                    }
                }
                if importOpen576 {
                    VStack(spacing: 0) {
                        sheetRow576("doc", "从「文件」导入", value: nil) { showTopMenu576 = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { picker = .files } }   // 623 等 sheet 收完再弹 fileImporter
                        sheetSep576
                        sheetRow576("folder", "导入图片文件夹", value: nil) { showTopMenu576 = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { pickComicFolder882() } }
                        sheetSep576
                        // 623 系统 sheet 内无导航栈，改关弹窗后 destination 推页
                        Button {
                            showTopMenu576 = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { goWebDAV623 = true }
                        } label: {
                            sheetRowLabel576("externaldrive.connected.to.line.below", "从 WebDAV 导入", value: nil)
                        }
                        .buttonStyle(.plain)
                    }
                    .background(sheetCard576).padding(.top, 10)
                }
                VStack(spacing: 0) {
                    // 1.23.589 「我的」从底栏收进三点弹窗，点按关弹窗切我的页
                    // 926 主页三点原无搜索行，searchBar 永远打不开是死代码；补入口真开搜索框
                    sheetRow576("magnifyingglass", showSearch ? "收起搜索" : "搜索漫画",
                                value: library.books.isEmpty ? "书架为空" : nil) {
                        showTopMenu576 = false
                        withAnimation(.snappy) { showSearch.toggle(); if !showSearch { query = "" } }
                    }
                    .disabled(library.books.isEmpty && !showSearch)
                    .opacity(library.books.isEmpty && !showSearch ? 0.45 : 1)
                    sheetSep576
                    sheetRow576("person", "我的", value: "") {
                        showTopMenu576 = false; onOpenMe589?()
                    }
                    sheetSep576
                    sheetRow576("arrow.up.arrow.down", "排序", value: sort.rawValue) {
                        withAnimation(.snappy(duration: 0.2)) { sortOpen576.toggle(); layoutOpen576 = false }
                    }
                    if sortOpen576 {
                        ForEach(ShelfSort.allCases) { opt in
                            sheetSep576
                            sheetRow576(sort == opt ? "checkmark" : "circle", opt.rawValue, value: nil) {
                                sort = opt
                                withAnimation(.snappy(duration: 0.2)) { sortOpen576 = false }
                            }
                        }
                    }
                    sheetSep576
                    sheetRow576("square.grid.2x2", "显示方式", value: listLayout ? "竖排" : "网格") {
                        withAnimation(.snappy(duration: 0.2)) { layoutOpen576.toggle(); sortOpen576 = false }
                    }
                    if layoutOpen576 {
                        sheetSep576
                        sheetRow576(!listLayout ? "checkmark" : "circle", "网格", value: nil) {
                            listLayout = false
                            withAnimation(.snappy(duration: 0.2)) { layoutOpen576 = false }
                        }
                        sheetSep576
                        sheetRow576(listLayout ? "checkmark" : "circle", "竖排", value: nil) {
                            listLayout = true
                            withAnimation(.snappy(duration: 0.2)) { layoutOpen576 = false }
                        }
                    }
                    sheetSep576
                    HStack(spacing: 12) {
                        Image(systemName: "eye.slash").font(.system(size: 17)).foregroundStyle(Ink.ink).frame(width: 22)
                        Text("隐藏已读完").font(.system(size: 16)).foregroundStyle(Ink.ink)
                        Spacer(minLength: 0)
                        Toggle("", isOn: $hideFinished576).labelsHidden().tint(Ink.ink)
                    }
                    .padding(.horizontal, 14).frame(height: 50)
                }
                .background(sheetCard576).padding(.top, 10)
            }
            .padding(.horizontal, 14).padding(.top, 20).padding(.bottom, 20)   // 623 系统 sheet 内距
        }
    }

    private var sheetCard576: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white)
            .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color(red: 0.10, green: 0.10, blue: 0.10), lineWidth: 1.2) }
    }
    private var sheetSep576: some View {
        Rectangle().fill(Color(red: 0.87, green: 0.87, blue: 0.87)).frame(height: 0.5).padding(.leading, 46)
    }
    private func quick576(_ icon: String, _ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 20))
                Text(title).font(.system(size: 13))
            }
            .foregroundStyle(filled ? Color.white : Ink.ink)
            .frame(maxWidth: .infinity).padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(filled ? Color(red: 0.08, green: 0.08, blue: 0.08) : Color.white))
            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color(red: 0.10, green: 0.10, blue: 0.10), lineWidth: 1.2) }
        }
        .buttonStyle(.plain)
    }
    private func sheetRowLabel576(_ icon: String, _ title: String, value: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 17)).foregroundStyle(Ink.ink).frame(width: 22)
            Text(title).font(.system(size: 16)).foregroundStyle(Ink.ink)
            Spacer(minLength: 0)
            if let value {
                Text(value).font(.system(size: 14.5)).foregroundStyle(Color(red: 0.53, green: 0.53, blue: 0.53))
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color(red: 0.67, green: 0.67, blue: 0.67))
            }
        }
        .padding(.horizontal, 14).frame(height: 50).contentShape(Rectangle())
    }
    private func sheetRow576(_ icon: String, _ title: String, value: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) { sheetRowLabel576(icon, title, value: value) }.buttonStyle(.plain)
    }

    /// 940 选中里还真实存在的部数（书被删/筛选变化后计数不虚报）
    private var batchExisting940: Int {
        library.books.reduce(0) { $0 + (selected576.contains($1.id) ? 1 : 0) }
    }
    private func showBatchMsg940(_ msg: String) {
        batchMsg940 = msg
        batchMsgSeq940 += 1
        let seq = batchMsgSeq940
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if seq == batchMsgSeq940 { withAnimation(.snappy) { batchMsg940 = nil } }
        }
    }

    /// 1.23.576 批量管理底栏：已选 N 部/全选/收藏/只移除/完成（真操作，删除二次确认）
    private var batchBar576: some View {
        HStack(spacing: 10) {
            Text(batchExisting940 == 0 ? "先选漫画，再操作" : "已选 \(batchExisting940) 部").font(Ink.caption.bold()).foregroundStyle(Ink.ink)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            Button(selected576.count == items.count && !items.isEmpty ? "取消全选" : "全选") {
                selected576 = selected576.count == items.count ? [] : Set(items.map(\.id))
            }
            .font(Ink.caption.bold()).foregroundStyle(Ink.ink).hit44(14)
            Button("收藏") {
                // 940 收藏给反馈并清选中：新收藏几部、原本已收藏几部说清
                let picked = library.books.filter { selected576.contains($0.id) }
                let fresh = picked.filter { !$0.favorite }
                for b in fresh { library.toggleFavorite(b) }
                withAnimation(.snappy) { selected576.removeAll() }
                showBatchMsg940(fresh.isEmpty
                    ? "选中的 \(picked.count) 部原本都已收藏"
                    : "已收藏 \(fresh.count) 部" + (picked.count > fresh.count ? "（\(picked.count - fresh.count) 部原本已收藏）" : ""))
            }
            .font(Ink.caption.bold()).foregroundStyle(Ink.ink)
            .disabled(selected576.isEmpty).opacity(selected576.isEmpty ? 0.45 : 1).hit44(14)
            Button("删除") { confirmBatchRemove576 = true }
                .font(Ink.caption.bold()).foregroundStyle(Ink.seal)
                .disabled(selected576.isEmpty).opacity(selected576.isEmpty ? 0.45 : 1).hit44(14)
            Button("完成") { withAnimation(.snappy) { managing576 = false; selected576.removeAll() } }
                .font(Ink.caption.bold()).foregroundStyle(.white)
                .padding(.horizontal, 14).frame(height: 34)
                .background(Capsule().fill(Ink.ink)).hit44(5)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background {
            Capsule().fill(Color.white.opacity(0.88))
            MangaSoftGlass533(shape: Capsule())
        }
        .overlay { Capsule().strokeBorder(Ink.ink.opacity(0.08), lineWidth: 0.8) }
        .padding(.horizontal, 16).padding(.bottom, 10)
    }
    private func batchCheck576(_ b: Book) -> some View {
        let on = selected576.contains(b.id)
        return Image(systemName: "checkmark").font(.system(size: 13, weight: .black))
            .foregroundStyle(on ? .white : .clear)
            .frame(width: 25, height: 25)
            .background { if on { Circle().fill(Ink.seal) } else { Circle().fill(Color.white.opacity(0.88)) } }
            .overlay { Circle().strokeBorder(on ? Ink.seal : Ink.ink.opacity(0.25), lineWidth: 1.2) }
            .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
    }
    private func toggleBatch576(_ b: Book) {
        withAnimation(.snappy) {
            if selected576.contains(b.id) { selected576.remove(b.id) } else { selected576.insert(b.id) }
        }
    }

    private var mangaHeader: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text("漫格").font(.system(size: 40, weight: .black)).foregroundStyle(Ink.ink)
                Text("MANGA").font(.system(size: 12, weight: .bold)).tracking(3).foregroundStyle(Ink.ink)
                    .padding(.leading, 45)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("用漫画，").font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.ink)
                Text("装下整个世界").font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.ink)
                if !library.books.isEmpty {
                    Text("共 \(library.books.count) 本").font(Ink.caption).foregroundStyle(Ink.muted)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 2)   // 575 上方加了返回钮行，原 24 收掉免页头下沉太多
    }

    private var searchBar: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
            TextField("搜索书名 / 作者", text: $query).tint(.textSelection833).foregroundStyle(Ink.ink)   // 940 与底栏搜索同口径
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.muted) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索")
                    .hit44(14)
            }
        }
        .padding(.horizontal, 13).frame(height: 38)
        .background { MangaSoftGlass533(shape: Capsule()) }
        .frame(maxWidth: Device.isPad ? 800 : .infinity)   // 978 主页/更多搜索条封顶800居中，手机不变
        .frame(maxWidth: .infinity)
    }

    // 1.23.469 大卡缩小：原竖大卡 232 宽 × 约 364 高占掉大半屏，底部话数/书名白字
    // 直接压在封面图上与封面自带文字重叠、亮封面看不清。改横卡：封面左（92×138）、
    // 文字全在封面右侧玻璃面上，整卡高约 162；书名两行缩字、话数页数一行缩字，不叠字。
    private func heroCard(_ b: Book) -> some View {
        NavigationLink(value: MYZZoom.route(b.id, "mhero")) {
            HStack(alignment: .center, spacing: 12) {
                Cover(book: b, radius: 12)
                    .frame(width: 92)
                    .bookZoomSource(MYZZoom.src(b.id, "mhero"), corner: 12)
                VStack(alignment: .leading, spacing: 6) {
                    if (b.tags?.first?.isEmpty == false) || b.favorite {
                        HStack(spacing: 6) {
                            if let t = b.tags?.first, !t.isEmpty { mangaChip(t) }
                            if b.favorite { mangaChip("收藏") }
                        }
                    }
                    Text(b.title).font(Ink.title).foregroundStyle(Ink.ink)
                        .lineLimit(2).minimumScaleFactor(0.8)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Text(b.isSingleChapter ? "\(b.pageCount) 页" : "\(b.chapters.count) 话 · \(b.pageCount) 页")
                        if let sc = b.score, sc > 0 { Text(String(format: "%.1f 分", sc)) }
                        if b.progress != nil {
                            Text("看到 \(Int(library.fraction(b) * 100))%").foregroundStyle(Ink.seal)
                        }
                    }
                    .font(Ink.caption.bold()).foregroundStyle(Ink.muted)
                    .lineLimit(1).minimumScaleFactor(0.75)
                    HStack(spacing: 10) {
                        Text(b.progress == nil ? "开始阅读" : "继续阅读")
                            .font(Ink.headline).foregroundStyle(Ink.ink)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity).frame(height: 36)
                            .background { MangaSoftGlass533(shape: Capsule()) }
                        Image(systemName: "play.fill").font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white).frame(width: 38, height: 38)
                            .background(Ink.ink, in: Circle())
                    }
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 20, style: .continuous)) }
            .frame(maxWidth: 560, alignment: .leading)   // iPad 不拉满宽，手机原宽不变
        }
        .buttonStyle(.plain)
        .mangaLongPress572 { openLongMenu(b) }
        .disabled(menuBook != nil)
    }

    private func mangaChip(_ t: String) -> some View {
        Text(t).font(Ink.tiny.bold()).foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Color.black.opacity(0.55), in: Capsule())
    }

    private func sectionHead(_ title: String, _ sub: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 14, weight: .bold)).foregroundStyle(Ink.ink)
                .frame(width: 30, height: 30)
                .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 10, style: .continuous)) }
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 18, weight: .bold)).foregroundStyle(Ink.ink)
                Text(sub).font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(Ink.muted)
            }
            Spacer(minLength: 0)
        }
    }

    /// 1.23.470 三区右上统一「更多」玻璃胶囊（同位置、同尺寸），点进各自新页面
    private func mangaMoreLink470<Destination: View>(_ destination: Destination) -> some View {
        NavigationLink { destination } label: {
            Text("更多").font(Ink.caption.bold()).foregroundStyle(Ink.ink)
                .padding(.horizontal, 12).frame(height: 30)
                .background { MangaSoftGlass533(shape: Capsule()) }
        }
        .buttonStyle(.plain).hit44(7)
    }

    /// 1.23.470 更多新页面顶栏：返回圆钮（580 同全页顶角设计），标题在下方区头
    /// 1.23.536 我的漫画页三点菜单从工具行上移到顶栏右上，与返回键同行平齐
    /// （580 同 40 圆钮设计，菜单内容不变）；继续阅读页无三点，不加
    private var moreTopBar470: some View {
        HStack {
            Button { dismiss470() } label: {
                MangaTopCircle580 { MangaTopBack580() }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回")
            .hit44(2)
            Spacer(minLength: 0)
            if mode470 == .myMangaMore { moreMenu }
        }
    }   // 626 位置由固定 overlay 给：安全区顶+6、左右16

    /// 1.23.471 继续阅读页照设计图（缩小档）：大标题+CONTINUE READING+全部·共N部在看，
    /// 筛选胶囊全部/在读/已读完（按真实进度，图中连载/完结无数据不做），排序行按上次阅读+
    /// 共N部·剩余约N页（真实剩余页，图中剩余分钟不做假），行卡：封面左（%角标+播放圆）、
    /// 书名/当前话/上次读到相对时间（lastReadAt 真实）/进度条/看到%+剩余页胶囊+继续读胶囊。
    /// 点进详情、长按收藏/删除同主页；zoom 源与主页分开。主页继续阅读一排双卡不变。
    private var contShown471: [Book] {
        readingItems.filter { b in
            switch contFilter471 {
            case 1: return library.fraction(b) < 1
            case 2: return b.pageCount > 0 && library.fraction(b) >= 1
            default: return true
            }
        }
    }

    private var continueMoreSection470: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text("继续阅读").font(.system(size: 32, weight: .black)).foregroundStyle(Ink.ink)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Text("CONTINUE READING").font(.system(size: 11, weight: .bold)).tracking(2).foregroundStyle(Ink.ink)
                Text("全部 · 共 \(readingItems.count) 部在看").font(Ink.caption).foregroundStyle(Ink.muted)
            }
            HStack(spacing: 8) {
                contChip471("全部", 0)
                contChip471("在读", 1)
                contChip471("已读完", 2)
                Spacer(minLength: 0)
            }
            HStack {
                HStack(spacing: 4) {
                    Image(systemName: "clock").font(Ink.tiny)
                    Text("按上次阅读排序").font(Ink.caption)
                }
                .foregroundStyle(Ink.muted)
                Spacer(minLength: 0)
                Text("\(contShown471.count) 部 · 剩余约 \(contShown471.reduce(0) { $0 + max($1.pageCount - library.readPages($1), 0) }) 页")
                    .font(Ink.caption).foregroundStyle(Ink.muted).lineLimit(1).minimumScaleFactor(0.8)
            }
            if contShown471.isEmpty {
                Text(readingItems.isEmpty ? "还没有继续阅读" : "这个筛选下还没有漫画").foregroundStyle(Ink.muted)
                    .frame(maxWidth: .infinity).padding(.top, 30)
            } else {
                LazyVStack(spacing: 10) {   // 940 懒加载
                    ForEach(contShown471) { b in continueRow471(b) }
                }
            }
            Text("今天也要看漫画！").font(Ink.caption.bold()).foregroundStyle(Ink.ink)
                .padding(.horizontal, 12).frame(height: 30)
                .background { MangaSoftGlass533(shape: Capsule()) }
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func contChip471(_ t: String, _ v: Int) -> some View {
        Button { withAnimation(.snappy) { contFilter471 = v } } label: {
            Text(t).font(Ink.caption.bold())
                .foregroundStyle(contFilter471 == v ? .white : Ink.ink)
                .padding(.horizontal, 14).frame(height: 30)
                .background {
                    if contFilter471 == v { Capsule().fill(Ink.ink) }
                    else { MangaSoftGlass533(shape: Capsule()) }
                }
        }
        .buttonStyle(.plain).hit44(7)
        .accessibilityAddTraits(contFilter471 == v ? .isSelected : [])
    }

    /// 上次读到相对时间（真实 lastReadAt；没有就不显示这一行）
    private func contAgo471(_ b: Book) -> String? {
        guard let d = b.lastReadAt else { return nil }
        let sec = max(Date().timeIntervalSince(d), 0)
        if sec < 3600 { return "上次读到 \(max(Int(sec / 60), 1)) 分钟前" }
        if sec < 86_400 { return "上次读到 \(Int(sec / 3600)) 小时前" }
        return "上次读到 \(Int(sec / 86_400)) 天前"
    }

    private func continueRow471(_ b: Book) -> some View {
        // 940 继续读直达阅读器（原先进详情再点继续，多绕一步）；详情从我的漫画/收藏进
        Button {
            reader940 = ReaderTarget940(bookID: b.id,
                                        chapter: b.progress?.chapter ?? 0,
                                        page: b.progress?.page ?? 0)
        } label: {
            HStack(alignment: .top, spacing: 11) {
                Cover(book: b, radius: 9).frame(width: 54)
                    .padding(3)
                    .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 12, style: .continuous)) }
                    .overlay(alignment: .topLeading) {
                        Text("\(Int(library.fraction(b) * 100))%").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Color.black.opacity(0.55), in: Capsule())
                            .padding(6)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "play.fill").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white).frame(width: 22, height: 22)
                            .background(Ink.ink.opacity(0.85), in: Circle())
                            .offset(x: -2, y: -2)
                    }
                VStack(alignment: .leading, spacing: 4) {
                    Text(b.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.ink)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    if let t = library.progressText(b), !t.isEmpty {
                        Text(t).font(Ink.caption).foregroundStyle(Ink.muted).lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    if let ago = contAgo471(b) {
                        Text(ago).font(Ink.tiny).foregroundStyle(Ink.muted).lineLimit(1)
                    }
                    HStack(spacing: 8) {
                        ProgressView(value: library.fraction(b)).tint(Ink.seal)
                        Text("\(library.readPages(b)) / \(b.pageCount) 页")
                            .font(Ink.tiny.monospacedDigit()).foregroundStyle(Ink.muted).lineLimit(1)
                    }
                    HStack(spacing: 8) {
                        Text("看到 \(Int(library.fraction(b) * 100))%")
                            .font(Ink.caption.bold()).foregroundStyle(Ink.seal)
                        Text("剩余 \(max(b.pageCount - library.readPages(b), 0)) 页")
                            .font(Ink.tiny).foregroundStyle(Ink.muted)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background { MangaSoftGlass533(shape: Capsule()) }
                        Spacer(minLength: 0)
                        HStack(spacing: 2) {
                            Text("继续读").font(Ink.caption.bold())
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                        }
                        .foregroundStyle(Ink.ink)
                        .padding(.horizontal, 10).frame(height: 26)
                        .background { MangaSoftGlass533(shape: Capsule()) }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.88))
                MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Ink.ink.opacity(0.08), lineWidth: 0.8) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .mangaLongPress572 { openLongMenu(b) }
        .disabled(menuBook != nil)
    }

    private var continueSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                sectionHead("继续阅读", "MY MANGA · CONTINUE READING", icon: "play.fill")
                mangaMoreLink470(ShelfView(mode470: .continueMore))
            }
            let cols442 = MangaGridLayout.count(width: shelfWidth442, regular: hSize442 == .regular, phone: 2, target: 270, spacing: 12)
            let shown = Array(readingItems.prefix(cols442))
            LazyVGrid(columns: MangaGridLayout.columns(width: shelfWidth442, regular: hSize442 == .regular, phone: 2, target: 270, spacing: 12), spacing: 12) {
                ForEach(shown) { b in continueMiniCard(b) }
            }
        }
    }

    private func continueMiniCard(_ b: Book, srcTag470: String = "mcont") -> some View {
        // 940 继续读直达阅读器
        Button {
            reader940 = ReaderTarget940(bookID: b.id,
                                        chapter: b.progress?.chapter ?? 0,
                                        page: b.progress?.page ?? 0)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Cover(book: b, radius: 8).frame(width: 46)
                VStack(alignment: .leading, spacing: 4) {
                    Text(b.title).font(Ink.headline).foregroundStyle(Ink.ink).lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(library.progressText(b) ?? "").font(Ink.caption).foregroundStyle(Ink.muted).lineLimit(1)
                    Text("看到 \(Int(library.fraction(b) * 100))%")
                        .font(Ink.caption.bold()).foregroundStyle(Ink.seal)
                    ProgressView(value: library.fraction(b)).tint(Ink.seal)
                    Text("剩 \(max(b.pageCount - library.readPages(b), 0)) 页")
                        .font(Ink.tiny).foregroundStyle(Ink.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 16, style: .continuous)) }
        }
        .buttonStyle(.plain)
        .mangaLongPress572 { openLongMenu(b) }
        .disabled(menuBook != nil)
    }

    // 1.23.435 我的收藏照定版图：继续阅读下面、我的漫画上面；书签心号区头 +
    // MY COLLECTION，四列一排封面（盖玻璃框、右上心号、左下评分有才显示），
    // 标签/话数页数真实数据，不写连载/完结假状态。
    // 1.23.436 右上「更多」进独立收藏页（MangaFavoritesView），不再原地展开。
    private var favoriteSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                sectionHead("我的收藏", "MY COLLECTION", icon: "bookmark.fill")
                mangaMoreLink470(MangaFavoritesView())
            }
            if favoriteItems.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "heart").font(.system(size: 16, weight: .semibold)).foregroundStyle(Ink.seal)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("还没有收藏").font(Ink.headline).foregroundStyle(Ink.ink)
                        Text("长按漫画，或在详情页点心号收藏").font(Ink.caption).foregroundStyle(Ink.muted)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .background {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.88))
                    MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Ink.ink.opacity(0.08), lineWidth: 0.8) }
            } else {
                let cols442 = MangaGridLayout.count(width: shelfWidth442, regular: hSize442 == .regular, phone: 5, target: 112, spacing: 10)
                let shown = Array(favoriteItems.prefix(cols442))
                LazyVGrid(columns: MangaGridLayout.columns(width: shelfWidth442, regular: hSize442 == .regular, phone: 5, target: 112, spacing: 10), spacing: 14) {
                    ForEach(shown) { b in favoriteCell(b) }
                }
            }
        }
    }

    private func favoriteCell(_ b: Book) -> some View {
        NavigationLink(value: MYZZoom.route(b.id, "mfav")) {
            VStack(alignment: .leading, spacing: 5) {
                Cover(book: b, radius: 10, progress: library.fraction(b))
                    .bookZoomSource(MYZZoom.src(b.id, "mfav"), corner: 10)
                    .padding(4)
                    .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 13, style: .continuous)) }
                    .overlay(alignment: .topTrailing) { MangaCountBadge473(book: b) }
                    .overlay(alignment: .topTrailing) {
                        // 1.23.473 右上角让给话数角标，心号下移一格仍在右上
                        Image(systemName: "heart.fill").font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Ink.seal)
                            .frame(width: 22, height: 22)
                            .background { MangaSoftGlass533(shape: Circle()) }
                            .offset(x: 4, y: 26)
                    }
                    .overlay(alignment: .bottomLeading) {
                        if let sc = b.score, sc > 0 {
                            HStack(spacing: 2) {
                                Text(String(format: "%.1f", sc))
                                Image(systemName: "star.fill")
                            }
                            .font(Ink.tiny.bold()).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.black.opacity(0.55), in: Capsule())
                            .padding(7)
                        }
                    }
                Text(b.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.ink).lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(favoriteSub(b)).font(Ink.tiny).foregroundStyle(Ink.muted).lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .buttonStyle(.plain)
        .mangaLongPress572 { openLongMenu(b) }
        .disabled(menuBook != nil)
    }

    /// 收藏格副行：第一个标签，没有标签显示作者，都没有留空行保对齐
    /// （1.23.473 话数改封面右上角角标，副行不再带话数）
    private func favoriteSub(_ b: Book) -> String {
        if let t = b.tags?.first, !t.isEmpty { return t }
        return b.author ?? " "
    }

    // 1.23.434 我的漫画全部书架照定版图：背景分镜网点不变，无搜索/底部菜单；
    // 区头「我的漫画 / 全部漫画书架」+ 共N本，右上网格标识旁加竖排标，点按切换排列
    // （沿用 shelfList 持久化）；网格三列封面盖玻璃框，竖排液态玻璃行。功能不变。
    /// 1.23.470 主页只显示一排（网格一排 / 竖排一行），右上「更多」进我的漫画新页面看全部；
    /// 新页面 full470=true 显示全部，网格/竖排、排序、筛选、搜索、导入同主页。
    private func myMangaSection(full470: Bool) -> some View {
        let shown485 = full470 ? items : homeMangaItems485
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "bolt.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(Ink.ink)
                    .frame(width: 35, height: 35)
                    .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 11, style: .continuous)) }
                Text("我的漫画").font(.system(size: 22, weight: .bold)).foregroundStyle(Ink.ink)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Text("/ 全部漫画书架").font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.ink)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if !full470 {
                    mangaMoreLink470(ShelfView(mode470: .myMangaMore, initialTab470: tab,
                                               initialQuery470: query, initialShowSearch470: showSearch))
                }
            }
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MY MANGA").font(.system(size: 10, weight: .bold)).tracking(1.5).foregroundStyle(Ink.ink)
                    // 1.23.485 计数说真话：搜索/筛选时不再写全部收录
                    Text("共 \(shown485.count) 本 · \(!full470 ? "全部收录" : (!query.trimmingCharacters(in: .whitespaces).isEmpty ? "搜索结果" : (tab == 0 ? "全部收录" : tabs[tab])))")
                        .font(Ink.caption).foregroundStyle(Ink.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                // 1.23.483 主页我的漫画去掉网格/竖排切换、排序、更多三点（用户指截图这几个）；
                // 更多页（full470）保留网格/竖排+排序靠右，导入/搜索/筛选/排序/排列功能不丢；
                // 1.23.536 三点菜单上移顶栏与返回键平齐（见 moreTopBar470），工具行不留空洞
                if full470 {
                    layoutToggle
                    sortMenu
                }
            }
            if shown485.isEmpty {
                // 940 空状态说清原因：隐藏已读完时明说并给出口，不装书架是空的
                VStack(spacing: 8) {
                    Text(full470 && !query.isEmpty ? "没有找到「\(query)」"
                         : (hideFinished576 && !library.books.isEmpty
                            ? "已读完的漫画已隐藏（共 \(library.books.count) 本）"
                            : "这里还没有书"))
                        .foregroundStyle(Ink.muted)
                        .multilineTextAlignment(.center)
                    if hideFinished576, !library.books.isEmpty, query.isEmpty {
                        Button("显示已读完的漫画") {
                            withAnimation(.snappy) { hideFinished576 = false }
                        }
                        .font(Ink.caption.bold()).foregroundStyle(Ink.seal).hit44(14)
                    }
                }
                .frame(maxWidth: .infinity).padding(.top, 30)
            } else if listLayout {
                // 940 主页三点选的显示方式当页生效（原主页恒网格，选了竖排没反应）
                list470(full470: full470)
            } else {
                let cols470 = MangaGridLayout.count(width: shelfWidth442, regular: hSize442 == .regular, phone: 4, target: 118, spacing: 10)
                LazyVGrid(columns: MangaGridLayout.columns(width: shelfWidth442, regular: hSize442 == .regular, phone: 4, target: 118, spacing: 10), spacing: 15) {
                    ForEach(full470 ? shown485 : Array(shown485.prefix(cols470))) { b in
                        if full470 && managing576 {
                            Button { toggleBatch576(b) } label: {
                                mangaGridLabel488(b, srcTag470: "mshelfpage", zoom488: false)
                                    .overlay(alignment: .topTrailing) { batchCheck576(b).offset(x: -4, y: 4) }
                                    .overlay { if selected576.contains(b.id) {
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .strokeBorder(Ink.seal, lineWidth: 2) } }
                            }
                            .buttonStyle(.plain)
                        } else {
                            mangaGridCell(b, srcTag470: full470 ? "mshelfpage" : "mshelf", direct488: full470)
                        }
                    }
                }
            }
            Text("今天也要看漫画！").font(Ink.caption.bold()).foregroundStyle(Ink.ink)
                .padding(.horizontal, 12).frame(height: 30)
                .background { MangaSoftGlass533(shape: Capsule()) }
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    /// 右上网格 / 竖排双标识：点哪个切哪个，选中黑胶囊白图标；583 与顶角钮同高40、同皮肤
    private var layoutToggle: some View {
        HStack(spacing: 2) {
            layoutButton(icon: "square.grid.2x2.fill", label: "网格排列", active: !listLayout) { listLayout = false }
            layoutButton(icon: "list.bullet", label: "竖排排列", active: listLayout) { listLayout = true }
        }
        .padding(3)
        .mangaTopCapsule580()
    }

    private func layoutButton(icon: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy) { action() } } label: {
            Image(systemName: icon).font(.system(size: 14, weight: .bold))
                .foregroundStyle(active ? .white : Ink.ink)
                .frame(width: 36, height: 34)
                .background { if active { Capsule().fill(Ink.ink) } }
        }
        .buttonStyle(.plain).hit44(5)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var sortMenu: some View {
        Menu {
            Picker("排序", selection: $sort) { ForEach(ShelfSort.allCases) { Text($0.rawValue).tag($0) } }
        } label: {
            HStack(spacing: 4) {
                Text(sort.rawValue).font(Ink.caption.bold()).foregroundStyle(Ink.ink).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.muted)
            }
            .padding(.horizontal, 14).frame(height: 40)
            .mangaTopCapsule580()
        }
        .accessibilityLabel("排序").hit44(2)
    }

    /// 1.23.488 更多页网格格子 direct488=true：直接 NavigationLink 推详情、不走 value
    /// 路由、不登记 zoom 源。主页格子（栈根实例、destination 就注册在本层）真机正常，
    /// 保留 value+zoom；更多页是同类型 ShelfView 递归推入的第二实例，value 查表在
    /// 486 单份注册下仍推错页（真机证伪），直接推页不查表、确定性最高。长按菜单两边保留。
    @ViewBuilder
    private func mangaGridCell(_ b: Book, srcTag470: String = "mshelf", direct488: Bool = false) -> some View {
        if direct488 {
            NavigationLink { BookDetailView(bookID: b.id) } label: { mangaGridLabel488(b, srcTag470: srcTag470, zoom488: false) }
                .buttonStyle(.plain)
                .mangaLongPress572 { openLongMenu(b) }
                .disabled(menuBook != nil)
        } else {
            NavigationLink(value: MYZZoom.route(b.id, srcTag470)) { mangaGridLabel488(b, srcTag470: srcTag470, zoom488: true) }
                .buttonStyle(.plain)
                .mangaLongPress572 { openLongMenu(b) }
                .disabled(menuBook != nil)
        }
    }

    private func mangaGridLabel488(_ b: Book, srcTag470: String, zoom488: Bool) -> some View {
            VStack(alignment: .leading, spacing: 5) {
                // 封面盖略大一圈透明玻璃框：真 Glass.clear 在封面之下，不折射糊图
                Cover(book: b, radius: 10, progress: library.fraction(b))
                    .modifier(MangaGridZoom488(enabled: zoom488, src: MYZZoom.src(b.id, srcTag470)))
                    .padding(5)
                    .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 14, style: .continuous)) }
                    .overlay(alignment: .topTrailing) { MangaCountBadge473(book: b) }
                Text(b.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.ink).lineLimit(1)
                    .minimumScaleFactor(0.75)
                // 1.23.473 话数上封面右上角，下方只剩心号/评分一行定高，不再折行错位
                HStack(spacing: 4) {
                    if b.favorite {
                        Image(systemName: "heart.fill").font(Ink.tiny).foregroundStyle(Ink.seal)
                    }
                    if let sc = b.score, sc > 0 {
                        HStack(spacing: 2) {
                            Image(systemName: "star.fill")
                            Text(String(format: "%.1f", sc)).lineLimit(1)
                        }
                        .font(Ink.tiny.bold()).foregroundStyle(Color(red: 0.85, green: 0.55, blue: 0.10))
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: 16)
            }
    }

    private var moreMenu: some View {
        Menu {
            Button {
                withAnimation(.snappy) { showSearch.toggle(); if !showSearch { query = "" } }   // 940 关搜索清词
            } label: {
                Label(showSearch ? "收起搜索" : "搜索", systemImage: "magnifyingglass")
            }
            Picker("筛选", selection: $tab) {
                ForEach(tabs.indices, id: \.self) { i in Text(tabs[i]).tag(i) }
            }
            // 1.23.581 我的漫画三点菜单取消文件导入三项，导入走首页三点弹窗
        } label: {
            MangaTopCircle580 { MangaTopDots580() }
        }
        .accessibilityLabel("更多")
        .hit44(2)
    }

    /// 882 图片文件夹走 UIKit 原地打开选文件夹（同 iCloud 同步 882），
    /// Importer.make 内 startAccessing 读图拷贝；呈现失败明说
    private func pickComicFolder882() {
        // 884 同步选择器同修：空回调/呈现失败明说，用户取消静默，在途防重弹
        // 892 旧同步引擎删除后改走 FolderSync 选择器（UIKit 多选绕自签单选坑）
        FSyncFolderPicker890.shared.pick { result in
            switch result {
            case .success(let url):
                library.importItems940([url], source: "文件")
            case .failure(let error):
                // 895 取消静默，只真失败明说
                if let msg = error.errorDescription { importPickError881 = msg }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "books.vertical").font(.system(size: 38)).foregroundStyle(Ink.line)
            Text("书架空空的").font(Ink.title).foregroundStyle(Ink.ink)
            Text("ZIP / CBZ · RAR / CBR · EPUB · PDF · 图片文件夹").font(Ink.caption).foregroundStyle(Ink.muted)
            VStack(spacing: 10) {
                importButton("从「文件」导入", "doc", filled: true) { picker = .files }
                importButton("导入图片文件夹", "folder") { pickComicFolder882() }
                NavigationLink { WebDAVServersView() } label: {
                    Label("从 WebDAV 导入", systemImage: "externaldrive.connected.to.line.below").font(Ink.headline)
                        .foregroundStyle(Ink.ink)
                        .frame(maxWidth: 252, minHeight: 44)
                        .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 14, style: .continuous)) }
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 6)
            Text("也可以在其他 App 里分享到本 App，或把文件放进「文件 › 我的 \(Device.isPad ? "iPad" : "iPhone") › 漫画」，打开时自动导入。")   // 927 iPad 文案不写 iPhone
                .font(Ink.caption).foregroundStyle(Ink.muted).multilineTextAlignment(.center).padding(.top, 4)
        }
        .frame(maxWidth: Device.isPad ? 460 : .infinity).frame(maxWidth: .infinity).padding(.top, 38).padding(.horizontal, 12)   // 927 iPad 空状态内容封顶460居中，导入钮不拉宽
    }

    private func importButton(_ t: String, _ icon: String, filled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(t, systemImage: icon).font(Ink.headline)
                .foregroundStyle(filled ? .white : Ink.ink)
                .frame(maxWidth: 252, minHeight: 44)
                .background { if filled { RoundedRectangle(cornerRadius: 14).fill(Ink.seal) } }
                .background { if !filled { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 14, style: .continuous)) } }
        }
        .buttonStyle(.plain)
    }

    // 竖排视图（434 照定版图）：液态玻璃行卡，白纸底衬 + 真 Glass.clear 在内容之下 + 细墨描边，
    // 小封面盖玻璃框、话数/页数胶囊、进度、评分（有才显示）
    private func list470(full470: Bool) -> some View {
        LazyVStack(spacing: 10) {   // 940 竖排懒加载
            ForEach(full470 ? items : Array(items.prefix(1))) { b in
                // 1.23.488 更多页竖排同网格：直接推详情；主页竖排保留 value+zoom（见 mangaGridCell 注释）
                if full470 && managing576 {
                    Button { toggleBatch576(b) } label: {
                        listLabel488(b, full470: true)
                            .overlay(alignment: .topTrailing) { batchCheck576(b).padding(8) }
                    }
                    .buttonStyle(.plain)
                } else if full470 {
                    NavigationLink { BookDetailView(bookID: b.id) } label: { listLabel488(b, full470: true) }
                        .buttonStyle(.plain)
                        .mangaLongPress572 { openLongMenu(b) }
                        .disabled(menuBook != nil)
                } else {
                    NavigationLink(value: MYZZoom.route(b.id, "mlist")) { listLabel488(b, full470: false) }
                        .buttonStyle(.plain)
                        .mangaLongPress572 { openLongMenu(b) }
                        .disabled(menuBook != nil)
                }
            }
        }
    }

    private func listLabel488(_ b: Book, full470: Bool) -> some View {
                    HStack(spacing: 12) {
                        Cover(book: b, radius: 8).frame(width: 46)
                            .modifier(MangaGridZoom488(enabled: !full470, src: MYZZoom.src(b.id, "mlist"), corner: 8))
                            .padding(3)
                            .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 11, style: .continuous)) }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text(b.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.ink)
                                    .lineLimit(1).minimumScaleFactor(0.8)
                                if b.favorite { Image(systemName: "heart.fill").font(Ink.tiny).foregroundStyle(Ink.seal) }
                            }
                            HStack(spacing: 8) {
                                Text(b.isSingleChapter ? "\(b.pageCount)页" : "\(b.chapters.count)话 · \(b.pageCount)页")
                                    .font(Ink.tiny).foregroundStyle(Ink.muted)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Ink.ink.opacity(0.06), in: Capsule())
                                if b.progress != nil {
                                    ProgressView(value: library.fraction(b)).tint(Ink.seal)
                                        .frame(maxWidth: 90)
                                    Text("\(Int(library.fraction(b) * 100))%")
                                        .font(Ink.tiny.monospacedDigit()).foregroundStyle(Ink.seal)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                        if let sc = b.score, sc > 0 {
                            HStack(spacing: 2) {
                                Image(systemName: "star.fill")
                                Text(String(format: "%.1f", sc))
                            }
                            .font(Ink.caption.bold()).foregroundStyle(Color(red: 0.85, green: 0.55, blue: 0.10))
                        }
                        Image(systemName: "chevron.right").font(Ink.caption.bold()).foregroundStyle(Ink.muted)
                    }
                    .padding(10)
                    .background {
                        RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.88))
                        MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Ink.ink.opacity(0.08), lineWidth: 0.8) }
                    .contentShape(Rectangle())
    }

    // 1.23.439 主页 / 我的漫画书架长按自绘菜单（定版图）：黑圆图标 + 标题/小字，
    // 无箭头、无查看详情；收藏原地收藏不跳收藏页，已收藏的不出现取消收藏（438）；
    // 删除展开两种：只在漫画页面移除 / 从源文件删除
    private func openLongMenu(_ b: Book) {
        guard menuBook?.id != b.id else { return }   // 572 onChanged 只开一次
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(.snappy(duration: 0.22)) { menuBook = b; menuDeleteOpen = false }
    }

    private func closeLongMenu() {
        withAnimation(.snappy(duration: 0.2)) { menuBook = nil; menuDeleteOpen = false }
    }

    /// 先收面板再弹确认，避免和面板动画抢呈现
    private func closeLongThen(_ action: @escaping () -> Void) {
        closeLongMenu()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { action() }   // 623 等 sheet 收完
    }

    @MainActor private func shelfLongMenu(_ b: Book) -> some View {
        VStack(spacing: 0) {
            if !b.favorite {
                shelfLongRow("bookmark", "收藏", "加入我的收藏") {
                    library.toggleFavorite(b)
                    closeLongMenu()
                }
                shelfLongDivider
            }
            shelfLongRow("trash", "删除", MYZBridge.isBridged(b.id) ? "只移除，或删源文件" : "只移除，或删 App 内副本", destructive: true) {
                withAnimation(.snappy(duration: 0.2)) { menuDeleteOpen.toggle() }
            }
            if menuDeleteOpen {
                shelfLongRow("eye.slash", "只在漫画页面移除", mangaRemoveSub940(b), compact: true) {
                    closeLongThen { removeAsk = b }
                }
                shelfLongRow("trash.slash", mangaDeleteSourceLabel940(b), mangaDeleteSourceSub940(b), destructive: true, compact: true) {
                    if MYZBridge.isBridged(b.id) {
                        closeLongMenu()
                        library.deleteSource(b)   // 940 确认在当前页弹（更多/继续页也弹），不退回主页
                    } else {
                        closeLongThen { sourceAsk = b }
                    }
                }
            }
        }
        .padding(.vertical, 6)
        // 623 底衬由系统 sheet presentationBackground 570 实色提供，不再自绘面板
    }

    private var shelfLongDivider: some View {
        Rectangle().fill(Ink.line.opacity(0.7)).frame(height: 0.6).padding(.leading, 70)
    }

    private func shelfLongRow(_ icon: String, _ title: String, _ sub: String,
                              destructive: Bool = false, compact: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: compact ? 14 : 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: compact ? 34 : 40, height: compact ? 34 : 40)
                    .background(Circle().fill(destructive ? Ink.seal : Ink.ink))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(destructive ? Ink.seal : Ink.ink).lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(sub).font(Ink.caption)
                        .foregroundStyle(destructive ? Ink.seal.opacity(0.75) : Ink.muted).lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.leading, compact ? 14 : 0)
            .frame(height: compact ? 52 : 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

}


// MARK: - 我的收藏页

// 1.23.436 我的收藏页面照定版图：分镜网点纸底（同主页），返回玻璃圆钮 +
// 右上网格/竖排双标识切换（不做三点），「我的收藏 MY COLLECTION」大标题 +
// 用心收藏慢慢看完，已收藏统计玻璃卡，真实标签筛选胶囊，排序行 + 共N部，
// 网格三列 / 竖排玻璃行；无搜索、无底部菜单。统计只用真实数据（部数/总页数/
// 在读/已读完按进度算），不写图中连载/完结/管理假功能；玻璃真 Glass.clear 在内容之下。
struct MangaFavoritesView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @AppStorage("shelfSort") private var sort: ShelfSort = .recent
    @AppStorage("favListLayout") private var listLayout = false
    @State private var tag: String?
    @State private var favState471 = 0   // 1.23.471 收藏筛选：0全部 1在读 2已读完（真实进度，图中连载/完结不做）
    @State private var deleting: Book?
    /// 1.23.437 管理多选：点「管理」出现圆选定，单选/多选后移出收藏
    @State private var managing = false
    @Environment(\.horizontalSizeClass) private var hSize442
    @State private var favWidth442: CGFloat = 0
    @State private var selected: Set<UUID> = []
    @State private var confirmRemove = false
    @State private var memo940 = MangaMemo940()   // 940 不每帧全量排序/统计

    private var all: [Book] {
        memo940.get("all", key: mangaFingerprint940(library.books) + "|\(sort.rawValue)") {
            library.sorted(library.favorited, by: sort)
        }
    }
    private var tags: [String] {
        memo940.get("tags", key: mangaFingerprint940(all)) {
            Array(Set(all.flatMap { $0.tags ?? [] }.filter { !$0.isEmpty })).sorted()
        }
    }
    private var shown: [Book] {
        memo940.get("shown", key: mangaFingerprint940(all) + "|\(favState471)|" + (tag ?? "")) {
            all.filter { b in
                let stateOK = favState471 == 0
                    || (favState471 == 1 && b.progress != nil && library.fraction(b) < 1)
                    || (favState471 == 2 && b.pageCount > 0 && library.fraction(b) >= 1)
                let tagOK = tag == nil || (b.tags ?? []).contains(tag!)
                return stateOK && tagOK
            }
        }
    }
    private var totalPages: Int {
        memo940.get("pages", key: mangaFingerprint940(all)) { all.reduce(0) { $0 + $1.pageCount } }
    }
    private var readingCount: Int {
        memo940.get("reading", key: mangaFingerprint940(all)) {
            all.filter { $0.progress != nil && library.fraction($0) < 1 }.count
        }
    }
    private var doneCount: Int {
        memo940.get("done", key: mangaFingerprint940(all)) {
            all.filter { $0.progress != nil && $0.pageCount > 0 && library.fraction($0) >= 1 }.count
        }
    }
    /// 940 选中里还真实存在的收藏部数
    private var selectedExisting940: Int {
        all.reduce(0) { $0 + (selected.contains($1.id) ? 1 : 0) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                // 978 收藏单列容器（页头/统计/筛选/排序/空态/竖排列表）封顶800居中；网格多列保留不封
                cap800978(header)
                cap800978(statsCard)
                cap800978(filterRow)
                cap800978(sortRow)
                if shown.isEmpty {
                    cap800978(emptyCard)
                } else if listLayout {
                    cap800978(favList)
                } else {
                    LazyVGrid(columns: MangaGridLayout.columns(width: favWidth442, regular: hSize442 == .regular, phone: 4, target: 118, spacing: 10), spacing: 15) {
                        ForEach(shown) { b in favGridCell(b) }
                    }
                }
                // 1.23.471 设计图底部整条玻璃条
                HStack(spacing: 8) {
                    Image(systemName: "heart.fill").font(Ink.caption).foregroundStyle(Ink.seal)
                    Text("今天也要看漫画！").font(Ink.caption.bold()).foregroundStyle(Ink.ink)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).frame(height: 38)
                .background {
                    Capsule().fill(Color.white.opacity(0.88))
                    MangaSoftGlass533(shape: Capsule())
                }
                .overlay { Capsule().strokeBorder(Ink.ink.opacity(0.08), lineWidth: 0.8) }
                .frame(maxWidth: Device.isPad ? 800 : .infinity)   // 978 底部玻璃条同单列封顶800居中
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 16).padding(.top, 59).padding(.bottom, 22)   // 626 固定顶钮底46+13间距
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                if abs(w - favWidth442) > 0.5 { favWidth442 = w }
            }
        }
        .overlay(alignment: .top) {   // 626 收藏顶钮固定安全区顶+6、左右16
            topBar.padding(.horizontal, 16).padding(.top, 6)
        }
        .background(MangaPaperBackground())
        .safeAreaInset(edge: .bottom) { if managing { manageBar } }
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: tags) { _, newTags in
            if let tag, !newTags.contains(tag) { self.tag = nil }
        }
        .confirmationDialog("删除「\(deleting?.title ?? "")」？",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("只在漫画页面移除") { if let b = deleting { withAnimation { library.removeOnly(b) } } }
            Button(mangaDeleteSourceLabel940(deleting), role: .destructive) {
                if let b = deleting {
                    withAnimation { library.deleteSource(b) }   // 940 确认在收藏页当前页弹，不退回主页
                }
            }
            Button("取消", role: .cancel) {}
        } message: { Text(mangaDeleteMessage940(deleting)) }
        .confirmationDialog("移出收藏 \(selectedExisting940) 部？", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("移出收藏", role: .destructive) { removeSelected() }
            Button("取消", role: .cancel) {}
        } message: { Text("只是取消收藏，漫画和阅读进度都还在书架里。") }
        .mangaDeleteDialogs940()   // 940 删源确认在收藏页弹
        .onChange(of: library.books.map(\.id)) { _, ids in
            selected.formIntersection(Set(ids))   // 940 选中只留还存在的书
        }
        .onAppear { MangaPopup579.shared.darkBar659 = false }   // 659 收藏纸面深字
    }

    /// 978 单列容器封顶800居中（iPad）；手机 infinity 不变
    private func cap800978<V: View>(_ v: V) -> some View {
        v.frame(maxWidth: Device.isPad ? 800 : .infinity).frame(maxWidth: .infinity)
    }

    private func toggleSelect(_ b: Book) {
        withAnimation(.snappy) {
            if selected.contains(b.id) { selected.remove(b.id) } else { selected.insert(b.id) }
        }
    }

    private func removeSelected() {
        let ids = selected
        withAnimation {
            for b in all where ids.contains(b.id) { library.toggleFavorite(b) }
            selected.removeAll()
            managing = false
        }
    }

    /// 底部已选玻璃条：已选 N 部 · 支持多选/单选 · 全选 · 移出收藏（照定版图）
    /// 446 窄屏自适应：单行固定项合计约 435pt，393 内容宽只有 361、375 更只有 343，
    /// 必然挤压文字。页宽不够时左侧「已选择 N 部 / 支持多选 / 单选」上下叠两行
    /// （红计数、全选、红色移出收藏与分镜纸玻璃胶囊全保留，字号不缩），
    /// 间距与内外边距各收 2pt；iPad / 横屏够宽时仍是原单行原样。
    /// favWidth442 是整页宽（未量到时退回窗口宽，分屏窄窗同样生效）。
    private var manageBar: some View {
        let pageW = favWidth442 > 0 ? favWidth442 : Device.windowSize.width
        let compact446 = pageW < 450
        return HStack(spacing: compact446 ? 8 : 10) {
            manageCountBadge
            if compact446 {
                VStack(alignment: .leading, spacing: 1) {
                    manageSelectedLabel
                    manageSupportLabel
                }
                .layoutPriority(1)
            } else {
                manageSelectedLabel
                manageSupportLabel
            }
            Spacer(minLength: 0)
            manageSelectAllButton
            manageRemoveButton
        }
        .padding(.horizontal, compact446 ? 12 : 14).padding(.vertical, 10)
        .background {
            Capsule().fill(Color.white.opacity(0.88))
            MangaSoftGlass533(shape: Capsule())
        }
        .overlay { Capsule().strokeBorder(Ink.ink.opacity(0.08), lineWidth: 0.8) }
        .padding(.horizontal, compact446 ? 14 : 16).padding(.bottom, 10)
        .frame(maxWidth: Device.isPad ? 800 : .infinity)   // 978 管理条封顶800居中，手机不变
        .frame(maxWidth: .infinity)
    }

    /// 红色计数圆（446：三位数时字可缩，不撑破圆）
    private var manageCountBadge: some View {
        Text("\(selectedExisting940)").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(width: 26, height: 26).background(Circle().fill(Ink.seal))
    }

    private var manageSelectedLabel: some View {
        Text(selectedExisting940 == 0 ? "先选漫画，再移出" : "已选择 \(selectedExisting940) 部").font(Ink.caption.bold()).foregroundStyle(Ink.ink)
            .lineLimit(1).minimumScaleFactor(0.8)
    }

    private var manageSupportLabel: some View {
        Text("支持多选 / 单选").font(Ink.tiny).foregroundStyle(Ink.muted)
            .lineLimit(1).minimumScaleFactor(0.75)
    }

    private var manageSelectAllButton: some View {
        Button {
            withAnimation(.snappy) {
                selected = selected.count == shown.count ? [] : Set(shown.map(\.id))
            }
        } label: {
            HStack(spacing: 4) {
                Text(selected.count == shown.count && !shown.isEmpty ? "取消全选" : "全选").font(Ink.caption.bold())
                    .lineLimit(1).minimumScaleFactor(0.8)
                Image(systemName: "checkmark.circle").font(Ink.caption.bold())
            }
            .foregroundStyle(Ink.ink)
        }
        .buttonStyle(.plain).hit44(14)
    }

    /// 红色移出收藏（446：layoutPriority 最高，极窄时先缩左侧文字、它不被挤）
    private var manageRemoveButton: some View {
        Button { confirmRemove = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "trash").font(.system(size: 13, weight: .bold))
                Text("移出收藏").font(.system(size: 14, weight: .bold))
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14).frame(height: 36)
            .background(Capsule().fill(Ink.seal))
            .opacity(selected.isEmpty ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .disabled(selected.isEmpty)
        .layoutPriority(2).hit44(4)
    }

    /// 圆选定：未选空心玻璃圆，选中红圆白勾（照定版图）
    private func selectCircle(_ b: Book) -> some View {
        let on = selected.contains(b.id)
        return Image(systemName: "checkmark").font(.system(size: 13, weight: .black))
            .foregroundStyle(on ? .white : .clear)
            .frame(width: 25, height: 25)
            .background {
                if on { Circle().fill(Ink.seal) }
                Color.clear.glass(in: Circle())
            }
            .overlay { Circle().strokeBorder(on ? Ink.seal : Ink.ink.opacity(0.25), lineWidth: 1.2) }
            .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                MangaTopCircle580 { MangaTopBack580() }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回")
            .hit44(2)
            Spacer(minLength: 0)
            layoutToggle
        }
    }   // 626 位置由固定 overlay 给：安全区顶+6、左右16

    /// 右上网格 / 竖排双标识：点哪个切哪个，选中黑胶囊白图标（同书架 434）
    private var layoutToggle: some View {
        HStack(spacing: 2) {
            layoutButton(icon: "square.grid.2x2.fill", label: "网格排列", active: !listLayout) { listLayout = false }
            layoutButton(icon: "list.bullet", label: "竖排排列", active: listLayout) { listLayout = true }
        }
        .padding(3)
        .mangaTopCapsule580()
    }

    private func layoutButton(icon: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy) { action() } } label: {
            Image(systemName: icon).font(.system(size: 14, weight: .bold))
                .foregroundStyle(active ? .white : Ink.ink)
                .frame(width: 36, height: 34)
                .background { if active { Capsule().fill(Ink.ink) } }
        }
        .buttonStyle(.plain).hit44(5)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text("我的收藏").font(.system(size: 32, weight: .black)).foregroundStyle(Ink.ink)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Text("MY COLLECTION").font(.system(size: 11, weight: .bold)).tracking(2).foregroundStyle(Ink.ink)
                    .padding(.leading, 39)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("用心收藏，").font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.ink)
                Text("慢慢看完。").font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.ink)
            }
            Spacer(minLength: 0)
        }
    }

    private var statsCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "heart.fill").font(.system(size: 16, weight: .bold)).foregroundStyle(Ink.seal)
                .frame(width: 38, height: 38)
                .background { MangaSoftGlass533(shape: Circle()) }
            VStack(alignment: .leading, spacing: 2) {
                Text("已收藏 \(all.count) 部").font(.system(size: 15, weight: .bold)).foregroundStyle(Ink.ink)
                Text("共 \(totalPages) 页").font(Ink.caption).foregroundStyle(Ink.muted)
            }
            Spacer(minLength: 0)
            Rectangle().fill(Ink.ink.opacity(0.12)).frame(width: 1, height: 31)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: "heart.fill").font(Ink.tiny)
                    Text("\(readingCount) 部在读").font(Ink.caption.bold())
                }
                HStack(spacing: 5) {
                    Image(systemName: "checkmark").font(Ink.tiny.bold())
                    Text("\(doneCount) 部已读完").font(Ink.caption.bold())
                }
            }
            .foregroundStyle(Ink.ink)
            if !all.isEmpty {
                Button {
                    withAnimation(.snappy) {
                        managing.toggle()
                        if !managing { selected.removeAll() }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: managing ? "checkmark" : "square.and.pencil").font(.system(size: 11, weight: .bold))
                        Text(managing ? "完成" : "管理").font(Ink.caption.bold())
                    }
                    .foregroundStyle(managing ? .white : Ink.ink)
                    .padding(.horizontal, 12).frame(height: 30)
                    .background {
                        if managing { Capsule().fill(Ink.ink) }
                        Color.clear.glass(in: Capsule(), interactive: true)
                    }
                }
                .buttonStyle(.plain).hit44(7)
            }
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Color.white.opacity(0.88))
            MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .overlay { RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Ink.ink.opacity(0.08), lineWidth: 0.8) }
    }

    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip("全部 \(all.count)", active: favState471 == 0 && tag == nil) { favState471 = 0; tag = nil }
                // 940 筛选胶囊再点一次取消（状态回全部、标签清掉）
                filterChip("在读 \(readingCount)", active: favState471 == 1) {
                    favState471 = favState471 == 1 ? 0 : 1
                }
                filterChip("已读完 \(doneCount)", active: favState471 == 2) {
                    favState471 = favState471 == 2 ? 0 : 2
                }
                ForEach(tags, id: \.self) { t in
                    filterChip(tag == t ? "\(t) ✕" : t, active: tag == t) {
                        tag = tag == t ? nil : t
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func filterChip(_ t: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy) { action() } } label: {
            Text(t).font(Ink.caption.bold())
                .foregroundStyle(active ? .white : Ink.ink)
                .padding(.horizontal, 14).frame(height: 30)
                .background {
                    if active { Capsule().fill(Ink.ink) }
                    Color.clear.glass(in: Capsule(), interactive: true)
                }
        }
        .buttonStyle(.plain).hit44(7)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var sortRow: some View {
        HStack {
            Menu {
                Picker("排序", selection: $sort) { ForEach(ShelfSort.allCases) { Text($0.rawValue).tag($0) } }
            } label: {
                HStack(spacing: 4) {
                    Text("按\(sort.rawValue)排序").font(Ink.caption).foregroundStyle(Ink.muted)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.muted)
                }
            }
            .accessibilityLabel("排序").hit44(14)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Text("共 \(shown.count) 部").font(Ink.caption).foregroundStyle(Ink.muted)
                Image(systemName: "heart").font(Ink.tiny).foregroundStyle(Ink.muted)
            }
        }
    }

    private var emptyCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "heart").font(.system(size: 16, weight: .semibold)).foregroundStyle(Ink.seal)
            VStack(alignment: .leading, spacing: 2) {
                Text(emptyNote940.title).font(Ink.headline).foregroundStyle(Ink.ink)
                Text(emptyNote940.sub).font(Ink.caption).foregroundStyle(Ink.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.88))
            MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Ink.ink.opacity(0.08), lineWidth: 0.8) }
    }

    /// 940 收藏空状态按当前筛选说清，不一律写「这个标签下」
    private var emptyNote940: (title: String, sub: String) {
        if all.isEmpty { return ("还没有收藏", "长按漫画，或在详情页点心号收藏") }
        let state = favState471 == 1 ? "在读" : (favState471 == 2 ? "已读完" : nil)
        switch (state, tag) {
        case let (s?, t?): return ("「\(t)」里没有\(s)的收藏", "换个筛选，或点已选胶囊取消")
        case let (s?, nil): return ("没有\(s)的收藏", "点「\(s)」胶囊可取消筛选")
        case let (nil, t?): return ("「\(t)」下还没有收藏", "点标签胶囊可取消筛选")
        case (nil, nil): return ("还没有收藏", "长按漫画，或在详情页点心号收藏")
        }
    }

    @ViewBuilder private func favGridCell(_ b: Book) -> some View {
        // D批：选择（管理）模式不挂长按菜单——「移出收藏」与底部管理条重复，
        // 同书架批量管理/影视多选/电台选择口径；退出管理后长按菜单照旧
        if managing {
            Button { toggleSelect(b) } label: { favGridLabel(b) }.buttonStyle(.plain)
        } else {
            NavigationLink(value: MYZZoom.route(b.id, "mfavpage")) { favGridLabel(b) }.buttonStyle(.plain)
                .contextMenu { favMenu(b) }
        }
    }

    private func favGridLabel(_ b: Book) -> some View {
            VStack(alignment: .leading, spacing: 5) {
                Cover(book: b, radius: 10, progress: library.fraction(b))
                    .bookZoomSource(MYZZoom.src(b.id, "mfavpage"), corner: 10)
                    .padding(5)
                    .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 14, style: .continuous)) }
                    .overlay(alignment: .topTrailing) { MangaCountBadge473(book: b) }
                    .overlay(alignment: .topTrailing) {
                        if !managing {
                            // 1.23.473 右上角让给话数角标，心号下移一格仍在右上
                            Image(systemName: "heart.fill").font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Ink.seal)
                                .frame(width: 24, height: 24)
                                .background { MangaSoftGlass533(shape: Circle()) }
                                .offset(x: 4, y: 26)
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        if managing { selectCircle(b).offset(x: -4, y: -4) }
                    }
                    .overlay {
                        if managing && selected.contains(b.id) {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Ink.seal.opacity(0.8), lineWidth: 1.6)
                        }
                    }
                Text(b.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.ink).lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(favSub(b)).font(Ink.tiny).foregroundStyle(Ink.muted).lineLimit(1)
                    .minimumScaleFactor(0.75)
                // 1.23.473 话数上封面右上角，下方只剩评分一行定高，不再折行错位
                HStack(spacing: 4) {
                    if let sc = b.score, sc > 0 {
                        HStack(spacing: 2) {
                            Text(String(format: "%.1f", sc)).lineLimit(1)
                            Image(systemName: "star.fill")
                        }
                        .font(Ink.tiny.bold()).foregroundStyle(Color(red: 0.85, green: 0.55, blue: 0.10))
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: 16)
            }
            .contentShape(Rectangle())
    }

    /// 收藏格副行：第一个标签，没有标签显示作者，都没有留空行保对齐
    private func favSub(_ b: Book) -> String {
        if let t = b.tags?.first, !t.isEmpty { return t }
        return b.author ?? " "
    }

    private var favList: some View {
        LazyVStack(spacing: 10) {   // 940 竖排懒加载
            ForEach(shown) { b in
                // D批：选择（管理）模式不挂长按菜单（同 favGridCell）
                if managing {
                    Button { toggleSelect(b) } label: { favListLabel(b) }.buttonStyle(.plain)
                } else {
                    NavigationLink(value: MYZZoom.route(b.id, "mfavlist")) { favListLabel(b) }.buttonStyle(.plain)
                        .contextMenu { favMenu(b) }
                }
            }
        }
    }

    private func favListLabel(_ b: Book) -> some View {
                    HStack(spacing: 12) {
                        if managing { selectCircle(b) }
                        Cover(book: b, radius: 8).frame(width: 46)
                            .bookZoomSource(MYZZoom.src(b.id, "mfavlist"), corner: 8)
                            .padding(3)
                            .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 11, style: .continuous)) }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text(b.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.ink)
                                    .lineLimit(1).minimumScaleFactor(0.8)
                                Image(systemName: "heart.fill").font(Ink.tiny).foregroundStyle(Ink.seal)
                            }
                            HStack(spacing: 8) {
                                Text(b.isSingleChapter ? "\(b.pageCount)页" : "\(b.chapters.count)话 · \(b.pageCount)页")
                                    .font(Ink.tiny).foregroundStyle(Ink.muted)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Ink.ink.opacity(0.06), in: Capsule())
                                if b.progress != nil {
                                    ProgressView(value: library.fraction(b)).tint(Ink.seal)
                                        .frame(maxWidth: 90)
                                    Text("\(Int(library.fraction(b) * 100))%")
                                        .font(Ink.tiny.monospacedDigit()).foregroundStyle(Ink.seal)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                        if let sc = b.score, sc > 0 {
                            HStack(spacing: 2) {
                                Image(systemName: "star.fill")
                                Text(String(format: "%.1f", sc))
                            }
                            .font(Ink.caption.bold()).foregroundStyle(Color(red: 0.85, green: 0.55, blue: 0.10))
                        }
                        Image(systemName: "chevron.right").font(Ink.caption.bold()).foregroundStyle(Ink.muted)
                    }
                    .padding(10)
                    .background {
                        RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.88))
                        MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Ink.ink.opacity(0.08), lineWidth: 0.8) }
                    .contentShape(Rectangle())
                    .overlay {
                        if managing && selected.contains(b.id) {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Ink.seal.opacity(0.8), lineWidth: 1.6)
                        }
                    }
    }

    /// 1.23.440 收藏页长按只留移出收藏 / 删除，无查看详情（点封面本身进详情）
    @ViewBuilder private func favMenu(_ b: Book) -> some View {
        Button { library.toggleFavorite(b) } label: {
            Label("移出收藏", systemImage: "heart.slash")
        }
        Button(role: .destructive) { deleting = b } label: { Label("删除", systemImage: "trash") }
    }
}

// MARK: - 详情

struct ReaderTarget: Identifiable { let id = UUID(); let chapter: Int; let page: Int }

struct BookDetailView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let bookID: UUID
    @State private var reading: ReaderTarget?
    @State private var ascending = true
    @State private var confirmDelete = false
    @State private var showMatch = false
    @State private var showEdit = false
    @State private var showPagePicker = false
    @State private var showVolumes = false
    /// 1.23.430 右上 ⋯ 自绘玻璃菜单（定版图），更换封面在面板里展开子项
    @State private var showMenu = false
    @State private var coverExpanded = false
    @State private var showPhotos = false
    @State private var photo: PhotosPickerItem?
    @State private var coverError933: String? = nil   // 933 相册换封面失败提示
    /// 1.23.270 标题区淡入（减弱动态效果时只淡入不位移）
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let book = library.book(bookID) {
                content(book)
            } else {
                // 940 书不存在明说（原静默 dismiss，像点了没反应）
                VStack(spacing: 14) {
                    Image(systemName: "books.vertical").font(.system(size: 38)).foregroundStyle(Ink.line)
                    Text("这本书已经不在书架里了").font(Ink.title).foregroundStyle(Ink.ink)
                    Text("可能刚被删除或移除，返回书架看看").font(Ink.caption).foregroundStyle(Ink.muted)
                    Button { dismiss() } label: {
                        Text("返回").font(Ink.headline).foregroundStyle(.white)
                            .padding(.horizontal, 22).frame(height: 42)
                            .background(Ink.ink, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(MangaPaperBackground())
                .toolbar(.hidden, for: .navigationBar)
            }
        }
        .mangaDeleteDialogs940()   // 940 删源确认在详情当前页弹
    }

    // 1.23.427 漫画详情照定版图：分镜网点纸底（同主页 MangaPaperBackground），
    // 封面盖略大玻璃框 + 书名作者数据胶囊，继续阅读玻璃大卡 + 心号收藏，
    // 作品简介 / 目录玻璃卡；无图中底部菜单，功能不变。玻璃真 Glass.clear 在内容之下。
    private func content(_ book: Book) -> some View {
        let progress = book.progress
        let chapters = ascending ? book.chapters : book.chapters.reversed()
        return ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                // 封面 + 信息
                HStack(alignment: .top, spacing: 14) {
                    Cover(book: book, radius: 14).frame(width: 120) // 533 封面120×180
                        .padding(6)
                        .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 19, style: .continuous)) }
                    VStack(alignment: .leading, spacing: 7) {
                        Text(Self.semanticTitle533(book.title)).font(.system(size: 25, weight: .black)).foregroundStyle(Ink.ink)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        if let a = book.author {
                            authorLine(a) // 533 作者去胶囊只留名字>
                        }
                        // 1.23.428 只显示集数和页数：评分/格式/来源/大小/收藏人数都不显示
                        HStack(spacing: 6) {
                            if !book.isSingleChapter { detailChip("book", "\(book.chapters.count)话") }
                            detailChip("doc.text", "\(book.pageCount)页")
                        }
                        // 533 标签+进度填右侧空白（简介卡不再单独占行）
                        if let tags = book.tags, !tags.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) { ForEach(tags, id: \.self) { TagChip(text: $0) } }
                            }
                        }
                        if progress != nil {
                            Text("看到 \(Int(library.fraction(book) * 100))% · 剩 \(max(book.pageCount - library.readPages(book), 0)) 页")
                                .font(Ink.caption.monospacedDigit())
                                .foregroundStyle(Color(red: 0.42, green: 0.42, blue: 0.42)) // #6b6b6b
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .staggerIn(shown, 0, reduceMotion)
                }
                .padding(.top, 48)

                // 继续阅读 + 心号收藏
                HStack(spacing: 12) {
                    Button {
                        reading = ReaderTarget(chapter: progress?.chapter ?? 0, page: progress?.page ?? 0)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "play.fill").font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white).frame(width: 40, height: 40)
                                .background(Ink.ink, in: Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(progress == nil ? "开始阅读" : "继续阅读")
                                    .font(.system(size: 17, weight: .bold)).foregroundStyle(Ink.ink)
                                Text(continueSubtitle(book, progress) ?? "共\(book.pageCount)页")
                                    .font(Ink.caption).foregroundStyle(Ink.muted).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(Ink.caption.bold()).foregroundStyle(Ink.muted)
                        }
                        .padding(.horizontal, 13).frame(height: 62)
                        .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 20, style: .continuous)) }
                    }
                    Button { withAnimation(.bouncy) { library.toggleFavorite(book) } } label: {
                        VStack(spacing: 3) {
                            Image(systemName: book.favorite ? "heart.fill" : "heart")
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(book.favorite ? Ink.seal : Ink.ink)
                            Text(book.favorite ? "已收藏" : "收藏").font(Ink.tiny).foregroundStyle(Ink.muted)
                        }
                        .frame(width: 62, height: 62)
                        .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 20, style: .continuous)) }
                    }
                    .sensoryFeedback(.impact(weight: .light), trigger: book.favorite)
                }
                .buttonStyle(.plain)

                if progress != nil {
                    HStack(spacing: 10) {
                        ProgressView(value: library.fraction(book)).tint(Ink.seal)
                        Text("看到 \(Int(library.fraction(book) * 100))% · 剩 \(max(book.pageCount - library.readPages(book), 0)) 页")
                            .font(Ink.caption.monospacedDigit()).foregroundStyle(Color(red: 0.42, green: 0.42, blue: 0.42)).fixedSize()
                    }
                    .padding(.top, -8)
                }

                // 作品简介
                VStack(alignment: .leading, spacing: 12) {
                    detailHead("作品简介", "SYNOPSIS")
                    SummaryBlock(book: book, matte533: true, hideTags533: true) { withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { showMatch = true } }
                }

                // 目录
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center) {
                        detailHead("目录", "EPISODES")
                        Text(book.isSingleChapter ? "全卷" : "全\(book.chapters.count)话")
                            .font(Ink.tiny.bold()).foregroundStyle(.white)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Ink.ink, in: Capsule())
                        Spacer(minLength: 0)
                        if book.chapters.count >= 20 {
                            // 533 话数<20隐藏选卷；1.23.429 卷多时方便选卷：进选卷页网格挑，不用在目录里一直滑
                            Button { showVolumes = true } label: {
                                Label("选卷", systemImage: "square.grid.3x3.fill").font(Ink.caption.bold()).foregroundStyle(Ink.ink)
                                    .padding(.horizontal, 12).frame(height: 30)
                                    .background { MangaSoftGlass533(shape: Capsule()) }
                            }
                            .buttonStyle(.plain).hit44(7)
                        }
                        if !book.isSingleChapter {
                            Button { withAnimation(.snappy) { ascending.toggle() } } label: {
                                Text(ascending ? "正序" : "倒序").font(Ink.caption.bold()).foregroundStyle(Ink.ink)
                                    .padding(.horizontal, 12).frame(height: 30)
                                    .background { MangaSoftGlass533(shape: Capsule()) }
                            }
                            .buttonStyle(.plain).hit44(7)
                        }
                    }
                    LazyVStack(spacing: 10) {   // 940 目录懒加载：不一次建全部话、不下载全部话
                        ForEach(chapters) { ch in
                            let current = progress?.chapter == ch.index
                            let done = (progress?.chapter ?? -1) > ch.index
                            Button { reading = ReaderTarget(chapter: ch.index, page: current ? (progress?.page ?? 0) : 0) } label: {
                                HStack(spacing: 12) {
                                    // 533 缩略图用该话首页内页，无页44序号方块
                                    if let first = ch.pages.first {
                                        PageThumb(page: PageItem(book: book.id, ref: first, pdf: book.pdfFile),
                                                  detailLazy940: true)   // 940 逐话按需，未下载不触发整话下载
                                            .frame(width: 44, height: 44)
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    } else {
                                        Text("\(ch.index + 1)").font(Ink.headline).foregroundStyle(Ink.muted)
                                            .frame(width: 44, height: 44)
                                            .background(Ink.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        let parts = Self.chapterParts(ch.title)
                                        Text(parts.sub.map { "\(parts.main) · \($0)" } ?? parts.main)
                                            .font(Ink.body.weight(current ? .bold : .semibold))
                                            .foregroundStyle(done ? Ink.muted : Ink.ink).lineLimit(1)
                                        // 533 标题下一行页数·进度，右侧只放继续
                                        // 940 百分比是本话进度（原拿整本书进度冒充本话）
                                        let chFrac940 = current ? chapterFraction940(book, ch, progress) : nil
                                        Text(current
                                             ? (chFrac940.map { "\(ch.pages.count) 页 · 本话看到 \(Int($0 * 100))%" }
                                                ?? "看到第 \(Self.isPlaceholder940(ch) ? max(progress?.page ?? 0, 0) + 1 : min(max(progress?.page ?? 0, 0) + 1, max(ch.pages.count, 1))) 页")
                                             : "\(ch.pages.count) 页")
                                            .font(Ink.caption).foregroundStyle(Color(red: 0.42, green: 0.42, blue: 0.42)).lineLimit(1)
                                        if let chFrac940 {
                                            ProgressView(value: chFrac940).tint(Ink.seal)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                    if current {
                                        Text("继续 ›").font(Ink.caption.bold()).foregroundStyle(Ink.ink)
                                            .padding(.horizontal, 10).frame(height: 26)
                                            .background { MangaSoftGlass533(shape: Capsule()) }
                                    } else if done {
                                        Image(systemName: "checkmark").font(Ink.tiny.bold()).foregroundStyle(Ink.muted)
                                    }
                                }
                                .frame(minHeight: 64)
                                .padding(10)
                                .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 16, style: .continuous)) }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text("今天也要看漫画！").font(Ink.caption.bold()).foregroundStyle(Ink.ink)
                        .padding(.horizontal, 12).frame(height: 30)
                        .background { MangaSoftGlass533(shape: Capsule()) }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 100) // 533 列表底100不被Tab压
            .frame(maxWidth: Device.isPad ? 800 : .infinity)   // 978 漫画详情单列封顶800居中，手机不变
            .frame(maxWidth: .infinity)
        }
        .background(MangaDetailBackground533())
        // 669 顶部磨砂渐隐删除，纸面背景透到顶
        .navigationBarBackButtonHidden()
        // 1.23.262：返回 / ⋯ 不再放系统 toolbar（iOS 26 会给 toolbar 按钮自动套一层玻璃，再加自绘圆底就成了双层圈），
        // 改成浮在页面顶部的单层圆按钮，安全区内；580 换全页顶角统一设计 MangaTopCircle580
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .top) {
            HStack {
                Button { dismiss() } label: {
                    MangaTopCircle580 { MangaTopBack580() }
                }
                .buttonStyle(.plain)
                .hit44(2)
                .accessibilityLabel("返回")
                Spacer()
                // 1.23.430 右上 ⋯ 改自绘面板（定版图，同详情分镜纸风格），不再用系统 Menu；580 钮面换顶角统一设计
                Button {
                    withAnimation(.snappy(duration: 0.22)) { showMenu.toggle(); if !showMenu { coverExpanded = false } }
                } label: {
                    MangaTopCircle580 { MangaTopDots580() }
                }
                .buttonStyle(.plain)
                .hit44(2)
                .accessibilityLabel("更多操作")
            }
            .padding(.horizontal, 16).padding(.top, 6)   // 626 安全区顶+6、左右16
        }
        // 1.23.430 菜单面板：宽度按屏宽封顶、左右各留 16，贴右上 ⋯ 下方，绝不出边
        // 623 详情三点菜单改底部系统 sheet .fit（原右上锚定面板退役）
        .overlay {
            if showMenu {
                SystemSheet623(size: .fit, background: MangaBg570.color,
                               onClose: { closeMenu() }) {
                    detailMenu(book).padding(.horizontal, 8).padding(.top, 18).padding(.bottom, 16)
                }
            }
        }
        // 619 自绘底部弹窗 overlay（原系统 sheet 大灰底占满屏），贴底滑入只暗幕+卡
        .overlay {
            if showMatch {
                MatchView(book: book) {
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { showMatch = false }
                }
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: showMatch)
        .sheet(isPresented: $showEdit) { MYZEditInfoView(book: book).sheetSize623(.large) }
        .sheet(isPresented: $showPagePicker) { PagePickerView(book: book).sheetSize623(.fixed) } // 608 无档位短列表补三分之一可上拉
        .sheet(isPresented: $showVolumes) {
            MangaVolumePickerView(book: book) { ch in
                showVolumes = false
                // 先关选卷页再开阅读器，避免 sheet 与 fullScreenCover 抢着弹
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    reading = ReaderTarget(chapter: ch, page: progress?.chapter == ch ? (progress?.page ?? 0) : 0)
                }
            }.sheetSize623(.fixed)   // 623 固定62%可上拉large   // 608 无档位短列表补三分之一可上拉
        }
        .photosPicker(isPresented: $showPhotos, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                    switch await library.setCover(img, for: book.id) {
                    case .ok: break
                    case .failed: coverError933 = "封面保存失败，请换一张照片重试"
                    case .bookGone: coverError933 = "这本书已经不在书架里了（可能刚被删除），封面没有换上"
                    }
                } else {
                    coverError933 = "无法读取这张照片，请换一张重试"
                }
                photo = nil
            }
        }
        .alert("更换封面失败", isPresented: Binding(
            get: { coverError933 != nil }, set: { if !$0 { coverError933 = nil } })) {
            Button("好") { coverError933 = nil }
        } message: { Text(coverError933 ?? "") }
        .confirmationDialog("删除「\(book.title)」？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("只在漫画页面移除") { library.removeOnly(book); dismiss() }
            Button(mangaDeleteSourceLabel940(book), role: .destructive) { library.deleteSource(book) }   // 940 确认在详情当前页弹，删完本页明说书已不存在
            Button("取消", role: .cancel) {}
        } message: { Text(mangaDeleteMessage940(book)) }
        .fullScreenCover(item: $reading) { t in
            ReaderView(book: book, chapterIndex: t.chapter, startPage: t.page)
        }
        // 1.23.487 作者页走 value 链接 + 栈根 MYZPersonRoute 单份注册，本页不注册 destination
        .onAppear { if !shown { shown = true }; MangaPopup579.shared.darkBar659 = false }   // 659 详情纸面深字（作者页推入也切回）
        // 579 详情三点自绘菜单同理：打开藏根底栏，暗幕盖满；关/离页恢复
        // （联网匹配 619 自绘 overlay 贴底栏上方、编辑走系统 sheet，不用藏）
        .onChange(of: showMenu) { _, open in MangaPopup579.shared.bottomBarHidden = open }
        .onDisappear { MangaPopup579.shared.bottomBarHidden = false }
    }

    // 1.23.430 右上菜单面板（定版图）：玻璃圆角面板，图标玻璃小方块 + 标题/小字 + 箭头，
    // 删除红字；更换封面在面板里展开「从书里选一页 / 从相册选」；1.23.433 去重命名，书名在编辑信息里改
    @MainActor private func detailMenu(_ book: Book) -> some View {
        VStack(spacing: 0) {
            detailMenuRow("sparkle.magnifyingglass", book.bangumiID == nil ? "联网匹配" : "重新匹配",
                          "智能识别作品信息") { closeThen { withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { showMatch = true } } }
            menuDivider
            detailMenuRow("square.and.pencil", "编辑", "修改书名、作者、简介与标签") { closeThen { showEdit = true } }
            menuDivider
            detailMenuRow("photo.on.rectangle", "更换封面", "从本地或图库选择",
                          chevron: coverExpanded ? "chevron.down" : "chevron.right") {
                withAnimation(.snappy(duration: 0.2)) { coverExpanded.toggle() }
            }
            if coverExpanded {
                detailMenuRow("book.pages", "从书里选一页", nil, compact: true, chevron: nil) { closeThen { showPagePicker = true } }
                detailMenuRow("photo", "从相册选", nil, compact: true, chevron: nil) { closeThen { showPhotos = true } }
            }
            menuDivider
            detailMenuRow("trash", "删除", MYZBridge.isBridged(book.id) ? "只移除，或删源文件" : "只移除，或删 App 内副本", destructive: true) {
                closeThen { confirmDelete = true }
            }
        }
        .padding(.vertical, 6)
        // 623 底衬由系统 sheet presentationBackground 570 实色提供，不再自绘面板
    }

    private var menuDivider: some View {
        Rectangle().fill(Ink.line.opacity(0.7)).frame(height: 0.6).padding(.leading, 58)
    }

    private func detailMenuRow(_ icon: String, _ title: String, _ sub: String?,
                               destructive: Bool = false, compact: Bool = false,
                               chevron: String? = "chevron.right",
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: compact ? 14 : 16, weight: .medium))
                    .foregroundStyle(destructive ? Ink.seal : Ink.ink)
                    .frame(width: compact ? 29 : 34, height: compact ? 29 : 34)
                    .background {
                        if destructive {
                            RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Ink.seal.opacity(0.12))
                        } else {
                            // 582 图标小方块同去折射：实色浅底
                            RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.88))
                        }
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(Ink.headline)
                        .foregroundStyle(destructive ? Ink.seal : Ink.ink).lineLimit(1)
                    if let sub {
                        Text(sub).font(Ink.caption)
                            .foregroundStyle(destructive ? Ink.seal.opacity(0.75) : Ink.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if let chevron {
                    Image(systemName: chevron).font(Ink.tiny.bold()).foregroundStyle(Ink.muted)
                }
            }
            .padding(.horizontal, 14)
            .padding(.leading, compact ? 14 : 0)
            .frame(height: compact ? 42 : 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).hit44(compact ? 1 : 0)
    }

    private func closeMenu() {
        withAnimation(.snappy(duration: 0.2)) { showMenu = false; coverExpanded = false }
    }

    /// 先收面板再弹 sheet / 弹窗，避免和面板动画抢呈现
    private func closeThen(_ action: @escaping () -> Void) {
        closeMenu()
        // 623 系统 sheet 收起约 0.35s，等收完再弹下一个呈现防抢
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { action() }
    }

    private func detailChip(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon).font(Ink.caption.bold()).foregroundStyle(Ink.ink)
            .padding(.horizontal, 9).frame(height: 28)
            .background { MangaSoftGlass533(shape: Capsule()) }
    }

    private func detailHead(_ title: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 19, weight: .bold)).foregroundStyle(Ink.ink)
            Text(sub).font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(Ink.muted)
        }
    }

    /// 533 书名语义两行：优先在分隔符/空格处断，其次中点附近，避免断词中间
    static func semanticTitle533(_ t: String) -> String {
        let title = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard title.count > 8 else { return title }
        let seps: Set<Character> = [" ", "·", "・", "：", ":", "-", "—", "／", "/", "｜", "|"]
        let mid = title.count / 2
        var best: Int? = nil
        for (i, c) in title.enumerated() where seps.contains(c) && i > 2 && i < title.count - 2 {
            if best == nil || abs(i - mid) < abs(best! - mid) { best = i }
        }
        if let i = best {
            let a = String(title.prefix(i)).trimmingCharacters(in: .whitespaces)
            let b = String(title.dropFirst(i + 1)).trimmingCharacters(in: .whitespaces)
            if !a.isEmpty && !b.isEmpty { return a + "\n" + b }
        }
        return String(title.prefix(mid)) + "\n" + String(title.dropFirst(mid))
    }

    // 1.23.428 章节标题拆主标题/小标题：「第42话 夜樱之下」「第42话·夜樱之下」拆开，
    // 「全卷」「Cover」这类没有小标题的整段作主标题，小标题为 nil 不显示
    static func chapterParts(_ title: String) -> (main: String, sub: String?) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return (title, nil) }
        let seps = CharacterSet(charactersIn: " ·・-–—:：、|/")
        if t.hasPrefix("第") {
            let units: Set<Character> = ["话", "集", "章", "回", "卷"]
            if let i = t.firstIndex(where: { units.contains($0) }),
               t.distance(from: t.startIndex, to: i) <= 10 {
                let main = String(t[...i])
                let rest = String(t[t.index(after: i)...]).trimmingCharacters(in: seps)
                return (main, rest.isEmpty ? nil : rest)
            }
        }
        // 「42话 夜樱之下」「Vol.2 · 夜樱之下」这类带分隔符的：左段短且含数字才拆
        if let i = t.firstIndex(where: { "·・:：—–|".contains($0) }) {
            let left = String(t[..<i]).trimmingCharacters(in: .whitespaces)
            let right = String(t[t.index(after: i)...]).trimmingCharacters(in: seps)
            if !left.isEmpty, left.count <= 12, left.contains(where: { $0.isNumber }), !right.isEmpty {
                return (left, right)
            }
        }
        return (t, nil)
    }

    /// 940 网盘话还没打开、页数未知（占位 1 页）
    private static func isPlaceholder940(_ ch: Chapter) -> Bool {
        guard let first = ch.pages.first, case .image(let rel) = first,
              rel.hasPrefix(MYZDrive.prefix), let t = MYZDrive.parse(rel) else { return false }
        return MYZDrive.resolved(t.h) == nil && ch.pages.count <= 1
    }

    /// 940 本话真实进度：网盘话还没打开、页数未知（占位 1 页）时返回 nil 不报假百分比
    private func chapterFraction940(_ book: Book, _ ch: Chapter, _ progress: ReadingProgress?) -> Double? {
        guard let p = progress, p.chapter == ch.index else { return nil }
        var total = ch.pages.count
        if let first = ch.pages.first, case .image(let rel) = first,
           rel.hasPrefix(MYZDrive.prefix), let t = MYZDrive.parse(rel) {
            guard let resolved = MYZDrive.resolved(t.h) else {
                return total > 1 ? Double(min(p.page + 1, total)) / Double(total) : nil
            }
            total = resolved.count
        }
        guard total > 0 else { return nil }
        return min(1, Double(min(p.page + 1, total)) / Double(total))
    }

    // 继续阅读副题：集数 + 小标题（有才拼），单卷照旧显示页码
    private func continueSubtitle(_ book: Book, _ progress: ReadingProgress?) -> String? {
        guard let p = progress else { return nil }
        if book.isSingleChapter {
            // 940 页码钳制：网盘占位 1 页时不报「第51/1页」，只报真页码；真页数已知才钳到总页数
            if let ch = book.chapters.first, Self.isPlaceholder940(ch) { return "第\(max(p.page, 0) + 1)页" }
            return "第\(min(max(p.page, 0) + 1, max(book.pageCount, 1)))页 / \(book.pageCount)页"
        }
        guard let ch = book.chapters.first(where: { $0.index == p.chapter }) else {
            return "第\(p.chapter + 1)话"
        }
        let parts = Self.chapterParts(ch.title)
        return parts.sub.map { "\(parts.main) · \($0)" } ?? parts.main
    }

    // 1.23.270 作者：原位置的作者文字改为可点，后面一个小箭头；拆不出人名时照旧纯文字；多人合著点了弹菜单选人
    @ViewBuilder private func authorLine(_ a: String) -> some View {
        let names = MYZPeople.names(a)
        if names.isEmpty {
            Text(a).font(Ink.sub).foregroundStyle(Ink.muted).lineLimit(1)
        } else if names.count == 1 {
            NavigationLink(value: MYZPersonRoute(name: names[0])) { authorLabel(a) }
                .buttonStyle(.plain).hit44(13)
        } else {
            Menu {
                ForEach(names, id: \.self) { n in
                    NavigationLink(n, value: MYZPersonRoute(name: n))
                }
            } label: { authorLabel(a) }
            .menuStyle(.button)
            .buttonStyle(.plain).hit44(13)
        }
    }

    private func authorLabel(_ a: String) -> some View {
        HStack(spacing: 4) {
            Text(a).font(Ink.sub).foregroundStyle(Ink.muted).lineLimit(1)
            Image(systemName: "chevron.right").font(Ink.caption.bold()).foregroundStyle(Ink.muted)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - 选卷（1.23.429）
// 卷/话太多时在详情目录里滑不到底：选卷页按定版图网格挑卷，
// 分镜网点纸底同主页/详情，液态玻璃 2.0 真 Glass.clear 在内容之下，
// 当前卷蓝紫高亮带「阅读中」，已读打勾，每格只显示卷号/小标题（有才显示）/页数。

struct MangaVolumePickerView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    private let bookSnapshot940: Book
    let onPick: (Int) -> Void
    @State private var filter = 0          // 0 全部 1 未读完（含阅读中）2 已读完
    @State private var ascending = true

    init(book: Book, onPick: @escaping (Int) -> Void) {
        self.bookSnapshot940 = book
        self.onPick = onPick
    }
    /// 940 用书库里的活书（页数补全/进度变化后计数跟着真），快照只兜底
    private var book: Book { library.books.first { $0.id == bookSnapshot940.id } ?? bookSnapshot940 }

    private var progress: ReadingProgress? { book.progress }
    /// 940 已读完 = 当前话之前的卷数；阅读中那卷算未读完，不两边都不算
    private var readCount: Int { min(progress?.chapter ?? 0, book.chapters.count) }
    private var unreadCount940: Int { book.chapters.count - readCount }
    private var shown: [Chapter] {
        let base = ascending ? book.chapters : book.chapters.reversed()
        switch filter {
        case 1: return base.filter { $0.index >= (progress?.chapter ?? 0) }
        case 2: return base.filter { $0.index < (progress?.chapter ?? 0) }
        default: return base
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 顶栏：返回 / 选卷 + 书名
            ZStack {
                VStack(spacing: 1) {
                    Text("选卷").font(.system(size: 18, weight: .black)).foregroundStyle(Ink.ink)
                    Text(book.title).font(Ink.caption).foregroundStyle(Ink.muted).lineLimit(1)
                }
                HStack {
                    Button { dismiss() } label: {
                        MangaTopCircle580 { MangaTopBack580() }
                    }
                    .buttonStyle(.plain)
                    .hit44(2)
                    .accessibilityLabel("返回")
                    Spacer()
                }
            }
            .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 8)   // 626 sheet内顶+6、左右16

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    headerCard
                    filterRow
                    HStack(alignment: .firstTextBaseline) {
                        Text("卷数").font(.system(size: 18, weight: .black)).foregroundStyle(Ink.ink)
                        Text(filter == 0 ? "共 \(book.chapters.count) 卷"
                             : "显示 \(shown.count) / 共 \(book.chapters.count) 卷")
                            .font(Ink.caption).foregroundStyle(Ink.muted)
                        Spacer()
                        Button { withAnimation(.snappy) { ascending.toggle() } } label: {
                            Label(ascending ? "按卷号排序" : "倒序", systemImage: "chevron.down")
                                .font(Ink.caption).foregroundStyle(Ink.muted)
                        }
                        .buttonStyle(.plain).hit44(14)
                    }
                    if shown.isEmpty {
                        Text(filter == 2 ? "还没有读完的卷" : "都读完了，没有未读完的卷")
                            .font(Ink.sub).foregroundStyle(Ink.muted)
                            .frame(maxWidth: .infinity).padding(.vertical, 40)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 9)], spacing: 9) {
                            ForEach(shown) { ch in cell(ch) }
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 16)
            }
            if let p = progress { continueBar(p) }
        }
        .background(MangaPaperBackground())
        .presentationDragIndicator(.visible)
    }

    // 头部玻璃卡：封面 + 书名作者 + 真实阅读进度（不写评分/连载等假数据）
    private var headerCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Cover(book: book, radius: 9).frame(width: 66)
                .padding(5)
                .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 14, style: .continuous)) }
            VStack(alignment: .leading, spacing: 5) {
                Text(book.title).font(.system(size: 21, weight: .black)).foregroundStyle(Ink.ink).lineLimit(2)
                if let a = book.author {
                    Text(a).font(Ink.sub).foregroundStyle(Ink.muted).lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text("\(book.chapters.count)话").font(Ink.tiny.bold()).foregroundStyle(Ink.ink)
                        .padding(.horizontal, 8).frame(height: 24)
                        .background { MangaSoftGlass533(shape: Capsule()) }
                    Text("\(book.pageCount)页").font(Ink.tiny.bold()).foregroundStyle(Ink.ink)
                        .padding(.horizontal, 8).frame(height: 24)
                        .background { MangaSoftGlass533(shape: Capsule()) }
                    Spacer(minLength: 0)
                    Text("共 \(book.chapters.count) 卷 · 已读完 \(readCount) · 未读完 \(unreadCount940)")
                        .font(Ink.caption).foregroundStyle(Ink.muted)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                .padding(.top, 2)
                HStack(spacing: 8) {
                    Text("阅读进度").font(Ink.caption).foregroundStyle(Ink.muted).fixedSize()
                    ProgressView(value: library.fraction(book)).tint(NeutralNavy447.top) // 1.23.447 去蓝紫 tint
                }
                if let p = progress {
                    Text("当前 第\(p.chapter + 1)卷 · 第\(p.page + 1)页")
                        .font(Ink.caption).foregroundStyle(Ink.muted)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 19, style: .continuous)) }
    }

    private var filterRow: some View {
        // 940 筛选带真实计数、选中态黑胶囊白字一眼可辨；
        // 原右侧「网格」标签像按钮却点不动，已去掉不装假钮
        HStack(spacing: 4) {
            ForEach(Array([("全部", book.chapters.count),
                           ("未读完", unreadCount940),
                           ("已读完", readCount)].enumerated()), id: \.offset) { i, pair in
                Button { withAnimation(.snappy) { filter = filter == i && i != 0 ? 0 : i } } label: {
                    Text("\(pair.0) \(pair.1)")
                        .font(Ink.sub.weight(filter == i ? .bold : .regular))
                        .foregroundStyle(filter == i ? .white : Ink.ink)
                        .padding(.horizontal, 14).frame(height: 31)
                        .background {
                            if filter == i { Capsule().fill(Ink.ink) }
                            else { MangaSoftGlass533(shape: Capsule()) }
                        }
                }
                .buttonStyle(.plain).hit44(6.5)
                .accessibilityAddTraits(filter == i ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
    }

    private func cell(_ ch: Chapter) -> some View {
        let current = progress?.chapter == ch.index
        let done = (progress?.chapter ?? -1) > ch.index
        let parts = BookDetailView.chapterParts(ch.title)
        return Button { onPick(ch.index) } label: {
            VStack(spacing: 2) {
                Text("\(ch.index + 1)")
                    .font(.system(size: 22, weight: .black))
                    .foregroundStyle(current ? .white : Ink.ink)
                Text(parts.main).font(Ink.tiny)
                    .foregroundStyle(current ? .white.opacity(0.9) : Ink.muted).lineLimit(1)
                if let sub = parts.sub {
                    Text(sub).font(.system(size: 10))
                        .foregroundStyle(current ? .white.opacity(0.85) : Ink.muted).lineLimit(1)
                }
                Text("\(ch.pages.count)页").font(.system(size: 10))
                    .foregroundStyle(current ? .white.opacity(0.85) : Ink.muted)
                if current, let p = progress, ch.pages.count > 1 {
                    // 940 页数未知（占位 1 页）不画假进度条
                    ProgressView(value: min(1, Double(p.page + 1) / Double(ch.pages.count)))
                        .tint(.white).scaleEffect(y: 0.7)
                }
            }
            .padding(.vertical, 8).padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .background {
                if current {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        // 1.23.447 当前卷卡蓝紫渐变/光晕全清，改中性海军蓝渐变 + 中性投影
                        .fill(LinearGradient(colors: [NeutralNavy447.top, NeutralNavy447.bottom],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .shadow(color: Color.black.opacity(0.25), radius: 10, y: 4)
                } else {
                    MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .overlay(alignment: .topTrailing) {
                if done || current {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(current ? .white : NeutralNavy447.top)
                        .padding(5)
                }
            }
            .overlay(alignment: .top) {
                if current {
                    Text("● 阅读中").font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.ink)
                        .padding(.horizontal, 8).frame(height: 20)
                        .background { MangaSoftGlass533(shape: Capsule()) }
                        .offset(y: -9)
                }
            }
            .padding(.top, current ? 9 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // 底部继续阅读玻璃条
    private func continueBar(_ p: ReadingProgress) -> some View {
        HStack(spacing: 12) {
            Cover(book: book, radius: 8).frame(width: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text("继续阅读").font(Ink.caption).foregroundStyle(Ink.muted)
                Text("第\(p.chapter + 1)卷 · 第\(p.page + 1)页")
                    .font(Ink.headline).foregroundStyle(Ink.ink).lineLimit(1)
                ProgressView(value: library.fraction(book))
                    .tint(NeutralNavy447.top).scaleEffect(y: 0.7) // 1.23.447 去蓝紫 tint
                Text("\(book.pageCount) 页 · 还剩 \(max(book.pageCount - library.readPages(book), 0)) 页")
                    .font(Ink.caption).foregroundStyle(Ink.muted)
            }
            Spacer(minLength: 0)
            Button { onPick(p.chapter) } label: {
                HStack(spacing: 8) {
                    Text("继续阅读").font(Ink.headline).foregroundStyle(.white)
                    Image(systemName: "play.fill").font(Ink.caption.bold()).foregroundStyle(.white)
                }
                .padding(.horizontal, 16).frame(height: 44)
                .background {
                    // 1.23.447 继续阅读按钮蓝紫渐变全清，改中性海军蓝渐变（白字保留）
                    Capsule().fill(LinearGradient(colors: [NeutralNavy447.top, NeutralNavy447.bottom],
                                                  startPoint: .leading, endPoint: .trailing))
                }
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 20, style: .continuous)) }
        .padding(.horizontal, 14).padding(.bottom, 10)
    }
}

// MARK: - 阅读器

struct ReaderView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase940
    let book: Book
    @State var chapterIndex: Int
    @State private var page: Int
    @State private var showUI = true
    @State private var showChapters = false
    @State private var scrubbing = false
    @State private var showStrip = false
    @State private var showTools = true
    @State private var optionBar: OptionBar?          // 滤镜 的二级选项条（1.23.256 上色改成单个开关）
    @State private var showTranslate = false
    @State private var showCruise = false
    @State private var confirmApplyAll = false
    @State private var edgeHint851: String? = nil   // 851 翻到头提示（原章首上一页死区无反馈）
    @State private var cruising = false
    @State private var endVisible940 = false        // 940 条漫话末卡已露出
    @State private var dragAtEnd940 = false         // 940 这次拖动开始时已在话末（再上滑才进下一话）
    @State private var dragSeen940 = false          // 940 只在拖动第一次变化时判定起始位置
    @State private var swipeStartSpread940: Int?    // 940 翻页滑动开始时所在跨页（滑到末页那一下不误跳下一话）
    // 1.23.588 预上色：看着当前页时后台提前上色后面 2 页
    @State private var prefetchTask588: Task<Void, Never>?
    @State private var prefetchTargets588: [String] = []
    @State private var prefetchKey588 = ""
    @State private var prefetchGen588 = 0

    @AppStorage("readMode") private var globalMode940: ReadMode = .manga
    /// 940 EPUB 右开本只在本书记忆里覆盖方向，不写全局 readMode（原打开一本右开 EPUB，
    /// 全局默认被改掉，别的书跟着变向）；工具面板手动选模式才写全局并清覆盖
    @State private var sessionMode940: ReadMode?
    private var mode: ReadMode {
        get { sessionMode940 ?? globalMode940 }
        nonmutating set { sessionMode940 = nil; globalMode940 = newValue }
    }
    @AppStorage("cruiseSeconds") private var cruiseSeconds = 5
    @AppStorage("translateEngine") private var engine: TranslateMode = .local

    /// 画面设置：每本书单独记住；和默认值一样时不单独存
    @State private var cfg: ReaderConfig
    @State private var bookHasOwn: Bool

    enum OptionBar { case filter }

    init(book: Book, chapterIndex: Int, startPage: Int) {
        self.book = book
        let c = min(max(chapterIndex, 0), max(book.chapters.count - 1, 0))
        _chapterIndex = State(initialValue: c)
        // 940 页码钳制：真页数已知才钳（进度 50 页但本话真只有 1 页 → 第 1 页，不报第51/1页）；
        // 网盘占位 1 页（页数未知）保留真页码，等这一话打开页数补全后落到原页，不覆盖继续阅读进度
        let ch = book.chapters.indices.contains(c) ? book.chapters[c] : nil
        let placeholder = ch.map { Self.isPlaceholder940($0) } ?? false
        _page = State(initialValue: placeholder ? max(startPage, 0)
                                                : min(max(startPage, 0), max((ch?.pages.count ?? 1) - 1, 0)))
        let own = ReaderConfigStore.book(book.id)
        _cfg = State(initialValue: own ?? ReaderConfigStore.global())
        _bookHasOwn = State(initialValue: own != nil)
    }

    /// 940 用书库活书的话表：网盘话打开后页数从占位 1 页补全，阅读器跟着展开（快照会卡在 1 页）
    var liveChapters940: [Chapter] { liveBook.chapters }
    /// 940 0 话不崩：没有话时给空话占位，body 显示空状态，不下标越界
    var chapter: Chapter {
        liveChapters940.indices.contains(chapterIndex)
            ? liveChapters940[chapterIndex]
            : Chapter(index: 0, title: "", pages: [])
    }
    static func isPlaceholder940(_ ch: Chapter) -> Bool {
        guard let first = ch.pages.first, case .image(let rel) = first,
              rel.hasPrefix(MYZDrive.prefix), let t = MYZDrive.parse(rel) else { return false }
        return MYZDrive.resolved(t.h) == nil && ch.pages.count <= 1
    }
    var isPlaceholder940: Bool { Self.isPlaceholder940(chapter) }
    /// 显示用钳制页码（占位时也只显示到总页数，不出现第51/1页；真页码状态不动）
    var displayPage940: Int { min(max(page, 0), max(chapter.pages.count - 1, 0)) }
    func item(_ ref: PageRef) -> PageItem { PageItem(book: book.id, ref: ref, pdf: book.pdfFile) }
    var hasPrev: Bool { chapterIndex > 0 }
    var hasNext: Bool { chapterIndex + 1 < liveChapters940.count }
    var options: PageOptions {
        PageOptions(enhance: cfg.enhance, autoCrop: cfg.autoCrop, colorize: cfg.colorize,
                    translate: cfg.translate, targetLang: cfg.targetLang, sourceLang: cfg.sourceLang)
    }

    struct PrefetchID588: Equatable { let chapter: Int; let page: Int; let key: String }

    /// 当前可见页之后 2 页（双页从下一跨页起算；本话不够就接下一话开头）
    private func nextItems588(count: Int = 2) -> [PageItem] {
        var out: [PageItem] = []
        var c = chapterIndex
        var p = (mode.isPaged ? (spreads[spreadIndex.wrappedValue].max() ?? page) : page) + 1
        while out.count < count, c < liveChapters940.count {
            let pages = liveChapters940[c].pages
            while out.count < count, p < pages.count {
                out.append(item(pages[p])); p += 1
            }
            c += 1; p = 0
        }
        return out
    }

    /// 1.23.588 预上色调度：开着上色/增强才跑；翻到正被预上色的那页时不取消它（让它跑完写缓存，
    /// 当前页等缓存直接显示），翻远了/改开关才取消旧任务，免得白跑费电发热。
    private func schedulePrefetch588() {
        let opts = options
        guard opts.colorize || opts.enhance else {
            prefetchTask588?.cancel(); prefetchTask588 = nil; prefetchTargets588 = []
            return
        }
        guard !chapter.pages.isEmpty else { return }
        let targets = nextItems588()
        guard !targets.isEmpty else { return }
        let currentKey = item(chapter.pages[min(max(page, 0), chapter.pages.count - 1)]).key
        prefetchGen588 += 1
        let gen588 = prefetchGen588
        if let old = prefetchTask588, !old.isCancelled {
            if prefetchKey588 == opts.processKey, prefetchTargets588.contains(currentKey) {
                // 刚翻到的这页正在预上色：等它跑完再接着预上色后面 2 页
                prefetchTargets588 = targets.map(\.key)
                prefetchTask588 = Task { @MainActor in
                    await old.value
                    // 连翻时中间的排队任务直接跳过，只跑最后一次调度，免得逐个等 600ms
                    guard !Task.isCancelled, gen588 == prefetchGen588 else { return }
                    await MYZAIPipeline588.prefetch588(items: targets, opts: opts)
                }
                return
            }
            old.cancel()
        }
        prefetchKey588 = opts.processKey
        prefetchTargets588 = targets.map(\.key)
        prefetchTask588 = Task { @MainActor in
            await MYZAIPipeline588.prefetch588(items: targets, opts: opts)
        }
    }

    // 双页：第 1 页单独作封面，之后两两成对
    var spreads: [[Int]] {
        let n = chapter.pages.count
        guard mode.isPaged, cfg.doublePage, n > 1 else { return (0..<n).map { [$0] } }
        var r: [[Int]] = [[0]]; var i = 1
        while i < n { r.append(i + 1 < n ? [i, i + 1] : [i]); i += 2 }
        return r
    }
    var spreadIndex: Binding<Int> {
        Binding(get: { spreads.firstIndex { $0.contains(page) } ?? 0 },
                set: {
                    guard !spreads.isEmpty else { return }
                    let sp = spreads[min(max($0, 0), spreads.count - 1)]
                    if let first = sp.first { page = first }
                })
    }
    var pageLabel: String {
        guard spreads.indices.contains(spreadIndex.wrappedValue) else { return "0 / 0" }
        let s = spreads[spreadIndex.wrappedValue]
        guard let first = s.first else { return "0 / 0" }
        let txt = s.count == 2 ? "\(first + 1)-\(s[1] + 1)" : "\(first + 1)"
        return "\(txt) / \(chapter.pages.count)"
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if liveChapters940.isEmpty || chapter.pages.isEmpty {
                // 940 0 话 / 0 页不崩：明说并给出口，不进翻页器
                VStack(spacing: 14) {
                    Image(systemName: "book.closed").font(.system(size: 36)).foregroundStyle(.white.opacity(0.6))
                    Text(liveChapters940.isEmpty ? "这本书还没有话" : "这一话还没有页").font(Ink.headline)
                    Text("可能还没扫描到内容，返回书架刷新后再试").font(Ink.caption).foregroundStyle(.white.opacity(0.65))
                    Button("返回") { dismiss() }
                        .font(Ink.headline).foregroundStyle(.black)
                        .padding(.horizontal, 22).frame(height: 42)
                        .background(Color.white, in: Capsule()).hit44(2)
                }
                .padding(.horizontal, 24)
            } else {
                GeometryReader { geo in
                    Group {
                        if mode.isPaged { pagedReader } else { verticalReader }
                    }
                    .readerFilter(cfg.filter)
                    .onTapGesture(coordinateSpace: .local) { loc in handleTap(x: loc.x, width: geo.size.width) }
                }
                .ignoresSafeArea()
            }

            if showUI, !liveChapters940.isEmpty, !chapter.pages.isEmpty {
                VStack(spacing: 0) {
                    topBar.transition(.move(edge: .top).combined(with: .opacity))
                    Spacer()
                    bottomBar.transition(.move(edge: .bottom))   // 592 只滑不淡
                }
            }
            if let h = edgeHint851 {
                Text(h).font(Ink.caption).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color.black.opacity(0.72), in: Capsule())
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .foregroundStyle(.white)
        .statusBarHidden(!showUI)
        // 940 进度只在真翻页/换话时写：打开阅读器不写（点目录里的旧话看一眼就关，
        // 继续阅读进度不被覆盖）；换话不单独写 page 0（原 chapterIndex 的 onChange
        // 会和 page 的 onChange 抢写，章首上一页回上话末页时把末页进度冲成第 1 页），
        // 换话统一走 goChapter940 一次写最终话+页
        .onChange(of: page) { _, p in
            guard !liveChapters940.isEmpty else { return }
            library.setProgress(book.id, chapter: chapterIndex, page: p)
        }
        .onAppear {
            // 940 真页数已知且页码越界才钳回（占位 1 页保真页码，等补全）
            if !isPlaceholder940, !chapter.pages.isEmpty, page != displayPage940 { page = displayPage940 }
            // EPUB 里写明了翻页方向就跟着它（只覆盖本书记忆，不改全局 readMode）
            if let rtl = book.rightToLeft, globalMode940.isPaged { sessionMode940 = rtl ? .manga : .comic }
        }
        .sensoryFeedback(.selection, trigger: page)
        .onChange(of: cfg) { _, c in
            // 和默认值一样就不单独存，页脚显示「本书使用默认设置」
            if c == ReaderConfigStore.global() { ReaderConfigStore.clearBook(book.id); bookHasOwn = false }
            else { ReaderConfigStore.saveBook(book.id, c); bookHasOwn = true }
        }
        // 自动巡航：每隔 N 秒翻一页，到本话末尾自动进下一话，全书读完停下。
        // 940 切后台 / 打开 sheet（目录/翻译/巡航设置/应用到所有书）暂停，不在后台或
        // sheet 后面偷偷翻页；手动翻页（page/chapter 变）重启计时，从这一页重新数满 N 秒，
        // 回前台/关 sheet 也重新数满，不补翻错过的页
        .task(id: CruiseKey940(cruising: cruising, chapter: chapterIndex, page: page,
                               seconds: cruiseSeconds, suspended: cruiseSuspended940)) {
            guard cruising, !cruiseSuspended940 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(cruiseSeconds))
                guard cruising, !cruiseSuspended940, !Task.isCancelled else { break }
                cruiseStep()
            }
        }
        .onDisappear { cruising = false; prefetchTask588?.cancel(); prefetchTask588 = nil }
        // 1.23.588：停在当前页（或翻页/换话/改上色开关）后，预上色后面 2 页，翻过去直接显示已上色
        .task(id: PrefetchID588(chapter: chapterIndex, page: page, key: options.processKey)) {
            schedulePrefetch588()
        }
        // 849 目录墨字钉纸色实衬+浅色标题
        .sheet(isPresented: $showChapters) { chapterSheet.environment(\.colorScheme, .light).preferredColorScheme(.light).presentationBackground { MYZSheetGlassBackground(tint: Ink.surface.opacity(0.35), backing849: Ink.surface.opacity(0.92)) } }
        .sheet(isPresented: $showTranslate) { translateSheet.presentationBackground { MYZSheetGlassBackground(tint: Color.black.opacity(0.30)) } }
        .sheet(isPresented: $showCruise) { cruiseSheet.presentationBackground { MYZSheetGlassBackground(tint: Color.black.opacity(0.30)) } }
    }

    struct CruiseKey940: Equatable {
        let cruising: Bool; let chapter: Int; let page: Int; let seconds: Int; let suspended: Bool
    }
    /// 940 巡航暂停条件：不在前台，或有 sheet/popover 打开
    private var cruiseSuspended940: Bool {
        scenePhase940 != .active || showChapters || showTranslate || showCruise || confirmApplyAll
    }

    /// 940 换话一次写最终进度（话+页同写），不靠两个 onChange 抢写；
    /// 页码相同时 page 的 onChange 不触发，这里显式写保证进度落到新话
    private func goChapter940(_ c: Int, page p: Int) {
        guard liveChapters940.indices.contains(c) else { return }
        let ch = liveChapters940[c]
        let target = Self.isPlaceholder940(ch) ? max(p, 0) : min(max(p, 0), max(ch.pages.count - 1, 0))
        chapterIndex = c
        page = target
        library.setProgress(book.id, chapter: c, page: target)
    }

    // 点击分区：中间显隐工具栏；两侧翻页（日漫左侧是下一页，美漫右侧是下一页）
    private func handleTap(x: CGFloat, width: CGFloat) {
        guard mode.isPaged, x < width / 3 || x > width * 2 / 3 else {
            withAnimation(.easeInOut(duration: 0.2)) { showUI.toggle() }; return
        }
        let leftSide = x < width / 3
        (leftSide == mode.isRightToLeft) ? next() : prev()
    }

    private func next() {
        if isPlaceholder940 { showEdgeHint851("这一话还没打开完"); return }
        let i = spreadIndex.wrappedValue
        if i + 1 < spreads.count { withAnimation(.snappy) { spreadIndex.wrappedValue = i + 1 } }
        else if hasNext { goChapter940(chapterIndex + 1, page: 0) }
        else { showEdgeHint851("已是最后一页") }
    }
    private func prev() {
        let i = spreadIndex.wrappedValue
        if i > 0 { withAnimation(.snappy) { spreadIndex.wrappedValue = i - 1 } }
        else if hasPrev {
            // 851 章首上一页真接上一话末页；940 一次写最终进度，不被 page 0 冲掉
            let c = chapterIndex - 1
            goChapter940(c, page: max(liveChapters940[c].pages.count - 1, 0))
        } else { showEdgeHint851("已是第一页") }
    }
    private func showEdgeHint851(_ t: String) {
        withAnimation(.snappy) { edgeHint851 = t }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            if edgeHint851 == t { withAnimation(.snappy) { edgeHint851 = nil } }
        }
    }

    private func cruiseStep() {
        // 940 占位 1 页还没打开完：巡航等这一话补全，不误判话末跳下一话
        guard !isPlaceholder940 else { return }
        if mode.isPaged {
            let i = spreadIndex.wrappedValue
            if i + 1 < spreads.count { withAnimation(.easeInOut(duration: 0.35)) { spreadIndex.wrappedValue = i + 1 } }
            else if hasNext { goChapter940(chapterIndex + 1, page: 0) }
            else { cruising = false }
        } else {
            if page + 1 < chapter.pages.count { withAnimation(.easeInOut(duration: 0.6)) { page += 1 } }
            else if hasNext { goChapter940(chapterIndex + 1, page: 0) }
            else { cruising = false }
        }
    }

    private func startCruise() {
        showCruise = false
        cruising = true
        withAnimation(.easeInOut(duration: 0.2)) { showUI = false }   // 开始巡航时收起工具栏，专心看
    }

    private var verticalReader: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(chapter.pages.enumerated()), id: \.offset) { i, ref in
                    PageView(page: item(ref), options: options).id(i)
                }
                chapterEnd
            }
            .scrollTargetLayout()
        }
        .scrollPosition(id: Binding<Int?>(get: { displayPage940 }, set: { if let v = $0, !isPlaceholder940 { page = v } }), anchor: .top)
        // 940 条漫滑到话末再上滑进下一话（话末卡已露出时开始的拖动才算，
        // 一路滑到底的那一下不误跳；按钮保留）
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onChanged { _ in
                    if !dragSeen940 { dragSeen940 = true; dragAtEnd940 = endVisible940 }
                }
                .onEnded { v in
                    defer { dragAtEnd940 = false; dragSeen940 = false }
                    guard dragAtEnd940, hasNext, v.translation.height < -70,
                          abs(v.translation.height) > abs(v.translation.width) else { return }
                    goChapter940(chapterIndex + 1, page: 0)
                }
        )
    }

    private var pagedReader: some View {
        TabView(selection: spreadIndex) {
            ForEach(Array(spreads.enumerated()), id: \.offset) { i, s in
                HStack(spacing: 0) {
                    // 日漫双页：页码小的在右边
                    ForEach(mode.isRightToLeft ? s.reversed() : s, id: \.self) { p in
                        PageView(page: item(chapter.pages[p]), options: options)
                    }
                }
                .environment(\.layoutDirection, .leftToRight)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .tag(i)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        // 940 滑到话末再往下一页方向滑进下一话（章首反向滑回上话末页）：
        // 只在首/末跨页生效，中间翻页照常走 TabView；日漫下一页方向是右滑，美漫左滑
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onChanged { _ in
                    if swipeStartSpread940 == nil { swipeStartSpread940 = spreadIndex.wrappedValue }
                }
                .onEnded { v in
                    defer { swipeStartSpread940 = nil }
                    guard abs(v.translation.width) > 64,
                          abs(v.translation.width) > abs(v.translation.height),
                          let start = swipeStartSpread940 else { return }
                    let towardNext = mode.isRightToLeft ? v.translation.width > 0 : v.translation.width < 0
                    let i = start
                    if towardNext, i >= spreads.count - 1, hasNext {
                        goChapter940(chapterIndex + 1, page: 0)
                    } else if !towardNext, i <= 0, hasPrev {
                        let c = chapterIndex - 1
                        goChapter940(c, page: max(liveChapters940[c].pages.count - 1, 0))
                    }
                }
        )
        // 日漫：整个翻页方向改成从右往左
        .environment(\.layoutDirection, mode.isRightToLeft ? .rightToLeft : .leftToRight)
        .id("\(mode.rawValue)-\(cfg.doublePage)-\(chapterIndex)")
    }

    private var chapterEnd: some View {
        VStack(spacing: 12) {
            Text("\(chapter.title) 完").font(Ink.headline).foregroundStyle(.white.opacity(0.7))
            if hasNext {
                Button("下一话 ›") { goChapter940(chapterIndex + 1, page: 0) }
                    .font(Ink.headline).padding(.horizontal, 22).padding(.vertical, 10)
                    .background(Ink.seal, in: Capsule()).hit44(3)
            }
        }
        .padding(.vertical, 60)
        .onAppear { endVisible940 = true }
        .onDisappear { endVisible940 = false; dragAtEnd940 = false }
    }

    // MARK: 工具栏（参考截图：顶部玻璃圆按钮 + 底部进度胶囊 + 缩略图条 + 可收起的工具面板）

    var liveBook: Book { library.books.first { $0.id == book.id } ?? book }
    var percent: Int {
        guard !chapter.pages.isEmpty else { return 0 }
        return min(100, Int((Double(displayPage940 + 1) / Double(chapter.pages.count) * 100).rounded()))
    }

    private func glassCircle<L: View>(_ active: Bool = false, action: @escaping () -> Void, @ViewBuilder label: () -> L) -> some View {
        Button(action: action) {
            label().font(.system(size: 15, weight: .medium))
                .frame(width: Self.barHeight, height: Self.barHeight)
                .foregroundStyle(.white)
                .nativeGlass(Circle(), active: active)
        }
        .buttonStyle(.plain)
        .hit44(2)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            glassCircle(action: { dismiss() }) { Image(systemName: "xmark") }
                .accessibilityLabel("关闭")
            // 点标题打开目录（多话的书用）；851 单话时纯文本不装按钮（原点了没反应）
            if liveChapters940.count > 1 {
                Button { showChapters = true } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            Text(chapter.title).font(Ink.headline).lineLimit(1)
                            Image(systemName: "chevron.down").font(Ink.tiny)
                        }
                        Text("第 \(chapter.pages.isEmpty ? 0 : displayPage940 + 1) / \(chapter.pages.count) 页 · \(percent)%")
                            .font(Ink.sub.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                    }
                }
                .buttonStyle(.plain).hit44(3.5)
                .accessibilityLabel("目录，\(chapter.title)")
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(book.title).font(Ink.headline).lineLimit(1)
                    Text("第 \(chapter.pages.isEmpty ? 0 : displayPage940 + 1) / \(chapter.pages.count) 页 · \(percent)%")
                        .font(Ink.sub.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                }
            }
            Spacer(minLength: 4)
            // 收起 / 展开下方工具面板
            glassCircle(action: { withAnimation(.snappy) { showTools.toggle() } }) {
                Image(systemName: "chevron.down").rotationEffect(.degrees(showTools ? 0 : 180))
            }
            .accessibilityLabel(showTools ? "收起工具面板" : "展开工具面板")
            glassCircle(liveBook.favorite, action: { withAnimation(.bouncy) { library.toggleFavorite(liveBook) } }) {
                Image(systemName: liveBook.favorite ? "heart.fill" : "heart")
            }
            .accessibilityLabel(liveBook.favorite ? "取消收藏" : "收藏")
        }
        .padding(.horizontal, 14).padding(.top, 4)
        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        .environment(\.colorScheme, .dark)
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if showStrip { thumbStrip.transition(.move(edge: .bottom)) }   // 592 只滑不淡
            if scrubbing, !showStrip, let p = chapter.pages[safe: displayPage940] {
                PageThumb(page: item(p)).frame(width: 96, height: 136)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.25)))
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
            if let bar = optionBar {
                // 二级选项条：替换掉进度条和工具面板，只留一排选项 + ✕
                optionStrip(bar).transition(.move(edge: .bottom))   // 592 只滑不淡
            } else {
                progressCapsule
                if showTools { toolPanel.transition(.move(edge: .bottom)) }   // 592 只滑不淡
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 4)
        .environment(\.colorScheme, .dark)
    }

    // 缩略图条：当前页描朱红边，打开时自动滚到当前页；日漫从右往左排
    private var thumbStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(Array(chapter.pages.enumerated()), id: \.offset) { i, ref in
                        Button { if !isPlaceholder940 { withAnimation(.snappy) { page = i } } } label: {
                            VStack(spacing: 4) {
                                PageThumb(page: item(ref)).frame(width: 66, height: 96)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(i == page ? Color.white : .white.opacity(0.12), lineWidth: i == page ? 2.5 : 0.8))
                                Text("\(i + 1)").font(Ink.tiny.weight( i == page ? .semibold : .regular).monospacedDigit())
                                    .foregroundStyle(i == page ? .white : .white.opacity(0.55))
                            }
                            .environment(\.layoutDirection, .leftToRight)
                        }
                        .buttonStyle(.plain).id(i)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
            }
            .environment(\.layoutDirection, mode.isRightToLeft ? .rightToLeft : .leftToRight)
            .onAppear { proxy.scrollTo(displayPage940, anchor: .center) }
            .onChange(of: page) { _, _ in withAnimation(.snappy) { proxy.scrollTo(displayPage940, anchor: .center) } }
        }
        .frame(height: 130)
        .nativeGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // 进度胶囊：«10  页码  滑杆  10»  |  缩略图
    private var progressCapsule: some View {
        HStack(spacing: 10) {
            // 940 日漫胶囊方向：左侧是前进（+10），右侧后退（-10）；美漫/条漫反之
            jumpButton("chevron.left.2", "10", leading: true) { jump(mode.isRightToLeft ? 10 : -10) }
                .accessibilityLabel(mode.isRightToLeft ? "前进 10 跨页" : "后退 10 跨页")
            Text(pageLabel).font(.system(size: Self.textSize).monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                .frame(minWidth: 48)
            Slider(value: Binding(get: { Double(spreadIndex.wrappedValue) },
                                  set: { if !isPlaceholder940 { spreadIndex.wrappedValue = Int($0.rounded()) } }),
                   in: 0...Double(max(spreads.count - 1, 1)), step: 1,
                   onEditingChanged: { e in withAnimation(.easeOut(duration: 0.15)) { scrubbing = e } })
                .tint(.white)
                .environment(\.layoutDirection, mode.isRightToLeft ? .rightToLeft : .leftToRight)
            jumpButton("chevron.right.2", "10", leading: false) { jump(mode.isRightToLeft ? -10 : 10) }
                .accessibilityLabel(mode.isRightToLeft ? "后退 10 跨页" : "前进 10 跨页")
            Rectangle().fill(.white.opacity(0.2)).frame(width: 0.8, height: 24)
            // 进度条最右边的图标：点一下弹出本话所有页的缩略图，再点收起；打开时图标变朱红
            Button { withAnimation(.snappy) { showStrip.toggle() } } label: {
                Image(systemName: "list.bullet.rectangle").font(.system(size: 18))
                    .foregroundStyle(.white)
                    .background(showStrip ? Color.white.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .frame(width: 36, height: 44)
            }
            .buttonStyle(.plain).hit44(4)
            .accessibilityLabel(showStrip ? "收起缩略图" : "显示缩略图")
        }
        .padding(.horizontal, 4).frame(height: Self.barHeight)
        .nativeGlass(Capsule())
    }

    private func jumpButton(_ icon: String, _ n: String, leading: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if leading { Image(systemName: icon) }
                Text(n).monospacedDigit()
                if !leading { Image(systemName: icon) }
            }
            .font(.system(size: Self.textSize, weight: .semibold))
            .padding(.horizontal, 10).frame(height: Self.chipHeight)
            .nativeGlass(Capsule())
        }
        .buttonStyle(.plain).hit44(6)
    }

    /// 前后跳 10：翻页模式按跨页跳（双页一跳 10 个跨页，不按单页数），
    /// 条漫按页跳；到头停在首/末。940 占位 1 页时不跳，免得把真进度冲成第 1 页
    private func jump(_ d: Int) {
        guard !isPlaceholder940, !chapter.pages.isEmpty else {
            if isPlaceholder940 { showEdgeHint851("这一话还没打开完") }
            return
        }
        withAnimation(.snappy) {
            if mode.isPaged {
                spreadIndex.wrappedValue = min(max(spreadIndex.wrappedValue + d, 0), max(spreads.count - 1, 0))
            } else {
                page = min(max(page + d, 0), max(chapter.pages.count - 1, 0))
            }
        }
    }

    // 工具面板（在进度条下面）：阅读模式 + 画面处理 + 底部「默认设置」行，没有整块背景
    private var toolPanel: some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            HStack(spacing: Self.gap) {
                ForEach(ReadMode.allCases) { m in
                    chip("\(m.rawValue)模式", m.arrow, on: mode == m, tag: false) { withAnimation(.snappy) { mode = m } }
                }
            }
            // 第二行 4 等分、第三行 3 等分，所有胶囊同高；条漫下「双页」变灰不隐藏
            HStack(spacing: Self.gap) {
                chip("画质增强", "sparkles", on: cfg.enhance) { cfg.enhance.toggle() }
                chip("智能裁边", "crop", on: cfg.autoCrop) { cfg.autoCrop.toggle() }
                chip("漫画上色", "paintpalette", on: cfg.colorize) { cfg.colorize.toggle() }
                chip(cfg.filter == .original ? "滤镜" : cfg.filter.rawValue, "camera.filters",
                     on: cfg.filter != .original) { withAnimation(.snappy) { optionBar = .filter } }
            }
            HStack(spacing: Self.gap) {
                Button { showTranslate = true } label: {
                    chipLabel(cfg.translate == .off ? "翻译" : langName(cfg.targetLang), "character.bubble",
                              on: cfg.translate != .off, trailing: "chevron.down", tag: true)
                }
                .buttonStyle(.plain)
                chip(cruising ? "巡航中 \(cruiseSeconds)s" : "自动巡航", cruising ? "pause.fill" : "play.fill", on: cruising) {
                    if cruising { cruising = false } else { showCruise = true }
                }
                chip(mode.isPaged ? "双页" : "双页·需翻页模式", "book.pages", on: cfg.doublePage && mode.isPaged) { cfg.doublePage.toggle() }
                    .disabled(!mode.isPaged).opacity(mode.isPaged ? 1 : 0.4)
                    .accessibilityHint(mode.isPaged ? "" : "滚动模式下不能双页，先切到翻页模式")
            }
            // 页脚：设置按书记住；「应用到所有书」把当前设置设为默认并清掉其他书单独存的
            HStack(spacing: 6) {
                Image(systemName: "bookmark.fill").font(Ink.caption).foregroundStyle(.white.opacity(0.7))
                Text(bookHasOwn ? "设置已为本书记住" : "本书使用默认设置，改过后可应用/恢复")
                    .font(Ink.caption).foregroundStyle(.white.opacity(0.8))
                Spacer()
                Button("应用到所有书") { confirmApplyAll = true }
                    .font(Ink.caption.weight(.medium))
                    .foregroundStyle(bookHasOwn ? .white : .white.opacity(0.4)).disabled(!bookHasOwn)
                    .popover(isPresented: $confirmApplyAll) { applyAllPopover.presentationCompactAdaptation(.popover) }.hit44(14)
                Text("|").font(Ink.caption).foregroundStyle(.white.opacity(0.3))
                Button("恢复默认") { withAnimation(.snappy) { cfg = ReaderConfigStore.global() } }
                    .font(Ink.caption.weight(.medium))
                    .foregroundStyle(bookHasOwn ? .white : .white.opacity(0.4)).disabled(!bookHasOwn).hit44(14)
            }
            .padding(.top, 2)
        }
        // 不要大玻璃底板：只留一颗颗玻璃胶囊直接浮在漫画上，文字加阴影保证看得清
        .padding(.horizontal, 2).padding(.top, 2)
        .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
    }

    // 统一尺寸：所有玻璃按钮、胶囊、进度条同一个高度和字号
    // 2026-12-13 用户嫌胶囊太大：缩小一档。胶囊 32、进度条和圆按钮 40（内部 ±10 胶囊同为 32）
    static let chipHeight: CGFloat = 32
    static let barHeight: CGFloat = 40
    static let textSize: CGFloat = 12
    static let gap: CGFloat = 6

    private func langName(_ code: String) -> String {
        ["zh-Hans": "简体中文", "zh-Hant": "繁体中文", "en": "英语", "ja": "日语", "ko": "韩语"][code] ?? code
    }

    private var applyAllPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("把当前设置用于所有书？").font(Ink.headline)
            Text("画质增强、裁边、滤镜、漫画上色、翻译和双页会成为每本书的默认值。其他书单独保存的这些设置会被清除。")
                .font(Ink.sub).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button {
                ReaderConfigStore.saveGlobal(cfg); ReaderConfigStore.clearAllBooks()
                bookHasOwn = false; confirmApplyAll = false
            } label: {
                Text("应用到所有书").font(Ink.headline).frame(maxWidth: .infinity).frame(height: Self.barHeight)
            }
            .buttonStyle(.plain).nativeGlass(Capsule(), active: true).hit44(2)
        }
        .padding(16).frame(width: 260)
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)   // 849 popover 底跟随深色，白字不压浅底
        .presentationBackground { Color(red: 0.09, green: 0.10, blue: 0.22) }
    }

    // MARK: 二级选项条（滤镜）

    private func optionStrip(_ bar: OptionBar) -> some View {
        HStack(spacing: Self.gap) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Self.gap) {
                    switch bar {
                    case .filter:
                        ForEach(ReaderFilter.allCases) { f in
                            optionPill(f.rawValue, f.icon, on: cfg.filter == f) { cfg.filter = f }
                        }
                    }
                }
                .padding(.horizontal, 4)
            }
            Button { withAnimation(.snappy) { optionBar = nil } } label: {
                Image(systemName: "xmark").font(Ink.caption.weight(.semibold))
                    .frame(width: Self.chipHeight, height: Self.chipHeight).nativeGlass(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭选项条")
            .hit44(6)
        }
        .padding(4).frame(height: Self.barHeight)
        .nativeGlass(Capsule())
    }

    private func optionPill(_ t: String, _ icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy) { action() } } label: { chipLabel(t, icon, on: on, fill: false) }.buttonStyle(.plain)
    }

    // MARK: 翻译设置（底部弹出）

    private var translateSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Toggle(isOn: Binding(get: { cfg.translate != .off },
                                         set: { cfg.translate = $0 ? engine : .off })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("开启漫画自动翻译").font(Ink.headline)
                            Text("识别画面文字，把译文贴回气泡").font(Ink.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tint(.white.opacity(0.85))
                    .padding(14).nativeGlass(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    gridSection("翻译方式", [("local", "本地离线"), ("ai", "AI 翻译")],
                                selected: engine == .ai ? "ai" : "local") { v in
                        engine = v == "ai" ? .ai : .local
                        if cfg.translate != .off { cfg.translate = engine }
                    }
                    gridSection("原文语言", [("auto", "自动"), ("ja", "日语"), ("ko", "韩语"), ("en", "英语")],
                                selected: cfg.sourceLang) { cfg.sourceLang = $0 }
                    gridSection("译成", [("zh-Hans", "简体中文"), ("zh-Hant", "繁体中文"), ("en", "英语"), ("ja", "日语"), ("ko", "韩语")],
                                selected: cfg.targetLang) { cfg.targetLang = $0 }

                    Text(engine.footer).font(Ink.caption).foregroundStyle(.secondary)
                    if engine == .ai {
                        NavigationLink { AISettingsView() } label: {
                            HStack { Text("AI 服务设置").font(Ink.body); Spacer(); Image(systemName: "chevron.right").font(Ink.caption) }
                                .padding(.horizontal, 16).frame(height: Self.barHeight + 4)
                                .nativeGlass(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .navigationTitle("AI 漫画翻译").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showTranslate = false } } }
        }
        .sheetSize623(.fixed)   // 623 固定62%可上拉large
        .preferredColorScheme(.dark)
    }

    /// 网格选项（3 列），选中的是更亮的玻璃
    private func gridSection(_ title: String, _ items: [(String, String)], selected: String,
                             onPick: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Ink.sub).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.gap), count: 3), spacing: Self.gap) {
                ForEach(items, id: \.0) { v, label in
                    Button { withAnimation(.snappy) { onPick(v) } } label: {
                        HStack(spacing: 4) {
                            Text(label).font(Ink.sub.weight(.medium))
                            if v == selected { Image(systemName: "checkmark").font(Ink.tiny) }
                        }
                        .frame(maxWidth: .infinity).frame(height: Self.barHeight - 4)
                        .foregroundStyle(v == selected ? .white : .white.opacity(0.75))
                        .nativeGlass(Capsule(), active: v == selected)
                    }
                    .buttonStyle(.plain).hit44(4)
                }
            }
        }
    }

    // MARK: 自动巡航（底部弹出）

    private var cruiseSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text("每页停留多久，到时间自动翻到下一页；读到本话结尾会接着下一话。")
                    .font(Ink.caption).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.gap), count: 3), spacing: Self.gap) {
                    ForEach([(5, "快速"), (15, "标准"), (30, "慢读"), (60, "细看"), (120, "条漫"), (300, "长页")], id: \.0) { sec, note in
                        Button { withAnimation(.snappy) { cruiseSeconds = sec } } label: {
                            VStack(spacing: 2) {
                                Text("\(sec) 秒").font(Ink.headline.monospacedDigit())
                                Text(note).font(Ink.tiny).foregroundStyle(.white.opacity(0.6))
                            }
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .nativeGlass(RoundedRectangle(cornerRadius: 14, style: .continuous), active: cruiseSeconds == sec)
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack {
                    Text("微调时长").font(Ink.body)
                    Spacer()
                    Button { cruiseSeconds = max(1, cruiseSeconds - 1) } label: {
                        Image(systemName: "minus").frame(width: Self.chipHeight, height: Self.chipHeight).nativeGlass(Circle())
                    }.buttonStyle(.plain)
                    .accessibilityLabel("减少巡航时长")
                    .hit44(6)
                    Text("\(cruiseSeconds) 秒").font(Ink.headline.monospacedDigit()).frame(minWidth: 56)
                    Button { cruiseSeconds = min(600, cruiseSeconds + 1) } label: {
                        Image(systemName: "plus").frame(width: Self.chipHeight, height: Self.chipHeight).nativeGlass(Circle())
                    }.buttonStyle(.plain)
                    .accessibilityLabel("增加巡航时长")
                    .hit44(6)
                }
                Button { startCruise() } label: {
                    Label("以 \(cruiseSeconds) 秒开始巡航", systemImage: "play.fill")
                        .font(Ink.headline).frame(maxWidth: .infinity).frame(height: 48)
                        .nativeGlass(Capsule(), active: true)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
            .padding(16)
            .navigationTitle("自动巡航").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showCruise = false } } }
        }
        .sheetSize623(.fixed)   // 623 固定62%可上拉large
        .preferredColorScheme(.dark)
    }

    /// tag：开关类芯片已开时尾部显示「ON」小胶囊（位置一直预留，开关时芯片和文字都不跳）；模式三选一不显示
    private func chip(_ t: String, _ icon: String, on: Bool, tag: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) { chipLabel(t, icon, on: on, tag: tag) }.buttonStyle(.plain)
    }
    // 1.23.262 照参考视频的开关样式，颜色用墨与纸自己的朱红：
    // 未开 = 深灰半透明底 + 白字图标；已开 = 朱红淡色填充 + 1pt 朱红描边 + 朱红文字 +「ON」胶囊
    private func chipLabel(_ t: String, _ icon: String, on: Bool, trailing: String? = nil, fill: Bool = true, tag: Bool = false) -> some View {
        HStack(spacing: tag ? 3 : 4) {
            Image(systemName: icon).font(.system(size: Self.textSize))
            Text(t).font(.system(size: Self.textSize, weight: .medium)).lineLimit(1).minimumScaleFactor(0.65)
            if tag { ChipOnTag().opacity(on ? 1 : 0) }
            if let trailing { Image(systemName: trailing).font(.system(size: 10, weight: .semibold)) }
        }
        .foregroundStyle(on ? Self.chipAccentText : .white)
        .padding(.horizontal, fill ? 5 : 14)
        .frame(maxWidth: fill ? .infinity : nil).frame(height: Self.chipHeight)
        .background { Capsule().fill(Self.chipOffFill).overlay(Capsule().fill(on ? Self.chipOnFill : Color.clear)) }
        .overlay(Capsule().strokeBorder(on ? Ink.seal : Color.white.opacity(0.08), lineWidth: 1))
        .contentShape(Capsule().inset(by: -6))
        .animation(.easeOut(duration: 0.15), value: on)
    }

    // 芯片配色（墨与纸 accent = Ink.seal 朱红；文字在深底上提亮一点保证看得清）
    static let chipOffFill = Color(white: 0.16).opacity(0.78)
    static let chipOnFill = Ink.seal.opacity(0.22)
    static let chipAccentText = Ink.seal.mix(with: .white, by: 0.28)

    private var chapterSheet: some View {
        NavigationStack {
            List(liveChapters940) { ch in
                Button { goChapter940(ch.index, page: 0); showChapters = false } label: {
                    HStack {
                        Text(ch.title).foregroundStyle(Ink.ink)
                        Spacer()
                        Text("\(ch.pages.count)页").font(Ink.caption).foregroundStyle(Ink.muted)
                        if ch.index == chapterIndex { Text("正在读").font(Ink.caption).foregroundStyle(Ink.seal) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("目录 · 共\(liveChapters940.count)话")
            .navigationBarTitleDisplayMode(.inline)
        }
        .sheetSize623(.fixed)   // 623 固定62%可上拉large
    }
}
/// 小缩略图（进度条预览用），后台解码、缩到 300px
struct PageThumb: View {
    let page: PageItem
    /// 940 详情目录专用：网盘话还没打开/没缓存时只占位，
    /// 不为一张缩略图下载整话（逐话 resolve 按需，点进阅读器才下载那一话）
    var detailLazy940 = false
    @State private var img: UIImage?
    @State private var failed933 = false   // 933 缩略图读不出不再无限转圈
    @State private var placeholder940 = false
    @State private var retry940 = 0        // 940 失败点重试真重读这一页
    var body: some View {
        ZStack {
            Color.white.opacity(0.08)
            if let img { Image(uiImage: img).resizable().scaledToFit() }
            else if placeholder940 {
                Image(systemName: "book.pages").foregroundStyle(Ink.muted)
                    .accessibilityLabel("这一话还没下载，点开阅读时下载")
            } else if failed933 {
                // 940 失败给真重试（原只有警告图标，读不出就永远读不出）
                Button { retry940 += 1 } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise").foregroundStyle(.orange)
                        Text("重试").font(Ink.tiny).foregroundStyle(.orange)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("这一页加载失败，点重试")
            } else { ProgressView().tint(.white) }
        }
        .task(id: "\(page.key)|\(detailLazy940)|\(retry940)") {
            let item = page
            // 940 换页/重试先清旧图，不拿上一页的图冒充这一页（串图）；旧任务结果不写回
            img = nil; failed933 = false; placeholder940 = false
            let loaded = await Self.load940(item, detailLazy: detailLazy940)
            guard !Task.isCancelled, item == page else { return }
            img = loaded
            if loaded == nil {
                if detailLazy940, Self.isUndownloaded940(item) { placeholder940 = true }
                else { failed933 = true }
            }
        }
    }

    /// 网盘页还没打开（未 resolve）或文件夹页还没缓存 = 未下载
    private static func isUndownloaded940(_ item: PageItem) -> Bool {
        guard case .image(let rel) = item.ref, rel.hasPrefix(MYZDrive.prefix),
              let t = MYZDrive.parse(rel) else { return false }
        guard let resolved = MYZDrive.resolved(t.h) else { return true }
        if case .folder(let sid, let files) = resolved {
            return !(files.indices.contains(t.i) && ReadingFiles.isCached(sid, files[t.i]))
        }
        return false
    }

    private static func load940(_ item: PageItem, detailLazy: Bool) async -> UIImage? {
        // 940 详情目录：未下载的网盘话直接占位，绝不触发整话下载
        if detailLazy, isUndownloaded940(item) { return nil }
        if case .image(let rel) = item.ref, rel.hasPrefix(MYZDrive.prefix) {
            return await MYZDrive.thumb(item)   // 已打开的话后台解码缩到 300px
        }
        // 940 本地页降采样解码（ImageIO 缩略图），不全量解码首页原图
        return await Task.detached(priority: .userInitiated) { () -> UIImage? in
            switch item.ref {
            case .image(let rel):
                let url = Store.dir(item.book).appendingPathComponent(rel)
                guard let src = CGImageSourceCreateWithURL(url as CFURL,
                        [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: 300,
                ]
                guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
                else { return nil }
                return UIImage(cgImage: cg)
            case .pdf(let i):
                guard let f = item.pdf,
                      let doc = PDFDocument(url: Store.dir(item.book).appendingPathComponent(f)),
                      let pg = doc.page(at: i) else { return nil }
                return PageLoader.render(pg, longSide: 300)
            }
        }.value
    }
}

// MARK: - 我的

struct MeView: View {
    /// 1.23.589 我的页从主页三点弹窗进，左上返回回漫画主页（退出走底栏媒体库）
    var onBack589: (() -> Void)? = nil
    @Environment(Library.self) private var library
    @AppStorage("readMode") private var mode: ReadMode = .manga
    @AppStorage("autoMatch") private var autoMatch = true
    @State private var confirmClear = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    // 969 分镜纸底：头像墨圆 + 纸字，标题墨、副题 muted
                    Text("读").font(.system(size: 22, weight: .semibold)).foregroundStyle(Ink.paper)
                        .frame(width: 56, height: 56).background(Ink.ink, in: Circle())
                    VStack(alignment: .leading, spacing: 6) {
                        Text("我的书库").font(Ink.title).foregroundStyle(Ink.ink)
                        Text("\(library.books.count) 本 · 在读 \(library.reading.count) · 收藏 \(library.favorited.count)")
                            .font(Ink.body).foregroundStyle(Ink.muted)
                    }
                }
                .padding(.top, 2)   // 575 上方加了返回钮行，原 14 收掉

                group {
                    row("默认阅读模式") {
                        Picker("", selection: $mode) {
                            ForEach(ReadMode.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented).frame(width: 152)
                    }
                    Divider().overlay(Ink.line)
                    link("AI 上色", value: MYZModels.shared.state(.colorize) == .ready ? "模型已就绪" : "未下载模型") { ColorServiceView() }
                    Divider().overlay(Ink.line)
                    link("AI 翻译服务", value: "") { AISettingsView() }
                    Divider().overlay(Ink.line)
                    row("导入时联网匹配封面简介") { Toggle("", isOn: $autoMatch).labelsHidden().tint(Ink.seal) }
                }

                group {
                    link("WebDAV 服务器", value: "\(DAVServers.shared.list.count) 个") { WebDAVServersView() }
                    Divider().overlay(Ink.line)
                    row("书库占用") { Text(library.totalBytes.fileSizeText).foregroundStyle(Ink.muted) }
                    Divider().overlay(Ink.line)
                    Button { confirmClear = true } label: {
                        // 语义红保留，深底上提亮一点保证看得清
                        row("清除阅读记录") { Image(systemName: "trash").foregroundStyle(Ink.seal) }
                            .foregroundStyle(Ink.seal)
                    }
                    .buttonStyle(.plain)
                }

                Text("支持 ZIP / CBZ · RAR / CBR · EPUB · PDF · 图片文件夹\n共享文件夹：文件 › 我的 \(Device.isPad ? "iPad" : "iPhone") › 漫画")   // 978 iPad 文案不写 iPhone
                    .font(Ink.caption).foregroundStyle(Ink.muted).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                Text("墨与纸 · 漫画导入阅读 · 版本 2.0").font(Ink.caption).foregroundStyle(Ink.muted).frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 16).padding(.top, 64).padding(.bottom, 16)   // 626 固定顶钮底46+18
            .frame(maxWidth: Device.isPad ? 800 : .infinity)   // 978 我的书库封顶800居中，手机不变
            .frame(maxWidth: .infinity)
        }
        .overlay(alignment: .topLeading) {   // 626 我的返回钮固定安全区顶+6、左16（原容器16+8叠加+24）
            Button { onBack589?() } label: {
                MangaTopCircle580 { MangaTopBack580() }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回漫画主页")
            .hit44(2)
            .padding(.leading, 16).padding(.top, 6)
        }
        .background(MangaPaperBackground())   // 969 我的书库分镜纸（原海军蓝）
        .environment(\.colorScheme, .light)   // 969 分段控件/开关/确认框按浅纸渲染（原深色环境白字压纸）
        .toolbarColorScheme(.light, for: .navigationBar)   // 969 推入子页标题/返回深字
        .onAppear { MangaPopup579.shared.darkBar659 = false }   // 969 分镜纸浅底，底栏深字
        .onDisappear { MangaPopup579.shared.darkBar659 = false }   // 推入纸面子页/回主页切回深字
        .toolbar(.hidden, for: .navigationBar)
        .confirmationDialog("确定清除所有阅读记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清除", role: .destructive) { withAnimation { library.clearProgress() } }
            Button("取消", role: .cancel) {}
        } message: { Text("导入的漫画会保留。") }
    }

    private func group<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        // 969 分镜纸上弱玻璃：88%白衬+清玻璃同 MangaSoftGlass533 口径，墨色细边
        VStack(spacing: 0) { c() }
            .background { MangaSoftGlass533(shape: RoundedRectangle(cornerRadius: 15, style: .continuous)) }
            .overlay { RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Ink.line, lineWidth: 0.8) }
    }

    private func row<T: View>(_ title: String, @ViewBuilder trailing: () -> T) -> some View {
        HStack { Text(title).foregroundStyle(Ink.ink); Spacer(); trailing() }
            .padding(.horizontal, 14).frame(minHeight: 48)
    }

    private func link<D: View>(_ title: String, value: String, @ViewBuilder destination: @escaping () -> D) -> some View {
        // 969 子页全是分镜纸浅底：导航栏标题/返回钉深字（含 WebDAV，不逐页改）
        NavigationLink(destination: { destination().toolbarColorScheme(.light, for: .navigationBar) }) {
            row(title) {
                Text(value).foregroundStyle(Ink.muted)
                Image(systemName: "chevron.right").font(Ink.sub).foregroundStyle(Ink.muted.opacity(0.6))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

#Preview { MYZRootView().environment(Library()) }


/// 阅读器芯片尾部「ON」小胶囊（1.23.262）
struct ChipOnTag: View {
    var body: some View {
        Text("ON").font(.system(size: 8, weight: .bold)).foregroundStyle(ReaderView.chipAccentText)
            .padding(.horizontal, 3).frame(height: 13)
            .background(Ink.seal.opacity(0.3), in: Capsule())
            .fixedSize()
    }
}

// MARK: - 阅读器原生玻璃
// 阅读器工具栏用液态玻璃 2.0 真清玻璃（iOS 26 glassEffect Glass.clear，玻璃在内容之下），选中态是更亮的清玻璃染色。
// iOS 17–25 退回系统材质。需要 Xcode 26 SDK 编译。
extension View {
    @ViewBuilder
    func nativeGlass<S: Shape>(_ shape: S, active: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(active ? Glass.clear.tint(.white.opacity(0.28)).interactive() : Glass.clear.interactive(), in: shape)
        } else {
            self.background(active ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(.ultraThinMaterial), in: shape)
                .overlay(shape.stroke(.white.opacity(active ? 0.4 : 0.14), lineWidth: 0.8))
        }
    }
}


// MARK: - 阅读设置（按书记住）

/// 阅读器画面设置。每本书改过就单独存一份；「应用到所有书」把它设为默认并清掉各书单独存的。
struct ReaderConfig: Codable, Equatable {
    var enhance = false
    var autoCrop = true
    var colorize = false          // 1.23.256 ColorUNet-Manga 上色开关（替代 colorStyle 画风）
    var filter: ReaderFilter = .original
    var translate: TranslateMode = .off
    var sourceLang = "auto"
    var targetLang = "zh-Hans"
    var doublePage = false

    init() {}

    private enum CodingKeys: String, CodingKey {
        case enhance, autoCrop, colorize, colorStyle, filter, translate, sourceLang, targetLang, doublePage
    }

    /// 缺的键用默认值；旧版存的 colorStyle（"原图" / "赛璐璐" / "水彩" / "厚涂" / "复古印刷"）迁移成开 / 关
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enhance = try c.decodeIfPresent(Bool.self, forKey: .enhance) ?? false
        autoCrop = try c.decodeIfPresent(Bool.self, forKey: .autoCrop) ?? true
        if let on = try? c.decodeIfPresent(Bool.self, forKey: .colorize) {
            colorize = on
        } else {
            colorize = ReaderConfig.legacyColorOn((try? c.decodeIfPresent(String.self, forKey: .colorStyle)) ?? nil)
        }
        filter = (try? c.decodeIfPresent(ReaderFilter.self, forKey: .filter)) ?? .original
        translate = (try? c.decodeIfPresent(TranslateMode.self, forKey: .translate)) ?? .off
        sourceLang = try c.decodeIfPresent(String.self, forKey: .sourceLang) ?? "auto"
        targetLang = try c.decodeIfPresent(String.self, forKey: .targetLang) ?? "zh-Hans"
        doublePage = try c.decodeIfPresent(Bool.self, forKey: .doublePage) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enhance, forKey: .enhance)
        try c.encode(autoCrop, forKey: .autoCrop)
        try c.encode(colorize, forKey: .colorize)
        try c.encode(filter, forKey: .filter)
        try c.encode(translate, forKey: .translate)
        try c.encode(sourceLang, forKey: .sourceLang)
        try c.encode(targetLang, forKey: .targetLang)
        try c.encode(doublePage, forKey: .doublePage)
    }

    static func legacyColorOn(_ style: String?) -> Bool {
        guard let style, !style.isEmpty else { return false }
        return style != "原图"
    }
}
extension TranslateMode: Codable {}

enum ReaderConfigStore {
    private static let globalKey = "reader.defaults"
    private static let bookPrefix = "reader.book."
    private static var ud: UserDefaults { .standard }

    static func global() -> ReaderConfig {
        if let d = ud.data(forKey: globalKey), let c = try? JSONDecoder().decode(ReaderConfig.self, from: d) { return c }
        // 第一次：从旧版的单项设置迁移过来
        var c = ReaderConfig()
        if ud.object(forKey: "enhance") != nil { c.enhance = ud.bool(forKey: "enhance") }
        if ud.object(forKey: "autoCrop") != nil { c.autoCrop = ud.bool(forKey: "autoCrop") }
        if let v = ud.string(forKey: "colorStyle") { c.colorize = ReaderConfig.legacyColorOn(v) }
        if let v = ud.string(forKey: "targetLang") { c.targetLang = v }
        if ud.object(forKey: "doublePage") != nil { c.doublePage = ud.bool(forKey: "doublePage") }
        return c
    }
    static func saveGlobal(_ c: ReaderConfig) { ud.set(try? JSONEncoder().encode(c), forKey: globalKey) }

    static func book(_ id: UUID) -> ReaderConfig? {
        guard let d = ud.data(forKey: bookPrefix + id.uuidString) else { return nil }
        return try? JSONDecoder().decode(ReaderConfig.self, from: d)
    }
    static func saveBook(_ id: UUID, _ c: ReaderConfig) { ud.set(try? JSONEncoder().encode(c), forKey: bookPrefix + id.uuidString) }
    static func clearBook(_ id: UUID) { ud.removeObject(forKey: bookPrefix + id.uuidString) }
    static func clearAllBooks() {
        for k in ud.dictionaryRepresentation().keys where k.hasPrefix(bookPrefix) { ud.removeObject(forKey: k) }
    }
}

// MARK: - 滤镜（本机实时，不联网、不跑模型）

enum ReaderFilter: String, CaseIterable, Identifiable, Codable {
    case original = "原始", ink = "纯正墨感", deyellow = "智能去黄", warm = "暖色护眼", night = "暗夜柔光", eink = "电子墨水"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .original: "circle.slash"
        case .ink:      "drop.fill"
        case .deyellow: "wand.and.stars"
        case .warm:     "sun.max"
        case .night:    "moon"
        case .eink:     "doc.plaintext"
        }
    }
}

extension View {
    /// 用 SwiftUI 自带的颜色调整实现，GPU 实时渲染，翻页不卡
    @ViewBuilder
    func readerFilter(_ f: ReaderFilter) -> some View {
        switch f {
        case .original: self
        case .ink:      self.grayscale(1).contrast(1.35)                         // 黑更黑、灰阶更干净
        case .deyellow: self.saturation(0).brightness(0.04).contrast(1.12)       // 去掉扫描纸发黄
        case .warm:     self.colorMultiply(Color(red: 1.0, green: 0.93, blue: 0.80)) // 降蓝光
        case .night:    self.grayscale(1).colorInvert().brightness(-0.06).contrast(0.92) // 黑底白字，夜里不刺眼
        case .eink:     self.grayscale(1).contrast(1.7).brightness(0.05)         // 像墨水屏的高对比
        }
    }
}
