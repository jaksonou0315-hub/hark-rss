import SwiftUI
import UIKit
import WebKit
import PDFKit

// MARK: - 电子书阅读器 1.23.185（EPUB / TXT 用 WKWebView 排版，PDF 用 PDFKit）

enum ReadTheme: Int, CaseIterable, Identifiable {
    case white, sepia, green, black
    var id: Int { rawValue }
    var bgHex: String { ["#FBFAF7", "#F1E4C8", "#CFE5D0", "#141414"][rawValue] }
    var fgHex: String { ["#1C1C1E", "#3A2E20", "#1E2B1F", "#B9B9B9"][rawValue] }
    var bg: Color { Color(uiColor: ui(bgHex)) }
    var fg: Color { Color(uiColor: ui(fgHex)) }
    var uiBG: UIColor { ui(bgHex) }
    /// 面板上的色块（米黄用深一点的卡其色，和设计图一致）
    var swatch: Color { self == .sepia ? Color(red: 0.72, green: 0.61, blue: 0.46) : (self == .green ? Color(red: 0.55, green: 0.72, blue: 0.57) : bg) }
    var dark: Bool { self == .black }
    private func ui(_ hex: String) -> UIColor {
        var v: UInt64 = 0
        Scanner(string: String(hex.dropFirst())).scanHexInt64(&v)
        return UIColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}

struct ReadEbookStyle: Equatable {
    var size: Int
    var theme: Int
    var paged: Bool
    var font: Int

    static let fonts: [(String, String)] = [
        ("系统", "-apple-system, 'PingFang SC', sans-serif"),
        ("宋体", "'Songti SC', 'STSong', serif"),
        ("楷体", "'Kaiti SC', 'STKaiti', serif"),
        ("黑体", "'Heiti SC', 'PingFang SC', sans-serif"),
    ]

    func css(top: Int = 64, bottom: Int = 48) -> String {
        let t = ReadTheme(rawValue: theme) ?? .white
        let fam = Self.fonts[max(0, min(font, Self.fonts.count - 1))].1
        var c = """
        html{-webkit-text-size-adjust:100% !important;background:\(t.bgHex) !important;}
        body{background:\(t.bgHex) !important;color:\(t.fgHex) !important;font-size:\(size)px !important;line-height:1.85 !important;margin:0 !important;padding:\(top)px 22px \(bottom)px 22px !important;box-sizing:border-box !important;text-align:justify;word-wrap:break-word;font-family:\(fam) !important;}
        body *{color:inherit !important;background-color:transparent !important;font-family:inherit !important;max-width:100%;}
        p{text-indent:2em;margin:0 0 .55em 0 !important;}
        img,svg,image{max-width:100% !important;height:auto !important;max-height:88vh;}
        h1,h2,h3,h4{line-height:1.4 !important;text-indent:0 !important;}
        h2.hark-ch{font-size:1.35em;text-align:center;margin:.4em 0 1.2em 0 !important;}
        a{text-decoration:none !important;}
        """
        if paged {
            c += """
            html{height:100vh !important;}
            body{height:100vh !important;-webkit-column-width:calc(100vw - 44px) !important;column-width:calc(100vw - 44px) !important;-webkit-column-gap:44px !important;column-gap:44px !important;column-fill:auto !important;}
            """
        }
        return c
    }
}

// MARK: - WKWebView 控制

@MainActor
final class ReadWebController: NSObject, WKNavigationDelegate, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    let webView: WKWebView
    var css = ""
    var paged = true
    var bg: UIColor = .white
    var onProgress: ((Double) -> Void)?
    var onEdge: ((Int) -> Void)?
    var onTap: ((CGFloat) -> Void)?
    var onLink: ((URL) -> Void)?
    private var pendingFraction: Double = 0
    private var pendingFind: String?

    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.dataDetectorTypes = []
        webView = WKWebView(frame: .zero, configuration: cfg)
        super.init()
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.allowsLinkPreview = false
        let sv = webView.scrollView
        sv.delegate = self
        sv.contentInsetAdjustmentBehavior = .never
        sv.showsHorizontalScrollIndicator = false
        sv.showsVerticalScrollIndicator = false
        sv.bouncesZoom = false
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.delegate = self
        webView.addGestureRecognizer(tap)
    }

    static func styleJS(_ css: String) -> String {
        let q = (try? JSONEncoder().encode(css)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        return "(function(){var h=document.head||document.documentElement;var m=document.querySelector('meta[name=viewport]');if(!m){m=document.createElement('meta');m.setAttribute('name','viewport');h.appendChild(m);}m.setAttribute('content','width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no');var s=document.getElementById('hark-read');if(!s){s=document.createElement('style');s.id='hark-read';h.appendChild(s);}s.textContent=\(q);})();"
    }

    private func prepare(_ fraction: Double, _ find: String?) {
        pendingFraction = fraction; pendingFind = find
        let ucc = webView.configuration.userContentController
        ucc.removeAllUserScripts()
        ucc.addUserScript(WKUserScript(source: Self.styleJS(css), injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        webView.backgroundColor = bg
        webView.scrollView.backgroundColor = bg
        configureScroll()
        webView.alpha = 0
    }
    private func configureScroll() {
        let sv = webView.scrollView
        sv.isPagingEnabled = paged
        sv.alwaysBounceHorizontal = paged
        sv.alwaysBounceVertical = !paged
    }

    func loadFile(_ u: URL, root: URL, fraction: Double, find: String? = nil) {
        prepare(fraction, find)
        webView.loadFileURL(u, allowingReadAccessTo: root)
    }
    func loadHTML(_ h: String, fraction: Double, find: String? = nil) {
        prepare(fraction, find)
        webView.loadHTMLString(h, baseURL: nil)
    }

    /// 换字号 / 背景 / 翻页模式：保持当前位置
    func apply(css: String, paged: Bool, bg: UIColor) {
        let f = fraction
        self.css = css; self.paged = paged; self.bg = bg
        webView.backgroundColor = bg
        webView.scrollView.backgroundColor = bg
        configureScroll()
        let ucc = webView.configuration.userContentController
        ucc.removeAllUserScripts()
        ucc.addUserScript(WKUserScript(source: Self.styleJS(css), injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        webView.evaluateJavaScript(Self.styleJS(css), completionHandler: nil)
        ReadAfter.run(0.35) { [weak self] in self?.set(fraction: f, animated: false); self?.report() }
    }

    var fraction: Double {
        let sv = webView.scrollView
        if paged {
            let maxX = sv.contentSize.width - sv.bounds.width
            return maxX > 1 ? Double(min(1, max(0, sv.contentOffset.x / maxX))) : 0
        }
        let maxY = sv.contentSize.height - sv.bounds.height
        return maxY > 1 ? Double(min(1, max(0, sv.contentOffset.y / maxY))) : 0
    }

    func set(fraction f: Double, animated: Bool) {
        let sv = webView.scrollView
        if paged {
            let w = sv.bounds.width
            let maxX = max(0, sv.contentSize.width - w)
            var x = CGFloat(f) * maxX
            if w > 0 { x = (x / w).rounded(.down) * w; if f >= 0.999 { x = maxX } }
            sv.setContentOffset(CGPoint(x: min(max(0, x), maxX), y: 0), animated: animated)
        } else {
            let maxY = max(0, sv.contentSize.height - sv.bounds.height)
            sv.setContentOffset(CGPoint(x: 0, y: CGFloat(f) * maxY), animated: animated)
        }
    }

    /// 下一屏；已经在本章末尾返回 false
    func pageForward() -> Bool {
        let sv = webView.scrollView
        if paged {
            let w = sv.bounds.width, maxX = sv.contentSize.width - w
            if sv.contentOffset.x >= maxX - 2 { return false }
            sv.setContentOffset(CGPoint(x: min(maxX, sv.contentOffset.x + w), y: 0), animated: true)
        } else {
            let h = sv.bounds.height - 80, maxY = sv.contentSize.height - sv.bounds.height
            if sv.contentOffset.y >= maxY - 2 { return false }
            sv.setContentOffset(CGPoint(x: 0, y: min(maxY, sv.contentOffset.y + h)), animated: true)
        }
        return true
    }
    func pageBack() -> Bool {
        let sv = webView.scrollView
        if paged {
            if sv.contentOffset.x <= 2 { return false }
            sv.setContentOffset(CGPoint(x: max(0, sv.contentOffset.x - sv.bounds.width), y: 0), animated: true)
        } else {
            if sv.contentOffset.y <= 2 { return false }
            sv.setContentOffset(CGPoint(x: 0, y: max(0, sv.contentOffset.y - (sv.bounds.height - 80))), animated: true)
        }
        return true
    }

    func find(_ term: String) {
        let q = (try? JSONEncoder().encode(term)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        webView.evaluateJavaScript("window.find(\(q), false, false, true)", completionHandler: nil)
        ReadAfter.run(0.25) { [weak self] in
            guard let self else { return }
            if self.paged {
                let sv = self.webView.scrollView
                let w = sv.bounds.width
                if w > 0 { sv.setContentOffset(CGPoint(x: (sv.contentOffset.x / w).rounded() * w, y: 0), animated: false) }
            }
            self.report()
        }
    }

    private func report() { onProgress?(fraction) }

    // WKNavigationDelegate
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript(Self.styleJS(css), completionHandler: nil)
        ReadAfter.run(0.2) { [weak self] in
            guard let self else { return }
            self.set(fraction: self.pendingFraction, animated: false)
            if let f = self.pendingFind { self.pendingFind = nil; self.find(f) }
            UIView.animate(withDuration: 0.15) { self.webView.alpha = 1 }
            self.report()
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        if navigationAction.navigationType == .linkActivated, let u = navigationAction.request.url {
            onLink?(u)
            return .cancel
        }
        return .allow
    }

    // UIScrollViewDelegate
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { report() }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { report() }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { if !decelerate { report() } }
    func scrollViewWillEndDragging(_ sv: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        if paged {
            let maxX = max(0, sv.contentSize.width - sv.bounds.width)
            if sv.contentOffset.x < -50 { onEdge?(-1) } else if sv.contentOffset.x > maxX + 50 { onEdge?(1) }
        } else {
            let maxY = max(0, sv.contentSize.height - sv.bounds.height)
            if sv.contentOffset.y < -70 { onEdge?(-1) } else if sv.contentOffset.y > maxY + 70 { onEdge?(1) }
        }
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let p = g.location(in: webView)
        onTap?(p.x / max(1, webView.bounds.width))
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
}

struct ReadWebView: UIViewRepresentable {
    let controller: ReadWebController
    func makeUIView(context: Context) -> WKWebView { controller.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// MARK: - PDF 控制

@MainActor
final class ReadPDFController: NSObject, UIGestureRecognizerDelegate {
    let view = PDFView()
    var onPage: ((Int) -> Void)?
    var onTap: ((CGFloat) -> Void)?

    override init() {
        super.init()
        view.autoScales = true
        NotificationCenter.default.addObserver(self, selector: #selector(changed), name: .PDFViewPageChanged, object: view)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.delegate = self
        view.addGestureRecognizer(tap)
    }
    func configure(paged: Bool, bg: UIColor) {
        let i = index
        if paged {
            view.displayMode = .singlePage
            view.displayDirection = .horizontal
            view.usePageViewController(true, withViewOptions: nil)
        } else {
            view.usePageViewController(false, withViewOptions: nil)
            view.displayMode = .singlePageContinuous
            view.displayDirection = .vertical
        }
        view.backgroundColor = bg
        view.autoScales = true
        go(i)
    }
    var index: Int {
        guard let d = view.document, let p = view.currentPage else { return 0 }
        return d.index(for: p)
    }
    func go(_ i: Int) { if let p = view.document?.page(at: i) { view.go(to: p) } }
    func next() { view.goToNextPage(nil) }
    func prev() { view.goToPreviousPage(nil) }
    @objc private func changed() { onPage?(index) }
    @objc private func tapped(_ g: UITapGestureRecognizer) { onTap?(g.location(in: view).x / max(1, view.bounds.width)) }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
}

struct ReadPDFViewRep: UIViewRepresentable {
    let controller: ReadPDFController
    func makeUIView(context: Context) -> PDFView { controller.view }
    func updateUIView(_ uiView: PDFView, context: Context) {}
}

// MARK: - VM

struct ReadSearchHit: Identifiable, Hashable {
    let id = UUID()
    var chapter: Int
    var fraction: Double
    var snippet: String
}

@MainActor
final class ReadEbookVM: ObservableObject {
    enum Doc { case epub(ReadEpub), txt([ReadTxtChapter]), pdf(PDFDocument) }

    let book: ReadBook
    @Published private(set) var loading = true
    @Published private(set) var error: String?
    @Published private(set) var chapter = 0
    @Published var fraction: Double = 0
    @Published private(set) var toc: [ReadTocItem] = []
    @Published private(set) var count = 0
    @Published var markTick = 0
    private(set) var doc: Doc?
    let web = ReadWebController()
    let pdf = ReadPDFController()
    private var style = ReadEbookStyle(size: 19, theme: 1, paged: true, font: 0)

    init(book: ReadBook) { self.book = book }

    var isPDF: Bool { if case .pdf? = doc { return true }; return book.format == .pdf }
    var percent: Double {
        guard count > 0 else { return 0 }
        if isPDF { return count > 1 ? Double(chapter) / Double(count - 1) : 1 }
        return min(1, (Double(chapter) + fraction) / Double(count))
    }
    var chapterTitle: String {
        switch doc {
        case .epub(let e)?: return e.chapterTitle(chapter)
        case .txt(let c)?: return c.indices.contains(chapter) ? c[chapter].title : ""
        case .pdf?: return toc.last(where: { $0.chapter <= chapter })?.title ?? "第 \(chapter + 1) 页"
        case nil: return ""
        }
    }

    func configure(_ s: ReadEbookStyle) {
        style = s
        let t = ReadTheme(rawValue: s.theme) ?? .white
        web.css = s.css(); web.paged = s.paged; web.bg = t.uiBG
        web.onProgress = { [weak self] f in self?.fraction = f; self?.save() }
        web.onEdge = { [weak self] d in self?.edge(d) }
        web.onLink = { [weak self] u in self?.link(u) }
        pdf.onPage = { [weak self] i in guard let self, self.isPDF else { return }; self.chapter = i; self.save() }
    }

    func apply(_ s: ReadEbookStyle) {
        style = s
        let t = ReadTheme(rawValue: s.theme) ?? .white
        if isPDF { pdf.configure(paged: s.paged, bg: t.uiBG); return }
        if case .txt? = doc, s.paged == web.paged {
            // TXT 是自己生成的页面：直接换样式即可
            web.apply(css: s.css(), paged: s.paged, bg: t.uiBG)
            return
        }
        web.apply(css: s.css(), paged: s.paged, bg: t.uiBG)
    }

    func open() async {
        guard let c = book.chapters.first else { error = "文件不存在"; loading = false; return }
        do {
            let url = try await ReadingFiles.local(book.sourceId, c.file)
            ReadingCovers.retry(book)      // 1.23.195 下载好了：封面没出来就再生成一次
            switch c.format {
            case .epub:
                let e: ReadEpub
                do { e = try await Task.detached(priority: .userInitiated) { try ReadEpub.open(url) }.value }
                catch { ReadingFiles.invalidate(book.sourceId, c.file); throw error }     // 1.23.198 坏缓存删掉
                doc = .epub(e); toc = e.toc; count = e.spine.count
            case .txt:
                let chs = try await Task.detached(priority: .userInitiated) { try ReadTxt.load(url) }.value
                doc = .txt(chs)
                toc = chs.enumerated().map { ReadTocItem(title: $0.element.title, chapter: $0.offset) }
                count = chs.count
            case .pdf:
                // 1.23.198 PDF 在后台线程打开；打不开就删缓存
                guard let d = await Task.detached(priority: .userInitiated, operation: { ReadBox(PDFDocument(url: url)) }).value.v else {
                    ReadingFiles.invalidate(book.sourceId, c.file); throw AppError.message("PDF 打不开")
                }
                doc = .pdf(d); count = d.pageCount
                var items: [ReadTocItem] = []
                func walk(_ o: PDFOutline, _ level: Int) {
                    for i in 0..<o.numberOfChildren {
                        guard let ch = o.child(at: i) else { continue }
                        if let p = ch.destination?.page, let t = ch.label, !t.isEmpty { items.append(ReadTocItem(title: t, chapter: d.index(for: p), level: level)) }
                        walk(ch, level + 1)
                    }
                }
                if let root = d.outlineRoot { walk(root, 0) }
                toc = items.isEmpty ? [] : items
                pdf.view.document = d
                pdf.configure(paged: style.paged, bg: (ReadTheme(rawValue: style.theme) ?? .white).uiBG)
            default:
                throw AppError.message("不支持的电子书格式")
            }
            guard count > 0 else { throw AppError.message("书里没有内容") }
            let p = ReadingStore.shared.prog(book.id)
            loading = false
            show(min(p?.chapter ?? 0, count - 1), p?.fraction ?? 0)
        } catch {
            self.error = error.localizedDescription
            loading = false
        }
    }

    func show(_ c: Int, _ frac: Double, find: String? = nil) {
        guard c >= 0, c < count else { return }
        chapter = c; fraction = frac
        switch doc {
        case .epub(let e)?: web.loadFile(e.spine[c], root: e.root, fraction: frac, find: find)
        case .txt(let chs)?: web.loadHTML(ReadTxt.html(chs[c], css: style.css()), fraction: frac, find: find)
        case .pdf?: pdf.go(c)
        case nil: break
        }
        save()
    }

    func nextChapter() -> Bool { guard chapter + 1 < count else { return false }; show(chapter + 1, 0); return true }
    func prevChapter(atEnd: Bool = true) -> Bool { guard chapter > 0 else { return false }; show(chapter - 1, atEnd ? 1 : 0); return true }

    func forward() -> Bool {
        if isPDF { if chapter + 1 < count { pdf.next(); return true }; return false }
        return web.pageForward() || nextChapter()
    }
    func back() -> Bool {
        if isPDF { if chapter > 0 { pdf.prev(); return true }; return false }
        return web.pageBack() || prevChapter()
    }

    private func edge(_ d: Int) {
        if d > 0 { _ = nextChapter() } else { _ = prevChapter() }
    }
    private func link(_ u: URL) {
        guard case .epub(let e)? = doc, u.isFileURL else { return }
        let path = u.standardizedFileURL.path
        if let i = e.spine.firstIndex(where: { $0.standardizedFileURL.path == path }) { show(i, 0) }
    }

    func seek(percent v: Double) {
        guard count > 0 else { return }
        if isPDF { show(min(count - 1, Int((v * Double(count - 1)).rounded())), 0); return }
        let x = min(0.9999, max(0, v)) * Double(count)
        let c = min(count - 1, Int(x))
        show(c, x - Double(c))
    }

    func save() {
        guard count > 0 else { return }
        var p = ReadingStore.shared.prog(book.id) ?? ReadProgress()
        p.chapter = chapter; p.fraction = fraction; p.percent = percent; p.pages = isPDF ? count : 0; p.page = isPDF ? chapter : 0
        ReadingStore.shared.setProgress(book.id, p)
    }

    // MARK: bookmarks

    var currentMark: ReadBookmark? {
        ReadingStore.shared.marks(book.id).first { $0.chapter == chapter && (isPDF || abs($0.fraction - fraction) < 0.03) }
    }
    func toggleMark() -> String {
        if let m = currentMark { ReadingStore.shared.removeMark(book.id, m.id); markTick += 1; return "已删除书签" }
        let label = "\(chapterTitle) · \(Int((percent * 100).rounded()))%"
        ReadingStore.shared.addMark(book.id, ReadBookmark(chapter: chapter, fraction: fraction, page: isPDF ? chapter : 0, label: label))
        markTick += 1
        return "已添加书签"
    }

    // MARK: search / speech text

    func search(_ term: String) async -> [ReadSearchHit] {
        let t = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let doc else { return [] }
        if case .pdf(let d) = doc {
            // 1.23.198 PDF 搜索放到后台线程；繁简两种写法都搜
            let terms = Array(Set([t, ReadName.toHans(t), ReadName.toHant(t)]))
            let box = ReadBox(d)
            return await Task.detached(priority: .userInitiated) { () -> [ReadSearchHit] in
                let d = box.v
                var out: [ReadSearchHit] = []
                for term in terms {
                    for s in d.findString(term, withOptions: .caseInsensitive).prefix(200) where out.count < 200 {
                        guard let pg = s.pages.first else { continue }
                        let ctx = (s.copy() as? PDFSelection) ?? s
                        ctx.extendForLineBoundaries()
                        out.append(ReadSearchHit(chapter: d.index(for: pg), fraction: 0, snippet: (ctx.string ?? term).trimmingCharacters(in: .whitespacesAndNewlines)))
                    }
                }
                return out.sorted { $0.chapter < $1.chapter }
            }.value
        }
        let n = count
        let getText: @Sendable (Int) -> String
        switch doc {
        case .epub(let e): getText = { e.plainText($0) }
        case .txt(let c): getText = { c[$0].text }
        default: return []
        }
        return await Task.detached(priority: .userInitiated) { () -> [ReadSearchHit] in
            var out: [ReadSearchHit] = []
            // 1.23.198 繁简归一：正文和关键词都转成简体再比（转换后长度不变才用，片段仍取原文）
            let tn = ReadName.toHans(t)
            for i in 0..<n {
                let s = getText(i) as NSString
                let hn = ReadName.toHans(s as String) as NSString
                let hay = hn.length == s.length ? hn : s
                let key = hn.length == s.length ? tn : t
                var r = NSRange(location: 0, length: s.length)
                while out.count < 300 {
                    let f = hay.range(of: key, options: .caseInsensitive, range: r)
                    if f.location == NSNotFound { break }
                    let a = max(0, f.location - 18), b = min(s.length, f.location + f.length + 24)
                    let snip = s.substring(with: NSRange(location: a, length: b - a)).replacingOccurrences(of: "\n", with: " ")
                    out.append(ReadSearchHit(chapter: i, fraction: Double(f.location) / Double(max(1, s.length)), snippet: snip))
                    r = NSRange(location: f.location + f.length, length: s.length - f.location - f.length)
                }
                if out.count >= 300 { break }
            }
            return out
        }.value
    }

    /// 当前章从当前位置起的正文（朗读用）
    func speechText() -> String {
        switch doc {
        case .pdf(let d)?:
            return d.page(at: chapter)?.string ?? ""
        case .epub(let e)?:
            return Self.tail(e.plainText(chapter), fraction)
        case .txt(let c)?:
            return Self.tail(c[chapter].title + "\n" + c[chapter].text, fraction)
        case nil:
            return ""
        }
    }
    private static func tail(_ s: String, _ f: Double) -> String {
        guard f > 0.01 else { return s }
        let ns = s as NSString
        var i = Int(Double(ns.length) * min(1, f))
        let r = ns.range(of: "\n", options: .backwards, range: NSRange(location: 0, length: i))
        if r.location != NSNotFound { i = r.location + 1 }
        return ns.substring(from: min(i, ns.length))
    }
}

// MARK: - Reader view

struct ReadingEbookReader: View {
    @StateObject private var vm: ReadEbookVM
    @ObservedObject private var tts = ReadingSpeech.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage("reading.fontSize") private var fontSize = 19
    @AppStorage("reading.theme") private var theme = 1
    @AppStorage("reading.scrollMode") private var scrollMode = false
    @AppStorage("reading.font") private var font = 0
    @State private var chrome = false
    @State private var showTOC = false
    @State private var showSearch = false
    @State private var tocTab = 0
    @State private var toast: String?
    @State private var slider: Double = 0
    @State private var sliding = false
    @State private var showVoice = false
    @State private var voiceSnap = ""

    init(book: ReadBook) { _vm = StateObject(wrappedValue: ReadEbookVM(book: book)) }

    private var style: ReadEbookStyle { ReadEbookStyle(size: fontSize, theme: theme, paged: !scrollMode, font: font) }
    private var t: ReadTheme { ReadTheme(rawValue: theme) ?? .white }

    var body: some View {
        ZStack {
            t.bg.ignoresSafeArea()
            if vm.loading {
                ProgressView("正在打开…").foregroundStyle(t.fg)
            } else if let e = vm.error {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                    Text(e).multilineTextAlignment(.center).padding(.horizontal, 30)
                    Button("返回") { dismiss() }.padding(.horizontal, 22).frame(height: 40).glass(in: Capsule(), interactive: true)
                }
                .foregroundStyle(t.fg)
            }
            Group {
                if vm.isPDF { ReadPDFViewRep(controller: vm.pdf) } else { ReadWebView(controller: vm.web) }
            }
            .ignoresSafeArea()
            .opacity(vm.loading || vm.error != nil ? 0 : 1)
            if chrome || vm.error != nil {
                VStack(spacing: 0) {
                    topBar
                    Spacer()
                    if chrome && !vm.loading && vm.error == nil { bottomPanel }
                }
                .transition(.opacity)
            }
            if let m = toast {
                Text(m).font(.footnote).padding(.horizontal, 16).padding(.vertical, 10).glass(in: Capsule())
                    .task(id: m) { try? await Task.sleep(nanoseconds: 1_600_000_000); if toast == m { toast = nil } }
            }
        }
        .preferredColorScheme(t.dark ? .dark : .light)
        .statusBarHidden(!chrome)
        .persistentSystemOverlays(.hidden)
        .task {
            vm.configure(style)
            vm.web.onTap = { x in tap(x) }
            vm.pdf.onTap = { x in tap(x) }
            await vm.open()
            slider = vm.percent
        }
        .onChange(of: style) { _, s in vm.apply(s) }
        .onChange(of: vm.percent) { _, v in if !sliding { slider = v } }
        .onDisappear {
            vm.save()
            ReadingSpeech.shared.stop()
            ReadingStore.shared.touch()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in vm.save(); ReadingStore.shared.flushNow() }   // 1.23.198
        .sheet(isPresented: $showTOC) { tocSheet }
        .sheet(isPresented: $showVoice, onDismiss: voiceClosed) {
            ReadingVoiceSheet().presentationDetents([.medium, .large])
        }
        .onChange(of: tts.notice) { _, m in if let m { toast = m; tts.notice = nil } }
        .sheet(isPresented: $showSearch) { ReadingSearchSheet(vm: vm) { hit, term in
            showSearch = false
            vm.show(hit.chapter, hit.fraction, find: term)
        } }
    }

    private func tap(_ x: CGFloat) {
        if chrome { withAnimation(.easeInOut(duration: 0.2)) { chrome = false }; return }
        if x < 0.28 { if !vm.back() { toast = "已经是开头" } }
        else if x > 0.72 { if !vm.forward() { toast = "已经读完了" } }
        else { withAnimation(.easeInOut(duration: 0.2)) { chrome = true } }
    }

    // MARK: top bar

    private var topBar: some View {
        HStack(spacing: 4) {
            Button { dismiss() } label: { Image(systemName: "chevron.left").font(.title3.weight(.semibold)).frame(width: 44, height: 44) }
            Spacer(minLength: 4)
            Text(vm.book.title).font(.headline).lineLimit(1)
            Spacer(minLength: 4)
            barButton("目录", "list.bullet") { tocTab = 0; showTOC = true }
            barButton("书签", vm.markTick >= 0 && vm.currentMark != nil ? "bookmark.fill" : "bookmark") { toast = vm.toggleMark() }
            barButton("搜索", "magnifyingglass") { showSearch = true }
        }
        .buttonStyle(.plain)
        .foregroundStyle(t.fg)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .glass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }

    private func barButton(_ title: String, _ icon: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption2)
            }
            .frame(width: 50, height: 48)
            .contentShape(Rectangle())
        }
    }

    // MARK: bottom panel

    private var bottomPanel: some View {
        VStack(spacing: 14) {
            Capsule().fill(t.fg.opacity(0.25)).frame(width: 40, height: 5)
            HStack(spacing: 40) {
                Button { fontSize = max(12, fontSize - 1) } label: { Text("A-").font(.system(size: 20)) }
                Button { fontSize = 19 } label: { Text("A").font(.system(size: 26)) }
                Button { fontSize = min(36, fontSize + 1) } label: { Text("A+").font(.system(size: 32)) }
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity).frame(height: 58)
            .background(t.fg.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .disabled(vm.isPDF).opacity(vm.isPDF ? 0.4 : 1)
            HStack(spacing: 12) {
                ForEach(ReadTheme.allCases) { th in
                    Button { theme = th.rawValue } label: {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(th.swatch)
                            .frame(height: 40)
                            .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(theme == th.rawValue ? Color.accentColor : t.fg.opacity(0.15), lineWidth: theme == th.rawValue ? 2.5 : 0.7) }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(t.fg.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            HStack(spacing: 10) {
                pill("翻页", on: !scrollMode) { scrollMode = false }
                pill("滚动", on: scrollMode) { scrollMode = true }
                LockedMenu {
                    Section("字体") {
                        ForEach(ReadEbookStyle.fonts.indices, id: \.self) { i in
                            Button { font = i } label: { Label(ReadEbookStyle.fonts[i].0, systemImage: font == i ? "checkmark" : "textformat") }
                        }
                    }
                } label: {
                    Text("字体").font(.headline).frame(maxWidth: .infinity).frame(height: 52)
                        .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
                }
                .disabled(vm.isPDF)
                pill(tts.active ? "停止" : "朗读", icon: tts.active ? "stop.fill" : "speaker.wave.2.fill", on: tts.active) { toggleSpeech() }
                    .contextMenu {
                        Button { openVoice() } label: { Label("朗读设置（引擎 / 人声 / 语速）", systemImage: "person.wave.2") }
                    }
            }
            if tts.active {
                HStack(spacing: 10) {
                    pill(tts.preparing ? "准备中" : (tts.paused ? "继续" : "暂停"), icon: tts.paused ? "play.fill" : "pause.fill", on: false) { tts.toggle() }
                    pill("下一章", icon: "forward.fill", on: false) { if vm.nextChapter() { speakCurrent() } }
                    pill("人声", icon: "person.wave.2", on: tts.usingKokoro) { openVoice() }
                }
            }
            Slider(value: $slider, in: 0...1, onEditingChanged: { editing in
                sliding = editing
                if !editing { vm.seek(percent: slider) }
            })
            .tint(t.fg.opacity(0.7))
            Text("\(Int(((sliding ? slider : vm.percent) * 100).rounded()))%").font(.footnote.monospacedDigit()).foregroundStyle(t.fg.opacity(0.7))
        }
        .foregroundStyle(t.fg)
        .padding(16)
        .glass(in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
    }

    private func pill(_ title: String, icon: String? = nil, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon) }
                Text(title)
            }
            .font(.headline.weight(on ? .bold : .regular))
            .frame(maxWidth: .infinity).frame(height: 52)
            .background { if on { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(t.fg.opacity(0.12)) } }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
    }

    // MARK: speech

    private func toggleSpeech() {
        if tts.active { tts.stop(); return }
        if ReadingSpeech.engineChoice == 1 && !ReadingKokoro.shared.isReady { toast = "Kokoro 人声还没下载，先用系统语音（长按「朗读」可设置）" }
        speakCurrent()
    }

    private static func voiceKey() -> String {
        let d = UserDefaults.standard
        return "\(d.integer(forKey: "reading.ttsEngine"))|\(ReadingKokoro.shared.isReady)|\(ReadingSpeech.speed)"
    }
    private func openVoice() {
        voiceSnap = Self.voiceKey()
        showVoice = true
    }
    /// 换了引擎（或系统语音改了语速）且正在朗读：从当前页重新读；Kokoro 的音色 / 语速在后面几句自动生效
    private func voiceClosed() {
        let now = Self.voiceKey()
        guard tts.active, !tts.paused, now != voiceSnap else { return }
        let engineChanged = now.split(separator: "|").prefix(2) != voiceSnap.split(separator: "|").prefix(2)
        if engineChanged || !tts.usingKokoro { speakCurrent() }
    }
    private func speakCurrent() {
        let s = ReadingSpeech.shared
        let model = vm
        s.speak(model.speechText(), title: model.chapterTitle, book: model.book.title)
        s.onChapterEnd = { [weak model] in
            guard let vm = model else { return }
            if vm.nextChapter() {
                ReadingSpeech.shared.speak(vm.speechText(), title: vm.chapterTitle, book: vm.book.title)
            } else {
                ReadingSpeech.shared.stop()
            }
        }
        s.onNext = { [weak model] in
            guard let vm = model, vm.nextChapter() else { return }
            ReadingSpeech.shared.speak(vm.speechText(), title: vm.chapterTitle, book: vm.book.title)
        }
        s.onPrev = { [weak model] in
            guard let vm = model, vm.prevChapter(atEnd: false) else { return }
            ReadingSpeech.shared.speak(vm.speechText(), title: vm.chapterTitle, book: vm.book.title)
        }
    }

    // MARK: TOC / bookmarks

    private var tocSheet: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $tocTab) { Text("目录").tag(0); Text("书签").tag(1) }
                    .pickerStyle(.segmented).padding(.horizontal, 16).padding(.vertical, 8)
                if tocTab == 0 {
                    ScrollViewReader { proxy in
                        List {
                            Group {
                                if vm.toc.isEmpty { Text("这本书没有目录").foregroundStyle(.secondary) }
                                ForEach(vm.toc) { item in
                                    Button {
                                        showTOC = false
                                        vm.show(item.chapter, 0)
                                    } label: {
                                        HStack {
                                            Text(item.title).lineLimit(1).padding(.leading, CGFloat(min(item.level, 4)) * 14)
                                            Spacer()
                                            if item.chapter == vm.chapter { Image(systemName: "checkmark").foregroundStyle(.tint) }
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .id(item.id)
                                }
                            }
                            .glassRows()
                        }
                        .scrollContentBackground(.hidden).hideTopEdge()
                        .onAppear { if let cur = vm.toc.last(where: { $0.chapter <= vm.chapter }) { proxy.scrollTo(cur.id, anchor: .center) } }
                    }
                } else {
                    let marks = vm.markTick >= 0 ? ReadingStore.shared.marks(vm.book.id) : []
                    List {
                        Group {
                            if marks.isEmpty { Text("还没有书签。阅读时点顶部「书签」添加。").foregroundStyle(.secondary) }
                            ForEach(marks) { m in
                                Button {
                                    showTOC = false
                                    vm.show(m.chapter, m.fraction)
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(m.label).lineLimit(1)
                                        Text(m.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .swipeActions {
                                    Button(role: .destructive) { ReadingStore.shared.removeMark(vm.book.id, m.id); vm.markTick += 1 } label: { Label("删除", systemImage: "trash") }
                                }
                            }
                        }
                        .glassRows()
                    }
                    .scrollContentBackground(.hidden).hideTopEdge()
                }
            }
            .background { TimeMeshBackground() }
            .navigationTitle(vm.book.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showTOC = false } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// 全书搜索
struct ReadingSearchSheet: View {
    let vm: ReadEbookVM
    var pick: (ReadSearchHit, String) -> Void
    @State private var q = ""
    @State private var hits: [ReadSearchHit] = []
    @State private var busy = false
    @State private var searched = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Group {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索全书", text: $q).submitLabel(.search).onSubmit { run() }
                        if busy { ProgressView() }
                    }
                    if searched && hits.isEmpty && !busy { Text("没有找到").foregroundStyle(.secondary) }
                    ForEach(hits) { h in
                        Button { pick(h, q) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(title(h)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                Text(h.snippet).lineLimit(2)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .glassRows()
            }
            .scrollContentBackground(.hidden).hideTopEdge()
            .background { TimeMeshBackground() }
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }

    private func title(_ h: ReadSearchHit) -> String {
        if vm.isPDF { return "第 \(h.chapter + 1) 页" }
        return vm.toc.last(where: { $0.chapter <= h.chapter })?.title ?? "第 \(h.chapter + 1) 节"
    }
    private func run() {
        let term = q
        busy = true; searched = true
        Task { hits = await vm.search(term); busy = false }
    }
}
