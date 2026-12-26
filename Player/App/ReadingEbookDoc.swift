import Foundation

// MARK: - 阅读：EPUB / TXT 解析（只给阅读用）

struct ReadTocItem: Hashable, Identifiable, Codable {
    var id: String { "\(chapter)|\(level)|\(title)|\(fraction)" }
    var title: String
    var chapter: Int
    var level: Int = 0
    /// 1.23.238 生成目录：标题在这一章里的位置（0…1）
    var fraction: Double = 0
}

/// 小型 XML 树（container.xml / OPF / nav / NCX）
final class ReadXMLNode {
    let name: String
    let attrs: [String: String]
    var children: [ReadXMLNode] = []
    var text = ""
    weak var parent: ReadXMLNode?
    init(name: String, attrs: [String: String]) { self.name = name; self.attrs = attrs }

    func attr(_ k: String) -> String? { attrs[k.lowercased()] }
    func all(_ n: String) -> [ReadXMLNode] {
        var out: [ReadXMLNode] = []
        func go(_ x: ReadXMLNode) { for c in x.children { if c.name == n { out.append(c) }; go(c) } }
        go(self)
        return out
    }
    func first(_ n: String) -> ReadXMLNode? { all(n).first }
    var fullText: String { text + children.map(\.fullText).joined() }
    func depth(of n: String) -> Int { var d = 0; var p = parent; while let x = p { if x.name == n { d += 1 }; p = x.parent }; return d }
}

final class ReadXML: NSObject, XMLParserDelegate {
    private var root: ReadXMLNode?
    private var stack: [ReadXMLNode] = []

    static func parse(_ d: Data) -> ReadXMLNode? {
        var data = d
        // XHTML 里常见的 HTML 实体 XMLParser 不认识，先换成数字实体
        if var s = String(data: d, encoding: .utf8) {
            for (k, v) in ["&nbsp;": "&#160;", "&copy;": "&#169;", "&mdash;": "&#8212;", "&ndash;": "&#8211;", "&hellip;": "&#8230;",
                           "&ldquo;": "&#8220;", "&rdquo;": "&#8221;", "&lsquo;": "&#8216;", "&rsquo;": "&#8217;", "&middot;": "&#183;"] {
                s = s.replacingOccurrences(of: k, with: v)
            }
            data = Data(s.utf8)
        }
        let x = ReadXML()
        let p = XMLParser(data: data)
        p.delegate = x
        p.shouldProcessNamespaces = false
        p.shouldResolveExternalEntities = false
        _ = p.parse()
        return x.root
    }

    private static func local(_ n: String) -> String {
        (n.split(separator: ":").last.map(String.init) ?? n).lowercased()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        var a: [String: String] = [:]
        for (k, v) in attributeDict { a[Self.local(k)] = v; a[k.lowercased()] = v }
        let n = ReadXMLNode(name: Self.local(elementName), attrs: a)
        n.parent = stack.last
        if let p = stack.last { p.children.append(n) } else { root = n }
        stack.append(n)
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        stack.last?.text += string
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        _ = stack.popLast()
    }
}

// MARK: - EPUB

final class ReadEpub {
    let root: URL
    var title: String = ""
    var spine: [URL] = []
    var toc: [ReadTocItem] = []

    private init(root: URL) { self.root = root }

    /// 相对路径解析（处理 ../ 和 %20）
    static func resolve(_ base: String, _ href: String) -> String {
        let h = (href.components(separatedBy: "#").first ?? href).removingPercentEncoding ?? href
        var parts = base.isEmpty ? [] : base.split(separator: "/").map(String.init)
        for c in h.split(separator: "/").map(String.init) {
            if c == "." || c.isEmpty { continue }
            if c == ".." { if !parts.isEmpty { parts.removeLast() } } else { parts.append(c) }
        }
        return parts.joined(separator: "/")
    }
    static func dirOf(_ path: String) -> String { (path as NSString).deletingLastPathComponent }

    /// 解压（已经解压过就直接用）并解析
    static func open(_ file: URL) throws -> ReadEpub {
        let fm = FileManager.default
        let root = file.deletingLastPathComponent().appendingPathComponent("epub-" + file.deletingPathExtension().lastPathComponent, isDirectory: true)
        let marker = root.appendingPathComponent(".hark-done")
        if !fm.fileExists(atPath: marker.path) {
            try? fm.removeItem(at: root)
            let z = try ReadZip(url: file)
            try z.extractAll(to: root)
            try Data().write(to: marker)
        }
        let e = ReadEpub(root: root)
        try e.parse()
        return e
    }

    private func parse() throws {
        let fm = FileManager.default
        var opfPath = ""
        if let d = fm.contents(atPath: root.appendingPathComponent("META-INF/container.xml").path),
           let x = ReadXML.parse(d), let rf = x.first("rootfile"), let p = rf.attr("full-path") {
            opfPath = p
        } else if let any = fm.enumerator(atPath: root.path)?.compactMap({ $0 as? String }).first(where: { $0.lowercased().hasSuffix(".opf") }) {
            opfPath = any
        }
        guard !opfPath.isEmpty, let od = fm.contents(atPath: root.appendingPathComponent(opfPath).path), let opf = ReadXML.parse(od) else {
            throw AppError.message("EPUB 文件结构无法识别")
        }
        let base = Self.dirOf(opfPath)
        title = opf.first("title")?.fullText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var items: [String: (href: String, type: String, props: String)] = [:]
        for it in opf.all("item") {
            guard let id = it.attr("id"), let href = it.attr("href") else { continue }
            items[id] = (Self.resolve(base, href), it.attr("media-type") ?? "", it.attr("properties") ?? "")
        }
        var paths: [String] = []
        let spineNode = opf.first("spine")
        for ref in spineNode?.all("itemref") ?? [] {
            if let id = ref.attr("idref"), let it = items[id] { paths.append(it.href) }
        }
        if paths.isEmpty {
            paths = items.values.filter { $0.type.contains("html") }.map { $0.href }.sorted { ReadExt.natural($0, $1) }
        }
        spine = paths.map { root.appendingPathComponent($0) }
        guard !spine.isEmpty else { throw AppError.message("EPUB 里没有章节") }
        func index(_ path: String) -> Int? { paths.firstIndex(of: path) }

        // nav（EPUB3）
        if let nav = items.values.first(where: { $0.props.contains("nav") }),
           let d = fm.contents(atPath: root.appendingPathComponent(nav.href).path), let x = ReadXML.parse(d) {
            let navs = x.all("nav")
            let tocNav = navs.first { ($0.attr("type") ?? "").contains("toc") } ?? navs.first
            let navBase = Self.dirOf(nav.href)
            for a in tocNav?.all("a") ?? [] {
                guard let href = a.attr("href"), let i = index(Self.resolve(navBase, href)) else { continue }
                let t = a.fullText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { toc.append(ReadTocItem(title: t, chapter: i, level: max(0, a.depth(of: "ol") - 1))) }
            }
        }
        // NCX（EPUB2）
        if toc.isEmpty {
            let ncxId = spineNode?.attr("toc")
            let ncx = ncxId.flatMap { items[$0] } ?? items.values.first { $0.type.contains("ncx") }
            if let ncx, let d = fm.contents(atPath: root.appendingPathComponent(ncx.href).path), let x = ReadXML.parse(d) {
                let nb = Self.dirOf(ncx.href)
                for np in x.all("navpoint") {
                    guard let src = np.children.first(where: { $0.name == "content" })?.attr("src"), let i = index(Self.resolve(nb, src)) else { continue }
                    let t = np.children.first(where: { $0.name == "navlabel" })?.fullText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if !t.isEmpty { toc.append(ReadTocItem(title: t, chapter: i, level: np.depth(of: "navpoint"))) }
                }
            }
        }
        if toc.isEmpty {
            toc = spine.indices.map { ReadTocItem(title: "第 \($0 + 1) 节", chapter: $0) }
        }
    }

    func chapterTitle(_ i: Int) -> String {
        toc.last(where: { $0.chapter <= i })?.title ?? title
    }

    /// 章节纯文本（搜索 / 朗读）
    func plainText(_ i: Int) -> String {
        guard spine.indices.contains(i), let d = FileManager.default.contents(atPath: spine[i].path) else { return "" }
        let s = String(data: d, encoding: .utf8) ?? String(decoding: d, as: UTF8.self)
        return Self.strip(s)
    }

    static func strip(_ html: String) -> String {
        var s = html
        for p in [#"(?is)<head.*?</head>"#, #"(?is)<script.*?</script>"#, #"(?is)<style.*?</style>"#] {
            s = s.replacingOccurrences(of: p, with: "", options: .regularExpression)
        }
        s = s.replacingOccurrences(of: #"(?i)<br\s*/?>|</p>|</div>|</h[1-6]>|</li>"#, with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        for (k, v) in ["&nbsp;": " ", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#160;": " ", "&apos;": "'", "&amp;": "&"] {
            s = s.replacingOccurrences(of: k, with: v)
        }
        s = s.replacingOccurrences(of: #"\n[ \t\u3000]*\n+"#, with: "\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 1.23.195 封面 / 作者：压缩包和解开的目录走同一套（names = 包内全部路径，read = 按路径取数据）
    struct Pack {
        var names: [String]
        var read: (String) -> Data?
        func find(_ path: String) -> String? {
            let p = path.removingPercentEncoding ?? path
            if names.contains(p) { return p }
            let l = p.lowercased()
            return names.first { $0.lowercased() == l }
        }
        func data(_ path: String) -> Data? { find(path).flatMap(read) }
        static func zip(_ z: ReadZip) -> Pack {
            Pack(names: z.entries.map(\.name)) { n in z.entries.first { $0.name == n }.flatMap { try? z.data($0) } }
        }
        static func dir(_ root: URL) -> Pack {
            let all = (FileManager.default.enumerator(atPath: root.path)?.compactMap { $0 as? String } ?? []).filter { !$0.hasPrefix(".") }
            return Pack(names: all) { n in FileManager.default.contents(atPath: root.appendingPathComponent(n).path) }
        }
        /// 本地文件 → 包（EPUB 压缩包，或网盘里解开的 EPUB 目录 / 已解压目录）
        static func open(_ file: URL) -> Pack? {
            let root = file.deletingLastPathComponent().appendingPathComponent("epub-" + file.deletingPathExtension().lastPathComponent, isDirectory: true)
            if FileManager.default.fileExists(atPath: root.appendingPathComponent(".hark-done").path) { return dir(root) }
            if let z = try? ReadZip(url: file) { return zip(z) }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: file.path, isDirectory: &isDir), isDir.boolValue { return dir(file) }
            return nil
        }
        var opfPath: String? {
            if let d = data("META-INF/container.xml"), let x = ReadXML.parse(d), let p = x.first("rootfile")?.attr("full-path"), find(p) != nil { return find(p) }
            return names.first { $0.lowercased().hasSuffix(".opf") }
        }
        var isImage: (String) -> Bool { { FileKinds.image.contains(($0 as NSString).pathExtension.lowercased()) } }   // 881 EPUB 内图补 heic/heif，与封面统一集合
    }

    static func author(_ z: ReadZip) -> String? { author(Pack.zip(z)) }
    static func author(_ k: Pack) -> String? {
        guard let p = k.opfPath, let d = k.data(p), let x = ReadXML.parse(d) else { return nil }
        let a = x.all("creator").map { $0.fullText.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return a.isEmpty ? nil : a.joined(separator: "、")
    }
    /// 1.23.214 OPF dc:identifier 里的 ISBN
    static func isbn(_ k: Pack) -> String? {
        guard let p = k.opfPath, let d = k.data(p), let x = ReadXML.parse(d) else { return nil }
        return ReadISBN.extract(x.all("identifier").map(\.fullText))
    }
    static func title(_ k: Pack) -> String? {
        guard let p = k.opfPath, let d = k.data(p), let x = ReadXML.parse(d) else { return nil }
        let t = x.first("title")?.fullText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? nil : t
    }

    static func coverData(_ z: ReadZip) -> Data? { coverData(Pack.zip(z)) }

    /// 顺序：OPF meta cover（id 或直接路径）→ properties=cover-image → guide type=cover（页面里第一张图）→ id/href 带 cover 的图片
    /// → 第一个 spine 页面里的第一张图 → 名字带 cover 的图片 → 第一张够大的图
    static func coverData(_ k: Pack, ok: @escaping (Data) -> Bool = { _ in true }) -> Data? {
        // 1.23.203 每个候选都要能解码成图才算（以前第一个候选是坏图 / SVG / 太小就直接失败，后面的不试了）
        var tried = Set<String>()
        func good(_ d: Data?) -> Data? { guard let d, d.count > 512, ok(d) else { return nil }; return d }
        func imgIn(_ page: String) -> Data? {
            guard tried.insert(page).inserted else { return nil }
            guard let d = k.data(page) else { return nil }
            if k.isImage(page) { return good(d) }
            guard let h = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) else { return nil }
            let pat = #"(?:<img[^>]*?\ssrc|<image[^>]*?(?:xlink:)?href)\s*=\s*["']([^"']+)["']"#
            guard let r = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]) else { return nil }
            for m in r.matches(in: h, range: NSRange(h.startIndex..., in: h)) {
                guard let rr = Range(m.range(at: 1), in: h) else { continue }
                let src = String(h[rr]).components(separatedBy: "#")[0]
                if let d = good(k.data(resolve(dirOf(page), src))) { return d }
            }
            return nil
        }
        if let op = k.opfPath, let od = k.data(op), let opf = ReadXML.parse(od) {
            let base = dirOf(op)
            let items = opf.all("item")
            func href(_ it: ReadXMLNode?) -> String? { it?.attr("href").map { resolve(base, $0) } }
            var cands: [String] = []
            if let cid = opf.all("meta").first(where: { ($0.attr("name") ?? "").lowercased() == "cover" })?.attr("content") {
                if let h = href(items.first { $0.attr("id") == cid }) { cands.append(h) } else { cands.append(resolve(base, cid)) }
            }
            if let h = href(items.first { ($0.attr("properties") ?? "").contains("cover-image") }) { cands.append(h) }
            for r in opf.all("reference") where (r.attr("type") ?? "").lowercased().contains("cover") {
                if let h = r.attr("href") { cands.append(resolve(base, h.components(separatedBy: "#")[0])) }
            }
            if let h = href(items.first { (($0.attr("id") ?? "") + ($0.attr("href") ?? "")).lowercased().contains("cover") && ($0.attr("media-type") ?? "").hasPrefix("image") }) { cands.append(h) }
            if let h = href(items.first { ($0.attr("id") ?? "").lowercased().contains("cover") && ($0.attr("media-type") ?? "").contains("html") }) { cands.append(h) }
            if let first = opf.first("spine")?.all("itemref").first?.attr("idref"), let h = href(items.first { $0.attr("id") == first }) { cands.append(h) }
            for c in cands { if let d = imgIn(c) { return d } }
        }
        let imgs = k.names.filter(k.isImage).filter { !$0.contains("__MACOSX") }
        let named = imgs.filter { let l = ($0 as NSString).lastPathComponent.lowercased(); return l.contains("cover") || l.contains("表紙") || l.contains("封面") || l.contains("표지") || l.hasPrefix("front") }
        for n in named.prefix(4) where !tried.contains(n) { tried.insert(n); if let d = good(k.read(n)) { return d } }
        for n in imgs.prefix(8) where !tried.contains(n) { tried.insert(n); if let d = k.read(n), d.count > 8 * 1024, ok(d) { return d } }
        return imgs.first.flatMap { good(k.read($0)) }
    }
}

// MARK: - TXT

struct ReadTxtChapter: Hashable {
    var title: String
    var text: String
}

enum ReadTxt {
    /// 1.23.198 编码识别：BOM → 无 BOM 的 UTF-16（看 0x00 分布）→ UTF-8 → GBK / Big5 按常用字命中率打分；去掉残留的 BOM
    static func decode(_ d: Data) -> String {
        var s = detect(d)
        if s.hasPrefix("\u{FEFF}") { s.removeFirst() }
        return s
    }
    /// 1.23.199 也给字幕 / NFO / CUE / M3U 共用（GBK/Big5 打分、无 BOM UTF-16、去 BOM）
    static func detect(_ d: Data) -> String {
        let b = [UInt8](d.prefix(4))
        if b.count >= 3, b[0] == 0xEF, b[1] == 0xBB, b[2] == 0xBF { return String(decoding: d.dropFirst(3), as: UTF8.self) }
        if b.count >= 2, b[0] == 0xFF, b[1] == 0xFE, let s = String(data: d.dropFirst(2), encoding: .utf16LittleEndian) { return s }
        if b.count >= 2, b[0] == 0xFE, b[1] == 0xFF, let s = String(data: d.dropFirst(2), encoding: .utf16BigEndian) { return s }
        // 无 BOM UTF-16：ASCII / 换行在一侧是 0x00
        let sample = [UInt8](d.prefix(8192))
        if sample.count >= 64 {
            var ze = 0, zo = 0
            for (i, x) in sample.enumerated() where x == 0 { if i % 2 == 0 { ze += 1 } else { zo += 1 } }
            let half = sample.count / 2
            if zo > half / 5, ze < half / 50, let s = String(data: d, encoding: .utf16LittleEndian) { return s }
            if ze > half / 5, zo < half / 50, let s = String(data: d, encoding: .utf16BigEndian) { return s }
        }
        if let s = String(data: d, encoding: .utf8) { return s }
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let big5 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue)))
        let g = String(data: d, encoding: gb)
        let t = String(data: d, encoding: big5)
        switch (g, t) {
        case let (g?, t?): return score(t) > score(g) ? t : g
        case let (g?, nil): return g
        case let (nil, t?): return t
        default: return String(data: d, encoding: .isoLatin1) ?? String(decoding: d, as: UTF8.self)
        }
    }
    /// 常用字（简 + 繁）
    private static let common: Set<Character> = {
        let hans = "的一是不了在人有我他这个们中来上大为和国地到以说时要就出会可也你对生能而子那得于着下自之年过发后作里用道行所然家种事成方多经么去法学如都同现当没动面起看定天分还进好小部其些主样理心她本前开但因只从想实日者意无力它与长把机十民第公此已工使情明性知全三又关点正业外将两高间由问很最重并物手应向头文体相见被利什二等产或新己制身果加西月话合回特代内信表化老给世位次度门任常先海通教儿原东声提立及比员解水名真论处走义各入几口认条平气题活更别打女变四神总何电数安少报才结反受目太量再感建务做接必场件计管期直资命山金指许统区保至队形社便空决治展马科司五基眼书非则听白却界达光放强即像难且权思王象完设色路记南品住告类求据程北边死张该交规万取拉格望觉术领共确传师观清今切让识候带导争运笑飞风步改收根干造言联持组每车亲极林服快办议往元士证近失转夫令准布始怎呢存未远叫台单影具罗字爱击流备兵连调深商算质团集百需价花华城石级整府离况请技际约示复病息究线似官火断精满支视消越器容照须九增研写称八功吗包片史委乎查轻易早曾除农找装广显吧阿李标谈吃图念六引历首医局突专费号尽另周较注语仅考落青随选列武红响虽推势参希古众构房半节土投某案黑维革划敌致陈律足态护七兴派孩验责营星够章音跟志底站严巴例防族供效续施留讲型料终答紧黄绝奇察母京段依批群项故按河米围江织害斗双境客纪采举杀攻父苏密低朝友诉止细愿千值仍男钱破网热助倒育属坐帝限船脸职速刻乐否刚威毛状率甚独球般普怕弹校苦创假久错承印晚兰试股拿脑预谁益阳若哪微尼继送急血惊伤素药适波夜省初喜卫源食险待述陆习置居劳财环排福纳欢雷警获模充负云停木游龙树疑层冷射略范竟句室异激汉村策演简卡罪判担州静退既衣您宗积余痛检差富灵协角占配征修皮挥胜降阶审沉坚善妈刘读啊超免压银买皇养怀执副乱抗犯追帮宣佛岁航优怪香著田铁控左右份穿艺背阵草脚概恶块顿敢守酒岛托央户烈洋哥索胡款靠评版宝座释景顾弟登货互付伯慢欧换闻危忙核暗姐介坏讨丽良序升监临亮露永呼味野架域沙掉括鱼杂误吉减编楚肯测败屋跑梦散温困剑渐封救贵枪缺楼县"
        var set = Set(hans)
        for c in ReadName.toHant(hans) { set.insert(c) }
        return set
    }()
    private static func score(_ s: String) -> Double {
        var hit = 0, cjk = 0
        for c in s.prefix(20_000) {
            guard let u = c.unicodeScalars.first?.value, u >= 0x3400 else { continue }
            cjk += 1
            if common.contains(c) { hit += 1 }
        }
        return cjk == 0 ? 0 : Double(hit) / Double(cjk)
    }

    static let headingPattern = #"(?m)^[ \t\u3000]*((第[0-9０-９零〇一二三四五六七八九十百千万两]+[章回节節卷集部篇话話][^\n]{0,40})|((Chapter|CHAPTER)\s+[0-9IVXLCivxlc]+[^\n]{0,40})|((序章|序言|楔子|引子|尾声|尾聲|后记|後記|番外)[^\n]{0,30}))[ \t\u3000]*$"#

    static let numberedPattern = #"(?m)^[ \t\u3000]*(([0-9０-９]{1,3}[.．、][ \t\u3000]*[^\n。！？，]{1,28})|([一二三四五六七八九十百]{1,4}、[ \t\u3000]*[^\n。！？，]{1,28}))[ \t\u3000]*$"#

    static func load(_ url: URL) throws -> [ReadTxtChapter] {
        let d = try Data(contentsOf: url, options: .mappedIfSafe)
        let s = decode(d).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return split(s)
    }

    static func split(_ s: String) -> [ReadTxtChapter] {
        let ns = s as NSString
        var out: [ReadTxtChapter] = []
        if let re = try? NSRegularExpression(pattern: headingPattern) {
            var ms = re.matches(in: s, range: NSRange(location: 0, length: ns.length))
            // 1.23.238 没有「第X章」时再试「1.」「一、」这类写法
            if ms.count < 2, let re2 = try? NSRegularExpression(pattern: numberedPattern) {
                ms = re2.matches(in: s, range: NSRange(location: 0, length: ns.length))
            }
            if ms.count >= 2 {
                let pre = ns.substring(to: ms[0].range.location).trimmingCharacters(in: .whitespacesAndNewlines)
                if !pre.isEmpty { out.append(ReadTxtChapter(title: "开始", text: pre)) }
                for (i, m) in ms.enumerated() {
                    let title = ns.substring(with: m.range).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}")))
                    let start = m.range.location + m.range.length
                    let end = i + 1 < ms.count ? ms[i + 1].range.location : ns.length
                    let body = end > start ? ns.substring(with: NSRange(location: start, length: end - start)) : ""
                    out.append(ReadTxtChapter(title: title, text: body))
                }
                return out
            }
        }
        // 没有章节标题：按约 6000 字切
        var idx = 0, n = 1
        let len = ns.length
        while idx < len {
            var end = min(len, idx + 6000)
            if end < len {
                let r = ns.range(of: "\n", options: [], range: NSRange(location: end, length: min(800, len - end)))
                if r.location != NSNotFound { end = r.location + 1 }
            }
            out.append(ReadTxtChapter(title: "第 \(n) 部分", text: ns.substring(with: NSRange(location: idx, length: end - idx))))
            idx = end; n += 1
        }
        if out.isEmpty { out.append(ReadTxtChapter(title: "正文", text: s)) }
        return out
    }

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    static func html(_ c: ReadTxtChapter, css: String) -> String {
        var h = "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no\"><style id=\"hark-read\">\(css)</style></head><body><h2 class=\"hark-ch\">\(esc(c.title))</h2>"
        for line in c.text.split(separator: "\n") {
            let t = line.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{3000}")))
            if !t.isEmpty { h += "<p>\(esc(t))</p>" }
        }
        h += "</body></html>"
        return h
    }
}
