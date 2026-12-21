import Foundation
import SwiftUI

// MARK: - MV（1.23.26）
// 「音乐」类型文件夹里的视频文件都当 MV：单独放 MV 的文件夹、和歌混放的文件夹都会收。
// 歌手 / 歌名：MP4、M4V、MOV 先读文件标签（115 不读），其余按「歌手 - 歌名」文件名和所在文件夹推断。
// 播放用影视的视频播放器。

extension MusicStore {
    /// 「周杰伦 - 晴天 (Official MV) [1080P]」→ 歌手 周杰伦，歌名 晴天
    static func parseMV(_ f: RemoteFile, names: [String], rootName: String, rootDir: String?) -> MusicTrack {
        var t = parse(f, names: names, rootName: rootName, rootDir: rootDir)
        var title = f.baseName.trimmed
        title = mvJunk.stringByReplacingMatches(in: title, range: NSRange(title.startIndex..., in: title), withTemplate: "").trimmed
        title = title.replacingOccurrences(of: "_", with: " ").trimmed
        // 文件名里的「歌手 - 歌名」优先于文件夹
        for sep in [" - ", " – ", " — "] {
            if let r = title.range(of: sep) {
                let left = String(title[..<r.lowerBound]).trimmed, right = String(title[r.upperBound...]).trimmed
                if !left.isEmpty, !right.isEmpty, left.count <= 40 {
                    t.artist = left
                    title = right
                }
                break
            }
        }
        // 开头的编号「01. 」
        if let r = title.range(of: #"^\d{1,3}\s*[\.、．_\s]\s*(?=\S)"#, options: .regularExpression) { title.removeSubrange(r) }
        t.title = title.isEmpty ? f.baseName : title
        t.album = "MV"
        t.track = nil
        t.disc = nil
        t.cover = nil
        return t
    }
    private static let mvJunk = try! NSRegularExpression(
        pattern: #"\s*[\[\(【（][^\]\)】）]*(mv|m/v|official|video|官方|高清|超清|蓝光|1080|720|2160|4k|8k|hd|hevc|x26[45]|h26[45]|60fps|live|现场)[^\]\)】）]*[\]\)】）]"#,
        options: [.caseInsensitive])

    /// 这位歌手的 MV：名字相同，或合唱名单里有他（「A & B」「A、B」「A feat. B」）
    func mvs(artist name: String) -> [MusicTrack] {
        let n = name.trimmed.lowercased()
        guard !n.isEmpty else { return [] }
        // 1.23.49：主名和别名都算（周杰伦 = Jay Chou）
        let all = ArtistAlias.shared.names(of: ArtistAlias.canon(name.trimmed))
        // 1.23.114：忽略大小写、空格、全半角、简繁体；MV 歌手名本身合并到这位歌手也算
        let want = Set((all.union([n])).map(ArtistAlias.norm)).filter { !$0.isEmpty }
        let canon = ArtistAlias.canon(name.trimmed).lowercased()
        return mvs.filter { t in
            let ns = Self.artistNames(t.artist)
            return !Set(ns.map(ArtistAlias.norm)).isDisjoint(with: want) || ns.contains { ArtistAlias.canon($0).lowercased() == canon }
        }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    static func artistNames(_ s: String) -> Set<String> {
        let low = s.lowercased()
        var parts = [low]
        let seps = [" & ", "&", "、", ",", "，", "/", " x ", " feat. ", " feat ", " ft. ", "+"]
        var cur = [low]
        for sep in seps { cur = cur.flatMap { $0.components(separatedBy: sep) } }
        parts += cur
        return Set(parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
    }

    /// 所有 MV，按歌手再按歌名
    var allMVs: [MusicTrack] {
        mvs.sorted {
            $0.artist != $1.artist ? $0.artist.localizedStandardCompare($1.artist) == .orderedAscending
                : $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    /// 用视频播放器放：先停音乐
    func playMV(_ t: MusicTrack) {
        guard let src = SourceStore.shared.source(t.sourceId) else { lastResult = "文件源已删除，放不了这个 MV"; return }
        MusicPlayer.shared.pause()
        PlaybackRouter.shared.play(PlayRequest(source: src, file: t.file, siblings: [], title: "\(t.artist) - \(t.title)"))
    }
}

/// MV 格子：16:9，有同名图片就用图片，没有就是渐变 + 播放符号
struct MusicMVTile: View {
    var mv: MusicTrack
    var showArtist = true
    /// 597 MV 页按代码包 5_MV：缩略图圆角 12 无相框、时长牌右下 6/6
    /// 黑 60% 圆角 8 字 11/600 内边距 2/7（无播放图标）、题 14/600 上距 8、
    /// 歌手 12 白 55% 上距 2、文字不内缩。歌手 MV/搜索等其他入口保持原样。
    var sub597 = false

    /// 640 标题主副分开：尾部括号副标题省略（「诗画中国 (诗画中国主题…)」→「诗画中国」），原标题数据不动
    static func mainTitle640(_ title: String) -> String {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard t.hasSuffix(")") || t.hasSuffix("）"),
              let open = t.lastIndex(where: { $0 == "(" || $0 == "（" }) else { return title }
        let main = String(t[..<open]).trimmingCharacters(in: .whitespaces)
        return main.isEmpty ? title : main
    }

    var body: some View {
        Button { MusicStore.shared.playMV(mv) } label: {
            VStack(alignment: .leading, spacing: 0) {
                // 1.23.113：真实画面缩略图、大圆角轻阴影、右下时长胶囊
                Color.clear
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { MVThumbView(mv: mv, flat640: sub597) }
                    .overlay(alignment: .bottomTrailing) {
                        if let d = mv.duration, d > 0 {
                            if sub597 {
                                // 640 时长牌 .dur 右下6、字11/700、内边距2/6、圆角6、黑60%
                                Text(MusicTime.text(d))
                                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(Color.black.opacity(0.6))
                                    }
                                    .padding(6)
                            } else {
                                // 1.23.279 参考图 10：时长 + ▶ 的小胶囊（网格长列表：静态深紫面+黑染色，不逐格真玻璃）
                                HStack(spacing: 5) {
                                    Text(MusicTime.text(d)).font(.system(size: 12, weight: .semibold).monospacedDigit())
                                    Image(systemName: "play.circle.fill").font(.system(size: 12))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background { MusicRowStaticSurface(shape: Capsule(), tint: Color.black.opacity(0.25)) }
                                .padding(8)
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: sub597 ? 12 : 14, style: .continuous))
                    // 640 缩略图去白细边（MV 页关 rim，同专辑页 638 口径），只留圆角12与影0/8/20黑35%
                    .musicCoverRim(sub597 ? 12 : 14, enabled: !sub597)
                    .modifier(MusicMVFrame597(on: !sub597))
                    .shadow(color: .black.opacity(sub597 ? 0.35 : 0.3),
                            radius: sub597 ? 20 : 8, y: sub597 ? 8 : 4)
                Text(sub597 ? Self.mainTitle640(mv.title) : mv.title)
                    .font(.system(size: sub597 ? 14 : 13.5, weight: sub597 ? .semibold : .medium))
                    .foregroundStyle(.white).lineLimit(1).truncationMode(.tail)
                    .padding(.horizontal, sub597 ? 0 : 6)
                    .padding(.top, sub597 ? 8 : 6)
                if showArtist {
                    Text(mv.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, sub597 ? 0 : 6)
                        .padding(.top, 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 两列 MV 网格
/// 597 MV 页去掉相框内缩（包内缩略图满列宽）；其他入口保留 1.23.279 相框
private struct MusicMVFrame597: ViewModifier {
    var on: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if on { content.musicRowStaticFrame(14, inset: 5) } else { content }
    }
}

struct MusicMVGrid: View {
    var list: [MusicTrack]
    var showArtist = true
    var sub597 = false
    @Environment(\.musicWidth) private var mWidth
    @Environment(\.horizontalSizeClass) private var hSize

    var body: some View {
        if list.isEmpty {
            Text("还没有 MV。把放 MV 的文件夹按「音乐」加进音乐库，或重新扫描已经加过的音乐文件夹，里面的视频文件就会出现在这里。")
                .font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 20)
        } else {
            // 597 行距 18（列距 12 在 mvColumns）；其他入口原 12
            LazyVGrid(columns: MusicLayout.mvColumns(mWidth, hSize), alignment: .leading,
                      spacing: sub597 ? 18 : 12) {
                ForEach(list) { MusicMVTile(mv: $0, showArtist: showArtist, sub597: sub597) }
            }
        }
    }
}

/// 1.23.142 歌手的全部 MV
struct MusicArtistMVsView: View {
    var name: String
    @ObservedObject private var store = MusicStore.shared
    @State private var mvCache = MusicDerivedCache<[MusicTrack]>()
    var body: some View {
        // mvs(artist:) 全量过滤+排序原来每次 body 都跑；按 MV 指纹+歌手名缓存
        let list = mvCache.get(MusicLibKey.mix([MusicLibKey.tracks(store.mvs), name.hashValue])) {
            store.mvs(artist: name)
        }
        ScrollView {
            MusicMVGrid(list: list, showArtist: false).padding(14).padding(.bottom, 120)
        }
        .navigationTitle("\(ArtistAlias.display(name)) 的 MV")
        .background(MusicUnifiedBackdrop())   // 1.23.348 与主页统一
    }
}
