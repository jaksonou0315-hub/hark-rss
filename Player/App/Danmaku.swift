import Foundation
import SwiftUI
import CryptoKit

// MARK: - 弹幕 (dandanplay open API + dandanplay-compatible servers)
//
// Flow: /api/v2/match (file name, optional first-16MB MD5) → episodeId → /api/v2/comment/{id}?withRelated=true.
// Falls back to /api/v2/search/episodes with the library title + episode number when matching finds nothing.
// Official server needs AppId/AppSecret (signature mode: base64(sha256(AppId + Timestamp + Path + AppSecret))).

struct DanmakuServer: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var url: String
    var enabled = true
}

enum DanmakuPrefs {
    static let official = "https://api.dandanplay.net"
    static var d: UserDefaults { .standard }

    static var enabled: Bool { d.object(forKey: "dm.on") as? Bool ?? true }
    static var hashMatch: Bool { false }   // 「按文件哈希值匹配」已去掉（用户要求）
    static var remote: Bool { d.object(forKey: "dm.remote") as? Bool ?? true }
    static var officialOn: Bool { d.object(forKey: "dm.official") as? Bool ?? true }
    static var appId: String { Keychain.get("dm.appId") ?? "" }
    static var appSecret: String { Keychain.get("dm.appSecret") ?? "" }

    static var servers: [DanmakuServer] {
        get { d.data(forKey: "dm.servers").flatMap { try? JSONDecoder().decode([DanmakuServer].self, from: $0) } ?? [] }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "dm.servers") }
    }
    static func name(_ base: String) -> String {
        base == official ? "DanDanPlay.net" : servers.first { $0.url.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) == base }?.name ?? (URL(string: base)?.host ?? base)
    }
    /// Servers to ask, in order: official (when it has an AppId) then the user's own.
    static var activeBases: [String] {
        guard remote else { return [] }
        var out: [String] = []
        if officialOn, !appId.isEmpty, !appSecret.isEmpty { out.append(official) }
        out += servers.filter(\.enabled).map { $0.url.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) }.filter { !$0.isEmpty }
        return out
    }
}

struct DanmakuComment: Codable, Hashable {
    var t: Double        // seconds
    var mode: Int        // 1 scroll, 4 bottom, 5 top
    var color: UInt32
    var text: String
}

enum DanmakuAPI {
    struct Fail: LocalizedError { let msg: String; var errorDescription: String? { msg } }

    static func request(_ base: String, _ path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil) async throws -> Any {
        guard var comps = URLComponents(string: base + path) else { throw Fail(msg: "地址不对：\(base)") }
        if !query.isEmpty { comps.queryItems = query }
        guard let url = comps.url else { throw Fail(msg: "地址不对：\(base)") }
        var r = URLRequest(url: url, timeoutInterval: 15)
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.setValue("HarkPlayer/1.0", forHTTPHeaderField: "User-Agent")
        if base == DanmakuPrefs.official {
            let id = DanmakuPrefs.appId, sec = DanmakuPrefs.appSecret
            let ts = String(Int(Date().timeIntervalSince1970))
            let sig = Data(SHA256.hash(data: Data((id + ts + path.lowercased() + sec).utf8))).base64EncodedString()
            r.setValue(id, forHTTPHeaderField: "X-AppId")
            r.setValue(ts, forHTTPHeaderField: "X-Timestamp")
            r.setValue(sig, forHTTPHeaderField: "X-Signature")
        }
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (d, resp) = try await URLSession.shared.data(for: r)
        if let h = resp as? HTTPURLResponse, h.statusCode != 200 {
            let why = h.value(forHTTPHeaderField: "X-Error-Message") ?? "HTTP \(h.statusCode)"
            throw Fail(msg: "弹幕服务器：\(why)")
        }
        let j = try JSONSerialization.jsonObject(with: d)
        if let o = j as? [String: Any], (o["success"] as? Bool) == false {
            throw Fail(msg: "弹幕服务器：\(o["errorMessage"] as? String ?? "失败")")
        }
        return j
    }

    /// 检查连接: a cheap search call.
    static func check(_ base: String) async -> String {
        do {
            _ = try await request(base, "/api/v2/search/episodes", query: [URLQueryItem(name: "anime", value: "海贼王")])
            return "✅ 连接正常"
        } catch { return "❌ \(error.localizedDescription)" }
    }

    static func match(_ base: String, name: String, hash: String?, size: Int64) async throws -> [(Int, String)] {
        var body: [String: Any] = ["fileName": name, "fileSize": size, "matchMode": hash == nil ? "fileNameOnly" : "hashAndFileName"]
        body["fileHash"] = hash ?? "00000000000000000000000000000000"
        let j = try await request(base, "/api/v2/match", body: body) as? [String: Any]
        let ms = j?["matches"] as? [[String: Any]] ?? []
        return ms.compactMap { m in
            guard let id = (m["episodeId"] as? NSNumber)?.intValue else { return nil }
            return (id, [m["animeTitle"] as? String, m["episodeTitle"] as? String].compactMap { $0 }.joined(separator: " "))
        }
    }

    struct AnimeHit: Identifiable { let id = UUID(); let title: String; let type: String; let episodes: [(id: Int, title: String)] }

    static func search(_ base: String, anime: String, episode: Int?) async throws -> [AnimeHit] {
        var q = [URLQueryItem(name: "anime", value: anime)]
        if let episode { q.append(URLQueryItem(name: "episode", value: String(episode))) }
        let j = try await request(base, "/api/v2/search/episodes", query: q) as? [String: Any]
        let animes = j?["animes"] as? [[String: Any]] ?? []
        return animes.map { a in
            let eps = (a["episodes"] as? [[String: Any]] ?? []).compactMap { e -> (id: Int, title: String)? in
                guard let id = (e["episodeId"] as? NSNumber)?.intValue else { return nil }
                return (id, e["episodeTitle"] as? String ?? "")
            }
            return AnimeHit(title: a["animeTitle"] as? String ?? "", type: a["typeDescription"] as? String ?? "", episodes: eps)
        }.filter { !$0.episodes.isEmpty }
    }

    static func comments(_ base: String, episodeId: Int) async throws -> [DanmakuComment] {
        let j = try await request(base, "/api/v2/comment/\(episodeId)",
                                  query: [URLQueryItem(name: "withRelated", value: "true"), URLQueryItem(name: "chConvert", value: "1")]) as? [String: Any]
        let cs = j?["comments"] as? [[String: Any]] ?? []
        return cs.compactMap { c in
            guard let p = c["p"] as? String, let m = c["m"] as? String else { return nil }
            let f = p.split(separator: ",")
            guard let t = f.first.flatMap({ Double($0) }) else { return nil }
            let mode = f.count > 1 ? Int(f[1]) ?? 1 : 1
            let color = f.count > 2 ? UInt32(f[2]) ?? 0xFFFFFF : 0xFFFFFF
            return DanmakuComment(t: t, mode: mode, color: color, text: m)
        }.sorted { $0.t < $1.t }
    }
}

struct DanmakuCandidate: Identifiable, Hashable {
    let base: String
    let episodeId: Int
    let title: String
    var id: String { base + "#" + String(episodeId) }
    var server: String { DanmakuPrefs.name(base) }
}

/// Loads (and caches) the comments for what is playing; the player's 更多设置 › 弹幕 picks among the candidates.
@MainActor
final class DanmakuStore: ObservableObject {
    @Published var comments: [DanmakuComment] = []
    @Published var status = ""
    @Published var candidates: [DanmakuCandidate] = []
    @Published var current: DanmakuCandidate?
    @Published var searching = false
    private var loadedFor: String?
    private var request: PlayRequest?

    private static var cacheDir: URL {
        let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("danmaku", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    private static func fileKey(_ r: PlayRequest) -> String { r.source.id.uuidString + ":" + r.file.id }
    /// the pick for this file: "base#episodeId"
    private static func pickKey(_ r: PlayRequest) -> String { "dm.pick." + fileKey(r) }

    func load(_ r: PlayRequest) async {
        let key = Self.fileKey(r)
        guard DanmakuPrefs.enabled, loadedFor != key else { return }
        loadedFor = key; request = r; comments = []; candidates = []; current = nil; status = ""
        let bases = DanmakuPrefs.activeBases
        guard !bases.isEmpty else { status = "未设置弹幕来源"; return }
        searching = true
        defer { searching = false }
        // a pick made before wins
        if let saved = UserDefaults.standard.string(forKey: Self.pickKey(r)), let h = saved.lastIndex(of: "#"),
           let ep = Int(saved[saved.index(after: h)...]) {
            let base = String(saved[..<h])
            let t = UserDefaults.standard.string(forKey: Self.pickKey(r) + ".t") ?? "第 \(ep) 期"
            let c = DanmakuCandidate(base: base, episodeId: ep, title: t)
            candidates = [c]
            await choose(c, remember: false)
        }
        var found: [DanmakuCandidate] = []
        let hash = DanmakuPrefs.hashMatch ? await Self.hash16M(r) : nil
        for base in bases {
            do {
                var hits = try await DanmakuAPI.match(base, name: r.file.name, hash: hash, size: r.file.size)
                    .map { DanmakuCandidate(base: base, episodeId: $0.0, title: $0.1) }
                if hits.isEmpty, let te = Self.titleAndEpisode(r) {
                    hits = try await DanmakuAPI.search(base, anime: te.0, episode: te.1).prefix(4)
                        .compactMap { a in a.episodes.first.map { DanmakuCandidate(base: base, episodeId: $0.id, title: a.title + " " + $0.title) } }
                }
                found += hits
            } catch {
                if status.isEmpty { status = error.localizedDescription }
            }
        }
        guard loadedFor == key else { return }
        for f in found where !candidates.contains(where: { $0.id == f.id }) { candidates.append(f) }
        if current == nil, let first = candidates.first { await choose(first, remember: false) }
        if candidates.isEmpty, status.isEmpty { status = "没找到这一集的弹幕" }
    }

    /// Use this candidate (from the list or 搜索) for the playing file.
    func choose(_ c: DanmakuCandidate, remember: Bool = true) async {
        guard let r = request else { return }
        current = c
        if !candidates.contains(where: { $0.id == c.id }) { candidates.insert(c, at: 0) }
        if remember {
            UserDefaults.standard.set(c.id, forKey: Self.pickKey(r))
            UserDefaults.standard.set(c.title, forKey: Self.pickKey(r) + ".t")
        }
        do {
            let cs = try await cached(c.base, c.episodeId)
            guard current?.id == c.id else { return }
            comments = cs
            status = cs.isEmpty ? "这一集暂无弹幕" : "已加载 \(cs.count) 条弹幕"
        } catch { status = error.localizedDescription }
    }

    struct SearchGroup: Identifiable { let id = UUID(); let base: String; let hits: [DanmakuAPI.AnimeHit] }

    /// 搜索 sheet: "折月亮 S01E01" / "折月亮 第1集" / "折月亮".
    func search(_ q: String) async -> [SearchGroup] {
        var anime = q.trimmingCharacters(in: .whitespaces), ep: Int?
        for pat in ["\\s*[Ss]\\d+[Ee](\\d+)\\s*$", "\\s*[Ee][Pp]?(\\d+)\\s*$", "\\s*第\\s*(\\d+)\\s*[集话話]\\s*$"] {
            if let re = try? NSRegularExpression(pattern: pat), let m = re.firstMatch(in: anime, range: NSRange(anime.startIndex..., in: anime)),
               let all = Range(m.range, in: anime), let n = Range(m.range(at: 1), in: anime) {
                ep = Int(anime[n]); anime = String(anime[..<all.lowerBound]); break
            }
        }
        var out: [SearchGroup] = []
        for base in DanmakuPrefs.activeBases {
            if let hits = try? await DanmakuAPI.search(base, anime: anime, episode: ep), !hits.isEmpty { out.append(SearchGroup(base: base, hits: hits)) }
        }
        return out
    }

    /// What the 搜索 box starts with: 片名 S01E01.
    func defaultQuery() -> String {
        guard let r = request else { return "" }
        if let te = Self.titleAndEpisode(r) {
            return te.0 + (te.1.map { String(format: " S01E%02d", $0) } ?? "")
        }
        return (r.file.name as NSString).deletingPathExtension
    }

    private func cached(_ base: String, _ ep: Int) async throws -> [DanmakuComment] {
        let host = URL(string: base)?.host ?? "x"
        let f = Self.cacheDir.appendingPathComponent("\(host)-\(ep).json")
        if let a = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           Date().timeIntervalSince(a) < 12 * 3600,
           let d = try? Data(contentsOf: f), let cs = try? JSONDecoder().decode([DanmakuComment].self, from: d) { return cs }
        let cs = try await DanmakuAPI.comments(base, episodeId: ep)
        try? JSONEncoder().encode(cs).write(to: f, options: .atomic)
        return cs
    }

    /// "片名 第N集" (how the library titles episode requests) → (片名, N).
    private static func titleAndEpisode(_ r: PlayRequest) -> (String, Int?)? {
        let t = r.title ?? (r.file.name as NSString).deletingPathExtension
        if let re = try? NSRegularExpression(pattern: "^(.*?)\\s*第\\s*(\\d+)\\s*集"),
           let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
           let a = Range(m.range(at: 1), in: t), let b = Range(m.range(at: 2), in: t) {
            return (String(t[a]), Int(t[b]))
        }
        return t.isEmpty ? nil : (t, nil)
    }

    /// MD5 of the first 16 MB (dandanplay file hash). Only when 「按文件哈希值匹配」 is on: it downloads 16 MB.
    private static func hash16M(_ r: PlayRequest) async -> String? {
        let n = 16 * 1024 * 1024
        let p = SourceStore.shared.provider(for: r.source)
        guard let m = try? await p.playable(r.file) else { return nil }
        var data: Data?
        if m.url.isFileURL {
            if let h = try? FileHandle(forReadingFrom: m.url) { data = try? h.read(upToCount: n); try? h.close() }
        } else {
            var q = URLRequest(url: m.url, timeoutInterval: 60)
            for (k, v) in m.headers { q.setValue(v, forHTTPHeaderField: k) }
            q.setValue("bytes=0-\(n - 1)", forHTTPHeaderField: "Range")
            data = try? await URLSession.shared.data(for: q).0
        }
        guard var d = data, !d.isEmpty else { return nil }
        if d.count > n { d = d.prefix(n) }
        return Insecure.MD5.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Look settings

struct DanmakuLook {
    var opacity: Double      // 0.1…1
    var size: Double         // 0.5…2
    var area: Double         // 0.25…1 of the screen height
    var spacing: Double      // 0…1 extra line gap
    var speed: Double        // 0.5…2
    var outline: Bool
    var protectSubs: Bool
    var maxOnScreen: Int    // 698 同屏数量上限（条）
    static var current: DanmakuLook {
        let d = UserDefaults.standard
        func v(_ k: String, _ def: Double) -> Double { d.object(forKey: k) as? Double ?? def }
        return DanmakuLook(opacity: v("dm.opacity", 1), size: v("dm.size", 1), area: v("dm.area", 1), spacing: v("dm.spacing", 0),
                           speed: v("dm.speed", 1), outline: d.object(forKey: "dm.outline") as? Bool ?? true,
                           protectSubs: d.object(forKey: "dm.protect") as? Bool ?? true,
                           maxOnScreen: max(10, Int((d.object(forKey: "dm.max") as? Double ?? 60).rounded())))
    }
}

// MARK: - Overlay

/// Draws the comments on a Canvas, driven by the display clock between the player's 0.4 s time updates.
struct DanmakuOverlay: View {
    let comments: [DanmakuComment]
    let timeMs: Int32
    let playing: Bool
    let rate: Float
    @State private var anchor = (ms: Int32(0), at: Date())
    @State private var layout: [Int: Int] = [:]      // comment index → lane
    @State private var layoutKey = ""

    private let look = DanmakuLook.current

    var body: some View {
        GeometryReader { g in
            TimelineView(.animation(paused: !playing)) { tl in
                Canvas { ctx, size in
                    draw(ctx, size, now: playhead(tl.date))
                }
            }
            .onAppear { relayout(g.size) }
            .onChange(of: g.size) { _, s in relayout(s) }
            .onChange(of: comments.count) { _, _ in relayout(g.size) }
        }
        .opacity(look.opacity)
        .onChange(of: timeMs) { _, t in anchor = (t, Date()) }
        .onAppear { anchor = (timeMs, Date()) }
        .allowsHitTesting(false)
    }

    private var font: CGFloat { 22 * look.size }
    private var lineH: CGFloat { font * (1.25 + look.spacing) }
    private var duration: Double { 8 / look.speed }

    private func playhead(_ d: Date) -> Double {
        let base = Double(anchor.ms) / 1000
        guard playing else { return base }
        return base + min(1.5, d.timeIntervalSince(anchor.at)) * Double(rate)
    }

    private func width(_ s: String) -> CGFloat { CGFloat(s.count) * font * 0.98 + 8 }

    private func lanes(_ size: CGSize) -> Int {
        let usable = size.height * look.area * (look.protectSubs ? 0.82 : 1)
        return max(1, min(look.maxOnScreen, Int(usable / lineH)))
    }

    /// Greedy lanes: a scrolling comment takes the first lane whose previous comment has fully entered the screen
    /// and won't be caught up with; top/bottom comments take a lane free for 4 s. Comments with no free lane are dropped.
    private func relayout(_ size: CGSize) {
        let key = "\(Int(size.width))x\(Int(size.height))-\(comments.count)"
        guard size.width > 0, key != layoutKey else { return }
        layoutKey = key
        let n = lanes(size), W = Double(size.width)
        var scrollFree = [Double](repeating: -1e9, count: n)     // time the lane's tail clears the right edge
        var scrollArrive = [Double](repeating: -1e9, count: n)   // time the lane's last comment leaves the left edge
        var fixedTop = [Double](repeating: -1e9, count: n), fixedBot = [Double](repeating: -1e9, count: n)
        var out: [Int: Int] = [:]
        for (i, c) in comments.enumerated() {
            switch c.mode {
            case 4, 5:
                var arr = c.mode == 5 ? fixedTop : fixedBot
                if let l = arr.firstIndex(where: { $0 <= c.t }) {
                    arr[l] = c.t + 4; out[i] = l
                    if c.mode == 5 { fixedTop = arr } else { fixedBot = arr }
                }
            default:
                let w = Double(width(c.text))
                let v = (W + w) / duration
                for l in 0..<n where scrollFree[l] <= c.t {
                    // the new one (faster if longer) must not reach the old one's tail before it leaves
                    let reachLeft = c.t + W / v
                    if reachLeft >= scrollArrive[l] {
                        scrollFree[l] = c.t + w / v + 0.3
                        scrollArrive[l] = c.t + duration
                        out[i] = l
                        break
                    }
                }
            }
        }
        layout = out
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, now: Double) {
        guard !comments.isEmpty else { return }
        // first comment that could still be on screen
        var lo = 0, hi = comments.count
        let from = now - duration
        while lo < hi { let m = (lo + hi) / 2; if comments[m].t < from { lo = m + 1 } else { hi = m } }
        let W = Double(size.width)
        var i = lo
        while i < comments.count, comments[i].t <= now {
            defer { i += 1 }
            let c = comments[i]
            guard let lane = layout[i] else { continue }
            let col = Color(red: Double((c.color >> 16) & 0xFF) / 255, green: Double((c.color >> 8) & 0xFF) / 255, blue: Double(c.color & 0xFF) / 255)
            let text = Text(c.text).font(.system(size: font, weight: .semibold)).foregroundColor(col)
            let age = now - c.t
            let pt: CGPoint
            switch c.mode {
            case 5:
                guard age <= 4 else { continue }
                pt = CGPoint(x: W / 2, y: Double(lineH) * (Double(lane) + 0.5) + 6)
            case 4:
                guard age <= 4 else { continue }
                let bottom = Double(size.height) * (look.protectSubs ? 0.82 : 1)
                pt = CGPoint(x: W / 2, y: bottom - Double(lineH) * (Double(lane) + 0.5))
            default:
                let w = Double(width(c.text))
                let x = W - (W + w) * age / duration
                pt = CGPoint(x: x + w / 2, y: Double(lineH) * (Double(lane) + 0.5) + 6)
            }
            if look.outline {
                var shadow = ctx
                shadow.addFilter(.shadow(color: .black.opacity(0.9), radius: 1.2))
                shadow.draw(text, at: pt)
            } else {
                ctx.draw(text, at: pt)
            }
        }
    }
}

// MARK: - Settings

// MARK: - 698 弹幕设置（按用户 SwiftUI，骨架 SubpageScaffold696 背景随主页，真实功能全保留）
struct DanmakuSettingsView: View {
    @AppStorage("dm.on") private var on = true
    @AppStorage("dm.opacity") private var opacity = 1.0
    @AppStorage("dm.size") private var size = 1.0
    @AppStorage("dm.area") private var area = 1.0
    @AppStorage("dm.spacing") private var spacing = 0.0
    @AppStorage("dm.speed") private var speed = 1.0
    @AppStorage("dm.outline") private var outline = true
    @AppStorage("dm.protect") private var protect = true
    @AppStorage("dm.max") private var maxOnScreen = 60.0

    private func pct(_ v: Binding<Double>) -> Binding<Double> {
        Binding(get: { v.wrappedValue * 100 }, set: { v.wrappedValue = $0 / 100 })
    }
    private var sourceCount: Int { (DanmakuPrefs.officialOn ? 1 : 0) + DanmakuPrefs.servers.count }

    var body: some View {
        SubpageScaffold696(title: "弹幕") {
            Card684 {
                PlainToggleRow687(title: "显示弹幕", isOn: $on)
                CardDivider687()
                NavigationLink { DanmakuSourcesView() } label: {
                    PlainRow687(title: "编辑来源") {
                        HStack(spacing: 6) {
                            Text("\(sourceCount) 个").foregroundStyle(.white.opacity(0.5))
                            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.35))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 8)

            Group {
                SectionHeader684("外观")
                Card684 {
                    SliderRow692(title: "透明度", value: pct($opacity), range: 10...100, step: 5) { "\(Int($0))%" }
                    CardDivider687()
                    SliderRow692(title: "尺寸", value: pct($size), range: 50...200, step: 5) { "\(Int($0))%" }
                    CardDivider687()
                    SliderRow692(title: "显示区域", value: pct($area), range: 25...100, step: 25) { "\(Int($0))%" }
                    CardDivider687()
                    SliderRow692(title: "行间距", value: pct($spacing), range: 0...100, step: 10) { "\(Int($0))%" }
                    CardDivider687()
                    PlainToggleRow687(title: "轮廓", isOn: $outline)
                    CardDivider687()
                    PlainToggleRow687(title: "保护字幕区域", subtitle: "弹幕不会盖住底部字幕", isOn: $protect)
                }

                SectionHeader684("移动")
                Card684 {
                    SliderRow692(title: "滚动速度", value: pct($speed), range: 50...200, step: 10) { "\(Int($0))%" }
                    CardDivider687()
                    SliderRow692(title: "同屏数量", value: $maxOnScreen, range: 10...200, step: 10) { "\(Int($0)) 条" }
                }
                Caption687("调整会立即应用到正在播放的视频。")
            }
            .disabled(!on)
            .opacity(on ? 1 : 0.4)
            .animation(.easeOut(duration: 0.2), value: on)
        }
    }
}

struct DanmakuSourcesView: View {
    @AppStorage("dm.remote") private var remote = true
    @AppStorage("dm.official") private var official = true
    @State private var appId = DanmakuPrefs.appId
    @State private var appSecret = DanmakuPrefs.appSecret
    @State private var servers = DanmakuPrefs.servers
    @State private var adding = false
    @State private var status: String?
    @State private var checking = false
    @State private var deleteTarget698: DanmakuServer?

    var body: some View {
        SubpageScaffold696(title: "来源") {
            Card684 { PlainToggleRow687(title: "远程源", isOn: $remote) }
                .padding(.top, 8)
            SectionHeader684("来源")
            Card684 {
                PlainToggleRow687(title: "DanDanPlay.net", isOn: $official)
                CardDivider687()
                fieldRow698("AppId", text: $appId, secure: false)
                    .onChange(of: appId) { _, v in Keychain.set(v.trimmingCharacters(in: .whitespaces), for: "dm.appId") }
                CardDivider687()
                fieldRow698("AppSecret", text: $appSecret, secure: true)
                    .onChange(of: appSecret) { _, v in Keychain.set(v.trimmingCharacters(in: .whitespaces), for: "dm.appSecret") }
                CardDivider687()
                Button {
                    Task { checking = true; status = await DanmakuAPI.check(DanmakuPrefs.official); checking = false }
                } label: {
                    PlainRow687(title: "检查连接") { if checking { ProgressView().tint(.green) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(appId.isEmpty || appSecret.isEmpty)
                .opacity(appId.isEmpty || appSecret.isEmpty ? 0.4 : 1)
                if let status {
                    CardDivider687()
                    Text(status).font(.system(size: 13)).foregroundStyle(.white.opacity(0.55))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 12)
                }
            }
            Caption687("在 dev.dandanplay.com 申请 AppId 和 AppSecret，只保存在本机钥匙串。")

            SectionHeader684("自定义服务器")
            Card684 {
                ForEach($servers) { $srv in
                    if srv.id != servers.first?.id { CardDivider687() }
                    HStack(spacing: 8) {
                        PlainToggleRow687(title: srv.name, subtitle: srv.url, isOn: $srv.enabled)
                        Button { deleteTarget698 = srv } label: {
                            Image(systemName: "trash").foregroundStyle(.red).frame(width: 36, height: 36).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("删除\(srv.name)").padding(.trailing, 8)
                    }
                }
                if !servers.isEmpty { CardDivider687() }
                Button { adding = true } label: {
                    PlainRow687(title: "添加服务器") {
                        Image(systemName: "plus").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.35))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Caption687("填写兼容弹弹play 接口的弹幕服务器地址。")
        }
        .onChange(of: servers) { _, v in DanmakuPrefs.servers = v }
        .sheet(isPresented: $adding) { AddDanmakuServerView { servers.append($0) }.sheetSize623(.large) }
        .confirmationDialog("删除这个服务器？", isPresented: Binding(get: { deleteTarget698 != nil }, set: { if !$0 { deleteTarget698 = nil } }), titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let t = deleteTarget698 { servers.removeAll { $0.id == t.id } }
                deleteTarget698 = nil
            }
            Button("取消", role: .cancel) { deleteTarget698 = nil }
        } message: { Text(deleteTarget698?.name ?? "") }
    }

    private func fieldRow698(_ title: String, text: Binding<String>, secure: Bool) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 17)).foregroundStyle(.white).frame(width: 110, alignment: .leading)
            Group {
                if secure { SecureField("", text: text) } else { TextField("", text: text) }
            }
            .font(.system(size: 16)).foregroundStyle(.white)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
        }
        .padding(.horizontal, 16).frame(minHeight: 56)
    }
}

struct AddDanmakuServerView: View {
    let onSave: (DanmakuServer) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = "http://"
    @State private var status: String?
    @State private var checking = false

    var body: some View {
        SubpageScaffold696(title: "添加服务器") {
            Card684 {
                field698("服务器名", text: $name)
                CardDivider687()
                field698("http://", text: $url, url: true)
            }
            .padding(.top, 8)
            SectionHeader684("连接")
            Card684 {
                Button {
                    Task { checking = true; status = await DanmakuAPI.check(clean); checking = false }
                } label: {
                    PlainRow687(title: "检查连接") { if checking { ProgressView().tint(.green) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if let status {
                    CardDivider687()
                    Text(status).font(.system(size: 13)).foregroundStyle(.white.opacity(0.55))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 12)
                }
            }
            Card684 {
                Button {
                    onSave(DanmakuServer(name: name.isEmpty ? (URL(string: clean)?.host ?? clean) : name, url: clean))
                    dismiss()
                } label: {
                    Text("保存").font(.system(size: 17, weight: .medium)).foregroundStyle(.green)
                        .frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(URL(string: clean)?.host == nil)
                .opacity(URL(string: clean)?.host == nil ? 0.4 : 1)
            }
            .padding(.top, 16)
        }
    }
    private func field698(_ title: String, text: Binding<String>, url: Bool = false) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 17)).foregroundStyle(.white).frame(width: 110, alignment: .leading)
            TextField("", text: text)
                .font(.system(size: 16)).foregroundStyle(.white)
                .keyboardType(url ? .URL : .default)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
        }
        .padding(.horizontal, 16).frame(minHeight: 56)
    }
    private var clean: String { url.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) }
}

// MARK: - 搜索 (player › 更多设置 › 弹幕 › 搜索…)

struct DanmakuSearchView: View {
    @ObservedObject var store: DanmakuStore
    var onPick: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var q = ""
    @State private var groups: [DanmakuStore.SearchGroup] = []
    @State private var busy = false
    @State private var searched = false

    var body: some View {
        VStack(spacing: 0) {
            // 518 取消上方关闭/返回键，左缘右滑返回；标题居中、搜索框整宽补齐不留空位
            Text("弹幕").font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20).padding(.top, 16)
            HStack(spacing: 12) {
                TextField("片名 S01E01", text: $q)
                    .textFieldStyle(.plain).padding(.horizontal, 14).frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.25)))
                    .submitLabel(.search).onSubmit { run() }
                Button("搜索") { run() }
                    .foregroundStyle(.orange).padding(.horizontal, 18).frame(height: 40)
                    .background(Capsule().fill(.white.opacity(0.12)))
                    .disabled(q.trimmingCharacters(in: .whitespaces).isEmpty || busy)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            if busy { ProgressView().tint(.white).padding() }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(groups) { g in
                        Text(DanmakuPrefs.name(g.base)).font(.headline).foregroundStyle(.white.opacity(0.6)).padding(.top, 12).padding(.horizontal, 12)
                        ForEach(g.hits) { a in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.title).font(.subheadline).foregroundStyle(.white.opacity(0.7))
                                if !a.type.isEmpty { Text(a.type).font(.caption).foregroundStyle(.white.opacity(0.45)) }
                            }
                            .padding(.horizontal, 12).padding(.top, 14)
                            ForEach(a.episodes, id: \.id) { e in
                                let cand = DanmakuCandidate(base: g.base, episodeId: e.id, title: a.title + " " + e.title)
                                Button {
                                    onPick()
                                    Task { await store.choose(cand) }
                                    dismiss()
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(e.title.isEmpty ? a.title : e.title).font(.body).lineLimit(2)
                                            Text("#\(e.id)").font(.caption).foregroundStyle(.white.opacity(0.45))
                                        }
                                        Spacer()
                                        if store.current?.id == cand.id { Image(systemName: "checkmark") }
                                    }
                                    .padding(.horizontal, 16).padding(.vertical, 12)
                                    .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(store.current?.id == cand.id ? .white.opacity(0.1) : .clear))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    if searched, !busy, groups.isEmpty {
                        Text(DanmakuPrefs.activeBases.isEmpty ? "还没有弹幕来源，去 设置 › 弹幕 › 编辑来源 添加" : "没搜到，换个片名试试")
                            .font(.subheadline).foregroundStyle(.white.opacity(0.6)).frame(maxWidth: .infinity).padding(.top, 30)
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 30)
            }
        }
        .foregroundStyle(.white)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .searchSwipeBack518 { dismiss() }
        .onAppear { if q.isEmpty { q = store.defaultQuery(); run() } }
    }

    private func run() {
        let s = q.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return }
        busy = true
        Task { groups = await store.search(s); busy = false; searched = true }
    }
}

// MARK: - Smooth renderer (Core Animation)
//
// The Canvas version redrew every comment each frame and re-anchored its clock to the player's 0.4 s ticks,
// so it stuttered. Here each comment is a label that Core Animation moves on the GPU; the clock only decides
// when to launch the next one. Pause freezes the layer tree; a seek clears the screen.

struct DanmakuLayerView: UIViewRepresentable {
    let comments: [DanmakuComment]
    let timeMs: Int32
    let playing: Bool
    let rate: Float
    func makeUIView(context: Context) -> DanmakuCanvasView { DanmakuCanvasView() }
    func updateUIView(_ v: DanmakuCanvasView, context: Context) {
        v.update(comments: comments, timeMs: timeMs, playing: playing, rate: rate)
    }
    static func dismantleUIView(_ v: DanmakuCanvasView, coordinator: ()) { v.shutdown() }
}

final class DanmakuCanvasView: UIView, CAAnimationDelegate {
    private var comments: [DanmakuComment] = []
    private var sig = ""
    private var cursor = 0
    private var clockT: Double = 0
    private var clockAt: CFTimeInterval = CACurrentMediaTime()
    private var playing = false
    private var rate: Double = 1
    private var link: CADisplayLink?
    private var look = DanmakuLook.current
    private var scrollFree: [Double] = [], scrollLeave: [Double] = [], topFree: [Double] = [], botFree: [Double] = []
    private var lastSize = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        backgroundColor = .clear
    }
    required init?(coder: NSCoder) { fatalError() }

    private var fontSize: CGFloat { 22 * look.size }
    private var lineH: CGFloat { fontSize * (1.25 + look.spacing) }
    private var duration: Double { 8 / look.speed }

    private func now() -> Double {
        playing ? clockT + (CACurrentMediaTime() - clockAt) * rate : clockT
    }

    func update(comments cs: [DanmakuComment], timeMs: Int32, playing p: Bool, rate r: Float) {
        let newSig = "\(cs.count)-\(cs.first?.t ?? 0)-\(cs.last?.t ?? 0)"
        let t = Double(timeMs) / 1000
        if newSig != sig {
            sig = newSig; comments = cs
            look = DanmakuLook.current
            alpha = look.opacity
            clockT = t; clockAt = CACurrentMediaTime()
            reset(at: t)
        }
        let pred = now()
        if abs(t - pred) > 1.2 {
            // a seek (or a long stall): start over from here
            clockT = t; clockAt = CACurrentMediaTime()
            reset(at: t)
        } else if p {
            // tiny drift: nudge the clock, never jump it (on-screen comments are moved by Core Animation anyway)
            clockT = pred + (t - pred) * 0.15; clockAt = CACurrentMediaTime()
        } else {
            clockT = t; clockAt = CACurrentMediaTime()
        }
        if Double(r) != rate { rate = Double(r); if playing { layer.speed = Float(rate) } }
        if p != playing {
            playing = p
            p ? resumeLayers() : pauseLayers()
        }
        if link == nil {
            let l = CADisplayLink(target: self, selector: #selector(tick))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 12)
            l.add(to: .main, forMode: .common)
            link = l
        }
    }

    func shutdown() { link?.invalidate(); link = nil; subviews.forEach { $0.removeFromSuperview() } }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastSize { lastSize = bounds.size; reset(at: now()) }
    }

    private func reset(at t: Double) {
        subviews.forEach { $0.layer.removeAllAnimations(); $0.removeFromSuperview() }
        let usable = bounds.height * look.area * (look.protectSubs ? 0.82 : 1)
        let n = max(1, Int(usable / max(lineH, 1)))
        scrollFree = .init(repeating: -1e9, count: n); scrollLeave = .init(repeating: -1e9, count: n)
        topFree = .init(repeating: -1e9, count: n); botFree = .init(repeating: -1e9, count: n)
        var lo = 0, hi = comments.count
        while lo < hi { let m = (lo + hi) / 2; if comments[m].t < t { lo = m + 1 } else { hi = m } }
        cursor = lo
    }

    @objc private func tick() {
        guard playing, bounds.width > 1, !comments.isEmpty else { return }
        let cur = now()
        var launched = 0
        while cursor < comments.count, comments[cursor].t <= cur {
            let c = comments[cursor]; cursor += 1
            // skip what is already late (after a resume or a slow tick) and keep each tick light
            if cur - c.t < 0.6, launched < 12 { if launch(c, late: cur - c.t) { launched += 1 } }
        }
    }

    private func color(_ c: UInt32) -> UIColor {
        UIColor(red: CGFloat((c >> 16) & 0xFF) / 255, green: CGFloat((c >> 8) & 0xFF) / 255, blue: CGFloat(c & 0xFF) / 255, alpha: 1)
    }

    private func label(_ c: DanmakuComment) -> UILabel {
        let l = UILabel()
        var attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: fontSize, weight: .semibold), .foregroundColor: color(c.color)]
        if look.outline { attrs[.strokeColor] = UIColor.black.withAlphaComponent(0.85); attrs[.strokeWidth] = -2.5 }
        l.attributedText = NSAttributedString(string: c.text, attributes: attrs)
        l.layer.shadowColor = UIColor.black.cgColor; l.layer.shadowOpacity = 0.5; l.layer.shadowRadius = 1; l.layer.shadowOffset = .zero
        l.sizeToFit()
        return l
    }

    private func launch(_ c: DanmakuComment, late: Double) -> Bool {
        let W = Double(bounds.width), n = scrollFree.count
        let l = label(c)
        let w = Double(l.bounds.width)
        switch c.mode {
        case 4, 5:
            var arr = c.mode == 5 ? topFree : botFree
            guard let lane = arr.firstIndex(where: { $0 <= c.t }) else { return false }
            arr[lane] = c.t + 4
            if c.mode == 5 { topFree = arr } else { botFree = arr }
            let bottom = Double(bounds.height) * (look.protectSubs ? 0.82 : 1)
            let y = c.mode == 5 ? Double(lineH) * (Double(lane) + 0.5) + 4 : bottom - Double(lineH) * (Double(lane) + 0.5)
            l.center = CGPoint(x: W / 2, y: y)
            addSubview(l)
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1; a.toValue = 1; a.duration = max(0.5, 4 - late)
            finish(a, l)
        default:
            let v = (W + w) / duration
            guard let lane = (0..<n).first(where: { scrollFree[$0] <= c.t && c.t + W / v >= scrollLeave[$0] }) else { return false }
            scrollFree[lane] = c.t + w / v + 0.25
            scrollLeave[lane] = c.t + duration
            let y = Double(lineH) * (Double(lane) + 0.5) + 4
            let startX = W + w / 2 - (W + w) * late / duration
            l.center = CGPoint(x: -w / 2, y: y)          // final position; the animation runs from the right edge
            addSubview(l)
            let a = CABasicAnimation(keyPath: "position.x")
            a.fromValue = startX; a.toValue = -w / 2
            a.duration = max(0.1, duration - late)
            a.timingFunction = CAMediaTimingFunction(name: .linear)
            finish(a, l)
        }
        return true
    }

    private func finish(_ a: CABasicAnimation, _ l: UILabel) {
        a.isRemovedOnCompletion = true
        a.setValue(l, forKey: "dmLabel")
        a.delegate = self
        l.layer.add(a, forKey: "dm")
    }

    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        (anim.value(forKey: "dmLabel") as? UILabel)?.removeFromSuperview()
    }

    // Apple QA1673: pause / resume a layer tree's animations
    private func pauseLayers() {
        let t = layer.convertTime(CACurrentMediaTime(), from: nil)
        layer.speed = 0; layer.timeOffset = t
    }
    private func resumeLayers() {
        let paused = layer.timeOffset
        layer.speed = Float(rate); layer.timeOffset = 0; layer.beginTime = 0
        layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - paused
    }
}
