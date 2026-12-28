import SwiftUI
import PhotosUI

// MARK: - 1.23.62 专辑封面匹配改进（用户 2026-12-07 10:34）
// 1) 清洗搜索词：歌手栏「X - Y」里 Y 像专辑 / 文件夹名时只取 X；专辑名去掉 Vol./Disc/CD、Studio Recording、精选、年份区间、日期、括号。
// 2) 歌手必须对上（含 ArtistAlias 别名、简繁），对不上的结果丢掉。
// 3) 自定义接口、iTunes、Deezer、Cover Art Archive（MusicBrainz，1 次/秒，带 User-Agent）并发查，最多 6 张，标来源和尺寸。
// 4) 专辑没结果：用前几首「歌手 + 歌名」查原专辑封面。5) 再兜底：歌手照片、生成封面（歌手 + 专辑名，按名字取色）。
// 只在用户打开「选择封面」时联网，不自动批量。

enum MusicCoverSearch {
    // MARK: 清洗

    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.caseInsensitive]) }
    private static let albumish = re("(19|20)\\d{2}|vol\\.?|volume|best|album|disc|\\bcd\\b|live|collection|selection|songs|专辑|專輯|精选|精選|合集|全集|[\\(\\[（【]")
    /// 「李志 - Best Selection Songs 2004-2018(Vol.12)」→「李志」
    static func cleanArtist(_ s: String) -> String {
        let t = s.trimmed
        guard let r = t.range(of: " - ") ?? t.range(of: " – ") ?? t.range(of: " — ") else { return t }
        let x = String(t[..<r.lowerBound]).trimmed, y = String(t[r.upperBound...]).trimmed
        guard !x.isEmpty, !y.isEmpty else { return t }
        let ns = NSRange(y.startIndex..., in: y)
        return albumish.firstMatch(in: y, range: ns) != nil || y.count > 16 ? x : t
    }
    private static let albumNoise: [NSRegularExpression] = [
        re("[\\(\\[（【〔][^\\)\\]）】〕]*[\\)\\]）】〕]"),
        re("\\b(19|20)\\d{2}[-./年](0?[1-9]|1[0-2])[-./月](0?[1-9]|[12]\\d|3[01])日?"),
        re("\\b(19|20)\\d{2}\\s*[～~〜\\-–—至到]\\s*(19|20)\\d{2}\\b"),
        re("\\b(vol(ume)?|disc|disk|cd)\\s*\\.?\\s*\\d+\\b"),
        re("studio\\s+recordings?|remaster(ed)?|deluxe(\\s+edition)?|edition|best\\s+selection(\\s+songs)?|best\\s+of|greatest\\s+hits|精选集?|精選集?|新歌\\+精选|合辑|合輯"),
    ]
    static func cleanAlbum(_ s: String) -> String {
        var t = s
        for r in albumNoise { t = r.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: " ") }
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " -–—_.,·"))
        return t
    }

    // MARK: 歌手核对

    static func norm(_ s: String) -> String {
        (s.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? s).lowercased()
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }
    }
    /// 主线程：这位歌手所有写法（主名 + 别名 + 原文），已规范化
    @MainActor static func wanted(_ artist: String) -> Set<String> {
        let c = ArtistAlias.canon(artist)
        var s = ArtistAlias.shared.names(of: c).union([artist.lowercased(), c.lowercased()])
        s = Set(s.map(norm)).filter { !$0.isEmpty }
        return s
    }
    static func artistOK(_ got: String, _ want: Set<String>) -> Bool {
        if want.isEmpty { return true }
        let parts = got.components(separatedBy: CharacterSet(charactersIn: "/&,，、;；")).map(norm).filter { !$0.isEmpty } + [norm(got)]
        return parts.contains { p in want.contains { w in p == w || (min(p.count, w.count) >= 2 && (p.contains(w) || w.contains(p))) } }
    }

    // MARK: 候选

    struct Hit: Identifiable, Hashable {
        var id: String
        var source: String
        var size: String
        var album: String
        var artist: String
        var url: URL?
        var data: Data?
    }

    private static func json(_ u: URL, referer: String? = nil) async -> Any? {
        var r = URLRequest(url: u, timeoutInterval: 12)
        r.setValue("HarkPlayer/1.0 (https://github.com/jaksonou0315-hub/HarkPlayer)", forHTTPHeaderField: "User-Agent")
        if let referer { r.setValue(referer, forHTTPHeaderField: "Referer") }
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: d)
    }
    private static func url(_ base: String, _ q: [String: String]) -> URL? {
        var c = URLComponents(string: base)
        c?.queryItems = q.map { URLQueryItem(name: $0.key, value: $0.value) }
        return c?.url
    }

    static func itunes(artist: String, album: String, want: Set<String>) async -> [Hit] {
        let term = [artist, album].filter { !$0.isEmpty }.joined(separator: " ")
        guard !term.isEmpty else { return [] }
        var out: [Hit] = []
        for cc in ["cn", "us", "jp"] {
            guard let u = url("https://itunes.apple.com/search", ["term": term, "entity": "album", "limit": "15", "country": cc]),
                  let o = await json(u) as? [String: Any], let rs = o["results"] as? [[String: Any]] else { continue }
            for r in rs {
                let an = r["artistName"] as? String ?? ""
                guard artistOK(an, want), let a = r["artworkUrl100"] as? String,
                      let big = URL(string: a.replacingOccurrences(of: "100x100bb", with: "600x600bb")),
                      !out.contains(where: { $0.url == big }) else { continue }
                out.append(Hit(id: big.absoluteString, source: "iTunes", size: "600×600", album: r["collectionName"] as? String ?? "", artist: an, url: big))
            }
            if !out.isEmpty { break }
        }
        return out
    }

    static func deezer(artist: String, album: String, want: Set<String>) async -> [Hit] {
        let q = album.isEmpty ? "artist:\"\(artist)\"" : "artist:\"\(artist)\" album:\"\(album)\""
        guard let u = url("https://api.deezer.com/search/album", ["q": q, "limit": "15"]),
              let o = await json(u) as? [String: Any], let rs = o["data"] as? [[String: Any]] else { return [] }
        return rs.compactMap { (r: [String: Any]) -> Hit? in
            let an = (r["artist"] as? [String: Any])?["name"] as? String ?? ""
            guard artistOK(an, want), let s = r["cover_xl"] as? String ?? r["cover_big"] as? String, let cu = URL(string: s) else { return nil }
            return Hit(id: s, source: "Deezer", size: "1000×1000", album: r["title"] as? String ?? "", artist: an, url: cu)
        }
    }

    /// MusicBrainz 只发一次请求（限 1 次/秒），封面走 Cover Art Archive
    static func caa(artist: String, album: String, want: Set<String>) async -> [Hit] {
        guard !album.isEmpty else { return [] }
        let q = "releasegroup:\"\(album)\" AND artist:\"\(artist)\""
        guard let u = url("https://musicbrainz.org/ws/2/release-group/", ["query": q, "fmt": "json", "limit": "5"]),
              let o = await json(u) as? [String: Any], let rs = o["release-groups"] as? [[String: Any]] else { return [] }
        return rs.compactMap { (r: [String: Any]) -> Hit? in
            guard let id = r["id"] as? String else { return nil }
            let an = ((r["artist-credit"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }.joined(separator: " & ")
            guard artistOK(an, want), let cu = URL(string: "https://coverartarchive.org/release-group/\(id)/front-500") else { return nil }
            return Hit(id: cu.absoluteString, source: "Cover Art Archive", size: "500px", album: r["title"] as? String ?? "", artist: an, url: cu)
        }
    }

    /// 合集兜底：前几首「歌手 + 歌名」找原专辑封面
    static func fromSongs(_ songs: [(String, String)], want: Set<String>) async -> [Hit] {
        var out: [Hit] = []
        for (artist, title) in songs.prefix(3) {
            guard let u = url("https://itunes.apple.com/search", ["term": artist + " " + title, "entity": "song", "limit": "5", "country": "cn"]),
                  let o = await json(u) as? [String: Any], let rs = o["results"] as? [[String: Any]] else { continue }
            for r in rs {
                let an = r["artistName"] as? String ?? ""
                guard artistOK(an, want.isEmpty ? Set([norm(artist)]) : want), let a = r["artworkUrl100"] as? String,
                      let big = URL(string: a.replacingOccurrences(of: "100x100bb", with: "600x600bb")),
                      !out.contains(where: { $0.url == big }) else { continue }
                out.append(Hit(id: big.absoluteString, source: "单曲「\(title)」的原专辑", size: "600×600", album: r["collectionName"] as? String ?? "", artist: an, url: big))
                break
            }
        }
        return out
    }

    static func artistPhoto(artist: String, want: Set<String>) async -> [Hit] {
        guard !artist.isEmpty, let u = url("https://api.deezer.com/search/artist", ["q": artist, "limit": "5"]),
              let o = await json(u) as? [String: Any], let rs = o["data"] as? [[String: Any]] else { return [] }
        for r in rs {
            let an = r["name"] as? String ?? ""
            guard artistOK(an, want), let s = r["picture_xl"] as? String, let cu = URL(string: s), !s.contains("/artist//") else { continue }
            return [Hit(id: s, source: "歌手照片（Deezer）", size: "1000×1000", album: "", artist: an, url: cu)]
        }
        return []
    }

    /// 1.23.349 标题核对：完全一致，或较短一方至少 3 字且是另一方前缀（单曲名带后缀也算）
    private static func titleMatch(_ got: [String], _ local: Set<String>) -> Bool {
        got.contains { t in local.contains { $0 == t || (min($0.count, t.count) >= 3 && ($0.hasPrefix(t) || t.hasPrefix($0))) } }
    }

    /// 1.23.349 网易云歌手人物图（华语歌手 Deezer 常查不到）：名字/别名完全一致且只一位同名才用，防配错人
    private static func neteaseArtistPhoto(queries: [String], names: Set<String>) async -> URL? {
        for q in queries.prefix(3) {
            guard let u = url("https://music.163.com/api/search/get/web", ["s": q, "type": "100", "limit": "10", "offset": "0"]),
                  let o = await json(u, referer: "https://music.163.com/") as? [String: Any],
                  let list = (o["result"] as? [String: Any])?["artists"] as? [[String: Any]] else { continue }
            let hits = list.filter { a in
                var ns = [a["name"] as? String ?? ""] + ((a["alias"] as? [String]) ?? []) + ((a["alia"] as? [String]) ?? [])
                if let t = a["trans"] as? String { ns.append(t) }
                return ns.contains { !$0.isEmpty && names.contains(norm($0)) }
            }
            let ids = Set(hits.compactMap { $0["id"].map { "\($0)" } })
            guard ids.count == 1, let a = hits.first,
                  let pic = (a["picUrl"] as? String) ?? (a["img1v1Url"] as? String), !pic.isEmpty else { continue }
            return URL(string: pic.contains("?") ? pic : pic + "?param=1080y1080")
        }
        return nil
    }

    /// 1.23.133 自动歌手照片必须核对（用户：本多RuRu 配成了别人）；1.23.349 放宽证据链：
    /// 网易云人物图（同名唯一）优先，Deezer 用原始写法查询（旧版用规整名查，中文/带空格名常查不到），
    /// Deezer 名完全一致且专辑名或热门歌曲名与本地对得上才用；都拿不到才退封面
    static func verifiedArtistPhoto(names: Set<String>, albums: Set<String>, queries: [String], tracks: Set<String>) async -> URL? {
        if let u = await neteaseArtistPhoto(queries: queries, names: names) { return u }
        for q in queries.prefix(4) {
            guard let u = url("https://api.deezer.com/search/artist", ["q": q, "limit": "5"]),
                  let o = await json(u) as? [String: Any], let rs = o["data"] as? [[String: Any]] else { continue }
            for r in rs {
                let an = norm(r["name"] as? String ?? "")
                guard names.contains(an), let id = r["id"], let pic = r["picture_xl"] as? String, !pic.contains("/artist//") else { continue }
                if albums.isEmpty && tracks.isEmpty { return URL(string: pic) }
                if let au = url("https://api.deezer.com/artist/\(id)/albums", ["limit": "100"]),
                   let ao = await json(au) as? [String: Any], let ar = ao["data"] as? [[String: Any]],
                   titleMatch(ar.compactMap { ($0["title"] as? String).map { norm(cleanAlbum($0)) } }.filter { !$0.isEmpty }, albums) {
                    return URL(string: pic)
                }
                if let tu = url("https://api.deezer.com/artist/\(id)/top", ["limit": "50"]),
                   let to = await json(tu) as? [String: Any], let tr = to["data"] as? [[String: Any]],
                   titleMatch(tr.compactMap { ($0["title"] as? String).map(norm) }.filter { !$0.isEmpty }, tracks) {
                    return URL(string: pic)
                }
            }
        }
        return nil
    }

    /// 1.23.132 歌手页 ⋯ › 更换歌手照片：不过滤名字，列出 Deezer 搜到的所有歌手照片
    static func artistPhotos(_ q: String) async -> [Hit] {
        guard !q.isEmpty, let u = url("https://api.deezer.com/search/artist", ["q": q, "limit": "24"]),
              let o = await json(u) as? [String: Any], let rs = o["data"] as? [[String: Any]] else { return [] }
        return rs.compactMap { r in
            guard let s = r["picture_xl"] as? String, let cu = URL(string: s), !s.contains("/artist//") else { return nil }
            return Hit(id: s, source: "Deezer", size: "1000×1000", album: "", artist: r["name"] as? String ?? "", url: cu)
        }
    }

    /// 生成封面：歌手名 + 专辑名，按名字取色
    @MainActor static func generated(title: String, artist: String) -> Data? {
        let r = ImageRenderer(content: GenCoverArt(title: title, artist: artist).frame(width: 600, height: 600))
        r.scale = 1
        return r.uiImage?.jpegData(compressionQuality: 0.9)
    }
}

/// 无封面专辑的生成封面
struct GenCoverArt: View {
    var title: String
    var artist: String
    private var hue: Double {
        let h = (title + artist).unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return Double(h % 360) / 360
    }
    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [Color(hue: hue, saturation: 0.55, brightness: 0.55), Color(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.65, brightness: 0.3)], // 生成封面本身颜色保留，只清背景
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(alignment: .leading, spacing: w * 0.02) {
                    Text(title.isEmpty ? "未知专辑" : ReleaseType886.clean(title)).font(.system(size: max(9, w * 0.1), weight: .heavy)).lineLimit(3).minimumScaleFactor(0.5)
                    Text(artist).font(.system(size: max(7, w * 0.06), weight: .semibold)).opacity(0.8).lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(w * 0.08)
            }
        }
    }
}

// MARK: - 选择封面页

struct CoverPickerView: View {
    var albumKey: String
    var album: String
    var artist: String
    @Environment(\.dismiss) private var dismiss
    @State private var hits: [MusicCoverSearch.Hit] = []
    @State private var extra: [MusicCoverSearch.Hit] = []     // 兜底：歌手照片
    @State private var folderHits: [MusicCoverSearch.Hit] = []
    @State private var loading = true
    @State private var loadingFolder = false
    @State private var folderNote: String?
    @State private var saving: String?
    @State private var failed = false
    @State private var qArtist = ""
    @State private var qAlbum = ""
    @State private var photo: PhotosPickerItem?
    @State private var gen = 0
    private let cols = [GridItem(.adaptive(minimum: 140), spacing: 14)]

    private var albumObj: MusicAlbum? { MusicStore.shared.album(albumKey) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    searchBar
                    HStack(spacing: 10) {
                        PhotosPicker(selection: $photo, matching: .images) {
                            Label("从相册选", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity).frame(height: 48)
                                .sheetGroupGlass()
                        }
                        Button { Task { await loadFolder() } } label: {
                            Label("同文件夹图片", systemImage: "folder").frame(maxWidth: .infinity).frame(height: 48)
                                .sheetGroupGlass()
                        }
                        .disabled(loadingFolder)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 16))   // 934 同播放菜单主字 16/行高 48
                    if let folderNote { Text(folderNote).font(.system(size: 13)).foregroundStyle(.secondary) }
                    if loading {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                    } else {
                        LazyVGrid(columns: cols, spacing: 16) {
                            ForEach(folderHits + hits + extra) { h in tile(h) }
                            genTile
                        }
                        if hits.isEmpty {
                            Text("自定义接口、iTunes、Deezer、Cover Art Archive 都没有歌手对得上的「\(qAlbum.isEmpty ? album : qAlbum)」，可以改搜索词重搜，或用生成封面。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(16)
            }
            // 934 去海军蓝底，统一播放菜单 glass787：露系统玻璃 sheet 底+字号锁定
            .scrollContentBackground(.hidden)
            .environment(\.colorScheme, .dark)
            .environment(\.isWhitePage758, false)
            .environment(\.isSheetGlass787, true)
            .preferredColorScheme(.dark)
            .tint(.white)
            .font(.system(size: 16))
            .dynamicTypeSize(.large)
            .navigationTitle("选择封面")
            .scrollDismissesKeyboard(.interactively)   // 801 滚动收键盘
            .tapBlankDismissKeyboard801()   // 801 点空白收键盘
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .alert("封面保存失败", isPresented: $failed) { Button("好", role: .cancel) {} }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                Task {
                    if let d = try? await item.loadTransferable(type: Data.self), MusicStore.shared.setAlbumCover(albumKey, data: d, manual: true) { dismiss() } else { failed = true }
                }
            }
            .task {
                qArtist = MusicCoverSearch.cleanArtist(artist)
                qAlbum = MusicCoverSearch.cleanAlbum(album)
                await search()
            }
        }
    }

    private var searchBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "person").font(.system(size: 19)).foregroundStyle(.secondary).frame(width: 24)
                TextField("歌手", text: $qArtist).tint(.textSelection833).textInputAutocapitalization(.never)
            }
            .frame(height: 48)
            SheetDivider()
            HStack(spacing: 14) {
                Image(systemName: "square.stack").font(.system(size: 19)).foregroundStyle(.secondary).frame(width: 24)
                TextField("专辑（可留空，只按歌手找）", text: $qAlbum).tint(.textSelection833).textInputAutocapitalization(.never)
                Button("重搜") { Task { await search() } }.tint(.white)
            }
            .frame(height: 48)
        }
        .padding(.horizontal, 16)
        .sheetGroupGlass()   // 934 白 7.5% 圆角 22 同播放菜单分组卡
    }

    private func search() async {
        loading = true
        defer { loading = false }
        let a = qArtist.trimmed, al = qAlbum.trimmed
        let want = MusicCoverSearch.wanted(a.isEmpty ? artist : a)
        let songs: [(String, String)] = (albumObj?.tracks ?? []).prefix(3).map { (MusicCoverSearch.cleanArtist($0.artist), $0.title) }
        let useCustom = MusicOnline.hasCustomCover, customAlbum = al.isEmpty ? album : al
        async let c = Self.custom(useCustom, album: customAlbum, artist: a)
        async let i = MusicCoverSearch.itunes(artist: a, album: al, want: want)
        async let d = MusicCoverSearch.deezer(artist: a, album: al, want: want)
        async let m = MusicCoverSearch.caa(artist: a, album: al, want: want)
        var list = await i + d + m
        // 自定义接口只回图片、核对不了歌手，排在核对过的后面
        if let cd = await c, let img = UIImage(data: cd) {
            list.append(.init(id: "custom", source: "自定义接口", size: "\(Int(img.size.width * img.scale))×\(Int(img.size.height * img.scale))", album: al, artist: a, data: cd))
        }
        if list.filter({ $0.source != "自定义接口" }).isEmpty {
            let more = await MusicCoverSearch.fromSongs(songs, want: [])
            list += more
        }
        var seen = Set<String>()
        hits = Array(list.filter { seen.insert($0.id).inserted }.prefix(6))
        if hits.count < 3 { extra = await MusicCoverSearch.artistPhoto(artist: a, want: want) } else { extra = [] }
    }

    private static func custom(_ on: Bool, album: String, artist: String) async -> Data? {
        on ? await MusicOnline.customCover(album: album, artist: artist) : nil
    }

    /// 同文件夹图片：沿音乐库文件夹按子文件夹名往下列（115 不列，防风控）
    private func loadFolder() async {
        guard let t = albumObj?.tracks.first, let folder = MusicStore.allFolders.first(where: { $0.id == t.folderId }),
              let s = SourceStore.shared.source(t.sourceId) else { folderNote = "找不到这张专辑所在的文件夹"; return }
        if s.kind == .pan115 { folderNote = "115 不支持（避免风控），请从相册选"; return }
        loadingFolder = true
        defer { loadingFolder = false }
        let p = SourceStore.shared.provider(for: s)
        var dir = folder.dir
        for name in (t.dir ?? "").split(separator: "/").map(String.init) where !name.isEmpty {
            guard let files = try? await p.list(dir), let next = files.first(where: { $0.isDir && $0.name == name }) else { break }
            dir = next
        }
        guard let files = try? await p.list(dir) else { folderNote = "读取文件夹失败"; return }
        let imgs = files.filter { !$0.isDir && FileKinds.image.contains($0.ext) }.prefix(6)   // 881 同文件夹封面补 heic/heif
        if imgs.isEmpty { folderNote = "这个文件夹里没有图片"; return }
        var out: [MusicCoverSearch.Hit] = []
        for f in imgs {
            if let d = try? await p.fetchData(f), let img = UIImage(data: d) {
                out.append(.init(id: "folder:" + f.id, source: "文件夹：\(f.name)", size: "\(Int(img.size.width * img.scale))×\(Int(img.size.height * img.scale))", album: "", artist: "", data: d))
            }
        }
        folderHits = out
        folderNote = out.isEmpty ? "图片读取失败" : nil
    }

    private func pick(_ h: MusicCoverSearch.Hit) {
        saving = h.id
        Task {
            var ok = false
            if let d = h.data { ok = MusicStore.shared.setAlbumCover(albumKey, data: d, manual: true) }
            else if let u = h.url { ok = await MusicStore.shared.setAlbumCover(albumKey, from: u, manual: true) }
            saving = nil
            if ok { dismiss() } else { failed = true }
        }
    }

    private func tile(_ h: MusicCoverSearch.Hit) -> some View {
        Button { pick(h) } label: {
            VStack(alignment: .leading, spacing: 3) {
                Group {
                    if let d = h.data, let img = UIImage(data: d) {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        AsyncImage(url: h.url) { img in img.resizable().scaledToFill() } placeholder: { Color(white: 0.15) }
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity).aspectRatio(1, contentMode: .fit).clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay { if saving == h.id { ProgressView() } }
                Text(h.source).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(h.size).font(.system(size: 12)).foregroundStyle(.secondary)
                if !h.album.isEmpty || !h.artist.isEmpty {
                    Text([h.album, h.artist].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(saving != nil)
    }

    private var genTile: some View {
        let title = MusicCoverSearch.cleanAlbum(album).isEmpty ? album : MusicCoverSearch.cleanAlbum(album)
        let who = MusicCoverSearch.cleanArtist(artist)
        return Button {
            if let d = MusicCoverSearch.generated(title: title, artist: who), MusicStore.shared.setAlbumCover(albumKey, data: d, manual: true) { dismiss() } else { failed = true }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                GenCoverArt(title: title, artist: who).aspectRatio(1, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 12))
                Text("生成封面").font(.system(size: 13, weight: .semibold))
                Text("歌手 + 专辑名").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .disabled(saving != nil)
    }
}
