import SwiftUI
import UIKit

// MARK: - 1.23.50 从网盘导入字幕（用户 2026-12-07）
// 播放时「导入字幕 › 从网盘选择」：直接打开这个视频所在的文件夹，只列子文件夹和字幕文件，可以往上一层或进子文件夹。
// 选中后下载、转 UTF-8，加载并切过去（系统播放器会带着字幕切到 MPV）。
// 列目录走 ScanCenter.browse（和文件源同一个限流闸门）；115 也只是用户手动点开的这一层，不批量读。

@MainActor
enum CloudSubPicker {
    static func present(_ c: PlayerController) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let root = (scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first)?.rootViewController else { return }
        var top = root
        while let p = top.presentedViewController, !p.isBeingDismissed { top = p }
        let source = SourceStore.shared.source(c.request.source.id) ?? c.request.source
        var host: UIHostingController<CloudSubPickerView>?
        let view = CloudSubPickerView(source: source, video: c.request.file, siblings: c.request.siblings,
                                      close: { host?.dismiss(animated: true) },
                                      pick: { name, url in host?.dismiss(animated: true); c.addSubFile(url, name: name) })
        let vc = UIHostingController(rootView: view)
        host = vc
        vc.modalPresentationStyle = .formSheet
        vc.overrideUserInterfaceStyle = .light   // 765 白底页：呈现层同步浅色，导航栏/文字深色可读
        top.present(vc, animated: true)
    }

    /// 某个文件 / 文件夹所在的上一层（从扫描快照里找）。found = false：快照里没有，不知道上一层
    static func parent(of id: String, source: MediaSource) -> (found: Bool, dir: RemoteFile?) {
        let db = ScanCenter.shared.db(source.id)
        for snap in db.dirs.values where snap.children.contains(where: { $0.id == id }) { return (true, snap.dir) }
        return (false, nil)
    }
}

struct CloudSubPickerView: View {
    let source: MediaSource
    let video: RemoteFile
    let siblings: [RemoteFile]
    var close: () -> Void
    var pick: (String, URL) -> Void

    /// 当前在看的文件夹（nil = 网盘根目录）
    @State private var dir: RemoteFile?
    @State private var started = false
    @State private var files: [RemoteFile] = []
    @State private var loading = true
    @State private var error: String?
    @State private var busy: String?
    @State private var searching = false
    @State private var query = ""
    @FocusState private var queryFocus: Bool

    var body: some View {
        NavigationStack {
            List { Group {
                if let note { Text(note).font(.footnote).foregroundStyle(.orange) }
                // 1.23.57（用户要求）：「上一层」右边加搜索，只筛当前文件夹已读到的内容，不额外请求网盘
                HStack {
                    if let up {
                        Button { open(up.dir) } label: {
                            Label("上一层", systemImage: "arrow.turn.left.up")
                        }
                        .buttonStyle(.borderless)
                    }
                    Spacer()
                    Button { withAnimation { searching.toggle(); if !searching { query = "" } } } label: {
                        Image(systemName: searching ? "xmark.circle.fill" : "magnifyingglass")
                            .frame(width: 32, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(searching ? "取消搜索" : "搜索")
                }
                if searching {
                    TextField("搜索当前文件夹", text: $query).tint(.textSelection833)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($queryFocus)
                        .onAppear { queryFocus = true }
                }
                if loading {
                    HStack { ProgressView(); Text("正在读取文件夹…").foregroundStyle(.secondary) }
                } else if let e = error {
                    Text(e).foregroundStyle(.secondary)
                } else {
                    let q = query.trimmingCharacters(in: .whitespaces)
                    let shown = q.isEmpty ? files : files.filter { $0.name.localizedCaseInsensitiveContains(q) }
                    let dirs = shown.filter(\.isDir)
                    let subs = shown.filter { $0.isSubtitle }
                    if dirs.isEmpty && subs.isEmpty { Text(q.isEmpty ? "这个文件夹里没有字幕文件" : "没有找到「\(q)」").foregroundStyle(.secondary) }
                    if !subs.isEmpty {
                        Section("字幕文件") {
                            ForEach(subs) { f in
                                Button { download(f) } label: {
                                    HStack {
                                        Image(systemName: "captions.bubble").foregroundStyle(.pink)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(f.name).foregroundStyle(.primary).lineLimit(2)
                                            if !f.sizeText.isEmpty { Text(f.sizeText).font(.caption).foregroundStyle(.secondary) }
                                        }
                                        Spacer()
                                        if busy == f.id { ProgressView() }
                                    }
                                }
                                .disabled(busy != nil)
                            }
                        }
                    }
                    if !dirs.isEmpty {
                        Section("文件夹") {
                            ForEach(dirs) { d in
                                Button { open(d) } label: {
                                    HStack {
                                        Image(systemName: "folder.fill").foregroundStyle(.blue)
                                        Text(d.name).foregroundStyle(.primary).lineLimit(1)
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                    }
                                }
                            }
                        }
                    }
                }
            }.glassRows() }.videoHomeBackdrop685()
            .scrollDismissesKeyboard(.interactively)   // 801 滚动收键盘
            .tapBlankDismissKeyboard801()   // 801 点空白收键盘   // 765 白底：glassRows 走浅灰卡底分支（原 glassPage 海军蓝底）
            .navigationTitle(dir?.name ?? source.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { close() } } }
        }
        .tint(.black)   // 809 根部显式黑：工具栏取消/上一层/搜索钮不靠 List 链上 videoHome 的 tint 传递
        .dynamicTypeSize(.large)   // 765 字号锁定不跟系统文字大小变
        .task {
            guard !started else { return }
            started = true
            let p = CloudSubPicker.parent(of: video.id, source: source)
            if p.found {
                dir = p.dir
                await load()
            } else if !siblings.isEmpty {
                // 从文件源直接播放：没有快照，但同目录的文件已经在手上
                files = siblings.filter { $0.isDir || $0.isSubtitle }
                loading = false
                dir = nil
                up = nil
            } else {
                dir = nil
                await load()
            }
        }
    }

    struct Up { var dir: RemoteFile? }
    /// 「上一层」去哪（nil = 已在根目录或不知道上一层）
    @State private var up: Up?
    @State private var note: String?

    private func open(_ d: RemoteFile?) {
        dir = d
        query = ""
        Task { await load() }
    }

    private func load() async {
        loading = true
        error = nil
        note = nil
        defer { loading = false }
        if let d = dir {
            let p = CloudSubPicker.parent(of: d.id, source: source)
            up = p.found ? Up(dir: p.dir) : Up(dir: nil)
        } else { up = nil }
        do {
            let list = try await ScanCenter.shared.browse(source, dir)
            files = list.filter { $0.isDir || $0.isSubtitle }
                .sorted { ($0.isDir ? 1 : 0, $0.name) < ($1.isDir ? 1 : 0, $1.name) }
        } catch {
            files = []
            self.error = "读取失败：\(error.localizedDescription)"
        }
    }

    private func download(_ f: RemoteFile) {
        busy = f.id
        Task {
            defer { busy = nil }
            let provider = SourceStore.shared.provider(for: source)
            do {
                let d = try await provider.fetchData(f)
                // 888 下载先验真：空文件/网页/压缩包/解析不出都不关页、不假装已加载，留在本页明说
                if let reason = SubtitleValidator888.validate(data: d, name: f.name) {
                    note = "字幕未加载：「\(f.name)」\(reason)"
                    return
                }
                let u = try SubtitleService.saveTemp(d, name: f.name)
                pick(f.name, u)
            } catch {
                note = "下载字幕失败：\(error.localizedDescription)"
            }
        }
    }
}
