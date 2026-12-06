import SwiftUI

// MARK: - 1.23.47 选择目录（添加网盘后 / 网盘长按「选择目录」）
// 参考用户录屏：每个文件夹前有圆圈勾选，勾上后右侧出现「目录里的内容」胶囊（影视 / 音乐 / 有声书 / 播客 / 环境音），
// 点文件夹名进入子目录；底部是已选目录的胶囊（可点 × 去掉）、「N 个目录已选择」和「清除全部」；顶部 取消 / 完成。
// 完成时按差异写入：影视 → FolderFavorites（收藏并加入媒体库），其余 → MusicStore 音乐库。

enum PickKind: Hashable {
    case video
    case music(MusicKind)
    var title: String { if case .music(let k) = self { return k.title }; return "影视" }
    var icon: String { if case .music(let k) = self { return k.icon }; return "film" }
    static var all: [PickKind] { [.video] + MusicKind.folderKinds.map { .music($0) } }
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
            if let d = f.dir { list.append(PickedDir(dir: d, kind: .video)) }
        }
        for f in MusicStore.shared.folders where f.sourceId == source.id {
            if let d = f.dir, !list.contains(where: { $0.id == d.id }) { list.append(PickedDir(dir: d, kind: .music(f.k))) }
        }
        picked = list
        original = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    func isOn(_ d: RemoteFile) -> Bool { picked.contains { $0.id == d.id } }
    func kind(_ d: RemoteFile) -> PickKind? { picked.first { $0.id == d.id }?.kind }
    func toggle(_ d: RemoteFile) {
        if let i = picked.firstIndex(where: { $0.id == d.id }) { picked.remove(at: i); return }
        let k: PickKind = FolderFavorites.musicKind(d.name).map { .music($0) } ?? (defaultMusic ? .music(.music) : .video)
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
            case .video: FolderFavorites.shared.setVideo(source, p.dir, on: false)
            case .music:
                if let f = MusicStore.shared.folders.first(where: { $0.sourceId == source.id && $0.dir?.id == p.dir.id }) { MusicStore.shared.removeFolder(f) }
            }
        }
        func set(_ p: PickedDir) {
            switch p.kind {
            case .video: FolderFavorites.shared.setVideo(source, p.dir, on: true)
            case .music(let k): _ = MusicStore.shared.addFolder(source: source, dir: p.dir, kind: k)
            }
        }
        for (id, old) in original {
            guard let new = now[id] else { unset(old); removed += 1; continue }
            if new.kind == old.kind { continue }
            // 影视 ⇄ 音乐 要先从原来那边拿掉；音乐类型之间 addFolder 会直接改类型
            if case .music = old.kind, case .music = new.kind {} else { unset(old) }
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
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { let msg = model.commit(); dismiss(); onDone(msg) }.bold()
                    }
                }
                .safeAreaInset(edge: .bottom) { bottomBar }
        }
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
                                .buttonStyle(.plain)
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
        .background(.bar)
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
        List {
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
        }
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
            .buttonStyle(.borderless)
            NavigationLink(value: d) {
                HStack(spacing: 10) {
                    Image(systemName: "folder.fill").foregroundStyle(.blue)
                    Text(d.name).lineLimit(1)
                    Spacer(minLength: 6)
                    if on, let k = model.kind(d) {
                        Menu {
                            Section("目录里的内容") {
                                ForEach(PickKind.all, id: \.self) { pk in
                                    Button { model.setKind(d, pk) } label: {
                                        Label(pk.title, systemImage: pk == k ? "checkmark" : pk.icon)
                                    }
                                }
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
        .listRowBackground(on ? Color.accentColor.opacity(0.08) : nil)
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
