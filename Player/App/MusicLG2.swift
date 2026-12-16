import SwiftUI

// MARK: - 1.23.279 音乐通道按参考图（music_lg2）逐页重做：公用件（只给音乐通道用）
// - 圆形玻璃钮 / 大标题 + 数量 / 播放·随机成对胶囊 / 排序胶囊 / 分区标题 / 玻璃相框封面 / 正在播放小柱 / 格式小牌
// - 尺寸按实际宽度：MusicLG.k(width) 以 390pt 宽为 1，小屏缩小、iPad 不再放大（≤ 1.15）

enum MusicLG {
    /// 以 390pt 宽为基准的缩放（0.82 … 1.15）
    static func k(_ width: CGFloat) -> CGFloat {
        guard width > 0 else { return 1 }
        return min(max(width / 390, 0.82), 1.15)
    }

    /// 当前窗口宽（主线程）
    @MainActor static var windowWidth: CGFloat { Device.windowSize.width }

    /// 窗口顶部安全区（刘海 / 灵动岛），拿不到按 47
    @MainActor static var safeTop: CGFloat {
        (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow?.safeAreaInsets.top) ?? 47
    }

    /// 页面大标题字号（参考图 歌曲 / 专辑 / 文件夹）
    static func titleSize(_ width: CGFloat) -> CGFloat { 34 * k(width) }

    /// 「1,750」这种千分位
    static func count(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    /// 「11 小时」「42 分钟」（总时长，粗略）
    static func total(_ seconds: Double) -> String? {
        guard seconds >= 60 else { return nil }
        let m = Int(seconds / 60)
        if m >= 60 { return "\(m / 60) 小时" }
        return "\(m) 分钟"
    }
}

/// 圆形玻璃按钮的外观（44pt，参考图左上返回 / 右上 ⋯ / 排序）
struct MusicLGCircle: View {
    var icon: String
    var on = false
    var size: CGFloat = 44
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.38, weight: .semibold))
            .foregroundStyle(Color.white)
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
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: MusicLG.titleSize(width), weight: .heavy))
                .lineLimit(1).minimumScaleFactor(0.6)
            if let count {
                Text(count).font(.system(size: 19 * MusicLG.k(width), weight: .regular))
                    .foregroundStyle(.white.opacity(0.5))
                    .monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 播放（粉色玻璃）+ 随机（无色玻璃）两颗等宽大胶囊
struct MusicLGPlayPair: View {
    var playTitle = "播放"
    var shuffleTitle = "随机"
    var height: CGFloat = 50
    var disabled = false
    var onPlay: () -> Void
    var onShuffle: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Button(action: onPlay) {
                Label(playTitle, systemImage: "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity).frame(height: height)
                    .contentShape(Capsule())
                    .musicGlassCapsule(true)
            }
            Button(action: onShuffle) {
                Label(shuffleTitle, systemImage: "shuffle")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity).frame(height: height)
                    .contentShape(Capsule())
                    .musicGlassCapsule()
            }
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }
}

/// 一颗玻璃胶囊标签（选中 = 粉色染色玻璃）
struct MusicLGChip: View {
    var title: String
    var on: Bool
    var icon: String? = nil
    var height: CGFloat = 40
    var body: some View {
        HStack(spacing: 5) {
            Text(title).lineLimit(1)
            if let icon { Image(systemName: icon).font(.caption2.weight(.bold)) }
        }
        .font(.system(size: 16, weight: on ? .semibold : .regular))
        .foregroundStyle(on ? Color.white : Color.white.opacity(0.8))
        .padding(.horizontal, 16)
        .frame(minWidth: 64)
        .frame(height: max(height, 36))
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

/// 分区标题：左大字，右「查看全部 ›」（可选）
struct MusicLGSection<Trailing: View>: View {
    var title: String
    var top: CGFloat = 26
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title).font(.system(size: 22, weight: .bold)).lineLimit(1)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.top, top).padding(.bottom, 12)
    }
}

extension MusicLGSection where Trailing == EmptyView {
    init(title: String, top: CGFloat = 26) {
        self.title = title
        self.top = top
        self.trailing = { EmptyView() }
    }
}

/// 「查看全部 ›」
struct MusicLGSeeAll: View {
    var title = "查看全部"
    var body: some View {
        HStack(spacing: 4) {
            Text(title)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
        }
        .font(.subheadline)
        .foregroundStyle(.white.opacity(0.6))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

extension View {
    /// 玻璃相框：封面外面一圈玻璃（参考图 最近添加专辑 / 专辑列表 / 歌手页专辑）。live = 真玻璃（少量卡片用），否则轻玻璃（长列表）
    func musicLGFrame(_ r: CGFloat, inset: CGFloat = 6, live: Bool = false, on: Bool = false) -> some View {
        padding(inset)
            .background {
                if live {
                    MusicGlassSurface(shape: RoundedRectangle(cornerRadius: r + inset, style: .continuous),
                                      tint: on ? MusicGlassTone.pink.opacity(0.35) : nil, clear: true, glow: on)
                } else {
                    MusicGlassLite(shape: RoundedRectangle(cornerRadius: r + inset, style: .continuous), on: on)
                }
            }
    }

    /// 玻璃行卡（每行一张，参考图 排行 / 收藏 / 搜索）
    func musicLGRowCard(_ on: Bool = false, r: CGFloat = 18) -> some View {
        background { MusicGlassLite(shape: RoundedRectangle(cornerRadius: r, style: .continuous), on: on) }
    }
}

/// 正在播放的小柱（三根，粉色；暂停时变矮，不做动画）
struct MusicLGBars: View {
    var playing: Bool
    var color: Color = MusicGlassTone.pink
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

/// 文件格式小牌（FLAC / MP3 …，参考图 08）；不认识的扩展名不显示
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
                .background { RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(0.12)) }
        }
    }
}

/// 专辑排序（专辑列表页的胶囊；nil = 原来的顺序）
enum MusicLGAlbumSort: String, CaseIterable, Identifiable {
    case name = "名称", artist = "歌手", year = "年份", added = "最近添加"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .name: return "textformat"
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

/// 歌曲页的一行（参考图 08）：封面（正在放 = 粉色小柱）/ 歌名 / 歌手 · 专辑 / 格式小牌 / ⋯；轻玻璃大卡里一行一行，细分隔线
struct MusicLGSongRow: View {
    var track: MusicTrack
    var select: MusicSelect? = nil
    var cover: CGFloat = 44
    var action: () -> Void
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var offline = MusicOffline.shared

    var body: some View {
        let now: Bool = player.current?.id == track.id
        let sel: Bool = select?.on == true
        HStack(spacing: 12) {
            Button { if sel { select?.toggle() } else { action() } } label: { main(now: now, sel: sel) }
                .buttonStyle(.plain)
            if offline.downloading.contains(track.id) { ProgressView().controlSize(.mini) }
            MusicLGFormatBadge(track: track)
            if !sel {
                LockedMenu { TrackMenu(tracks: [track], onSelect: select?.begin) } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.bold)).foregroundStyle(.white.opacity(0.85))
                        .frame(width: 36, height: 44).contentShape(Rectangle())
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background {
            if now {
                MusicGlassLite(shape: RoundedRectangle(cornerRadius: 16, style: .continuous), on: true)
                    .shadow(color: MusicGlassTone.pink.opacity(0.35), radius: 8)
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
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title).font(.system(size: 17, weight: .medium)).lineLimit(1)
                    .foregroundStyle(Color.white)
                Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 14)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

/// 玻璃行卡里的一首（参考图 05 搜索 / 06 收藏）：封面 / 歌名 / 歌手 / 右边 时长 + 播放圆钮，或粉色心
struct MusicLGTrackCard: View {
    var track: MusicTrack
    /// 右边显示粉色心（收藏页）
    var heart = false
    var select: MusicSelect? = nil
    var action: () -> Void
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared

    var body: some View {
        let now: Bool = player.current?.id == track.id
        let sel: Bool = select?.on == true
        HStack(spacing: 12) {
            Button { if sel { select?.toggle() } else { action() } } label: {
                HStack(spacing: 12) {
                    if sel { MusicCheck(on: select?.picked == true) }
                    MusicCover(cover: track.cover, size: 48, corner: 10).musicCoverRim(10)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title).font(.system(size: 17, weight: .medium)).lineLimit(1)
                            .foregroundStyle(now ? MusicGlassTone.pink : Color.white)
                        Text(track.artist).font(.system(size: 14)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if now { MusicLGBars(playing: player.playing) }
                    if !heart, let d = track.duration {
                        Text(MusicTime.text(d)).font(.system(size: 14)).monospacedDigit().foregroundStyle(.white.opacity(0.55))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if heart {
                Button { user.toggleFavorite(track.id) } label: {
                    Image(systemName: user.isFavorite(track.id) ? "heart.fill" : "heart")
                        .font(.system(size: 18)).foregroundStyle(MusicGlassTone.pink)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(user.isFavorite(track.id) ? "取消收藏" : "收藏")
            } else if !sel {
                Button(action: action) { MusicLGCircle(icon: "play.fill", size: 34).frame(width: 44, height: 44) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("播放")
            }
        }
        .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 6)
        .musicLGRowCard(now)
        .lockedContextMenu { if !sel { TrackMenu(tracks: [track], onSelect: select?.begin) } }
    }
}

/// 专辑页曲目行（参考图 14）：序号（正在放 = 粉色小柱）/ 歌名 + 歌手（正在放的下面一条粉色细进度）/ 时长 / ⋯
struct AlbumTrackRow: View {
    var track: MusicTrack
    var number: Int?
    var select: MusicSelect? = nil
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
                LockedMenu { TrackMenu(tracks: [track], onSelect: select?.begin) } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.bold)).foregroundStyle(.white.opacity(0.8))
                        .frame(width: 36, height: 44).contentShape(Rectangle())
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .lockedContextMenu { if !sel { TrackMenu(tracks: [track], onSelect: select?.begin) } }
    }

    private func main(now: Bool, sel: Bool) -> some View {
        HStack(spacing: 12) {
            if sel { MusicCheck(on: select?.picked == true) }
            Group {
                if now {
                    MusicLGBars(playing: player.playing)
                } else {
                    Text(number.map(String.init) ?? "").font(.system(size: 17)).monospacedDigit().foregroundStyle(.white.opacity(0.55))
                }
            }
            .frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title).font(.system(size: 17, weight: .medium)).lineLimit(1)
                Text(track.artist).font(.system(size: 14)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                if now {
                    MusicClockView { e in MusicHairline(frac: e / max(player.duration, 1)) }
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 4)
            if offline.cachedIds.contains(track.id) {
                Image(systemName: "arrow.down.circle.fill").font(.caption2).foregroundStyle(.white.opacity(0.5))
            }
            if let d = track.duration {
                Text(MusicTime.text(d)).font(.system(size: 15)).monospacedDigit().foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }
}

/// 歌手页右栏「常听歌曲」的一张小玻璃卡（参考图 15）：封面 / 歌名 / 歌手 / 粉色细线 + 次数 / ▶
struct ArtistSongMini: View {
    var track: MusicTrack
    var plays: Int
    var top: Double
    var select: MusicSelect? = nil
    var action: () -> Void
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        let now: Bool = player.current?.id == track.id
        let sel: Bool = select?.on == true
        Button { if sel { select?.toggle() } else { action() } } label: {
            HStack(spacing: 8) {
                if sel { MusicCheck(on: select?.picked == true) }
                MusicCover(cover: track.cover, size: 44, corner: 8).musicCoverRim(8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(now ? MusicGlassTone.pink : Color.white)
                    Text(track.artist).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    if plays > 0 {
                        MusicHairline(frac: Double(plays) / max(top, 1))
                            .padding(.top, 2)
                        Text("\(plays) 次").font(.system(size: 10)).monospacedDigit().foregroundStyle(.white.opacity(0.5))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                Spacer(minLength: 0)
                if now { MusicLGBars(playing: player.playing) } else { MusicLGCircle(icon: "play.fill", size: 28) }
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 66)
            .contentShape(Rectangle())
            .musicLGRowCard(now, r: 16)
        }
        .buttonStyle(.plain)
        .lockedContextMenu { if !sel { TrackMenu(tracks: [track], onSelect: select?.begin) } }
    }
}
