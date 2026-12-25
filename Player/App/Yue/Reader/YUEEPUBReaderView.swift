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

struct YUEEPUBReaderView: View {
    @EnvironmentObject var library: YUELibrary
    @EnvironmentObject var stats: YUEReadingStats
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let book: YUEBook
    private let tick = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    @AppStorage("fontSize") private var fontSize: Double = 19
    @AppStorage("lineSpacing") private var lineSpacing: Double = 10
    @AppStorage("theme") private var theme: YUEReaderTheme = .paper
    @AppStorage("mode") private var mode: YUEReadMode = .page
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
    @State private var showTOC = false
    @State private var showSettings = false
    @State private var showSearch = false
    @State private var showNotes = false
    @State private var showListen = false
    @StateObject private var narrator = YUENarrator()

    private var current: YUEChapter { book.chapters[min(chapter, max(book.chapters.count - 1, 0))] }
    private var accent: Color { Color.bookAccent(book, dark: theme.isDark) }
    private var style: YUEEPUBStyle {
        YUEEPUBStyle(theme: theme, font: font, customFontName: customFontName, fontSize: fontSize, lineSpacing: lineSpacing,
                  letterSpacing: letterSpacing, margin: pageMargin, paged: mode == .page)
    }

    var body: some View {
        ZStack {
            theme.bg.ignoresSafeArea()
            if ready {
                YUEEPUBWebView(book: book, chapter: chapter, startRatio: startRatio, findText: findText,
                            jumpToken: jumpToken, style: style, conversion: conversion,
                            highlights851: (library.highlights[book.id] ?? []).filter { $0.chapter == chapter },
                            followText851: narrator.isActive ? narrator.current.replacingOccurrences(of: "\u{2029}", with: "") : "",
                            followStyle851: followStyle851,
                            onTapCenter: { chrome.toggle() },
                            onScroll: { c, ratio in currentRatio851 = ratio; library.update(book, chapter: c, offset: ratio) },
                            onReachEnd: { c in if c == book.chapters.count - 1 { stats.markFinished(book) } },
                            onPrevChapter: { if chapter > 0 { go(to: chapter - 1, atEnd: mode == .page) } },
                            onNextChapter: { if chapter + 1 < book.chapters.count { go(to: chapter + 1) } },
                            onOpenChapter: { go(to: $0) },
                            onHighlight: { c, text in
                                library.addHighlight(to: book, chapter: c, text: text)
                                UINotificationFeedbackGenerator().notificationOccurred(.success)
                            })
                    .ignoresSafeArea(edges: .bottom)
            }

            if chrome { chromeOverlay.transition(.opacity) }

            if narrator.isActive && !chrome {
                VStack { Spacer(); YUEMiniPlayer(narrator: narrator, chapterTitle: current.displayTitle491) { showListen = true } }
                    .padding(.bottom, 28)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onAppear { restore() }
        .statusBarHidden(!chrome)
        .tint(accent)
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .animation(.easeOut(duration: 0.2), value: chrome)
        .animation(.easeOut(duration: 0.25), value: narrator.isActive)
        .background {
            Group {
                Button("") { toggleBookmark() }.keyboardShortcut("b")
                Button("") { showTOC = true; chrome = true }.keyboardShortcut("t")
                Button("") { showSearch = true }.keyboardShortcut("f")
                Button("") { startListening() }.keyboardShortcut("l")
                Button("") { fontSize = min(30, fontSize + 1) }.keyboardShortcut("+")
                Button("") { fontSize = max(14, fontSize - 1) }.keyboardShortcut("-")
                Button("") { chrome = false }.keyboardShortcut(.escape, modifiers: [])
            }
            .opacity(0).allowsHitTesting(false)
        }
        .sheet(isPresented: $showListen) {
            YUEListenView(narrator: narrator, book: book, chapterTitle: current.displayTitle491)
                .dynamicTypeSize(.large)
                .sheetSize623(.fixed)   // 623 固定62%可上拉large
        }
        .sheet(isPresented: $showSearch) {
            YUEBookSearchSheet(book: book) { hit in
                chapter = max(0, min(hit.chapter, book.chapters.count - 1))
                startRatio = 0
                findText = hit.anchor.trimmingCharacters(in: .whitespaces)
                jumpToken += 1
            }
            .dynamicTypeSize(.large)
        }
        .sheet(isPresented: $showNotes) {
            YUENotesSheet(book: book) { h in
                chapter = max(0, min(h.chapter, book.chapters.count - 1))
                startRatio = 0
                findText = String((h.text.components(separatedBy: "\n").first ?? h.text).prefix(16))
                jumpToken += 1
            }
            .dynamicTypeSize(.large)
        }
        .onReceive(tick) { _ in
            if scenePhase == .active || narrator.isPlaying { stats.add(seconds: 15) }
        }
        .onChange(of: chapter) { _, _ in narrator.nowPlaying = (book.title, current.displayTitle491) } // 491 锁屏章节名同样清理
        .onDisappear { narrator.stop() }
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
                    circleButton("xmark") { dismiss() }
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
                    Slider(value: Binding(
                        get: { Double(chapter) },
                        set: { go(to: Int($0.rounded())) }),
                        in: 0...Double(max(book.chapters.count - 1, 1)), step: 1)
                        .tint(Color(red: 0.92, green: 0.58, blue: 0.36))
                    Button("下一章") { if chapter + 1 < book.chapters.count { go(to: chapter + 1) } }
                        .disabled(chapter + 1 >= book.chapters.count)
                }
                .font(.footnote)
                HStack {
                    bottomButton("book", "目录") { showTOC = true }
                        .popover(isPresented: $showTOC, arrowEdge: .bottom) {
                            YUETOCSheet(book: book, current: chapter,
                                     go: { go(to: $0) },
                                     open: { m in go(to: m.chapter, ratio851: m.ratio851 ?? ratioOfSnippet851(m)) })   // 851 书签回章内位置，不再章首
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

    private func restore() {
        let p = library.progress(of: book)
        chapter = max(0, min(p.chapter, book.chapters.count - 1))
        startRatio = p.offset
        currentRatio851 = p.offset
        library.update(book, chapter: chapter, offset: p.offset)
        ready = true
    }

    /// atEnd：分页时往前翻到上一章，停在上一章最后一页
    private func go(to c: Int, atEnd: Bool = false, ratio851: Double? = nil) {
        chapter = max(0, min(c, book.chapters.count - 1))
        startRatio = ratio851 ?? (atEnd ? 1 : 0)
        currentRatio851 = startRatio
        findText = nil
        jumpToken += 1   // 851 同章书签跳转也要重定位（原只换章才 load）
        library.update(book, chapter: chapter, offset: startRatio)
    }

    /// 851 旧书签无比例：按 snippet 在章文本中的位置估比例
    private func ratioOfSnippet851(_ m: YUEBookmark) -> Double {
        guard book.chapters.indices.contains(m.chapter) else { return 0 }
        let text = book.chapters[m.chapter].text
        guard !text.isEmpty, let r = text.range(of: String(m.snippet.prefix(12))) else { return 0 }
        return Double(text.distance(from: text.startIndex, to: r.lowerBound)) / Double(text.count)
    }

    private func startListening() {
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
    var highlights851: [YUEHighlight] = []      // 851 本章高亮（渲染+改色生效）
    var followText851: String = ""              // 851 听书当前句（跟读高亮滚动）
    var followStyle851: YUEFollowStyle = .background
    var onTapCenter: () -> Void
    var onScroll: (Int, Double) -> Void
    var onReachEnd: (Int) -> Void
    var onPrevChapter: () -> Void
    var onNextChapter: () -> Void
    var onOpenChapter: (Int) -> Void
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
      var t=null;
      window.addEventListener('scroll',function(){ clearTimeout(t); t=setTimeout(function(){
        post({type:'scroll',ratio:ratio()});
      },250);});
      window.addEventListener('resize',function(){ setTimeout(window.__yueSnap,60); });
      document.addEventListener('click',function(e){
        if(e.target.closest('a')) return;
        var s=window.getSelection(); if(s && s.toString().length>0) return;
        var x=e.clientX/window.innerWidth;
        if(paged()){
          var w=W();
          if(x<0.3){ if(window.scrollX<=2){post({type:'prev'});} else {window.scrollTo({left:Math.max(0,Math.round(window.scrollX/w)*w-w),top:0,behavior:'smooth'});} return; }
          if(x>0.7){ if(window.scrollX>=maxX()-2){post({type:'next'});} else {window.scrollTo({left:Math.round(window.scrollX/w)*w+w,top:0,behavior:'smooth'});} return; }
          post({type:'tap'}); return;
        }
        if(x<0.3){ if(window.scrollY<=2){post({type:'prev'});} else {window.scrollBy({top:-window.innerHeight*0.88,behavior:'smooth'});} return; }
        if(x>0.7){ if(window.scrollY>=maxY()-2){post({type:'next'});} else {window.scrollBy({top:window.innerHeight*0.88,behavior:'smooth'});} return; }
        post({type:'tap'});
      });
      var sx=0,sy=0,sl=0;
      document.addEventListener('touchstart',function(e){ if(e.touches.length!==1) return; sx=e.touches[0].clientX; sy=e.touches[0].clientY; sl=window.scrollX; },{passive:true});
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
      document.addEventListener('touchend',function(e){
        if(!paged() || e.changedTouches.length!==1) return;
        var dx=e.changedTouches[0].clientX-sx, dy=e.changedTouches[0].clientY-sy;
        if(Math.abs(dx)<60 || Math.abs(dx)<Math.abs(dy)*1.5) return;
        if(dx>0 && sl<=2){ post({type:'prev'}); }
        else if(dx<0 && sl>=maxX()-2){ post({type:'next'}); }
      },{passive:true});
    })();
    """

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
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
                  let href = book.chapters[chapter].href else { return }
            // 同一章重新加载（如切换繁简）时停在原位置；851 书签/搜索跳转强制到目标比例
            pendingRatio = forceRatio851 ?? (chapter == loadedChapter ? lastRatio : parent.startRatio)
            pendingFind = parent.findText
            loadedChapter = chapter
            loadedConversion = parent.conversion
            let original = book.directoryURL.appendingPathComponent(href)
            let url = Self.fileURL(original: original, mode: loadedConversion)
            wv.loadFileURL(url, allowingReadAccessTo: book.directoryURL)
        }

        /// 繁简转换开启时在同目录生成 .hans/.hant.xhtml 副本（保证相对资源路径不变）
        static func fileURL(original: URL, mode: YUEConversionMode) -> URL {
            guard mode != .none else { return original }
            let suffix = mode == .toSimplified ? ".hans.xhtml" : ".hant.xhtml"
            let conv = original.deletingLastPathComponent()
                .appendingPathComponent(original.deletingPathExtension().lastPathComponent + suffix)
            if FileManager.default.fileExists(atPath: conv.path) { return conv }
            guard let data = try? Data(contentsOf: original) else { return original }
            let html = String(data: data, encoding: .utf8) ?? YUETextDecoder.decode(data).text
            let out = YUEChineseConverter.convert(html, mode: mode)
            do { try out.write(to: conv, atomically: true, encoding: .utf8) } catch { return original }
            return conv
        }

        func applyStyle() {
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
            if(window.__yueGo){ requestAnimationFrame(function(){ window.__yueGo(\(lastRatio)); }); }})();
            """
            wv.evaluateJavaScript(js, completionHandler: nil)
        }

        /// 851 渲染本章高亮（签名变才注入；改颜色/删高亮都走这里）
        func applyHighlights851(force: Bool = false) {
            guard let wv = webView else { return }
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
            guard let wv = webView else { return }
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
            let ratio = pendingRatio
            let find = pendingFind
            pendingFind = nil
            lastRatio = ratio
            applyStyle()
            applyHighlights851(force: true)   // 851 换章/跳转后重渲染高亮与跟读
            applyFollow851(force: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                if let find, !find.isEmpty {
                    let q = find.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "'", with: "\\'")
                    webView.evaluateJavaScript("window.find('\(q)',false,false,true);if(window.__yueSnap){window.__yueSnap();}", completionHandler: nil)
                } else if ratio > 0 {
                    webView.evaluateJavaScript("window.__yueGo(\(ratio))", completionHandler: nil)
                }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // 章内链接跳到其他 spine 章节；外部链接不在阅读器里打开
            if action.navigationType == .linkActivated, let url = action.request.url {
                if url.isFileURL {
                    let base = parent.book.directoryURL.standardizedFileURL.path
                    let rel = url.standardizedFileURL.path.replacingOccurrences(of: base + "/", with: "")
                    if let idx = parent.book.chapters.firstIndex(where: { $0.href == rel }), idx != loadedChapter {
                        decisionHandler(.cancel)
                        parent.onOpenChapter(idx)
                        return
                    }
                } else {
                    decisionHandler(.cancel)
                    return
                }
            }
            decisionHandler(.allow)
        }

        func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            switch type {
            case "tap": parent.onTapCenter()
            case "prev": parent.onPrevChapter()
            case "next":
                parent.onReachEnd(loadedChapter)
                parent.onNextChapter()
            case "scroll":
                guard loadedChapter >= 0, let ratio = body["ratio"] as? Double else { return }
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
