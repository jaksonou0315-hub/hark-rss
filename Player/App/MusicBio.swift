import SwiftUI

/// 1.23.223 歌手简介 / 专辑简介（只在打开歌手页 / 专辑页时查，不批量）。
/// 主源网易云音乐（名字对得上才用），歌手备用维基百科（MBID → Wikidata → zh/en 摘要，8 秒超时静默失败）。
/// 出生 / 国家 / 流派来自 MusicBrainz（别名查询时顺带存在 music.artistMBInfo，不另外请求）。
/// 缓存 Caches/music-bio：命中 30 天，查无 7 天。
struct MusicBioResult: Codable {
    var text: String?
    var source: String?
    var at: Date
    /// 933 true = 网络/服务失败（不是查无）：不写 7 天负缓存，界面显失败可重试
    var failed933: Bool? = nil
}

enum MusicBio {
    static let infoKey = "music.artistMBInfo"   // MBID → ["begin": 年, "country": 代码, "tags": "pop|country"]
    static var dir: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("music-bio", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static var ua: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1"
        return "HarkPlayer/\(v) (jaksonou0315@gmail.com)"
    }

    // MARK: cache
    private static func cached(_ key: String) -> MusicBioResult? {
        let u = dir.appendingPathComponent(Hash.md5(key) + ".json")
        guard let d = try? Data(contentsOf: u), let r = try? JSONDecoder().decode(MusicBioResult.self, from: d) else { return nil }
        let ttl: Double = r.failed933 == true ? 3600 : (r.text == nil ? 7 * 86400 : 30 * 86400)
        return Date().timeIntervalSince(r.at) < ttl ? r : nil
    }
    private static func store(_ key: String, _ r: MusicBioResult) {
        if let d = try? JSONEncoder().encode(r) { try? d.write(to: dir.appendingPathComponent(Hash.md5(key) + ".json"), options: .atomic) }
    }

    // MARK: net
    /// 933 failed = 网络/服务失败；obj nil 且不 failed = 服务正常但没这条
    private static func get933(_ url: URL, timeout: Double = 15, lang: String? = nil, netease: Bool = false) async -> (obj: Any?, failed: Bool) {
        let host = url.host ?? ""
        guard await NetHealth.shared.ok(host) else { return (nil, true) }   // 1.23.225
        await MusicBioGate.shared.wait(host: host, gap: netease ? 0.5 : 1.0)
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        if netease { req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer") }
        if let lang { req.setValue(lang, forHTTPHeaderField: "Accept-Language") }
        for attempt in 0..<2 {
            guard let (d, r) = try? await URLSession.shared.data(for: req), let h = r as? HTTPURLResponse else {
                await NetHealth.shared.report(host, success: false); return (nil, true)
            }
            await NetHealth.shared.report(host, success: true)
            if h.statusCode == 429 || h.statusCode >= 500 {
                if attempt == 0 { try? await Task.sleep(nanoseconds: 2_000_000_000); continue }
                return (nil, true)
            }
            guard h.statusCode == 200 else { return (nil, false) }
            let obj = try? JSONSerialization.jsonObject(with: d)
            return (obj, obj == nil)
        }
        return (nil, true)
    }
    private static func url(_ base: String, _ q: [String: String]) -> URL? {
        var c = URLComponents(string: base)
        c?.queryItems = q.map { URLQueryItem(name: $0.key, value: $0.value) }
        return c?.url
    }

    /// 去 HTML、转简体、收拾空行
    static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
        t = t.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (a, b) in ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'"] { t = t.replacingOccurrences(of: a, with: b) }
        t = t.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? t
        t = t.replacingOccurrences(of: "\n\\s*\n+", with: "\n", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func n(_ s: String) -> String {
        (s.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? s).lowercased()
            .folding(options: [.widthInsensitive, .diacriticInsensitive], locale: nil)
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    /// 这位歌手的所有写法（主名 + 别名 + 显示名），规整后
    @MainActor static func names(_ artist: String) -> Set<String> {
        let c = ArtistAlias.canon(artist)
        var s: Set<String> = [n(artist), n(c), n(ArtistAlias.display(c))]
        for a in ArtistAlias.shared.names(of: c) { s.insert(n(a)) }
        return s.filter { !$0.isEmpty }
    }

    // MARK: artist
    @MainActor static func artist(_ name: String, force933: Bool = false) async -> MusicBioResult {
        let canon = ArtistAlias.canon(name)
        let key = "artist|" + canon.lowercased()
        if !force933, let c = cached(key) { return c }
        let want = names(canon)
        let mbid = ArtistAlias.shared.mbids[canon.lowercased()]
        let query = ArtistAlias.display(canon)
        var r = MusicBioResult(text: nil, source: nil, at: Date())
        var ne = await neteaseArtist(query, want: want)
        if ne.text == nil, query != canon { ne = await neteaseArtist(canon, want: want) }
        var failed933 = ne.failed
        if let t = ne.text {
            r.text = t; r.source = "网易云音乐"
        } else if let mbid {
            let w = await wikiArtist(mbid)
            failed933 = failed933 || w.failed
            if let t = w.text { r.text = t; r.source = "维基百科" }
        }
        // 933 网络失败不写 7 天负缓存（只记 1 小时失败态，界面可重试）
        if r.text == nil, failed933 { r.failed933 = true }
        store(key, r)
        return r
    }

    private static func neteaseArtist(_ q: String, want: Set<String>) async -> (text: String?, failed: Bool) {
        guard let u = url("https://music.163.com/api/search/get/web", ["s": q, "type": "100", "limit": "10", "offset": "0"]) else { return (nil, true) }
        let g1 = await get933(u, netease: true)
        guard let o = g1.obj as? [String: Any], let res = o["result"] as? [String: Any],
              let list = res["artists"] as? [[String: Any]] else { return (nil, g1.failed) }
        let hits = list.filter { a in
            var ns = [a["name"] as? String ?? ""] + ((a["alias"] as? [String]) ?? []) + ((a["alia"] as? [String]) ?? [])
            if let t = a["trans"] as? String { ns.append(t) }
            return ns.contains { !$0.isEmpty && want.contains(n($0)) }
        }
        guard hits.count == 1, let id = hits[0]["id"] else { return (nil, false) }   // 对不上或有两个同名就不显示（查无，非失败）
        guard let u2 = url("https://music.163.com/api/artist/introduction", ["id": "\(id)"]) else { return (nil, true) }
        let g2 = await get933(u2, netease: true)
        guard let d = g2.obj as? [String: Any] else { return (nil, g2.failed) }
        var parts: [String] = []
        if let b = d["briefDesc"] as? String, !b.trimmed.isEmpty { parts.append(b) }
        for x in (d["introduction"] as? [[String: Any]]) ?? [] {
            let ti = (x["ti"] as? String) ?? "", tx = (x["txt"] as? String) ?? ""
            if !tx.trimmed.isEmpty { parts.append(ti.trimmed.isEmpty ? tx : ti + "\n" + tx) }
        }
        let t = clean(parts.joined(separator: "\n\n"))
        return (t.isEmpty ? nil : t, false)
    }

    private static func wikiArtist(_ mbid: String) async -> (text: String?, failed: Bool) {
        guard let u = url("https://www.wikidata.org/w/api.php", ["action": "query", "list": "search", "srsearch": "haswbstatement:P434=\(mbid)", "format": "json"]) else { return (nil, true) }
        let g1 = await get933(u, timeout: 8)
        guard let o = g1.obj as? [String: Any] else { return (nil, g1.failed) }
        guard let q = ((o["query"] as? [String: Any])?["search"] as? [[String: Any]])?.first?["title"] as? String else { return (nil, false) }
        guard let u2 = url("https://www.wikidata.org/w/api.php", ["action": "wbgetentities", "ids": q, "props": "sitelinks", "sitefilter": "zhwiki|enwiki", "format": "json"]) else { return (nil, true) }
        let g2 = await get933(u2, timeout: 8)
        guard let e = g2.obj as? [String: Any],
              let sl = ((e["entities"] as? [String: Any])?[q] as? [String: Any])?["sitelinks"] as? [String: Any] else { return (nil, g2.failed) }
        var anyFail = false
        for (site, host, lang) in [("zhwiki", "zh.wikipedia.org", "zh-cn"), ("enwiki", "en.wikipedia.org", "en")] {
            guard let title = (sl[site] as? [String: Any])?["title"] as? String,
                  let enc = title.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let u3 = URL(string: "https://\(host)/api/rest_v1/page/summary/\(enc)") else { continue }
            let g3 = await get933(u3, timeout: 8, lang: lang)
            if g3.failed { anyFail = true; continue }
            guard let s = g3.obj as? [String: Any], let ex = s["extract"] as? String else { continue }
            let t = clean(ex)
            if !t.isEmpty { return (t, false) }
        }
        return (nil, anyFail)
    }

    // MARK: album
    @MainActor static func album(_ title: String, artist: String, force933: Bool = false) async -> MusicBioResult {
        let key = "album|" + title.lowercased() + "|" + ArtistAlias.canon(artist).lowercased()
        if !force933, let c = cached(key) { return c }
        var r = MusicBioResult(text: nil, source: nil, at: Date())
        let want = names(artist), t0 = n(title)
        if !t0.isEmpty {
            let ne = await neteaseAlbum(title + " " + ArtistAlias.display(ArtistAlias.canon(artist)), title: t0, want: want)
            if let t = ne.text { r.text = t; r.source = "网易云音乐" }
            else if ne.failed { r.failed933 = true }   // 933 失败不写 7 天负缓存
        }
        store(key, r)
        return r
    }

    private static func neteaseAlbum(_ q: String, title: String, want: Set<String>) async -> (text: String?, failed: Bool) {
        guard let u = url("https://music.163.com/api/search/get/web", ["s": q, "type": "10", "limit": "10", "offset": "0"]) else { return (nil, true) }
        let g1 = await get933(u, netease: true)
        guard let o = g1.obj as? [String: Any], let res = o["result"] as? [String: Any],
              let list = res["albums"] as? [[String: Any]] else { return (nil, g1.failed) }
        let hit = list.first { a in
            guard n(a["name"] as? String ?? "") == title else { return false }
            var ars = ((a["artists"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }
            if let one = (a["artist"] as? [String: Any])?["name"] as? String { ars.append(one) }
            return ars.contains { want.contains(n($0)) }
        }
        guard let id = hit?["id"] else { return (nil, false) }
        guard let u2 = URL(string: "https://music.163.com/api/v1/album/\(id)") else { return (nil, true) }
        let g2 = await get933(u2, netease: true)
        guard let d = g2.obj as? [String: Any], let al = d["album"] as? [String: Any],
              let desc = al["description"] as? String else { return (nil, g2.failed) }
        let t = clean(desc)
        return (t.isEmpty ? nil : t, false)
    }

    // MARK: MusicBrainz 资料（已存的）
    @MainActor static func facts(_ name: String) -> (born: String?, genres: String?) {
        guard let mbid = ArtistAlias.shared.mbids[ArtistAlias.canon(name).lowercased()],
              let all = UserDefaults.standard.dictionary(forKey: infoKey) as? [String: [String: String]], let i = all[mbid] else { return (nil, nil) }
        var born: [String] = []
        if let b = i["begin"], let y = Int(b.prefix(4)) { born.append("\(y)年") }
        if let c = i["country"], !c.isEmpty, let z = Locale(identifier: "zh_CN").localizedString(forRegionCode: c) { born.append(z) }
        let tags = (i["tags"] ?? "").split(separator: "|").map(String.init).filter { !$0.isEmpty }.prefix(2).map { genreZh[$0.lowercased()] ?? $0 }
        return (born.isEmpty ? nil : born.joined(separator: " · "), tags.isEmpty ? nil : tags.joined(separator: " · "))
    }
    static let genreZh: [String: String] = [
        "pop": "流行", "rock": "摇滚", "country": "乡村", "j-pop": "日本流行", "k-pop": "韩国流行", "mandopop": "华语流行",
        "c-pop": "华语流行", "cantopop": "粤语流行", "hip hop": "嘻哈", "rap": "说唱", "electronic": "电子", "r&b": "节奏布鲁斯",
        "rnb": "节奏布鲁斯", "folk": "民谣", "jazz": "爵士", "classical": "古典", "metal": "金属", "heavy metal": "重金属",
        "indie": "独立", "indie pop": "独立流行", "indie rock": "独立摇滚", "soundtrack": "原声", "singer-songwriter": "创作歌手",
        "dance": "舞曲", "dance-pop": "舞曲流行", "ballad": "抒情", "soul": "灵魂乐", "blues": "布鲁斯", "punk": "朋克",
        "alternative rock": "另类摇滚", "alternative": "另类", "anime": "动画", "j-rock": "日本摇滚", "synth-pop": "合成器流行",
        "funk": "放克", "reggae": "雷鬼", "latin": "拉丁", "edm": "电子舞曲", "house": "浩室", "ambient": "氛围", "new age": "新世纪",
    ]
    /// MusicBrainz 别名查询的结果里顺带存（ArtistAlias.mbAliases 调用）
    static func saveInfo(_ x: [String: Any]) {
        guard let id = x["id"] as? String else { return }
        var i: [String: String] = [:]
        if let b = (x["life-span"] as? [String: Any])?["begin"] as? String { i["begin"] = b }
        if let c = x["country"] as? String { i["country"] = c }
        let tags = ((x["tags"] as? [[String: Any]]) ?? []).sorted { ($0["count"] as? Int ?? 0) > ($1["count"] as? Int ?? 0) }.compactMap { $0["name"] as? String }
        if !tags.isEmpty { i["tags"] = tags.prefix(4).joined(separator: "|") }
        guard !i.isEmpty else { return }
        var all = (UserDefaults.standard.dictionary(forKey: infoKey) as? [String: [String: String]]) ?? [:]
        all[id] = i
        UserDefaults.standard.set(all, forKey: infoKey)
    }
    static func clearCache() {
        try? FileManager.default.removeItem(at: dir)
    }
}

actor MusicBioGate {
    static let shared = MusicBioGate()
    private var last: [String: Date] = [:]
    func wait(host: String, gap: Double) async {
        let now = Date()
        let next = max(now, (last[host] ?? .distantPast).addingTimeInterval(gap))
        last[host] = next
        let d = next.timeIntervalSince(now)
        if d > 0 { try? await Task.sleep(nanoseconds: UInt64(d * 1_000_000_000)) }
    }
}

// MARK: 界面

private struct BioFullSheet: View {
    var title: String
    var text: String
    var source: String?
    @Environment(\.dismiss) private var dismiss
    @State private var contentH605: CGFloat = 0   // 605 简介自然高(量内层, 不量外层防自锁)
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(text).font(.system(size: 16)).lineSpacing(5).textSelection(.enabled)   // 934 主字同播放菜单 16
                    if let source { Text("来源：" + source).font(.system(size: 12)).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)   // 934 边距同播放菜单 16
                // 605 量 ScrollView 内层 VStack 自然高(含20边距), 打开后文本不变只量一次定档
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentH605 = $0 }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .scrollContentBackground(.hidden)   // 934 去海军蓝底，露系统玻璃 sheet 底同播放菜单
        }
        .environment(\.colorScheme, .dark)
        .environment(\.isWhitePage758, false)
        .environment(\.isSheetGlass787, true)
        .preferredColorScheme(.dark)
        .tint(.white)
        .dynamicTypeSize(.large)   // 934 字号锁定（原没有）
        // 605 短简介初始档贴合内容(内层高+导航栏44+底部20, 封顶屏高/3), 长简介先1/3上拉 large;
        // 未量到先屏高/3, 量到后系统动画收紧
        .sheetSize623(.fixed, corner787: 38)   // 623 含导航栈/列表归fixed
    }

    private var detentH605: CGFloat {
        let cap = Device.windowSize.height / 3
        return contentH605 > 0 ? min(contentH605 + 44 + 20, cap) : cap
    }
}

/// 歌手页底部「关于」卡；页内没有简介整块不显示（锁定版式不变）。
/// 1053 H2：i 钮 sheet 传 showEmpty1053=true——查无简介时显「暂无歌手简介」
/// + 出生/流派 facts 独立呈现，不再空白 sheet、facts 不被简介缺失吞掉。
struct ArtistAboutCard: View {
    var name: String
    var ink806: Color? = nil   // 806 歌手页按背景明暗显式传墨色
    var showEmpty1053 = false   // 1053 只 i 钮 sheet 传 true；页内底部卡保持查无即隐藏
    var inset1063: CGFloat = 16   // 1063 iPad 整宽边距32（默认16手机不变）
    @State private var r: MusicBioResult?
    @State private var full = false
    @State private var retry933 = 0
    @Environment(\.colorScheme) private var scheme738   // 738 歌手页浅底黑字
    private var ink738: Color { ink806 ?? (scheme738 == .dark ? .white : .black) }
    var body: some View {
        Group {
            // 933 简介加载中/失败可见（原查无与失败都整块消失，无从分辨）
            if r == nil {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("正在加载歌手简介…").font(.system(size: 13)).foregroundStyle(ink738.opacity(0.55)) }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, inset1063).padding(.top, 16)
            } else if r?.text == nil, r?.failed933 == true {
                Button { r = nil; retry933 += 1 } label: {
                    Text("歌手简介加载失败（网络问题）· 点按重试").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ink738.opacity(0.75))
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, inset1063).padding(.top, 16)
            } else if let t = r?.text, !t.trimmed.isEmpty {
                let f = MusicBio.facts(name)
                VStack(alignment: .leading, spacing: 0) {
                    // 1048 关于卡按预览定版：题 24 bold、扁平半透明卡（墨色 10%，深底即白 10%）无玻璃边
                    Text("关于").font(.system(size: 24, weight: .bold)).foregroundStyle(ink738)
                        .padding(.horizontal, inset1063).padding(.top, 26).padding(.bottom, 12)
                    VStack(alignment: .leading, spacing: 12) {
                        Button { full = true } label: {
                            Text(t).font(.system(size: 15)).lineSpacing(8).lineLimit(4).multilineTextAlignment(.leading)   // 1048 行高 23
                                .foregroundStyle(ink738)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        // 1048 更多右下独立一行，不压字、无黑块遮罩
                        HStack { Spacer()
                            Button { full = true } label: {
                                Text("更多 ›").font(.system(size: 14, weight: .bold)).foregroundStyle(ink738)
                            }
                            .buttonStyle(.plain)
                        }
                        if f.born != nil || f.genres != nil {
                            Divider().overlay(ink738.opacity(0.1))
                            HStack(alignment: .top) {
                                if let b = f.born { fact("出生", b) }
                                if let g = f.genres { fact("流派", g) }
                            }
                        }
                    }
                    .padding(18)
                    .artistCard1051(old1068: inset1063 == 16)   // 1068 手机关于卡回1048扁平旧卡；iPad保持1051卡
                    .padding(.horizontal, inset1063)
                    Text("来源：" + ([r?.source].compactMap { $0 } + (f.born != nil || f.genres != nil ? ["MusicBrainz"] : [])).joined(separator: " · "))
                        .font(.system(size: 11)).foregroundStyle(ink738.opacity(0.45)).padding(.horizontal, inset1063 + 4).padding(.top, 8)
                }
                .sheet(isPresented: $full) { BioFullSheet(title: ArtistAlias.display(name), text: t, source: r?.source).sheetSize623(.fixed, corner787: 38) }
            } else if showEmpty1053 {
                // 1053 H2 查无简介（非加载/非失败）：同关于卡口径显暂无 + facts，不空白
                let f = MusicBio.facts(name)
                VStack(alignment: .leading, spacing: 0) {
                    Text("关于").font(.system(size: 24, weight: .bold)).foregroundStyle(ink738)
                        .padding(.horizontal, inset1063).padding(.top, 26).padding(.bottom, 12)
                    VStack(alignment: .leading, spacing: 12) {
                        Text("暂无歌手简介").font(.system(size: 15)).foregroundStyle(ink738.opacity(0.75))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if f.born != nil || f.genres != nil {
                            Divider().overlay(ink738.opacity(0.1))
                            HStack(alignment: .top) {
                                if let b = f.born { fact("出生", b) }
                                if let g = f.genres { fact("流派", g) }
                            }
                        }
                    }
                    .padding(18)
                    .artistCard1051()
                    .padding(.horizontal, inset1063)
                    if f.born != nil || f.genres != nil {
                        Text("来源：MusicBrainz")
                            .font(.system(size: 11)).foregroundStyle(ink738.opacity(0.45)).padding(.horizontal, inset1063 + 4).padding(.top, 8)
                    }
                }
            }
        }
        .task(id: "\(name)|\(retry933)") { r = await MusicBio.artist(name, force933: retry933 > 0) }
    }
    private func fact(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(k).font(.system(size: 12)).foregroundStyle(ink738.opacity(0.5))
            Text(v).font(.system(size: 16, weight: .bold)).foregroundStyle(ink738)   // 1048 值 16 bold
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 专辑页播放键下两行简介；没有就不显示
struct AlbumBlurb: View {
    var title: String
    var artist: String
    var ink806: Color? = nil   // 806 专辑页按封面明暗显式传墨色
    var inset889: CGFloat = 20   // 889 内部横边距：手机/单栏 20 原样；宽屏左栏传 0，靠左栏容器 28 对齐封面/标题/按钮边缘
    @State private var r: MusicBioResult?
    @State private var full = false
    @State private var retry933 = 0
    @Environment(\.colorScheme) private var scheme739   // 739 专辑页浅底黑字
    private var ink739: Color { ink806 ?? (scheme739 == .dark ? .white : .black) }
    var body: some View {
        Group {
            if r == nil {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("正在加载专辑简介…").font(.system(size: 13)).foregroundStyle(ink739.opacity(0.55)) }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, inset889).padding(.top, 16)
            } else if r?.text == nil, r?.failed933 == true {
                Button { r = nil; retry933 += 1 } label: {
                    Text("专辑简介加载失败（网络问题）· 点按重试").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ink739.opacity(0.75))
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, inset889).padding(.top, 16)
            }
            if let t = r?.text {
                Button { full = true } label: {
                    HStack(alignment: .lastTextBaseline, spacing: 6) {
                        Text(t).font(.system(size: 15)).foregroundStyle(ink739.opacity(0.8)).lineLimit(2).lineSpacing(3)   // 739 741 恢复被注释吞的截断
                            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        Text("更多").font(.system(size: 15, weight: .semibold)).foregroundStyle(ink739)   // 739
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, inset889).padding(.top, 16)   // 889 宽屏左栏 inset889=0，总边距=左栏容器 28
                .sheet(isPresented: $full) { BioFullSheet(title: title, text: t, source: r?.source).sheetSize623(.fixed, corner787: 38) }
            }
        }
        .task(id: title + "|" + artist + "|\(retry933)") { r = await MusicBio.album(title, artist: artist, force933: retry933 > 0) }
    }
}
