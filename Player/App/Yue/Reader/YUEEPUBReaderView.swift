// EPUB 阅读（改编自「书斋」EPUBWebReader，合并进「阅」2026-12-13）
// 每章一个 XHTML，用 WKWebView 加载并注入 CSS：背景/文字色取阅的 ReaderTheme，字体/字号/行距取阅的设置。
// 点左/右 30% 上下翻一屏（到顶/底时换章），点中间呼出工具栏。
// 1.23.271：「翻页方式」选左右翻页时改为横向分页（CSS 分栏），左右滑或点左右翻页。
import SwiftUI
import UIKit
import WebKit

/// 注入到 EPUB 的样式参数（变化时重新注入 CSS，不重新加载）
struct YUEEPUBStyle: Equatable {
    var theme: YUEReaderTheme
    var font: YUEReaderFont
    var customFontName: String
    var fontSize: Double
    var lineSpacing: Double
    /// 字间距 / 左右边距（2026-12-13）：CSS letter-spacing（em）与 body 左右 padding
    var letterSpacing: YUELetterSpacing = .standard
    var margin: YUEPageMargin = .standard
    /// 1.23.271：「翻页方式」选左右翻页时按屏分栏（CSS 多栏 + 横向分页滚动）；上下滚动保持原样
    var paged: Bool = false

    var css: String {
        let ui = font.uiFont(CGFloat(fontSize))
        let family = "'\(ui.familyName)', '\(ui.fontName)', -apple-system, 'PingFang SC'"
        let lineHeight = 1.0 + (lineSpacing + fontSize * 0.6) / fontSize
        return """
        html,body{background:\(theme.bgCSS) !important;color:\(theme.fgCSS) !important;}
        body{font-size:\(Int(fontSize))px !important;line-height:\(String(format: "%.2f", lineHeight)) !important;
        letter-spacing:\(String(format: "%.2f", Double(letterSpacing.em)))em !important;
        font-family:\(family) !important;padding:56px max(\(Int(margin.points))px, calc((100vw - 680px) / 2)) 96px !important;margin:0 !important;
        -webkit-text-size-adjust:none;word-wrap:break-word;}
        p,div,span,li,h1,h2,h3,h4,h5,h6{color:inherit !important;font-family:inherit !important;letter-spacing:inherit !important;}
        p{margin:0 0 \(Int(lineSpacing + fontSize * 0.4))px 0;text-indent:2em;}
        img,svg,image{max-width:100% !important;height:auto !important;}
        a{color:inherit;}
        """ + (paged ? pagedCSS : "")
    }

    /// 分页：html 按视口宽度分栏，每栏一屏；上下边距放在 html 上，每页都有
    private var pagedCSS: String {
        let pad = "max(\(Int(margin.points))px, calc((100vw - 680px) / 2))"
        return """
        html{height:100vh !important;width:100vw !important;margin:0 !important;box-sizing:border-box !important;
        padding:calc(env(safe-area-inset-top) + 44px) \(pad) calc(env(safe-area-inset-bottom) + 48px) \(pad) !important;
        -webkit-column-width:calc(100vw - 2 * \(pad)) !important;column-width:calc(100vw - 2 * \(pad)) !important;
        -webkit-column-gap:calc(2 * \(pad)) !important;column-gap:calc(2 * \(pad)) !important;
        column-fill:auto !important;overflow-y:hidden !important;}
        body{padding:0 !important;margin:0 !important;height:auto !important;}
        img,svg,image{max-height:calc(100vh - 140px) !important;object-fit:contain;break-inside:avoid;}
        """
    }
}

/// 941 一次 go(to:) 的出发快照，加载失败时整组回滚
private struct PendingGo941 {
    var token: Int
    var targetChapter: Int
    var targetRatio: Double
    var prevChapter: Int
    var prevRatio: Double
    var prevMoved: Bool
    var prevSuppressFinished: Bool
}

struct YUEEPUBReaderView: View {
    @EnvironmentObject var library: YUELibrary
    @EnvironmentObject var stats: YUEReadingStats
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let book: YUEBook
    private let tick = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    @AppStorage("fontSize") private var fontSize: Double = 19
    @AppStorage("lineSpacing") private var lineSpacing: Double = 10
    // 937 夜间/翻页按格式分开存：EPUB 用自己的键（首次从旧共用键迁移），不再串 TXT/PDF
    @AppStorage("theme.epub937") private var theme: YUEReaderTheme = .paper
    @AppStorage("mode.epub937") private var mode: YUEReadMode = .page
    @AppStorage("font") private var font: YUEReaderFont = .serif
    @AppStorage("conversion") private var conversion: YUEConversionMode = .none
    @AppStorage("customFontName") private var customFontName = ""
    @AppStorage("letterSpacing") private var letterSpacing: YUELetterSpacing = .standard
    @AppStorage("pageMargin") private var pageMargin: YUEPageMargin = .standard
    @AppStorage("listenFollowStyle") private var followStyle851: YUEFollowStyle = .background   // 851 EPUB 跟读样式真接
    @State private var currentRatio851: Double = 0   // 851 章内真实位置（书签/听书起点用）

    @State private var ready = false
    @State private var chapter = 0
    @State private var startRatio: Double = 0
    @State private var findText: String?
    @State private var jumpToken = 0
    @State private var chrome = false
    @State private var loadError936: String?   // 936 章节加载失败明说+出口（原空白页卡死、工具栏唤不出）
    @State private var showTOC = false
    @State private var showSettings = false
    @State private var showSearch = false
    @State private var showNotes = false
    @State private var showListen = false
    @StateObject private var narrator = YUENarrator()
    // 937 阅读器全修状态
    @State private var sliderChapter937: Double? = nil
    @State private var styleFont937: Double = 0          // 防抖后的字号（0=未初始化用现值）
    @State private var styleLine937: Double = -1
    @State private var styleTask937: Task<Void, Never>?
    @State private var didRestore937 = false
    @State private var restoredChapter937 = -1
    @State private var restoredOffset937: Double = 0
    @State private var moved937 = false
    @State private var suppressFinished937 = false
    @State private var lastActive937 = Date.now
    @State private var page937 = 1
    @State private var pages937 = 0
    @State private var externalURL937: URL? = nil
    @State private var notice937: String? = nil
    @State private var noticeTask937: Task<Void, Never>?
    @State private var onNonSpine937 = false
    @State private var anchor937: String? = nil
    // 941 go(to:) 事务：加载成功才落进度，失败回滚到出发章并明说。
    // 原 go 立刻写进度+换章态，目标章文件缺失/加载失败时进度已记到
    // 打不开的章、下次打开还落在坏章。
    @State private var pendingGo941: PendingGo941? = nil
    @State private var pendingGoTask941: Task<Void, Never>? = nil

    private var current: YUEChapter {
        book.chapters.indices.contains(chapter) ? book.chapters[chapter]
            : (book.chapters.first ?? YUEChapter(id: 0, title: book.title, text: "", href: nil))   // 936 空章节不崩
    }
    private var accent: Color { Color.bookAccent(book, dark: theme.isDark) }
    private var style: YUEEPUBStyle {
        // 937 字号/行距防抖：滑杆拖动中不逐格注入 CSS 重排，停手后一次生效
        YUEEPUBStyle(theme: theme, font: font, customFontName: customFontName,
                  fontSize: styleFont937 > 0 ? styleFont937 : fontSize,
                  lineSpacing: styleLine937 >= 0 ? styleLine937 : lineSpacing,
                  letterSpacing: letterSpacing, margin: pageMargin, paged: mode == .page)
    }

    // 958 内联 Binding 抽显式类型计算属性（减 body 类型推断负担，逻辑不变）
    private var externalURLBinding958: Binding<Bool> {
        Binding<Bool>(get: { externalURL937 != nil }, set: { if !$0 { externalURL937 = nil } })
    }

    // 958 内联 Binding 抽显式类型计算属性（减 body 类型推断负担，逻辑不变）
    private var chapterSliderBinding958: Binding<Double> {
        Binding<Double>(get: { sliderChapter937 ?? Double(chapter) }, set: { sliderChapter937 = $0 })
    }

    var body: some View {
        ZStack {
            theme.bg.ignoresSafeArea()
            webLayer958

            pageFooter958

            nonSpineReturn958

            noticeLayer958

            if chrome { chromeOverlay.transition(.opacity) }

            loadErrorLayer958

            miniPlayerLayer958
        }
        .onAppear { onAppear958() }
        .statusBarHidden(!chrome)
        .tint(accent)
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .animation(.easeOut(duration: 0.2), value: chrome)
        .animation(.easeOut(duration: 0.25), value: narrator.isActive)
        .background {
            shortcutButtons958
            .opacity(0).allowsHitTesting(false)
        }
        .sheet(isPresented: $showListen) {
            YUEListenView(narrator: narrator, book: book, chapterTitle: current.displayTitle491)
                .dynamicTypeSize(.large)
                .sheetSize623(.fixed)   // 623 固定62%可上拉large
        }
        .sheet(isPresented: $showSearch) {
            YUEBookSearchSheet(book: book) { hit in searchHit958(hit) }
            .dynamicTypeSize(.large)
        }
        .sheet(isPresented: $showNotes) {
            YUENotesSheet(book: book) { h in noteGo958(h) }
            .dynamicTypeSize(.large)
        }
        .onReceive(tick) { _ in tick958() }
        .onChange(of: fontSize) { _, _ in scheduleStyle937() }
        .onChange(of: lineSpacing) { _, _ in scheduleStyle937() }
        // 937 外链明说再打开（原点外链静默无反应像假钮）
        .confirmationDialog("打开外部链接？", isPresented: externalURLBinding958,
            titleVisibility: .visible) {
            Button("打开") {
                if let u = externalURL937 { UIApplication.shared.open(u) }
                externalURL937 = nil
            }
            Button("取消", role: .cancel) { externalURL937 = nil }
        } message: {
            Text(externalURL937?.absoluteString ?? "")
        }
        .onChange(of: chapter) { _, _ in narrator.nowPlaying = (book.title, current.displayTitle491) } // 491 锁屏章节名同样清理
        .onDisappear { onDisappear958() }
    }

    private func onAppear958() {
        migrateFormatPrefs937()
        if !didRestore937 { didRestore937 = true; restore() }
        // 936 打开先亮工具栏 2.5 秒让退出钮可达（封面页点按曾唤不出、用户以为没法退出），之后自动收起
        chrome = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if !showTOC && !showSettings && !showSearch && !showNotes && !showListen { chrome = false }
        }
    }

    private func searchHit958(_ hit: YUESearchHit) -> Bool {
            // 937 定位失败明说：章号越界/锚点不在本章正文就报失败，搜索页弹窗不关
            guard book.chapters.indices.contains(hit.chapter) else { return false }
            let anchorText937 = hit.anchor.trimmingCharacters(in: .whitespaces)
            let chapterText937 = book.chapters[hit.chapter].text
            guard !anchorText937.isEmpty,
                  chapterText937.contains(String(anchorText937.prefix(8))) else { return false }
            go(to: hit.chapter, viaJump937: true, find941: anchorText937)   // 941 同 go 事务：加载失败回滚
            return true
    }

    private func noteGo958(_ h: YUEHighlight) {
            // 937 笔记跳原文：章号防护 + 短键定位（长句跨节点 window.find 易不中）
            guard book.chapters.indices.contains(h.chapter) else { return }
            go(to: h.chapter, viaJump937: true,
               find941: String((h.text.components(separatedBy: "\n").first ?? h.text)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\u{3000} \t")).prefix(12)))   // 941 同 go 事务
    }

    private func tick958() {
        // 937 挂机不计时：前台且 3 分钟内有操作才记；听书播放中照记
        if narrator.isPlaying || (scenePhase == .active && Date.now.timeIntervalSince(lastActive937) < 180) {
            stats.add(seconds: 15)
        }
    }

    private func onDisappear958() {
        styleTask937?.cancel()
        noticeTask937?.cancel()
        pendingGoTask941?.cancel()
        if narrator.isActive { library.update(book, chapter: chapter, offset: currentRatio851) }
        narrator.stop()   // 937 关阅读器必停听书
    }

    // 958 显式类型计算属性（减 webLayer 内联表达式推断，值不变）
    private var epubHighlights958: [YUEHighlight] {
        (library.highlights[book.id] ?? []).filter { $0.chapter == chapter }
    }
    private var epubFollowText958: String {
        narrator.isActive ? narrator.current.replacingOccurrences(of: "\u{2029}", with: "") : ""
    }

    // 958 拆大 body 避 swift-frontend 崩：以下各层原样搬出，布局/颜色/功能不变
    @ViewBuilder private var webLayer958: some View {
        if ready {
            YUEEPUBWebView(book: book, chapter: chapter, startRatio: startRatio, findText: findText,
                        jumpToken: jumpToken, style: style, conversion: conversion, anchor937: anchor937,
                        highlights851: epubHighlights958,
                        followText851: epubFollowText958,
                        followStyle851: followStyle851,
                        onTapCenter: onTapCenter963,
                        onScroll: onScroll963,
                        onReachEnd: onReachEnd963,
                        onPrevChapter: onPrevChapter963,
                        onNextChapter: onNextChapter963,
                        onOpenChapter: onOpenChapter963,
                        onExternalLink937: onExternalLink963,
                        onNotice937: onNotice963,
                        onNonSpine937: onNonSpine963,
                        onPageInfo937: onPageInfo963,
                        onLoadError: onLoadError963,
                        onLoadSuccess941: onLoadSuccess963,
                        onHighlight: onHighlight963)
                .ignoresSafeArea(edges: .bottom)
        }
    }


    // 963 回调抽命名方法（原 13 个内联闭包直接给 @State 赋值，与桥接页 frontend 崩同型；逻辑不变）
    private func onTapCenter963() { lastActive937 = .now; chrome.toggle() }
    private func onScroll963(_ c: Int, _ ratio: Double) {
        currentRatio851 = ratio
        if moved937 || c != restoredChapter937 || abs(ratio - restoredOffset937) >= 0.02 {
            moved937 = true
            lastActive937 = .now
            library.update(book, chapter: c, offset: ratio)
        }
    }
    private func onReachEnd963(_ c: Int) {
        if c == book.chapters.count - 1 && moved937 && !suppressFinished937 { stats.markFinished(book) }
    }
    private func onPrevChapter963() { if chapter > 0 { go(to: chapter - 1, atEnd: mode == .page) } }
    private func onNextChapter963() {
        if chapter + 1 < book.chapters.count { go(to: chapter + 1) }
        else if chapter == book.chapters.count - 1 {
            suppressFinished937 = false
            stats.markFinished(book)
        }
    }
    private func onOpenChapter963(_ idx: Int, _ anchor: String?) { go(to: idx, viaJump937: true); anchor937 = anchor }
    private func onExternalLink963(_ u: URL) { externalURL937 = u }
    private func onNotice963(_ t: String) { showNotice937(t) }
    private func onNonSpine963(_ b: Bool) { onNonSpine937 = b }
    private func onPageInfo963(_ pg: Int, _ pgs: Int) { page937 = pg; pages937 = pgs }
    private func onLoadError963(_ msg941: String) {
        if msg941.isEmpty { loadError936 = nil }
        else if pendingGo941 != nil {
            let target941 = pendingGo941!.targetChapter
            rollbackGo941()
            showNotice937("第 \(target941 + 1) 章没打开，已回到原来的位置")
        } else { loadError936 = msg941 }
    }
    private func onLoadSuccess963(_ loaded941: Int) { commitGo941(loaded941) }
    private func onHighlight963(_ c: Int, _ text: String) {
        library.addHighlight(to: book, chapter: c, text: text)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    @ViewBuilder private var pageFooter958: some View {
        // 937 页码页脚（原 EPUB 无页脚）：分页显章内页码，滚动显章号+百分比
        if ready && !chrome && loadError936 == nil && !book.chapters.isEmpty {
            VStack {
                Spacer()
                HStack {
                    Text(current.displayTitle491).lineLimit(1)
                    Spacer()
                    Text(mode == .page && pages937 > 0
                         ? "第 \(page937) / \(pages937) 页 · 第 \(chapter + 1) / \(book.chapters.count) 章"
                         : "第 \(chapter + 1) / \(book.chapters.count) 章 · \(Int(currentRatio851 * 100))%")
                        .monospacedDigit()
                }
                .font(.caption2).foregroundStyle(theme.fg.opacity(0.45))
                .padding(.horizontal, 20).padding(.bottom, 8)
            }
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder private var nonSpineReturn958: some View {
        // 937 非 spine 页（脚注/版权页等）返回正文入口，不再进去出不来
        if onNonSpine937 && loadError936 == nil {
            VStack {
                Spacer()
                Button {
                    onNonSpine937 = false
                    anchor937 = nil
                    startRatio = currentRatio851   // 937 回到点脚注前的位置，不回章首
                    jumpToken += 1   // 强制重载当前章
                } label: {
                    Label("返回正文", systemImage: "arrow.uturn.backward")
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 16).frame(height: 38)
                }
                .glass(in: Capsule(), tint: Color(red: 1.0, green: 0.85, blue: 0.72).opacity(0.35), interactive: true)
                .foregroundStyle(theme.isDark ? .primary : Color(red: 0.30, green: 0.20, blue: 0.12))
                .padding(.bottom, 44)
            }
        }
    }

    @ViewBuilder private var noticeLayer958: some View {
        // 937 轻提示（外链/转换失败等明说，不静默）
        if let notice937 {
            VStack {
                Spacer()
                Text(notice937).font(.system(size: 13)).foregroundStyle(theme.fg)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .glass(in: Capsule(), tint: Color(red: 1.0, green: 0.85, blue: 0.72).opacity(0.35))
                    .padding(.bottom, 86).padding(.horizontal, 24)
            }
            .allowsHitTesting(false).transition(.opacity)
        }
    }

    @ViewBuilder private var loadErrorLayer958: some View {
        // 936 加载失败/无章节：明说原因，关闭与下一章都可达，不再空白卡死
        if let loadError936 {
            VStack(spacing: 14) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 34)).foregroundStyle(.secondary)
                Text(loadError936).font(.system(size: 14)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 32)
                HStack(spacing: 12) {
                    Button("关闭") { dismiss() }
                    if chapter + 1 < book.chapters.count {
                        Button("下一章") { loadError936 = nil; go(to: chapter + 1) }
                    }
                }
                .font(.system(size: 15, weight: .semibold))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.bg.ignoresSafeArea())
        }
    }

    @ViewBuilder private var miniPlayerLayer958: some View {
        if narrator.isActive && !chrome {
            VStack { Spacer(); YUEMiniPlayer(narrator: narrator, chapterTitle: current.displayTitle491) { showListen = true } }
                .padding(.bottom, 28)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var shortcutButtons958: some View {
        Group {
            Button("") { toggleBookmark() }.keyboardShortcut("b")
            Button("") { showTOC = true; chrome = true }.keyboardShortcut("t")
            Button("") { showSearch = true }.keyboardShortcut("f")
            Button("") { startListening() }.keyboardShortcut("l")
            Button("") { fontSize = min(30, fontSize + 1) }.keyboardShortcut("+")
            Button("") { fontSize = max(14, fontSize - 1) }.keyboardShortcut("-")
            Button("") { chrome = false }.keyboardShortcut(.escape, modifiers: [])
        }
    }

    // MARK: 工具栏（与 TXT 阅读器同款：左上圆形关闭 + 居中书名，底部悬浮毛玻璃面板）

    private var chromeOverlay: some View {
        VStack(spacing: 0) {
            ZStack {
                VStack(spacing: 2) {
                    Text(book.title).font(.system(.subheadline, design: .serif).weight(.semibold))
                    Text(current.displayTitle491).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 100)
                HStack {
                    circleButton("xmark") { narrator.stop(); dismiss() }   // 937 先停听书再关
                    Spacer()
                    circleButton("magnifyingglass") { showSearch = true }
                    circleButton("highlighter") { showNotes = true }
                    .accessibilityLabel("笔记")
                    // 1.23.419 书签标识在笔记旁，可点加/取消本章书签（EPUB 按章记，目录书签里打开）
                    circleButton(isBookmarked ? "bookmark.fill" : "bookmark", active: isBookmarked) { toggleBookmark() }
                        .accessibilityLabel(isBookmarked ? "取消书签" : "添加书签")
                }
            }
            .padding(.horizontal, 16).padding(.top, 6)

            Spacer()

            VStack(spacing: 11) {
                HStack(spacing: 12) {
                    Button("上一章") { if chapter > 0 { go(to: chapter - 1) } }
                        .disabled(chapter == 0)
                    // 937 章节滑杆防抖：拖动只预览，松手才加载目标章（原逐格换章重载 WebView）
                    Slider(value: chapterSliderBinding958,
                        in: 0...Double(max(book.chapters.count - 1, 1)), step: 1,
                        onEditingChanged: sliderEditing963)
                        .tint(Color(red: 0.92, green: 0.58, blue: 0.36))
                        .disabled(book.chapters.count <= 1)
                    Button("下一章") { if chapter + 1 < book.chapters.count { go(to: chapter + 1) } }
                        .disabled(chapter + 1 >= book.chapters.count)
                }
                .font(.footnote)
                if let v = sliderChapter937, book.chapters.indices.contains(Int(v.rounded())) {
                    Text(book.chapters[Int(v.rounded())].displayTitle491)
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack {
                    bottomButton("book", "目录") { showTOC = true }
                        .popover(isPresented: $showTOC, arrowEdge: .bottom) {
                            YUETOCSheet(book: book, current: chapter,
                                     go: tocGo963, open: tocOpen963)   // 851 书签回章内位置，不再章首
                                .dynamicTypeSize(.large)
                                .yueReaderPopover446(idealWidth: 400, minHeight: 520)
                                .sheetSize623(.fixed)   // 623 固定62%可上拉large
                        }
                    bottomButton(theme.isDark ? "sun.max" : "moon", theme.isDark ? "日间" : "夜间") {
                        theme = theme.isDark ? .paper : .night
                    }
                    bottomButton("headphones", "听书") { startListening() }
                    bottomButton("slider.horizontal.3", "设置") { showSettings = true }
                        .popover(isPresented: $showSettings, arrowEdge: .bottom) {
                            YUEReaderSettings(fontSize: $fontSize, lineSpacing: $lineSpacing, theme: $theme, mode: $mode,
                                           font: $font, conversion: $conversion, accent: accent)
                                .tint(accent)
                                .dynamicTypeSize(.large)
                                .yueReaderPopover446(idealWidth: 420, minHeight: 560)
                                .sheetSize623(.fixed)   // 623 固定62%可上拉large
                                .presentationDragIndicator(.visible)
                        }
                }
            }
            .padding(.horizontal, 15).padding(.top, 11).padding(.bottom, 7)
            .background { if !theme.isDark { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(red: 0.99, green: 0.95, blue: 0.89).opacity(0.55)) } }
            .glass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), tint: Color(red: 1.0, green: 0.85, blue: 0.72).opacity(0.22))
            .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
            .padding(.horizontal, 12).padding(.bottom, 8)
        }
    }

    private func sliderEditing963(_ editing: Bool) {
        if !editing, let v = sliderChapter937 {
            sliderChapter937 = nil
            anchor937 = nil
            go(to: Int(v.rounded()), viaJump937: true)
        }
    }
    private func tocGo963(_ c: Int) { anchor937 = nil; go(to: c, viaJump937: true) }
    private func tocOpen963(_ m: YUEBookmark) {
        anchor937 = nil
        go(to: m.chapter, ratio851: m.ratio851 ?? ratioOfSnippet851(m), viaJump937: true)
    }

    /// 液态玻璃圆钮；active 时蜜桃色（如已加书签）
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

    // MARK: 书签（1.23.419，EPUB 按章：用本章纯文本做片段，与目录书签共用同一套存储）

    /// 851 当前位置附近（比例 ±2%）的书签；原按整章文本匹配，任何位置都算已加、且只记到章
    private var nearbyBookmark851: YUEBookmark? {
        (library.bookmarks[book.id] ?? []).first {
            $0.chapter == chapter && abs(($0.ratio851 ?? -1) - currentRatio851) < 0.02
        }
    }
    private var isBookmarked: Bool { nearbyBookmark851 != nil }

    private func toggleBookmark() {
        if let m = nearbyBookmark851 {
            library.deleteBookmark(m, in: book)
        } else {
            // snippet 取当前位置起的文本，比例存章内真实位置，恢复时回这里
            let text = current.text
            let off = Int(currentRatio851 * Double(text.count))
            let page851 = String(text.dropFirst(min(off, text.count)).prefix(200))
            library.toggleBookmark(in: book, chapter: chapter, chapterTitle: current.displayTitle491,
                                   page: page851.isEmpty ? text : page851, ratio851: currentRatio851)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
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

    // MARK: 逻辑

    /// 937 首次打开 EPUB 时把旧共用夜间/翻页迁到 EPUB 专属键，之后与 TXT/PDF 互不串
    private func migrateFormatPrefs937() {
        let d = UserDefaults.standard
        if d.object(forKey: "theme.epub937") == nil,
           let raw = d.string(forKey: "theme"), let t = YUEReaderTheme(rawValue: raw) { theme = t }
        if d.object(forKey: "mode.epub937") == nil,
           let raw = d.string(forKey: "mode"), let m = YUEReadMode(rawValue: raw) { mode = m }
    }

    private func scheduleStyle937() {
        styleTask937?.cancel()
        styleTask937 = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            styleFont937 = fontSize
            styleLine937 = lineSpacing
        }
    }

    private func showNotice937(_ text: String) {
        notice937 = text
        noticeTask937?.cancel()
        noticeTask937 = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.6))
            if !Task.isCancelled { notice937 = nil }
        }
    }

    private func restore() {
        let p = library.progress(of: book)
        chapter = book.chapters.isEmpty ? 0 : max(0, min(p.chapter, book.chapters.count - 1))
        // 937 打开不写进度顶最近；offset 钳 0...1
        startRatio = min(max(p.offset, 0), 1)
        currentRatio851 = startRatio
        restoredChapter937 = chapter
        restoredOffset937 = startRatio
        lastActive937 = .now
        ready = true
    }

    /// atEnd：分页时往前翻到上一章，停在上一章最后一页
    /// viaJump937：滑杆/目录/链接跳章（跳末章不算读完）；顺序翻章不带标记
    private func go(to c: Int, atEnd: Bool = false, ratio851: Double? = nil, viaJump937: Bool = false,
                    find941: String? = nil) {
        guard !book.chapters.isEmpty else { return }
        let target941 = max(0, min(c, book.chapters.count - 1))
        let ratio941 = min(max(ratio851 ?? (atEnd ? 1 : 0), 0), 1)
        jumpToken += 1   // 851 同章书签跳转也要重定位（原只换章才 load）
        // 941 记出发快照，进度等加载成功（commitGo941）才落；连跳时
        // 出发点仍是上一次未落账事务的出发章，不把中间坏章当回滚点
        pendingGo941 = PendingGo941(token: jumpToken, targetChapter: target941, targetRatio: ratio941,
                                    prevChapter: pendingGo941?.prevChapter ?? chapter,
                                    prevRatio: pendingGo941?.prevRatio ?? currentRatio851,
                                    prevMoved: pendingGo941?.prevMoved ?? moved937,
                                    prevSuppressFinished: pendingGo941?.prevSuppressFinished ?? suppressFinished937)
        chapter = target941
        startRatio = ratio941
        currentRatio851 = startRatio
        findText = find941
        anchor937 = nil   // 937 旧锚点不带进下一章（链接跳章在 go 后重新赋值）
        moved937 = true
        lastActive937 = .now
        suppressFinished937 = viaJump937 && chapter == book.chapters.count - 1
        onNonSpine937 = false
        // 941 加载挂死兜底：15 秒没成功也没失败就回滚明说，不无限停在
        // 未落账的章（繁简副本生成慢的超大章可能误触发，回滚后可再跳）
        pendingGoTask941?.cancel()
        let token941 = jumpToken
        pendingGoTask941 = Task { @MainActor in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, pendingGo941?.token == token941 else { return }
            rollbackGo941()
            showNotice937("这一章加载太久，已回到原来的位置")
        }
    }

    /// 941 目标章加载成功才落进度
    private func commitGo941(_ loadedChapter941: Int) {
        guard let p941 = pendingGo941, p941.targetChapter == loadedChapter941 else { return }
        pendingGo941 = nil
        pendingGoTask941?.cancel(); pendingGoTask941 = nil
        library.update(book, chapter: p941.targetChapter, offset: p941.targetRatio)
    }

    /// 941 加载失败/超时：整组回滚出发章并重载它，进度从未写过目标章
    private func rollbackGo941() {
        guard let p941 = pendingGo941 else { return }
        pendingGo941 = nil
        pendingGoTask941?.cancel(); pendingGoTask941 = nil
        chapter = p941.prevChapter
        startRatio = p941.prevRatio
        currentRatio851 = p941.prevRatio
        findText = nil
        anchor937 = nil
        moved937 = p941.prevMoved
        suppressFinished937 = p941.prevSuppressFinished
        onNonSpine937 = false
        loadError936 = nil
        jumpToken += 1   // 强制重载出发章（目标章可能已把页面弄成空白/错误页）
    }

    /// 851 旧书签无比例：按 snippet 在章文本中的位置估比例
    private func ratioOfSnippet851(_ m: YUEBookmark) -> Double {
        guard book.chapters.indices.contains(m.chapter) else { return 0 }
        let text = book.chapters[m.chapter].text
        guard !text.isEmpty, let r = text.range(of: String(m.snippet.prefix(12))) else { return 0 }
        return Double(text.distance(from: text.startIndex, to: r.lowerBound)) / Double(text.count)
    }

    private func narratorNext963() -> String? {
        guard chapter + 1 < book.chapters.count else { return nil }
        go(to: chapter + 1)
        return YUEChineseConverter.convert(current.text, mode: conversion)
    }
    private func narratorRestart963() -> String? {
        go(to: 0)
        return YUEChineseConverter.convert(current.text, mode: conversion)
    }
    private func startListening() {
        guard !current.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showNotice937("本章暂无正文，无法听书")
            return
        }
        moved937 = true
        lastActive937 = .now
        chrome = false
        narrator.nowPlaying = (book.title, current.displayTitle491) // 491 锁屏章节名同样清理
        narrator.onChapterEnd = narratorNext963
        narrator.onBookRestart = narratorRestart963
        // 851 从当前页/滚动位置开始读（原 from:nil 永远章首重读），跟读高亮滚动见 followText851
        let full851 = YUEChineseConverter.convert(current.text, mode: conversion)
        let prefix851 = String(full851.prefix(Int(currentRatio851 * Double(full851.count))))
        narrator.start(text: full851, fromSentenceIndex851: YUENarrator.split(prefix851).count)
        showListen = true
    }
}
