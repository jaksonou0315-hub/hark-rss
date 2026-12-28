import SwiftUI
import Combine

// MARK: - 1.23.232 漫画 / 电子书 › 删除源文件（网盘上也删）
// 系列 = 全部卷 / 话的文件（图片文件夹删整个文件夹）；跨来源合并的按各自的源删。全部删掉才从阅读库移除。
@MainActor
final class ReadDeleteCenter: ObservableObject {
    static let shared = ReadDeleteCenter()
    @Published var pending: ReadBook?
    @Published var busy = false
    @Published var result: String?
    /// 941 请求代次+归属页：延迟期间切频道/返回/推新页，或归属页离开后，过期确认作废不弹
    private var requestGen941 = 0
    private var pendingOwner941: UUID?
    private var ownerWatch941: AnyCancellable?

    /// 长按菜单关掉之后再弹确认（菜单不跳）
    func request(_ b: ReadBook) {
        requestGen941 += 1
        let gen = requestGen941
        // 归属 = 发起时栈顶的漫画页（确认只在该页弹，见 MangaDeleteDialogs940 的栈登记）
        let owner = MangaPopup579.shared.deleteStack940.last
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, gen == self.requestGen941 else { return }   // 已被新请求/作废取代
            if let owner, MangaPopup579.shared.deleteStack940.last != owner { return }   // 归属页已离开/不再栈顶（切频道等），作废
            self.pending = b
            self.pendingOwner941 = owner
            self.watchOwner941()
        }
    }

    /// 941 归属页离开（切频道/返回，栈登记注销）时清掉未处理的确认，
    /// 不等用户回来时过期弹出（误点即删源）
    private func watchOwner941() {
        ownerWatch941?.cancel()
        guard let owner = pendingOwner941 else { return }
        ownerWatch941 = MangaPopup579.shared.$deleteStack940
            .sink { [weak self] stack in
                MainActor.assumeIsolated {
                    guard let self, self.pending != nil, self.pendingOwner941 == owner,
                          !stack.contains(owner) else { return }
                    self.requestGen941 += 1
                    self.pending = nil
                    self.pendingOwner941 = nil
                }
            }
    }

    private func groups(_ b: ReadBook) -> [UUID: [RemoteFile]] {
        var g: [UUID: [RemoteFile]] = [:]
        for c in b.chapters {
            let sid = c.sid ?? b.sourceId
            if !(g[sid] ?? []).contains(where: { $0.id == c.file.id }) { g[sid, default: []].append(c.file) }
        }
        return g
    }

    func note(_ b: ReadBook) -> String {
        let g = groups(b)
        let n = g.values.reduce(0) { $0 + $1.count }
        var kinds: [String] = []
        for sid in g.keys {
            let k: String
            if sid == ReadImported.sid { k = "本机副本直接删除" }
            else if let s = SourceStore.shared.source(sid) { k = SourceStore.shared.provider(for: s).deleteKind.note }
            else { k = "文件源已不存在，会跳过" }
            if !kinds.contains(k) { kinds.append(k) }
        }
        return "共 \(n) 个文件。" + kinds.joined(separator: "；")
    }

    func run(_ b: ReadBook) {
        requestGen941 += 1   // 941 已确认执行：作废延迟/归属监视，确认不重弹
        pendingOwner941 = nil
        ownerWatch941?.cancel(); ownerWatch941 = nil
        busy = true
        Task { @MainActor in
            defer { busy = false }
            var fails: [String] = []
            for (sid, files) in groups(b) where sid != ReadImported.sid {
                guard let s = SourceStore.shared.source(sid) else { fails += files.map(\.name); continue }
                let p = SourceStore.shared.provider(for: s)
                guard p.deleteKind != .unsupported else { fails += files.map(\.name); continue }
                let f = await p.deleteMany(files)
                fails += files.filter { f[$0.id] != nil }.map(\.name)
            }
            if fails.isEmpty {
                ReadingStore.shared.removeBook(b)
                result = "已删除「\(b.title)」的源文件"
            } else {
                result = "\(fails.count) 个文件没删掉（\(fails[0]) 等），这本书先留在阅读库里"
            }
        }
    }
}

struct ReadDeleteDialogs: ViewModifier {
    @ObservedObject private var c = ReadDeleteCenter.shared
    func body(content: Content) -> some View {
        content
            .confirmationDialog("删除「\(c.pending?.title ?? "")」的源文件？", isPresented: Binding(get: { c.pending != nil }, set: { if !$0 { c.pending = nil } }), titleVisibility: .visible) {
                if let b = c.pending {
                    Button("删除源文件", role: .destructive) { c.run(b) }
                }
                Button("取消", role: .cancel) {}
            } message: {
                if let b = c.pending { Text(c.note(b)) }
            }
            .alert(c.result ?? "", isPresented: Binding(get: { c.result != nil }, set: { if !$0 { c.result = nil } })) {
                Button("好", role: .cancel) {}
            }
            .overlay(alignment: .bottom) {
                if c.busy {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在删除源文件…").font(.footnote) }
                        .padding(.horizontal, 14).frame(height: 36).glass(in: Capsule()).padding(.bottom, 100)
                }
            }
    }
}

extension View {
    func readDeleteDialogs() -> some View { modifier(ReadDeleteDialogs()) }
}
