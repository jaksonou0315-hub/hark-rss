import Foundation

struct OnlineSubtitle: Identifiable, Hashable {
    var id: String
    var title: String
    var language: String
    var provider: String     // 射手网(assrt) | OpenSubtitles
    var ref: String          // assrt id | OpenSubtitles file_id
}

enum SubtitleService {
    // MARK: - 888 语言后缀白名单 / 分段匹配
    //
    // 旧实现裸 hasPrefix：Movie 会配上 Movie2.chs.srt；语言评分裸 contains：
    // "sc" 命中 Scene、"chi" 命中 Chinatown。现在一律先按分隔符切段，
    // 语言只认整段等于白名单 token，配对只认「主名 + 语言/标记后缀段」。

    /// 可出现在字幕名尾部的语言段（小写整段匹配）。zh-cn / zh-hans 这类
    /// 连字符形式切段后是 zh+cn / zh+hans，每段都在表里即可。
    nonisolated static let langTokens888: Set<String> = [
        // 中文
        "chs", "cht", "sc", "tc", "chi", "zho", "zh", "cn", "tw", "hk", "hans", "hant",
        "chinese", "simplified", "traditional", "big5", "gb", "gbk",
        "简", "繁", "简体", "繁体", "简中", "繁中", "简体中文", "繁体中文",
        "简体字幕", "繁体字幕", "中文字幕", "中文", "简繁", "双语", "中英", "英中",
        "中英双语", "双字", "国语", "粤语", "中字",
        // 英文
        "eng", "en", "english",
        // 日 / 韩
        "jpn", "ja", "jp", "japanese", "日语", "日文", "日字",
        "kor", "ko", "kr", "korean", "韩语", "韩文", "韩字",
        // 其它常见语言
        "fra", "fre", "fr", "deu", "ger", "de", "spa", "es", "por", "pt",
        "rus", "ru", "ara", "ar", "hin", "tha", "th", "vie", "vi",
        "ind", "id", "ita", "it", "nld", "dut", "nl",
        // 轨道标记（不是语言，但同样只出现在尾部）
        "forced", "sdh", "cc", "default", "full",
    ]

    /// 按分隔符切段（小写）。Movie.2024_chs → ["movie", "2024", "chs"]；
    /// Movie2 → ["movie2"]，与 movie 不是同一段，前缀误配由此断掉。
    nonisolated static func segments888(_ stem: String) -> [String] {
        stem.lowercased()
            .components(separatedBy: CharacterSet(charactersIn: "._- []()【】&+"))
            .filter { !$0.isEmpty }
    }

    /// 归一化主名：分段后用 "." 拼回，分隔符写法不同（空格/点/下划线）视为同名，
    /// 但段内容必须逐段相等（movie ≠ movie2，movie.2024 ≠ movie）。
    nonisolated static func normalizedStem888(_ stem: String) -> String {
        segments888(stem).joined(separator: ".")
    }

    /// 字幕 stem 的候选主名：原名 + 逐段剥掉尾部语言/标记段后的每个前缀。
    /// Movie.chs → ["movie.chs", "movie"]；Movie.English.chs →
    /// ["movie.english.chs", "movie.english", "movie"]（片名本身以语言词结尾时
    /// 中间候选仍能配上）；Movie2.chs → ["movie2.chs", "movie2"]，配不上 movie。
    nonisolated static func stemCandidates888(_ stem: String) -> [String] {
        var segs = segments888(stem)
        var out = [segs.joined(separator: ".")]
        while segs.count > 1, let last = segs.last, langTokens888.contains(last) {
            segs.removeLast()
            out.append(segs.joined(separator: "."))
        }
        return out
    }

    /// 字幕格式（codec）优先级：同语言时 ASS 样式最完整，其次 SSA/SRT/VTT/SMI。
    nonisolated static func formatRank888(_ ext: String) -> Int {
        switch ext.lowercased() {
        case "ass": return 5
        case "ssa": return 4
        case "srt": return 3
        case "vtt": return 2
        case "smi": return 1
        default: return 0
        }
    }

    /// External subtitle files next to a video: same base name (language suffix allowed)
    /// first; episode-number alignment next; single-video folder fallback last.
    static func sidecars(for video: RemoteFile, in siblings: [RemoteFile]) -> [RemoteFile] {
        Sidecars(siblings, lang: AppSettings.shared.preferredSubLang).for(video)
    }

    /// Built once per folder: the subtitle list, its match candidates and the video count,
    /// so matching N videos in a folder costs N × subs instead of N × all files (was quadratic every scan tick).
    struct Sidecars {
        private struct Sub888 {
            var candidates: [String]        // 归一化候选主名（原名 + 剥语言后缀）
            var file: RemoteFile
            var score: Int
            var season: Int?
            var episode: Int?
            var normTitle: String
        }
        private let subs: [Sub888]
        private let singleVideo: Bool
        init(_ siblings: [RemoteFile], lang: String) {
            var s: [Sub888] = []
            var videos = 0
            for f in siblings {
                if f.isDir { continue }
                let e = f.ext
                if FileKinds.subtitle.contains(e) {
                    if !["idx", "sub", "sup", "lrc"].contains(e) {
                        let p = NameParser.parse(f.name)
                        s.append(Sub888(candidates: SubtitleService.stemCandidates888(f.baseName),
                                        file: f,
                                        score: SubtitleService.score(f.name, lang: lang),
                                        season: p.season, episode: p.episode,
                                        normTitle: SubtitleService.normTitle888(p.title)))
                    }
                } else if f.isVideo { videos += 1 }
            }
            // 语言分优先，其次格式（codec）优先级，最后文件名，保证顺序稳定
            subs = s.sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                let ra = SubtitleService.formatRank888($0.file.ext)
                let rb = SubtitleService.formatRank888($1.file.ext)
                if ra != rb { return ra > rb }
                return $0.file.name < $1.file.name
            }
            singleVideo = videos == 1
        }
        var isEmpty: Bool { subs.isEmpty }
        func `for`(_ video: RemoteFile) -> [RemoteFile] {
            if subs.isEmpty { return [] }
            // 1) 主名边界匹配：逐段相等，尾部只许语言/标记后缀段
            let base = SubtitleService.normalizedStem888(video.baseName)
            let m = subs.filter { $0.candidates.contains(base) }
            if !m.isEmpty { return m.map(\.file) }
            // 2) 集号对齐：字幕与视频命名体系不同（字幕组名/分辨率段不同）时按季/集配，
            //    标题须重叠（单视频文件夹放宽），防同集号的另一部剧串挂
            let p = NameParser.parse(video.name)
            if let ep = p.episode {
                let vt = SubtitleService.normTitle888(p.title)
                let byEp = subs.filter { sub in
                    guard sub.episode == ep else { return false }
                    if let ss = sub.season, let vs = p.season, ss != vs { return false }
                    if singleVideo { return true }
                    return SubtitleService.titlesOverlap888(vt, sub.normTitle)
                }
                if !byEp.isEmpty { return byEp.map(\.file) }
                // 视频集号明确、字幕里却没有这一集：宁可不挂，不挂错集
                if subs.contains(where: { $0.episode != nil }) { return [] }
            }
            // 3) 单视频文件夹兜底：字幕无集号、或全部同一集时全挂；
            //    多集字幕而视频集号不明时无法对齐，不全挂（旧行为默认选第一集＝错集）
            guard singleVideo else { return [] }
            let eps = Set(subs.compactMap(\.episode))
            if eps.count > 1 { return [] }
            if let ep = p.episode, let only = eps.first, only != ep { return [] }
            return subs.map(\.file)
        }
    }

    /// 标题归一化：只留字母/数字/CJK，小写。集号对齐时比对用。
    nonisolated static func normTitle888(_ t: String) -> String {
        String(t.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    nonisolated static func titlesOverlap888(_ a: String, _ b: String) -> Bool {
        if a.isEmpty || b.isEmpty { return false }
        if a == b { return true }
        let (short, long) = a.count <= b.count ? (a, b) : (b, a)
        return short.count >= 2 && long.contains(short)
    }

    static func score(_ name: String) -> Int { score(name, lang: AppSettings.shared.preferredSubLang) }

    /// 语言评分：整段 token 匹配（sc 不再命中 Scene、chi 不再命中 Chinatown），
    /// 语言分 ×10 + 格式分，同语言时按 codec 优先级排。
    nonisolated static func score(_ name: String, lang pref: String) -> Int {
        let stem = (name as NSString).deletingPathExtension
        let tokens = Set(segments888(stem))
        var langScore = 0
        if pref == "zh" {
            let simplified: Set<String> = ["chs", "sc", "hans", "简", "简体", "简中",
                                           "简体中文", "简体字幕", "双语", "中英", "中英双语", "双字"]
            let traditional: Set<String> = ["cht", "tc", "hant", "繁", "繁体", "繁中",
                                            "繁体中文", "繁体字幕"]
            let genericZh: Set<String> = ["chi", "zho", "chinese", "中文", "中文字幕", "简繁", "中字", "国语", "粤语"]
            if !tokens.isDisjoint(with: simplified)
                || (tokens.contains("zh") && tokens.contains("cn")) {
                langScore = 30
            } else if !tokens.isDisjoint(with: traditional)
                || (tokens.contains("zh") && (tokens.contains("tw") || tokens.contains("hk"))) {
                langScore = 20
            } else if !tokens.isDisjoint(with: genericZh) || tokens.contains("zh") {
                langScore = 20
            }
        } else if pref == "en" {
            if !tokens.isDisjoint(with: ["eng", "en", "english", "双语", "中英", "中英双语"]) {
                langScore = 30
            }
        }
        let ext = (name as NSString).pathExtension
        return langScore + formatRank888(ext)
    }

    /// Does this embedded track name match the preferred language?
    /// 拉丁语言名整段匹配（轨道名如 "Chinese (Simplified)" / "chi"），
    /// 中文轨道名是语言标签本身、不是片名，子串匹配保留。
    static func trackMatchesPreferred(_ name: String) -> Bool {
        let tokens = Set(segments888(name))
        switch AppSettings.shared.preferredSubLang {
        case "zh":
            if !tokens.isDisjoint(with: ["chi", "chs", "cht", "zho", "zh", "chinese", "mandarin", "cantonese"]) { return true }
            return ["中", "简", "繁", "粤"].contains { name.contains($0) }
        case "en":
            return !tokens.isDisjoint(with: ["eng", "en", "english"])
        default: return false
        }
    }

    /// Decode any subtitle bytes (UTF-8 / UTF-16 / GB18030 / Big5) and save as UTF-8 temp file.
    /// V20 tmp/subs 定期清理：每次启动第一次用到时删 3 天前的字幕副本（后台线程）
    private static var cleaned = false
    static func cleanTempOnce() {
        guard !cleaned else { return }
        cleaned = true
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            let dir = fm.temporaryDirectory.appendingPathComponent("subs", isDirectory: true)
            let cut = Date().addingTimeInterval(-3 * 86_400)
            for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
                let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                if d < cut { try? fm.removeItem(at: u) }
            }
        }
    }

    /// 图形字幕扩展名：二进制内容，绝不能走文本解码转 UTF-8（旧实现会把
    /// .sup/.sub 的字节当 GBK/Big5 解码再写出，文件直接损坏）。
    nonisolated static let graphicExts888: Set<String> = ["sup", "idx", "sub", "pgssub", "dvdsub", "vobsub"]

    /// 二进制嗅探：PGS（.sup，段头 "PG"）/ VobSub（MPEG-PS 包头 00 00 01 BA）魔数，
    /// 或非 UTF-16 文本里出现 NUL。文本字幕（UTF-8/GBK/Big5/SJIS/EUC-KR）不含 NUL。
    nonisolated static func looksBinary888(_ d: Data) -> Bool {
        let head = [UInt8](d.prefix(8192))
        guard head.count >= 4 else { return false }
        // PGS 段头 "PG" + 偏移 10 的段类型（调色板/对象/呈现/窗口/结束）
        if head[0] == 0x50, head[1] == 0x47, head.count >= 11,
           [0x14, 0x15, 0x16, 0x17, 0x80].contains(head[10]) { return true }
        if head[0] == 0x00, head[1] == 0x00, head[2] == 0x01, head[3] == 0xBA { return true } // VobSub .sub
        // UTF-16 BOM 是文本
        if (head[0] == 0xFF && head[1] == 0xFE) || (head[0] == 0xFE && head[1] == 0xFF) { return false }
        var nulEven = 0, nulOdd = 0
        for (i, x) in head.enumerated() where x == 0 {
            if i % 2 == 0 { nulEven += 1 } else { nulOdd += 1 }
        }
        let nul = nulEven + nulOdd
        if nul == 0 { return false }
        // 无 BOM UTF-16：NUL 几乎全在一侧奇偶位上，且占样本比例可观
        let dominant = max(nulEven, nulOdd)
        if dominant * 10 >= nul * 9, nul > head.count / 10 { return false }
        return true
    }

    static func saveTemp(_ data: Data, name: String) throws -> URL {
        cleanTempOnce()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("subs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var ext = (name as NSString).pathExtension.lowercased()
        let binary = graphicExts888.contains(ext) || looksBinary888(data)
        if binary {
            // 图形字幕原样落盘、保留真实扩展名（含服务器给的 pgssub/dvdsub，
            // 旧实现一律改名 .srt 再文本解码，双重损坏）；PGS 魔数认出时纠正扩展名
            let head = [UInt8](data.prefix(2))
            if head.count == 2, head[0] == 0x50, head[1] == 0x47 { ext = "sup" }
            else if !graphicExts888.contains(ext), !FileKinds.subtitle.contains(ext) { ext = "sub" }
        } else if !FileKinds.subtitle.contains(ext) {
            ext = "srt"
        }
        // a fresh folder per copy keeps the original file name (shown as the track name) without clashes
        let one = dir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: one, withIntermediateDirectories: true)
        var stem = ((name as NSString).lastPathComponent as NSString).deletingPathExtension
        stem = String(stem.map { "/:\\".contains($0) ? "_" : $0 }.prefix(80))
        if stem.isEmpty { stem = "subtitle" }
        let url = one.appendingPathComponent(stem + "." + ext)
        if binary {
            try data.write(to: url)
        } else if let s = decode(data) {
            try s.data(using: .utf8)!.write(to: url)
        } else {
            try data.write(to: url)
        }
        return url
    }

    /// V15 字幕编码：BOM / 无 BOM UTF-16 / UTF-8 / GBK 与 Big5 按常用字打分，结果去掉 U+FEFF。
    /// 888 补：二进制（图形字幕）返回 nil 不再解成乱码；非 UTF-8 时额外试
    /// Shift_JIS / EUC-KR，日/韩字幕不再被 GB18030 吞成乱码（见 rescue888）。
    static func decode(_ d: Data) -> String? {
        guard !d.isEmpty else { return nil }
        if looksBinary888(d) { return nil }
        if let s = rescue888(d) { return s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s }
        let s = ReadTxt.detect(d)
        return s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s
    }

    /// Shift_JIS / EUC-KR 补救：仅当 UTF-8 解不开、且无 BOM/UTF-16 特征时才试。
    /// 判据用脚本特征而非「能解开」——GB2312 字节同时是合法 EUC-KR，
    /// 中文字幕按 EUC-KR 解会得到一堆谚文，所以必须赢过 GB/Big5 冠军的
    /// 常用字命中率才采纳；假名在中文字幕的 SJIS 误解里几乎不出现，可作强信号。
    private static func rescue888(_ d: Data) -> String? {
        let head = [UInt8](d.prefix(4))
        if head.count >= 3, head[0] == 0xEF, head[1] == 0xBB, head[2] == 0xBF { return nil }
        if head.count >= 2, (head[0] == 0xFF && head[1] == 0xFE) || (head[0] == 0xFE && head[1] == 0xFF) { return nil }
        if String(data: d, encoding: .utf8) != nil { return nil }
        // 无 BOM UTF-16 交给 ReadTxt（样本里含 NUL）
        if d.prefix(8192).contains(0) { return nil }

        func cfEncoding(_ e: CFStringEncodings) -> String.Encoding {
            String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(e.rawValue)))
        }
        // GB/Big5 冠军（ReadTxt 常用字打分选出的那个）及其常用字命中率
        let champion = ReadTxt.detect(d)
        let championRate = commonRate888(champion, set: commonCJK888)

        if let sjis = String(data: d, encoding: cfEncoding(.shiftJIS)) {
            let kana = sjis.unicodeScalars.filter { (0x3040...0x30FF).contains($0.value) }.count
            let halfKana = sjis.unicodeScalars.filter { (0xFF66...0xFF9F).contains($0.value) }.count
            // 日文字幕：全角假名成片出现；中文字幕误解多为半角片假名/解不开
            if kana >= 20, kana > halfKana * 2, Double(kana) > Double(champion.count) * 0.05 {
                return sjis
            }
        }
        if let eucKR = String(data: d, encoding: cfEncoding(.EUC_KR)) {
            let hangul = eucKR.unicodeScalars.filter { (0xAC00...0xD7A3).contains($0.value) }.count
            if hangul >= 30 {
                let krRate = commonRate888(eucKR, set: commonHangul888)
                // 韩文字幕：常用谚文命中率高且明显赢过中文冠军；
                // 中文字幕误解出的谚文是随机音节，常用命中率低
                if krRate > 0.18, krRate > championRate + 0.08 { return eucKR }
            }
        }
        return nil
    }

    private static func commonRate888(_ s: String, set: Set<Character>) -> Double {
        var hit = 0, total = 0
        for c in s.prefix(20_000) {
            guard let u = c.unicodeScalars.first?.value, u >= 0x2E80 else { continue }
            total += 1
            if set.contains(c) { hit += 1 }
        }
        return total == 0 ? 0 : Double(hit) / Double(total)
    }

    private static let commonCJK888: Set<Character> = Set(
        "的一是不了在人有我他这个们中来上大为和国地到以说时要就出会可也你对生能而子那得于着下自之年过发后作里用道行所然家种事成方多经么去法学如都同现当没动面起看定天分还进好小部其些主样理心她本前开但因只从想实日者意无力它与长把机十民第公此已工使情明性知全三又关点正业外将两高间由问很最重并物手应向头文体相见被利什二等产或新己制身果加西月话合回特代内信表化老给世位次度门任常先海通教儿原东声提立及比员解水名真论处走义各入几口认条平气题活更别打女变四神总何电数安少报才结反受目太量再感建务做接必场件计管期直资命山金指许统区保至队形社便空决治展马科司五基眼书非则听白却界达光放强即像难且权思王象完设色路记南品住告类求据程北边死张该交规万取拉格望觉术领共确传师观清今切让识候带导争运笑飞风步改收根干造言联持组每车亲极林服快办议往元士证近失转夫令准布始怎呢存未远叫台单影具罗字爱击流备兵连调深商算质团集百需价花华城石级整府离况请技际约示复病息究线似官火断精满支视消越器容照须九增研写称八功吗包片史委乎查轻易早曾除农找装广显吧阿李标谈吃图念六引历首医局突专费号尽另周较注语仅考落青随选列武红响虽推势参希古众构房半节土投某案黑维革划敌致陈律足态护七兴派孩验责营星够章音跟志底站严巴例防族供效续施留讲型料终答紧黄绝奇察母京段依批群项故按河米围江织害斗双境客纪采举杀攻父苏密低朝友诉止细愿千值仍男钱破网热助倒育属坐帝限船脸职速刻乐否刚威毛状率甚独球般普怕弹校苦创假久错承印晚兰试股拿脑预谁益阳若哪微尼继送急血惊伤素药适波夜省初喜卫源食险待述陆习置居劳财环排福纳欢雷警获模充负云停木游龙树疑层冷射略范竟句室异激汉村策演简卡罪判担州静退既衣您宗积余痛检差富灵协角占配征修皮挥胜降阶审沉坚善妈刘读啊超免压银买皇养怀执副乱抗犯追帮宣佛岁航优怪香著田铁控左右份穿艺背阵草脚概恶块顿敢守酒岛托央户烈洋哥索胡款靠评版宝座释景顾弟登货互付伯慢欧换闻危忙核暗姐介坏讨丽良序升监临亮露永呼味野架域沙掉括鱼杂误吉减编楚肯测败屋跑梦散温困剑渐封救贵枪缺楼县們這裡麼國時會說來對開關門問間點頭後還進遠運邊"
    )
    private static let commonHangul888: Set<Character> = Set(
        "이가을를은는에의다요고하한지안나다에서로으로와과도만까지부터에게보다처럼저것수있없되된한다했다이다아니그녀우리저희너무정말이제다시지금여기거기어디누구무엇어떻게왜언제사람시간생각마음사랑친구집학교일말이야기세상오늘내일어제아침저녁밤낮밥물돈이름나이부모형제자매남자여자아이어른선생학생의사경찰회사시장병원음식영화음악책전화컴퓨터차길도시나라한국서울부산"
    )

    // MARK: online search

    static var hasOnlineProvider: Bool {
        !AppSettings.shared.assrtToken.trimmed.isEmpty || !AppSettings.shared.openSubtitlesKey.trimmed.isEmpty
    }

    static func search(_ query: String) async -> [OnlineSubtitle] {
        await search933(query).results
    }

    /// 933 搜索失败与真没结果分开：已配置的服务失败要明说，不再装没结果
    static func search933(_ query: String) async -> (results: [OnlineSubtitle], failure: String?) {
        async let a = searchAssrt933(query)
        async let o = searchOpenSubtitles933(query)
        let ra = await a, ro = await o
        let failures = [ra.failure, ro.failure].compactMap { $0 }
        let results = ra.results + ro.results
        if failures.isEmpty { return (results, nil) }
        let msg = failures.joined(separator: "；")
        return (results, results.isEmpty ? "字幕搜索失败：\(msg)" : "部分字幕服务搜索失败：\(msg)")
    }

    private static func searchAssrt933(_ q: String) async -> (results: [OnlineSubtitle], failure: String?) {
        let token = AppSettings.shared.assrtToken.trimmed
        guard !token.isEmpty else { return ([], nil) }
        guard let u = URL(string: "https://api.assrt.net/v1/sub/search?token=\(token)&q=\(q.urlQueryEncoded)&cnt=20&pos=0") else {
            return ([], "射手网地址无效")
        }
        let o: [String: Any]
        do { o = try await HTTP.json(HTTP.request(u)) }
        catch { return ([], "射手网 \(error.localizedDescription)") }
        let subs933 = o.dict("sub")?["subs"] as? [[String: Any]]
        let out933: [OnlineSubtitle] = (subs933 ?? []).compactMap { s in
            guard let id = s.str("id") else { return nil }
            let lang = s.dict("lang")?.str("desc") ?? ""
            return OnlineSubtitle(id: "assrt-\(id)", title: s.str("native_name").flatMap { $0.isEmpty ? nil : $0 } ?? s.str("videoname") ?? "字幕 \(id)",
                                  language: lang, provider: "射手网", ref: id)
        }
        // 933 服务返回了错误结构（无 sub.subs）不当没结果
        if subs933 == nil { return ([], "射手网返回异常（Token 可能无效）") }
        return (out933, nil)
    }

    private static func searchOpenSubtitles933(_ q: String) async -> (results: [OnlineSubtitle], failure: String?) {
        let key = AppSettings.shared.openSubtitlesKey.trimmed
        guard !key.isEmpty else { return ([], nil) }
        let langs = AppSettings.shared.preferredSubLang == "en" ? "en" : "zh-cn,zh-tw,en"
        guard let u = URL(string: "https://api.opensubtitles.com/api/v1/subtitles?query=\(q.urlQueryEncoded)&languages=\(langs)") else {
            return ([], "OpenSubtitles 地址无效")
        }
        let o: [String: Any]
        do { o = try await HTTP.json(HTTP.request(u, headers: ["Api-Key": key, "User-Agent": "HarkPlayer v1.0"])) }
        catch { return ([], "OpenSubtitles \(error.localizedDescription)") }
        guard o["data"] != nil else {
            return ([], "OpenSubtitles 返回异常\(o.str("message").map { "：\($0)" } ?? "（API Key 可能无效）")")
        }
        let out933: [OnlineSubtitle] = o.arr("data").compactMap { d in
            guard let a = d.dict("attributes"), let f = a.arr("files").first, let fid = f.str("file_id") else { return nil }
            return OnlineSubtitle(id: "os-\(fid)", title: a.str("release") ?? f.str("file_name") ?? "字幕", language: a.str("language") ?? "", provider: "OpenSubtitles", ref: fid)
        }
        return (out933, nil)
    }

    /// Download one online subtitle to a local UTF-8 file.
    static func fetch(_ s: OnlineSubtitle) async throws -> URL {
        if s.provider == "OpenSubtitles" {
            let key = AppSettings.shared.openSubtitlesKey.trimmed
            let o = try await HTTP.json(HTTP.request(URL(string: "https://api.opensubtitles.com/api/v1/download")!, method: "POST",
                                                     headers: ["Api-Key": key, "User-Agent": "HarkPlayer v1.0", "Accept": "application/json"],
                                                     json: ["file_id": Int(s.ref) ?? 0]))
            guard let link = o.str("link"), let u = URL(string: link) else { throw AppError.message(o.str("message") ?? "下载失败") }
            let (d, _) = try await HTTP.data(URLRequest(url: u))
            return try saveTemp(d, name: o.str("file_name") ?? "sub.srt")
        }
        let token = AppSettings.shared.assrtToken.trimmed
        let o = try await HTTP.json(HTTP.request(URL(string: "https://api.assrt.net/v1/sub/detail?token=\(token)&id=\(s.ref)")!))
        guard let sub = o.dict("sub")?.arr("subs").first else { throw AppError.message("找不到字幕详情") }
        let files = sub.arr("filelist").filter {
            let n = ($0.str("f") ?? "").lowercased()
            return n.hasSuffix(".srt") || n.hasSuffix(".ass") || n.hasSuffix(".ssa") || n.hasSuffix(".vtt")
        }.sorted {
            // 888 排序：语言分优先，其次格式（codec）优先级 ASS>SSA>SRT>VTT（已含在 score 里）
            let a = $0.str("f") ?? "", b = $1.str("f") ?? ""
            let sa = score(a), sb = score(b)
            if sa != sb { return sa > sb }
            return a < b
        }
        var url: URL?
        var name = "sub.srt"
        if let f = files.first, let us = f.str("url") { url = URL(string: us); name = f.str("f") ?? name }
        else if let us = sub.str("url"), let fn = sub.str("filename"), FileKinds.subtitle.contains((fn as NSString).pathExtension.lowercased()) {
            url = URL(string: us); name = fn
        }
        guard let url else { throw AppError.message("该字幕为压缩包，暂不支持直接加载，请换一个") }
        let (d, _) = try await HTTP.data(URLRequest(url: url))
        return try saveTemp(d, name: name)
    }
}
