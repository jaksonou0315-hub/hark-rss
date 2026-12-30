import SwiftUI
import UIKit

// 1.23.790 阅读频道：电子书 / 漫画共用一个入口，顶部胶囊切换（照预览图）。
// 只共用入口和顶部切换：两边页面、书架、收藏、搜索、阅读器、数据全分开，不合并。
// 两频道原样挂载（YUEEbookChannel / MYZComicChannel 一行功能不动），
// 首次切到才挂载、之后保活，切回来各自导航栈/滚动位置不丢。
// 底栏搜索按当前态：电子书态走电子书内搜索（752），漫画态走漫画内搜索（940，只搜漫画；978 删790死分叉）。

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
    /// 994 iPad 竖屏：顶部胶囊文字/尺寸适配（200×44字16→248×52字18），
    /// 手机与 iPad 横屏保持原值。整窗判向，分屏窄窗 regular 仍按整窗。
    private var padPortrait994: Bool {
        Device.isPad && hSize791 == .regular && Device.windowSize.height > Device.windowSize.width
    }

    private var scrollY797: CGFloat {
        mode == .ebook ? root790.ebookScroll797 : root790.comicScroll797
    }

    /// 992 频道不透明底：cover 是透明底（813 右滑露出下层影视主页），
    /// 垫当前态同款底整屏堵住影视主页海军蓝+右上角音乐/阅读/三点透出，
    /// 右滑时底随内容一起移走、下层照常露出；电子书暖纸同口径防缝。
    /// 996 漫画横竖屏顶部色块取消：分镜纸显式铺满安全区到屏顶，
    /// 胶囊直接浮在纸面上（同电子书/手机），不再留顶部色条。
    @ViewBuilder private var backdrop992: some View {
        if mode == .comic {
            MangaPaperBackground()
                .ignoresSafeArea()
                .overlay { Color.clear.contentShape(Rectangle()) }   // 纸面本身不吃点按，透明条点按不穿到下层主页按钮
        } else {
            Color(red: 0.965, green: 0.929, blue: 0.878)   // #F6EDE0 电子书暖纸
                .ignoresSafeArea()
        }
    }

    var body: some View {
        ZStack {
            backdrop992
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
            // 996 取消 795/994 iPad 漫画顶部预留条（横56/竖68）：预留条就是
            // 截图里胶囊所在的顶部色块，内容下移后与分镜纸断成两截。
            // 漫画主页顶栏只有左返回/右三点、中间空，iPad 横竖屏胶囊
            // （200×44/竖248×52）居中悬浮不压钮，同电子书977/手机口径；
            // 滚动时胶囊随797上移、主页797纸色衬底护顶，内容不钻胶囊下。
        }
        .overlay(alignment: .top) {
            if capsuleVisible {
                // 798 胶囊换 StudyChrome GlassSegmented 200×44（原 196×40 白半透明底）；
                // 切换前逻辑走 onSelect 钩子，mode 由组件 snappy 0.28 赋值，
                // 页面树仍同帧整页互换不动画（797 无重影不回退）
                GlassSegmented(items: [(.ebook, "电子书"), (.comic, "漫画")],
                               selection: $mode,
                               onSelect: { m in select798(m) },
                               width994: padPortrait994 ? 248 : 200,
                               height994: padPortrait994 ? 52 : StudyMetrics.buttonSize,
                               font994: padPortrait994 ? 18 : 16)
                    .padding(.top, StudyMetrics.topBarTop)   // 977 电子书无侧栏，胶囊居中同手机
                    .offset(x: 0,
                            y: -min(scrollY797, padPortrait994 ? 68 : 60))   // 994 竖屏出屏距顶8+高52=60，cap68   // 797 随滚动同速上移出屏（798 高44+顶8=52 出屏，cap 56→60）
                    .allowsHitTesting(scrollY797 < (padPortrait994 ? 30 : 26))   // 798 停触摸阈值随出屏距 48→52 同比 24→26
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
            ReadingImportSheet(kind969: mode == .comic ? .comic : .ebook).dynamicTypeSize(.large)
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
        .toolbar(Device.isPad && hSize791 == .regular ? .hidden : .automatic, for: .tabBar)   // 979 根栏让位由频道内 846 壳登记；983 手机横屏不藏系统栏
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
