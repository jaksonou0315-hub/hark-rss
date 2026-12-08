import SwiftUI

/// 1.23.78：音乐 / 电台 / 播客 / 电子书页面的背景风格（磨砂玻璃卡片放在上面）
enum MusicBGStyle: String, CaseIterable, Identifiable {
    case random, classic, blobs, cover, navy, aurora, sunset, sakura, forest, graphite
    var id: String { rawValue }
    static let key = "music.bgStyle"
    var title: String {
        switch self {
        case .random: "随机海报"
        case .classic: "原色"
        case .blobs: "蓝橙光斑"
        case .cover: "随封面变色"
        case .navy: "深蓝橙光"
        case .aurora: "极光"
        case .sunset: "日落"
        case .sakura: "樱花"
        case .forest: "森林"
        case .graphite: "石墨"
        }
    }
    private static func c(_ r: Int, _ g: Int, _ b: Int) -> Color { Color(red: Double(r)/255, green: Double(g)/255, blue: Double(b)/255) }
    /// 底色 + 四个光斑 (颜色, x, y, 半径 比例)
    var base: Color {
        switch self {
        case .random: .black
        case .classic: HomeStyle.bg
        case .blobs: Self.c(14,16,26)
        case .cover: .black
        case .navy: Self.c(8,9,14)
        case .aurora: Self.c(8,14,24)
        case .sunset: Self.c(30,14,24)
        case .sakura: Self.c(60,40,60)
        case .forest: Self.c(10,18,14)
        case .graphite: Self.c(14,14,16)
        }
    }
    var blobs: [(Color, CGFloat, CGFloat, CGFloat)] {
        switch self {
        case .blobs: [(Self.c(35,60,130),0.15,0.17,0.45),(Self.c(230,120,30),0.85,0.47,0.5),(Self.c(60,40,120),0.2,0.78,0.5),(Self.c(25,70,150),0.85,0.92,0.4)]
        case .aurora: [(Self.c(20,150,130),0.2,0.13,0.45),(Self.c(60,200,170),0.85,0.37,0.45),(Self.c(110,60,190),0.25,0.62,0.5),(Self.c(30,80,160),0.8,0.9,0.45)]
        case .sunset: [(Self.c(240,110,90),0.18,0.16,0.45),(Self.c(250,160,70),0.85,0.42,0.45),(Self.c(170,60,120),0.22,0.76,0.5),(Self.c(90,40,110),0.8,0.92,0.42)]
        case .sakura: [(Self.c(240,150,190),0.2,0.18,0.48),(Self.c(200,130,220),0.8,0.47,0.45),(Self.c(250,190,200),0.22,0.78,0.48),(Self.c(160,120,210),0.8,0.9,0.42)]
        case .forest: [(Self.c(40,110,70),0.18,0.18,0.45),(Self.c(120,150,60),0.85,0.47,0.45),(Self.c(20,70,60),0.22,0.78,0.5),(Self.c(60,100,50),0.8,0.92,0.4)]
        case .navy: [(Self.c(240,140,40),0.85,0.08,0.38)]
        default: []
        }
    }
}

/// 1.23.95 用户：影视背景 = 随机一部片的海报，音乐 = 随机一张专辑封面，磨砂模糊；每次启动换一张
@MainActor enum RandomBG {
    private static var poster: URL?
    private static var cover: String?
    static func migrate() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "bg.random.mig") else { return }
        d.set(true, forKey: "bg.random.mig")
        d.set(MusicBGStyle.random.rawValue, forKey: "video.bgStyle")
        d.set(MusicBGStyle.random.rawValue, forKey: MusicBGStyle.key)
    }
    static func videoPoster() -> URL? {
        if poster == nil { poster = LibraryStore.shared.items.filter { !$0.isTV && $0.poster != nil }.randomElement()?.poster
            ?? LibraryStore.shared.items.compactMap(\.poster).randomElement() }
        return poster
    }
    static func albumCover() -> String? {
        if cover == nil { cover = MusicStore.shared.albums.compactMap(\.cover).randomElement() }
        return cover
    }
}

/// 影视页面用，默认随机海报
struct VideoBackdrop: View {
    @AppStorage("video.bgStyle") private var raw = MusicBGStyle.random.rawValue
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var lib = LibraryStore.shared
    init() { RandomBG.migrate() }
    var body: some View { MusicBackdropView(style: MusicBGStyle(rawValue: raw) ?? .random, cover: player.current?.cover, video: true) }
}

struct MusicBackdrop: View {
    @AppStorage(MusicBGStyle.key) private var raw = MusicBGStyle.random.rawValue
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var store = MusicStore.shared
    init() { RandomBG.migrate() }
    var body: some View { MusicBackdropView(style: MusicBGStyle(rawValue: raw) ?? .random, cover: player.current?.cover) }
}

struct MusicBackdropView: View {
    var style: MusicBGStyle
    var cover: String?
    var video = false
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                style.base
                switch style {
                case .navy:
                    LinearGradient(colors: [Color(red: 0.15, green: 0.21, blue: 0.38), Color(red: 0.03, green: 0.035, blue: 0.055)], startPoint: .top, endPoint: .bottom)
                case .graphite:
                    LinearGradient(colors: [Color(white: 0.23), Color(white: 0.055)], startPoint: .top, endPoint: .bottom)
                case .cover:
                    if cover != nil {
                        MusicCover(cover: cover, size: max(w, h), corner: 0)
                            .frame(width: w, height: h).clipped()
                            .blur(radius: 50).opacity(0.9)
                            .animation(.easeInOut(duration: 0.8), value: cover)
                    } else {
                        LinearGradient(colors: [Color(white: 0.2), .black], startPoint: .top, endPoint: .bottom)
                    }
                    Color.black.opacity(0.38)
                case .random:
                    Group {
                        if video, let u = RandomBG.videoPoster() {
                            PosterImage(url: u, title: "").frame(width: w, height: h)
                        } else if !video, let c = RandomBG.albumCover() {
                            MusicCover(cover: c, size: max(w, h), corner: 0).frame(width: w, height: h)
                        } else {
                            LinearGradient(colors: [Color(white: 0.2), .black], startPoint: .top, endPoint: .bottom)
                        }
                    }
                    .clipped().blur(radius: 50).opacity(0.9)
                    Color.black.opacity(0.38)
                default: EmptyView()
                }
                ForEach(Array(style.blobs.enumerated()), id: \.offset) { _, b in
                    Circle().fill(b.0).frame(width: w * b.3 * 2, height: w * b.3 * 2)
                        .position(x: w * b.1, y: h * b.2).blur(radius: w * 0.22)
                        .opacity(style == .navy ? 0.35 : 1)
                }
            }
            .frame(width: w, height: h).clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// 磨砂玻璃卡片底
extension View {
    func glassCard(_ r: CGFloat = 20) -> some View {
        background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: r, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 0.5))
    }
}

/// 设置里的缩略图选择器
struct MusicBGPicker: View {
    @AppStorage private var raw: String
    private var video = false
    init(key: String = MusicBGStyle.key, def: MusicBGStyle = .random) { _raw = AppStorage(wrappedValue: def.rawValue, key); video = key == "video.bgStyle" }
    @ObservedObject private var player = MusicPlayer.shared
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 12) {
            ForEach(MusicBGStyle.allCases) { s in
                Button { raw = s.rawValue } label: {
                    VStack(spacing: 6) {
                        MusicBackdropView(style: s, cover: player.current?.cover, video: video)
                            .frame(height: 120)
                            .overlay(VStack(spacing: 5) { ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 4).fill(.ultraThinMaterial).frame(height: 14) } }.padding(8))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(raw == s.rawValue ? Color.orange : .clear, lineWidth: 2.5))
                        Text(s.title).font(.caption2).lineLimit(1).foregroundStyle(.primary)
                    }
                }.buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }
}
