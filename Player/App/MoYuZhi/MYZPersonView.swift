import SwiftUI

// 1.23.270 墨与纸：详情页封面放大转场 + 作者页 + 继续阅读卡片样式（用户授权的界面破例，只这三项；墨与纸其它界面不动）
// - 转场 id「c|排|书 id」：书架 mshelf / 列表 mlist / 继续阅读 mcont / 作者页 mperson#页实例；Namespace 在 MYZRootView 书架栈根
// - 作者页仿歌手页（MusicArtistView / BookPersonView），配色字号沿用墨与纸（米白纸 + 墨黑 + 朱红，Ink 字号表）：
//   顶部大图（该作者第一本书的封面，后台缩图解码、淡入）0.5x 视差缩小淡出、名字随滚动缩小淡出、顶栏小标题淡入 + 毛玻璃；
//   背景 1.23.573 改与音乐歌手页同一套 CinematicArtworkBackgroundEngine（主色/辅助/点缀取色、
//   模糊扩散、自动暗罩、交叉淡入）；漫画无作者大图来源，喂图同 510 口径用页面上方大图
//   （该作者第一本封面），加载失败兜底第二本封面，无作品清引擎露黑底；前景白字不变；
//   下面同一作者的漫画，点封面 zoom 进详情。
// - 署名拆分 MYZPeople：按 / 、 , ; & | × 和前后带空格的 x 拆，去「作画 / 原作 / 著」等角色前后缀；
//   比较键 ReadingPeople.keys（YUEZhFold 简繁折叠 + 括号别名）。只读墨与纸自己的书库

/// 带转场来源的详情页路由（只放 id 和来源串，压栈很轻）
struct MYZBookRoute: Hashable {
    let id: UUID
    let src: String
}

/// 1.23.487 作者页路由：详情↔作者页互推递归时靠栈根（ShelfView home 实例，MangaBookRoute486）单份注册，
/// 详情页不再每层挂 item 推送
struct MYZPersonRoute: Hashable {
    let name: String
}

enum MYZZoom {
    static func src(_ id: UUID, _ row: String) -> String { "c|" + row + "|" + id.uuidString }
    static func route(_ id: UUID, _ row: String) -> MYZBookRoute { MYZBookRoute(id: id, src: src(id, row)) }
}

enum MYZPeople {
    /// 一串署名拆成人名：「ONE / 村田雄介（作画）」「原作：A × 作画：B」→ ONE、村田雄介 / A、B
    static func names(_ credit: String?) -> [String] {
        guard var s = credit?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return [] }
        for sep in [" x ", " X ", " ｘ ", "×", "✕"] { s = s.replacingOccurrences(of: sep, with: "/") }
        let parts = s.components(separatedBy: CharacterSet(charactersIn: "/／、,，;；&＆|｜\n"))
        let roles = "原作|作画|作畫|漫画|漫畫|原案|脚本|劇本|剧本|构成|構成|著"
        var out: [String] = []
        var seen = Set<String>()
        for p in parts {
            var n = p.trimmingCharacters(in: .whitespacesAndNewlines)
            // 前缀「原作：」「作画:」
            if let r = n.range(of: "^(" + roles + ")\\s*[:：]\\s*", options: .regularExpression) { n.removeSubrange(r) }
            // 括号角色「（作画）」「(原作)」「【著】」
            if let r = n.range(of: "\\s*[（(\\[【〔](" + roles + ")[）)\\]】〕]$", options: .regularExpression) { n.removeSubrange(r) }
            // 行尾后缀「作画」「原作」「著」（剩下至少 1 个字才去）
            if let r = n.range(of: "\\s*(" + roles + ")$", options: .regularExpression),
               n.distance(from: n.startIndex, to: r.lowerBound) >= 1 { n.removeSubrange(r) }
            n = n.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !n.isEmpty, !YUEZhFold.isPlaceholderAuthor(n) else { continue }
            if seen.insert(YUEZhFold.fold(n)).inserted { out.append(n) }
        }
        return out
    }
}

/// 作者页（name = 详情页上点的那一个人名）
struct MYZPersonView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let name: String
    @State private var scroll = ArtistHeaderScroll()
    @State private var shown = false
    /// 本页实例标记：栈里同一作者的页面出现两次也不会有两个同 id 的 zoom 来源
    @State private var scope = String(UUID().uuidString.prefix(6))
    /// 1.23.573 作者页自有引擎（模糊半径同歌手页默认 22；不抢音乐共享引擎，
    /// 进出作者页不改音乐主页/歌手/专辑/播放背景）
    @StateObject private var bgEngine573 = CinematicArtworkBackgroundEngine()
    @State private var memo940 = MangaMemo940()   // 940 滚动每帧不重汇集作品
    @Environment(\.horizontalSizeClass) private var hSize978
    @State private var personWidth978: CGFloat = 0   // 978 作品区实测宽，MangaGridLayout 按宽算列

    var body: some View {
        let w: (items: [Book], names: [String]) = memo940.get(
            "person", key: mangaFingerprint940(library.books) + "|" + name) {
            ReadingPeople.collect(library.books, people: { MYZPeople.names($0.author) }, for: [name])
        }
        let title = w.names.first ?? name
        let hero = w.items.first
        let heroH = min(Device.windowSize.width * 0.92, 520)   // 1.23.460 收一档
        // 1.23.573 喂图：上方大图（第一本封面）优先，失败兜底第二本；revision 带 coverVersion，
        // 换封面后背景跟着重新取色
        let bgSource573 = hero.map { ArtworkSource.localFile(Store.cover($0.id), revision: "\($0.coverVersion ?? 0)") }
        let bgFallback573 = w.items.dropFirst().first.map {
            ArtworkSource.localFile(Store.cover($0.id), revision: "\($0.coverVersion ?? 0)")
        }
        ZStack(alignment: .top) {
            // 1.23.573 与音乐歌手页同一套引擎背景 + 顶部轻压暗（同歌手页，
            // 状态栏/返回圆钮在亮封面上仍看得清）；布局内容不动，只换背景层
            ZStack {
                CinematicArtworkBackground(engine: bgEngine573)
                    .task(id: (hero?.id.uuidString ?? "") + "|" + "\(hero?.coverVersion ?? 0)") {
                        if let bgSource573 {
                            await bgEngine573.setArtwork(bgSource573, fallback: bgFallback573)
                        } else {
                            bgEngine573.clear() // 无作品不留上一页背景
                        }
                    }
                LinearGradient(stops: [.init(color: .black.opacity(0.22), location: 0),
                                       .init(color: .clear, location: 0.16)],
                               startPoint: .top, endPoint: .bottom)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ReadingHeroImage(url: hero.map { Store.cover($0.id) }, placeholder: NeutralNavy447.mid, version: hero?.coverVersion ?? 0)
                        .containerRelativeFrame(.horizontal)
                        .frame(height: heroH)
                        .clipped()
                        .mask(LinearGradient(stops: [.init(color: .white, location: 0.55), .init(color: .clear, location: 1)],
                                             startPoint: .top, endPoint: .bottom))
                        .modifier(ArtistParallaxHero(height: heroH))
                    VStack(spacing: 8) {
                        Text(title).font(Ink.large).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.6)
                            .multilineTextAlignment(.center)
                            .modifier(MusicHeaderTitle())
                            .musicStagger(shown, 0, reduceMotion)
                        Text("\(w.items.count) 本").font(Ink.body).foregroundStyle(.white.opacity(0.62))
                            .musicStagger(shown, 1, reduceMotion)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16).padding(.top, -62)

                    if w.items.isEmpty {
                        Text("没有找到这位作者的其它漫画").font(Ink.caption).foregroundStyle(.white.opacity(0.62))
                            .frame(maxWidth: .infinity).padding(.top, 40)
                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                            SectionTitle(text: "作品")
                            grid(w.items)
                        }
                        .padding(.horizontal, 16).padding(.top, 22)
                        .frame(maxWidth: Device.isPad ? 1120 : .infinity)   // 978 作者页作品区封顶1120居中，手机不变
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                            if abs(w - personWidth978) > 0.5 { personWidth978 = w }
                        }
                        .frame(maxWidth: .infinity)
                        .musicStagger(shown, 2, reduceMotion)
                    }
                    if w.names.count > 1 {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionTitle(text: "名字写法")
                            Text(w.names.joined(separator: "  ·  ")).font(Ink.sub).foregroundStyle(.white)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("书架署名里这些写法都归到这一页。").font(Ink.caption).foregroundStyle(.white.opacity(0.55))
                        }
                        .padding(.horizontal, 16).padding(.top, 22)
                        .frame(maxWidth: Device.isPad ? 1120 : .infinity, alignment: .leading)   // 978 名字写法与作品区同宽1120
                        .frame(maxWidth: .infinity)
                        .musicStagger(shown, 3, reduceMotion)
                    }
                }
                .padding(.bottom, 32)
            }
            .ignoresSafeArea(edges: .top)
            .onScrollGeometryChange(for: CGFloat.self) { g in
                (g.contentOffset.y + g.contentInsets.top).rounded()
            } action: { _, y in
                scroll.update(y, hero: heroH)
            }
            ArtistTopGlass(scroll: scroll)
        }
        .hideTopEdge()
        // 同详情页：不用系统导航栏，浮一个顶角圆钮返回（580 统一设计），中间是随滚动淡入的小标题
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .top) {
            ZStack {
                ReadingPersonTitle(scroll: scroll, name: title, color: .white)
                HStack {
                    Button { dismiss() } label: {
                        MangaTopCircle580 { MangaTopBack580() } // 580 全页顶角统一设计（白圆黑箭头，引擎背景上同样清楚）
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回")
                    .hit44(2)
                    Spacer()
                }
            }
            .padding(.horizontal, 16).padding(.top, 6)   // 626 安全区顶+6、左右16
        }
        .mangaDeleteDialogs940()   // 940 删源确认在当前页弹（作者页也登记栈顶）
        .onAppear { if !shown { shown = true }; MangaPopup579.shared.darkBar659 = true }   // 659 作者引擎深底，底栏白字
        .onDisappear { MangaPopup579.shared.darkBar659 = false }   // 推详情/返回切回纸面深字
    }

    /// 同书架：手机一行 4 本，iPad 按实测宽多列（978 MangaGridLayout，原定死5列退役；
    /// 分屏窄窗回4列），封面底部朱红进度，下面书名 + 进度 / 格式页数
    private func grid(_ books: [Book]) -> some View {
        let row = "mperson#" + scope
        let columns = MangaGridLayout.columns(width: personWidth978, regular: Device.isPad && hSize978 == .regular,   // 983 手机横屏恒4列原样
                                              phone: 4, target: 118, spacing: 12)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
            ForEach(Array(books.enumerated()), id: \.element.id) { i, b in
                NavigationLink(value: MYZZoom.route(b.id, row)) {
                    VStack(alignment: .leading, spacing: 6) {
                        Cover(book: b, radius: 4, progress: library.fraction(b), badge: true)
                            .bookZoomSource(MYZZoom.src(b.id, row), corner: 4)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(b.title).font(Ink.caption.bold()).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
                            if let p = library.progressText(b) {
                                Text(p).font(Ink.tiny).foregroundStyle(Ink.seal.mix(with: .white, by: 0.30)).lineLimit(1) // 语义红保留，深底提亮
                            } else {
                                Text("\(b.format.rawValue) · \(b.pageCount)页").font(Ink.tiny).foregroundStyle(.white.opacity(0.55))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .buttonStyle(.plain)
                // 1.23.572 作者页原无长按：补系统 contextMenu 收藏/移出（删除需确认弹窗，
                // 本页无此基础设施，仍走书架长按/详情页；contextMenu 不与点按推页冲突）
                .contextMenu {
                    Button { library.toggleFavorite(b) } label: {
                        Label(b.favorite ? "移出收藏" : "收藏", systemImage: b.favorite ? "heart.slash" : "heart")
                    }
                }
                .musicRowIn(shown, i, reduceMotion)
            }
        }
    }
}
