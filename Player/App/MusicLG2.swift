import SwiftUI

// MARK: - 1.23.279 音乐通道按参考图（music_lg2）逐页重做：公用件（只给音乐通道用）
// - 圆形玻璃钮 / 大标题 + 数量 / 播放·随机成对胶囊 / 排序胶囊 / 玻璃相框封面 / 正在播放小柱 / 格式小牌 / 歌曲行·行卡
// - 长列表行卡 / 行内播放圆钮 / 格式小牌 / 正在播放行底走静态深紫面（MusicRowStaticSurface，见 MusicView.swift），不逐行真玻璃；
//   页眉圆钮 / 胶囊 / 少量小卡仍真玻璃，玻璃一律做 background 不盖字
// - 尺寸按实际宽度：MusicLG.k(width) 以 390pt 宽为 1，小屏缩小至 0.82、大屏封顶放大至 1.15

enum MusicLG {
    // 1.23.305 统一字阶（全音乐 UI 一套，不许各页自创；393pt 基准照参考图实测）：
    // 页大标题 34 heavy / 主页标题 26 heavy / 居中页标题 30 heavy / 详情标题 24 heavy /
    // 分区标题 18.5 bold / 卡片标题 15 medium / 小卡标题 13 medium / 次要 12 / 计数·元信息 11 /
    // 胶囊 13 / 主按钮 15 semibold / 查看全部 12。间距：页边距 16、分区上距 18、卡间距 8、行间距 8。
    // 形状照图：胶囊=Capsule、圆钮=Circle、卡片圆角 18、小卡圆角 16、封面圆角 9–14。
    static let pageTitle: CGFloat = 29
    static let homeTitle: CGFloat = 23
    static let centerTitle: CGFloat = 26
    static let detailTitle: CGFloat = 21
    static let sectionTitle: CGFloat = 16.5
    static let cardTitle: CGFloat = 13.5
    static let tileTitle: CGFloat = 12
    static let secondary: CGFloat = 11.5
    static let caption: CGFloat = 10.5
    static let chipFont: CGFloat = 12
    static let buttonFont: CGFloat = 13.5
    static let pagePad: CGFloat = 14
    static let sectionTop: CGFloat = 15
    static let cardGap: CGFloat = 7
    static let cardRadius: CGFloat = 16
    static let tileRadius: CGFloat = 14
    // 1.23.333 同类行卡统一压扁：行高 48 / 封面 36 / 播放钮 26 / 圆角 16
    static let rowHeight: CGFloat = 44
    static let rowCover: CGFloat = 32
    static let rowPlay: CGFloat = 24
    // 1.23.334 播放/随机成对胶囊统一压扁：高 38 / 间距 12 / 字 15（主页、专辑、歌手同款同高同宽）
    static let playPairHeight: CGFloat = 34
    static let playPairSpacing: CGFloat = 10

    /// 以 390pt 宽为基准的缩放（0.82 … 1.15）
    static func k(_ width: CGFloat) -> CGFloat {
        guard width > 0 else { return 1 }
        return min(max(width / 390, 0.82), 1.15)
    }

    /// 窗口顶部安全区（刘海 / 灵动岛），拿不到按 47
    @MainActor static var safeTop: CGFloat {
        (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow?.safeAreaInsets.top) ?? 47
    }

    /// 页面大标题字号（参考图 歌曲 / 专辑 / 文件夹）
    static func titleSize(_ width: CGFloat) -> CGFloat { pageTitle * k(width) }

    /// 「1,750」这种千分位（formatter 静态缓存，原每次新建）
    private static let countFmt: NumberFormatter = { let f = NumberFormatter(); f.numberStyle = .decimal; return f }()
    static func count(_ n: Int) -> String {
        countFmt.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    /// 「11 小时」「42 分钟」（总时长，粗略）
    static func total(_ seconds: Double) -> String? {
        guard seconds >= 60 else { return nil }
        let m = Int(seconds / 60)
        if m >= 60 { return "\(m / 60) 小时" }
        return "\(m) 分钟"
    }
}

/// 圆形玻璃按钮的外观（默认 44pt，参考图左上返回 / 右上 ⋯ / 排序；长列表行内播放钮改用 MusicRowStaticCircle）
struct MusicLGCircle: View {
    var icon: String
    var on = false
    var size: CGFloat = 38
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.38, weight: .semibold))
            .foregroundStyle(on ? Color.black : Color.white)   // 1.23.464 白圆钮配黑图标
            .frame(width: size, height: size)
            .contentShape(Circle())
            .musicGlassCircle(on)
    }
}

/// 大标题 + 下面一行灰色数量（参考图 08 歌曲 / 12 文件夹）
struct MusicLGPageTitle: View {
    var title: String
    var count: String?
    var width: CGFloat
    /// 1.23.302 歌手列表页标题收小（26 / 13）；nil = 原来的大标题，其余子页面不变
    var titlePt: CGFloat? = nil
    var countPt: CGFloat? = nil
    /// 1.23.342 专辑主页照图1：大标题与张数同一行基线对齐（专辑 1,750 张）
    var inlineCount = false
    var body: some View {
        if inlineCount {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title)
                    .font(.system(size: titlePt ?? MusicLG.titleSize(width), weight: .heavy))
                    .lineLimit(1).minimumScaleFactor(0.6)
                if let count {
                    Text(count).font(.system(size: countPt ?? 17 * MusicLG.k(width), weight: .regular))
                        .foregroundStyle(.white.opacity(0.5))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: titlePt ?? MusicLG.titleSize(width), weight: .heavy))
                .lineLimit(1).minimumScaleFactor(0.6)
            if let count {
                Text(count).font(.system(size: countPt ?? MusicLG.sectionTitle * MusicLG.k(width), weight: .regular))
                    .foregroundStyle(.white.opacity(0.5))
                    .monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 1.23.334 播放/随机成对胶囊全音乐统一（主页、专辑、歌手、地区、列表同款）：
/// 随机 = 白灰 primaryGradient 打底 + 真 Liquid Glass + 白辉光、黑字（1.23.464 粉删）；
/// 播放/全部播放 = 透明深紫玻璃。两颗等宽、高 38 压扁、间距 12、字 15 semibold、图标 16。
/// shuffleFirst = 主页顺序（随机播放左、全部播放右）；其余页播放左、随机右，样式不随位置变。
struct MusicLGPlayPair: View {
    var playTitle = "播放"
    var shuffleTitle = "随机"
    var height: CGFloat = MusicLG.playPairHeight
    var fontSize: CGFloat = 13.5
    var disabled = false
    var shuffleFirst = false
    var flat586 = false   // 586 主页：玻璃只留顶/底栏/大封面，播放钮淡底/实心白
    var onPlay: () -> Void
    var onShuffle: () -> Void

    var body: some View {
        GlassGroup(spacing: MusicLG.playPairSpacing) {
            HStack(spacing: MusicLG.playPairSpacing) {
                if shuffleFirst {
                    shuffleButton
                    playButton
                } else {
                    playButton
                    shuffleButton
                }
            }
            .buttonStyle(MusicHomeCardPressStyle())
            .disabled(disabled)
            .opacity(disabled ? 0.5 : 1)
        }
    }

    private var playButton: some View {
        Button(action: onPlay) { pill(playTitle, "play.fill", hot: false) }
    }

    private var shuffleButton: some View {
        Button(action: onShuffle) { pill(shuffleTitle, "shuffle", hot: true) }
    }

    private func pill(_ title: String, _ icon: String, hot: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold))
            Text(title).font(.system(size: fontSize, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
        }
        .foregroundStyle(hot ? Color.black : Color.white)   // 1.23.464 白灰胶囊配黑字
        .frame(maxWidth: .infinity).frame(height: height)
        .contentShape(Capsule())
        .background {
            if flat586 {
                Capsule().fill(hot ? Color.white : Color.white.opacity(0.12))
            } else if hot {
                // 白灰渐变打底 + 真 Liquid Glass 盖在渐变上（都在文字之下）+ 白辉光
                ZStack {
                    Capsule().fill(MusicGlassTone.primaryGradient).opacity(0.88)
                    MusicGlassSurface(shape: Capsule(), tint: MusicGlassTone.accent.opacity(0.28),
                                      interactive: true)
                }
                .shadow(color: MusicGlassTone.accent.opacity(0.35), radius: 12, y: 4)
            } else {
                // 透明深紫玻璃（次按钮），极光透过、不雾面
                MusicGlassSurface(shape: Capsule(), tint: MusicGlassTone.deepPurple.opacity(0.34),
                                  interactive: true)
            }
        }
    }
}

/// 一颗玻璃胶囊标签（选中 = 白色染色玻璃、黑字）
struct MusicLGChip: View {
    var title: String
    var on: Bool
    var icon: String? = nil
    var height: CGFloat = 28   // 1.23.305 胶囊统一高 32（约屏宽 8%）
    var body: some View {
        HStack(spacing: 5) {
            Text(title).lineLimit(1).minimumScaleFactor(0.75)
            if let icon { Image(systemName: icon).font(.system(size: 11, weight: .bold)) }
        }
        .font(.system(size: 12, weight: on ? .semibold : .regular))
        .foregroundStyle(on ? Color.black : Color.white.opacity(0.8))
        .padding(.horizontal, 10)
        .frame(minWidth: 46)
        .frame(height: max(height, 28))
        .contentShape(Capsule())
        .musicGlassCapsule(on)
    }
}

/// 一排胶囊（横向可滑；点了回调）
struct MusicLGChipRow: View {
    var items: [String]
    var selected: String?
    var stretch = false
    var tap: (String) -> Void

    var body: some View {
        if stretch {
            HStack(spacing: 10) { chips }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) { chips }.padding(.horizontal, 16).padding(.vertical, 6)
            }
            .padding(.horizontal, -16)
        }
    }

    private var chips: some View {
        ForEach(items, id: \.self) { s in
            Button { tap(s) } label: {
                MusicLGChip(title: s, on: s == selected)
                    .frame(maxWidth: stretch ? .infinity : nil)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(s == selected ? .isSelected : [])
        }
    }
}

/// 「查看全部 ›」
struct MusicLGSeeAll: View {
    var title = "查看全部"
    var body: some View {
        HStack(spacing: 3) {
            Text(title)
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
        }
        .font(.system(size: 12))
        .foregroundStyle(.white.opacity(0.6))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

extension View {
    /// 玻璃相框：封面外面一圈真玻璃（参考图 最近添加专辑 / 专辑列表 / 歌手页专辑）。live = clear 通透（少量大卡），否则 regular 深紫蓝染色
    func musicLGFrame(_ r: CGFloat, inset: CGFloat = 6, live: Bool = false, on: Bool = false) -> some View {
        padding(inset)
            .background {
                if live {
                    MusicGlassSurface(shape: RoundedRectangle(cornerRadius: r + inset, style: .continuous),
                                      tint: on ? Color.white.opacity(0.30) : nil, clear: true, glow: on)
                } else {
                    MusicGlassLite(shape: RoundedRectangle(cornerRadius: r + inset, style: .continuous), on: on)
                }
            }
    }

    /// 玻璃行卡（只剩歌手页常听小卡那种同屏少量卡片用；长列表行卡改 musicRowStatic 静态深紫面）
    func musicLGRowCard(_ on: Bool = false, r: CGFloat = 18) -> some View {
        background { MusicGlassLite(shape: RoundedRectangle(cornerRadius: r, style: .continuous), on: on) }
    }
}

/// 正在播放的小柱（三根，白色；暂停时变矮，不做动画）
struct MusicLGBars: View {
    var playing: Bool
    var color: Color = MusicGlassTone.accent
    var body: some View {
        let hs: [CGFloat] = playing ? [0.55, 1.0, 0.75] : [0.35, 0.35, 0.35]
        HStack(alignment: .bottom, spacing: 2.5) {
            ForEach(0..<3, id: \.self) { i in
                Capsule().fill(color).frame(width: 3.5, height: 16 * hs[i])
            }
        }
        .frame(width: 18, height: 16, alignment: .bottom)
        .accessibilityLabel(playing ? "正在播放" : "已暂停")
    }
}

/// 文件格式小牌（FLAC / MP3 …，参考图 08）；不认识的扩展名不显示。长列表每行一枚：静态深紫面 + 高光描边，不真玻璃
struct MusicLGFormatBadge: View {
    var track: MusicTrack
    private static let known: Set<String> = ["flac", "alac", "m4a", "mp3", "aac", "wav", "aiff", "aif", "ape", "wv", "dsf", "dff", "ogg", "opus"]
    var body: some View {
        let e: String = track.file.ext
        if Self.known.contains(e) {
            Text(e == "m4a" ? "M4A" : e.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
                .padding(.horizontal, 6).frame(height: 20)
                .background { MusicRowStaticSurface(shape: RoundedRectangle(cornerRadius: 5, style: .continuous)) }
        }
    }
}

/// 专辑排序（专辑列表页的胶囊；nil = 原来的顺序）
enum MusicLGAlbumSort: String, CaseIterable, Identifiable {
    case name = "名称", artist = "歌手", year = "年份", added = "最近添加"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .name: return "list.bullet"
        case .artist: return "music.mic"
        case .year: return "calendar"
        case .added: return "clock"
        }
    }

    static func latest(_ a: MusicAlbum) -> Date { a.tracks.compactMap(\.added).max() ?? .distantPast }

    func apply(_ list: [MusicAlbum]) -> [MusicAlbum] {
        switch self {
        case .name: return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .artist: return list.sorted {
            let c = $0.artist.localizedStandardCompare($1.artist)
            return c != .orderedSame ? c == .orderedAscending : $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .year: return list.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
        case .added:
            let keyed: [(MusicAlbum, Date)] = list.map { ($0, Self.latest($0)) }
            return keyed.sorted { $0.1 > $1.1 }.map { $0.0 }
        }
    }
}

/// 歌曲排序（歌曲页的胶囊；默认 名称 = 原来的顺序）
enum MusicLGSongSort: String, CaseIterable, Identifiable {
    case name = "名称", artist = "歌手", year = "年份", added = "最近添加"
    var id: String { rawValue }

    func apply(_ list: [MusicTrack]) -> [MusicTrack] {
        switch self {
        case .name: return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .artist: return list.sorted {
            let c = $0.artist.localizedStandardCompare($1.artist)
            return c != .orderedSame ? c == .orderedAscending : $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .year: return list.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
        case .added: return list.sorted { ($0.added ?? .distantPast) > ($1.added ?? .distantPast) }
        }
    }
}

/// 歌曲页的一行（参考图 08）：封面（正在放 = 白色小柱）/ 歌名 / 歌手 · 专辑 / 格式小牌 / ⋯；整表静态深紫大卡里一行一行，细分隔线，正在播放行底静态白灰面
struct MusicLGSongRow: View {
    var track: MusicTrack
    var select: MusicSelect? = nil
    var cover: CGFloat = MusicLG.rowCover
    var action: () -> Void
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var offline = MusicOffline.shared

    var body: some View {
        let now: Bool = player.current?.id == track.id
        let sel: Bool = select?.on == true
        HStack(spacing: 10) {
            Button { if sel { select?.toggle() } else { action() } } label: { main(now: now, sel: sel) }
                .buttonStyle(.plain)
            if offline.downloading.contains(track.id) { ProgressView().controlSize(.mini) }
            MusicLGFormatBadge(track: track)
            if !sel {
                TrackMenu550Button(track: track) {
                    Image(systemName: "ellipsis").font(.system(size: 13.5, weight: .bold)).foregroundStyle(.white.opacity(0.85))
                        .frame(width: 36, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("更多").hit44(2)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 2)
        .background {
            if now {
                MusicRowStaticSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous), on: true, glow: true)
            }
        }
        .lockedContextMenu { if !sel { TrackMenu(tracks: [track], onSelect: select?.begin) } }
    }

    private func main(now: Bool, sel: Bool) -> some View {
        HStack(spacing: 12) {
            if sel { MusicCheck(on: select?.picked == true) }
            ZStack {
                MusicCover(cover: track.cover, size: cover, corner: 9)
                if now {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.45))
                        .frame(width: cover, height: cover)
                    MusicLGBars(playing: player.playing)
                }
            }
            .musicCoverRim(9)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title).font(.system(size: 13.5, weight: .medium))  .lineLimit(1).minimumScaleFactor(0.75) // 1.23.545 定高行收一号字保垂直居中不贴边
                    .foregroundStyle(Color.white)
                Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// 静态深紫行卡里的一首（参考图 05 搜索 / 06 收藏，长列表不逐行真玻璃）：封面 / 歌名 / 歌手 / 右边 时长 + 静态播放圆钮，或收藏心
struct MusicLGTrackCard: View {
    var track: MusicTrack
    /// 右边显示白色心（收藏页）
    var heart = false
    var select: MusicSelect? = nil
    var height: CGFloat? = nil   // 1.23.320 歌手页右栏定高行（与左卡平齐均分）
    var action: () -> Void
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var fav = FavoriteManager.shared

    var body: some View {
        let now: Bool = player.current?.id == track.id
        let sel: Bool = select?.on == true
        HStack(spacing: 12) {
            Button { if sel { select?.toggle() } else { action() } } label: {
                HStack(spacing: 12) {
                    if sel { MusicCheck(on: select?.picked == true) }
                    MusicCover(cover: track.cover, size: MusicLG.rowCover, corner: 9).musicCoverRim(9)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title).font(.system(size: 13.5, weight: .medium))  .lineLimit(1).minimumScaleFactor(0.75) // 1.23.545 定高行收一号字保垂直居中不贴边
                            .foregroundStyle(now ? MusicGlassTone.accent : Color.white)
                        Text(track.artist).font(.system(size: height == nil ? 11.5 : 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    Spacer(minLength: 0)
                    if now { MusicLGBars(playing: player.playing) }
                    if !heart, let d = track.duration {
                        Text(MusicTime.text(d)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.white.opacity(0.55))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if heart {
                // 1.23.291 统一收藏按钮（spring 弹跳 + 触觉）
                FavoriteButton(isFavorite: fav.isTrackFavorite(track.id), size: 18) {
                    fav.toggleTrack(track.id)
                }
            } else if !sel {
                Button(action: action) { MusicRowStaticCircle(icon: "play.fill", size: MusicLG.rowPlay).frame(width: 36, height: 40) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("播放").hit44(4)
            }
        }
        .padding(.leading, 8).padding(.trailing, 6).padding(.vertical, 4)
        .frame(minHeight: MusicLG.rowHeight)
        .musicRowStatic(16, on: now, glow: now)
        .lockedContextMenu { if !sel { TrackMenu(tracks: [track], onSelect: select?.begin) } }
    }
}

/// 专辑页曲目行（参考图 14）：序号（正在放 = 白色小柱）/ 歌名 + 歌手（正在放的下面一条白色细进度）/ 时长 / ⋯
struct AlbumTrackRow: View {
    var track: MusicTrack
    var number: Int?
    var select: MusicSelect? = nil
    var height: CGFloat? = nil   // 1.23.320 歌手页右栏定高行（与左卡平齐均分）
    var action: () -> Void
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var offline = MusicOffline.shared

    var body: some View {
        let now: Bool = player.current?.id == track.id
        let sel: Bool = select?.on == true
        HStack(spacing: 10) {
            Button { if sel { select?.toggle() } else { action() } } label: { main(now: now, sel: sel) }
                .buttonStyle(.plain)
            if offline.downloading.contains(track.id) { ProgressView().controlSize(.mini) }
            if !sel {
                TrackMenu550Button(track: track) {
                    Image(systemName: "ellipsis").font(.system(size: 13.5, weight: .bold)).foregroundStyle(.white.opacity(0.8))
                        .frame(width: 32, height: 40).contentShape(Rectangle())
                }
                .accessibilityLabel("更多").hit44(4)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 2)   // 1.23.333 行高统一 48
        .lockedContextMenu { if !sel { TrackMenu(tracks: [track], onSelect: select?.begin) } }
    }

    private func main(now: Bool, sel: Bool) -> some View {
        HStack(spacing: 12) {
            if sel { MusicCheck(on: select?.picked == true) }
            Group {
                if now {
                    MusicLGBars(playing: player.playing)
                } else {
                    Text(number.map(String.init) ?? "").font(.system(size: 13)).monospacedDigit().foregroundStyle(.white.opacity(0.55))
                }
            }
            .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.system(size: 13.5, weight: .medium))  .lineLimit(1).minimumScaleFactor(0.75) // 1.23.545 定高行收一号字保垂直居中不贴边
                Text(track.artist).font(.system(size: height == nil ? 11.5 : 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).minimumScaleFactor(0.75)
                if now {
                    MusicClockView { e in MusicHairline(frac: e / max(player.duration, 1)) }
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 4)
            if offline.cachedIds.contains(track.id) {
                Image(systemName: "arrow.down.circle.fill").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
            }
            if let d = track.duration {
                Text(MusicTime.text(d)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.6))
            }
            if now { MusicLGBars(playing: player.playing) }   // 1.23.300 参考图正在播放行右侧均衡器
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// 歌手页右栏「常听歌曲」的一张小玻璃卡（参考图 15）：封面 / 歌名 / 歌手 / 白色细线 + 次数 / ▶
struct ArtistSongMini: View {
    var track: MusicTrack
    var plays: Int
    var top: Double
    var select: MusicSelect? = nil
    var height: CGFloat? = nil   // 1.23.320 歌手页右栏定高行（与左卡平齐均分）
    var action: () -> Void
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        let now: Bool = player.current?.id == track.id
        let sel: Bool = select?.on == true
        Button { if sel { select?.toggle() } else { action() } } label: {
            // 1.23.340 常听歌曲小字体照图1：歌名 15 / 歌手 12 / 次数 11，窄右栏自动缩字完整显示不截断；
            // 封面/播放钮收小、细线与次数同行，行卡压扁（定高行仍与左卡平齐）
            HStack(spacing: 6) {
                if sel { MusicCheck(on: select?.picked == true) }
                MusicCover(cover: track.cover, size: height.map { min(32, max(28, $0 - 14)) } ?? 34, corner: 8).musicCoverRim(8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title).font(.system(size: 13.5, weight: .medium))  .lineLimit(1).minimumScaleFactor(0.75) // 1.23.545 定高行收一号字保垂直居中不贴边
                        .minimumScaleFactor(0.6).allowsTightening(true)
                        .foregroundStyle(now ? MusicGlassTone.accent : Color.white)
                    Text(track.artist).font(.system(size: height == nil ? 11.5 : 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).minimumScaleFactor(0.75)
                        .minimumScaleFactor(0.7).allowsTightening(true)
                    if plays > 0 {
                        HStack(spacing: 6) {
                            MusicHairline(frac: Double(plays) / max(top, 1))
                            Text("\(plays) 次").font(.system(size: 11)).monospacedDigit().foregroundStyle(.white.opacity(0.5))
                                .fixedSize()
                        }
                        .padding(.top, 1)
                    }
                }
                Spacer(minLength: 0)
                if now { MusicLGBars(playing: player.playing) } else { MusicLGCircle(icon: "play.fill", size: 24) }
            }
            .padding(.horizontal, 6)
            // 1.23.545 常听小卡内容垂直居中，歌名不贴上边缘
            .frame(height: height, alignment: .center)
            .frame(minHeight: height == nil ? 44 : 0)
            .contentShape(Rectangle())
            .musicLGRowCard(now, r: 16)
        }
        .buttonStyle(.plain)
        .lockedContextMenu { if !sel { TrackMenu(tracks: [track], onSelect: select?.begin) } }
    }
}
