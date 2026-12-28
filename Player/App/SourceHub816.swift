import SwiftUI

// 816 来源页（设计图口径）：文件源/服务器/直播源三张大卡，状态真实，
// 点卡进现有真实页面（文件源 FavoriteSourcesView、服务器
// SourcesView(.servers) 内嵌本栈、直播源 LiveManage816）。
// 只是入口壳层，不改三页内部功能与数据。

@MainActor
final class SourceHubState816: ObservableObject {
    static let shared = SourceHubState816()
    /// 当前是否压在白底子页（文件源/服务器）上，根迷你条据此翻深字
    @Published var light = false
    /// 820 来源内当前子页 route（nil=来源主页）：根层搜索据此分流，
    /// 直播源内点搜索进直播搜索，不再串全局影视搜索
    @Published var route820: SourceHubRoute816?
    /// 820 待消费的「打开添加来源」请求（状态驱动，H9）：阅读添加来源等入口置 true，
    /// 来源页据此切文件源、文件源页挂载后消费开添加面板；不再靠延时通知，慢挂载不丢失
    @Published var pendingAddSource820 = false
}

enum SourceHubRoute816: Hashable { case files, servers, live }

struct SourceHub816: View {
    @EnvironmentObject private var store: SourceStore
    @ObservedObject private var favs = FolderFavorites.shared
    @ObservedObject private var live = LiveTVStore816.shared
    @ObservedObject private var addCenter705 = AddResultCenter705.shared   // 818 文件源里加服务器的后续由壳层接
    @ObservedObject private var hubState820 = SourceHubState816.shared   // 820 观察 pending 请求变化（onChange 需视图被失效才触发）
    @State private var path = NavigationPath()   // 无类型路径：内嵌页的 BrowseTarget/SourceRoute 才能同栈推入
    @State private var currentRoute816: SourceHubRoute816?
    @State private var dropTargeted881 = false   // 881 iPad 文件源拖放高亮

    // 881 本机源恒在（Store 播种），计数只算用户添加的文件源，否则恒≥1、「还没有文件源」永假
    private var fileCount: Int { store.sources.filter { $0.kind != .local && !$0.kind.isMediaServer }.count }
    private var serverList: [MediaSource] { store.sources.filter { $0.kind.isMediaServer } }
    private var serverOnline: Int { serverList.filter { $0.isLoggedIn }.count }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("来源").font(.system(size: 28, weight: .bold)).foregroundStyle(.black)
                        Text("内容从哪里来").font(.system(size: 13))
                            .foregroundStyle(.black.opacity(0.55))
                    }
                    .padding(.top, 48)
                    card(icon: "folder.fill", colors: [.blue, Color(red: 0, green: 0.42, blue: 0.62)], title: "文件源",   // C路Low 图标对比加深
                         subtitle: fileSubtitle, route: .files)
                    card(icon: "server.rack", colors: [Color(red: 0.42, green: 0.20, blue: 0.72), .indigo], title: "服务器",
                         subtitle: serverSubtitle, route: .servers,
                         dot: serverList.isEmpty ? nil : (serverOnline == serverList.count ? Color.gray : Color.orange))   // 933 凭令牌不亮绿点，未真检测是灰点
                    card(icon: "tv.fill", colors: [Color(red: 0.78, green: 0.32, blue: 0), Color(red: 0.78, green: 0.12, blue: 0.38)], title: "直播源",
                         subtitle: liveSubtitle, route: .live,
                         badge: live.visibleChannels830.isEmpty ? nil : "● LIVE")
                    Color.clear.frame(height: 190)
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: 800).frame(maxWidth: .infinity)
            }
            .background(Color.white.ignoresSafeArea())
            .foregroundStyle(.black)
            .environment(\.isWhitePage758, true)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: SourceHubRoute816.self) { r in
                switch r {
                case .files:
                    // 881 iPad 拖放导入（与电子书/漫画一致）：拖到文件源根页走添加本地文件同一入口，
                    // 结果由 LocalImportCenter875 在本页的导入弹窗呈现；推入子页后本页被盖住不再接拖放
                    FavoriteSourcesView(embedded816: true, hubPath816: $path)
                        .overlay {
                            if dropTargeted881 {
                                RoundedRectangle(cornerRadius: 20).stroke(Color.blue, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                                    .padding(8).allowsHitTesting(false)
                            }
                        }
                        .dropDestination(for: URL.self) { urls, _ in importDropped881(urls) }
                            isTargeted: { dropTargeted881 = $0 }
                case .servers: SourcesView(mode: .servers, embedded816: true, hubPath816: $path)
                case .live: LiveManage816()
                }
            }
            .onChange(of: path.count) { _, n in
                if n == 0 { currentRoute816 = nil }
                syncHubState820()
            }
            // 820 H9 状态驱动消费：请求置位时（或本页挂载时已有请求）切到文件源根，
            // 请求本身留给文件源页消费开添加面板，不清、不靠延时通知
            .onChange(of: hubState820.pendingAddSource820) { _, pending in
                if pending { openFilesForAdd820() }
            }
            .onAppear {
                syncHubState820()
                if hubState820.pendingAddSource820 { openFilesForAdd820() }
            }
            // 818 文件源里添加 Emby/Jellyfin 后点「浏览」：服务器页未挂载时请求无人消费，
            // 壳层在此切到服务器页并推入该服务器根目录，不再丢失后续
            .onChange(of: addCenter705.browseRequest705) { _, id in consumeBrowse818(id) }
            .onAppear { consumeBrowse818(addCenter705.browseRequest705) }
            // 818 文件源里加服务器成功/重复的 toast：不在服务器页时由壳层弹（在服务器页由该页弹，不双弹）
            .addResultToast705(serverToastBinding818) { r in
                if let id = r.sourceID, let s = store.source(id), s.kind.isMediaServer {
                    currentRoute816 = .servers; syncHubState820()
                    var p = NavigationPath()
                    p.append(SourceHubRoute816.servers)
                    p.append(BrowseTarget(source: s, dir: nil))
                    path = p
                }
            }
        }
        .dynamicTypeSize(.large)
        .preferredColorScheme(.light)
    }

    /// 881 拖放导入：与添加本地文件同一入口/结果中心，导入中重复拖放直接拒绝不并发
    private func importDropped881(_ urls: [URL]) -> Bool {
        let files = urls.filter { $0.isFileURL }
        guard !files.isEmpty, !LocalImportCenter875.shared.importing else { return false }
        LocalImportCenter875.shared.importing = true
        Task { @MainActor in
            LocalImportCenter875.shared.message = await LocalFileImport821.handleAsync828(files)
            LocalImportCenter875.shared.importing = false
        }
        return true
    }

    /// 820 route/light 同步到根层可读状态（搜索分流 + 迷你条深浅字）
    private func syncHubState820() {
        SourceHubState816.shared.route820 = path.isEmpty ? nil : currentRoute816
        SourceHubState816.shared.light = path.isEmpty
            || currentRoute816 == .files || currentRoute816 == .servers
    }
    private func openFilesForAdd820() {
        // 无论当前在哪一页/多深，都退回文件源根；pending 由文件源页消费
        currentRoute816 = .files
        path = NavigationPath([SourceHubRoute816.files])
        syncHubState820()
    }
    private func consumeBrowse818(_ id: UUID?) {
        guard let id, let s = store.source(id), s.kind.isMediaServer else { return }
        addCenter705.browseRequest705 = nil
        currentRoute816 = .servers; syncHubState820()
        var p = NavigationPath()
        p.append(SourceHubRoute816.servers)
        p.append(BrowseTarget(source: s, dir: nil))
        path = p
    }
    private var serverToastBinding818: Binding<AddResult705?> {
        Binding(get: {
            guard currentRoute816 != .servers,
                  let r = addCenter705.result, let id = r.sourceID,
                  let s = store.source(id), s.kind.isMediaServer else { return nil }
            return r
        }, set: { addCenter705.result = $0 })
    }

    private var fileSubtitle: String {
        if fileCount == 0 { return "本地文件与导入 · 还没有文件源" }
        return "本地文件与导入 · \(fileCount) 个文件源 · \(favs.items.count) 个收藏文件夹"
    }
    private var serverSubtitle: String {
        if serverList.isEmpty { return "Emby / Jellyfin · 还没有服务器" }
        return "Emby / Jellyfin · \(serverList.count) 台 · \(serverOnline) 台已登录"
    }
    private var liveSubtitle: String {
        if live.subscriptions.isEmpty { return "M3U / TXT 订阅 · 还没有直播源" }
        return "M3U / TXT 订阅 · \(live.visibleChannels830.count) 个频道"
    }

    private func card(icon: String, colors: [Color], title: String, subtitle: String,
                      route: SourceHubRoute816, dot: Color? = nil,
                      badge: String? = nil) -> some View {
        Button { currentRoute816 = route; path.append(route); syncHubState820() } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(LinearGradient(colors: colors, startPoint: .topLeading,
                                               endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(.black)
                    HStack(spacing: 6) {
                        Text(subtitle).font(.system(size: 12.5))
                            .foregroundStyle(.black.opacity(0.55))
                            .lineLimit(2).minimumScaleFactor(0.8)
                            .fixedSize(horizontal: false, vertical: true)
                        if let dot { Circle().fill(dot).frame(width: 8, height: 8) }
                    }
                }
                Spacer()
                if let badge {
                    Text(badge).font(.system(size: 10.5, weight: .bold)).foregroundStyle(Color(red: 0.72, green: 0, blue: 0.08))   // C路Low LIVE小字对比
                        .padding(.horizontal, 8).frame(height: 22)
                        .background(Color.red.opacity(0.18), in: Capsule())
                }
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.black.opacity(0.45))   // C路Low 箭头对比
            }
            .padding(12)
            .frame(minHeight: 72)
            .foregroundStyle(.black)
            .background(Color(red: 246/255, green: 246/255, blue: 249/255), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}
