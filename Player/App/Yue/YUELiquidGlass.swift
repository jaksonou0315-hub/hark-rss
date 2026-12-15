import SwiftUI

// 1.23.274 阅「液态玻璃 2.0」：共用的配色、玻璃、背景、细线进度、竖排文字、印章、金色枯笔圆相。
// 只给阅（电子书）用；墨与纸 / 有声书 / 影视 / 音乐不引用。
// 图片一律不在 body 里解码、取色：封面在 .task 里后台读（YUECoverArt.loadImage），body 只查缓存。

// MARK: - 配色

enum YUEInk {
    /// 象牙白（正文 / 标题）
    static let ivory = Color(red: 0.992, green: 0.961, blue: 0.906)
    /// 金（小标题、数字强调、细线）
    static let gold = Color(red: 0.882, green: 0.737, blue: 0.494)
    /// 暗金（浅底上的金色文字、圆相起笔）
    static let darkGold = Color(red: 0.690, green: 0.537, blue: 0.310)
    /// 朱红（主按钮、选中、印章）
    static let vermilion = Color(red: 0.800, green: 0.247, blue: 0.157)
    /// 浅朱（深底上的朱红文字）
    static let vermilionLight = Color(red: 0.957, green: 0.502, blue: 0.396)
    /// 玻璃的暖粉象牙染色
    static let glassTint = Color(red: 1.0, green: 0.902, blue: 0.867).opacity(0.16)
    /// 主按钮的朱红玻璃染色
    static let vermilionTint = Color(red: 0.800, green: 0.247, blue: 0.157).opacity(0.72)
    /// 无封面时的暖棕底
    static let warmBase = Color(red: 0.235, green: 0.184, blue: 0.165)

    /// 玻璃边缘的细高光（左上亮、右下带一点金）
    static var rim: LinearGradient {
        LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.10), gold.opacity(0.30)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func serif(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        Font.system(size: size, weight: weight, design: .serif)
    }
}

// MARK: - 玻璃

extension View {
    /// Liquid Glass（iOS 26 glassEffect），旧系统退回 ultraThinMaterial；都带暖色染色 + 细高光描边
    @ViewBuilder
    func yueGlass<S: Shape>(_ shape: S, tint: Color = YUEInk.glassTint, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape)
                .overlay { shape.stroke(YUEInk.rim, lineWidth: 0.8).allowsHitTesting(false) }
        } else {
            self.background {
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(tint))
            }
            .overlay { shape.stroke(YUEInk.rim, lineWidth: 0.8).allowsHitTesting(false) }
        }
    }

    /// 很高的面板（目录）用的轻玻璃：背景本身已经是模糊封面，只叠半透明暖色 + 高光描边，不做实时模糊
    func yuePlainGlass<S: Shape>(_ shape: S) -> some View {
        self.background {
            shape.fill(Color.black.opacity(0.20))
                .overlay(shape.fill(YUEInk.glassTint))
        }
        .overlay { shape.stroke(YUEInk.rim, lineWidth: 0.8).allowsHitTesting(false) }
    }
}

// MARK: - 背景：当前这本书的封面，铺满全屏（scaledToFill + clipped，不变形）、重度模糊、压暗

struct YUECoverBackdrop: View {
    let book: YUEBook?
    @State private var loaded: UIImage?
    @State private var loadedKey: String?

    private var key: String? { book?.coverURL?.path }

    var body: some View {
        GeometryReader { g in
            ZStack {
                baseColor
                imageLayer(g.size)
                scrim
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: key) { await load() }
    }

    private var baseColor: Color {
        if let book { return Color(hex: book.coverHex) }
        return YUEInk.warmBase
    }

    private var shownImage: UIImage? {
        if let book, let c = YUECoverArt.cachedImage(for: book) { return c }
        if let k = key, loadedKey == k { return loaded }
        return nil
    }

    @ViewBuilder private func imageLayer(_ size: CGSize) -> some View {
        if let img = shownImage {
            Image(uiImage: img)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipped()
                .blur(radius: 34, opaque: true)
                .transition(.opacity)
        }
    }

    /// 压暗：整体一层 + 上下渐深，象牙白文字在任何封面上都看得清
    private var scrim: some View {
        ZStack {
            Color.black.opacity(0.30)
            LinearGradient(colors: [Color.black.opacity(0.28), Color.clear, Color.black.opacity(0.38)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    private func load() async {
        guard let book, let k = key, YUECoverArt.cachedImage(for: book) == nil else { return }
        let img = await YUECoverArt.loadImage(for: book)
        guard !Task.isCancelled, let img else { return }
        withAnimation(.easeOut(duration: 0.35)) {
            loaded = img
            loadedKey = k
        }
    }
}

// MARK: - 细线进度（1.5pt）

struct YUEHairline: View {
    let value: Double
    var tint: Color = YUEInk.gold
    var height: CGFloat = 1.5

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(YUEInk.ivory.opacity(0.18))
                Capsule().fill(tint).frame(width: g.size.width * CGFloat(clamped))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    private var clamped: Double { max(0, min(1, value)) }
}

/// 金色发丝分隔线
struct YUEGoldRule: View {
    var opacity: Double = 0.45
    var body: some View {
        Rectangle()
            .fill(LinearGradient(colors: [YUEInk.gold.opacity(0), YUEInk.gold.opacity(opacity), YUEInk.gold.opacity(0)],
                                 startPoint: .leading, endPoint: .trailing))
            .frame(height: 0.8)
            .accessibilityHidden(true)
    }
}

// MARK: - 印章

struct YUESeal: View {
    var text: String = "书"
    var size: CGFloat = 22

    var body: some View {
        Text(text)
            .font(YUEInk.serif(size * 0.62, .bold))
            .foregroundStyle(YUEInk.ivory)
            .frame(width: size, height: size)
            .background(YUEInk.vermilion.opacity(0.88), in: RoundedRectangle(cornerRadius: size * 0.16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.16, style: .continuous)
                .stroke(YUEInk.ivory.opacity(0.35), lineWidth: 0.6))
            .accessibilityHidden(true)
    }
}

// MARK: - 玻璃小圆钮（44×44）

struct YUEGlassCircle: View {
    let systemName: String
    var active: Bool = false

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(active ? YUEInk.ivory : YUEInk.gold)
            .frame(width: 44, height: 44)
            .yueGlass(Circle(), tint: active ? YUEInk.vermilionTint : YUEInk.glassTint)
            .contentShape(Circle())
    }
}

// MARK: - 主按钮：朱红玻璃胶囊（高 44）

struct YUEVermilionButtonStyle: ButtonStyle {
    var minWidth: CGFloat? = nil

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(YUEInk.serif(17, .semibold))
            .foregroundStyle(YUEInk.ivory)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 24)
            .frame(minWidth: minWidth, minHeight: 44)
            .yueGlass(Capsule(), tint: YUEInk.vermilionTint, interactive: true)
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - 金色枯笔圆相（阅读目标）：弧长 = 今日分钟 / 目标，满了也留一个缺口

struct YUEEnso: View {
    let progress: Double
    var lineWidth: CGFloat = 10

    /// 缺口占整圈的比例
    private var gap: Double { 0.08 }

    var body: some View {
        let reach: Double = max(0, min(1, progress)) * (1 - gap)
        ZStack {
            track
            brush(CGFloat(reach))
        }
        .rotationEffect(.degrees(-76))
        .animation(.easeOut(duration: 0.6), value: reach)
        .accessibilityHidden(true)
    }

    private var track: some View {
        Circle()
            .trim(from: 0, to: CGFloat(1 - gap))
            .stroke(YUEInk.gold.opacity(0.16), style: StrokeStyle(lineWidth: 2, lineCap: .round))
    }

    /// 主笔 + 内外两道断续的「飞白」细笔，像干笔扫过
    @ViewBuilder private func brush(_ reach: CGFloat) -> some View {
        let gradient = AngularGradient(colors: [YUEInk.darkGold, YUEInk.gold, YUEInk.gold.opacity(0.75)],
                                       center: .center)
        Circle()
            .trim(from: 0, to: reach)
            .stroke(gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
        Circle()
            .inset(by: -lineWidth * 0.45)
            .trim(from: 0, to: reach * 0.97)
            .stroke(YUEInk.gold.opacity(0.55), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [7, 3, 2, 4]))
        Circle()
            .inset(by: lineWidth * 0.45)
            .trim(from: min(0.02, reach), to: reach)
            .stroke(YUEInk.darkGold.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [11, 4, 3, 5]))
    }
}

// MARK: - 年度刻度（目标几本就几道）

struct YUEYearTicks: View {
    let done: Int
    let total: Int

    var body: some View {
        Canvas { ctx, size in
            let n: Int = max(total, 1)
            let step: CGFloat = size.width / CGFloat(n)
            for i in 0..<n {
                let x: CGFloat = step * (CGFloat(i) + 0.5)
                var p = Path()
                p.move(to: CGPoint(x: x, y: 0))
                p.addLine(to: CGPoint(x: x, y: size.height))
                let filled: Bool = i < done
                let color: Color = filled ? YUEInk.gold : YUEInk.ivory.opacity(0.30)
                ctx.stroke(p, with: .color(color), lineWidth: filled ? 2 : 1.2)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 竖排文字
// 汉字一个一个竖着排；连在一起的英文 / 数字整段转 90° 横躺着排（同中文竖排书的做法）。
// 给了可用高度时自动缩小字号，最小号还放不下就截断，末尾加竖排省略号「︙」。

enum YUEVertical {
    struct Token {
        let text: String
        let upright: Bool
    }

    struct Fitted {
        let tokens: [Token]
        let size: CGFloat
    }

    static func tokens(_ s: String) -> [Token] {
        var out: [Token] = []
        var latin = ""
        // 英文按空格拆成单词，每个单词一段横躺（截断时按词截，不会整段消失）
        func flush() {
            for w in latin.split(separator: " ") where !w.isEmpty {
                out.append(Token(text: String(w), upright: false))
            }
            latin = ""
        }
        for ch in s {
            if ch.isNewline { flush(); continue }
            if ch.isASCII {
                latin.append(ch)
            } else {
                flush()
                if !ch.isWhitespace { out.append(Token(text: String(ch), upright: true)) }
            }
        }
        flush()
        return out
    }

    /// 一个字符位的竖向长度（汉字 = 1 个字号；横躺的英文按每字约 0.62 个字号）
    static func length(_ t: Token, _ size: CGFloat) -> CGFloat {
        t.upright ? size : CGFloat(t.text.count) * size * 0.62
    }

    static func total(_ ts: [Token], _ size: CGFloat, _ gap: CGFloat) -> CGFloat {
        let sum: CGFloat = ts.reduce(CGFloat(0)) { $0 + length($1, size) }
        return sum + gap * size * CGFloat(max(ts.count - 1, 0))
    }

    static func fit(_ s: String, size: CGFloat, minSize: CGFloat, maxLength: CGFloat, gap: CGFloat) -> Fitted {
        let ts = tokens(s)
        guard maxLength.isFinite, maxLength > 0 else { return Fitted(tokens: ts, size: size) }
        var f: CGFloat = size
        while f > minSize && total(ts, f, gap) > maxLength { f -= 1 }
        if total(ts, f, gap) <= maxLength { return Fitted(tokens: ts, size: f) }
        // 最小号也放不下：截断 + 「︙」
        var kept: [Token] = []
        let ellipsis = Token(text: "︙", upright: true)
        for t in ts {
            let next = kept + [t, ellipsis]
            if total(next, f, gap) > maxLength { break }
            kept.append(t)
        }
        if kept.isEmpty, let first = ts.first { kept.append(first) }    // 一个词都放不下时至少留第一个词
        kept.append(ellipsis)
        return Fitted(tokens: kept, size: f)
    }
}

/// 把子视图（已 rotationEffect 90°）按转过来的宽高参与布局
struct YUERotate90: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let s = subviews.first else { return .zero }
        let sz = s.sizeThatFits(.unspecified)
        return CGSize(width: sz.height, height: sz.width)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let s = subviews.first else { return }
        let sz = s.sizeThatFits(.unspecified)
        s.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(sz))
    }
}

struct YUEVerticalText: View {
    let text: String
    var size: CGFloat = 17
    var weight: Font.Weight = .regular
    var color: Color = YUEInk.ivory
    /// 可用高度（.infinity = 不限）
    var maxLength: CGFloat = .infinity
    var minSize: CGFloat = 12
    /// 字距（字号的倍数）
    var gap: CGFloat = 0.08

    var body: some View {
        let fitted = YUEVertical.fit(text, size: size, minSize: min(minSize, size), maxLength: maxLength, gap: gap)
        VStack(spacing: fitted.size * gap) {
            ForEach(Array(fitted.tokens.enumerated()), id: \.offset) { _, t in
                token(t, fitted.size)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }

    @ViewBuilder private func token(_ t: YUEVertical.Token, _ s: CGFloat) -> some View {
        if t.upright {
            Text(t.text)
                .font(YUEInk.serif(s, weight))
                .foregroundStyle(color)
                .frame(width: s * 1.2, height: s)
        } else {
            YUERotate90 {
                Text(t.text)
                    .font(YUEInk.serif(s, weight))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .fixedSize()
                    .rotationEffect(.degrees(90))
            }
        }
    }
}

// MARK: - 书库数据小工具（iPhone 主页 / 书架共用）

/// iPhone 主页「显示更多」推入的书架页
enum YUEShelfRoute: Hashable {
    case shelf
}

/// 书架网格的一行（3 本）
struct YUEBookRow: Identifiable {
    let id: UUID
    let books: [YUEBook]

    static func rows(_ books: [YUEBook], columns: Int) -> [YUEBookRow] {
        var out: [YUEBookRow] = []
        var i = 0
        while i < books.count {
            let slice = Array(books[i..<min(i + columns, books.count)])
            out.append(YUEBookRow(id: slice[0].id, books: slice))
            i += columns
        }
        return out
    }
}

extension YUELibrary {
    /// 书架分类（同 iPad 侧边栏）
    func booksOnShelf(_ s: YUEShelf) -> [YUEBook] {
        switch s {
        case .all: return books
        case .reading: return books.filter { let p = percent(of: $0); return p > 0 && p < 0.99 }
        case .unread: return books.filter { percent(of: $0) == 0 }
        case .done: return books.filter { percent(of: $0) >= 0.99 }
        }
    }

    /// 全部书按最近阅读排序（读过的按最后阅读时间，未读的按加入时间）
    var recentOrder: [YUEBook] {
        books.sorted { a, b in
            let ra = progress[a.id]?.lastRead
            let rb = progress[b.id]?.lastRead
            switch (ra, rb) {
            case let (x?, y?): return x > y
            case (.some, .none): return true
            case (.none, .some): return false
            case (.none, .none): return a.addedAt > b.addedAt
            }
        }
    }

    /// 背景用的书：正在读的，否则第一本有封面的
    var backdropBook: YUEBook? {
        currentlyReading ?? books.first { $0.coverFile != nil }
    }

    func percentLabel(of b: YUEBook) -> String {
        let p = percent(of: b)
        if p == 0 { return "未读" }
        if p >= 0.99 { return "已读完" }
        return "\(Int(p * 100))%"
    }

    /// 列表副标题：作者 · 章数（PDF 为页数）· 格式
    func metaLabel(of b: YUEBook) -> String {
        let size: String = b.format == .pdf ? "\(b.pageCount ?? 0) 页" : "\(b.chapters.count) 章"
        let fmt: String = b.format == .txt ? "" : " · " + b.format.displayName
        return b.author + " · " + size + fmt
    }
}
