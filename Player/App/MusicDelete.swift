import SwiftUI

// MARK: - 音乐多选 › 删除源文件
// 115 / 阿里云盘 / 百度 / 123 / OneDrive / Dropbox / Box / Yandex / pCloud 只进回收站；
// 本机、WebDAV、CloudDrive2 是永久删除；夸克、光鸭、SMB、Emby / Jellyfin 不删，弹窗里会写明跳过。

struct MusicDeleteGroup: Identifiable {
    var id: UUID
    var name: String
    var kind: RemoteDelete
    var tracks: [MusicTrack]
}

extension MusicStore {
    /// CUE 分轨删的是整轨文件：同一文件的其他分轨一起算进来
    func expandCue(_ ts: [MusicTrack]) -> [MusicTrack] {
        let files = Set(ts.filter(\.isCue).map { $0.sourceId.uuidString + ":" + $0.file.id })
        guard !files.isEmpty else { return ts }
        let have = Set(ts.map(\.id))
        return ts + MusicStore.allTracks.filter { $0.isCue && !have.contains($0.id) && files.contains($0.sourceId.uuidString + ":" + $0.file.id) }
    }

    func deleteGroups(_ ts: [MusicTrack]) -> [MusicDeleteGroup] {
        let ts = expandCue(ts)
        return Dictionary(grouping: ts, by: \.sourceId).map { sid, list in
            guard let s = SourceStore.shared.source(sid) else {
                return MusicDeleteGroup(id: sid, name: "已移除的文件源", kind: .unsupported, tracks: list)
            }
            return MusicDeleteGroup(id: sid, name: s.name.isEmpty ? s.kind.title : s.name,
                                    kind: SourceStore.shared.provider(for: s).deleteKind, tracks: list)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func deleteMessage(_ gs: [MusicDeleteGroup]) -> String {
        // 1.23.547 确认弹窗先写清总共选了几首；永久删除的源在下面逐行注明无法恢复
        var lines = ["共选 \(gs.reduce(0) { $0 + $1.tracks.count }) 首，删除的是源文件，不是只从列表移除。"]
        lines += gs.map { "\($0.name)：\($0.tracks.count) 首，\($0.kind.note)" }
        if gs.contains(where: { $0.kind != .unsupported }) {
            lines.append("")
            lines.append("删除成功的歌会从音乐库、收藏和歌单里移除，并清掉本机缓存、封面和歌词缓存。网盘上的同名 .lrc 不会删。")
        }
        if gs.contains(where: { $0.tracks.contains(where: \.isCue) }) {
            lines.append("CUE 分轨删除的是整轨文件，同一文件的其他分轨也会一起移除（.cue 文件本身不删）。")
        }
        if gs.contains(where: { $0.kind == .trash("移入 115 回收站") }) {
            lines.append("115 每 100 首一批，批次间隔 3 秒，防止风控。")
        }
        return lines.joined(separator: "\n")
    }

    /// 返回失败的（歌名，原因）
    func deleteSourceFiles(_ ts: [MusicTrack]) async -> [(title: String, why: String)] {
        let gs = deleteGroups(ts)
        // 正在播放 / 排在队列里的先拿掉
        MusicPlayer.shared.drop(Set(gs.filter { $0.kind != .unsupported }.flatMap(\.tracks).map(\.id)))
        var failed: [(title: String, why: String)] = []
        var gone = Set<String>()
        for g in gs {
            guard g.kind != .unsupported, let s = SourceStore.shared.source(g.id) else {
                failed += g.tracks.map { (title: $0.title, why: "\(g.name) 暂不支持删除") }
                continue
            }
            var seenFiles = Set<String>()
            let files = g.tracks.map(\.file).filter { seenFiles.insert($0.id).inserted }
            let fail = await SourceStore.shared.provider(for: s).deleteMany(files)
            for t in g.tracks {
                if let w = fail[t.file.id] { failed.append((t.title, w)) } else { gone.insert(t.id) }
            }
            for st in MusicStore.stores { st.purgeDeleted(gone) }          // 每个来源删完就更新，别的来源失败也不影响（1.23.188：音乐 / 有声书各自的库）
        }
        return failed
    }

    /// 源文件已删：移出曲库，清本机缓存、歌词缓存和没人再用的封面，收藏 / 歌单同步去掉
    func purgeDeleted(_ ids: Set<String>) {
        let removed = tracks.filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return }
        let kept = tracks.filter { !ids.contains($0.id) }
        let stillUsed = Set(kept.compactMap(\.cover) + mvs.compactMap(\.cover))   // A20 MV 还在用的封面不删
        for t in removed {
            MusicOffline.shared.remove(t)
            try? FileManager.default.removeItem(at: Lyrics.cacheURL(t.id))
            if let c = t.cover, !c.hasPrefix("http"), !stillUsed.contains(c) {
                try? FileManager.default.removeItem(at: coversDir.appendingPathComponent(c))
            }
        }
        tracks = kept
        MusicUserData.shared.forget(ids)
        save()
    }
}

/// 多选时底部的操作条
struct MusicSelectBar: View {
    var count: Int
    var busy: Bool
    var disabledReason: String?
    var onCancel: () -> Void
    var onAll: () -> Void
    var onDelete: () -> Void
    /// 1.23.33：专辑多选时「合并为一张」（选了 2 张以上才可点）
    var mergeCount: Int = 0
    var onMerge: (() -> Void)? = nil
    var ink806: Color? = nil   // 818 专辑/歌手页按封面明暗传墨色，accent 钮随之翻（浅封面黑、深封面白）
    @Environment(\.isWhitePage758) private var white781   // 781 音乐白页选择条白底深字；深色页原玻璃不变

    private var accent818: Color { ink806 ?? (white781 ? SourceInk759.primary : Color.accentColor) }   // 818
    var body: some View {
        VStack(spacing: 6) {
            if let r = disabledReason { Text(r).font(.system(size: 12)).foregroundStyle(ink806?.opacity(0.65) ?? (white781 ? SourceInk759.secondary : Color.secondary)) }
            HStack(spacing: 12) {
                Button("取消", action: onCancel)
                    .foregroundStyle(accent818)
                Button("全选", action: onAll)
                    .foregroundStyle(accent818)
                Spacer()
                if busy {
                    ProgressView().controlSize(.small)
                        .tint(ink806 ?? (white781 ? SourceInk759.primary : nil))
                    Text("正在删除…").font(.system(size: 15))
                        .foregroundStyle(ink806 ?? (white781 ? SourceInk759.primary : Color.primary))
                } else {
                    if let onMerge {
                        Button(action: onMerge) { Label("合并为一张", systemImage: "square.stack.3d.down.right") }
                            .foregroundStyle(accent818)
                            .disabled(mergeCount < 2 || disabledReason != nil)
                    }
                    Button(role: .destructive, action: onDelete) {
                        Label(count == 0 ? "删除源文件" : "删除源文件（\(count) 首）", systemImage: "trash")
                            .foregroundStyle(Color.red)   // 781 白页 tint 深色会压掉 destructive 红，显式给红（深底原也是红）
                    }
                    .disabled(count == 0 || disabledReason != nil)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background {
            if white781 {
                // 781 白页选择条纯白浮条 + 细边 + 淡影（原清玻璃在白底上无边界）
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white)
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(SourceInk759.cardLine, lineWidth: 0.5))
                    .shadow(color: Color.black.opacity(0.08), radius: 12, y: 4)
            } else {
                MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous), clear: true)
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 6)
        .dynamicTypeSize(.large)   // 781 字号锁定（白页本已锁，选择条自带防挂在未锁容器）
        .disabled(busy)
    }
}

/// 选择状态下的勾
struct MusicCheck: View {
    var on: Bool
    var ink806: Color? = nil   // 806 专辑/歌手浅底勾显式墨色
    @Environment(\.colorScheme) private var scheme738   // 738 歌手页浅底勾翻黑
    @Environment(\.isWhitePage758) private var white781   // 781 音乐白页勾翻黑（不只靠 colorScheme）
    var body: some View {
        Image(systemName: on ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 20))   // 781 原 title3 字号锁定（20pt 等值）
            .foregroundStyle(on ? (ink806 ?? ((white781 || scheme738 != .dark) ? Color.black : Color.white))
                                : (ink806?.opacity(0.45) ?? (white781 ? SourceInk759.tertiary : Color.secondary)))
    }
}

// MARK: - 长按「删除歌曲」/ 专辑页、歌手页多选删除：共用一个确认弹窗（挂在根视图和播放页上）

@MainActor
final class MusicDeleteCenter: ObservableObject {
    static let shared = MusicDeleteCenter()
    @Published var ask = false
    @Published private(set) var groups: [MusicDeleteGroup] = []
    @Published private(set) var busy = false
    @Published var result: String?
    private var done: (() -> Void)?

    func request(_ ts: [MusicTrack], done: (() -> Void)? = nil) {
        let ts = ts.filter { !RadioStore.isRadio($0) }
        // 933 忙/选的全是电台不再静默像假钮
        if busy { MusicToast851.shared.show("正在删除源文件，等它完成"); return }
        guard !ts.isEmpty else { MusicToast851.shared.show("选中的没有可删除的源文件"); return }
        // 933 原只查音乐库，有声书扫描中删书不拦、与扫描写回打架；两库都查
        if MusicStore.shared.scanning != nil || MusicStore.books.scanning != nil { result = "正在扫描或读取标签，完成后才能删除。"; return }
        groups = MusicStore.shared.deleteGroups(ts)
        self.done = done
        ask = true
    }

    var title: String {
        let n = groups.filter { $0.kind != .unsupported }.reduce(0) { $0 + $1.tracks.count }
        return n == 0 ? "选中的歌都不能删除" : "删除 \(n) 首歌的源文件？"
    }
    var canDelete: Bool { groups.contains { $0.kind != .unsupported } }

    func run() {
        // 933 确认框开着时扫描可能刚开始：真正删之前再查一次
        if MusicStore.shared.scanning != nil || MusicStore.books.scanning != nil {
            result = "正在扫描或读取标签，完成后才能删除。"; return
        }
        let ts = groups.filter { $0.kind != .unsupported }.flatMap(\.tracks)
        let skipped: [(title: String, why: String)] = groups.filter { $0.kind == .unsupported }.flatMap(\.tracks).map { ($0.title, "这个文件源暂不支持删除") }
        guard !ts.isEmpty else { return }
        busy = true
        Task {
            let failed = await MusicStore.shared.deleteSourceFiles(ts) + skipped
            let ok = ts.count - failed.count + skipped.count
            var lines = ["已删除 \(ok) 首" + (failed.isEmpty ? "。" : "，失败 \(failed.count) 首：")]
            lines += failed.prefix(30).map { "\($0.0)：\($0.1)" }
            if failed.count > 30 { lines.append("……还有 \(failed.count - 30) 首") }
            busy = false
            done?(); done = nil
            result = lines.joined(separator: "\n")
        }
    }
    func cancel() { done = nil }
}

struct MusicDeleteHost: ViewModifier {
    @Environment(\.isWhitePage758) private var white781   // 781 白页删除中胶囊白底深字
    @ObservedObject private var c = MusicDeleteCenter.shared
    @ObservedObject private var stack = HostStack.delete
    @State private var me = UUID()
    func body(content: Content) -> some View {
        content
            .onAppear { stack.push(me) }
            .onDisappear { stack.pop(me) }
            .alert(c.title, isPresented: Binding(get: { stack.isTop(me) && c.ask }, set: { c.ask = $0 })) {
                if c.canDelete { Button("删除", role: .destructive) { c.run() } }
                Button("取消", role: .cancel) { c.cancel() }
            } message: { Text(MusicStore.deleteMessage(c.groups)) }
            .alert("删除结果", isPresented: Binding(get: { stack.isTop(me) && c.result != nil && !c.ask }, set: { if !$0 { c.result = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(c.result ?? "") }
            .overlay(alignment: .top) {
                if c.busy {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(white781 ? SourceInk759.primary : Color.white)
                        Text("正在删除源文件…").font(.system(size: 13))
                            .foregroundStyle(white781 ? SourceInk759.primary : Color.white)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background {
                        if white781 {
                            Capsule().fill(Color.white)
                                .overlay(Capsule().strokeBorder(SourceInk759.cardLine, lineWidth: 0.5))
                                .shadow(color: Color.black.opacity(0.08), radius: 10, y: 3)
                        } else {
                            MusicGlassSurface(shape: Capsule(), tint: Color.black.opacity(0.35))
                        }
                    }.padding(.top, 6)
                }
            }
    }
}

/// 列表行的多选状态（没有就是普通行）
struct MusicSelect {
    var on: Bool
    var picked: Bool
    var toggle: () -> Void
    /// 长按菜单里的「多选」：进入多选并选中这一行
    var begin: () -> Void
}
