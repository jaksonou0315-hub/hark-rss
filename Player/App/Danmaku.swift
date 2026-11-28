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
    static var hashMatch: Bool { d.bool(forKey: "dm.hash") }
    static var remote: Bool { d.object(forKey: "dm.remote") as? Bool ?? true }
    static var officialOn: Bool { d.object(forKey: "dm.official") as? Bool ?? true }
    static var appId: String { Keychain.get("dm.appId") ?? "" }
    static var appSecret: String { Keychain.get("dm.appSecret") ?? "" }

    static var servers: [DanmakuServer] {
        get { d.data(forKey: "dm.servers").flatMap { try? JSONDecoder().decode([DanmakuServer].self, from: $0) } ?? [] }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "dm.servers") }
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

    static func match(_ base: String, name: String, hash: String?, size: Int64) async throws -> (Int, String)? {
        var body: [String: Any] = ["fileName": name, "fileSize": size, "matchMode": hash == nil ? "fileNameOnly" : "hashAndFileName"]
        body["fileHash"] = hash ?? "00000000000000000000000000000000"
        let j = try await request(base, "/api/v2/match", body: body) as? [String: Any]
        guard let ms = j?["matches"] as? [[String: Any]], let m = ms.first,
              let id = (m["episodeId"] as? Int) ?? (m["episodeId"] as? NSNumber)?.intValue else { return nil }
        let label = [m["animeTitle"] as? String, m["episodeTitle"] as? String].compactMap { $0 }.joined(separator: " ")
        return (id, label)
    }

    static func search(_ base: String, anime: String, episode: Int?) async throws -> (Int, String)? {
        var q = [URLQueryItem(name: "anime", value: anime)]
        if let episode { q.append(URLQueryItem(name: "episode", value: String(episode))) }
        let j = try await request(base, "/api/v2/search/episodes", query: q) as? [String: Any]
        guard let animes = j?["animes"] as? [[String: Any]], let a = animes.first,
              let eps = a["episodes"] as? [[String: Any]], let e = eps.first,
              let id = (e["episodeId"] as? Int) ?? (e["episodeId"] as? NSNumber)?.intValue else { return nil }
        return (id, [a["animeTitle"] as? String, e["episodeTitle"] as? String].compactMap { $0 }.joined(separator: " "))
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

/// Loads (and caches) the comments for what is playing.
@MainActor
final class DanmakuStore: ObservableObject {
    @Published var comments: [DanmakuComment] = []
    @Published var status = ""
    private var loadedFor: String?

    private static var cacheDir: URL {
        let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("danmaku", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    private static func epKey(_ r: PlayRequest) -> String { "dm.ep." + r.source.id.uuidString + ":" + r.file.id }

    func load(_ r: PlayRequest) async {
        let key = r.source.id.uuidString + ":" + r.file.id
        guard DanmakuPrefs.enabled, loadedFor != key else { return }
        loadedFor = key; comments = []; status = ""
        let bases = DanmakuPrefs.activeBases
        guard !bases.isEmpty else { status = "未设置弹幕来源"; return }
        for base in bases {
            do {
                var ep = UserDefaults.standard.object(forKey: Self.epKey(r) + "@" + base) as? Int
                if ep == nil {
                    let hash = DanmakuPrefs.hashMatch ? await Self.hash16M(r) : nil
                    ep = try await DanmakuAPI.match(base, name: r.file.name, hash: hash, size: r.file.size)?.0
                    if ep == nil, let te = Self.titleAndEpisode(r) {
                        ep = try await DanmakuAPI.search(base, anime: te.0, episode: te.1)?.0
                    }
                    if let ep { UserDefaults.standard.set(ep, forKey: Self.epKey(r) + "@" + base) }
                }
                guard let ep else { continue }
                let cs = try await cached(base, ep)
                guard loadedFor == key else { return }
                comments = cs
                status = cs.isEmpty ? "这一集暂无弹幕" : "已加载 \(cs.count) 条弹幕"
                return
            } catch {
                status = error.localizedDescription
            }
        }
        if status.isEmpty { status = "没找到这一集的弹幕" }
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
    static var current: DanmakuLook {
        let d = UserDefaults.standard
        func v(_ k: String, _ def: Double) -> Double { d.object(forKey: k) as? Double ?? def }
        return DanmakuLook(opacity: v("dm.opacity", 1), size: v("dm.size", 1), area: v("dm.area", 1), spacing: v("dm.spacing", 0),
                           speed: v("dm.speed", 1), outline: d.object(forKey: "dm.outline") as? Bool ?? true,
                           protectSubs: d.object(forKey: "dm.protect") as? Bool ?? true)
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
        return max(1, Int(usable / lineH))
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

struct DanmakuSettingsView: View {
    @AppStorage("dm.on") private var on = true
    @AppStorage("dm.hash") private var hash = false
    @AppStorage("dm.opacity") private var opacity = 1.0
    @AppStorage("dm.size") private var size = 1.0
    @AppStorage("dm.area") private var area = 1.0
    @AppStorage("dm.spacing") private var spacing = 0.0
    @AppStorage("dm.speed") private var speed = 1.0
    @AppStorage("dm.outline") private var outline = true
    @AppStorage("dm.protect") private var protect = true

    var body: some View {
        Form {
            Section {
                Toggle("显示弹幕", isOn: $on)
                Toggle("按文件哈希值匹配", isOn: $hash)
                NavigationLink("编辑来源") { DanmakuSourcesView() }
            } footer: { Text("哈希匹配更准，但每次打开新视频要先读取前 16 MB。") }
            Section("外观") {
                stepper("透明度", $opacity, 0.1, 1, 0.1)
                stepper("尺寸", $size, 0.5, 2, 0.1)
                stepper("显示区域", $area, 0.25, 1, 0.25)
                stepper("行间距", $spacing, 0, 1, 0.1)
                Toggle("轮廓", isOn: $outline)
                Toggle("保护字幕区域", isOn: $protect)
            }
            Section("移动") {
                stepper("滚动速度", $speed, 0.5, 2, 0.1)
            }
        }
        .navigationTitle("弹幕")
    }

    private func stepper(_ title: String, _ v: Binding<Double>, _ lo: Double, _ hi: Double, _ step: Double) -> some View {
        HStack {
            Text(title)
            Spacer()
            Button { v.wrappedValue = max(lo, ((v.wrappedValue - step) * 100).rounded() / 100) } label: { Image(systemName: "minus").frame(width: 36, height: 30) }
                .buttonStyle(.bordered).disabled(v.wrappedValue <= lo + 0.001)
            Text("\(Int((v.wrappedValue * 100).rounded()))%").monospacedDigit().foregroundStyle(.orange).frame(minWidth: 56)
            Button { v.wrappedValue = min(hi, ((v.wrappedValue + step) * 100).rounded() / 100) } label: { Image(systemName: "plus").frame(width: 36, height: 30) }
                .buttonStyle(.bordered).disabled(v.wrappedValue >= hi - 0.001)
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

    var body: some View {
        Form {
            Section { Toggle("远程源", isOn: $remote) }
            Section {
                Toggle("DanDanPlay.net", isOn: $official)
                TextField("AppId", text: $appId).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onChange(of: appId) { _, v in Keychain.set(v.trimmingCharacters(in: .whitespaces), for: "dm.appId") }
                SecureField("AppSecret", text: $appSecret)
                    .onChange(of: appSecret) { _, v in Keychain.set(v.trimmingCharacters(in: .whitespaces), for: "dm.appSecret") }
                Button {
                    Task { checking = true; status = await DanmakuAPI.check(DanmakuPrefs.official); checking = false }
                } label: { HStack { Text("检查连接"); if checking { Spacer(); ProgressView() } } }
                .disabled(appId.isEmpty || appSecret.isEmpty)
                if let status { Text(status).font(.footnote) }
            } header: { Text("来源") } footer: { Text("在 dev.dandanplay.com 申请 AppId 和 AppSecret，只保存在本机钥匙串。") }
            Section {
                ForEach($servers) { $s in
                    Toggle(isOn: $s.enabled) {
                        VStack(alignment: .leading) { Text(s.name); Text(s.url).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                .onDelete { servers.remove(atOffsets: $0) }
                Button("添加服务器") { adding = true }
            } footer: { Text("填写兼容弹弹play 接口的弹幕服务器地址，左滑可删除。") }
        }
        .navigationTitle("来源")
        .onChange(of: servers) { _, v in DanmakuPrefs.servers = v }
        .sheet(isPresented: $adding) { AddDanmakuServerView { servers.append($0) } }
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
        NavigationStack {
            Form {
                Section {
                    TextField("服务器名", text: $name)
                    TextField("http://", text: $url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section {
                    Button {
                        Task { checking = true; status = await DanmakuAPI.check(clean); checking = false }
                    } label: { HStack { Text("检查连接"); if checking { Spacer(); ProgressView() } } }
                    if let status { Text(status).font(.footnote) }
                }
                Section {
                    Button("保存") {
                        onSave(DanmakuServer(name: name.isEmpty ? (URL(string: clean)?.host ?? clean) : name, url: clean))
                        dismiss()
                    }
                    .disabled(URL(string: clean)?.host == nil)
                }
            }
            .navigationTitle("添加服务器").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Image(systemName: "xmark") } } }
        }
    }
    private var clean: String { url.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) }
}
