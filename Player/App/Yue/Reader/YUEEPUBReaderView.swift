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
                        onTapCenter: { lastActive937 = .now; chrome.toggle() },
                        onScroll: { c, ratio in
                            currentRatio851 = ratio
                            // 937 打开不顶最近：停在恢复位置不写，真滚动/翻页后才写
                            if moved937 || c != restoredChapter937 || abs(ratio - restoredOffset937) >= 0.02 {
                                moved937 = true
                                lastActive937 = .now
                                library.update(book, chapter: c, offset: ratio)
                            }
                        },
                        onReachEnd: { c in
                            // 937 跳末章/打开即在章末不假读完
                            if c == book.chapters.count - 1 && moved937 && !suppressFinished937 {
                                stats.markFinished(book)
                            }
                        },
                        onPrevChapter: { if chapter > 0 { go(to: chapter - 1, atEnd: mode == .page) } },
                        onNextChapter: {
                            if chapter + 1 < book.chapters.count { go(to: chapter + 1) }
                            else if chapter == book.chapters.count - 1 {
                                suppressFinished937 = false   // 937 在末章末尾再翻一页=明确读完
                                stats.markFinished(book)
                            }
                        },
                        onOpenChapter: { idx, anchor in go(to: idx, viaJump937: true); anchor937 = anchor },
                        onExternalLink937: { externalURL937 = $0 },
                        onNotice937: { showNotice937($0) },
                        onNonSpine937: { onNonSpine937 = $0 },
                        onPageInfo937: { pg, pgs in page937 = pg; pages937 = pgs },
                        onLoadError: { msg941 in
                            if msg941.isEmpty { loadError936 = nil }
                            else if pendingGo941 != nil {
                                // 941 目标章加载失败：回滚出发章+明说，不落坏进度、不弹死胡同
                                let target941 = pendingGo941!.targetChapter
                                rollbackGo941()
                                showNotice937("第 \(target941 + 1) 章没打开，已回到原来的位置")
                            } else { loadError936 = msg941 }
                        },
                        onLoadSuccess941: { loaded941 in commitGo941(loaded941) },
                        onHighlight: { c, text in
                            library.addHighlight(to: book, chapter: c, text: text)
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                        })
                .ignoresSafeArea(edges: .bottom)
        }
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
                        onEditingChanged: { editing in
                            if !editing, let v = sliderChapter937 {
                                sliderChapter937 = nil
                                anchor937 = nil
                                go(to: Int(v.rounded()), viaJump937: true)
                            }
                        })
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
                                     go: { anchor937 = nil; go(to: $0, viaJump937: true) },
                                     open: { m in anchor937 = nil; go(to: m.chapter, ratio851: m.ratio851 ?? ratioOfSnippet851(m), viaJump937: true) })   // 851 书签回章内位置，不再章首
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

    private func startListening() {
        guard !current.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showNotice937("本章暂无正文，无法听书")
            return
        }
        moved937 = true
        lastActive937 = .now
        chrome = false
        narrator.nowPlaying = (book.title, current.displayTitle491) // 491 锁屏章节名同样清理
        narrator.onChapterEnd = {
            guard chapter + 1 < book.chapters.count else { return nil }
            go(to: chapter + 1)
            return YUEChineseConverter.convert(current.text, mode: conversion)
        }
        narrator.onBookRestart = {           // 循环「全书」：读完最后一章回到第一章
            go(to: 0)
            return YUEChineseConverter.convert(current.text, mode: conversion)
        }
        // 851 从当前页/滚动位置开始读（原 from:nil 永远章首重读），跟读高亮滚动见 followText851
        let full851 = YUEChineseConverter.convert(current.text, mode: conversion)
        let prefix851 = String(full851.prefix(Int(currentRatio851 * Double(full851.count))))
        narrator.start(text: full851, fromSentenceIndex851: YUENarrator.split(prefix851).count)
        showListen = true
    }
}

// MARK: - WKWebView 封装

/// 带「高亮」菜单的 WKWebView
final class YUEYueEPUBWebView: WKWebView {
    var onHighlight: (() -> Void)?
    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        let item = UIAction(title: "高亮", image: UIImage(systemName: "highlighter")) { [weak self] _ in self?.onHighlight?() }
        builder.insertChild(UIMenu(title: "", options: .displayInline, children: [item]), atStartOfMenu: .standardEdit)
    }
}

struct YUEEPUBWebView: UIViewRepresentable {
    let book: YUEBook
    let chapter: Int
    let startRatio: Double
    let findText: String?
    let jumpToken: Int
    let style: YUEEPUBStyle
    let conversion: YUEConversionMode
    var anchor937: String? = nil   // 937 章内锚点（同章/跨章链接 #fragment）
    var highlights851: [YUEHighlight] = []      // 851 本章高亮（渲染+改色生效）
    var followText851: String = ""              // 851 听书当前句（跟读高亮滚动）
    var followStyle851: YUEFollowStyle = .background
    var onTapCenter: () -> Void
    var onScroll: (Int, Double) -> Void
    var onReachEnd: (Int) -> Void
    var onPrevChapter: () -> Void
    var onNextChapter: () -> Void
    var onOpenChapter: (Int, String?) -> Void
    var onExternalLink937: (URL) -> Void = { _ in }
    var onNotice937: (String) -> Void = { _ in }
    var onNonSpine937: (Bool) -> Void = { _ in }
    var onPageInfo937: (Int, Int) -> Void = { _, _ in }
    var onLoadError: (String) -> Void = { _ in }   // 936
    var onLoadSuccess941: (Int) -> Void = { _ in }   // 941 spine 章加载成功回报（go 落进度用）
    var onHighlight: (Int, String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> YUEYueEPUBWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(YUEYueWeakScriptHandler(context.coordinator), name: "yue")
        config.userContentController.addUserScript(
            WKUserScript(source: Self.bridgeJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let wv = YUEYueEPUBWebView(frame: .zero, configuration: config)
        wv.isOpaque = false
        wv.navigationDelegate = context.coordinator
        wv.scrollView.contentInsetAdjustmentBehavior = .always
        wv.onHighlight = { [weak coord = context.coordinator] in coord?.highlightSelection() }
        context.coordinator.webView = wv
        // 936 点按/滑动改原生手势接管：原靠页面内 JS click/touchend，封面章（图片/SVG/链接包裹）
        // 与分页滚动手势下 click/touchend 会被吞，翻不了页、工具栏也唤不出，整页卡死。
        // 原生手势与 WebView 内部手势同时识别、不取消触摸，链接与选字照常（点前查 JS 状态避让）。
        let tap936 = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap936(_:)))
        tap936.delegate = context.coordinator
        tap936.cancelsTouchesInView = false
        wv.addGestureRecognizer(tap936)
        for dir in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe936 = UISwipeGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSwipe936(_:)))
            swipe936.direction = dir
            swipe936.delegate = context.coordinator
            swipe936.cancelsTouchesInView = false
            wv.addGestureRecognizer(swipe936)
        }
        return wv
    }

    func updateUIView(_ wv: YUEYueEPUBWebView, context: Context) {
        let c = context.coordinator
        c.parent = self
        let bg = UIColor(style.theme.bg)
        wv.backgroundColor = bg
        wv.scrollView.backgroundColor = bg
        c.setPaged(style.paged)
        if chapter != c.loadedChapter || conversion != c.loadedConversion || jumpToken != c.lastJump {
            let jumped851 = jumpToken != c.lastJump
            c.lastJump = jumpToken
            c.load(chapter: chapter, forceRatio851: jumped851 ? startRatio : nil)
        } else if style != c.appliedStyle {
            c.applyStyle()
            c.applyHighlights851()   // 851 样式重注入后高亮/跟读别丢
            c.applyFollow851()
        } else {
            c.applyHighlights851()   // 851 内部按签名判变，改色/新增立即生效
            c.applyFollow851()
        }
    }

    static func dismantleUIView(_ wv: YUEYueEPUBWebView, coordinator: Coordinator) {
        wv.configuration.userContentController.removeScriptMessageHandler(forName: "yue")
    }

    /// 滚动上报进度；点左右 30% 翻一屏，到顶/底再点换章；点中间呼出工具栏
    /// 1.23.271：分页时（window.__yuePaged）横向一屏一页，左右滑 / 点左右翻页，首页右滑、末页左滑换章
    static let bridgeJS = """
    (function(){
      var post=function(m){ window.webkit.messageHandlers.yue.postMessage(m); };
      window.__yuePost937=post;   // 937 原生侧 JS 回报（定位失败等）
      var paged=function(){ return window.__yuePaged===true; };
      var W=function(){ return window.innerWidth; };
      var maxY=function(){ return document.documentElement.scrollHeight-window.innerHeight; };
      var maxX=function(){ return Math.max(0, document.documentElement.scrollWidth-W()); };
      var ratio=function(){ if(paged()){ var m=maxX(); return m>0?window.scrollX/m:1; } var h=maxY(); return h>0?window.scrollY/h:1; };
      window.__yueGo=function(r){
        if(paged()){ var w=W(), m=maxX(); var x=Math.min(Math.round(r*m/w)*w, Math.ceil(m/w)*w); window.scrollTo(Math.max(0,x),0); }
        else { window.scrollTo(0,maxY()*r); }
      };
      window.__yueSnap=function(){ if(paged()){ var w=W(); window.scrollTo(Math.round(window.scrollX/w)*w,0); } };
      // 937 章内页码（分页模式）：当前页/总页数随滚动上报给页脚
      window.__yuePageInfo937=function(){
        if(paged()){ var w=W(); return {page:Math.round(window.scrollX/w)+1,
          pages:Math.max(1,Math.ceil(document.documentElement.scrollWidth/w))}; }
        return {page:1,pages:1};
      };
      window.__yuePostPage937=function(){ var i=window.__yuePageInfo937();
        post({type:'scroll',ratio:ratio(),page:i.page,pages:i.pages}); };
      var t=null;
      window.addEventListener('scroll',function(){ clearTimeout(t); t=setTimeout(function(){
        window.__yuePostPage937();
      },250);});
      window.addEventListener('resize',function(){ setTimeout(window.__yueSnap,60); });
      // 851 高亮/跟读：把文本节点里的目标句包进 <mark>（原 EPUB 高亮只存不显、跟读无渲染）
      window.__yueUnwrap851=function(cls){
        document.querySelectorAll('mark.'+cls).forEach(function(m){
          var p=m.parentNode; if(!p) return;
          while(m.firstChild) p.insertBefore(m.firstChild,m);
          p.removeChild(m); p.normalize();
        });
      };
      window.__yueWrap851=function(needle,cls,css){
        if(!needle || !document.body) return null;
        var walker=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT);
        var node;
        while(node=walker.nextNode()){
          if(node.parentElement && node.parentElement.closest('mark.'+cls)) continue;
          var idx=node.nodeValue.indexOf(needle);
          if(idx>=0){
            var r=document.createRange();
            r.setStart(node,idx); r.setEnd(node,idx+needle.length);
            var m=document.createElement('mark'); m.className=cls; m.style.cssText=css;
            try{ r.surroundContents(m); }catch(e){ return null; }
            return m;
          }
        }
        return null;
      };
      window.__yueHL851=function(list){
        window.__yueUnwrap851('yue-hl851');
        (list||[]).forEach(function(it){
          var css='background:'+it.c+';color:inherit;border-radius:2px;padding:0 1px;';
          var parts=String(it.t||'').split('\n');
          for(var i=0;i<parts.length;i++){
            var t=parts[i].trim();
            if(t.length>=2 && window.__yueWrap851(t,'yue-hl851',css)) break;
            if(t.length>24 && window.__yueWrap851(t.slice(0,24),'yue-hl851',css)) break;
          }
        });
      };
      window.__yueFollow851=function(text,style){
        window.__yueUnwrap851('yue-follow851');
        if(!text) return;
        var css = style==='underline'
          ? 'background:transparent;color:inherit;text-decoration:underline;text-decoration-thickness:2px;text-underline-offset:3px;'
          : 'background:rgba(230,150,80,0.38);color:inherit;border-radius:2px;padding:0 1px;';
        var m=window.__yueWrap851(text,'yue-follow851',css) || window.__yueWrap851(text.slice(0,18),'yue-follow851',css);
        if(m){ m.scrollIntoView({block:'center',behavior:'smooth'});
               if(window.__yueSnap) setTimeout(window.__yueSnap,380); }
      };
      // 936 原生手势查状态/翻页：链接与选字避让，封面图片/SVG 不再吞点按
      window.__yueState936=function(x,y){
        var el=document.elementFromPoint(x,y);
        var a=el&&el.closest?el.closest('a'):null;
        var sel=window.getSelection();
        return JSON.stringify({link:!!(a&&a.getAttribute('href')),
          sel:!!(sel&&sel.toString().length>0), paged:paged(),
          atStart:paged()?window.scrollX<=2:window.scrollY<=2,
          atEnd:paged()?window.scrollX>=maxX()-2:window.scrollY>=maxY()-2});
      };
      // 937 同章/跨章锚点定位（脚注回跳、目录锚点）
      window.__yueAnchor937=function(id){
        var el=document.getElementById(id);
        if(!el){ var list=document.getElementsByName(id); if(list.length) el=list[0]; }
        if(!el) return false;
        el.scrollIntoView({block:'start'});
        if(window.__yueSnap) setTimeout(window.__yueSnap,60);
        setTimeout(function(){ if(window.__yuePostPage937) window.__yuePostPage937(); },320);
        return true;
      };
      window.__yueTurn936=function(dir){
        if(paged()){
          var w=W();
          if(dir<0){ if(window.scrollX<=2) return 'prev';
            window.scrollTo({left:Math.max(0,Math.round(window.scrollX/w)*w-w),top:0,behavior:'smooth'}); return 'turned'; }
          if(window.scrollX>=maxX()-2) return 'next';
          window.scrollTo({left:Math.round(window.scrollX/w)*w+w,top:0,behavior:'smooth'}); return 'turned';
        }
        if(dir<0){ if(window.scrollY<=2) return 'prev';
          window.scrollBy({top:-window.innerHeight*0.88,behavior:'smooth'}); return 'turned'; }
        if(window.scrollY>=maxY()-2) return 'next';
        window.scrollBy({top:window.innerHeight*0.88,behavior:'smooth'}); return 'turned';
      };
    })();
    """

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler, UIGestureRecognizerDelegate {
        var parent: YUEEPUBWebView
        weak var webView: YUEYueEPUBWebView?
        var loadedChapter = -1
        var loadedConversion: YUEConversionMode = .none
        var lastJump = -1
        var appliedStyle: YUEEPUBStyle?
        private var lastRatio: Double = 0
        private var lastHLSig851 = "\u{1}"        // 851 已渲染高亮签名
        private var lastFollowSig851 = "\u{1}"    // 851 已渲染跟读句签名
        private var pendingRatio: Double = 0
        private var pendingFind: String?
        private var pendingAnchor937: String?
        private var nonSpine937 = false       // 937 当前是非 spine 页（脚注等），不写进度/不换章
        private var loadSeq937 = 0            // 937 后台繁简副本生成序号，过期结果不加载

        init(_ p: YUEEPUBWebView) { parent = p }

        private var paged: Bool?
        /// 分页：横向整屏分页滚动，不留安全区内边距（边距由 CSS 给）；滚动：原设置
        func setPaged(_ on: Bool) {
            guard paged != on, let sv = webView?.scrollView else { return }
            paged = on
            sv.isPagingEnabled = on
            sv.contentInsetAdjustmentBehavior = on ? .never : .always
            sv.showsHorizontalScrollIndicator = !on
            sv.alwaysBounceVertical = !on
            sv.alwaysBounceHorizontal = on
            sv.isDirectionalLockEnabled = true
        }

        func load(chapter: Int, forceRatio851: Double? = nil) {
            let book = parent.book
            guard let wv = webView, book.chapters.indices.contains(chapter),
                  let href = book.chapters[chapter].href else {
                // 936 原静默 return = 空白页卡死无出口
                parent.onLoadError(book.chapters.isEmpty ? "这本书没有解析出章节，无法阅读。"
                                   : "这一章的文件缺失或损坏，无法打开。")
                return
            }
            if !FileManager.default.fileExists(atPath: book.directoryURL.appendingPathComponent(href).path) {
                parent.onLoadError("这一章的文件缺失或损坏，无法打开。")
                return
            }
            // 同一章重新加载（如切换繁简）时停在原位置；851 书签/搜索跳转强制到目标比例
            pendingRatio = forceRatio851 ?? (chapter == loadedChapter ? lastRatio : parent.startRatio)
            pendingFind = parent.findText
            pendingAnchor937 = parent.anchor937
            loadedChapter = chapter
            loadedConversion = parent.conversion
            nonSpine937 = false
            loadSeq937 += 1
            let seq937 = loadSeq937
            let original = book.directoryURL.appendingPathComponent(href)
            let mode937 = loadedConversion
            guard mode937 != .none else {
                wv.loadFileURL(original, allowingReadAccessTo: book.directoryURL)
                return
            }
            let conv937 = Self.convURL937(original: original, mode: mode937)
            // 937 副本失效：原文件比副本新（重导入/更新）就重新生成，原只看存在与否永远用旧副本
            if Self.isFresh937(conv: conv937, original: original) {
                wv.loadFileURL(conv937, allowingReadAccessTo: book.directoryURL)
                return
            }
            // 937 繁简副本后台生成（原主线程整章读+转换+写盘，大章打开卡一下）
            let dir937 = book.directoryURL
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let ok937 = Self.generate937(original: original, conv: conv937, mode: mode937)
                DispatchQueue.main.async {
                    guard let self, self.loadSeq937 == seq937, let wv = self.webView else { return }
                    if ok937 {
                        wv.loadFileURL(conv937, allowingReadAccessTo: dir937)
                    } else {
                        self.parent.onNotice937("繁简转换失败，已显示原文")
                        wv.loadFileURL(original, allowingReadAccessTo: dir937)
                    }
                }
            }
        }

        /// 繁简副本路径（同目录 .hans/.hant.xhtml，保证相对资源路径不变）
        static func convURL937(original: URL, mode: YUEConversionMode) -> URL {
            let suffix = mode == .toSimplified ? ".hans.xhtml" : ".hant.xhtml"
            return original.deletingLastPathComponent()
                .appendingPathComponent(original.deletingPathExtension().lastPathComponent + suffix)
        }

        static func isFresh937(conv: URL, original: URL) -> Bool {
            let fm = FileManager.default
            guard let c = (try? fm.attributesOfItem(atPath: conv.path))?[.modificationDate] as? Date,
                  let o = (try? fm.attributesOfItem(atPath: original.path))?[.modificationDate] as? Date
            else { return false }
            return c >= o
        }

        /// 后台生成繁简副本；成功 true
        static func generate937(original: URL, conv: URL, mode: YUEConversionMode) -> Bool {
            guard let data = try? Data(contentsOf: original) else { return false }
            let html = String(data: data, encoding: .utf8) ?? YUETextDecoder.decode(data).text
            let out = YUEChineseConverter.convert(html, mode: mode)
            do { try out.write(to: conv, atomically: true, encoding: .utf8); return true }
            catch { return false }
        }

        func applyStyle() {
            // 941 非 spine 页（脚注等）只注入样式、不执行 __yueGo(lastRatio)：
            // lastRatio 是正文位置，套到脚注页会把脚注滚到莫名位置
            guard let wv = webView else { return }
            appliedStyle = parent.style
            let css = parent.style.css.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "`", with: "\\`").replacingOccurrences(of: "\n", with: " ")
            let js = """
            (function(){var m=document.querySelector('meta[name=viewport]');
            if(!m){m=document.createElement('meta');m.name='viewport';(document.head||document.documentElement).appendChild(m);}
            m.content='width=device-width,initial-scale=1,maximum-scale=1,viewport-fit=cover';
            var s=document.getElementById('yue-style');
            if(!s){s=document.createElement('style');s.id='yue-style';(document.head||document.documentElement).appendChild(s);}
            s.textContent=`\(css)`;
            window.__yuePaged=\(parent.style.paged ? "true" : "false");
            \(nonSpine937 ? "" : "if(window.__yueGo){ requestAnimationFrame(function(){ window.__yueGo(\(lastRatio)); }); }")})();
            """
            wv.evaluateJavaScript(js, completionHandler: nil)
        }

        /// 851 渲染本章高亮（签名变才注入；改颜色/删高亮都走这里）
        func applyHighlights851(force: Bool = false) {
            guard let wv = webView, !nonSpine937 else { return }   // 937 非 spine 页不染高亮
            let sig = parent.highlights851.map { "\($0.id.uuidString)|\($0.colorHex)|\($0.text.count)" }.joined(separator: ",")
            guard force || sig != lastHLSig851 else { return }
            lastHLSig851 = sig
            let items: [[String: String]] = parent.highlights851.map { h in
                let r = Double((h.colorHex >> 16) & 0xFF) / 255
                let g = Double((h.colorHex >> 8) & 0xFF) / 255
                let b = Double(h.colorHex & 0xFF) / 255
                return ["t": h.text, "c": "rgba(\(Int(r * 255)),\(Int(g * 255)),\(Int(b * 255)),0.45)"]
            }
            guard let data = try? JSONSerialization.data(withJSONObject: items),
                  let json = String(data: data, encoding: .utf8) else { return }
            wv.evaluateJavaScript("window.__yueHL851 && window.__yueHL851(\(json))", completionHandler: nil)
        }

        /// 851 跟读：当前句高亮（底色/下划线按设置）并滚动到可见处
        func applyFollow851(force: Bool = false) {
            guard let wv = webView, !nonSpine937 else { return }   // 937 非 spine 页不跟读滚动
            let sig = parent.followText851 + "|" + parent.followStyle851.rawValue
            guard force || sig != lastFollowSig851 else { return }
            lastFollowSig851 = sig
            guard let data = try? JSONSerialization.data(withJSONObject: [parent.followText851]),
                  let json = String(data: data, encoding: .utf8) else { return }
            let style851 = parent.followStyle851 == .underline ? "underline" : "background"
            wv.evaluateJavaScript("window.__yueFollow851 && window.__yueFollow851(\(json)[0],'\(style851)')",
                                  completionHandler: nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.onLoadError("")   // 936 加载成功清失败态（空串=无错误，见下处理）
            if !nonSpine937 { parent.onLoadSuccess941(loadedChapter) }   // 941 go 事务落账
            let ratio = pendingRatio
            let find = pendingFind
            let anchor937 = pendingAnchor937
            pendingFind = nil
            pendingAnchor937 = nil
            if !nonSpine937 { lastRatio = ratio }   // 937 非 spine 页不覆盖正文位置
            applyStyle()
            if !nonSpine937 {
                applyHighlights851(force: true)   // 851 换章/跳转后重渲染高亮与跟读（非 spine 页不染）
                applyFollow851(force: true)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                webView.evaluateJavaScript("window.__yuePostPage937 && window.__yuePostPage937()",
                                           completionHandler: nil)   // 937 页脚页码初值
                if self.nonSpine937 {
                    // 937 非 spine 页不套用正文的锚点/查找/比例定位
                } else if let anchor937, !anchor937.isEmpty {
                    // 937 跨章锚点：落到目标元素，不停章首
                    let q = (try? JSONSerialization.data(withJSONObject: [anchor937]))
                        .flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
                    webView.evaluateJavaScript("window.__yueAnchor937 && window.__yueAnchor937(\(q)[0])",
                                               completionHandler: nil)
                } else if let find, !find.isEmpty {
                    let q = find.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "'", with: "\\'")
                    // 937 定位失败明说（原 window.find 不中静默停章首，像点了没反应）
                    webView.evaluateJavaScript(
                        "var ok937=window.find('\(q)',false,false,true);"
                        + "if(window.__yueSnap){window.__yueSnap();}"
                        + "if(!ok937 && window.__yuePost937){window.__yuePost937({type:'notice',text:'没定位到那处原文，已跳到本章开头'});}",
                        completionHandler: nil)
                } else if ratio > 0 {
                    webView.evaluateJavaScript("window.__yueGo(\(ratio))", completionHandler: nil)
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            fail941(error)
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            fail941(error)
        }
        /// 941 非 spine 页加载失败回正文并明说（原弹加载失败层且「返回
        /// 正文」被它盖住，进退两难）；spine 章失败交父层回滚/明说
        private func fail941(_ error: Error) {
            if nonSpine937 {
                nonSpine937 = false
                parent.onNonSpine937(false)
                parent.onNotice937("脚注页加载失败，已返回正文")
                if loadedChapter >= 0 { load(chapter: loadedChapter, forceRatio851: lastRatio) }
            } else {
                parent.onLoadError("这一章加载失败：\(error.localizedDescription)")
            }
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            parent.onLoadError("阅读器进程已终止，请关闭后重新打开这本书。")
        }

        // 936 原生点按/滑动（与 WebView 内部手势同时识别，链接/选字/滚动不抢）
        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc func handleTap936(_ g: UITapGestureRecognizer) {
            guard let wv = webView, g.state == .ended else { return }
            let pt = g.location(in: wv)
            let frac = wv.bounds.width > 0 ? pt.x / wv.bounds.width : 0.5
            state936(x: pt.x, y: pt.y) { [weak self] st in
                guard let self, st["link"] != true, st["sel"] != true else { return }
                if frac < 0.3 { self.turn936(-1) }
                else if frac > 0.7 { self.turn936(1) }
                else { self.parent.onTapCenter() }
            }
        }

        @objc func handleSwipe936(_ g: UISwipeGestureRecognizer) {
            // 章内分页滚动由 scrollView 自己走；只在章首/章末滑动才换章（封面单页章也能滑走）
            let dir = g.direction == .left ? 1 : -1
            state936(x: 1, y: 1) { [weak self] st in
                guard let self, !self.nonSpine937 else { return }   // 937 非 spine 页滑动不换章
                if dir > 0, st["atEnd"] == true { self.parent.onReachEnd(self.loadedChapter); self.parent.onNextChapter() }
                if dir < 0, st["atStart"] == true { self.parent.onPrevChapter() }
            }
        }

        private func state936(x: CGFloat, y: CGFloat, done: @escaping ([String: Bool]) -> Void) {
            webView?.evaluateJavaScript("window.__yueState936 ? window.__yueState936(\(Int(x)),\(Int(y))) : null") { result, _ in
                guard let str = result as? String, let data = str.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Bool] else {
                    // JS 还没注入（加载中/空白页）：点按直接唤工具栏，保证退出可达
                    done([:])
                    return
                }
                done(obj)
            }
        }

        private func turn936(_ dir: Int) {
            webView?.evaluateJavaScript("window.__yueTurn936 ? window.__yueTurn936(\(dir)) : '\(dir < 0 ? "prev" : "next")'") { [weak self] result, _ in
                guard let self, !self.nonSpine937 else { return }   // 937 非 spine 页点边只滚本页，不跳章
                switch result as? String {
                case "prev": self.parent.onPrevChapter()
                case "next": self.parent.onReachEnd(self.loadedChapter); self.parent.onNextChapter()
                default: break
                }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // 937 链接分流：spine 章（带锚点）跳章定位 / 同章锚点原地滚 / 非 spine 页进去有返回 /
            // 外链明说确认后用系统打开（原外链与非 spine 一律静默或进去出不来）
            if action.navigationType == .linkActivated, let url = action.request.url {
                if url.isFileURL {
                    let base = parent.book.directoryURL.standardizedFileURL.path
                    var rel = url.standardizedFileURL.path.replacingOccurrences(of: base + "/", with: "")
                    // 繁简副本链接回指 .hans/.hant 文件时还原成原章 href 再匹配
                    rel = rel.replacingOccurrences(of: ".hans.xhtml", with: ".xhtml")
                             .replacingOccurrences(of: ".hant.xhtml", with: ".xhtml")
                    let fragment937 = url.fragment.flatMap { $0.removingPercentEncoding ?? $0 }
                    if let idx = parent.book.chapters.firstIndex(where: { $0.href == rel }) {
                        decisionHandler(.cancel)
                        if idx == loadedChapter && !nonSpine937 {
                            // 同章锚点：原地滚到元素，不重载整章
                            if let fragment937, !fragment937.isEmpty {
                                let q = (try? JSONSerialization.data(withJSONObject: [fragment937]))
                                    .flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
                                webView.evaluateJavaScript(
                                    "window.__yueAnchor937 && window.__yueAnchor937(\(q)[0])",
                                    completionHandler: nil)
                            }
                        } else {
                            parent.onOpenChapter(idx, fragment937)
                        }
                        return
                    }
                    // 非 spine 书内页（脚注/版权/目录页）：放行打开，亮「返回正文」，期间不写进度
                    nonSpine937 = true
                    parent.onNonSpine937(true)
                    decisionHandler(.allow)
                    return
                }
                decisionHandler(.cancel)
                if let scheme = url.scheme?.lowercased(),
                   ["http", "https", "mailto", "tel"].contains(scheme) {
                    parent.onExternalLink937(url)
                } else {
                    parent.onNotice937("这个链接无法在阅读器里打开")
                }
                return
            }
            decisionHandler(.allow)
        }

        func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            switch type {
            case "notice":   // 937 JS 回报明说（如搜索定位失败）
                if let text = body["text"] as? String { parent.onNotice937(text) }
            case "tap": parent.onTapCenter()
            case "prev": parent.onPrevChapter()
            case "next":
                parent.onReachEnd(loadedChapter)
                parent.onNextChapter()
            case "scroll":
                if let pg = body["page"] as? Int, let pgs = body["pages"] as? Int {
                    parent.onPageInfo937(max(pg, 1), max(pgs, 1))   // 937 页脚页码
                }
                // 937 非 spine 页滚动不写正文进度、不触发读完
                guard !nonSpine937, loadedChapter >= 0, let ratio = body["ratio"] as? Double else { return }
                let r = min(max(ratio, 0), 1)
                lastRatio = r
                parent.onScroll(loadedChapter, r)
                if r >= 0.99 { parent.onReachEnd(loadedChapter) }
            default: break
            }
        }

        func highlightSelection() {
            webView?.evaluateJavaScript("window.getSelection().toString()") { [weak self] result, _ in
                guard let self, let text = result as? String, !text.isEmpty else { return }
                self.parent.onHighlight(self.loadedChapter, text)
                self.webView?.evaluateJavaScript("window.getSelection().removeAllRanges()", completionHandler: nil)
            }
        }
    }
}

/// 避免 WKUserContentController 强引用 Coordinator
final class YUEYueWeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ t: WKScriptMessageHandler) { target = t }
    func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(uc, didReceive: message)
    }
}
