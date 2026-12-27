import SwiftUI

// MARK: - 1.23.47 选择目录（添加网盘后 / 网盘长按「选择目录」）
// 参考用户录屏：每个文件夹前有圆圈勾选，勾上后右侧出现「目录里的内容」胶囊（影视 / 音乐 / 有声书 / 播客 / 环境音），
// 点文件夹名进入子目录；底部是已选目录的胶囊（可点 × 去掉）、「N 个目录已选择」和「清除全部」；顶部 取消 / 完成。
// 完成时按差异写入：影视 → FolderFavorites（收藏并加入媒体库），其余 → MusicStore 音乐库。

enum PickKind: Hashable {
    /// 影视：类型 + 归属（1.23.48，和星标旁的胶囊同一套）
    case video(FolderRule)
    case music(MusicKind)
    case reading(ReadKind)   // 923 选择目录也能选阅读，以前只有影视/音频，漫画/小说只能落影视
    static let auto = PickKind.video(FolderRule())
    var title: String { if case .music(let k) = self { return k.title }; if case .reading(let k) = self { return k.title }; if case .video(let r) = self { return r.isEmpty ? "影视" : r.label }; return "" }
    var icon: String { if case .music(let k) = self { return k.icon }; if case .reading(let k) = self { return k.icon }; if case .video(let r) = self { return r.isEmpty ? "film" : r.icon }; return "film" }
    var isVideo: Bool { if case .video = self { return true }; return false }
    var channel923: Int { switch self { case .video: 0; case .music: 1; case .reading: 2 } }
    var rule: FolderRule { if case .video(let r) = self { return r }; return FolderRule() }
}

struct PickedDir: Identifiable, Hashable {
    var dir: RemoteFile
    var kind: PickKind
    var id: String { dir.id }
}

@MainActor
final class DrivePickModel: ObservableObject {
    let source: MediaSource
    let defaultMusic: Bool
    @Published var picked: [PickedDir] = []
    private var original: [String: PickedDir] = [:]

    init(source: MediaSource, defaultMusic: Bool) {
        self.source = source
        self.defaultMusic = defaultMusic
        var list: [PickedDir] = []
        for f in FolderFavorites.shared.items where f.sourceId == source.id {
            if let d = f.dir {
                let r = FolderFavorites.shared.coverPath(source, d).flatMap { FolderRules.own(source.id, $0) } ?? FolderRule()
                list.append(PickedDir(dir: d, kind: .video(r)))
            }
        }
        for f in MusicStore.allFolders where f.sourceId == source.id {
            if let d = f.dir, !list.contains(where: { $0.id == d.id }) { list.append(PickedDir(dir: d, kind: .music(f.k))) }
        }
        for f in ReadingStore.shared.folders where f.sourceId == source.id {
            if let d = f.dir, !list.contains(where: { $0.id == d.id }) { list.append(PickedDir(dir: d, kind: .reading(f.kind))) }
        }
        picked = list
        original = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    func isOn(_ d: RemoteFile) -> Bool { picked.contains { $0.id == d.id } }
    func kind(_ d: RemoteFile) -> PickKind? { picked.first { $0.id == d.id }?.kind }
    func toggle(_ d: RemoteFile) {
        if let i = picked.firstIndex(where: { $0.id == d.id }) { picked.remove(at: i); return }
        // 923 按名自动归类：音乐优先（有声小说），其次阅读（漫画/小说），都没有才影视/默认音乐
        // 926 手动设过影视类型的不按名改道回阅读/音乐
        if FolderFavorites.shared.manualVideo926(source, d) {
            picked.append(PickedDir(dir: d, kind: .video(FolderRule()))); return
        }
        let k: PickKind = FolderFavorites.musicKind(d.name).map { .music($0) }
            ?? FolderFavorites.readKind923(d.name).map { .reading($0) }
            ?? (defaultMusic ? .music(.music) : .auto)
        picked.append(PickedDir(dir: d, kind: k))
    }
    func setKind(_ d: RemoteFile, _ k: PickKind) {
        if let i = picked.firstIndex(where: { $0.id == d.id }) { picked[i].kind = k } else { picked.append(PickedDir(dir: d, kind: k)) }
    }
    func remove(_ p: PickedDir) { picked.removeAll { $0.id == p.id } }
    func clear() { picked = [] }

    /// 写入差异，返回提示
    func commit() -> String? {
        let now = Dictionary(picked.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var added = 0, removed = 0
        func unset(_ p: PickedDir) {
            switch p.kind {
            case .video:
                if let path = FolderFavorites.shared.coverPath(source, p.dir) { FolderRules.set(source.id, path, nil) }
                FolderFavorites.shared.setVideo(source, p.dir, on: false)
            case .music:
                if let f = MusicStore.folder(source.id, p.dir) { MusicStore.shared.removeFolder(f) }
            case .reading:
                _ = ReadingStore.shared.setFolderKind(source: source, dir: p.dir, kind: nil)
            }
        }
        func set(_ p: PickedDir) {
            switch p.kind {
            case .video(let r):
                FolderFavorites.setManualVideo926(source.id, p.dir.id, true)   // 926 勾影视写显式标记
                FolderFavorites.shared.setVideo(source, p.dir, on: true)
                if let path = FolderFavorites.shared.coverPath(source, p.dir) { FolderRules.set(source.id, path, r.isEmpty ? nil : r) }
            case .music(let k): FolderFavorites.setManualVideo926(source.id, p.dir.id, false); _ = MusicStore.shared.addFolder(source: source, dir: p.dir, kind: k)
            case .reading(let k): FolderFavorites.setManualVideo926(source.id, p.dir.id, false); _ = ReadingStore.shared.add(source: source, dir: p.dir, kind: k)
            }
        }
        for (id, old) in original {
            guard let new = now[id] else { unset(old); removed += 1; continue }
            if new.kind == old.kind { continue }
            // 影视 ⇄ 音乐 要先从原来那边拿掉；音乐类型之间 addFolder 会直接改类型
            if old.kind.channel923 != new.kind.channel923 { unset(old) }   // 923 三库互迁先从原来那边拿掉
            set(new); added += 1
        }
        for p in picked where original[p.id] == nil { set(p); added += 1 }
        if added == 0 && removed == 0 { return nil }
        var parts: [String] = []
        if added > 0 { parts.append("已添加 / 更新 \(added) 个目录") }
        if removed > 0 { parts.append("移除 \(removed) 个") }
        return parts.joined(separator: "，")
    }
}

struct DriveFolderPicker: View {
    @StateObject private var model: DrivePickModel
    @Environment(\.dismiss) private var dismiss
    var onDone: (String?) -> Void = { _ in }

    init(source: MediaSource, defaultMusic: Bool, onDone: @escaping (String?) -> Void = { _ in }) {
        _model = StateObject(wrappedValue: DrivePickModel(source: source, defaultMusic: defaultMusic))
        self.onDone = onDone
    }

    var body: some View {
        NavigationStack {
            PickerDirList(dir: nil, title: model.source.name)
                .navigationDestination(for: RemoteFile.self) { PickerDirList(dir: $0, title: $0.name) }
                .toolbar {
                    // 831 顶栏换 SourceSheetKit 胶囊钮（子目录推页保留导航栈）
                    ToolbarItem(placement: .cancellationAction) {
                        SheetCapsuleButton(title: "取消") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        SheetCapsuleButton(title: "完成", prominent: true) {
                            let msg = model.commit(); dismiss(); onDone(msg)
                        }
                    }
                }
                .safeAreaInset(edge: .bottom) { bottomBar }
        }
        .whitePage758()   // backdrop 提根部：整栈白底/浅色/字号锁定，子目录页不再各挂
        .presentationDragIndicator(.visible)   // 831 SourceSheetKit 抓手+圆角38
        .presentationBackground { Color.white }   // 849 白底页呈现底白，深色页不露深玻璃边
        .presentationCornerRadius(38)
        .environmentObject(model)
        .environmentObject(SourceStore.shared)
        .interactiveDismissDisabled(!model.picked.isEmpty)
    }

    @ViewBuilder private var bottomBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.picked.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.picked) { p in
                            HStack(spacing: 6) {
                                Image(systemName: "folder.fill").font(.caption).foregroundStyle(.secondary)
                                Text(p.dir.name).font(.footnote).lineLimit(1)
                                Button { withAnimation { model.remove(p) } } label: {
                                    Image(systemName: "xmark.circle.fill").font(.footnote).foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain).accessibilityLabel("移除\(p.dir.name)").hit44(10)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Capsule().fill(Color(.tertiarySystemFill)))
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            HStack {
                Label("\(model.picked.count) 个目录已选择", systemImage: "checkmark.circle.fill")
                    .font(.footnote).foregroundStyle(model.picked.isEmpty ? Color.secondary : Color.accentColor)
                Spacer()
                Button("清除全部") { withAnimation { model.clear() } }
                    .font(.footnote).disabled(model.picked.isEmpty)
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 10)
        .glass(in: Rectangle(), tint: Color.black.opacity(0.05))   // 758 白底底栏淡灰玻璃 // 液态玻璃 2.0 清玻璃底栏（原 .bar Material）
    }
}

private struct PickerDirList: View {
    let dir: RemoteFile?
    let title: String
    @EnvironmentObject private var model: DrivePickModel
    @EnvironmentObject private var store: SourceStore
    @State private var dirs: [RemoteFile] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        List { Group {
            if loading {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
            } else if let error {
                Text(error).font(.footnote).foregroundStyle(.secondary)
                Button("重试") { Task { await load() } }
            } else if dirs.isEmpty {
                Text("这里没有子文件夹").font(.footnote).foregroundStyle(.secondary)
            } else {
                Section(dir == nil ? "根目录" : "子文件夹") {
                    ForEach(dirs) { d in row(d) }
                }
            }
        }.glassRows() }.scrollContentBackground(.hidden)   // 白底由根部 whitePage758 提供
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { if dirs.isEmpty { await load() } }
    }

    private func row(_ d: RemoteFile) -> some View {
        let on = model.isOn(d)
        return HStack(spacing: 12) {
            Button { withAnimation(.snappy) { model.toggle(d) } } label: {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(on ? Color.accentColor : Color.secondary)
                    .frame(width: 30, height: 40).contentShape(Rectangle())
            }
            .buttonStyle(.borderless).accessibilityLabel(on ? "取消选择\(d.name)" : "选择\(d.name)").hit44(6)
            NavigationLink(value: d) {
                HStack(spacing: 10) {
                    Image(systemName: "folder.fill").foregroundStyle(.blue)
                    Text(d.name).lineLimit(1)
                    Spacer(minLength: 6)
                    if on, let k = model.kind(d) {
                        LockedMenu {
                            Section("影视类型") {
                                Button { model.setKind(d, .video(FolderRule(type: nil, brand: k.rule.brand))) } label: {
                                    Label("自动识别", systemImage: k.isVideo && k.rule.type == nil ? "checkmark" : "wand.and.rays")
                                }
                                ForEach(FolderVideoType.allCases) { t in
                                    Button { model.setKind(d, .video(FolderRule(type: t, brand: k.rule.brand))) } label: {
                                        Label(t.name, systemImage: k.isVideo && k.rule.type == t ? "checkmark" : t.icon)
                                    }
                                }
                            }
                            Section("音频（放进音乐库）") {
                                ForEach(MusicKind.allCases) { mk in
                                    Button { model.setKind(d, .music(mk)) } label: {
                                        Label(mk.title, systemImage: k == .music(mk) ? "checkmark" : mk.icon)
                                    }
                                }
                            }
                            Section("阅读（放进阅读库）") {
                                ForEach(ReadKind.allCases) { rk in
                                    Button { model.setKind(d, .reading(rk)) } label: {
                                        Label(rk.title, systemImage: k == .reading(rk) ? "checkmark" : rk.icon)
                                    }
                                }
                            }
                            if k.isVideo {
                                LockedMenu {
                                    Button { model.setKind(d, .video(FolderRule(type: k.rule.type, brand: nil))) } label: {
                                        Label("无", systemImage: k.rule.brand == nil ? "checkmark" : "circle")
                                    }
                                    ForEach(FolderRules.brands, id: \.self) { b in
                                        Button { model.setKind(d, .video(FolderRule(type: k.rule.type, brand: b))) } label: {
                                            Label(b.name, systemImage: k.rule.brand == b ? "checkmark" : b.icon)
                                        }
                                    }
                                } label: { Label("归属：\(k.rule.brand?.name ?? "无")", systemImage: "tag") }
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: k.icon).font(.caption2)
                                Text(k.title).font(.caption)
                                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold))
                            }
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .listRowBackground(on ? Color.accentColor.opacity(0.08) : SourceInk759.card)   // 未选态浅灰卡（原 nil 露系统底）
    }

    private func load() async {
        loading = true; error = nil
        defer { loading = false }
        do {
            let src = store.source(model.source.id) ?? model.source
            let list = try await store.provider(for: src).list(dir)
            dirs = list.filter(\.isDir).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        } catch { self.error = "读取失败：\(error.localizedDescription)" }
    }
}
