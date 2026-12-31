import SwiftUI
import UniformTypeIdentifiers

/// 446 阅读设置 / 目录 popover 按窗口封顶：原 minWidth 360/380、idealWidth 400/420
/// 在 375 以下溢出、393 也贴边，设置高 620 在小屏近乎满屏。改为
/// min(原宽, 窗口宽-24)、minHeight 按窗高封顶（设置 / 目录内容本身可滚动）；
/// iPad 窗口够宽时数值与原来完全一致，观感不变。窄屏时 popover 在 iPhone 上
/// 适配成底部 sheet，maxWidth 放到窗口宽，内容仍铺满 sheet、不留边。
/// TXT / EPUB / PDF 三个阅读器共用（EPUB、PDF 在 Reader/ 下同模块引用）。
extension View {
    /// idealWidth 传原 idealWidth（原 minWidth 恒为 idealWidth-40），minHeight 传原 minHeight
    @MainActor
    func yueReaderPopover446(idealWidth: CGFloat, minHeight: CGFloat) -> some View {
        let win = Device.windowSize
        let capW = max(240, min(idealWidth, win.width - 24))
        let minW = max(240, min(idealWidth - 40, win.width - 24))
        let capMinH = min(minHeight, max(280, win.height * 0.7))
        return frame(minWidth: minW, idealWidth: capW,
                     maxWidth: win.width > 600 ? capW : max(win.width, capW),
                     minHeight: capMinH)
    }
}

/// 990 滚动位置跟踪盒：段落 frame（内容坐标）/偏移只存引用类型，
/// 滚动中逐帧更新不触发 SwiftUI 重渲染；屏顶段与段内比例由此算（M10）
private final class YUEScrollTrack990 {
    var frames: [Int: CGRect] = [:]     // 段号 -> 在 LazyVStack 内容坐标里的 frame
    var offsetY: CGFloat = 0            // 已滚距离（contentOffset.y + insets.top）
    var contentH: CGFloat = 0
    var viewportH: CGFloat = 0
    var lastSavedRatio: Double = -1
    var lastSaveAt = Date.distantPast
}

/// 990 滚动跳转命令：换章回顶 / 跳段（顶对齐或居中）统一走一条通道，
/// 工具栏/滑杆/目录/听书/键盘/底部按钮全经 go() 或 jumpScroll851 发令（H8）
private enum YUEScrollCmd990 {
    case top
    case para(Int, anchorTop: Bool, fraction: Double)   // fraction>0：落到段内该比例处（超长段恢复，M10）
}

/// 990 onScrollGeometryChange 采样值（Equatable 变化才回调）
private struct YUEScrollGeo990: Equatable {
    var offsetY: CGFloat
    var contentH: CGFloat
    var viewportH: CGFloat
}

/// 990 长章异步分页完成后的落页目标（M12：分页未完时先记下，完了一次落位）
private enum YUEPendingPage990 {
    case last
    case anchor(String)
    case ratio(Double)
    case snippet(String)
}

/// 卷页/翻页高亮缓存盒：AttributedString 按页+高亮版本缓存（引用类型，
/// body 重渲染不逐次重扫高亮；卷页同页三层共用一份）
private final class YUEHighlightCache999 {
    var store: [String: AttributedString] = [:]
}

// 页面 3：阅读器 —— 点屏幕中间呼出/隐藏工具栏；左右翻页或上下滚动
// 页面 4：阅读设置（底部弹层）—— 字号、行距、字体、主题、翻页方式、亮度
// 页面 5：目录（侧边弹层）
// 页面 6：听书（Narrator.swift）—— 逐句高亮，自动翻页，读完自动进下一章
struct YUEReaderView: View {
    @EnvironmentObject var library: YUELibrary
    @EnvironmentObject var stats: YUEReadingStats
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let book: YUEBook
    /// 阅读计时：前台打开阅读器或正在听书时，每 15 秒记一次
    private let tick = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    @AppStorage("fontSize") private var fontSize: Double = 19
    @AppStorage("lineSpacing") private var lineSpacing: Double = 10
    @AppStorage("theme") private var theme: YUEReaderTheme = .paper
    @AppStorage("mode") private var mode: YUEReadMode = .page
    @AppStorage("font") private var font: YUEReaderFont = .serif
    @AppStorage("conversion") private var conversion: YUEConversionMode = .none     // 繁简转换（合并书斋）
    @AppStorage("customFontName") private var customFontName = ""                // 自定义字体（合并书斋）
    @AppStorage("letterSpacing") private var letterSpacing: YUELetterSpacing = .standard  // 字间距（2026-12-13）
    @AppStorage("pageMargin") private var pageMargin: YUEPageMargin = .standard          // 左右边距（2026-12-13）
    @AppStorage("listenFollowStyle") private var followStyle: YUEFollowStyle = .background // 听书当前句高亮样式

    @State private var chapter = 0
    /// 当前章显示用正文（已做繁简转换，与分页、听书、书签共用）
    @State private var chapterText = ""
    @State private var selecting: YUEPassageSelection?
    @State private var showNotes = false
    @State private var showSearch = false
    @State private var page = 0
    @State private var pages: [String] = [""]
    @State private var chrome = false
    @State private var showSettings = false
    @State private var showTOC = false
    @State private var area: CGSize = .zero
    @State private var scrollTarget: Double = 0
    @State private var visiblePara851 = 0        // 851 滚动模式当前可见段（书签/听书起点/进度用真实位置）
    @State private var jumpPara851: Int? = nil   // 851 滚动模式跳转目标段
    @State private var jumpToken851 = 0
    @State private var flashPara851: Int? = nil  // 851 跳转落点闪烁高亮
    @State private var showListen = false
    // 937 阅读器全修：段落缓存 / 滑杆防抖 / 打开不顶最近 / 跳章不假读完 / 挂机计时
    @State private var paragraphs937: [String] = []
    @State private var sliderChapter937: Double? = nil
    @State private var repaginateTask937: Task<Void, Never>?
    @State private var didRestore937 = false
    @State private var restoredChapter937 = -1
    @State private var restoredOffset937: Double = 0
    @State private var restoredPage937 = -1
    @State private var moved937 = false
    @State private var suppressFinished937 = false
    @State private var jumpAt937 = Date.distantPast   // 937 跳章落点布局事件不算真读，0.8 秒后才认翻页/滚动
    @State private var lastActive937 = Date.now
    @State private var lastListenSync519 = Date.distantPast   // 519 听书进度同步节流
    // 990 TXT 翻页全修：章界滑动/模式保位/滚动回顶/恢复抑制/屏顶段/长章分页
    @State private var scrollPos990 = ScrollPosition()
    @State private var track990 = YUEScrollTrack990()
    @State private var visibleParas990: Set<Int> = []        // 当前物化的段（屏顶段候选集）
    @State private var scrollMounted990 = false
    @State private var pendingScrollCmd990: YUEScrollCmd990? = nil   // 滚动视图未挂载时先记，onAppear 消费
    @State private var scrollSettling990 = true              // 恢复/跳转落位中：抑制进度写（H9），默认真防首屏段抢写
    @State private var settleToken990 = 0
    @State private var saveAfterSettle990 = false            // 跳转落位后补写一次真进度
    @State private var userScrolling990 = false              // 只有用户真滚才逐段写进度
    @State private var scrollRatio990: Double = 0            // 屏顶段+段内比例 / 总段数（M10）
    @State private var lastLongPress990 = Date.distantPast   // M17 长按松手不顺带翻页/呼菜单
    @State private var lastEdgeCross990 = Date.distantPast   // H6 章界滑动防连跳
    @State private var dragStartPage990: Int? = nil          // H6 手势起始页：章内滑到边界不顺带跨章
    @State private var paginating990 = false                 // M12 长章分片分页中
    @State private var paginateToken990 = 0
    @State private var paginateTask990: Task<Void, Never>?
    @State private var pendingPage990: YUEPendingPage990? = nil
    @State private var truncated990 = false                  // M12 分页截断明说，不静默丢后文
    // 999 Page Curl：卷页进度/方向/动画中（图层变换，不重排版）
    @State private var curlProgress999: CGFloat = 0
    @State private var curlDir999 = 0          // 1 下一页卷走，-1 上一页卷入，0 静止
    @State private var curlBusy999 = false
    @State private var curlGen999 = 0          // 完成回调代次：取消/跳转递增，旧回调作废
    @State private var curlCommit999 = false   // 完成回调内部提交标记：绕 next/prev 卷页拦截
    @GestureState private var curlDragActive999 = false   // 拖卷手势存活标记（取消复位用）
    @State private var highlightCache999 = YUEHighlightCache999()
    @FocusState private var focused: Bool
    @StateObject private var narrator = YUENarrator()

    // MARK: iPad 版式
    /// 横屏且足够宽（iPad 横屏、台前调度大窗口）时左右双页
    private var spread: Bool { mode == .page && area.width >= 700 && area.width > area.height * 1.1 }
    /// 左右边距：设置里的窄/标准/宽（14/20/28pt）；iPad 竖屏把行宽限制在约 680pt，避免一行太长
    private var hInset: CGFloat { spread ? pageMargin.points + 28 : max(pageMargin.points, (area.width - 680) / 2) }
    /// 字间距（点）：TextKit 分页与 SwiftUI 显示共用
    private var kern: CGFloat { letterSpacing.kern(CGFloat(fontSize)) }
    private let gutter: CGFloat = 56
    private var columnWidth: CGFloat {
        let w = area.width - hInset * 2
        return spread ? (w - gutter) / 2 : w
    }
    private var step: Int { spread ? 2 : 1 }
    /// 当前屏第一页（双页时取偶数页）
    private var basePage: Int { page - page % step }

    /// 937 空章节/越界防护：原 min(chapter, count-1) 在空书时下标 -1 直接崩
    private var current: YUEChapter {
        book.chapters.indices.contains(chapter) ? book.chapters[chapter]
            : (book.chapters.first ?? YUEChapter(id: 0, title: book.title, text: "", href: nil))
    }

    /// 阅读器内所有强调色跟随本书封面色（夜间自动提亮）
    private var accent: Color { Color.bookAccent(book, dark: theme.isDark) }

    // 958 内联 Binding 抽显式类型计算属性（减 body 类型推断负担，逻辑不变）
    private var pageTabBinding958: Binding<Int> {
        Binding<Int>(get: { page / step }, set: { page = $0 * step })
    }

    // 958 内联 Binding 抽显式类型计算属性（减 body 类型推断负担，逻辑不变）
    private var chapterSliderBinding958: Binding<Double> {
        Binding<Double>(get: { sliderChapter937 ?? Double(chapter) }, set: { sliderChapter937 = $0 })
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                theme.bg.ignoresSafeArea()

                Group {
                    if mode == .scroll { scrollReader } else if mode == .curl { curlReader999 } else { pageReader }
                }
                .padding(.horizontal, hInset)
                .padding(.top, 44).padding(.bottom, 36)

                // 页眉页脚（常驻，很淡）
                VStack {
                    HStack {
                        Text(current.displayTitle491).font(.caption2).foregroundStyle(theme.fg.opacity(0.45))
                        Spacer()
                        if isBookmarked {
                            Image(systemName: "bookmark.fill").font(.system(size: 14))
                                .foregroundStyle(Color.accentColor.opacity(0.85))
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .padding(.top, 12)
                    Spacer()
                    HStack {
                        Text(Date.now, format: .dateTime.hour().minute())
                        Spacer()
                        Text(footerText)
                    }
                    .font(.caption2.monospacedDigit()).foregroundStyle(theme.fg.opacity(0.45))
                    .padding(.bottom, 8)
                }
                .padding(.horizontal, hInset)
                .opacity(chrome ? 0 : 1)

                // 937 空书明说+关闭可达；空章明说，不再一片空白以为卡死
                if book.chapters.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "book.closed").font(.system(size: 34)).foregroundStyle(theme.fg.opacity(0.5))
                        Text("这本书没有解析出章节，无法阅读。").font(.system(size: 14)).foregroundStyle(theme.fg.opacity(0.7))
                        Button("关闭") { narrator.stop(); dismiss() }.font(.system(size: 15, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if didRestore937 && chapterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("（本章暂无正文）").font(.system(size: 14)).foregroundStyle(theme.fg.opacity(0.5))
                        .frame(maxWidth: .infinity, maxHeight: .infinity).allowsHitTesting(false)
                }

                // 990 M12 分页截断明说（原 paginate 5000 页保险静默丢后文）；点按切滚动读完
                if truncated990 && mode != .scroll && !chrome {
                    VStack {
                        Spacer()
                        Button { mode = .scroll } label: {
                            Text("本章过长，翻页只显示前段 · 点此用滚动读完")
                                .font(.system(size: 13, weight: .medium))
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(theme.fg.opacity(0.12), in: Capsule())
                                .foregroundStyle(theme.fg)
                        }
                        .padding(.bottom, 44)
                    }
                }

                if chrome { chromeOverlay.transition(.opacity) }

                if narrator.isActive && !chrome {
                    VStack { Spacer(); YUEMiniPlayer(narrator: narrator, chapterTitle: current.displayTitle491) { showListen = true } }
                        .padding(.bottom, 28)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .onAppear {
                area = geo.size
                if !didRestore937 { didRestore937 = true; restore() }   // 937 重复 onAppear 不重置位置/进度
                focused = true
            }
            .onChange(of: geo.size) { _, s in area = s; scheduleRepaginate937() }   // 937 旋转/缩放防抖重分页
        }
        // iPad 外接键盘：← → 和空格翻页
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.rightArrow) { next(); return .handled }
        .onKeyPress(.leftArrow) { prev(); return .handled }
        .onKeyPress(.space) { next(); return .handled }
        // 更多快捷键：⌘B 书签，⌘T 目录，⌘L 听书，⌘+ / ⌘- 字号，Esc 关闭工具栏
        .background {
            Group {
                Button("") { toggleBookmark() }.keyboardShortcut("b")
                Button("") { showTOC = true; chrome = true }.keyboardShortcut("t")
                Button("") { startListening() }.keyboardShortcut("l")
                Button("") { showSearch = true }.keyboardShortcut("f")
                Button("") { fontSize = min(30, fontSize + 1) }.keyboardShortcut("+")
                Button("") { fontSize = max(14, fontSize - 1) }.keyboardShortcut("-")
                Button("") { chrome = false }.keyboardShortcut(.escape, modifiers: [])
            }
            .opacity(0).allowsHitTesting(false)
        }
        .statusBarHidden(!chrome)
        .tint(accent)
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .animation(.easeOut(duration: 0.2), value: chrome)
        // 937 字号等滑杆防抖：拖动中不逐格全章重分页，停手约 0.28 秒再排一次
        .onChange(of: fontSize) { _, _ in scheduleRepaginate937() }
        .onChange(of: lineSpacing) { _, _ in scheduleRepaginate937() }
        .onChange(of: mode) { oldMode990, newMode990 in switchMode990(from: oldMode990, to: newMode990) }   // 990 H7 模式切换保位
        .onChange(of: chrome) { _, on999 in if on999 { cancelCurl999() } }   // 工具栏呼出清卷状态，不带卷层进菜单
        .onChange(of: font) { _, _ in scheduleRepaginate937() }
        .onChange(of: conversion) { _, _ in scheduleRepaginate937() }
        .onChange(of: customFontName) { _, _ in if font == .custom { scheduleRepaginate937() } }
        .onChange(of: letterSpacing) { _, _ in scheduleRepaginate937() }
        .onChange(of: pageMargin) { _, _ in scheduleRepaginate937() }
        // 高亮与笔记、全文搜索（合并书斋）
        .sheet(item: $selecting) { sel in
            YUEPassageSelectSheet(selection: sel, book: book, theme: theme, font: font,
                               fontSize: fontSize, lineSpacing: lineSpacing, accent: accent)
                .dynamicTypeSize(.large)
        }
        .sheet(isPresented: $showNotes) {
            YUENotesSheet(book: book) { h in locate(chapter: h.chapter, snippet: h.text) }.dynamicTypeSize(.large)
        }
        .sheet(isPresented: $showSearch) {
            YUEBookSearchSheet(book: book) { hit in locate(chapter: hit.chapter, snippet: hit.anchor) }.dynamicTypeSize(.large)
        }
        .animation(.spring(duration: 0.25), value: isBookmarked)
        .sheet(isPresented: $showListen) {
            YUEListenView(narrator: narrator, book: book, chapterTitle: current.displayTitle491)
                .dynamicTypeSize(.large)
                .sheetSize623(.fixed)   // 623 固定62%可上拉large
        }
        .onChange(of: narrator.index) { _, _ in followNarrator(); syncListenProgress519() }
        .onReceive(tick) { _ in
            // 937 挂机不计时：前台且 3 分钟内有翻页/滚动/点按才记；听书播放中照记
            if narrator.isPlaying || (scenePhase == .active && Date.now.timeIntervalSince(lastActive937) < 180) {
                stats.add(seconds: 15)
            }
        }
        .onChange(of: page) { _, _ in
            // 937 手滑翻页（非跳章落点）到达末页算读完
            if suppressFinished937 && Date.now.timeIntervalSince(jumpAt937) > 0.8 { suppressFinished937 = false }
            checkFinished()
        }
        .onChange(of: narrator.index) { _, _ in
            if narrator.index + 1 >= narrator.sentences.count { checkFinished() }
        }
        .onChange(of: chapter) { _, _ in narrator.nowPlaying = (book.title, current.displayTitle491) } // 491 锁屏章节名同样清理
        .onChange(of: scenePhase) { _, phase990 in
            if phase990 != .active { save() }   // 990 切后台补存真位置（save 内有打开不顶最近守卫）
        }
        .onDisappear {
            cancelCurl999()   // 代次递增，卷页完成回调关页后不再提交翻页
            repaginateTask937?.cancel()
            paginateTask990?.cancel(); paginateToken990 += 1   // 990 M12 关阅读器停分片分页
            // 990 关阅读器补存（无障碍滚动/落位未完也落盘；没真动过不顶最近）
            if mode == .scroll, moved937 { save(forceOffset990: scrollRatio990) } else { save() }
            if narrator.isActive { library.update(book, chapter: chapter, offset: narrator.progress) }
            narrator.stop()   // 937 关阅读器必停听书（关闭钮处也先停，不等消失动画）
            ReadingStore.shared.touch()
        }
        .animation(.easeOut(duration: 0.25), value: narrator.isActive)
    }

    // MARK: 翻页模式：左 1/3 上一页，右 1/3 下一页，中间呼出菜单；也可左右滑

    private var pageReader: some View {
        TabView(selection: pageTabBinding958) {
            ForEach(0..<((pages.count + step - 1) / step), id: \.self) { i in
                Group {
                    if spread {
                        HStack(alignment: .top, spacing: gutter) {
                            pageText(i * 2)
                            if i * 2 + 1 < pages.count { pageText(i * 2 + 1) } else { Color.clear }
                        }
                        .overlay(Rectangle().fill(theme.fg.opacity(0.06)).frame(width: 1))   // 书脊
                    } else {
                        pageText(i)
                    }
                }
                .tag(i)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .simultaneousGesture(
            SpatialTapGesture().onEnded { t in
                // 990 M17 长按选字松手顺带触发点按：长按后 0.6 秒内的点按不翻页不呼菜单
                guard Date.now.timeIntervalSince(lastLongPress990) > 0.6 else { return }
                lastActive937 = .now
                if chrome { chrome = false; return }
                // 990 M9 点按坐标在内容区（已扣左右边距）内，分区按实际内容宽三等分，
                // 原按整屏宽算：左区偏大、右区被边距吃掉一块
                let w = max(area.width - hInset * 2, 1)
                if t.location.x < w / 3 { prev() }
                else if t.location.x > w * 2 / 3 { next() }
                else { chrome = true }
            }
        )
        // 990 H6 章界左右滑跨章：TabView 只在本章页间滑，末页左滑/首页右滑原地弹回。
        // 并行拖动手势只认章界方向的大位移横滑（章内滑动仍归 TabView），跨章后冷却防连跳
        .simultaneousGesture(
            DragGesture(minimumDistance: 28)
                .onChanged { _ in if dragStartPage990 == nil { dragStartPage990 = basePage } }
                .onEnded { v in
                    let startPage990 = dragStartPage990
                    dragStartPage990 = nil
                    guard selecting == nil, startPage990 == basePage,
                          Date.now.timeIntervalSince(lastLongPress990) > 0.6,
                          Date.now.timeIntervalSince(lastEdgeCross990) > 0.7,
                          abs(v.translation.width) > 56,
                          abs(v.translation.width) > abs(v.translation.height) * 1.6 else { return }
                    if v.translation.width < 0, basePage + step >= pages.count,
                       chapter + 1 < book.chapters.count {
                        lastEdgeCross990 = .now; next()
                    } else if v.translation.width > 0, basePage == 0, chapter > 0 {
                        lastEdgeCross990 = .now; prev()
                    }
                }
        )
        // 长按页面：弹出选择面板，选中文字后「高亮」或「笔记」
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.45).onEnded { _ in beginSelection() }
        )
        .onChange(of: page) { _, _ in save() }
    }

    /// 按页+高亮版本缓存：高亮集/跟读句/样式任一变版本即变，不串旧高亮；
    /// 页文 count+hash 入键，重分页同页号换文不命中旧缓存
    private func cachedHighlighted999(_ i: Int) -> AttributedString {
        let text999 = pages.indices.contains(i) ? pages[i] : ""
        var hasher999 = Hasher()
        for h999 in library.highlights[book.id] ?? [] where h999.chapter == chapter {
            hasher999.combine(h999.text); hasher999.combine(h999.colorHex)
        }
        let key999 = "\(chapter)|\(i)|\(text999.count)|\(text999.hashValue)|\(hasher999.finalize())|\(narrator.isActive ? narrator.current : "")|\(followStyle.rawValue)"
        if let hit999 = highlightCache999.store[key999] { return hit999 }
        let made999 = highlighted(text999)
        if highlightCache999.store.count > 64 { highlightCache999.store.removeAll() }
        highlightCache999.store[key999] = made999
        return made999
    }

    private func pageText(_ i: Int) -> some View {
        Text(cachedHighlighted999(i))
            .font(font.font(fontSize))
            .kerning(kern)
            .lineSpacing(lineSpacing)
            .foregroundStyle(theme.fg)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }


    // MARK: 999 Page Curl 卷页（iBooks 式）：拖动卷边跟手、背面透下一页、松手完成/回弹
    // 图层变换实现：下层=目标页，当前页平面部分裁剪，卷起部分镜像作纸背+渐变阴影；不重排版。
    /// 长章分页中已排末页不是章末：不启动跨章卷（下层章名卡卷完提交不了，
    /// 还会误清 suppressFinished）；章内下一页已排好照常卷，页脚显「分页中…」
    private var canCurlNext999: Bool {
        basePage + 1 < pages.count || (!paginating990 && chapter + 1 < book.chapters.count)
    }
    private var canCurlPrev999: Bool { basePage > 0 || chapter > 0 }

    /// 纸背层：镜像页贴折线右侧，宽随折线收放 min(p,1-p)·w（中点最宽半屏，
    /// 两端收至零，不铺满屏盖下层）；端点淡出。content 为被卷页本身
    /// （下一页方向=当前页，上一页方向=上一页，镜像区与折线匹配）
    private func curlBackLayer999<Content: View>(w: CGFloat, h: CGFloat, p: CGFloat,
                                                 foldX: CGFloat,
                                                 @ViewBuilder content: () -> Content) -> some View {
        let backW999 = w * min(p, 1 - p)
        let fade999 = min(1, min(p, 1 - p) * 4)
        return content().background(theme.bg)
            .scaleEffect(x: -1, y: 1)
            .frame(width: w, height: h, alignment: .topLeading)
            .mask(alignment: .leading) { Rectangle().frame(width: backW999) }
            .offset(x: foldX)
            .overlay(alignment: .leading) {
                LinearGradient(colors: [.black.opacity(0.28), .black.opacity(0.05), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: backW999).offset(x: foldX)
            }
            .opacity(fade999)
            .accessibilityHidden(true)   // 纸背是镜像装饰，VoiceOver 只读平面页
    }

    private var curlReader999: some View {
        GeometryReader { g in
            let w = max(g.size.width, 1), h = max(g.size.height, 1)
            let p = min(max(curlProgress999, 0), 1)
            ZStack(alignment: .topLeading) {
                theme.bg
                if curlDir999 == 0 {
                    pageText(basePage)
                } else if curlDir999 > 0 {
                    // 下层：下一页（章界时下一章未分页，先显章名页，卷完落真页）
                    Group {
                        if basePage + 1 < pages.count { pageText(basePage + 1) } else { curlChapterCard999(chapter + 1) }
                    }
                    .accessibilityHidden(true)   // 下层未提交，VoiceOver 不提前读下一页
                    // 当前页未卷起的平面部分
                    pageText(basePage).background(theme.bg)
                        .mask(alignment: .leading) { Rectangle().frame(width: w * (1 - p)) }
                    // 纸背：当前页镜像，折线在 w(1-p)，宽按折线收放
                    curlBackLayer999(w: w, h: h, p: p, foldX: w * (1 - p)) { pageText(basePage) }
                    // 折线阴影落到下层页
                    LinearGradient(colors: [.black.opacity(0.22), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 26).offset(x: w * (1 - p))
                        .accessibilityHidden(true)
                } else {
                    // 上一页卷入：下层当前页，卷入页平面部分在左，纸背贴折线右侧
                    pageText(basePage).accessibilityHidden(true)
                    Group {
                        if basePage > 0 { pageText(basePage - 1) } else { curlChapterCard999(chapter - 1) }
                    }
                    .background(theme.bg)
                    .mask(alignment: .leading) { Rectangle().frame(width: w * p) }
                    // 纸背为上一页镜像（原误用当前页镜像，与卷入页对不上）
                    curlBackLayer999(w: w, h: h, p: p, foldX: w * p) {
                        if basePage > 0 { pageText(basePage - 1) } else { curlChapterCard999(chapter - 1) }
                    }
                    LinearGradient(colors: [.clear, .black.opacity(0.22)], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 26).offset(x: w * p - 26)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: w, height: h)
            .clipped()
            .contentShape(Rectangle())
            .simultaneousGesture(
                SpatialTapGesture().onEnded { t in
                    guard Date.now.timeIntervalSince(lastLongPress990) > 0.6,
                          !curlBusy999, curlDir999 == 0 else { return }
                    lastActive937 = .now
                    if chrome { chrome = false; return }
                    if t.location.x < w / 3 { prev() }
                    else if t.location.x > w * 2 / 3 { next() }
                    else { chrome = true }
                }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 14)
                    .updating($curlDragActive999) { _, state999, _ in state999 = true }
                    .onChanged { v in
                        guard !chrome, !curlBusy999, selecting == nil,
                              abs(v.translation.width) > abs(v.translation.height) * 1.4 else { return }
                        if curlDir999 == 0 {
                            if v.translation.width < 0, canCurlNext999 { curlDir999 = 1 }
                            else if v.translation.width > 0, canCurlPrev999 { curlDir999 = -1 }
                            else { return }
                            lastActive937 = .now
                        }
                        let d = curlDir999 > 0 ? -v.translation.width : v.translation.width
                        curlProgress999 = min(max(d / w, 0), 1)
                    }
                    .onEnded { v in
                        guard curlDir999 != 0, !curlBusy999 else { return }
                        let predicted = curlDir999 > 0 ? -v.predictedEndTranslation.width : v.predictedEndTranslation.width
                        if curlProgress999 > 0.25 || predicted > w * 0.55 {
                            curlFinish999(commit: true)
                        } else {
                            curlFinish999(commit: false)   // 回弹
                        }
                    }
            )
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.45).onEnded { _ in beginSelection() }
            )
            // 拖卷被系统取消（来电/手势抢占）无 onEnded：GestureState 复位后
            // 延迟确认仍无提交动画才回弹，正常松手已 busy/dir 归零不误触发
            .onChange(of: curlDragActive999) { _, active999 in
                guard !active999 else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(60))
                    if !curlDragActive999, curlDir999 != 0, !curlBusy999 {
                        curlFinish999(commit: false)
                    }
                }
            }
        }
        .onChange(of: page) { _, _ in save() }
    }

    private func curlChapterCard999(_ c: Int) -> some View {
        VStack {
            Spacer()
            Text(book.chapters.indices.contains(c) ? book.chapters[c].displayTitle491 : "")
                .font(font.font(fontSize + 4).weight(.semibold)).foregroundStyle(theme.fg.opacity(0.75))
                .multilineTextAlignment(.center).padding(.horizontal, 24)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 取消进行中卷页并作废完成回调（go/repaginate/switchMode/followNarrator/
    /// onDisappear/beginSelection/chrome 统一走这里）
    private func cancelCurl999() {
        curlGen999 += 1
        curlDir999 = 0; curlProgress999 = 0; curlBusy999 = false; curlCommit999 = false
    }

    /// 点按/键盘卷一页：动画走完再提交真翻页（章界/进度/读完口径全走原 next/prev 本体）
    private func curlTurn999(_ dir: Int) {
        guard !curlBusy999, curlDir999 == 0 else { return }
        guard dir > 0 ? canCurlNext999 : canCurlPrev999 else {
            // 真到书末再按下一页算读完尝试；分页中不启动跨章卷也不清标记
            if dir > 0, !paginating990 { suppressFinished937 = false; checkFinished() }
            return
        }
        curlDir999 = dir; curlProgress999 = 0
        curlFinish999(commit: true)
    }

    private func curlFinish999(commit: Bool) {
        guard curlDir999 != 0, !curlBusy999 else { return }
        curlBusy999 = true
        curlGen999 += 1
        let gen999 = curlGen999
        let dir = curlDir999
        withAnimation(.easeInOut(duration: commit ? 0.38 : 0.28)) {
            curlProgress999 = commit ? 1 : 0
        } completion: {
            guard gen999 == curlGen999 else { return }   // 已被取消/跳转作废，不提交、不动新状态
            if commit {
                // 提交瞬间先归零再翻页，避免新页还带着卷起图层闪一帧；
                // curlCommit999 标记让内部 next/prev 绕卷页拦截（不循环再卷）
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { curlDir999 = 0; curlProgress999 = 0 }
                curlCommit999 = true
                if dir > 0 { next() } else { prev() }
                curlCommit999 = false
            } else {
                curlDir999 = 0; curlProgress999 = 0
            }
            curlBusy999 = false
        }
    }

    /// 全书百分比与 EPUB 同口径：(章序+章内比例)/总章数，非真读完封顶 99%
    /// （原显章内比例，章末即 100% 与真实位置不符）；跳章落末页未真读完也封顶
    private func wholePercent999(chapterRatio: Double) -> Int {
        let n999 = max(book.chapters.count, 1)
        let r999 = min(max(chapterRatio, 0), 1)
        if chapter >= n999 - 1, r999 >= 0.999, !paginating990, !suppressFinished937 { return 100 }
        return min(99, Int(((Double(chapter) + r999) / Double(n999) * 100).rounded()))
    }

    private var footerText: String {
        guard mode != .scroll else {
            return "\(chapter + 1) / \(book.chapters.count) 章 · \(wholePercent999(chapterRatio: scrollRatio990))%"
        }
        let last = min(basePage + step, pages.count)
        let pct = wholePercent999(chapterRatio: Double(last) / Double(max(pages.count, 1)))
        let range = spread && basePage + 1 < pages.count ? "\(basePage + 1)–\(basePage + 2)" : "\(basePage + 1)"
        // 990 M12 长章分片分页中页数还会长，明说不装总数已定
        if paginating990 { return "第 \(range) / \(pages.count)+ 页 · 分页中… · \(pct)%" }
        return "第 \(range) / \(pages.count) 页 · \(pct)%"
    }

    // MARK: 滚动模式：一章一屏连续滚动，到底可进下一章

    private var scrollReader: some View {
        ScrollView(showsIndicators: false) {
            // 937 H1 整章懒加载：原 VStack 一次建全部段落 Text，长章打开即卡
            LazyVStack(alignment: .leading, spacing: 18) {
                Text(current.displayTitle491).font(font.font(fontSize + 6).weight(.semibold))
                    .foregroundStyle(theme.fg).padding(.bottom, 8).id(-1)   // 990 标题 id 与段号同为 Int，ScrollPosition 按 id 跳转才认
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { i, para in
                    Text(highlighted("\u{3000}\u{3000}" + para))
                        .font(font.font(fontSize)).kerning(kern).lineSpacing(lineSpacing)
                        .foregroundStyle(theme.fg)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(flashPara851 == i ? Color.accentColor.opacity(0.22) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .id(i)
                        // 990 M10 段 frame（内容坐标）存跟踪盒，屏顶段/段内比例据此算；
                        // 内容坐标滚动中不变，只在布局时回调，不逐帧重渲染
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("yueScrollContent990")) } action: { f in
                            if let old = track990.frames[i], abs(old.minY - f.minY) < 1, abs(old.height - f.height) < 1 { return }
                            track990.frames[i] = f
                        }
                        .onLongPressGesture(minimumDuration: 0.45) {
                            lastLongPress990 = .now   // 990 M17 松手不顺带呼菜单
                            selecting = YUEPassageSelection(chapter: chapter, chapterTitle: current.displayTitle491,
                                                         text: "\u{3000}\u{3000}" + para)
                        }
                        .onAppear { if !visibleParas990.contains(i) { visibleParas990.insert(i) } }
                        .onDisappear { if visibleParas990.contains(i) { visibleParas990.remove(i) } }
                }
                if chapter + 1 < book.chapters.count {
                    // 990 H8 回顶由 go() 统一发令（原只有这个按钮自己 scrollTo，
                    // 工具栏/滑杆/目录/听书/键盘换章都停在旧偏移）
                    Button { go(to: chapter + 1, page: 0) } label: {
                        Text("下一章 · \(book.chapters[chapter + 1].displayTitle491)")
                    }
                    .buttonStyle(YUECapsuleButtonStyle(fill: .clear, foreground: theme.fg, width: .fill,
                                                       stroke: theme.fg.opacity(0.25)))
                    .padding(.vertical, 24)
                } else {
                    Text("— 全书完 —").font(.footnote).foregroundStyle(theme.fg.opacity(0.5))
                        .onAppear {
                            // 937 滑杆/目录跳末章、打开即停在末章底部都不假读完；
                            // 990 恢复/跳转落位中（scrollSettling990）也不算
                            if !scrollSettling990, !suppressFinished937,
                               (moved937 || chapter != restoredChapter937) {
                                stats.markFinished(book)
                            }
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 32)
                }
            }
            .scrollTargetLayout()   // 990 ScrollPosition.scrollTo(id:) 靠它认段 id
            .coordinateSpace(.named("yueScrollContent990"))
        }
        .scrollPosition($scrollPos990)
        .onTapGesture {
            // 990 M17 长按选字松手不顺带呼出/隐藏工具栏
            guard Date.now.timeIntervalSince(lastLongPress990) > 0.6 else { return }
            lastActive937 = .now; chrome.toggle()
        }
        .onAppear {
            scrollMounted990 = true
            // 990 H9 恢复落位：先抑制进度写再滚（原首屏段 onAppear 抢先把进度写回章首）；
            // scrollTarget=1 钳到末段（原 i=段数 无此 id，scrollTo 无效停章首再写 0）
            if let cmd = pendingScrollCmd990 {
                pendingScrollCmd990 = nil
                performScrollCmd990(cmd)
            } else {
                let count990 = max(paragraphs.count, 1)
                let pos990 = min(max(scrollTarget, 0), 1) * Double(count990)
                let i = min(Int(pos990), count990 - 1)
                if i > 0 || pos990 > 0.02 {
                    performScrollCmd990(.para(i, anchorTop: true, fraction: pos990 - Double(i)))
                } else {
                    endSettling990(after: 0.3)
                }
            }
        }
        .onDisappear { scrollMounted990 = false }
        // 990 只有用户真滚（拖动/惯性）才算移动；程序落位是 animating/idle，不写进度（H9）
        .onScrollPhaseChange { _, newPhase990 in
            let wasUser990 = userScrolling990
            userScrolling990 = newPhase990 == .interacting || newPhase990 == .tracking
                || newPhase990 == .decelerating
            if userScrolling990 {
                scrollSettling990 = false; settleToken990 += 1; saveAfterSettle990 = false
                moved937 = true; lastActive937 = .now
                if Date.now.timeIntervalSince(jumpAt937) > 0.8 { suppressFinished937 = false }
            } else if wasUser990 && newPhase990 == .idle {
                saveScroll990(force: true)   // 990 M10 停稳补写屏顶段精确位置
            }
        }
        // 990 M10 屏顶段跟踪：偏移逐帧进跟踪盒，屏顶段变化才更新状态/写进度（节流）
        .onScrollGeometryChange(for: YUEScrollGeo990.self) { g in
            YUEScrollGeo990(offsetY: g.contentOffset.y + g.contentInsets.top,
                            contentH: g.contentSize.height, viewportH: g.containerSize.height)
        } action: { _, geo990 in
            track990.offsetY = geo990.offsetY
            track990.contentH = geo990.contentH
            track990.viewportH = geo990.viewportH
            updateScrollTop990()
        }
    }

    /// 990 发滚动命令：已挂载直接执行，未挂载（模式刚切/刚打开）记下等 onAppear 消费
    private func issueScrollCmd990(_ cmd: YUEScrollCmd990, saveAfter: Bool = false) {
        scrollSettling990 = true
        saveAfterSettle990 = saveAfter
        if scrollMounted990 { performScrollCmd990(cmd) } else { pendingScrollCmd990 = cmd }
    }

    private func performScrollCmd990(_ cmd: YUEScrollCmd990) {
        scrollSettling990 = true
        switch cmd {
        case .top:
            visiblePara851 = 0; scrollRatio990 = 0
            var t990 = Transaction(); t990.disablesAnimations = true
            withTransaction(t990) { scrollPos990.scrollTo(id: -1, anchor: .top) }
            endSettling990(after: 0.35)
        case .para(let i, let anchorTop, let fraction):
            guard paragraphs.indices.contains(i) else { endSettling990(after: 0.1); return }
            visiblePara851 = i
            scrollRatio990 = (Double(i) + fraction) / Double(max(paragraphs.count, 1))
            if anchorTop {
                var t990 = Transaction(); t990.disablesAnimations = true
                withTransaction(t990) { scrollPos990.scrollTo(id: i, anchor: .top) }
            } else {
                withAnimation(.easeInOut(duration: 0.35)) { scrollPos990.scrollTo(id: i, anchor: .center) }
            }
            if anchorTop, fraction > 0.03 {
                // 990 M10 超长段段内恢复：先落段首，等段物化量到高度再按比例下移
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(90))
                    guard scrollSettling990, visiblePara851 == i else { return }
                    if let f = track990.frames[i], f.height > 0 {
                        scrollPos990.scrollTo(y: track990.offsetY + (f.height + 18) * fraction)
                    }
                }
            }
            endSettling990(after: anchorTop ? 0.45 : 0.55)
        }
    }

    /// 990 落位结束解除抑制；跳转类落位后补写一次真进度（恢复/换章不写，防顶最近）
    private func endSettling990(after seconds: Double) {
        settleToken990 += 1
        let token990 = settleToken990
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard settleToken990 == token990, !userScrolling990 else { return }
            scrollSettling990 = false
            updateScrollTop990()
            if saveAfterSettle990 { saveAfterSettle990 = false; saveScroll990(force: true) }
        }
    }

    /// 990 M10 由偏移+段 frame 算屏顶段与段内比例（原记最后出现的段≈屏底，
    /// 恢复把屏底段顶到屏顶，前移一屏；超长单段原进度全程不动）
    private func updateScrollTop990() {
        guard mode == .scroll, !paragraphs.isEmpty else { return }
        let y990 = max(track990.offsetY, 0)
        var top990: Int? = nil
        for i in visibleParas990 {
            guard paragraphs.indices.contains(i), let f = track990.frames[i] else { continue }
            if f.minY <= y990 + 1, y990 < f.maxY + 18 { top990 = i; break }
        }
        let i = top990 ?? visibleParas990.filter { paragraphs.indices.contains($0) }.min() ?? visiblePara851
        guard paragraphs.indices.contains(i) else { return }
        var fraction990 = 0.0
        if let f = track990.frames[i], f.height > 0 {
            fraction990 = min(max((y990 - f.minY) / (f.height + 18), 0), 0.99)
        }
        let ratio990 = (Double(i) + fraction990) / Double(paragraphs.count)
        if i != visiblePara851 { visiblePara851 = i }
        if abs(ratio990 - scrollRatio990) > 0.0005 { scrollRatio990 = ratio990 }   // 逐帧回调不逐帧刷状态
        if userScrolling990 { saveScroll990(force: false) }
    }

    /// 990 滚动进度写盘（节流：比例变化够大或停稳强制）；落位抑制期不写（H9）
    private func saveScroll990(force: Bool) {
        guard mode == .scroll, !scrollSettling990 else { return }
        let ratio990 = min(max(scrollRatio990, 0), 1)
        // 937 打开不顶最近：没真动过且还在恢复处不写
        if !moved937, chapter == restoredChapter937, abs(ratio990 - restoredOffset937) < 0.02 { return }
        if !force {
            guard abs(ratio990 - track990.lastSavedRatio) >= 0.004
                    || Date.now.timeIntervalSince(track990.lastSaveAt) >= 1.5 else { return }
        }
        track990.lastSavedRatio = ratio990
        track990.lastSaveAt = .now
        moved937 = true
        library.update(book, chapter: chapter, offset: ratio990)
    }

    /// 937 H1 段落缓存：repaginate 时切一次存 paragraphs937，原计算属性每次访问都整章重切分
    /// （滚动每段 onAppear、书签、定位、跟读都反复切，长章越滚越卡）
    private var paragraphs: [String] { paragraphs937 }

    // MARK: 工具栏

    private var chromeOverlay: some View {
        VStack(spacing: 0) {
            // 仿 Apple 图书：左上圆形关闭按钮 + 居中书名，悬浮在正文上
            ZStack(alignment: .top) { // 968 按键钉死贴顶，不随书名高度浮动
                VStack(spacing: 2) {
                    Text(book.title).font(.system(.subheadline, design: .serif).weight(.semibold)).lineLimit(1).truncationMode(.tail) // 968 长书名截断不折行压正文
                    Text(current.displayTitle491).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 136)   // 968 右侧三钮占 16+3×34+2×8=134，100 时长书名截断尾巴钻到搜索钮玻璃下
                HStack {
                    Button { narrator.stop(); dismiss() } label: {   // 937 关阅读器先停听书
                        Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                            .frame(width: 34, height: 34)
                            .glass(in: Circle(), tint: Color(red: 1.0, green: 0.85, blue: 0.72).opacity(0.25), interactive: true)
                    }
                    .foregroundStyle(theme.isDark ? .primary : Color(red: 0.30, green: 0.20, blue: 0.12))
                    .accessibilityLabel("关闭")
                    .hit44(4)
                    Spacer()
                    // 全文搜索、笔记、书签（1.23.419 书签标识移到笔记旁，可点加/取消当前页书签）
                    circleButton("magnifyingglass") { showSearch = true }
                    circleButton("highlighter") { showNotes = true }
                    .accessibilityLabel("笔记")
                    circleButton(isBookmarked ? "bookmark.fill" : "bookmark", active: isBookmarked) { toggleBookmark() }
                        .accessibilityLabel(isBookmarked ? "取消书签" : "添加书签")
                }
            }
            .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
            .background(LinearGradient(stops: [.init(color: theme.bg, location: 0), .init(color: theme.bg, location: 0.88), .init(color: theme.bg.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom).ignoresSafeArea(edges: .top)) // 968 衬底上段实色护两行标题、末段才渐隐（原全程渐隐第二行章节名压正文）

            Spacer()

            VStack(spacing: 11) {
                HStack(spacing: 12) {
                    Button("上一章") { if chapter > 0 { go(to: chapter - 1, page: 0) } }
                        .disabled(chapter == 0).hit44(10)   // 663 上一章小字扩命中区
                    // 937 H5 章节滑杆防抖：拖动中只预览目标章，松手才跳（原逐格 go 全章重分页）
                    Slider(value: chapterSliderBinding958,
                        in: 0...Double(max(book.chapters.count - 1, 1)), step: 1,
                        onEditingChanged: { editing in
                            if !editing, let v = sliderChapter937 {
                                sliderChapter937 = nil
                                go(to: Int(v.rounded()), page: 0, viaJump937: true)
                            }
                        })
                        .tint(Color(red: 0.92, green: 0.58, blue: 0.36))
                        .disabled(book.chapters.count <= 1)
                    Button("下一章") { if chapter + 1 < book.chapters.count { go(to: chapter + 1, page: 0) } }
                        .disabled(chapter + 1 >= book.chapters.count).hit44(10)   // 663 下一章小字扩命中区
                }
                .font(.footnote)
                if let v = sliderChapter937, book.chapters.indices.contains(Int(v.rounded())) {
                    Text(book.chapters[Int(v.rounded())].displayTitle491)
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack {
                    bottomButton("book", "目录") { showTOC = true }
                        // iPad 弹出气泡，iPhone 自动变成底部弹层
                        .popover(isPresented: $showTOC, arrowEdge: .bottom) {
                            YUETOCSheet(book: book, current: chapter,
                                     go: { go(to: $0, page: 0, viaJump937: true) },
                                     open: { open($0) })
                                .dynamicTypeSize(.large)
                                .yueReaderPopover446(idealWidth: 400, minHeight: 520)
                                .sheetSize623(.fixed)   // 623 固定62%可上拉large
                        }
                    bottomButton(theme.isDark ? "sun.max" : "moon", theme.isDark ? "日间" : "夜间") {
                        theme = theme.isDark ? .paper : .night
                    }
                    bottomButton("headphones", "听书") { startListening() }
                    bottomButton(isBookmarked ? "bookmark.fill" : "bookmark", "书签") { toggleBookmark() }
                    bottomButton("slider.horizontal.3", "设置") { showSettings = true }
                        .popover(isPresented: $showSettings, arrowEdge: .bottom) {
                            YUEReaderSettings(fontSize: $fontSize, lineSpacing: $lineSpacing, theme: $theme, mode: $mode, font: $font, conversion: $conversion, accent: accent)
                                .tint(accent)
                                .dynamicTypeSize(.large)
                                .yueReaderPopover446(idealWidth: 420, minHeight: 560)
                                .sheetSize623(.fixed)   // 623 固定62%可上拉large
                                .presentationDragIndicator(.visible)
                        }
                }
            }
            .padding(.horizontal, 15).padding(.top, 11).padding(.bottom, 7)
            // 悬浮圆角面板（毛玻璃 + 投影），不再贴边
            .background { if !theme.isDark { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(red: 0.99, green: 0.95, blue: 0.89).opacity(0.55)) } }
            .glass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), tint: Color(red: 1.0, green: 0.85, blue: 0.72).opacity(0.22))
            .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
            .padding(.horizontal, 12).padding(.bottom, 8)
            .frame(maxWidth: 680)   // 978 阅读器底部工具条封顶680居中，手机不变
        }
    }

    private func bottomButton(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18))
                Text(title).font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
        }
        .foregroundStyle(theme.isDark ? accent : Color(red: 0.36, green: 0.24, blue: 0.14))
    }

    /// 左上关闭按钮同款圆形按钮（液态玻璃圆钮）；active 时蜜桃色（如已加书签）
    private func circleButton(_ icon: String, active: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .bold))
                .frame(width: 34, height: 34)
                .glass(in: Circle(), tint: Color(red: 1.0, green: 0.85, blue: 0.72).opacity(active ? 0.45 : 0.25), interactive: true)
        }
        .foregroundStyle(active ? Color(red: 0.92, green: 0.58, blue: 0.36)
                         : theme.isDark ? .primary : Color(red: 0.30, green: 0.20, blue: 0.12))
        .accessibilityLabel(IconA11y443.label(icon))
        .hit44(4)
    }

    // MARK: 高亮 / 搜索定位（合并书斋）

    private func beginSelection() {
        cancelCurl999()   // 长按选字清卷状态，选字面板不压卷层、回调不迟到提交
        lastLongPress990 = .now   // 990 M17 记长按时刻，松手点按守卫据此拦截
        guard mode != .scroll, !chrome else { return }
        var text = pages.indices.contains(basePage) ? pages[basePage] : ""
        if spread, pages.indices.contains(basePage + 1) { text += "\n" + pages[basePage + 1] }
        guard !text.isEmpty else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        selecting = YUEPassageSelection(chapter: chapter, chapterTitle: current.displayTitle491, text: text)
    }

    /// 跳到某章含有 snippet 的那一页（翻页）或那一段（滚动）
    /// 返回是否真定位到（937 搜索定位失败要明说，不静默停章首）
    @discardableResult
    private func locate(chapter c: Int, snippet: String) -> Bool {
        guard book.chapters.indices.contains(c) else { return false }   // 937 笔记/搜索章号越界防护
        go(to: c, page: 0, viaJump937: true)
        let firstLine = snippet.components(separatedBy: "\n").first ?? snippet
        let cleaned = firstLine.trimmingCharacters(in: CharacterSet(charactersIn: "\u{3000} \t"))
        // 937 笔记跳原文：长键跨页/繁简对不上时逐级缩短再找，原 12 字一击不中就停章首
        let keys937 = [12, 8, 5].map {
            YUEChineseConverter.convertPreservingLength(String(cleaned.prefix($0)), mode: conversion)
        } + [String(cleaned.prefix(8))]
        var found937 = false
        for key in keys937 where !key.isEmpty {
            if let i = pages.firstIndex(where: { $0.contains(key) }) { page = i; save(); found937 = true; break }
        }
        // 990 M12 长章分页未完且目标不在已排部分：记下片段，分页完成自动落页
        if !found937, paginating990, let key990 = keys937.first(where: { !$0.isEmpty }) {
            pendingPage990 = .snippet(key990)
        }
        for key in keys937 where !key.isEmpty {
            if let i = paragraphs.firstIndex(where: { $0.contains(key) }) {
                scrollTarget = Double(i) / Double(max(paragraphs.count, 1))
                jumpScroll851(to: i, flash: true)   // 851 滚动模式真跳到目标段并闪烁落点
                found937 = true
                break
            }
        }
        return found937
    }

    /// 851 滚动模式跳段（搜索/笔记/书签 flash=true，跟读 flash=false 只跟随）
    /// 990 改走统一命令通道：居中落位、落位期抑制进度写、落位后补写真进度（跟读不补写，听书同步管）
    private func jumpScroll851(to i: Int, flash: Bool) {
        jumpPara851 = i
        jumpToken851 += 1
        if mode == .scroll {
            issueScrollCmd990(.para(i, anchorTop: false, fraction: 0), saveAfter: flash)
        } else {
            visiblePara851 = i
            scrollTarget = Double(i) / Double(max(paragraphs.count, 1))
        }
        if flash {
            flashPara851 = i
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2.2))
                if flashPara851 == i { withAnimation { flashPara851 = nil } }
            }
        }
    }

    // MARK: 读完一本

    private func checkFinished() {
        // 937 滑杆/目录/笔记跳到末章不算读完，真翻到末页（next 清标记）才算
        // 990 M12 分页中页数未定，翻到已排末页不算读完
        guard !paginating990, !suppressFinished937, chapter == book.chapters.count - 1 else { return }
        // 937 打开即恢复到末页不算当场读完（手滑翻到末页 page 已离开恢复页，照常算）
        if !moved937 && chapter == restoredChapter937 && page == restoredPage937 { return }
        if mode != .scroll && basePage + step >= pages.count { stats.markFinished(book) }
    }

    // MARK: 书签

    private var currentPageText: String {
        if mode != .scroll { return pages.indices.contains(page) ? pages[page] : "" }
        let i = min(max(visiblePara851, 0), max(paragraphs.count - 1, 0))   // 851 真实可见段，不再章首
        return paragraphs.indices.contains(i) ? paragraphs[i] : (paragraphs.first ?? "")
    }

    private var isBookmarked: Bool {
        _ = library.bookmarks[book.id]          // 依赖书签变化刷新
        return library.bookmark(in: book, chapter: chapter, page: currentPageText) != nil
    }

    private func toggleBookmark() {
        let ratio851 = mode != .scroll
            ? Double(page) / Double(max(pages.count, 1))
            : scrollRatio990   // 990 M10 屏顶段+段内比例，不再段首粗比例
        library.toggleBookmark(in: book, chapter: chapter, chapterTitle: current.displayTitle491,
                               page: currentPageText, ratio851: ratio851)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// 打开书签：跳到该章，再找含有片段的那一页
    private func open(_ m: YUEBookmark) {
        guard book.chapters.indices.contains(m.chapter) else { return }   // 937 书签章号越界防护
        go(to: m.chapter, page: 0, viaJump937: true)
        if let i = pages.firstIndex(where: { $0.contains(m.snippet) }) { page = i; save() }
        else if paginating990 { pendingPage990 = .snippet(m.snippet) }   // 990 M12 分页完自动落页
        // 851 滚动模式：优先按存的比例落段，其次 snippet；真滚过去并闪烁
        // 990 比例钳到末段（原 ratio=1 时 i=段数越界直接不跳）
        let target851 = m.ratio851.map { min(Int($0 * Double(paragraphs.count)), max(paragraphs.count - 1, 0)) }
            ?? paragraphs.firstIndex(where: { $0.contains(m.snippet.prefix(10)) })
        if let i = target851, paragraphs.indices.contains(i) {
            scrollTarget = Double(i) / Double(max(paragraphs.count, 1))
            jumpScroll851(to: i, flash: true)
        }
    }

    // MARK: 听书

    private func startListening() {
        guard !chapterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }   // 937 空章不假听书
        moved937 = true
        lastActive937 = .now
        chrome = false
        narrator.nowPlaying = (book.title, current.displayTitle491) // 491 锁屏章节名同样清理
        narrator.onChapterEnd = {
            guard chapter + 1 < book.chapters.count else { return nil }
            go(to: chapter + 1, page: 0)
            return chapterText
        }
        narrator.onBookRestart = {           // 循环「全书」：读完最后一章回到第一章
            go(to: 0, page: 0)
            return chapterText
        }
        // 851 从当前阅读位置开始读（翻页=当前页首句，滚动=当前可见段首句；按句号定位不靠片段搜索）
        let prefix851 = mode != .scroll
            ? pages.prefix(max(page, 0)).joined(separator: "\n")
            : paragraphs.prefix(max(visiblePara851, 0)).joined(separator: "\n")
        narrator.start(text: chapterText, fromSentenceIndex851: YUENarrator.split(prefix851).count)
        // 519 切书开始收听立即写进度/lastRead，首页继续收听马上换这本，不等翻页
        lastListenSync519 = .now
        library.update(book, chapter: chapter, offset: narrator.progress)
        ReadingStore.shared.touch()
        showListen = true
    }

    /// 正在读的句子在页面里高亮
    private func highlighted(_ text: String) -> AttributedString {
        var a = AttributedString(text)
        // 用户高亮（合并书斋）：按原文在本页里匹配，跨页的高亮只在完整出现的页上显示
        // 937 同一句在本页出现多次全部上色（原 range(of:) 只染第一处）
        let ns937 = text as NSString
        for h in library.highlights[book.id] ?? [] where h.chapter == chapter && !h.text.isEmpty {
            var search937 = NSRange(location: 0, length: ns937.length)
            while search937.length > 0 {
                let found937 = ns937.range(of: h.text, options: [], range: search937)
                guard found937.location != NSNotFound else { break }
                if let r = Range(found937, in: a) { a[r].backgroundColor = Color(hex: h.colorHex, alpha: 0.45) }
                let next937 = found937.location + max(found937.length, 1)
                search937 = NSRange(location: next937, length: max(ns937.length - next937, 0))
            }
        }
        let s = narrator.current.replacingOccurrences(of: "\u{2029}", with: "")
        guard narrator.isActive, !s.isEmpty, let r = a.range(of: s) else { return a }
        // 跟读样式（听书声音面板里切换）：底色 / 下划线
        switch followStyle {
        case .background: a[r].backgroundColor = Color.accentColor.opacity(0.18)
        case .underline: a[r].underlineStyle = Text.LineStyle(pattern: .solid, color: Color.accentColor)
        }
        return a
    }

    /// 519 听书推进时同步进度（5 秒节流写盘）：继续收听的书/进度实时跟，不等翻页或关阅读器
    private func syncListenProgress519() {
        guard narrator.isActive, Date.now.timeIntervalSince(lastListenSync519) >= 5 else { return }
        lastListenSync519 = .now
        library.update(book, chapter: chapter, offset: narrator.progress)
    }

    /// 读到下一页时自动翻页
    private func followNarrator() {
        guard narrator.isActive else { return }
        let key = String(narrator.current.replacingOccurrences(of: "\u{2029}", with: "").prefix(8))
        guard !key.isEmpty else { return }
        if mode != .scroll {
            guard !(pages.indices.contains(page) && pages[page].contains(key)),
                  let i = pages.firstIndex(where: { $0.contains(key) }) else { return }
            cancelCurl999()   // 跟读真跳页才取消卷页（句内推进不打断用户拖卷），旧回调作废
            withAnimation { page = i }
        } else {
            // 851 滚动模式跟读：滚到当前句所在段（高亮由 highlighted() 按 followStyle 画）
            guard let i = paragraphs.firstIndex(where: { $0.contains(key) }), i != visiblePara851 else { return }
            jumpScroll851(to: i, flash: false)
        }
    }

    // MARK: 逻辑

    private func restore() {
        let p = library.progress(of: book)
        // 937 越界防护：空书/负章号/offset 超 1 都钳住；打开不写进度（原 update 把 lastRead 顶成现在，
        // 只是点开看看就顶掉「继续阅读」最近一本），真翻页/滚动后 save 才写
        chapter = book.chapters.isEmpty ? 0 : max(0, min(p.chapter, book.chapters.count - 1))
        let off937 = min(max(p.offset, 0), 1)
        scrollTarget = off937
        scrollRatio990 = off937
        restoredChapter937 = chapter
        restoredOffset937 = off937
        lastActive937 = .now
        scrollSettling990 = true   // 990 H9 恢复落位前先抑制，首屏段不抢写章首进度
        repaginate(keep: false)
        // 990 M12 长章分页未完：先按已排页落位，分页完成再按比例校正
        if paginating990 { pendingPage990 = .ratio(off937) }
        page = max(0, min(pages.count - 1, Int(off937 * Double(pages.count))))
        restoredPage937 = page
        let count990 = max(paragraphs.count, 1)
        visiblePara851 = min(Int(off937 * Double(count990)), count990 - 1)
    }

    /// 937 防抖重分页（字号滑杆/旋转等高频触发合并成一次）
    private func scheduleRepaginate937() {
        repaginateTask937?.cancel()
        repaginateTask937 = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            repaginate(keep: true)
        }
    }

    /// 990 H7 翻页↔滚动切换保位（原切换只 repaginate(keep:true)，
    /// 滚动→翻页停在旧 page、翻页→滚动停在旧 scrollTarget，常跳章首）
    private func switchMode990(from oldMode: YUEReadMode, to newMode: YUEReadMode) {
        guard oldMode != newMode, didRestore937 else { return }
        lastActive937 = .now
        cancelCurl999()   // 999 切方式取消进行中卷页并作废完成回调
        if oldMode != .scroll, newMode != .scroll { repaginate(keep: true); return }   // 999 平移↔卷页保位（iPad 双页/单页列宽变，重排保锚）
        if newMode == .scroll {
            // 翻页→滚动：当前页首片段所在段为锚，段内比例按页内位置估
            var para990 = min(Int(Double(page) / Double(max(pages.count, 1)) * Double(paragraphs.count)),
                              max(paragraphs.count - 1, 0))
            if pages.indices.contains(basePage) {
                let anchor990 = String(YUELibrary.snippet(pages[basePage]).prefix(12))
                if !anchor990.isEmpty,
                   let i = paragraphs.firstIndex(where: { $0.contains(anchor990) }) { para990 = i }
            }
            scrollTarget = Double(para990) / Double(max(paragraphs.count, 1))
            scrollRatio990 = scrollTarget
            issueScrollCmd990(.para(para990, anchorTop: true, fraction: 0))
        } else {
            // 滚动→翻页：屏顶段回写 page（段首片段找页，找不到按比例）
            let anchor990 = paragraphs.indices.contains(visiblePara851)
                ? String(paragraphs[visiblePara851].prefix(12)) : ""
            if paginating990 {
                pendingPage990 = anchor990.isEmpty ? .ratio(scrollRatio990) : .anchor(anchor990)
            } else if !anchor990.isEmpty,
                      let i = [anchor990, String(anchor990.prefix(8)), String(anchor990.prefix(5))]
                        .compactMap({ key990 in pages.firstIndex(where: { $0.contains(key990) }) }).first {
                var t990 = Transaction(); t990.disablesAnimations = true
                withTransaction(t990) { page = i }
            } else {
                var t990 = Transaction(); t990.disablesAnimations = true
                withTransaction(t990) {
                    page = max(0, min(pages.count - 1, Int(scrollRatio990 * Double(pages.count))))
                }
            }
        }
    }

    private func repaginate(keep: Bool) {
        cancelCurl999()   // 重排版页文已变，进行中卷页取消、完成回调作废
        paginateTask990?.cancel()
        paginateToken990 += 1
        let token990 = paginateToken990
        pendingPage990 = nil
        truncated990 = false
        // 990 不清段 frame/可见集：换章时同 id 段视图被复用、onAppear/onGeometryChange
        // 未必重发，清了屏顶段跟踪会瞎；旧 frame 在新布局回调时自然覆盖，越界段在算屏顶时过滤
        let ratio = pages.count > 1 ? Double(page) / Double(pages.count) : 0
        // 990 M11 分页尺寸=实际显示尺寸（原宽至少 200、高至少 300：
        // 小窗口/分屏时按大尺寸排、按小尺寸显示，末行被裁丢行）。
        // area 未就绪（首帧）才用兜底尺寸，geo 变化会再排一次
        let box = (area.width > 80 && area.height > 120)
            ? CGSize(width: max(columnWidth, 51), height: max(area.height - 80, 51))
            : CGSize(width: 340, height: 560)
        let anchor = keep && pages.indices.contains(page) ? String(YUELibrary.snippet(pages[page]).prefix(12)) : ""
        let text = YUEChineseConverter.convertPreservingLength(current.text, mode: conversion)
        chapterText = text
        // 937 H1 段落只在这里切一次缓存，滚动/定位/书签共用
        paragraphs937 = text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        // 990 M12 长章分片分页：整章同步 TextKit 会冻主线程，且 paginate 5000 页保险静默截断。
        // 按段切成约 1.2 万字一片，第一片同步出首屏，其余逐片让出主线程追加；
        // 每片远低于 5000 页上限，截断不再发生。普通章走原同步路径不变
        let chunks990 = chunkParagraphs990(paragraphs937)
        if chunks990.count <= 1 {
            paginating990 = false
            pages = paginate(text, size: box, font: font, fontSize: fontSize, lineSpacing: lineSpacing, kern: kern)
            finishPagination990(keep: keep, anchor: anchor, ratio: ratio)
            return
        }
        paginating990 = true
        pages = paginate(chunks990[0], size: box, font: font, fontSize: fontSize, lineSpacing: lineSpacing, kern: kern)
        page = 0
        let font990 = font, size990 = fontSize, spacing990 = lineSpacing, kern990 = kern
        paginateTask990 = Task { @MainActor in
            for chunk990 in chunks990.dropFirst() {
                try? await Task.sleep(for: .milliseconds(8))   // 让出一帧，滚动/点按不冻
                guard !Task.isCancelled, paginateToken990 == token990 else { return }
                pages += paginate(chunk990, size: box, font: font990, fontSize: size990,
                                  lineSpacing: spacing990, kern: kern990)
            }
            guard paginateToken990 == token990 else { return }
            paginating990 = false
            finishPagination990(keep: keep, anchor: anchor, ratio: ratio)
        }
    }

    /// 990 M12 按段分片（片界在段界，paginate 对每段加缩进的规则不变）
    private func chunkParagraphs990(_ paras: [String]) -> [String] {
        let total990 = paras.reduce(0) { $0 + $1.count }
        guard total990 > 24000 else { return [paras.joined(separator: "\n")] }
        // 超长单段先按句读切开（切口处下一片首行多一个缩进，换不冻/不截断）
        var units990: [String] = []
        for para990 in paras {
            var rest990 = para990[...]
            while rest990.count > 12000 {
                let cut990 = rest990.index(rest990.startIndex, offsetBy: 12000)
                let head990 = rest990[..<cut990]
                let break990 = head990.lastIndex(where: { "。！？；…".contains($0) })
                    .map { head990.index(after: $0) } ?? cut990
                units990.append(String(rest990[..<break990]))
                rest990 = rest990[break990...]
            }
            if !rest990.isEmpty { units990.append(String(rest990)) }
        }
        var chunks990: [String] = []
        var cur990: [String] = []
        var len990 = 0
        for para990 in units990 {
            cur990.append(para990); len990 += para990.count
            if len990 >= 12000 {
                chunks990.append(cur990.joined(separator: "\n")); cur990 = []; len990 = 0
            }
        }
        if !cur990.isEmpty { chunks990.append(cur990.joined(separator: "\n")) }
        return chunks990
    }

    /// 990 分页完成落页：pending 目标（末页/锚/比例/片段）优先，其次 keep 锚/比例；
    /// 并核对章尾是否真排到（截断明说，M12）
    private func finishPagination990(keep: Bool, anchor: String, ratio: Double) {
        if let tail990 = paragraphs937.last, tail990.count >= 6 {
            let tailKey990 = String(tail990.suffix(12))
            truncated990 = !pages.suffix(3).joined(separator: "\n").contains(tailKey990)
        }
        if let pending990 = pendingPage990 {
            pendingPage990 = nil
            switch pending990 {
            case .last: page = max(pages.count - 1, 0)
            case .anchor(let a990):
                page = [a990, String(a990.prefix(8)), String(a990.prefix(5))]
                    .compactMap { key990 in pages.firstIndex(where: { $0.contains(key990) }) }.first
                    ?? max(0, min(pages.count - 1, Int(ratio * Double(pages.count))))
            case .ratio(let r990):
                page = max(0, min(pages.count - 1, Int(r990 * Double(pages.count))))
                if chapter == restoredChapter937, !moved937 { restoredPage937 = page }
            case .snippet(let s990):
                if let i = [s990, String(s990.prefix(8)), String(s990.prefix(5))]
                    .compactMap({ key990 in pages.firstIndex(where: { $0.contains(key990) }) }).first { page = i }
            }
            if moved937 { save() }   // 恢复/切模式的自动落页不顶最近
            checkFinished()
            return
        }
        // 尽量停在同一段：先按页首片段找，找不到再按比例
        if keep, !anchor.isEmpty, let i = pages.firstIndex(where: { $0.contains(anchor) }) { page = i; return }
        page = keep ? max(0, min(pages.count - 1, Int(ratio * Double(pages.count)))) : 0
    }

    /// viaJump937：滑杆/目录/笔记/书签跳章（跳末章不算读完）；顺序翻章不带标记
    private func go(to c: Int, page p: Int, viaJump937: Bool = false) {
        guard !book.chapters.isEmpty else { return }
        cancelCurl999()   // 跳章取消卷页（卷页提交跨章走 next 本体时回调已在执行，代次递增无碍）
        chapter = max(0, min(c, book.chapters.count - 1))
        moved937 = true
        lastActive937 = .now
        suppressFinished937 = viaJump937 && chapter == book.chapters.count - 1
        if viaJump937 { jumpAt937 = .now }
        scrollTarget = p == -1 ? 1 : 0
        visiblePara851 = 0
        scrollRatio990 = p == -1 ? 1 : 0
        track990.lastSavedRatio = -1
        repaginate(keep: false)
        if p == -1 {
            // 990 上一章末尾：翻页落末页（长章分页完再落），滚动落末段
            if paginating990 { pendingPage990 = .last; page = max(pages.count - 1, 0) }
            else { page = max(pages.count - 1, 0) }
            visiblePara851 = max(paragraphs.count - 1, 0)
            if mode == .scroll {
                issueScrollCmd990(.para(visiblePara851, anchorTop: false, fraction: 0))
            }
        } else {
            page = 0
            // 990 H8 换章回顶部统一发令：工具栏/滑杆/目录/听书/键盘/底部按钮全走这里
            if mode == .scroll { issueScrollCmd990(.top) }
        }
        save(forceOffset990: p == -1 ? 0.99 : 0)
        // 937 顺序翻进只有一页的末章即读完（page 值可能没变，onChange 不会触发 checkFinished）
        if !viaJump937 { checkFinished() }
    }

    private func next() {
        // 卷页模式全拦截：动画中/拖卷中连按（键盘/点按）直接 return 不跳两页；
        // 空闲才启动卷页，完成回调带 curlCommit999 标记进来绕拦截走本体
        if mode == .curl, !curlCommit999 {
            if curlBusy999 || curlDir999 != 0 { return }
            curlTurn999(1); return
        }
        lastActive937 = .now
        if mode == .scroll {
            suppressFinished937 = false
            pendingPage990 = nil
            // 990 键盘/空格在滚动模式滚一屏（原改不可见的 page）；已到底则进下一章
            let maxY990 = max(track990.contentH - track990.viewportH, 0)
            if track990.contentH > 0, track990.offsetY >= maxY990 - 4 {
                if chapter + 1 < book.chapters.count { go(to: chapter + 1, page: 0) }
                else if !suppressFinished937 { stats.markFinished(book) }
            } else {
                moved937 = true
                scrollSettling990 = true
                withAnimation(.easeInOut(duration: 0.3)) {
                    scrollPos990.scrollTo(y: min(track990.offsetY + max(area.height - 140, 200), maxY990))
                }
                endSettling990(after: 0.4)
                saveAfterSettle990 = true
            }
            return
        }
        // 分页中已排末页不跨章、也不清 suppressFinished/pending（没真翻页）；
        // 确认真翻页/跨章/到书末后才清标记，跳章落末页不假读完
        if paginating990, basePage + step >= pages.count { return }
        suppressFinished937 = false   // 937 真往后翻页后到达末页算读完
        pendingPage990 = nil         // 990 用户手动翻页，取消分页完成自动落页
        if basePage + step < pages.count { withAnimation { page = basePage + step } }
        else if chapter + 1 < book.chapters.count { go(to: chapter + 1, page: 0) }
        else { checkFinished() }
    }

    private func prev() {
        if mode == .curl, !curlCommit999 {
            if curlBusy999 || curlDir999 != 0 { return }   // 动画/拖卷中连按不跳两页
            curlTurn999(-1); return
        }
        lastActive937 = .now
        pendingPage990 = nil
        if mode == .scroll {
            if track990.offsetY <= 4 {
                if chapter > 0 { go(to: chapter - 1, page: -1) }
            } else {
                moved937 = true
                scrollSettling990 = true
                withAnimation(.easeInOut(duration: 0.3)) {
                    scrollPos990.scrollTo(y: max(track990.offsetY - max(area.height - 140, 200), 0))
                }
                endSettling990(after: 0.4)
                saveAfterSettle990 = true
            }
            return
        }
        if basePage > 0 { withAnimation { page = basePage - step } }
        else if chapter > 0 { go(to: chapter - 1, page: -1) }
    }

    private func save(forceOffset990: Double? = nil) {
        // 990 M12 分页中页数未定，页比例不可信：除换章明确偏移外不写（完成落页后补写）
        if paginating990, mode != .scroll, forceOffset990 == nil { return }
        // 990 H9 滚动落位抑制期不写（恢复/跳转途中），落位后由 saveScroll990 补
        if mode == .scroll, scrollSettling990, forceOffset990 == nil { return }
        let off = forceOffset990 ?? (mode != .scroll
            ? Double(page) / Double(max(pages.count, 1))
            : scrollRatio990)   // 990 M10 屏顶段+段内比例
        // 937 打开不顶最近：还没真动过且位置就是恢复处，不写 lastRead
        // （页数少时 page/pages 与恢复 offset 差可超 0.02，按恢复页号判更准）
        if forceOffset990 == nil, !moved937, chapter == restoredChapter937
            && (mode != .scroll ? page == restoredPage937 : abs(off - restoredOffset937) < 0.02) { return }
        moved937 = true
        track990.lastSavedRatio = off
        library.update(book, chapter: chapter, offset: min(max(off, 0), 1))
    }
}

// MARK: - 阅读设置

/// 1.23.260：照旧版 Hark「阅读外观」（ReadingLookSheet，1.23.240 风格）重做——
/// 左对齐标题 + 小灰分组标签：字号滑杆卡片 / 主题方块 / 翻页方式 / 字体胶囊 / 行距+边距并排；面板底色跟随阅读主题
struct YUEReaderSettings: View {
    @Binding var fontSize: Double
    @Binding var lineSpacing: Double
    @Binding var theme: YUEReaderTheme
    @Binding var mode: YUEReadMode
    @Binding var font: YUEReaderFont
    @Binding var conversion: YUEConversionMode   // 繁简转换（合并书斋）
    /// 本格式可用翻页方式：TXT 三种全开；EPUB 只传左右翻页/上下滚动，
    /// 卷页不显示并由 modeNote 明说暂不支持，不再选了静默变滚动
    var allowedModes: [YUEReadMode] = [.page, .curl, .scroll]
    var modeNote: String? = nil
    var accent: Color = .yueAccent          // 跟随本书封面色（外层 .tint 用；本面板按旧版配色）
    // 自定义字体（合并书斋 FontManager）；「黑体」用系统内置 STHeitiSC-Light 走 .custom 通道，不动数据层
    @AppStorage("customFontName") private var customFontName = ""
    // 边距（2026-12-13）：直接读写 AppStorage，阅读器里的同名 AppStorage 会随之更新并重新分页
    @AppStorage("pageMargin") private var pageMargin: YUEPageMargin = .standard
    @AppStorage("letterSpacing") private var letterSpacing851: YUELetterSpacing = .standard   // 851 字间距补入口（原设置无入口恒标准）
    @State private var sliderFont937: Double? = nil   // 937 字号滑杆拖动预览值，松手才写回触发重分页
    @State private var importingFont = false
    @State private var fontImportBusy881 = false   // 881 后台导入中，防重复点选
    @State private var fontError: String?
    @State private var imported: [YUEFontEntry] = YUEFontManager.shared.availableFonts().filter(\.isImported)

    private static let heiti = "STHeitiSC-Light"
    private static let sliderRed = Color(red: 0.89, green: 0.24, blue: 0.36)
    private static let selectBlue = Color(.systemBlue)

    /// 面板底色 / 卡片色（旧版 ReadTheme.panelBG / cardBG，按阅读主题）
    private var panelBG: Color {
        switch theme { case .paper: Color(hex: 0xF2F2F7); case .sepia: Color(hex: 0xEADCC0)
        case .mint: Color(hex: 0xC6DEC8); case .night: Color(hex: 0x1C1C1E) }
    }
    private var cardBG: Color {
        switch theme { case .paper: Color(hex: 0xFFFFFF); case .sepia: Color(hex: 0xF8F0DF)
        case .mint: Color(hex: 0xE6F2E6); case .night: Color(hex: 0x2C2C2E) }
    }
    /// 主题方块下的名称（照旧版）
    private func themeTitle(_ t: YUEReaderTheme) -> String {
        switch t { case .paper: "标准"; case .sepia: "纸张"; case .mint: "护眼"; case .night: "夜间" }
    }

    // 958 内联 Binding 抽显式类型计算属性（减 body 类型推断负担，逻辑不变）
    private var fontSliderBinding958: Binding<Double> {
        Binding<Double>(get: { sliderFont937 ?? fontSize }, set: { sliderFont937 = $0.rounded() })
    }

    // 958 内联 Binding 抽显式类型计算属性（减 body 类型推断负担，逻辑不变）
    private var fontErrorBinding958: Binding<Bool> {
        Binding<Bool>(get: { fontError != nil }, set: { if !$0 { fontError = nil } })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Text("阅读外观").font(.headline).padding(.top, 6)

                fontSizeBlock958

                themeBlock958

                modeBlock958

                fontBlock958

                spacingRow958

                letterSpacingBlock958

                conversionBlock958
            }
            .padding(16)
        }
        .scrollContentBackground(.hidden)
        .background(panelBG.ignoresSafeArea())
        .environment(\.colorScheme, theme.isDark ? .dark : .light)
        .presentationBackground(panelBG)
        .animation(.easeOut(duration: 0.15), value: theme)
        .fileImporter(isPresented: $importingFont, allowedContentTypes: [.font], allowsMultipleSelection: false) { r in handleFontImport958(r) }
        .alert("字体导入失败", isPresented: fontErrorBinding958) {
            Button("好") { fontError = nil }
        } message: { Text(fontError ?? "") }
    }

    private func handleFontImport958(_ r: Result<[URL], Error>) {
        switch r {
        case .success(let urls):
            guard let url = urls.first, !fontImportBusy881 else { return }
            fontImportBusy881 = true
            // 881 后台导入不冻主线程；安全域访问由 importFont 内部持有，
            // 这里不能再 defer stop（异步完成前就会放掉）
            Task { @MainActor in
                do {
                    let entries = try await YUEFontManager.shared.importFontAsync881(from: url)
                    if let first = entries.first {
                        imported = YUEFontManager.shared.availableFonts().filter(\.isImported)
                        customFontName = first.name
                        font = .custom
                    } else {
                        fontError = "\(url.lastPathComponent)：字体文件无法识别"
                    }
                } catch {
                    // 881 失败报文件名（底层错误已带名，缺了就补上）
                    let msg = error.localizedDescription
                    fontError = msg.contains(url.lastPathComponent) ? msg : "\(url.lastPathComponent)：\(msg)"
                }
                fontImportBusy881 = false
            }
        case .failure(let e):
            // 881 用户取消静默；真失败明说
            if !isReadingImportCancel881(e) { fontError = "导入失败：\(e.localizedDescription)" }
        }
    }

    // 958 拆大 body 避 swift-frontend 崩：设置各区块原样搬出，布局/颜色/功能不变
    private var fontSizeBlock958: some View {
        block("字号") {
            HStack(spacing: 12) {
                Text("A").font(.footnote).foregroundStyle(.secondary)
                Slider(value: fontSliderBinding958,
                       in: 12...36, step: 1,
                       onEditingChanged: { editing in
                           if !editing, let v = sliderFont937 { sliderFont937 = nil; fontSize = v }
                       })
                    .tint(Self.sliderRed)
                Text("A").font(.title2)
                Text("\(Int(sliderFont937 ?? fontSize))").font(.footnote.monospacedDigit()).frame(width: 24)
            }
            .padding(.horizontal, 12).frame(height: 44)
            .background(cardBG, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private var themeBlock958: some View {
        block("主题") {
            HStack(spacing: 10) {
                ForEach(YUEReaderTheme.allCases) { th in
                    Button { theme = th } label: {
                        VStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(th.bg)
                                .frame(height: 68)
                                .overlay(alignment: .topLeading) {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text("山海之间").font(.system(size: 9, weight: .bold)).foregroundStyle(th.fg)
                                        ForEach(0..<4, id: \.self) { i in
                                            Capsule().fill(th.fg.opacity(0.35)).frame(height: 3).padding(.trailing, i == 3 ? 16 : 0)
                                        }
                                    }
                                    .padding(9)
                                }
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(theme == th ? Self.selectBlue : Color.secondary.opacity(0.3), lineWidth: theme == th ? 2 : 0.7)
                                }
                            Text(themeTitle(th)).font(.caption.weight(theme == th ? .semibold : .regular))
                                .foregroundStyle(theme == th ? Color.primary : Color.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(theme == th ? .isSelected : [])
                }
            }
        }
    }

    private var modeBlock958: some View {
        block("翻页方式") {
            Picker("", selection: $mode) {
                ForEach(allowedModes) { m999 in Text(modeTitle999(m999)).tag(m999) }
            }
            .pickerStyle(.segmented)
            if let modeNote {
                Text(modeNote).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func modeTitle999(_ m: YUEReadMode) -> String {
        switch m { case .page: "左右翻页"; case .curl: "卷页"; case .scroll: "上下滚动" }
    }

    private var fontBlock958: some View {
        block("字体") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip("系统", on: font == .system) { font = .system }
                    chip("宋体", on: font == .serif) { font = .serif }
                    chip("楷体", on: font == .kai) { font = .kai }
                    chip("黑体", on: font == .custom && customFontName == Self.heiti) { customFontName = Self.heiti; font = .custom }
                    ForEach(imported) { f in
                        chip(f.displayName, on: font == .custom && customFontName == f.name) { customFontName = f.name; font = .custom }
                            .contextMenu {
                                Button(role: .destructive) { removeFont(f) } label: { Label("删除这个字体", systemImage: "trash") }
                            }
                    }
                    chip(fontImportBusy881 ? "导入中…" : "＋导入", on: false) {
                        if !fontImportBusy881 { importingFont = true }
                    }
                }
            }
        }
    }

    private var spacingRow958: some View {
        HStack(alignment: .top, spacing: 14) {
            block("行距") {
                Picker("", selection: $lineSpacing) {
                    Text("紧凑").tag(6.0); Text("标准").tag(10.0); Text("宽松").tag(16.0)
                }
                .pickerStyle(.segmented)
            }
            block("边距") {
                Picker("", selection: $pageMargin) {
                    ForEach(YUEPageMargin.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private var letterSpacingBlock958: some View {
        block("字间距") {
            Picker("", selection: $letterSpacing851) {
                ForEach(YUELetterSpacing.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }

    private var conversionBlock958: some View {
        // 旧版没有；Yue 唯一的繁简入口，按同样式保留在最后
        block("繁简") {
            Picker("", selection: $conversion) {
                ForEach(YUEConversionMode.allCases) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }

    private func removeFont(_ f: YUEFontEntry) {
        YUEFontManager.shared.removeImportedFont(f)
        imported = YUEFontManager.shared.availableFonts().filter(\.isImported)
        if font == .custom && customFontName == f.name { font = .serif; customFontName = "" }
    }

    private func block<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t).font(.footnote).foregroundStyle(.secondary)
            c()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chip(_ t: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).font(.footnote.weight(on ? .semibold : .regular))
                .padding(.horizontal, 13).frame(height: 32)
                .background { if on { Capsule().fill(Self.selectBlue.opacity(0.18)) } else { Capsule().fill(cardBG) } }
                .overlay { Capsule().stroke(on ? Self.selectBlue : Color.secondary.opacity(0.25), lineWidth: on ? 1.5 : 0.7) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).hit44(6)   // 663 设置胶囊32扩命中区
    }
}

// MARK: - 目录 + 书签

struct YUETOCSheet: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.dismiss) private var dismiss
    let book: YUEBook
    let current: Int
    var go: (Int) -> Void
    var open: (YUEBookmark) -> Void
    @State private var tab = 0
    private let ink = Color(red: 0.30, green: 0.20, blue: 0.12)
    private let subInk = Color(red: 0.55, green: 0.44, blue: 0.34)
    private let peach = Color(red: 0.95, green: 0.62, blue: 0.38)

    var body: some View {
        ZStack {
            EbookCreamBackground()
            VStack(spacing: 11) {
                HStack {
                    Text("目录").font(.system(size: 27, weight: .semibold, design: .serif)).foregroundStyle(ink)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.headline).foregroundStyle(ink)
                            .frame(width: 36, height: 36).contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glass(in: Circle(), tint: Color(red: 1.0, green: 0.85, blue: 0.72).opacity(0.25), interactive: true)
                    .accessibilityLabel("关闭")
                    .hit44(4)
                }
                // 目录 / 书签分段玻璃
                HStack(spacing: 4) {
                    segment("目录 · \(book.chapters.count)", 0)
                    segment("书签 · \(library.bookmarks(of: book).count)", 1)
                }
                .padding(4)
                .glass(in: Capsule(), tint: Color(red: 1.0, green: 0.85, blue: 0.72).opacity(0.20))
                if tab == 0 { chapters } else { marks }
            }
            .padding(.horizontal, 16).padding(.top, 14)
        }
        .preferredColorScheme(.light)
    }

    private func segment(_ title: String, _ value: Int) -> some View {
        Button { withAnimation(.easeOut(duration: 0.18)) { tab = value } } label: {
            Text(title).font(.subheadline.weight(tab == value ? .semibold : .regular))
                .foregroundStyle(tab == value ? ink : subInk)
                .frame(maxWidth: .infinity).frame(height: 34)
                .background { if tab == value { Capsule().fill(Color.white.opacity(0.75)) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).hit44(5)   // 663 目录/书签 seg34扩命中区
    }

    private var bookCard: some View {
        HStack(spacing: 14) {
            Group {
                if let url = book.coverURL {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                        else { Color(hex: book.coverHex) }
                    }
                } else { Color(hex: book.coverHex) }
            }
            .frame(width: 46, height: 66)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(alignment: .leading) { Rectangle().fill(.black.opacity(0.18)).frame(width: 4) }
            VStack(alignment: .leading, spacing: 5) {
                Text(book.title).font(.system(size: 17, weight: .semibold, design: .serif))
                    .foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.75)
                if !book.author.isEmpty {
                    Text(book.author).font(.subheadline).foregroundStyle(subInk).lineLimit(1)
                }
                Text("共 \(book.chapters.count) 章").font(.caption).foregroundStyle(subInk)
            }
            Spacer()
            Text("\(Int(library.percent(of: book) * 100))%").font(.headline.monospacedDigit()).foregroundStyle(peach)
        }
        .padding(12)
        .background { RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Color.white.opacity(0.45)) }
        .glass(in: RoundedRectangle(cornerRadius: 17, style: .continuous), tint: Color(red: 1.0, green: 0.85, blue: 0.72).opacity(0.20))
    }

    private var chapters: some View {
        // 937 H4 千章目录：懒加载 + 书签章集合/百分比只算一次（原逐行扫全部书签、逐行重算 percent）
        let bookmarkChapters937 = Set(library.bookmarks(of: book).map(\.chapter))
        let percent937 = Int(library.percent(of: book) * 100)
        return ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 8) {
                    bookCard
                    if book.chapters.isEmpty {
                        Text("这本书没有解析出章节").font(.subheadline).foregroundStyle(subInk).padding(.vertical, 24)
                    }
                    ForEach(book.chapters) { c in
                        Button { go(c.id); dismiss() } label: {
                            HStack(spacing: 10) {
                                if c.id == current {
                                    RoundedRectangle(cornerRadius: 2).fill(peach).frame(width: 4, height: 38)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(c.displayTitle491).font(.subheadline.weight(c.id == current ? .semibold : .regular))
                                        .foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.8)
                                    if c.id == current {
                                        Text("正在读 · \(percent937)%")
                                            .font(.caption).foregroundStyle(peach)
                                    }
                                }
                                Spacer()
                                if bookmarkChapters937.contains(c.id) {
                                    Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(peach)
                                }
                                if c.id < current {
                                    Text("已读").font(.caption).foregroundStyle(subInk)
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Color(red: 0.45, green: 0.68, blue: 0.48))
                                } else if c.id > current {
                                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(subInk)
                                }
                            }
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .background {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(c.id == current ? peach.opacity(0.22) : Color.white.opacity(0.38))
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .id(c.id)
                    }
                    Text("— 已全部加载 —").font(.caption).foregroundStyle(subInk).padding(.vertical, 8)
                }
                .padding(.bottom, 24)
            }
            .onAppear {
                proxy.scrollTo(current, anchor: .center)
                // 937 懒加载下远距离 scrollTo 先估算落点，再补一次精确对齐当前章
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(90))
                    proxy.scrollTo(current, anchor: .center)
                }
            }
        }
    }

    @ViewBuilder private var marks: some View {
        let list = library.bookmarks(of: book)
        if list.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "bookmark").font(.system(size: 32)).foregroundStyle(peach)
                Text("还没有书签").font(.system(size: 17, weight: .semibold, design: .serif)).foregroundStyle(ink)
                Text("阅读时点工具栏的「书签」添加").font(.subheadline).foregroundStyle(subInk)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 36)
            .background { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white.opacity(0.45)) }
            .glass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), tint: Color(red: 1.0, green: 0.85, blue: 0.72).opacity(0.20))
            Spacer()
        } else {
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 8) {   // 937 书签多时同样懒加载
                    ForEach(list) { m in
                        Button { open(m); dismiss() } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(YUEChapterTitle491.clean(m.chapterTitle)).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                                    Spacer()
                                    Text(m.createdAt, format: .relative(presentation: .named))
                                        .font(.caption2).foregroundStyle(subInk)
                                }
                                Text(m.snippet + "…").font(.footnote).foregroundStyle(subInk).lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.42)) }
                            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) { library.deleteBookmark(m, in: book) } label: {
                                Label("删除书签", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.bottom, 24)
            }
        }
    }
}

#if DEBUG
#Preview {
    YUEReaderView(book: YUESampleBooks.all[0]).environmentObject(YUELibrary()).environmentObject(YUEReadingStats())
}
#endif
