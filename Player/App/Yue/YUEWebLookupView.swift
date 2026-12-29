// 阅：编辑信息「网页查找」（1.23.264，2026-12-14；1.23.425 照定版图改奶油暖底液态玻璃2.0，功能不变）
// 「联网查找」（Google Books / Open Library）完全搜不到的书：内置浏览器按书名搜豆瓣或百度，
// 用户自己点进书页 →「从此页读取」注入 JS 抓封面/书名/作者/译者/出版社/出版年/ISBN/简介 →
// 确认面板逐项勾选 →「填入」写回编辑信息草稿（仍需在编辑信息里点「完成」保存）。只在阅，不动其它通道。
// 621 包小差异：噪点底、平面化去 Glass.clear（seg/搜索/读取钮/读取条）、网页卡高 540 小屏封顶、
// 图标后退22/刷新18/搜索18、读取条图标20副题 mt3、影网页卡 y8/读取条 0/10/30、确认面板包底+噪点平面卡、衬线包字体。
import SwiftUI
import WebKit
import UIKit

/// 从网页读到的书目信息（字段都可能为空）
struct YUEWebBookInfo: Identifiable, Equatable {
    let id = UUID()
    var pageURL: URL?
    var title = ""
    var author = ""
    var translator = ""
    var publisher = ""
    var pubYear = ""
    var isbn = ""
    var summary = ""
    var coverURL: URL?

    var isEmpty: Bool {
        title.isEmpty && author.isEmpty && publisher.isEmpty && summary.isEmpty && coverURL == nil && isbn.isEmpty
    }
}

/// 确认后要写回草稿的内容（nil = 不改）
struct YUEWebLookupFill {
    var coverJPEG: Data?
    var title: String?
    var author: String?
    var publisher: String?
    var summary: String?
    /// 勾了封面但下载失败（其余照填，由编辑信息提示）
    var coverFailed = false
}

// MARK: - 抓取

enum YUEWebBookScraper {
    /// 桌面版 Safari UA：豆瓣用桌面页（#mainpic / #info / #link-report 结构稳定），移动 UA 会跳到 m.douban.com
    static let desktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"

    static let script = """
    (function(){
      function tx(e){return e?((e.innerText||e.textContent||'')+'').trim():'';}
      function meta(n){var e=document.querySelector('meta[property="'+n+'"],meta[name="'+n+'"]');return e?((e.getAttribute('content')||'')+'').trim():'';}
      function paras(el){if(!el)return '';var ps=el.querySelectorAll('p');if(ps.length){var a=[];for(var i=0;i<ps.length;i++){var s=(ps[i].textContent||'').trim();if(s)a.push(s);}return a.join('\\n');}return (el.textContent||'').trim();}
      var r={url:location.href,kind:''};
      var info=document.querySelector('#info');
      if(/douban\\.com\\/subject\\//.test(location.href)&&info){
        r.kind='douban';
        r.title=tx(document.querySelector('h1 span[property]'))||tx(document.querySelector('h1 span'))||tx(document.querySelector('h1'));
        var img=document.querySelector('#mainpic img');r.cover=img?(img.getAttribute('src')||''):'';
        r.info=tx(info)||(info.textContent||'');
        var full=document.querySelector('#link-report .all .intro')||document.querySelector('#link-report span.all .intro');
        var list=document.querySelectorAll('#link-report .intro');
        r.summary=paras(full||(list.length?list[list.length-1]:null));
      }
      r.ogTitle=meta('og:title');r.ogImage=meta('og:image');
      r.ogDesc=meta('og:description')||meta('description');
      r.ogAuthor=meta('book:author');r.ogISBN=meta('book:isbn');
      return JSON.stringify(r);
    })();
    """

    /// 解析 JS 返回的 JSON
    static func parse(_ json: String) -> YUEWebBookInfo {
        guard let data = json.data(using: .utf8),
              let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return YUEWebBookInfo() }
        func s(_ k: String) -> String { ((d[k] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        var r = YUEWebBookInfo()
        let page = URL(string: s("url"))
        r.pageURL = page

        if s("kind") == "douban" {
            r.title = s("title")
            r.summary = cleanSummary(s("summary"))
            r.coverURL = doubanLargeCover(s("cover"))
            let f = infoFields(s("info"))
            r.author = f["作者"] ?? ""
            r.translator = f["译者"] ?? ""
            r.publisher = f["出版社"] ?? ""
            r.pubYear = f["出版年"] ?? ""
            r.isbn = f["ISBN"] ?? f["统一书号"] ?? ""
        }

        // 兜底：og: / meta（豆瓣移动页、其它书店/百科页）
        let host = page?.host ?? ""
        let isSearchPage = (host.hasSuffix("baidu.com") && (page?.path == "/s" || page?.path == "/"))
            || host.hasPrefix("search.douban.com")
        if !isSearchPage {
            if r.title.isEmpty { r.title = s("ogTitle") }
            if r.summary.isEmpty { r.summary = cleanSummary(s("ogDesc")) }
            if r.coverURL == nil, let u = absoluteURL(s("ogImage"), base: page) {
                r.coverURL = host.contains("douban") ? (doubanLargeCover(u.absoluteString) ?? u) : u
            }
            if r.author.isEmpty { r.author = s("ogAuthor") }
            if r.isbn.isEmpty { r.isbn = s("ogISBN") }
        }
        return r
    }

    /// 「作者: [日] 村上春树\n出版社: 上海译文出版社\n…」→ 字典；值跨行时合并成一行
    static func infoFields(_ text: String) -> [String: String] {
        let t = text.replacingOccurrences(of: "：", with: ":").replacingOccurrences(of: "\u{00A0}", with: " ")
        let keys = ["作者", "译者", "出版社", "出品方", "原作名", "副标题", "出版年", "页数", "定价", "装帧", "丛书", "ISBN", "统一书号"]
        guard let re = try? NSRegularExpression(pattern: "(" + keys.joined(separator: "|") + ")\\s*:\\s*") else { return [:] }
        let ns = t as NSString
        let ms = re.matches(in: t, range: NSRange(location: 0, length: ns.length))
        var out: [String: String] = [:]
        for (i, m) in ms.enumerated() {
            let key = ns.substring(with: m.range(at: 1))
            let start = NSMaxRange(m.range)
            let end = i + 1 < ms.count ? ms[i + 1].range.location : ns.length
            guard end > start else { continue }
            let raw = ns.substring(with: NSRange(location: start, length: end - start))
            let v = raw.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
            if !v.isEmpty, out[key] == nil { out[key] = v }
        }
        return out
    }

    /// 豆瓣封面换大图：/view/subject/s/ 或 /m/ → /l/；http → https
    static func doubanLargeCover(_ raw: String) -> URL? {
        guard !raw.isEmpty else { return nil }
        var s = raw
        if s.hasPrefix("//") { s = "https:" + s }
        if s.hasPrefix("http://") { s = "https://" + String(s.dropFirst("http://".count)) }
        for small in ["/view/subject/s/", "/view/subject/m/"] {
            s = s.replacingOccurrences(of: small, with: "/view/subject/l/")
        }
        return URL(string: s)
    }

    private static func absoluteURL(_ raw: String, base: URL?) -> URL? {
        guard !raw.isEmpty else { return nil }
        if raw.hasPrefix("//") { return URL(string: "https:" + raw) }
        if let u = URL(string: raw), u.scheme != nil { return u }
        return URL(string: raw, relativeTo: base)?.absoluteURL
    }

    private static func cleanSummary(_ s: String) -> String {
        let lines = s.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != "(展开全部)" && $0 != "展开全部" }
        return lines.joined(separator: "\n")
    }

    /// 下载封面并转成 JPEG（豆瓣图需 Referer）；不是图片或太小返回 nil
    static func downloadCoverJPEG(_ url: URL, page: URL?) async -> Data? {
        var req = URLRequest(url: url, timeoutInterval: 15)
        let host = url.host ?? ""
        if host.contains("doubanio.com") || host.contains("douban.com") {
            req.setValue("https://book.douban.com/", forHTTPHeaderField: "Referer")
        } else if let page {
            req.setValue(page.absoluteString, forHTTPHeaderField: "Referer")
        }
        req.setValue(desktopUA, forHTTPHeaderField: "User-Agent")
        guard let pair = try? await URLSession.shared.data(for: req) else { return nil }
        let data = pair.0
        guard let http = pair.1 as? HTTPURLResponse, http.statusCode == 200,
              let img = UIImage(data: data), img.size.width > 20, img.size.height > 20 else { return nil }
        return img.jpegData(compressionQuality: 0.9)
    }
}

// MARK: - 浏览器页

// 961 frontend 崩溃避让：View struct 不再标 @MainActor（body 本就主线程，model 类保留）
struct YUEWebLookupView: View {
    enum Site: String, CaseIterable, Identifiable {
        case douban = "豆瓣", baidu = "百度"
        var id: String { rawValue }
    }

    let initialQuery: String
    /// 编辑信息里当前的草稿（用来决定默认勾选：已有内容的书名/作者默认不覆盖）
    let current: YUEWebLookupFill
    let accent: Color
    let onFill: (YUEWebLookupFill) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var site: Site = .douban
    @State private var query: String
    @State private var model = YUEWebLookupModel()
    @State private var found: YUEWebBookInfo?
    @State private var notice: String?
    @State private var reading = false

    init(query: String, current: YUEWebLookupFill, accent: Color, onFill: @escaping (YUEWebLookupFill) -> Void) {
        self.initialQuery = query
        self.current = current
        self.accent = accent
        self.onFill = onFill
        _query = State(initialValue: query)
    }

    // 617 按 5_网页查找.html：墨 #302820、次字 #8D7A66、棕 #98613B、卡 #E9DCC8、底 #F4EBDD
    private static let ink = Color(red: 48/255, green: 40/255, blue: 32/255)
    private static let gray = Color(red: 141/255, green: 122/255, blue: 102/255)
    private static let peach = Color(red: 152/255, green: 97/255, blue: 59/255)
    private static let card617 = Color(red: 233/255, green: 220/255, blue: 200/255)

    // 617 网页查找整页（包 5.html）：底 #F4EBDD、取消/题18衬线/后退刷新、
    // 豆瓣百度 seg、搜索胶囊42、网页卡圆角16、底部悬浮读取条68；抓取确认功能不变。
    // 958 内联 Binding 抽显式类型计算属性（减 body 类型推断负担，逻辑不变）
    private var noticeBinding958: Binding<Bool> {
        Binding<Bool>(get: { notice != nil }, set: { if !$0 { notice = nil } })
    }

    var body: some View {
        GeometryReader { geo in
            // 621 网页卡高 540，小屏封顶可用高（固定头尾+内距共 266）
            let cardH621 = min(540, max(0, geo.size.height - 266))
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    topBar
                    siteSeg617.padding(.top, 8)
                    searchBar.padding(.top, 10)
                    webCard.frame(height: cardH621).padding(.top, 12)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)   // 626 左右统一16，安全区顶+6
                .padding(.top, 6)
                .padding(.bottom, 104)
                .frame(maxWidth: 640, maxHeight: .infinity)
                readButton
                    .padding(.horizontal, 14).padding(.bottom, 24)
                    .frame(maxWidth: 640)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { YUEPkg621.pageBackground }   // 621 包底 + 噪点
        .environment(\.colorScheme, .light)
        .tint(Self.peach)
        .onChange(of: site) { _, _ in load() }
        .onAppear { if model.webView?.url == nil { load() } }
        .scrollDismissesKeyboard(.interactively)   // 801 滚动收键盘
        .tapBlankDismissKeyboard801()   // 801 点空白收键盘
        .sheet(item: $found) { info in
            YUEWebLookupConfirmView(info: info, current: current, accent: accent) { fill in
                onFill(fill)
                found = nil
                // 等确认 sheet 收完再退网页查找页，不与关闭动画同帧叠跑
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { dismiss() }
            }
            .dynamicTypeSize(.large)
            .sheetSize623(.fixed)   // 623 固定62%可上拉large
        }
        .alert("提示", isPresented: noticeBinding958) {
            Button("好") { notice = nil }
        } message: { Text(notice ?? "") }
    }

    // 顶栏：取消16棕 · 网页查找18衬线 · 后退/刷新棕图标（617 包 .nav）
    private var topBar: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Text("取消").font(.system(size: 16)).foregroundStyle(Self.peach)
                    .frame(height: 44).contentShape(Rectangle()).hit44(6)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            Text("网页查找")
                .font(YUEPkg621.serif(18))
                .foregroundStyle(Self.ink).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            HStack(spacing: 16) {
                Button { model.webView?.goBack() } label: {
                    Image(systemName: "chevron.backward").font(.system(size: 22, weight: .medium))   // 621 后退22
                        .frame(width: 24, height: 44).contentShape(Rectangle())
                }
                .disabled(!model.canGoBack)
                .opacity(model.canGoBack ? 1 : 0.35)
                .accessibilityLabel("网页后退")
                .accessibilityHint(model.canGoBack ? "" : "已经是第一页，不能后退").hit44(10)
                Button {
                    // 933 还没加载出页面时刷新=重新打开搜索，不再点了没反应
                    if let wv = model.webView, wv.url != nil { wv.reload() } else { load() }
                } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 18, weight: .medium))   // 621 刷新18
                        .frame(width: 24, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("刷新网页").hit44(10)   // 663 刷新钮宽24扩命中区
            }
            .foregroundStyle(Self.peach)
            .buttonStyle(.plain)
        }
        .frame(height: 44)
    }

    // 来源 seg（617 包 .seg）：豆瓣绿点/百度蓝点，选中实棕
    private var siteSeg617: some View {
        HStack(spacing: 0) {
            ForEach(Site.allCases) { item in
                Button { site = item } label: {
                    HStack(spacing: 6) {
                        Circle().fill(item == .douban
                                      ? Color(red: 127/255, green: 209/255, blue: 143/255)
                                      : Color(red: 111/255, green: 143/255, blue: 224/255))
                            .frame(width: 8, height: 8)
                        Text(item.rawValue)
                            .font(.system(size: 14, weight: site == item ? .semibold : .regular))
                    }
                    .foregroundStyle(site == item ? .white : Color(red: 125/255, green: 106/255, blue: 87/255))
                    .frame(maxWidth: .infinity).frame(height: 34)
                    .background { if site == item {
                        RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Self.peach) } }
                    .contentShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(site == item ? AccessibilityTraits.isSelected : AccessibilityTraits())
                .hit44(5)   // 663 来源 seg34扩命中区
            }
        }
        .padding(3)
        .background { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Self.peach.opacity(0.08)) }   // 621 平面 seg
    }

    // 搜索胶囊42（617 包 .srch）
    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 18)).foregroundStyle(Self.gray)   // 621 搜索18
            TextField("书名", text: $query).tint(.textSelection833)
                .font(.system(size: 15))
                .foregroundStyle(Self.ink)
                .submitLabel(.search)
                .onSubmit { load() }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color(red: 125/255, green: 106/255, blue: 87/255))   // 809 清除×原白字压ink18%浅圆=白压白，改深棕灰
                        .frame(width: 18, height: 18)
                        .background { Circle().fill(Self.ink.opacity(0.18)) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
                .hit44(10)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 42)
        .background { Capsule().fill(Self.peach.opacity(0.08)) }   // 621 平面搜索胶囊
    }

    // 网页装进圆角平面卡（网页本身不染色）
    private var webCard: some View {
        ZStack(alignment: .top) {
            YUEWebLookupWebView(model: model)
            if model.loading {
                ProgressView(value: model.progress)
                    .progressViewStyle(.linear)
                    .tint(Self.peach)
            }
            // 933 断网不再只剩空白页：错误字 + 重新加载
            if let e = model.loadError933, !model.loading {
                VStack(spacing: 12) {
                    Image(systemName: "wifi.slash").font(.system(size: 30)).foregroundStyle(Self.peach)
                    Text("网页加载失败").font(.system(size: 17, weight: .semibold)).foregroundStyle(Self.ink)
                    Text(e).font(.system(size: 14)).foregroundStyle(Self.gray)
                        .multilineTextAlignment(.center).padding(.horizontal, 24)
                    Button("重新加载") { load() }
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 20).frame(height: 40)
                        .background(Self.peach, in: Capsule()).buttonStyle(.plain).hit44(2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white)
            }
        }
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Self.peach.opacity(0.12), lineWidth: 1)
        }
        .shadow(color: Color(red: 80/255, green: 55/255, blue: 30/255).opacity(0.12), radius: 10, x: 0, y: 8)   // 621 网页卡影 y8
    }

    // 底部悬浮读取条68（617 包 .rd）：图标44圆角14 + 说明 + 读取钮38
    private var readButton: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform")
                .font(.system(size: 20))   // 621 读取条图标20
                .foregroundStyle(Self.peach)
                .frame(width: 44, height: 44)
                .background { RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Self.peach.opacity(0.12)) }
            VStack(alignment: .leading, spacing: 3) {   // 621 副题 mt3
                Text("从此页读取")
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(Self.ink).lineLimit(1)
                Text("封面 · 简介 · 出版社")
                    .font(.system(size: 12.5)).foregroundStyle(Self.gray).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                Task { await readPage() }
            } label: {
                if reading {
                    ProgressView().tint(.white).frame(width: 72, height: 38)
                } else {
                    Text("读取")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 18).frame(height: 38)
                }
            }
            .buttonStyle(.plain)
            .background { Capsule().fill(Self.peach) }   // 621 平面读取钮
            .contentShape(Capsule())
            .disabled(reading)
            .accessibilityLabel("从此页读取封面和简介")
        }
        .padding(.horizontal, 12)
        .frame(height: 68)
        .background { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Self.card617) }   // 621 平面读取条
        .shadow(color: Color(red: 80/255, green: 55/255, blue: 30/255).opacity(0.20), radius: 15, y: 10)   // 621 影 0/10/30
    }

    private func searchURL() -> URL? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let term = q.isEmpty ? initialQuery : q
        let enc = YUEMetadataFetcher.encode(term)
        switch site {
        case .douban: return URL(string: "https://search.douban.com/book/subject_search?search_text=\(enc)")
        case .baidu: return URL(string: "https://www.baidu.com/s?wd=\(YUEMetadataFetcher.encode(term + " 豆瓣读书"))")
        }
    }

    private func load() {
        guard let url = searchURL() else { notice = "先输入书名，再查找"; return }
        model.load(url)
    }

    private func readPage() async {
        guard let wv = model.webView, wv.url != nil else {
            notice = model.loadError933.map { "网页还没加载出来（\($0)），重新加载后再读取" } ?? "网页还没加载出来，稍等或点刷新后再读取"
            return
        }
        // 937 页面还在加载时读取只会读到半截/空，原报「此页没有读到」误导；
        // JS 执行失败也与真没信息分开明说
        if model.loading {
            notice = "网页还在加载，等加载完再点「读取」。"
            return
        }
        reading = true
        defer { reading = false }
        do {
            let result = try await wv.evaluateJavaScript(YUEWebBookScraper.script)
            let info = YUEWebBookScraper.parse((result as? String) ?? "")
            if info.isEmpty {
                notice = "此页没有读到书籍信息，换到书籍详情页再读取。"
            } else {
                found = info
            }
        } catch {
            notice = "读取失败：\(error.localizedDescription)。刷新网页后再试。"
        }
    }
}

/// WKWebView 状态（进度、能否后退）
@MainActor
@Observable
final class YUEWebLookupModel {
    var loading = false
    var progress: Double = 0
    var canGoBack = false
    var loadError933: String? = nil   // 933 网页加载失败原因
    @ObservationIgnored weak var webView: WKWebView?
    @ObservationIgnored private var pending: URL?

    func load(_ url: URL) {
        loadError933 = nil
        if let wv = webView { wv.load(URLRequest(url: url)) } else { pending = url }
    }

    func attach(_ wv: WKWebView) {
        webView = wv
        if let p = pending { pending = nil; wv.load(URLRequest(url: p)) }
    }
}

struct YUEWebLookupWebView: UIViewRepresentable {
    let model: YUEWebLookupModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.customUserAgent = YUEWebBookScraper.desktopUA
        wv.allowsBackForwardNavigationGestures = true
        wv.navigationDelegate = context.coordinator
        wv.uiDelegate = context.coordinator
        context.coordinator.observe(wv)
        model.attach(wv)
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.observers.removeAll()
        uiView.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let model: YUEWebLookupModel
        var observers: [NSKeyValueObservation] = []
        init(model: YUEWebLookupModel) { self.model = model }

        func observe(_ wv: WKWebView) {
            observers = [
                wv.observe(\.estimatedProgress, options: [.new]) { [weak self] w, _ in
                    let p = w.estimatedProgress
                    Task { @MainActor in self?.model.progress = p }
                },
                wv.observe(\.isLoading, options: [.new]) { [weak self] w, _ in
                    let l = w.isLoading
                    Task { @MainActor in self?.model.loading = l }
                },
                wv.observe(\.canGoBack, options: [.new]) { [weak self] w, _ in
                    let b = w.canGoBack
                    Task { @MainActor in self?.model.canGoBack = b }
                },
            ]
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            model.loadError933 = nil
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            model.loadError933 = nil
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            report933(error)
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            report933(error)
        }
        private func report933(_ error: Error) {
            let e = error as NSError
            if e.domain == NSURLErrorDomain, e.code == NSURLErrorCancelled { return }
            model.loading = false
            model.loadError933 = e.localizedDescription
        }

        /// target=_blank 的链接（百度结果、豆瓣部分链接）在当前页打开
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
            return nil
        }
    }
}

// MARK: - 确认面板

struct YUEWebLookupConfirmView: View {
    let info: YUEWebBookInfo
    let current: YUEWebLookupFill
    let accent: Color
    let onFill: (YUEWebLookupFill) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var pick: Set<Item>
    @State private var applying = false
    @State private var notice: String?

    enum Item: Hashable { case cover, title, author, translator, publisher, pubYear, isbn, summary }

    init(info: YUEWebBookInfo, current: YUEWebLookupFill, accent: Color, onFill: @escaping (YUEWebLookupFill) -> Void) {
        self.info = info
        self.current = current
        self.accent = accent
        self.onFill = onFill
        var p = Set<Item>()
        if info.coverURL != nil { p.insert(.cover) }
        if !info.summary.isEmpty { p.insert(.summary) }
        if !info.publisher.isEmpty { p.insert(.publisher) }
        // 书名/作者：草稿里空着（或占位）才默认勾
        if !info.title.isEmpty, (current.title ?? "").trimmingCharacters(in: .whitespaces).isEmpty { p.insert(.title) }
        if !info.author.isEmpty, YUEZhFold.isPlaceholderAuthor(current.author ?? "") { p.insert(.author) }
        _pick = State(initialValue: p)
    }

    // 958 内联 Binding 抽显式类型计算属性（减 body 类型推断负担，逻辑不变）
    private var noticeBinding958: Binding<Bool> {
        Binding<Bool>(get: { notice != nil }, set: { if !$0 { notice = nil } })
    }

    var body: some View {
        NavigationStack {
            ZStack {
                YUEPkg621.pageBackground   // 621 确认面板包底 + 噪点
                List {
                if let url = info.coverURL {
                    row(.cover, "封面") {
                        AsyncImage(url: url) { phase in
                            if let img = phase.image { img.resizable().scaledToFill() } else { Color(.secondarySystemBackground) }
                        }
                        .frame(width: 44, height: 66)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }
                textRow(.title, "书名", info.title)
                textRow(.author, "作者", info.author)
                textRow(.translator, "译者", info.translator)
                textRow(.publisher, "出版社", info.publisher)
                textRow(.pubYear, "出版年", info.pubYear)
                textRow(.isbn, "ISBN", info.isbn)
                textRow(.summary, "简介", info.summary)
                }
                .scrollContentBackground(.hidden)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("从此页读取").font(YUEPkg621.serif(18)).foregroundStyle(YUEPkg621.ink)
                }
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if applying {
                        ProgressView()
                    } else {
                        Button(pick.isEmpty ? "先勾选" : "填入") { Task { await apply() } }
                            .bold()
                            .disabled(pick.isEmpty)
                            .accessibilityHint(pick.isEmpty ? "先勾选要填入的内容" : "")
                    }
                }
            }
            .alert("提示", isPresented: noticeBinding958) {
                Button("好") { notice = nil }
            } message: { Text(notice ?? "") }
        }
        .environment(\.colorScheme, .light)
        .tint(Color(red: 152/255, green: 97/255, blue: 59/255))
    }

    @ViewBuilder
    private func textRow(_ item: Item, _ label: String, _ value: String) -> some View {
        if !value.isEmpty {
            row(item, label) {
                Text(value)
                    .font(.system(size: 14))
                    .foregroundStyle(YUEPkg621.ink)
                    .lineLimit(item == .summary ? 8 : 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func row<V: View>(_ item: Item, _ label: String, @ViewBuilder content: () -> V) -> some View {
        Button {
            if pick.contains(item) { pick.remove(item) } else { pick.insert(item) }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: pick.contains(item) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(pick.contains(item) ? accent : YUEPkg621.sub)
                    .frame(width: 24)
                Text(label)
                    .font(.system(size: 14))
                    .foregroundStyle(YUEPkg621.sub)
                    .frame(width: 48, alignment: .leading)
                content()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(YUEPkg621.card)   // 621 平面卡行底 #E9DCC8，无玻璃
    }

    private func apply() async {
        applying = true
        defer { applying = false }
        var fill = YUEWebLookupFill()
        if pick.contains(.title), !info.title.isEmpty { fill.title = info.title }
        if pick.contains(.publisher), !info.publisher.isEmpty { fill.publisher = info.publisher }

        // 作者 / 译者：书籍信息只有一个「作者」栏，译者以「作者 著；译者 译」形式写进去
        var authorBase = pick.contains(.author) && !info.author.isEmpty ? info.author : nil
        if pick.contains(.translator), !info.translator.isEmpty {
            let base = authorBase ?? (current.author ?? "")
            let b = YUEZhFold.isPlaceholderAuthor(base) ? "" : base.trimmingCharacters(in: .whitespaces)
            authorBase = b.isEmpty ? "\(info.translator) 译" : "\(b) 著；\(info.translator) 译"
        }
        fill.author = authorBase

        // 简介；出版年 / ISBN 没有单独的栏，勾了就附在简介末尾
        var extra: [String] = []
        if pick.contains(.pubYear), !info.pubYear.isEmpty { extra.append("出版年：\(info.pubYear)") }
        if pick.contains(.isbn), !info.isbn.isEmpty { extra.append("ISBN：\(info.isbn)") }
        if pick.contains(.summary), !info.summary.isEmpty || !extra.isEmpty {
            fill.summary = ([info.summary].filter { !$0.isEmpty } + extra).joined(separator: "\n")
        } else if !extra.isEmpty {
            let base = (current.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            fill.summary = ([base].filter { !$0.isEmpty } + extra).joined(separator: "\n")
        }

        if pick.contains(.cover), let url = info.coverURL {
            if let jpeg = await YUEWebBookScraper.downloadCoverJPEG(url, page: info.pageURL) {
                fill.coverJPEG = jpeg
            } else {
                fill.coverFailed = true
            }
        }
        onFill(fill)
    }
}
