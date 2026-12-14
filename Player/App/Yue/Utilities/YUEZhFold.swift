// 阅：中文书名/作者/译者的简繁统一比较（1.23.263，2026-12-14）
// 只用于匹配（书库搜索、联网查找、自动补全），不改任何显示的文字。
// 与音乐/影视各自的 norm()（MatchScore / MusicGrouping）同思路，但独立一份，不动它们的行为。
import Foundation

enum YUEZhFold {
    private static let toHans = StringTransform("Hant-Hans")
    private static let toHant = StringTransform("Hans-Hant")

    /// 比较时丢掉的字符：空白、标点、符号，以及书名号/间隔号等（·・‧•‧ 都在 punctuation 里，这里再兜一次）
    private static let drop: CharacterSet = CharacterSet.whitespacesAndNewlines
        .union(.punctuationCharacters)
        .union(.symbols)
        .union(.controlCharacters)
        .union(CharacterSet(charactersIn: "\u{3000}\u{00B7}\u{30FB}\u{2027}\u{2022}\u{FF65}\u{2219}《》〈〉「」『』【】〔〕（）()［］[]"))

    private static let lock = NSLock()
    private static var cache: [String: String] = [:]

    /// 折叠键：全角→半角（NFKC）、繁→简、小写、去变音、去空白标点符号。
    /// 「挪威的森林」「挪威的森林」「挪 威 的 森 林」「挪威的森林（全譯本）」的前缀部分 → 同一串。
    static func fold(_ s: String) -> String {
        if s.isEmpty { return "" }
        lock.lock()
        if let hit = cache[s] { lock.unlock(); return hit }
        lock.unlock()

        var t = s.precomposedStringWithCompatibilityMapping          // 全角字母数字/标点 → 半角
        t = t.applyingTransform(toHans, reverse: false) ?? t
        t = t.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var out = String.UnicodeScalarView()
        for u in t.unicodeScalars where !drop.contains(u) { out.append(u) }
        let r = String(out)

        lock.lock()
        if cache.count > 4000 { cache.removeAll(keepingCapacity: true) }
        cache[s] = r
        lock.unlock()
        return r
    }

    static func hans(_ s: String) -> String { s.applyingTransform(toHans, reverse: false) ?? s }
    static func hant(_ s: String) -> String { s.applyingTransform(toHant, reverse: false) ?? s }

    /// 查询用：原文、简体、繁体（去重，保持顺序）
    static func variants(_ s: String) -> [String] {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return [] }
        var out: [String] = []
        for v in [t, hans(t), hant(t)] where !out.contains(v) { out.append(v) }
        return out
    }

    /// 两个折叠键是否「对得上」：相等或互相包含（短的一方至少 2 个字，避免单字误配）
    static func keysMatch(_ a: String, _ b: String) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }
        let short = a.count <= b.count ? a : b, long = a.count <= b.count ? b : a
        return short.count >= 2 && long.contains(short)
    }

    /// 书库搜索：query 是否出现在任一字段里（简繁、全半角、标点空格不敏感）。
    /// query 折叠后为空（只有标点之类）时退回原来的直接包含。
    static func contains(_ fields: [String], query: String) -> Bool {
        let q = fold(query)
        if q.isEmpty { return fields.contains { $0.contains(query) } }
        return fields.contains { fold($0).contains(q) }
    }

    // MARK: 作者 / 译者

    /// 作者字段拆成人名：去掉「[日]」「（美）」国籍标记和「著/译/編/譯/主编」等后缀，按 ; ；/ 、 , 和 拆开。
    /// 「[日]村上春树 著；林少华 译」→ ["村上春树", "林少华"]
    static func people(_ author: String) -> [String] {
        var s = author
        // 国籍/朝代标记：任意位置的 [x] 【x】 （x） (x)，内容 1~3 字
        if let re = try? NSRegularExpression(pattern: "[\\[【（(〔][^\\]】）)〕]{1,3}[\\]】）)〕]") {
            s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: " ")
        }
        let seps = CharacterSet(charactersIn: ";；/／、,，&＆|｜\n")
        var out: [String] = []
        for part in s.components(separatedBy: seps) {
            var p = part.trimmingCharacters(in: .whitespacesAndNewlines)
            for suf in ["编著", "編著", "主编", "主編", "编译", "編譯", "原著", "改编", "改編", "等著", "著", "译", "譯", "编", "編", "绘", "繪", "撰", "作"] {
                if p.hasSuffix(suf), p.count > suf.count {
                    p = String(p.dropLast(suf.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    break
                }
            }
            for pre in ["译者", "譯者", "作者", "译", "譯"] where p.hasPrefix(pre) {
                let rest = p.dropFirst(pre.count).trimmingCharacters(in: CharacterSet(charactersIn: ":： ").union(.whitespaces))
                if !rest.isEmpty { p = rest }
                break
            }
            if !p.isEmpty, !isPlaceholderAuthor(p), !out.contains(p) { out.append(p) }
        }
        return out
    }

    static func isPlaceholderAuthor(_ s: String) -> Bool {
        let k = fold(s)
        return k.isEmpty || ["未知作者", "未知", "佚名", "unknown", "unknownauthor", "anonymous"].contains(k)
    }

    /// 两个作者字段是否有同一个人（任一人名折叠后相等或互相包含）
    static func sharePerson(_ a: String, _ b: String) -> Bool {
        let pa = people(a).map(fold), pb = people(b).map(fold)
        for x in pa where !x.isEmpty { for y in pb where keysMatch(x, y) { return true } }
        return false
    }

    // MARK: 原书名

    /// 从简介里抠「原书名：Norwegian Wood」「原名：…」「原文书名：…」（译本常见），没有返回 nil
    static func originalTitle(in summary: String?) -> String? {
        guard let summary, !summary.isEmpty,
              let re = try? NSRegularExpression(pattern: "(?:原书名|原書名|原文书名|原文書名|原著名|原作名|原名)\\s*[:：]\\s*([^\\n。；;，,]{1,80})") else { return nil }
        let ns = summary as NSString
        guard let m = re.firstMatch(in: summary, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 else { return nil }
        let t = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "《》「」『』\"“”")))
        return t.isEmpty ? nil : t
    }
}
