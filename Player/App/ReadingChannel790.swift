import SwiftUI
import UIKit

// 1.23.790 阅读频道：电子书 / 漫画共用一个入口，顶部胶囊切换（照预览图）。
// 只共用入口和顶部切换：两边页面、书架、收藏、搜索、阅读器、数据全分开，不合并。
// 两频道原样挂载（YUEEbookChannel / MYZComicChannel 一行功能不动），
// 首次切到才挂载、之后保活，切回来各自导航栈/滚动位置不丢。
// 底栏搜索按当前态：电子书态走电子书内搜索（752），漫画态走漫画内搜索（790 新增，只搜漫画）。

enum ReadingMode790: String {
    case ebook, comic
}

/// 两边主页是否在根页：胶囊只在当前态主页显示，推入子页（书架/详情/我的等）自动藏，
/// 不压子页顶部中间标题。由两边根页 onAppear/onDisappear 写（YUELibraryView / MYZRootView）。
@MainActor
final class ReadingRoot790: ObservableObject {
    static let shared = ReadingRoot790()
    @Published var ebookAtRoot = false
    @Published var comicAtRoot = false
    /// 797 两态主页滚动偏移（0…64 截断）：胶囊随滚动同速上移消失、回顶恢复
    @Published var ebookScroll797: CGFloat = 0
    @Published var comicScroll797: CGFloat = 0
}

struct ReadingChannel790: View {
    @State private var mode: ReadingMode790
    @State private var visitedEbook: Bool
    @State private var visitedComic: Bool
    @ObservedObject private var root790 = ReadingRoot790.shared
    @ObservedObject private var reading924 = ReadingStore.shared   // 924 阅读扫描进度只在阅读页显示
    // 933 后台忙/失败/结果在当前页提示 + 扫描详情入口（原来详情页无入口、离页无进度结果）
    @ObservedObject private var imp933 = ReadImport.shared
    @ObservedObject private var ebook933 = YUEBridge.library
    @State private var comic933 = MYZBridge.library
    @State private var scraper933 = MYZScraper.shared
    @State private var showImportSheet933 = false
    @State private var dismissedFailed933 = -1
    @State private var resultBanner933: String? = nil
    @State private var resultSeq933 = 0
    @Environment(\.dismiss) private var dismiss846   // 846 底栏点根项由频道层亲自关全屏，不靠保活子频道 dismiss
    @Environment(\.horizontalSizeClass) private var hSize791
    @State private var firstFrame791 = true   // 791 首次胶囊不闪：根页 onAppear 前先显，落定后按真实根状态
    @State private var didResetScroll818 = false   // 818 本次呈现只清一次残留偏移（cover 返回不误清）
    @AppStorage("reading.mode790") private var savedMode790 = ReadingMode790.ebook.rawValue

    init(initial: ReadingMode790) {
        _mode = State(initialValue: initial)
        _visitedEbook = State(initialValue: initial == .ebook)
        _visitedComic = State(initialValue: initial == .comic)
    }

    private var capsuleVisible: Bool {
        if firstFrame791 { return true }   // 791 入口必在当前态主页，先显免 onAppear 后淡入闪一下
        return mode == .ebook ? root790.ebookAtRoot : root790.comicAtRoot
    }

    /// 797 当前态主页滚动偏移：胶囊 offset y = -scrollY797 与内容同速上移，
    /// 滚过约 52（798 顶距8+高44）整颗出屏消失，滑回顶部原样恢复；两态各自记。
    private var scrollY797: CGFloat {
        mode == .ebook ? root790.ebookScroll797 : root790.comicScroll797
    }

    var body: some View {
        ZStack {
            Group {
                if visitedEbook {
                    YUEEbookChannel()
                        .hidden854(mode != .ebook)   // 850/C路 隐藏树停活不卸载，状态保活不变（见 Glass.hidden854）
                        .allowsHitTesting(mode == .ebook)
                        .accessibilityHidden(mode != .ebook)
                }
                if visitedComic {
                    MYZComicChannel()
                        .hidden854(mode != .comic)
                        .allowsHitTesting(mode == .comic)
                        .accessibilityHidden(mode != .comic)
                }
            }
            // 795 iPad 胶囊不遮内容：regular 宽时主页顶部预留 56 条给胶囊，
            // 内容整体下移（原顶54悬浮压详情栏一条）；推子页胶囊藏、预留同步收回。
            // 手机胶囊照旧顶8悬浮在主页顶部，不预留、不改设计。
            .padding(.top, hSize791 == .regular && capsuleVisible ? 56 : 0)   // 928 iPad 媒体库菜单已回底部，顶部只预留切换胶囊一条（44+12）
        }
        .overlay(alignment: .top) {
            if capsuleVisible {
                // 798 胶囊换 StudyChrome GlassSegmented 200×44（原 196×40 白半透明底）；
                // 切换前逻辑走 onSelect 钩子，mode 由组件 snappy 0.28 赋值，
                // 页面树仍同帧整页互换不动画（797 无重影不回退）
                GlassSegmented(items: [(.ebook, "电子书"), (.comic, "漫画")],
                               selection: $mode,
                               onSelect: { m in select798(m) })
                    // 电子书态 iPad 右移半个侧栏宽（约160）居中于详情栏，不压侧栏分界
                    .padding(.top, StudyMetrics.topBarTop)   // 928 iPad 顶部无媒体库菜单，切换胶囊回顶8同手机
                    .offset(x: hSize791 == .regular && mode == .ebook ? 130 : 0,   // 927 侧栏定宽260，右移半栏130居中详情栏
                            y: -min(scrollY797, 60))   // 797 随滚动同速上移出屏（798 高44+顶8=52 出屏，cap 56→60）
                    .allowsHitTesting(scrollY797 < 26)   // 798 停触摸阈值随出屏距 48→52 同比 24→26
                    // 797 只动画胶囊子树（选中底滑移/字色/iPad 横移），页面树同帧互换不动画；
                    // 时长与 GlassSegmented 内 snappy 0.28 对齐
                    .animation(.snappy(duration: 0.28), value: mode)
                    .transition(.opacity)
            }
        }
        // 924/933 阅读自己的后台进度显示在阅读页当前页（扫描/导入/自动补全/刮削），
        // 点开扫描详情看失败原因与重试；不串到影视等其他页面
        .overlay(alignment: .bottom) { backgroundPill933 }
        .sheet(isPresented: $showImportSheet933) {
            ReadingImportSheet().dynamicTypeSize(.large)
        }
        .onChange(of: ebook933.metadataSeq933) { _, _ in showResult933(ebook933.metadataResult933) }
        .onChange(of: comic933.autoMatchSeq933) { _, _ in showResult933(comic933.autoMatchResult933) }
        .onChange(of: scraper933.resultSeq933) { _, _ in showResult933(scraper933.result933) }
        // 846 底栏四项点按：根层切 tab 的同时频道层亲自 dismiss 关全屏，
        // 不再只靠保活子频道（隐藏态/已选中项）自己的 dismiss，点了必有反应
        .onReceive(NotificationCenter.default.publisher(for: .harkSwitchRootTab490)) { _ in dismiss846() }
        .task {
            try? await Task.sleep(for: .seconds(0.4))
            firstFrame791 = false
        }
        // 795 首帧 0.4s 内推入子页（根标记落 false）立即结束首帧无条件显示，
        // 胶囊只在主页出现，不悬在子页上等 0.4s 到期
        .onChange(of: root790.ebookAtRoot) { _, atRoot in if !atRoot { firstFrame791 = false } }
        .onChange(of: root790.comicAtRoot) { _, atRoot in if !atRoot { firstFrame791 = false } }
        // 818 分屏/尺寸类切换：iPad 侧主页不走手机滚动上报，旧偏移残留会把胶囊顶出屏，清零
        .onChange(of: hSize791) { _, _ in
            root790.ebookScroll797 = 0
            root790.comicScroll797 = 0
        }
        // 927 iPad 双胶囊根因：阅读页推在根 TabView 媒体库栈内、频道内又套
        // 846 系统 TabView 壳，iPad 两条 tab 胶囊叠两层。929 根层与频道层
        // 都回底部，仍只留频道自己一套（搜索按电子书/漫画分开），根层藏掉
        // 防底部双栏；手机口径不动（compact 不藏）。
        .toolbar(hSize791 == .regular ? .hidden : .automatic, for: .tabBar)
        .animation(.easeInOut(duration: 0.2), value: capsuleVisible)
        // 797 切换重影根因：原 .animation(value: mode) 把两棵保活树的 opacity 1↔0
        // 做 0.2s 交叉淡化，真机上整页半透明叠影约 1 秒（胶囊/标题/卡片/底栏全双层）。
        // 改为页面同帧整页互换、不做任何 opacity/位移动画，任一时刻只有一页内容；
        // 只有胶囊选中底滑移（GlassSegmented 内 snappy 0.28），与页面同帧起步。
        .dynamicTypeSize(.large)   // 字号锁定，不跟系统文字大小变
        .onAppear {
            savedMode790 = mode.rawValue
            // 818 偏移是单例跨呈现残留：上次滚着退出、这次根页重进，胶囊会被顶出屏点不到；
            // 本次呈现首次出现清零（主页在顶部），之后 cover 返回不重复清、保活滚动一致
            if !didResetScroll818 {
                didResetScroll818 = true
                root790.ebookScroll797 = 0
                root790.comicScroll797 = 0
            }
        }
    }

    // MARK: - 933 后台提示（当前页）

    private func showResult933(_ text: String?) {
        guard let text, !text.isEmpty else { return }
        resultBanner933 = text
        resultSeq933 += 1
        let seq = resultSeq933
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if resultSeq933 == seq { resultBanner933 = nil }
        }
    }

    /// (文案, 是否转圈, 点开扫描详情, 可关闭)
    private var pill933: (String, Bool, Bool, Bool)? {
        if let st = reading924.status, reading924.statusKind?.rawValue == mode.rawValue {
            let failed = st.hasPrefix("扫描失败")
            return (failed ? st + "，点看详情重试" : st, !failed, true, false)
        }
        if imp933.activeCount > 0 {
            return ("后台处理中 · \(imp933.activeCount) 项，点看进度", true, true, false)
        }
        if mode == .ebook, ebook933.importingCount > 0 {
            return ("正在导入 \(ebook933.importingCount) 本…", true, false, false)
        }
        if mode == .ebook, ebook933.metadataBusy933 > 0 {
            return ("正在联网补全封面/简介 · \(ebook933.metadataBusy933) 本", true, false, false)
        }
        if mode == .comic, let job = comic933.jobs.first(where: { $0.error == nil }) {
            return ("\(job.name)：\(job.status)", job.fraction < 1, false, false)
        }
        if mode == .comic {
            let n = max(comic933.autoMatchBusy933.count, scraper933.busyCount933)
            if n > 0 { return ("自动补全/刮削中 · \(n) 本，点看进度", true, true, false) }
        }
        if mode == .comic, let job = comic933.jobs.first(where: { $0.error != nil }) {
            return ("导入失败：\(job.error ?? job.name)，回漫画主页或 WebDAV 页可重试", false, false, true)
        }
        if imp933.failedCount > 0, dismissedFailed933 != imp933.failedCount {
            return ("扫描/补全失败 \(imp933.failedCount) 项，点看详情重试", false, true, true)
        }
        if let r = resultBanner933 { return (r, false, false, true) }
        return nil
    }

    @ViewBuilder private var backgroundPill933: some View {
        if let pill = pill933 {
            // 937 提示胶囊吞点按修：可点开的才挂整胶囊 tap；纯提示无关闭钮整颗
            // 不吃点按；只有关闭钮时不挂 tap 手势（原 onTapGesture 即使不可点开
            // 也吞掉胶囊下底栏/内容的点按）
            if pill.2 {
                pillBody933(pill)
                    .onTapGesture { showImportSheet933 = true }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("点开扫描详情")
            } else {
                pillBody933(pill)
                    .allowsHitTesting(pill.3)
            }
        }
    }

    private func pillBody933(_ pill: (String, Bool, Bool, Bool)) -> some View {
            HStack(spacing: 8) {
                if pill.1 { ProgressView().controlSize(.small) }
                else { Image(systemName: "info.circle").font(.system(size: 13)) }
                Text(pill.0).font(.system(size: 13)).lineLimit(2)
                if pill.3 {
                    Button {
                        if imp933.failedCount > 0 { dismissedFailed933 = imp933.failedCount }
                        for job in comic933.jobs where job.error != nil { comic933.dismissJob(job) }
                        resultBanner933 = nil
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                            .frame(width: 28, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("关闭提示")
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .frame(maxWidth: 640)
            .background(.ultraThinMaterial, in: Capsule())
            .contentShape(Capsule())   // 937 点按形只限胶囊本体，不含下方 96 留白（原在 padding 后挂、点按区压到底栏）
            .padding(.horizontal, 16).padding(.bottom, 96)
            .transition(.opacity)
    }

    /// 798 GlassSegmented onSelect 钩子：原 segment790 切换前逻辑原样
    /// （收键盘/预置根标记/visited/savedMode），mode 本体由组件赋值
    private func select798(_ m: ReadingMode790) {
        // 791 切态收键盘：隐藏态（opacity 0）搜索框的键盘不会自己收，切换前先 resign
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        // 791 首次切到对面先置根标记：对面主页挂载 onAppear 前胶囊不消失再闪回；
        // 已访问过的保活栈按其真实根状态（子页不显）不预置
        if m == .ebook {
            if !visitedEbook {
                ReadingRoot790.shared.ebookAtRoot = true
                ReadingRoot790.shared.ebookScroll797 = 0   // 818 首次切到主页在顶部，不吃残留偏移
            }
            visitedEbook = true
        } else {
            if !visitedComic {
                ReadingRoot790.shared.comicAtRoot = true
                ReadingRoot790.shared.comicScroll797 = 0   // 818 同电子书
            }
            visitedComic = true
        }
        // 818 已访问保活态不重置：其主页滚动位置还在，偏移与胶囊保持一致
        savedMode790 = m.rawValue
    }
}

// MARK: - 漫画内搜索（790：底栏搜索按当前态，漫画态只搜漫画，不进全局搜索）

struct ComicSearch790: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var focused: Bool

    private var results: [Book] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let base = library.books
        guard !q.isEmpty else { return base }
        // 795 与电子书搜索同折叠口径（YUEZhFold 简繁/全半角/标点空格不敏感），
        // 繁体漫画名搜简体能中；只改匹配，不改显示文字
        return base.filter { YUEZhFold.contains([$0.title, $0.author ?? ""], query: q) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    searchField790
                    if results.isEmpty {
                        Text(query.isEmpty ? "书架里还没有漫画" : "没有找到「\(query)」")
                            .font(.system(size: 15))
                            .foregroundStyle(Ink.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 60)
                    } else {
                        Text(query.isEmpty ? "全部漫画 · \(results.count)" : "找到 \(results.count) 部")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Ink.ink)
                        // 791 iPad 不三列撑满（封面过大）：自适应列封顶 150，手机仍约三列
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 150), spacing: 16, alignment: .top)],
                                  alignment: .leading, spacing: 20) {
                            ForEach(results) { b in
                                NavigationLink { BookDetailView(bookID: b.id) } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Cover(book: b, radius: 12)
                                        Text(b.title)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(Ink.ink)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        if let a = b.author, !a.isEmpty {
                                            Text(a)
                                                .font(.system(size: 12))
                                                .foregroundStyle(Ink.muted)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 64)
                .padding(.bottom, 40)
                .frame(maxWidth: Device.isPad ? 1120 : .infinity)   // 921 iPad 漫画搜索内容封顶居中，搜索框不再拉满整屏（网格已 adaptive 多列）
                .frame(maxWidth: .infinity)
            }
            .background(MangaPaperBackground())
            .scrollDismissesKeyboard(.interactively)   // 801 滚动收键盘
            .tapBlankDismissKeyboard801()   // 801 点空白收键盘
            .overlay(alignment: .top) {
                HStack {
                    // 791 顶钮规格与漫画各页统一：MangaTopCircle580（40白圆/1.2描边/硬影）+顶距6左16
                    Button { dismiss() } label: {
                        MangaTopCircle580 { MangaTopBack580() }
                    }
                    .buttonStyle(.plain)
                    .hit44(2)
                    .accessibilityLabel("返回")
                    Spacer()
                    Text("搜索漫画")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Ink.ink)
                    Spacer()
                    Color.clear.frame(width: 40, height: 40)
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
            }
            .toolbar(.hidden, for: .navigationBar)
            .searchSwipeBackCover813 { dismiss() }   // 813 原只有返回钮，补右滑跟手退出
            // 791 详情作者死钮修：本搜索是独立 NavigationStack，原没注册作者/书籍
            // value 路由，详情页作者行（MYZPersonRoute）点了无响应；栈根单份注册同漫画主页
            .navigationDestination(for: MYZPersonRoute.self) { r in MYZPersonView(name: r.name) }
            .navigationDestination(for: MYZBookRoute.self) { r in BookDetailView(bookID: r.id) }
        }
        .preferredColorScheme(.light)
        .dynamicTypeSize(.large)   // 字号锁定
        .task {
            try? await Task.sleep(for: .seconds(0.35))
            focused = true
        }
    }

    private var searchField790: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Ink.muted)
            TextField("搜索漫画名 / 作者", text: $query).tint(.textSelection833)
                .font(.system(size: 15))
                .foregroundStyle(Ink.ink)
                .focused($focused)
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Ink.muted)
                }
                .buttonStyle(.plain)
                .hit44(12)   // 818 清除钮命中区扩至约 44（视觉不变，同电子书搜索）
                .accessibilityLabel("清空")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(Color.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
