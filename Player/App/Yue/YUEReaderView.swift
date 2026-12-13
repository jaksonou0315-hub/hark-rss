import SwiftUI
import UniformTypeIdentifiers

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
    @State private var showListen = false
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

    private var current: YUEChapter { book.chapters[min(chapter, book.chapters.count - 1)] }

    /// 阅读器内所有强调色跟随本书封面色（夜间自动提亮）
    private var accent: Color { Color.bookAccent(book, dark: theme.isDark) }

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
                        Text(current.title).font(.caption2).foregroundStyle(theme.fg.opacity(0.45))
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

                if chrome { chromeOverlay.transition(.opacity) }

                if narrator.isActive && !chrome {
                    VStack { Spacer(); YUEMiniPlayer(narrator: narrator, chapterTitle: current.title) { showListen = true } }
                        .padding(.bottom, 28)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .onAppear { area = geo.size; restore(); focused = true }
            .onChange(of: geo.size) { _, s in area = s; repaginate(keep: true) }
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
        .onChange(of: fontSize) { _, _ in repaginate(keep: true) }
        .onChange(of: lineSpacing) { _, _ in repaginate(keep: true) }
        .onChange(of: mode) { _, _ in repaginate(keep: true) }
        .onChange(of: font) { _, _ in repaginate(keep: true) }
        .onChange(of: conversion) { _, _ in repaginate(keep: true) }
        .onChange(of: customFontName) { _, _ in if font == .custom { repaginate(keep: true) } }
        .onChange(of: letterSpacing) { _, _ in repaginate(keep: true) }
        .onChange(of: pageMargin) { _, _ in repaginate(keep: true) }
        // 高亮与笔记、全文搜索（合并书斋）
        .sheet(item: $selecting) { sel in
            YUEPassageSelectSheet(selection: sel, book: book, theme: theme, font: font,
                               fontSize: fontSize, lineSpacing: lineSpacing, accent: accent)
        }
        .sheet(isPresented: $showNotes) {
            YUENotesSheet(book: book) { h in locate(chapter: h.chapter, snippet: h.text) }
        }
        .sheet(isPresented: $showSearch) {
            YUEBookSearchSheet(book: book) { hit in locate(chapter: hit.chapter, snippet: hit.anchor) }
        }
        .animation(.spring(duration: 0.25), value: isBookmarked)
        .sheet(isPresented: $showListen) {
            YUEListenView(narrator: narrator, book: book, chapterTitle: current.title)
                .presentationDetents([.large])
        }
        .onChange(of: narrator.index) { _, _ in followNarrator() }
        .onReceive(tick) { _ in
            if scenePhase == .active || narrator.isPlaying { stats.add(seconds: 15) }
        }
        .onChange(of: page) { _, _ in checkFinished() }
        .onChange(of: narrator.index) { _, _ in
            if narrator.index + 1 >= narrator.sentences.count { checkFinished() }
        }
        .onChange(of: chapter) { _, _ in narrator.nowPlaying = (book.title, current.title) }
        .onDisappear { narrator.stop() }
        .animation(.easeOut(duration: 0.25), value: narrator.isActive)
    }

    // MARK: 翻页模式：左 1/3 上一页，右 1/3 下一页，中间呼出菜单；也可左右滑

    private var pageReader: some View {
        TabView(selection: Binding(get: { page / step }, set: { page = $0 * step })) {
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
                VStack(alignment: .leading, spacing: 18) {
                    Text(current.title).font(font.font(fontSize + 6).weight(.semibold))
                        .foregroundStyle(theme.fg).padding(.bottom, 8).id("top")
                    ForEach(Array(paragraphs.enumerated()), id: \.offset) { i, para in
                        Text(highlighted("\u{3000}\u{3000}" + para))
                            .font(font.font(fontSize)).kerning(kern).lineSpacing(lineSpacing)
                            .foregroundStyle(theme.fg)
                            .id(i)
                            .onLongPressGesture(minimumDuration: 0.45) {
                                selecting = YUEPassageSelection(chapter: chapter, chapterTitle: current.title,
                                                             text: "\u{3000}\u{3000}" + para)
                            }
                            .onAppear {
                                let off = Double(i) / Double(max(paragraphs.count, 1))
                                library.update(book, chapter: chapter, offset: off)
                            }
                    }
                    if chapter + 1 < book.chapters.count {
                        Button { go(to: chapter + 1, page: 0); proxy.scrollTo("top") } label: {
                            Text("下一章 · \(book.chapters[chapter + 1].title)")
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .overlay(Capsule().stroke(theme.fg.opacity(0.25)))
                        }
                        .foregroundStyle(theme.fg)
                        .padding(.vertical, 24)
                    } else {
                        Text("— 全书完 —").font(.footnote).foregroundStyle(theme.fg.opacity(0.5))
                            .onAppear { stats.markFinished(book) }
                            .frame(maxWidth: .infinity).padding(.vertical, 32)
                    }
                }
            }
            .onTapGesture { chrome.toggle() }
            .onAppear {
                let i = Int(scrollTarget * Double(paragraphs.count))
                if i > 0 { proxy.scrollTo(i, anchor: .top) }
            }
        }
    }

    private var paragraphs: [String] {
        chapterText.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // MARK: 工具栏

    private var chromeOverlay: some View {
        VStack(spacing: 0) {
            // 仿 Apple 图书：左上圆形关闭按钮 + 居中书名，悬浮在正文上
            ZStack {
                VStack(spacing: 2) {
                    Text(book.title).font(.system(.subheadline, design: .serif).weight(.semibold))
                    Text(current.title).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 100)
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                            .frame(width: 34, height: 34)
                            .background(.regularMaterial, in: Circle())
                    }
                    .foregroundStyle(.primary)
                    Spacer()
                    // 全文搜索、笔记（合并书斋）
                    circleButton("magnifyingglass") { showSearch = true }
                    circleButton("highlighter") { showNotes = true }
                }
            }
            .padding(.horizontal, 16).padding(.top, 6)

            Spacer()

            VStack(spacing: 14) {
                HStack(spacing: 12) {
                    Button("上一章") { if chapter > 0 { go(to: chapter - 1, page: 0) } }
                        .disabled(chapter == 0)
                    Slider(value: Binding(
                        get: { Double(chapter) },
                        set: { go(to: Int($0.rounded()), page: 0) }),
                        in: 0...Double(max(book.chapters.count - 1, 1)), step: 1)
                    Button("下一章") { if chapter + 1 < book.chapters.count { go(to: chapter + 1, page: 0) } }
                        .disabled(chapter + 1 >= book.chapters.count)
                }
                .font(.footnote)
                HStack {
                    bottomButton("list.bullet", "目录") { showTOC = true }
                        // iPad 弹出气泡，iPhone 自动变成底部弹层
                        .popover(isPresented: $showTOC, arrowEdge: .bottom) {
                            YUETOCSheet(book: book, current: chapter,
                                     go: { go(to: $0, page: 0) },
                                     open: { open($0) })
                                .frame(minWidth: 360, idealWidth: 400, minHeight: 520)
                                .presentationDetents([.medium, .large])
                        }
                    bottomButton(theme.isDark ? "sun.max" : "moon", theme.isDark ? "日间" : "夜间") {
                        theme = theme.isDark ? .paper : .night
                    }
                    bottomButton("headphones", "听书") { startListening() }
                    bottomButton(isBookmarked ? "bookmark.fill" : "bookmark", "书签") { toggleBookmark() }
                    bottomButton("textformat.size", "设置") { showSettings = true }
                        .popover(isPresented: $showSettings, arrowEdge: .bottom) {
                            YUEReaderSettings(fontSize: $fontSize, lineSpacing: $lineSpacing, theme: $theme, mode: $mode, font: $font, conversion: $conversion, accent: accent)
                                .tint(accent)
                                .frame(minWidth: 380, idealWidth: 420, minHeight: 560)
                                .presentationDetents([.height(560), .large])
                                .presentationDragIndicator(.visible)
                                .presentationBackground(.regularMaterial)
                        }
                }
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 8)
            // 悬浮圆角面板（毛玻璃 + 投影），不再贴边
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: .black.opacity(0.15), radius: 16, y: 6)
            .padding(.horizontal, 12).padding(.bottom, 8)
        }
    }

    private func bottomButton(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 20))
                Text(title).font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
        }
        .foregroundStyle(accent)
    }

    /// 左上关闭按钮同款圆形按钮
    private func circleButton(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .bold))
                .frame(width: 34, height: 34)
                .background(.regularMaterial, in: Circle())
        }
        .foregroundStyle(.primary)
    }

    // MARK: 高亮 / 搜索定位（合并书斋）

    private func beginSelection() {
        guard mode == .page, !chrome else { return }
        var text = pages.indices.contains(basePage) ? pages[basePage] : ""
        if spread, pages.indices.contains(basePage + 1) { text += "\n" + pages[basePage + 1] }
        guard !text.isEmpty else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        selecting = YUEPassageSelection(chapter: chapter, chapterTitle: current.title, text: text)
    }

    /// 跳到某章含有 snippet 的那一页（翻页）或那一段（滚动）
    private func locate(chapter c: Int, snippet: String) {
        go(to: c, page: 0)
        let firstLine = snippet.components(separatedBy: "\n").first ?? snippet
        let cleaned = firstLine.trimmingCharacters(in: CharacterSet(charactersIn: "\u{3000} \t"))
        let key = YUEChineseConverter.convertPreservingLength(String(cleaned.prefix(12)), mode: conversion)
        guard !key.isEmpty else { return }
        if let i = pages.firstIndex(where: { $0.contains(key) }) { page = i; save() }
        if let i = paragraphs.firstIndex(where: { $0.contains(key) }) {
            scrollTarget = Double(i) / Double(max(paragraphs.count, 1))
        }
    }

    // MARK: 读完一本

    private func checkFinished() {
        guard chapter == book.chapters.count - 1 else { return }
        if mode == .page && basePage + step >= pages.count { stats.markFinished(book) }
    }

    // MARK: 书签

    private var currentPageText: String {
        if mode == .page { return pages.indices.contains(page) ? pages[page] : "" }
        let i = Int(scrollTarget * Double(paragraphs.count))
        return paragraphs.indices.contains(i) ? paragraphs[i] : (paragraphs.first ?? "")
    }

    private var isBookmarked: Bool {
        _ = library.bookmarks[book.id]          // 依赖书签变化刷新
        return library.bookmark(in: book, chapter: chapter, page: currentPageText) != nil
    }

    private func toggleBookmark() {
        library.toggleBookmark(in: book, chapter: chapter, chapterTitle: current.title, page: currentPageText)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// 打开书签：跳到该章，再找含有片段的那一页
    private func open(_ m: YUEBookmark) {
        go(to: m.chapter, page: 0)
        if let i = pages.firstIndex(where: { $0.contains(m.snippet) }) { page = i; save() }
        else if let i = paragraphs.firstIndex(where: { $0.contains(m.snippet.prefix(10)) }) {
            scrollTarget = Double(i) / Double(max(paragraphs.count, 1))
        }
    }

    // MARK: 听书

    private func startListening() {
        chrome = false
        narrator.nowPlaying = (book.title, current.title)
        narrator.onChapterEnd = {
            guard chapter + 1 < book.chapters.count else { return nil }
            go(to: chapter + 1, page: 0)
            return chapterText
        }
        narrator.onBookRestart = {           // 循环「全书」：读完最后一章回到第一章
            go(to: 0, page: 0)
            return chapterText
        }
        // 从当前页第一句开始读
        let firstLine = mode == .page ? (pages.indices.contains(page) ? pages[page] : "") : ""
        let seed = YUENarrator.split(firstLine).first?.replacingOccurrences(of: "\u{2029}", with: "")
        narrator.start(text: chapterText, from: seed.map { String($0.prefix(12)) })
        showListen = true
    }

    /// 正在读的句子在页面里高亮
    private func highlighted(_ text: String) -> AttributedString {
        var a = AttributedString(text)
        // 用户高亮（合并书斋）：按原文在本页里匹配，跨页的高亮只在完整出现的页上显示
        for h in library.highlights[book.id] ?? [] where h.chapter == chapter {
            if let r = a.range(of: h.text) { a[r].backgroundColor = Color(hex: h.colorHex, alpha: 0.45) }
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

    /// 读到下一页时自动翻页
    private func followNarrator() {
        guard narrator.isActive, mode == .page else { return }
        let key = String(narrator.current.replacingOccurrences(of: "\u{2029}", with: "").prefix(8))
        guard !key.isEmpty, !(pages.indices.contains(page) && pages[page].contains(key)),
              let i = pages.firstIndex(where: { $0.contains(key) }) else { return }
        withAnimation { page = i }
    }

    // MARK: 逻辑

    private func restore() {
        let p = library.progress(of: book)
        chapter = min(p.chapter, book.chapters.count - 1)
        scrollTarget = p.offset
        repaginate(keep: false)
        page = min(pages.count - 1, Int(p.offset * Double(pages.count)))
        library.update(book, chapter: chapter, offset: p.offset)
    }

    private func repaginate(keep: Bool) {
        let ratio = pages.count > 1 ? Double(page) / Double(pages.count) : 0
        let box = CGSize(width: max(columnWidth, 200), height: max(area.height - 80, 300))
        let anchor = keep && pages.indices.contains(page) ? String(YUELibrary.snippet(pages[page]).prefix(12)) : ""
        let text = YUEChineseConverter.convertPreservingLength(current.text, mode: conversion)
        chapterText = text
        pages = paginate(text, size: box, font: font, fontSize: fontSize, lineSpacing: lineSpacing, kern: kern)
        // 尽量停在同一段：先按页首片段找，找不到再按比例
        if keep, !anchor.isEmpty, let i = pages.firstIndex(where: { $0.contains(anchor) }) { page = i; return }
        page = keep ? min(pages.count - 1, Int(ratio * Double(pages.count))) : 0
    }

    private func go(to c: Int, page p: Int) {
        chapter = max(0, min(c, book.chapters.count - 1))
        scrollTarget = 0
        repaginate(keep: false)
        page = p == -1 ? pages.count - 1 : 0
        save()
    }

    private func next() {
        if basePage + step < pages.count { withAnimation { page = basePage + step } }
        else if chapter + 1 < book.chapters.count { go(to: chapter + 1, page: 0) }
    }

    private func prev() {
        if basePage > 0 { withAnimation { page = basePage - step } }
        else if chapter > 0 { go(to: chapter - 1, page: -1) }
    }

    private func save() {
        let off = mode == .page ? Double(page) / Double(max(pages.count, 1)) : 0
        library.update(book, chapter: chapter, offset: off)
    }
}

// MARK: - 阅读设置

struct YUEReaderSettings: View {
    @Binding var fontSize: Double
    @Binding var lineSpacing: Double
    @Binding var theme: YUEReaderTheme
    @Binding var mode: YUEReadMode
    @Binding var font: YUEReaderFont
    @Binding var conversion: YUEConversionMode   // 繁简转换（合并书斋）
    var accent: Color = .yueAccent          // 跟随本书封面色
    @State private var brightness = Double(currentScreen?.brightness ?? 0.6)
    // 自定义字体（合并书斋 FontManager）
    @AppStorage("customFontName") private var customFontName = ""
    // 字间距 / 边距（2026-12-13）：直接读写 AppStorage，阅读器里的同名 AppStorage 会随之更新并重新分页
    @AppStorage("letterSpacing") private var letterSpacing: YUELetterSpacing = .standard
    @AppStorage("pageMargin") private var pageMargin: YUEPageMargin = .standard
    @State private var importingFont = false
    @State private var fontError: String?

    // 仿 Apple 图书「主题与设置」：分组圆角卡片 + 实时预览 + 主题方块
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text("主题与设置").font(.system(.headline, design: .serif))
                    .frame(maxWidth: .infinity).padding(.top, 4)

                // 实时预览：当前字体、字号、行距、背景
                Text("春江潮水连海平，海上明月共潮生。滟滟随波千万里，何处春江无月明。")
                    .font(font.font(fontSize)).kerning(letterSpacing.kern(CGFloat(fontSize))).lineSpacing(lineSpacing)
                    .foregroundStyle(theme.fg).lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 16).padding(.horizontal, pageMargin.points)
                    .background(theme.bg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.gray.opacity(0.2)))
                    .animation(.easeOut(duration: 0.15), value: fontSize)
                    .animation(.easeOut(duration: 0.15), value: letterSpacing)
                    .animation(.easeOut(duration: 0.15), value: pageMargin)

                // 字号：左右两半的胶囊按钮，中间显示字号
                HStack(spacing: 0) {
                    stepButton(size: 15) { fontSize = max(14, fontSize - 1) }
                    Divider().frame(height: 26)
                    Text("\(Int(fontSize))").font(.subheadline.monospacedDigit().weight(.medium))
                        .frame(width: 56)
                    Divider().frame(height: 26)
                    stepButton(size: 22) { fontSize = min(30, fontSize + 1) }
                }
                .frame(height: 48)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                // 亮度
                HStack(spacing: 12) {
                    Image(systemName: "sun.min").foregroundStyle(.secondary)
                    Slider(value: $brightness, in: 0.05...1)
                        .onChange(of: brightness) { _, v in currentScreen?.brightness = v }
                    Image(systemName: "sun.max.fill").foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16).frame(height: 48)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                // 主题方块：大「Aa」+ 名称，选中描边为封面色
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                    ForEach(YUEReaderTheme.allCases) { t in
                        Button { theme = t } label: {
                            VStack(spacing: 4) {
                                Text("Aa").font(.system(size: 22, weight: .semibold, design: .serif))
                                Text(t.name).font(.caption2)
                            }
                            .foregroundStyle(t.fg)
                            .frame(maxWidth: .infinity, minHeight: 72)
                            .background(t.bg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(theme == t ? accent : .gray.opacity(0.25), lineWidth: theme == t ? 2.5 : 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(theme == t ? .isSelected : [])
                    }
                }

                // 自定义：字体 / 行距 / 字间距 / 边距 / 翻页
                VStack(spacing: 0) {
                    row("字体") {
                        Picker("", selection: $font) { ForEach(YUEReaderFont.allCases) { Text($0.rawValue).tag($0) } }
                            .pickerStyle(.segmented)
                    }
                    Divider().padding(.leading, 16)
                    row("字库") { customFontMenu }
                    Divider().padding(.leading, 16)
                    row("行距") {
                        Picker("", selection: $lineSpacing) {
                            Text("紧凑").tag(6.0); Text("标准").tag(10.0); Text("宽松").tag(16.0)
                        }
                        .pickerStyle(.segmented)
                    }
                    Divider().padding(.leading, 16)
                    row("字间距") {
                        Picker("", selection: $letterSpacing) {
                            ForEach(YUELetterSpacing.allCases) { Text($0.name).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    Divider().padding(.leading, 16)
                    row("边距") {
                        Picker("", selection: $pageMargin) {
                            ForEach(YUEPageMargin.allCases) { Text($0.name).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    Divider().padding(.leading, 16)
                    row("翻页") {
                        Picker("", selection: $mode) { ForEach(YUEReadMode.allCases) { Text($0.rawValue).tag($0) } }
                            .pickerStyle(.segmented)
                    }
                    Divider().padding(.leading, 16)
                    row("繁简") {
                        Picker("", selection: $conversion) {
                            ForEach(YUEConversionMode.allCases) { Text($0.displayName).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                }
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
        }
    }

    /// 自定义字体：选择已导入的字体，或从「文件」导入 ttf / otf / ttc
    private var customFontMenu: some View {
        let imported = YUEFontManager.shared.availableFonts().filter(\.isImported)
        let current = imported.first { $0.name == customFontName }?.displayName
        return Menu {
            ForEach(imported) { f in
                Button {
                    customFontName = f.name
                    font = .custom
                } label: {
                    if f.name == customFontName && font == .custom {
                        Label(f.displayName, systemImage: "checkmark")
                    } else {
                        Text(f.displayName)
                    }
                }
            }
            if !imported.isEmpty { Divider() }
            Button { importingFont = true } label: { Label("导入字体…", systemImage: "square.and.arrow.down") }
        } label: {
            HStack {
                Text(current ?? (imported.isEmpty ? "导入字体文件（ttf / otf）" : "选择自定义字体"))
                    .font(.subheadline).foregroundStyle(current == nil ? Color.secondary : Color.primary).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .fileImporter(isPresented: $importingFont, allowedContentTypes: [.font], allowsMultipleSelection: false) { r in
            do {
                guard let url = try r.get().first else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let first = try YUEFontManager.shared.importFont(from: url).first {
                    customFontName = first.name
                    font = .custom
                }
            } catch { fontError = error.localizedDescription }
        }
        .alert("字体导入失败", isPresented: Binding(get: { fontError != nil }, set: { if !$0 { fontError = nil } })) {
            Button("好") { fontError = nil }
        } message: { Text(fontError ?? "") }
    }

    private func stepButton(size: CGFloat, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("A").font(.system(size: size, weight: .medium, design: .serif))
                .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
    }

    private func row<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 14) {
            Text(label).font(.subheadline).lineLimit(1).frame(width: 48, alignment: .leading)
            content()
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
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

    var body: some View {
        NavigationStack {
            Group {
                if tab == 0 { chapters } else { marks }
            }
            .safeAreaInset(edge: .top) {
                Picker("", selection: $tab) {
                    Text("目录 · \(book.chapters.count)").tag(0)
                    Text("书签 · \(library.bookmarks(of: book).count)").tag(1)
                }
                .pickerStyle(.segmented).padding(.horizontal, 20).padding(.vertical, 8)
                .background(.bar)
            }
            .navigationTitle(book.title)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var chapters: some View {
        ScrollViewReader { proxy in
            List(book.chapters) { c in
                Button {
                    go(c.id); dismiss()
                } label: {
                    HStack {
                        Text(c.title).foregroundStyle(c.id == current ? Color.accentColor : Color.primary)
                        Spacer()
                        if library.bookmarks(of: book).contains(where: { $0.chapter == c.id }) {
                            Image(systemName: "bookmark").font(.caption).foregroundStyle(.secondary)
                        }
                        if c.id == current { Image(systemName: "book.fill").foregroundStyle(.tint) }
                    }
                }
                .id(c.id)
            }
            .listStyle(.plain)
            .onAppear { proxy.scrollTo(current, anchor: .center) }
        }
    }

    @ViewBuilder private var marks: some View {
        let list = library.bookmarks(of: book)
        if list.isEmpty {
            ContentUnavailableView("还没有书签", systemImage: "bookmark",
                                   description: Text("阅读时点工具栏的「书签」添加"))
        } else {
            List {
                ForEach(list) { m in
                    Button { open(m); dismiss() } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(m.chapterTitle).font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(m.createdAt, format: .relative(presentation: .named))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Text(m.snippet + "…").font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                        }
                        .foregroundStyle(.primary)
                    }
                }
                .onDelete { idx in idx.map { list[$0] }.forEach { library.deleteBookmark($0, in: book) } }
            }
            .listStyle(.plain)
        }
    }
}

#Preview {
    YUEReaderView(book: YUESampleBooks.all[0]).environmentObject(YUELibrary()).environmentObject(YUEReadingStats())
}
