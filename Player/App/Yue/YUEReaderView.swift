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
                    if mode == .page { pageReader } else { scrollReader }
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
        .onChange(of: mode) { _, _ in repaginate(keep: true) }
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
        .onDisappear {
            repaginateTask937?.cancel()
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
                lastActive937 = .now
                if chrome { chrome = false; return }
                let w = area.width
                if t.location.x < w / 3 { prev() }
                else if t.location.x > w * 2 / 3 { next() }
                else { chrome = true }
            }
        )
        // 长按页面：弹出选择面板，选中文字后「高亮」或「笔记」
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.45).onEnded { _ in beginSelection() }
        )
        .onChange(of: page) { _, _ in save() }
    }

    private func pageText(_ i: Int) -> some View {
        Text(highlighted(pages.indices.contains(i) ? pages[i] : ""))
            .font(font.font(fontSize))
            .kerning(kern)
            .lineSpacing(lineSpacing)
            .foregroundStyle(theme.fg)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var footerText: String {
        guard mode == .page else { return "\(chapter + 1) / \(book.chapters.count) 章" }
        let last = min(basePage + step, pages.count)
        let pct = Int(Double(last) / Double(max(pages.count, 1)) * 100)
        let range = spread && basePage + 1 < pages.count ? "\(basePage + 1)–\(basePage + 2)" : "\(basePage + 1)"
        return "第 \(range) / \(pages.count) 页 · \(pct)%"
    }

    // MARK: 滚动模式：一章一屏连续滚动，到底可进下一章

    private var scrollReader: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                // 937 H1 整章懒加载：原 VStack 一次建全部段落 Text，长章打开即卡
                LazyVStack(alignment: .leading, spacing: 18) {
                    Text(current.displayTitle491).font(font.font(fontSize + 6).weight(.semibold))
                        .foregroundStyle(theme.fg).padding(.bottom, 8).id("top")
                    ForEach(Array(paragraphs.enumerated()), id: \.offset) { i, para in
                        Text(highlighted("\u{3000}\u{3000}" + para))
                            .font(font.font(fontSize)).kerning(kern).lineSpacing(lineSpacing)
                            .foregroundStyle(theme.fg)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(flashPara851 == i ? Color.accentColor.opacity(0.22) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .id(i)
                            .onLongPressGesture(minimumDuration: 0.45) {
                                selecting = YUEPassageSelection(chapter: chapter, chapterTitle: current.displayTitle491,
                                                             text: "\u{3000}\u{3000}" + para)
                            }
                            .onAppear {
                                // 851 真实可见段回写（原只写进度不回 scrollTarget，书签恒存章首）
                                visiblePara851 = i
                                // 937 打开即写进度顶最近：停在恢复位置附近不写，真滚远了才写
                                let off = Double(i) / Double(max(paragraphs.count, 1))
                                if moved937 || chapter != restoredChapter937 || abs(off - restoredOffset937) >= 0.02 {
                                    moved937 = true
                                    // 937 真滚过内容后到底才算读完（跳章后首屏段落 onAppear 不清标记）
                                    if Date.now.timeIntervalSince(jumpAt937) > 0.8 { suppressFinished937 = false }
                                    lastActive937 = .now
                                    library.update(book, chapter: chapter, offset: off)
                                }
                            }
                    }
                    if chapter + 1 < book.chapters.count {
                        Button { go(to: chapter + 1, page: 0); proxy.scrollTo("top") } label: {
                            Text("下一章 · \(book.chapters[chapter + 1].displayTitle491)")
                        }
                        .buttonStyle(YUECapsuleButtonStyle(fill: .clear, foreground: theme.fg, width: .fill,
                                                           stroke: theme.fg.opacity(0.25)))
                        .padding(.vertical, 24)
                    } else {
                        Text("— 全书完 —").font(.footnote).foregroundStyle(theme.fg.opacity(0.5))
                            .onAppear {
                                // 937 滑杆/目录跳末章、打开即停在末章底部都不假读完
                                if !suppressFinished937 && (moved937 || chapter != restoredChapter937) {
                                    stats.markFinished(book)
                                }
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 32)
                    }
                }
            }
            .onTapGesture { lastActive937 = .now; chrome.toggle() }
            .onAppear {
                let i = Int(scrollTarget * Double(paragraphs.count))
                if i > 0 { proxy.scrollTo(i, anchor: .top) }
            }
            // 851 搜索/笔记/书签/跟读跳转：已在滚动模式时 scrollTarget 变化也要真滚过去（原只 onAppear 消费）
            .onChange(of: jumpToken851) { _, _ in
                guard let i = jumpPara851, paragraphs.indices.contains(i) else { return }
                withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(i, anchor: .center) }
            }
        }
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
        guard mode == .page, !chrome else { return }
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
    private func jumpScroll851(to i: Int, flash: Bool) {
        jumpPara851 = i
        jumpToken851 += 1
        visiblePara851 = i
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
        guard !suppressFinished937, chapter == book.chapters.count - 1 else { return }
        // 937 打开即恢复到末页不算当场读完（手滑翻到末页 page 已离开恢复页，照常算）
        if !moved937 && chapter == restoredChapter937 && page == restoredPage937 { return }
        if mode == .page && basePage + step >= pages.count { stats.markFinished(book) }
    }

    // MARK: 书签

    private var currentPageText: String {
        if mode == .page { return pages.indices.contains(page) ? pages[page] : "" }
        let i = min(max(visiblePara851, 0), max(paragraphs.count - 1, 0))   // 851 真实可见段，不再章首
        return paragraphs.indices.contains(i) ? paragraphs[i] : (paragraphs.first ?? "")
    }

    private var isBookmarked: Bool {
        _ = library.bookmarks[book.id]          // 依赖书签变化刷新
        return library.bookmark(in: book, chapter: chapter, page: currentPageText) != nil
    }

    private func toggleBookmark() {
        let ratio851 = mode == .page
            ? Double(page) / Double(max(pages.count, 1))
            : Double(visiblePara851) / Double(max(paragraphs.count, 1))
        library.toggleBookmark(in: book, chapter: chapter, chapterTitle: current.displayTitle491,
                               page: currentPageText, ratio851: ratio851)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// 打开书签：跳到该章，再找含有片段的那一页
    private func open(_ m: YUEBookmark) {
        guard book.chapters.indices.contains(m.chapter) else { return }   // 937 书签章号越界防护
        go(to: m.chapter, page: 0, viaJump937: true)
        if let i = pages.firstIndex(where: { $0.contains(m.snippet) }) { page = i; save() }
        // 851 滚动模式：优先按存的比例落段，其次 snippet；真滚过去并闪烁
        let target851 = m.ratio851.map { Int($0 * Double(paragraphs.count)) }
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
        let prefix851 = mode == .page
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
        if mode == .page {
            guard !(pages.indices.contains(page) && pages[page].contains(key)),
                  let i = pages.firstIndex(where: { $0.contains(key) }) else { return }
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
        restoredChapter937 = chapter
        restoredOffset937 = off937
        lastActive937 = .now
        repaginate(keep: false)
        page = max(0, min(pages.count - 1, Int(off937 * Double(pages.count))))
        restoredPage937 = page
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

    private func repaginate(keep: Bool) {
        let ratio = pages.count > 1 ? Double(page) / Double(pages.count) : 0
        let box = CGSize(width: max(columnWidth, 200), height: max(area.height - 80, 300))
        let anchor = keep && pages.indices.contains(page) ? String(YUELibrary.snippet(pages[page]).prefix(12)) : ""
        let text = YUEChineseConverter.convertPreservingLength(current.text, mode: conversion)
        chapterText = text
        // 937 H1 段落只在这里切一次缓存，滚动/定位/书签共用
        paragraphs937 = text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        pages = paginate(text, size: box, font: font, fontSize: fontSize, lineSpacing: lineSpacing, kern: kern)
        // 尽量停在同一段：先按页首片段找，找不到再按比例
        if keep, !anchor.isEmpty, let i = pages.firstIndex(where: { $0.contains(anchor) }) { page = i; return }
        page = keep ? max(0, min(pages.count - 1, Int(ratio * Double(pages.count)))) : 0
    }

    /// viaJump937：滑杆/目录/笔记/书签跳章（跳末章不算读完）；顺序翻章不带标记
    private func go(to c: Int, page p: Int, viaJump937: Bool = false) {
        guard !book.chapters.isEmpty else { return }
        chapter = max(0, min(c, book.chapters.count - 1))
        moved937 = true
        lastActive937 = .now
        suppressFinished937 = viaJump937 && chapter == book.chapters.count - 1
        if viaJump937 { jumpAt937 = .now }
        scrollTarget = 0
        visiblePara851 = 0
        repaginate(keep: false)
        page = p == -1 ? max(pages.count - 1, 0) : 0
        save()
        // 937 顺序翻进只有一页的末章即读完（page 值可能没变，onChange 不会触发 checkFinished）
        if !viaJump937 { checkFinished() }
    }

    private func next() {
        lastActive937 = .now
        suppressFinished937 = false   // 937 真往后翻页后到达末页算读完
        if basePage + step < pages.count { withAnimation { page = basePage + step } }
        else if chapter + 1 < book.chapters.count { go(to: chapter + 1, page: 0) }
        else { checkFinished() }
    }

    private func prev() {
        lastActive937 = .now
        if basePage > 0 { withAnimation { page = basePage - step } }
        else if chapter > 0 { go(to: chapter - 1, page: -1) }
    }

    private func save() {
        let off = mode == .page ? Double(page) / Double(max(pages.count, 1))
                                : Double(visiblePara851) / Double(max(paragraphs.count, 1))   // 851 滚动进度真位置
        // 937 打开不顶最近：还没真动过且位置就是恢复处，不写 lastRead
        // （页数少时 page/pages 与恢复 offset 差可超 0.02，按恢复页号判更准）
        if !moved937 && chapter == restoredChapter937
            && (mode == .page ? page == restoredPage937 : abs(off - restoredOffset937) < 0.02) { return }
        moved937 = true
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
            Picker("", selection: $mode) { Text("左右翻页").tag(YUEReadMode.page); Text("上下滚动").tag(YUEReadMode.scroll) }
                .pickerStyle(.segmented)
        }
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
