// 1.23.760 按用户 SourcesView 代码只改样式（白底 + 新卡片），功能一行没动。
// 共用件与 759 主页统一：SourceInk759 / SourceCard759 / SourceIconTile759 /
// sourceRows759() / sourcePage759()（用户代码无后缀名 SourceCard 与设置页撞名，统一 759 后缀）。
// Card684 换 SourceCard759；glass 行换浅灰卡；List/Form 圆角分组卡 + 细分隔线；图标淡色底块。
// FolderView Aurora→白底、SourceEditor 紫底→白底、QRLoginView 紫底→白底，均强制浅色+字号锁定。
import SwiftUI
import CoreImage.CIFilterBuiltins

struct BrowseTarget: Hashable {
    var source: MediaSource
    var dir: RemoteFile?
    /// 1.23.46：从「文件源 › 音乐」进来的：收藏 = 加进音乐库，不进影视媒体库
    var music: Bool = false
    var scope: FolderScope = .video // 827 分区一路传子文件夹
}

enum SourcesMode { case all, files, servers
    func includes(_ k: SourceKind) -> Bool {
        switch self {
        case .all: return true
        case .servers: return k.isMediaServer
        case .files: return !k.isMediaServer
        }
    }
    var title: String { switch self { case .all: return "浏览"; case .files: return "文件源"; case .servers: return "服务器" } }
}

struct SourcesView: View {
    var mode: SourcesMode = .all
    /// 816 来源页内嵌：去掉自带 NavigationStack，挂来源页栈（内部功能不变）
    var embedded816 = false
    /// 816 内嵌时来源页栈路径绑定，内部推入走同一栈
    var hubPath816: Binding<NavigationPath>? = nil
    private var effectivePath816: Binding<NavigationPath> {
        Binding(get: { hubPath816?.wrappedValue ?? path487 },
                set: { if let h = hubPath816 { h.wrappedValue = $0 } else { path487 = $0 } })
    }
    @EnvironmentObject var store: SourceStore
    @ObservedObject private var addCenter705 = AddResultCenter705.shared   // 705 添加成功/重复 toast
    @State private var editing: MediaSource?
    @State private var deleting660: MediaSource?   // 660 删来源先确认（长按不再即时删）
    @State private var showAdd = false
    @State private var broken710: [UUID: String] = [:]   // 710 下拉刷新真实登录检测失败原因
    @State private var checked710: Set<UUID> = []        // 933 真检测成功过的才显在线，凭令牌不算在线
    /// 1.23.487 栈根单份注册：子文件夹递归全靠栈根 BrowseTarget 一份 destination，
    /// 智能文件夹的程序化推入也 append 到这条 path，不再每层 FolderView 各挂 item 推送
    @State private var path487 = NavigationPath()

    var body: some View {
        if embedded816 { content816 } else { NavigationStack(path: $path487) { content816 } }
    }
    private var content816: some View {
            ZStack {
                Color.white.ignoresSafeArea() // 758 服务器页白底（原随主页海报）
                if mode == .servers {
                    servers710
                } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(store.sources.filter { mode.includes($0.kind) }) { s in
                            NavigationLink(value: BrowseTarget(source: s, dir: nil)) {
                                HStack(spacing: 14) {
                                    SourceIconTile759(symbol: s.kind.icon, tint: s.kind.tint)   // 760 新卡片样式
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(s.name).font(.subheadline.weight(.semibold))
                                        Text(s.kind == .local ? "通过「文件」App 或电脑共享导入" : (s.host.isEmpty ? s.kind.title : s.host))
                                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    if !s.isLoggedIn || pendingLogin875(s) {
                                        Text(pendingLogin875(s) ? "待登录" : "未登录").font(.caption2.weight(.medium)).foregroundStyle(.orange).padding(.horizontal, 8).padding(.vertical, 4).background(Color.orange.opacity(0.14), in: Capsule())
                                    }
                                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                                }
                                .padding(12)
                                .background(SourceInk759.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(SourceInk759.cardLine, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .lockedContextMenu {
                                if s.kind != .local {
                                    Button { editing = s } label: { Label("编辑", systemImage: "pencil") }
                                    Button(role: .destructive) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { deleting660 = s } } label: { Label("删除…", systemImage: "trash") }
                                }
                            }
                        }
                    }
                    .padding()
                }
                }
            }
            .navigationTitle(mode == .servers ? "" : mode.title)
            .toolbar(mode == .servers && !embedded816 ? .hidden : .automatic, for: .navigationBar)   // 816 内嵌留返回钮
            .navigationDestination(for: BrowseTarget.self) { FolderView(target: $0, path487: effectivePath816) }
            .toolbar {
                if mode != .servers {
                ToolbarItem(placement: .topBarTrailing) {
                    LockedMenu {
                        ForEach(SourceKind.allCases.filter { $0 != .local && mode.includes($0) }) { k in
                            Button { editing = MediaSource(kind: k, name: k.title) } label: { Label(k.title, systemImage: k.icon) }
                        }
                    } label: { Image(systemName: "plus") }.accessibilityLabel("添加来源")
                }
                }
            }
            .sheet(item: $editing) { SourceEditor(source: $0).sheetSize623(.large) }
            // 705 添加成功/重复 toast：浏览/查看推入该来源根目录
            .addResultToast705(addCenter705.resultBinding711(mediaServer: mode == .servers)) { r in
                if let id = r.sourceID, let s = store.source(id), s.kind.isMediaServer == (mode == .servers) {
                    effectivePath816.wrappedValue.append(BrowseTarget(source: s, dir: nil))
                }
            }
            .onChange(of: addCenter705.browseRequest705) { _, id in
                // 818 内嵌来源页时由壳层统一消费（切页+推入），此处不重复推
                if !embedded816, let id, let s = store.source(id), s.kind.isMediaServer {
                    effectivePath816.wrappedValue.append(BrowseTarget(source: s, dir: nil))
                    addCenter705.browseRequest705 = nil
                }
            }
            .onAppear {
                // 818 独立挂载时补消费挂载前发出的浏览请求
                if !embedded816, let id = addCenter705.browseRequest705,
                   let s = store.source(id), s.kind.isMediaServer {
                    effectivePath816.wrappedValue.append(BrowseTarget(source: s, dir: nil))
                    addCenter705.browseRequest705 = nil
                }
            }
            .confirmationDialog("删除来源「\(deleting660?.name ?? "")」？",
                                isPresented: Binding(get: { deleting660 != nil }, set: { if !$0 { deleting660 = nil } }),
                                titleVisibility: .visible) {
                Button("删除来源", role: .destructive) { if let s = deleting660 { store.remove(s) }; deleting660 = nil }
                Button("取消", role: .cancel) { deleting660 = nil }
            } message: { Text("这个来源的收藏文件夹、媒体库/音乐/阅读条目和缓存会一起移除，登录信息也会删掉；源文件本身不受影响，之后要重新添加并登录、重新扫描。") }
            .environment(\.colorScheme, .light)   // 758 服务器/文件源浏览全线浅色外观
            .environment(\.isWhitePage758, true)   // 手动白底补标记给 glassRows
            .tint(.black)   // 809 手动白底漏钉 tint：文件源模式工具栏＋/下拉转圈继承根部白 tint 白压白
            .toolbarColorScheme(.light, for: .navigationBar, .tabBar)   // 809 导航/状态栏深字（同 whitePage758）
            .preferredColorScheme(.light)   // 809 状态栏深字（工具栏隐藏的服务器主页同样）
            .dynamicTypeSize(.large)   // 760 字号锁定不跟系统文字大小变
    }
    // MARK: - 762 服务器主页新设计（710 基础上大标题状态句/空状态两卡/单台卡状态胶囊/虚线添加卡，真实功能全保留）
    private var serverList710: [MediaSource] { store.sources.filter { $0.kind.isMediaServer } }

    /// 875 待登录占位源：smb/webdav/cd2 的 isLoggedIn 恒 true，靠同步占位
    /// 标记或「有账号没密码」判断（账号密码都空的访客源不误报）
    private func pendingLogin875(_ s: MediaSource) -> Bool {
        [.smb, .webdav, .cd2].contains(s.kind)
            && (s.extra["icsync875placeholder"] == "1"
                || (s.password.isEmpty && !s.username.isEmpty))
    }
    private func brokenReason710(_ s: MediaSource) -> String? {
        if let r = broken710[s.id] { return r }
        if !s.isLoggedIn { return "登录已失效，点进去重新登录" }
        return nil
    }
    private func justAdded710(_ s: MediaSource) -> Bool {
        guard brokenReason710(s) == nil,
              let t = s.extra["addedAt707"].flatMap(Double.init) else { return false }
        return Date().timeIntervalSince1970 - t < 600
    }

    // MARK: 762 服务器主页新设计（功能全保留：＋菜单、空状态添加、分组、在线/离线、长按编辑删除、下拉真实登录检测）
    private var onlineCount710: Int { serverList710.filter { brokenReason710($0) == nil && (checked710.contains($0.id) || justAdded710($0)) }.count }
    private var summary710: String {
        let n = serverList710.count
        if n == 0 { return "连接 Emby 或 Jellyfin，直接播放服务器里的影片" }
        let off = serverList710.filter { brokenReason710($0) != nil }.count
        if off > 0 { return "\(n) 台服务器 · \(off) 台离线" }
        // 933 没真检测过不报「全部在线」
        return onlineCount710 == n ? "\(n) 台服务器 · 全部在线" : "\(n) 台服务器 · 下拉检测连接"
    }

    private func addMenu710<L: View>(@ViewBuilder label: () -> L) -> some View {
        LockedMenu {
            Button { editing = MediaSource(kind: .emby, name: SourceKind.emby.title) } label: { Label("Emby", systemImage: SourceKind.emby.icon) }
            Button { editing = MediaSource(kind: .jellyfin, name: SourceKind.jellyfin.title) } label: { Label("Jellyfin", systemImage: SourceKind.jellyfin.icon) }
        } label: { label() }
    }

    @ViewBuilder private var servers710: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // 大标题 + 状态一句话 + 右侧＋
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("服务器").font(.system(size: 28, weight: .bold)).foregroundStyle(SourceInk759.primary)
                        Text(summary710).font(.system(size: 13)).foregroundStyle(SourceInk759.secondary)
                    }
                    Spacer(minLength: 8)
                    addMenu710 {
                        Image(systemName: "plus")
                            .font(.system(size: 18, weight: .semibold)).foregroundStyle(SourceInk759.primary)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(SourceInk759.card))
                            .overlay(Circle().strokeBorder(SourceInk759.cardLine, lineWidth: 1))
                    }
                    .accessibilityLabel("添加服务器")
                }
                .padding(.horizontal, 20).padding(.top, 48).padding(.bottom, 16)

                if serverList710.isEmpty {
                    empty710
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach([SourceKind.emby, .jellyfin], id: \.self) { kind in
                            let group = serverList710.filter { $0.kind == kind }
                            if !group.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("\(kind.title) · \(group.count)")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(SourceInk759.secondary)
                                        .padding(.horizontal, 24)
                                    VStack(spacing: 10) {
                                        ForEach(group) { srv in serverRow710(srv) }
                                    }
                                }
                            }
                        }
                        // 再加一台
                        addMenu710 {
                            HStack(spacing: 14) {
                                SourceIconTile759(symbol: "plus", tint: SourceInk759.secondary, size: 34)
                                Text("添加服务器").font(.system(size: 15, weight: .semibold)).foregroundStyle(SourceInk759.primary)
                                Spacer()
                            }
                            .padding(.horizontal, 14).frame(height: 56)
                            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .strokeBorder(SourceInk759.cardLine, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
                            .padding(.horizontal, 20)
                        }
                        Text("长按服务器可编辑或删除，下拉重新检测连接。离线的服务器点进去会重新连接。")
                            .font(.system(size: 13)).foregroundStyle(SourceInk759.tertiary)
                            .padding(.horizontal, 24)
                    }
                }
                Color.clear.frame(height: 180)
            }
            .frame(maxWidth: 800).frame(maxWidth: .infinity)   // 829 iPad 宽上限统一800
            .animation(.easeInOut(duration: 0.25), value: serverList710.count)
        }
        .scrollIndicators(.hidden)
        .refreshable { await refresh710() }
        .ignoresSafeArea(edges: .top)
    }

    // 空状态：两张大入口卡，点哪个就添加哪个
    private var empty710: some View {
        VStack(alignment: .leading, spacing: 12) {
            emptyOption710(.emby, desc: "填地址和账号即可连接")
            emptyOption710(.jellyfin, desc: "开源媒体服务器，连接方式同 Emby")
        }
    }

    private func emptyOption710(_ kind: SourceKind, desc: String) -> some View {
        Button { editing = MediaSource(kind: kind, name: kind.title) } label: {
            HStack(spacing: 12) {
                SourceIconTile759(symbol: kind.icon, tint: kind.tint, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text("连接 \(kind.title)").font(.system(size: 16, weight: .semibold)).foregroundStyle(SourceInk759.primary)
                    Text(desc).font(.system(size: 12.5)).foregroundStyle(SourceInk759.secondary).lineLimit(2)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(SourceInk759.tertiary)
            }
            .padding(12)
            .background(SourceInk759.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(SourceInk759.cardLine, lineWidth: 1))
            .padding(.horizontal, 20)
        }
        .buttonStyle(.plain)
    }

    // 一台服务器一张卡：图标、名称、地址 / 出错原因、状态胶囊
    private func serverRow710(_ s: MediaSource) -> some View {
        let broken = brokenReason710(s)
        let just = justAdded710(s)
        let online933 = broken == nil && (just || checked710.contains(s.id))
        let color: Color = broken != nil ? .red : (online933 ? .green : .gray)
        return NavigationLink(value: BrowseTarget(source: s, dir: nil)) {
            HStack(spacing: 14) {
                SourceIconTile759(symbol: s.kind.icon, tint: s.kind.tint, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(SourceInk759.primary).lineLimit(1)
                    Text(broken ?? (s.host.isEmpty ? s.kind.title : s.host))
                        .font(.system(size: 13))
                        .foregroundStyle(broken != nil ? Color.red.opacity(0.85) : SourceInk759.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Circle().fill(color).frame(width: 6, height: 6)
                    Text(broken != nil ? "离线" : (just ? "刚刚添加" : (online933 ? "在线" : "未检测")))
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(broken != nil ? Color.red : (online933 ? Color.green.opacity(0.9) : Color.gray))
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(color.opacity(0.12), in: Capsule())
            }
            .padding(.horizontal, 14).frame(minHeight: 64)
            .background(SourceInk759.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(SourceInk759.cardLine, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, 20)
        }
        .buttonStyle(.plain)
        .lockedContextMenu {
            Button { editing = s } label: { Label("编辑", systemImage: "pencil") }
            Button(role: .destructive) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { deleting660 = s } } label: { Label("删除…", systemImage: "trash") }
        }
    }

    // 下拉刷新：逐个真实登录检测，成功更新凭据清离线，失败记原因显红
    @MainActor private func refresh710() async {
        for s in serverList710 {
            do {
                let updated = try await EmbyProvider.login(s)
                store.updateCredentials(updated)
                broken710[s.id] = nil
                checked710.insert(s.id)
            } catch {
                broken710[s.id] = "连接失败，点进去重试"
                checked710.remove(s.id)
            }
        }
    }

}

struct FolderView: View {
    let target: BrowseTarget
    /// 1.23.487 所在栈的 path（栈根传入，递归子文件夹共用同一条）：智能文件夹点开时 append BrowseTarget，
    /// 由栈根那份 navigationDestination(for: BrowseTarget.self) 建页，本页不再注册任何 destination
    @Binding var path487: NavigationPath
    @EnvironmentObject var store: SourceStore
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var router: PlaybackRouter
    @State private var files: [RemoteFile] = []
    @State private var loading = true
    @State private var error: String?
    @State private var showAll = false
    @State private var toast: String?
    @State private var editItem: LibraryItem?
    @State private var pickList: [LibraryItem] = []
    @State private var showPick = false
    @State private var opening: String?
    @State private var delTarget: RemoteFile?      // 1.23.182 删除源文件确认
    @Environment(\.dismiss) private var dismissView
    @ObservedObject private var favs = FolderFavorites.shared
    @ObservedObject private var reading = ReadingStore.shared     // 1.23.190 阅读文件夹的星标 / 胶囊

    private var smart: Bool { currentSource.extra["smartFolders"] == "1" }
    @State private var smartMap: [String: LibraryItem] = [:]
    private func smartItem(_ f: RemoteFile) -> LibraryItem? {
        guard smart, f.isDir else { return nil }
        return smartMap[f.id]
    }
    /// Matches folders to library items once per listing / library change, off the main thread
    /// (it used to run for every row on every redraw and froze the browser during scans).
    private func rebuildSmartMap() async {
        guard smart else { smartMap = [:]; return }
        let dirs = files.filter(\.isDir)
        guard !dirs.isEmpty else { smartMap = [:]; return }
        let items = library.items
        let sid = currentSource.id
        let map = await Task.detached(priority: .userInitiated) { () -> [String: LibraryItem] in
            var byTitle: [String: LibraryItem] = [:]
            for it in items {
                let a = it.title.lowercased(); if byTitle[a] == nil { byTitle[a] = it }
                if let o = it.originalTitle?.lowercased(), byTitle[o] == nil { byTitle[o] = it }
            }
            var out: [String: LibraryItem] = [:]
            for f in dirs {
                let t = NameParser.parse(f.name, parents: []).title.lowercased()
                guard !t.isEmpty else { continue }
                if let it = byTitle[t] { out[f.id] = it; continue }
                let needle = "/\(f.name)/"
                if let it = items.first(where: { it in it.files.contains { $0.sourceId == sid && $0.file.meta["folder"] != nil && $0.file.path.contains(needle) } }) {
                    out[f.id] = it
                }
            }
            return out
        }.value
        smartMap = map
    }

    private var visible: [RemoteFile] { showAll ? files : files.filter { $0.isDir || $0.isVideo || $0.isAudio } }
    private var posterMode: Bool { target.source.kind.isMediaServer && target.dir != nil && files.filter({ $0.posterURL != nil }).count > 3 }

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()   // 760 白底统一（原 AuroraBackground 紫色）
            if loading {
                ProgressView("加载中…")
            } else if let error {
                VStack(spacing: 12) {
                    Image(systemName: "wifi.exclamationmark").font(.title).foregroundStyle(.orange)
                    Text(error).multilineTextAlignment(.center).font(.subheadline)
                    Button("重试") { Task { await load() } }.glassButton(prominent: true)
                }
                .padding(20).background(SourceInk759.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous)).padding()
            } else if posterMode {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84, maximum: 128), spacing: 10)], spacing: 12) {
                        ForEach(visible) { f in
                            cell(f) {
                                VStack(alignment: .leading, spacing: 5) {
                                    PosterImage(url: f.posterURL, title: f.name)
                                        .aspectRatio(2/3, contentMode: .fit)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    Text(f.name).font(.caption.weight(.semibold)).lineLimit(1)
                                    if let y = f.year { Text(String(y)).font(.caption2).foregroundStyle(.secondary) }
                                }
                            }
                            .overlay(alignment: .topTrailing) { trailing(f, grid: true) }
                        }
                    }
                    .padding()
                }
            } else {
                List { Group {
                    ForEach(visible) { f in
                        cell(f) {
                            HStack(spacing: 12) {
                                if let p = f.posterURL ?? smartItem(f)?.poster {
                                    PosterImage(url: p, title: "").frame(width: 36, height: 50).clipShape(RoundedRectangle(cornerRadius: 6))
                                } else {
                                    SourceIconTile759(symbol: f.isDir ? "folder.fill" : (f.isVideo ? "film" : (f.isAudio ? "music.note" : (f.isSubtitle ? "captions.bubble" : "doc"))),
                                                   tint: f.isDir ? Color.blue : (f.isVideo ? Color.pink : (f.isAudio ? Color.orange : Color.gray)),
                                                   size: 36)   // 760 新卡片样式
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    if let it = smartItem(f) {
                                        Text(it.title).lineLimit(2)
                                        Text([it.year.map { String($0) }, it.isTV ? "剧集" : "电影"].compactMap { $0 }.joined(separator: " · "))
                                            .font(.caption).foregroundStyle(.secondary)
                                    } else {
                                        Text(f.name).lineLimit(2)
                                        if !f.sizeText.isEmpty { Text(f.sizeText).font(.caption).foregroundStyle(.secondary) }
                                    }
                                }
                                if opening == f.id { Spacer(); ProgressView() }
                            }
                            .padding(.trailing, trailingWidth(f))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .trailing) { trailing(f, grid: false) }
                        .listRowBackground(SourceInk759.card)
                        .listRowSeparatorTint(SourceInk759.divider)
                    }
                } }.listStyle(.insetGrouped).sourcePage759()
                .frame(maxWidth: 800).frame(maxWidth: .infinity)   // 829 iPad 宽上限统一800
                .scrollContentBackground(.hidden)
                .refreshable { await load() }
            }
            if let t = toast {
                VStack { Spacer(); Text(t).font(.footnote).padding(.horizontal, 16).padding(.vertical, 10).glass(in: Capsule()).padding(.bottom, 90) }
                    .task(id: t) { try? await Task.sleep(nanoseconds: 2_000_000_000); toast = nil }
            }
        }
        .navigationTitle(target.dir?.name ?? target.source.name)
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.colorScheme, .light)   // 760 白底统一
        .environment(\.isWhitePage758, true)   // 手动白底补标记给 glassRows
        .tint(.black)   // 809 sourcePage759 只挂 List 分支：工具栏⋯/返回/加载转圈/错误重试/类型胶囊 accent 原继承根部白 tint 白压白
        .toolbarColorScheme(.light, for: .navigationBar)   // 809 导航/状态栏深字
        .dynamicTypeSize(.large)   // 760 字号锁定
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                LockedMenu {
                    Button { toast = favs.toggle(target.source, target.dir, music: target.music) } label: {
                        favs.contains(target.source, target.dir, music: target.music) ? Label("取消收藏此文件夹", systemImage: "star.slash") : Label("收藏此文件夹", systemImage: "star")
                    }
                    if let d = target.dir, !target.music {
                        Button { toast = library.addFolder(source: target.source, dir: d) } label: { Label("将此文件夹添加到媒体库", systemImage: "rectangle.stack.badge.plus") }
                    }
                    MusicAddMenu(source: target.source, dir: target.dir, title: "将此文件夹添加到音乐库") { toast = $0 }
                    Toggle(isOn: $showAll) { Label("显示全部文件", systemImage: "doc.on.doc") }
                    // 1.23.182 重新扫描当前文件夹；删除源文件只在子文件夹（不是收藏的那一层）出现
                    if let d = target.dir {
                        Button {
                            let mu = target.music || MusicDirs.contains(currentSource.id, d.id)
                            toast = "正在重新扫描 \(d.name)…"
                            Task { let r933 = await library.rescanDir(source: currentSource, dir: d, music: mu); await load(); toast = r933 }
                        } label: { Label("重新扫描", systemImage: "arrow.clockwise") }
                        if !favs.contains(target.source, d, music: target.music) {
                            Button(role: .destructive) { delTarget = d } label: { Label("删除源文件…", systemImage: "trash") }
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("更多").hit44(10)
            }
        }
        .task { await load() }
        .task(id: files.count) { await rebuildSmartMap() }
        .onReceive(library.$items.debounce(for: .seconds(3), scheduler: RunLoop.main)) { _ in Task { await rebuildSmartMap() } }
        .sheet(item: $editItem) { EditInfoView(item: $0).environmentObject(library).sheetSize623(.large) }
        .confirmationDialog("选择要编辑匹配的影片", isPresented: $showPick, titleVisibility: .visible) {
            ForEach(pickList.prefix(15)) { it in Button(it.year.map { "\(it.title) (\($0))" } ?? it.title) { editItem = it } }
        }
        .alert(delTarget.map(SourceDelete.title) ?? "", isPresented: Binding(get: { delTarget != nil }, set: { if !$0 { delTarget = nil } })) {
            Button("删除", role: .destructive) {
                guard let f = delTarget else { return }
                delTarget = nil
                let here = f.id == target.dir?.id
                Task {
                    let msg = await SourceDelete.run(currentSource, f)
                    if msg.hasPrefix("已删除") { files.removeAll { $0.id == f.id }; if here { dismissView() } }
                    toast = msg
                }
            }
            Button("取消", role: .cancel) { delTarget = nil }
        } message: { Text(SourceDelete.message) }
    }

    /// 长按文件夹：收藏、加进影视媒体库或音乐库（音乐库里的文件夹不出「添加到媒体库」）
    @ViewBuilder private func folderLibraryActions(_ f: RemoteFile) -> some View {
        let mu = target.music || MusicDirs.contains(currentSource.id, f.id)
        Section {
            favButton(f)
            if !mu {
                Button { toast = library.addFolder(source: target.source, dir: f) } label: { Label("添加到媒体库", systemImage: "rectangle.stack.badge.plus") }
            }
            MusicAddMenu(source: target.source, dir: f) { toast = $0 }
            ReadingAddMenu(source: target.source, dir: f) { toast = $0 }   // 1.23.185 阅读
        }
    }

    /// 长按文件夹：重新扫描 / 编辑匹配
    /// 1.23.50：音乐库里的文件夹（含子文件夹）只交给音乐库扫，提示只在音乐 / 有声书页显示，不出影视专用项
    @ViewBuilder private func folderActions(_ f: RemoteFile) -> some View {
        let src = currentSource
        let mu = target.music || MusicDirs.contains(src.id, f.id)
        Section {
            Button {
                toast = "正在重新扫描 \(f.name)…"
                Task { toast = await library.rescanDir(source: src, dir: f, music: mu) }   // 933 音乐也报真实结果
            } label: { Label(mu ? "重新扫描（音乐库）" : "重新扫描", systemImage: "arrow.clockwise") }
            if !mu {
                Button {
                    toast = "正在只扫新增 \(f.name)…"
                    Task { toast = await library.rescanDir(source: src, dir: f, newOnly: true) }
                } label: { Label("只扫新增文件", systemImage: "plus.magnifyingglass") }
            }
        }
        if !mu, isVideoFolder(f) {
            Section {
                Button { editMatch(f) } label: { Label("编辑匹配", systemImage: "square.and.pencil") }
            }
        }
    }
    /// A film / show's own folder: it holds video files itself (not just sub-folders).
    private func isVideoFolder(_ f: RemoteFile) -> Bool {
        if smartMap[f.id] != nil { return true }
        guard let snap = ScanCenter.shared.db(currentSource.id)[SnapshotDB.key(f)] else { return false }
        return snap.children.contains { c in
            c.isVideo || (c.isDir && c.name.range(of: #"^(season|s\d|第.{1,4}[季部]|specials?)"#, options: [.regularExpression, .caseInsensitive]) != nil)
        }
    }
    private func editMatch(_ f: RemoteFile) {
        let xs = library.items(under: currentSource, dir: f)
        if xs.count == 1 { editItem = xs[0] }
        else if xs.isEmpty { toast = "这个文件夹里还没有扫进媒体库的影片" }
        else { pickList = xs; showPick = true }
    }

    /// 智能文件夹: a folder holding a single video plays it straight away.
    private func openSmart(_ f: RemoteFile) {
        guard opening == nil else { return }
        opening = f.id
        Task {
            defer { opening = nil }
            if let list = try? await store.provider(for: currentSource).list(f) {
                let vids = list.filter { $0.isVideo && !$0.name.lowercased().contains("sample") }
                if vids.count == 1, !list.contains(where: { $0.isDir }) {
                    router.play(PlayRequest(source: currentSource, file: vids[0], siblings: list))
                    return
                }
            }
            path487.append(BrowseTarget(source: target.source, dir: f, music: target.music || MusicDirs.contains(target.source.id, f.id), scope: target.scope))
        }
    }

    // MARK: 1.23.48 星标继承 + 类型胶囊
    /// 当前文件夹在收藏里（影视收藏或其子目录、音乐库文件夹或其子目录）→ 里面的子文件夹和文件都显示实心星
    private var hereCovered: Bool { target.music || favs.coverPath(target.source, target.dir) != nil }
    private func directFav(_ f: RemoteFile) -> Bool { f.isDir && (favs.contains(target.source, f, music: target.music) || isReadingDir(f)) }
    /// 1.23.190 阅读库文件夹（漫画 / 电子书）：星标实心，胶囊显示阅读类型，点星 = 移出阅读库
    private func isReadingDir(_ f: RemoteFile) -> Bool { !target.music && f.isDir && reading.folderKind(target.source, f) != nil }
    private func inheritedStar(_ f: RemoteFile) -> Bool {
        if f.isDir { favs.cover(target.source, parent: target.dir, kids: [f]) }
        if directFav(f) { return false }
        if !f.isDir { return hereCovered }
        return target.music ? true : favs.isInherited(target.source, f)
    }
    /// 星标旁的类型胶囊：直接收藏的文件夹，或影视收藏里的子文件夹（可单独改，继承的显示灰色）
    private func showsChip(_ f: RemoteFile) -> Bool {
        guard f.isDir, !target.source.kind.isMediaServer else { return false }
        return directFav(f) || (!target.music && favs.isInherited(target.source, f))
    }
    private func trailingWidth(_ f: RemoteFile) -> CGFloat {
        (f.isDir || inheritedStar(f) ? 40 : 0) + (showsChip(f) ? 96 : 0)
    }
    @ViewBuilder private func trailing(_ f: RemoteFile, grid: Bool) -> some View {
        HStack(spacing: 0) {
            if showsChip(f) {
                FolderKindPill(folder: FolderRef(sourceID: target.source.id.uuidString, path: favs.coverPath(target.source, f) ?? "/" + f.name),
                               scope: target.scope, title: "\(target.source.name) / \(f.name)", owners: FolderRules.brands.map(\.name), source: target.source, dir: f, compact: grid) { msg, section in
                    toast = msg     // 1.23.177 选完类型留在当前文件夹，不再跳回文件源首页（用户：为什么总要跳）
                    _ = section
                }
                .frame(maxWidth: grid ? 44 : 96, alignment: .trailing)
            }
            if f.isDir || inheritedStar(f) { starButton(f, grid: grid) }
        }
    }

    /// Always-visible star on folder rows/tiles: one tap to 收藏 / 取消收藏.
    private func starButton(_ f: RemoteFile, grid: Bool) -> some View {
        let inherited = inheritedStar(f)
        let on = directFav(f) || inherited
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if inherited {
                if !f.isDir { toast = "在已收藏的文件夹里，要移除请取消上一级的收藏"; return }
                if target.music { toast = "在音乐库的文件夹里，要移除请取消上一级的收藏"; return }
                favs.removeSub(target.source, f); toast = "已移除收藏，这个文件夹的影片已从媒体库移除"; return
            }
            if isReadingDir(f) { toast = reading.setFolderKind(source: target.source, dir: f, kind: nil) ?? ""; return }
            toast = favs.toggle(target.source, f, music: target.music)
        } label: {
            Image(systemName: on ? "star.fill" : "star")
                .font(grid ? .subheadline.weight(.semibold) : .body)
                .foregroundStyle(on ? Color.yellow : (grid ? Color.white : Color.secondary))
                .frame(width: 44, height: 44)
                .background { if grid { Circle().fill(.black.opacity(0.35)).frame(width: 30, height: 30) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(on ? "取消收藏" : "收藏")
    }

    private func favButton(_ f: RemoteFile) -> some View {
        Button {
            if isReadingDir(f) { toast = reading.setFolderKind(source: target.source, dir: f, kind: nil) ?? ""; return }
            if !target.music, favs.isInherited(target.source, f) { favs.removeSub(target.source, f); toast = "已移除收藏，这个文件夹的影片已从媒体库移除"; return }
            toast = favs.toggle(target.source, f, music: target.music)
        } label: {
            if isReadingDir(f) { Label("移出阅读库", systemImage: "star.slash") }
            else if favs.contains(target.source, f, music: target.music) || (!target.music && favs.isInherited(target.source, f)) { Label("取消收藏", systemImage: "star.slash") }
            else { Label("收藏", systemImage: "star") }
        }
    }

    @ViewBuilder
    private func cell<L: View>(_ f: RemoteFile, @ViewBuilder label: () -> L) -> some View {
        if f.isDir && smart {
            Button { openSmart(f) } label: { label().contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .lockedContextMenu {
                    // 1.23.50 菜单统一顺序：打开 → 收藏 / 加入库 → 扫描 → 编辑匹配
                    Section { Button { path487.append(BrowseTarget(source: target.source, dir: f, music: target.music || MusicDirs.contains(target.source.id, f.id), scope: target.scope)) } label: { Label("打开文件夹", systemImage: "folder") } }
                    folderLibraryActions(f)
                    folderActions(f)
                    deleteSection(f)
                }
        } else if f.isDir {
            NavigationLink(value: BrowseTarget(source: target.source, dir: f, music: target.music || MusicDirs.contains(target.source.id, f.id), scope: target.scope)) { label() }
                .buttonStyle(.plain)
                .lockedContextMenu {
                    folderLibraryActions(f)
                    folderActions(f)
                    deleteSection(f)
                }
        } else {
            Button {
                if f.isVideo {
                    router.play(PlayRequest(source: currentSource, file: f, siblings: files))
                } else if f.isAudio {
                    MusicPlayer.shared.playFiles(source: currentSource, files: files, start: f)
                    toast = "正在播放：\(f.baseName)"
                } else {
                    toast = "这个文件类型不支持直接打开"   // 661 非音视频不再静默无反馈
                }
            } label: { label() }
            .buttonStyle(.plain)
            .lockedContextMenu {
                if f.isVideo {
                    Button { toast = library.addFolder(source: target.source, dir: f) } label: { Label("添加到媒体库", systemImage: "rectangle.stack.badge.plus") }
                }
                if ReadExt.isReadable(f) {
                    ReadingAddMenu(source: target.source, dir: f) { toast = $0 }   // 1.23.185 单个漫画 / 电子书文件
                }
                deleteSection(f)
            }
        }
    }

    /// 1.23.182 长按：删除源文件（网盘上也删）
    @ViewBuilder private func deleteSection(_ f: RemoteFile) -> some View {
        if !target.source.kind.isMediaServer {
            Section { Button(role: .destructive) { let x = f; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { delTarget = x } } label: { Label("删除源文件…", systemImage: "trash") } }
        }
    }

    private var currentSource: MediaSource { store.source(target.source.id) ?? target.source }

    private func load() async {
        loading = files.isEmpty
        error = nil
        do {
            files = try await ScanCenter.shared.browse(currentSource, target.dir)
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}

// MARK: - Editor

struct SourceEditor: View {
    @State var source: MediaSource
    @EnvironmentObject var store: SourceStore
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var message: String?
    @State private var showLogin = false
    @State private var smsSent = false
    @State private var smsBusy = false
    @State private var smsCode = ""
    @State private var verificationId = ""
    @State private var showWebLogin = false
    /// 1.23.47 新网盘保存后先选目录
    @State private var pickDirs = false
    @AppStorage("sources.section") private var sourcesSection = 0
    @State private var showAdvanced = false
    // 785 打开表单时的自动扫描/是否新建快照：扫码/网页/短信登录会先落盘，
    // 保存时再看 store 就分不清「本次新打开」和「以前假开关就开着」了
    @State private var initialAutoScan785: Bool?
    @State private var initialWasNew785: Bool?
    // 705 添加结果：失败卡（带重试）/ 表单内成功 toast / 选目录后待弹的成功 toast
    @State private var addError705: String?
    @State private var addRetry705: () -> Void = {}
    @State private var addResult705: AddResult705?
    @State private var pendingSuccess705: AddResult705?
    // 708 SMB / WebDAV / Emby / Jellyfin 表单：出错字段红框 + 聚焦
    enum FormField708: Hashable { case name, host, user, password, domain }
    @State private var errorField708: FormField708?
    @FocusState private var focus708: FormField708?
    private var isServerForm708: Bool { [.smb, .webdav, .emby, .jellyfin].contains(source.kind) }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { source.extra[key] ?? "" }, set: { source.extra[key] = $0 })
    }
    /// Toggle stored in extra as "1"/"0" with a default.
    private func flag(_ key: String, _ def: Bool) -> Binding<Bool> {
        Binding(get: { source.extra[key].map { $0 == "1" } ?? def }, set: { source.extra[key] = $0 ? "1" : "0" })
    }

    var body: some View {
        editorSheet832
        // 832 WebDAV 走用户 WebDAVFormSheet（名称/服务器地址+路径/账号/高级/测试连接），
        // 其余类型 831 SourceSheetKit 整页壳不变；保存统一 save()
        .environment(\.colorScheme, .light)   // 760 浅色统一（sheet 不继承外层浅色）
        .tint(.black)   // 809 深色 tint 防白压白
        .onAppear {
            if initialAutoScan785 == nil {
                initialAutoScan785 = source.extra["autoScan"] == "1"
                initialWasNew785 = store.source(source.id) == nil
            }
            if (source.kind == .quark || source.kind == .guangya), (source.extra["deviceId"] ?? "").count != 32 {
                source.extra["deviceId"] = Hash.randomHex32()
            }
        }
        .sheet(isPresented: $showWebLogin) {
            // 网页登录只回填令牌、点保存才落盘，添加成功 toast 在 save() 弹
            OAuthLoginSheet(source: source) { updated in source = updated; message = "登录成功"; addError705 = nil }.sheetSize623(.large)
        }
        .sheet(isPresented: $pickDirs, onDismiss: {
            // 705 选完目录关表单后，宿主页弹添加成功 toast
            if let pendingSuccess705 { AddResultCenter705.shared.show(pendingSuccess705) }
            dismiss()
        }) {
            DriveFolderPicker(source: store.source(source.id) ?? source, defaultMusic: sourcesSection == 1).sheetSize623(.fixed)
        }
        .sheet(isPresented: $showLogin) {
            QRLoginView(source: source) { updated in
                let wasNew = store.source(updated.id) == nil
                // 711 扫码登录也过强身份判重：重复不落盘，弹重复提示
                if wasNew, let dup = store.duplicate705(of: updated) {
                    addResult705 = .duplicate(name: dup.name, sourceID: dup.id); return
                }
                source = updated; store.upsert(updated); addError705 = nil
                if wasNew { addResult705 = .success(name: updated.name, sourceID: updated.id) }
            }.sheetSize623(.large)
        }
        // 705 表单内成功 toast（扫码/网页/短信登录刚添加时）；点浏览关表单由宿主页推入
        .addResultToast705($addResult705) { r in
            dismiss()
            if let id = r.sourceID {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    AddResultCenter705.shared.browseRequest705 = id
                }
            }
        }
    }

    @ViewBuilder private var editorSheet832: some View {
        if source.kind == .webdav {
            WebDAVFormSheet(source: $source, busy: busy || smsBusy,
                            onCancel: { dismiss() },
                            onSave: { Task { await save() } }) {
                if let addError705 {
                    AddErrorCard705(reason: addError705) { addRetry705() }
                }
                advancedSection831(label832: "扫描与缓存")
                if let message {
                    Text(message).font(.system(size: 13)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12)
                }
            }
        } else {
            SourceSheet(title: source.kind.title,
                        cancelEnabled: !(busy || smsBusy),   // 711 保存/登录中禁用取消
                        saveTitle: busy ? "保存中…" : "保存",
                        saveEnabled: !busy && missing933.isEmpty,
                        onCancel: { dismiss() },
                        onSave: { Task { await save() } }) {
                editorContent831
            }
        }
    }

    /// 933 保存灰/点保存前写明还差什么（原先保存钮灰着不说原因）
    private var missing933: [String] {
        var out: [String] = []
        if source.name.trimmed.isEmpty { out.append("名称") }
        if isServerForm708 || source.kind == .cd2 {
            let h = source.host.trimmed.lowercased()
            if h.isEmpty { out.append(source.kind == .smb ? "主机地址" : "服务器地址") }
            else if ["https", "http", "https://", "http://", "smb", "smb://"].contains(h) || h.contains(" ") {
                out.append("正确的主机名或 IP（只填 https 不行）")
            }
        }
        if source.kind.isMediaServer, source.username.trimmed.isEmpty { out.append("用户名") }
        if source.kind.needsPasswordLogin {
            if source.username.trimmed.isEmpty { out.append(source.kind == .pan123 ? "手机号或邮箱" : "邮箱") }
            if source.password.isEmpty { out.append("密码") }
        }
        return out
    }

    @ViewBuilder private var editorContent831: some View {
        if let addError705 {
            AddErrorCard705(reason: addError705) { addRetry705() }
        }
        if !missing933.isEmpty {
            Text("还差：\(missing933.joined(separator: "、"))，填好才能保存")
                .font(.system(size: 13)).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
        }
        SheetSection(title: "名称") {
            SheetGroup {
                if isServerForm708 {
                    field708(.name, "名称", source.kind.title, $source.name)
                } else {
                    SheetField(placeholder: "名称", text: $source.name)
                }
            }
        }
        kindSections831
        advancedSection831()
        if source.kind.needsQRLogin {
            SheetSection(note: canStartQR ? nil : (source.kind == .aliyun
                ? "先填上面的 client_id 和 client_secret，扫码登录才能点"
                : "先填上面的 AppKey 和 SecretKey，扫码登录才能点")) {
                SheetGroup {
                    SheetActionRow(title: source.isLoggedIn ? "重新扫码登录" : "扫码登录",
                                   systemImage: "qrcode.viewfinder", chevron: false) { showLogin = true }
                        .disabled(!canStartQR)
                        .opacity(canStartQR ? 1 : 0.4)
                    if source.isLoggedIn {
                        SourceSheetDivider831(leading: 62)
                        loggedIn831
                    }
                }
            }
        }
        if let message {
            Text(message).font(.system(size: 13)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
        }
    }

    @ViewBuilder private func advancedSection831(label832: String = "高级") -> some View {
        if source.kind != .local {
            SheetSection(note: showAdvanced
                ? "自动扫描：默认关闭，只扫描你收藏的文件夹；打开后保存时把整个来源加入媒体库并扫描（已开着的要关掉再打开保存才会重新整盘加入；关掉保存会把整盘从媒体库撤下，收藏的文件夹保留）。预获取文件详情：扫描时就下载类型、分级、国家等资料。预缓存海报：扫描后提前下载海报，浏览更快。QPS 限制：每秒最多请求几次，如 0.8 即约 1.25 秒一次，可降低网盘风控。智能文件夹：浏览时用海报和片名显示影片文件夹，只有一个视频的文件夹点一下直接播放。"
                : nil) {
                SheetGroup {
                    DisclosureGroup(isExpanded: $showAdvanced) {
                        SourceSheetDivider831()
                        SheetToggleRow(title: "自动扫描", isOn: flag("autoScan", false))
                        SourceSheetDivider831()
                        SheetToggleRow(title: "预获取文件详情", isOn: flag("prefetch", true))
                        SourceSheetDivider831()
                        SheetToggleRow(title: "预缓存海报", isOn: flag("posterCache", true))
                        SourceSheetDivider831()
                        SheetToggleRow(title: "智能文件夹", isOn: flag("smartFolders", false))
                        SourceSheetDivider831()
                        HStack(spacing: 12) {
                            Text("QPS 限制").font(.system(size: 17)).foregroundStyle(.primary)
                            Spacer(minLength: 8)
                            TextField(source.kind == .pan115 ? "0.8" : "不限", text: binding("qps")).tint(.textSelection833)
                                .font(.system(size: 17))
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .foregroundStyle(.primary)
                                .frame(maxWidth: 120)
                        }
                        .padding(.horizontal, SourceSheetMetrics.side)
                        .frame(height: SourceSheetMetrics.fieldH)
                    } label: {
                        HStack(spacing: 12) {
                            Text(label832).font(.system(size: 17)).foregroundStyle(.primary)
                            Spacer(minLength: 8)
                        }
                        .frame(height: SourceSheetMetrics.fieldH)
                        .contentShape(Rectangle())
                    }
                    .tint(.primary.opacity(0.5))
                    .padding(.horizontal, SourceSheetMetrics.side)
                }
            }
        }
    }

    private var loggedIn831: some View {
        HStack(spacing: 14) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 20)).frame(width: 28)
            Text("已登录").font(.system(size: 17))
            Spacer()
        }
        .foregroundStyle(.green)
        .padding(.horizontal, SourceSheetMetrics.side)
        .frame(height: SourceSheetMetrics.fieldH)
    }

    private func pickerRow831(_ title: String, selection: Binding<String>,
                              _ options: [(String, String)]) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 17)).foregroundStyle(.primary)
            Spacer(minLength: 8)
            Picker(title, selection: selection) {
                ForEach(Array(options.enumerated()), id: \.offset) { Text($0.element.0).tag($0.element.1) }
            }
            .labelsHidden()
            .tint(.primary.opacity(0.6))
        }
        .padding(.horizontal, SourceSheetMetrics.side)
        .frame(height: SourceSheetMetrics.fieldH)
    }

    @ViewBuilder private var kindSections831: some View {
        switch source.kind {
        case .smb, .emby, .jellyfin:
            // 708 服务器（832 WebDAV 改 WebDAVFormSheet）：标签字段卡（出错红框+聚焦保留），831 换分组壳/行高56
            SheetSection(title: source.kind.title,
                         note: source.kind == .smb ? "支持 SMB2/3，可浏览共享并直接播放。"
                              : "填服务器地址和账号，保存时会先登录验证。") {
                SheetGroup {
                    field708(.host, source.kind == .smb ? "主机" : "地址",
                             source.kind == .smb ? "如 192.168.1.10" : "如 http://192.168.1.10:8096",
                             $source.host, keyboard: .URL)
                    SourceSheetDivider831(leading: 84)
                    field708(.user, "用户名", source.kind == .smb ? "留空为访客" : "", $source.username)
                    SourceSheetDivider831(leading: 84)
                    field708(.password, "密码", "", $source.password, secure: true)
                    if source.kind == .smb {
                        SourceSheetDivider831(leading: 84)
                        field708(.domain, "域", "可选", binding("domain"))
                    }
                }
            }
        case .cd2:
            SheetSection(title: "CloudDrive2",
                         note: "填运行 CD2 的电脑或 NAS 的 IP 即可，端口默认 19798。账号密码填 CD2 里开启 WebDAV 时设置的。登录后会列出 CD2 挂载的所有网盘。") {
                SheetGroup {
                    SheetField(placeholder: "CD2 地址，如 192.168.1.10", text: $source.host, keyboard: .URL)
                    SourceSheetDivider831()
                    SheetField(placeholder: "用户名", text: $source.username)
                    SourceSheetDivider831()
                    SheetField(placeholder: "密码", text: $source.password, secure: true)
                }
            }
        case .aliyun:
            SheetSection(title: "阿里云盘开放平台",
                         note: "阿里云盘官方开放平台需要开发者自行申请应用（open.alipan.com）获得 client_id/secret，填好后点「扫码登录」。") {
                SheetGroup {
                    SheetField(placeholder: "client_id", text: binding("clientId"))
                    SourceSheetDivider831()
                    SheetField(placeholder: "client_secret", text: binding("clientSecret"), secure: true)
                }
            }
            SheetSection(title: "或：手动填写令牌",
                         note: "如果你已通过 Alist 等工具获得开放平台 refresh_token，可直接粘贴，并填写对应的刷新接口地址。") {
                SheetGroup {
                    SheetField(placeholder: "refresh_token", text: $source.refreshToken, secure: true)
                    SourceSheetDivider831()
                    SheetField(placeholder: "令牌刷新地址（可选，Alist 方式）", text: binding("refreshURL"), keyboard: .URL)
                }
            }
        case .pan115:
            SheetSection(title: "115 网盘",
                         note: "使用 115 App 扫码登录（非官方接口，实验性）。登录后会以独立设备身份登录，不影响网页端。") {
                SheetGroup {
                    SheetField(placeholder: "Cookie（扫码后自动填写）", text: binding("cookie"), secure: true)
                }
            }
        case .baidu:
            SheetSection(title: "百度网盘开放平台",
                         note: "需要在 pan.baidu.com/union 申请应用，获得 AppKey / SecretKey 后点「扫码登录」。播放需在百度网盘端允许下载。") {
                SheetGroup {
                    SheetField(placeholder: "AppKey", text: binding("appKey"))
                    SourceSheetDivider831()
                    SheetField(placeholder: "SecretKey", text: binding("secretKey"), secure: true)
                }
            }
        case .quark:
            SheetSection(title: "夸克网盘",
                         note: "用夸克 App 扫码登录（TV 端授权，非官方接口）。原画画质最好；非会员原画可能限速，卡顿时换成「转码」。") {
                SheetGroup {
                    pickerRow831("播放线路", selection: binding("linkMode"),
                                 [("原画（下载直链）", ""), ("转码（夸克在线播放）", "streaming")])
                }
            }
        case .guangya:
            SheetSection(title: "光鸭云盘 · 短信登录",
                         note: (source.extra["phone"] ?? "").trimmed.isEmpty
                             ? "先填手机号，「发送验证码」才能点。非官方接口，登录后令牌会自动续期。"
                             : (smsSent && smsCode.trimmed.isEmpty
                                ? "填短信验证码后点「登录」。非官方接口，登录后令牌会自动续期。"
                                : "非官方接口，与 OpenList 光鸭驱动同一方式。登录后令牌会自动续期。")) {
                SheetGroup {
                    SheetField(placeholder: "手机号，如 13800000000", text: binding("phone"), keyboard: .phonePad)
                    SourceSheetDivider831()
                    SheetActionRow(title: smsSent ? "重新发送验证码" : "发送验证码",
                                   systemImage: "message",
                                   value: smsBusy ? "发送中…" : nil, chevron: false) {
                        Task { await sendGuangyaSMS() }
                    }
                    .disabled((source.extra["phone"] ?? "").trimmed.isEmpty || smsBusy)
                    .opacity((source.extra["phone"] ?? "").trimmed.isEmpty || smsBusy ? 0.4 : 1)
                    if smsSent {
                        SourceSheetDivider831(leading: 62)
                        SheetField(placeholder: "短信验证码", text: $smsCode, keyboard: .numberPad)
                        SourceSheetDivider831(leading: 62)
                        SheetActionRow(title: "登录", systemImage: "person.badge.key", chevron: false) {
                            Task { await guangyaSignIn() }
                        }
                        .disabled(smsCode.trimmed.isEmpty || smsBusy)
                        .opacity(smsCode.trimmed.isEmpty || smsBusy ? 0.4 : 1)
                    }
                    if source.isLoggedIn {
                        SourceSheetDivider831(leading: 62)
                        loggedIn831
                    }
                }
            }
            SheetSection(note: "光鸭的普通下载直链可能被限速；点播线路拿不到时会自动退回下载直链。") {
                SheetGroup {
                    pickerRow831("播放线路", selection: binding("linkMode"),
                                 [("视频点播（推荐）", ""), ("下载直链", "download")])
                }
            }
            SheetSection(title: "或：手动填写令牌",
                         note: "短信触发人机验证时，可在电脑浏览器登录光鸭网页版，用「光鸭凭证获取」脚本复制 refresh_token 粘贴到这里。") {
                SheetGroup {
                    SheetField(placeholder: "refresh_token", text: $source.refreshToken, secure: true)
                    SourceSheetDivider831()
                    SheetField(placeholder: "client_id（留空用默认）", text: binding("clientId"))
                }
            }
        case .pan123, .pcloud:
            SheetSection(title: source.kind.title,
                         note: source.kind == .pan123 ? "使用 123 云盘账号密码登录（网页端接口，与 OpenList 相同方式）。点「保存」时登录。"
                             : "使用 pCloud 账号密码登录，自动识别美国 / 欧洲数据中心。开了两步验证的账号暂不支持。") {
                SheetGroup {
                    SheetField(placeholder: source.kind == .pan123 ? "手机号或邮箱" : "邮箱",
                               text: $source.username, keyboard: .emailAddress)
                    SourceSheetDivider831()
                    SheetField(placeholder: "密码", text: $source.password, secure: true)
                    if source.isLoggedIn {
                        SourceSheetDivider831(leading: 62)
                        loggedIn831
                    }
                }
            }
        case .onedrive, .dropbox, .yandex:
            SheetSection(title: source.kind.title,
                         note: "通过 OpenList 令牌服务（api.oplist.org）授权，无需自己申请开发者应用。授权只读取文件列表和播放地址，令牌只保存在本机。") {
                SheetGroup {
                    SheetActionRow(title: source.isLoggedIn ? "重新登录" : "登录 \(source.kind.title)",
                                   systemImage: "person.badge.key", chevron: false) { showWebLogin = true }
                    if source.isLoggedIn {
                        SourceSheetDivider831(leading: 62)
                        loggedIn831
                    }
                }
            }
            SheetSection(title: "或：手动填写令牌",
                         note: "也可以在电脑浏览器打开 api.oplist.org 获取 refresh_token 后粘贴到这里。") {
                SheetGroup {
                    SheetField(placeholder: "refresh_token", text: $source.refreshToken, secure: true)
                }
            }
        case .box:
            SheetSection(title: "Box",
                         note: ((source.extra["clientId"] ?? "").trimmed.isEmpty || (source.extra["clientSecret"] ?? "").trimmed.isEmpty)
                             ? "先填 Client ID 和 Client Secret，「登录 Box」才能点。在 app.box.com/developers/console 新建「Custom App › User Authentication (OAuth 2.0)」，Redirect URI 填 http://localhost。"
                             : "在 app.box.com/developers/console 新建「Custom App › User Authentication (OAuth 2.0)」，Redirect URI 填 http://localhost，再把 Client ID / Secret 填到这里。") {
                SheetGroup {
                    SheetField(placeholder: "Client ID", text: binding("clientId"))
                    SourceSheetDivider831()
                    SheetField(placeholder: "Client Secret", text: binding("clientSecret"), secure: true)
                    SourceSheetDivider831(leading: 62)
                    SheetActionRow(title: source.isLoggedIn ? "重新登录" : "登录 Box",
                                   systemImage: "person.badge.key", chevron: false) { showWebLogin = true }
                        .disabled((source.extra["clientId"] ?? "").trimmed.isEmpty || (source.extra["clientSecret"] ?? "").trimmed.isEmpty)
                        .opacity((source.extra["clientId"] ?? "").trimmed.isEmpty || (source.extra["clientSecret"] ?? "").trimmed.isEmpty ? 0.4 : 1)
                    if source.isLoggedIn {
                        SourceSheetDivider831(leading: 62)
                        loggedIn831
                    }
                }
            }
        case .local, .webdav:
            EmptyView()
        }
    }

    private func field708(_ f: FormField708, _ label: String, _ placeholder: String, _ text: Binding<String>,
                          secure: Bool = false, keyboard: UIKeyboardType = .default) -> some View {
        HStack(spacing: 12) {
            Text(label).font(.system(size: 17)).foregroundStyle(.primary).frame(width: 64, alignment: .leading)
            Group {
                if secure { SecureField("", text: text, prompt: Text(placeholder).foregroundStyle(.primary.opacity(0.45))).tint(.textSelection833) }
                else { TextField("", text: text, prompt: Text(placeholder).foregroundStyle(.primary.opacity(0.45))).tint(.textSelection833) }
            }
            .multilineTextAlignment(.trailing)
            .foregroundStyle(.primary)
            .keyboardType(keyboard)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focus708, equals: f)
        }
        .padding(.horizontal, SourceSheetMetrics.side)
        .frame(height: SourceSheetMetrics.fieldH)
        .overlay {
            if errorField708 == f {
                RoundedRectangle(cornerRadius: 12).strokeBorder(.red.opacity(0.7), lineWidth: 1).padding(4)
            }
        }
    }

    private func fail708(_ reason: String, _ field: FormField708?) {
        addError705 = reason
        errorField708 = field
        focus708 = field
        addRetry705 = { Task { await save() } }
    }

    /// 把底层错误翻成人话并指向出错的格子（708）
    private func mappedError708(_ error: Error) -> (String, FormField708?) {
        let raw = error.localizedDescription
        let low = raw.lowercased()
        if low.contains("logon") || low.contains("401") || low.contains("403") || raw.contains("认证失败") || raw.contains("用户名或密码") {
            return ("用户名或密码错误，请检查后重试", .password)
        }
        if low.contains("timed out") || low.contains("timeout") || raw.contains("超时") {
            return ("连接超时，请稍后重试", nil)
        }
        if low.contains("could not connect") || low.contains("cannot connect") || low.contains("unreachable")
            || low.contains("not found") || raw.contains("找不到") || raw.contains("地址无效") || raw.contains("路径无效") {
            return (source.kind == .smb ? "找不到这台主机，确认手机和 NAS 在同一网络" : "连接不上服务器，请检查地址和网络", .host)
        }
        return (raw, nil)
    }

    private var canStartQR: Bool {
        switch source.kind {
        case .aliyun: return !(source.extra["clientId"] ?? "").isEmpty && !(source.extra["clientSecret"] ?? "").isEmpty
        case .baidu: return !(source.extra["appKey"] ?? "").isEmpty && !(source.extra["secretKey"] ?? "").isEmpty
        default: return true
        }
    }

    private func sendGuangyaSMS() async {
        guard !smsBusy, !busy else { return }   // 711 防并发重试
        smsBusy = true
        defer { smsBusy = false }
        do {
            verificationId = try await GuangyaProvider.sendSMS(source, phone: source.extra["phone"] ?? "")
            smsSent = true
            message = "验证码已发送"
            addError705 = nil
        } catch {
            addError705 = "验证码发送失败：\(error.localizedDescription)"
            addRetry705 = { Task { await sendGuangyaSMS() } }
        }
    }

    private func guangyaSignIn() async {
        guard !smsBusy, !busy else { return }   // 711 防并发重试
        smsBusy = true
        defer { smsBusy = false }
        do {
            let wasNew = store.source(source.id) == nil
            source = try await GuangyaProvider.signIn(source, phone: source.extra["phone"] ?? "", code: smsCode.trimmed, verificationId: verificationId)
            // 711 短信登录也过强身份判重（同手机号）：重复不落盘，弹重复提示
            if wasNew, let dup = store.duplicate705(of: source) {
                addResult705 = .duplicate(name: dup.name, sourceID: dup.id); return
            }
            store.upsert(source)
            message = "登录成功"
            addError705 = nil
            smsSent = false
            smsCode = ""
            if wasNew { addResult705 = .success(name: source.name, sourceID: source.id) }
        } catch {
            addError705 = "登录失败：\(error.localizedDescription)"
            addRetry705 = { Task { await guangyaSignIn() } }
        }
    }

    private func save() async {
        guard !busy, !smsBusy else { return }   // 711 防并发保存/重试双落盘
        // 708 四类服务器表单先校验字段，出错红框 + 聚焦
        if isServerForm708 {
            source.name = source.name.trimmed
            source.host = source.host.trimmed
            source.username = source.username.trimmed
            if source.name.isEmpty { fail708("请填写名称", .name); return }
            if source.host.isEmpty || source.host.contains(" ")
                || ["https", "http", "https://", "http://", "smb", "smb://"].contains(source.host.lowercased()) {
                fail708("请填写正确的主机名或 IP（只填 https 不行）", .host); return
            }
            if source.kind.isMediaServer, source.username.isEmpty { fail708("请填写用户名", .user); return }
        }
        busy = true
        defer { busy = false }
        let existing708 = store.source(source.id)
        let isNew = existing708 == nil
        // 705/708 重复添加：同地址/账号已在列表，不再登录落盘；
        // 四类服务器表单在表单内弹重复 toast（点查看关表单跳已有来源），其余关表单由宿主页弹
        if isNew, let dup = store.duplicate705(of: source) {
            if isServerForm708 {
                addError705 = nil; errorField708 = nil
                addResult705 = .duplicate(name: dup.name, sourceID: dup.id)
            } else {
                AddResultCenter705.shared.show(.duplicate(name: dup.name, sourceID: dup.id))
                dismiss()
            }
            return
        }
        if source.kind.isMediaServer {
            do {
                source = try await EmbyProvider.login(source)
            } catch {
                let m = mappedError708(error)
                fail708(m.1 == nil ? "登录失败：\(m.0)" : m.0, m.1)
                return
            }
        }
        // 708 SMB / WebDAV 保存前真连一次（列根目录）；编辑且连接信息没变不重复验证，离线也能改名/高级项
        if source.kind == .smb || source.kind == .webdav {
            let unchanged = existing708.map {
                $0.host == source.host && $0.username == source.username && $0.password == source.password
                    && ($0.extra["domain"] ?? "") == (source.extra["domain"] ?? "")
                    && ($0.extra["davTimeout832"] ?? "") == (source.extra["davTimeout832"] ?? "")
                    && ($0.extra["davInsecure832"] ?? "") == (source.extra["davInsecure832"] ?? "")
            } ?? false
            if !unchanged {
                do {
                    _ = try await Providers.make(source).list(nil)
                } catch {
                    let m = mappedError708(error)
                    fail708(m.0, m.1)
                    return
                }
            }
        }
        if source.kind.needsPasswordLogin {
            do {
                source.token = ""
                source = source.kind == .pan123 ? try await Pan123Provider.login(source) : try await PCloudProvider.login(source)
            } catch {
                addError705 = error.localizedDescription
                addRetry705 = { Task { await save() } }
                return
            }
        }
        addError705 = nil
        addResult705 = nil
        store.upsert(source)
        // 785 高级「自动扫描」真接所有类型（以前只有 Emby/Jellyfin 生效，SMB/WebDAV/网盘是假开关）：
        // 本次保存时新打开（或新建来源时打开）→ 把整个来源加入媒体库并扫描（addRoot 对所有类型通用，重复加自动跳过）。
        // 只认「本次新打开」：以前假开关时期就开着的存量来源，改名/改高级项保存时不会突然整盘扫描，
        // 要整盘扫就关掉再打开保存一次。1.23.102「网盘不自动整盘」指的是没打开开关时不自动加，仍成立。
        let autoScanNow = source.extra["autoScan"] == "1" && source.isLoggedIn && source.kind != .local
            && ((initialWasNew785 ?? isNew) || initialAutoScan785 == false
                || (initialAutoScan785 == nil && existing708?.extra["autoScan"] != "1"))
        if autoScanNow {
            LibraryStore.shared.addRoot(source: source)
        }
        // 791 自动扫描关不撤整盘修：本次由开改关保存，撤下整盘 root（原只改开关，
        // 整盘仍在媒体库继续被扫）；收藏的文件夹不受影响。存量假开关开着但从没
        // 整盘加入的，关掉时无 root 可撤、无副作用。
        let autoScanOff791 = initialAutoScan785 == true && source.extra["autoScan"] != "1"
        if autoScanOff791 {
            LibraryStore.shared.removeRoot791(sourceId: source.id)
        }
        // 1.23.47：网盘还没有选过任何目录 → 先选目录（参考用户录屏），选完再关
        // 785 本次已整盘加入自动扫描的，不再弹选目录
        let picked = FolderFavorites.shared.items.contains { $0.sourceId == source.id && $0.dir != nil }
            || MusicStore.allFolders.contains { $0.sourceId == source.id }
        if !autoScanNow, !autoScanOff791, !source.kind.isMediaServer, source.kind != .local, source.isLoggedIn, !picked {   // 791 刚关自动扫描不弹选目录
            if isNew { pendingSuccess705 = .success(name: source.name, sourceID: source.id) }
            pickDirs = true
            return
        }
        // 705 添加成功：关表单后宿主页弹 toast（编辑已有来源不弹）
        if isNew { AddResultCenter705.shared.show(.success(name: source.name, sourceID: source.id)) }
        dismiss()
    }
}

// MARK: - QR login

struct QRLoginView: View {
    let source: MediaSource
    var onDone: (MediaSource) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var qrText: String?
    @State private var qrImageURL: URL?
    @State private var qrData: Data?
    @State private var userCode: String?
    @State private var status = "正在获取二维码…"
    @State private var failed = false

    var body: some View {
        // 831 SourceSheetKit 壳（关闭胶囊+标题居中，玻璃底）
        SourceSheet(title: "\(source.kind.title) 扫码登录", cancelTitle: "关闭", onCancel: { dismiss() }) {
            VStack(spacing: 16) {
                Group {
                    if let qrText, let img = Self.qr(qrText) {
                        Image(uiImage: img).interpolation(.none).resizable().scaledToFit()
                    } else if let qrData, let img = UIImage(data: qrData) {
                        Image(uiImage: img).interpolation(.none).resizable().scaledToFit()
                    } else if let qrImageURL {
                        AsyncImage(url: qrImageURL) { $0.resizable().scaledToFit() } placeholder: { ProgressView() }
                    } else {
                        ProgressView()
                    }
                }
                .frame(width: 212, height: 212)
                .padding(13)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                if let userCode {
                    Text("授权码：\(userCode)").font(.system(size: 17, weight: .bold, design: .monospaced)).textSelection(.enabled)
                }
                if failed {
                    // 705 扫码失败用表单失败卡（原因 + 重试）
                    AddErrorCard705(reason: status) { Task { await run() } }
                } else {
                    Text(status).font(.system(size: 15)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 24)
        }
        .environment(\.colorScheme, .light)
        .task { await run() }
    }

    static func qr(_ s: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(s.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    private func run() async {
        failed = false
        do {
            switch source.kind {
            case .aliyun: try await aliyun()
            case .pan115: try await pan115()
            case .baidu: try await baidu()
            case .quark: try await quark()
            default: break
            }
        } catch is CancellationError {
        } catch {
            failed = true
            status = error.localizedDescription
        }
    }

    private func finish(_ s: MediaSource) { onDone(s); status = "登录成功"; dismiss() }

    private func aliyun() async throws {
        let (url, sid) = try await AliyunProvider.startQR(clientId: source.extra["clientId"] ?? "", clientSecret: source.extra["clientSecret"] ?? "")
        qrImageURL = URL(string: url)
        status = "请使用阿里云盘 App 扫码"
        while !Task.isCancelled {
            try await Task.sleep(nanoseconds: 2_000_000_000)
            let r = try await AliyunProvider.pollQR(sid: sid)
            switch r.status {
            case "ScanSuccess": status = "已扫码，请在手机上确认"
            case "LoginSuccess":
                if let code = r.authCode { finish(try await AliyunProvider.exchange(source, code: code)); return }
            case "QRCodeExpired": throw AppError.message("二维码已过期")
            default: break
            }
        }
    }

    private func pan115() async throws {
        let t = try await Pan115Provider.startQR()
        qrText = t.qr
        status = "请使用 115 App 扫码"
        while !Task.isCancelled {
            let st = try await Pan115Provider.pollQR(uid: t.uid, time: t.time, sign: t.sign)
            switch st {
            case 1: status = "已扫码，请在手机上确认"
            case 2:
                let cookie = try await Pan115Provider.finishQR(uid: t.uid)
                var s = source
                s.extra["cookie"] = cookie
                finish(s)
                return
            case -1: throw AppError.message("二维码已过期")
            case -2: throw AppError.message("已取消登录")
            default: try await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private func quark() async throws {
        var s = source
        if (s.extra["deviceId"] ?? "").count != 32 { s.extra["deviceId"] = Hash.randomHex32() }
        let did = s.extra["deviceId"] ?? ""
        let q = try await QuarkTVProvider.startQR(deviceId: did)
        if let img = q.image { qrData = img } else { qrText = q.text }
        status = "请使用夸克 App 扫码并确认授权"
        let deadline = Date().addingTimeInterval(300)
        while !Task.isCancelled {
            try await Task.sleep(nanoseconds: 2_000_000_000)
            if let code = await QuarkTVProvider.pollCode(queryToken: q.queryToken, deviceId: did) {
                finish(try await QuarkTVProvider.token(s, code: code))
                return
            }
            if Date() > deadline { throw AppError.message("二维码已过期") }
        }
    }

    private func baidu() async throws {
        let d = try await BaiduProvider.startDevice(appKey: source.extra["appKey"] ?? "")
        qrImageURL = URL(string: d.qrURL)
        userCode = d.userCode
        status = "用百度网盘 App 扫码，或在浏览器打开 \(d.verifyURL) 输入授权码"
        while !Task.isCancelled {
            try await Task.sleep(nanoseconds: UInt64(max(d.interval, 3)) * 1_000_000_000)
            if let s = try await BaiduProvider.pollDevice(source, code: d.deviceCode) { finish(s); return }
        }
    }
}
