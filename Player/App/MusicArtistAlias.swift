import SwiftUI

// MARK: - 1.23.49 歌手中英文名合并（用户 2026-12-07：「周杰伦不就是 Jay Chou，为什么不放在一起」）
// 别名表：别名（小写）→ 主名。歌手列表、歌手页、MV 都按主名归到一起；歌曲本身的标签不改。
// 自动：库里每个只有拉丁字母的歌手名，到 Apple Music 中国区搜一次歌手（不搜歌、不改标签）；
//      返回的中文名正好是库里另一位歌手时才合并，主名用中文名。每个名字只查一次，结果存本机；间隔 3 秒（iTunes 限流）。
// 手动：歌手页 ⋯ › 合并到其他歌手 / 拆开合并。手动的优先，自动不会覆盖。

@MainActor
final class ArtistAlias: ObservableObject {
    static let shared = ArtistAlias()
    private let mapKey = "music.artistAlias"        // [别名小写: 主名]
    private let manualKey = "music.artistAliasManual" // 手动设的别名小写（自动不碰）
    private let blockKey = "music.artistAliasBlock"   // 手动拆开的别名小写（自动不再合）
    private let lookedKey = "music.artistAliasLooked" // 查过的名字小写
    @Published private(set) var map: [String: String]
    private var autoTask: Task<Void, Never>?

    private init() {
        map = (UserDefaults.standard.dictionary(forKey: mapKey) as? [String: String]) ?? [:]
    }

    static func canon(_ name: String) -> String { shared.map[name.trimmed.lowercased()] ?? name }
    /// 这位歌手的所有名字（主名 + 别名，小写）
    func names(of canonical: String) -> Set<String> {
        let c = canonical.lowercased()
        return Set(map.filter { $0.value.lowercased() == c }.keys).union([c])
    }
    func aliases(of canonical: String) -> [String] {
        let c = canonical.lowercased()
        return map.filter { $0.value.lowercased() == c && $0.key != c }.keys.sorted()
    }

    private func save() {
        UserDefaults.standard.set(map, forKey: mapKey)
        MusicStore.shared.regroup()
    }
    private func list(_ key: String) -> Set<String> { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }

    /// 手动：把 `from` 并到 `into`（`from` 原来的别名一起跟过去）
    func merge(_ from: String, into: String) {
        let f = from.lowercased(), target = Self.canon(into)
        guard f != target.lowercased() else { return }
        for (k, v) in map where v.lowercased() == f { map[k] = target }
        map[f] = target
        var manual = list(manualKey); manual.insert(f)
        UserDefaults.standard.set(Array(manual), forKey: manualKey)
        var block = list(blockKey); block.remove(f)
        UserDefaults.standard.set(Array(block), forKey: blockKey)
        save()
    }
    /// 手动：拆开这位歌手的所有别名
    func split(_ canonical: String) {
        let c = canonical.lowercased()
        let keys = map.filter { $0.value.lowercased() == c }.keys
        var block = list(blockKey)
        for k in keys { map[k] = nil; block.insert(k) }
        UserDefaults.standard.set(Array(block), forKey: blockKey)
        save()
    }

    // MARK: 自动

    func scheduleAuto() {
        autoTask?.cancel()
        autoTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.runAuto()
        }
    }

    private static func hasCJK(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) }
    }
    private static func isLatin(_ s: String) -> Bool {
        s.unicodeScalars.contains { CharacterSet.letters.contains($0) } &&
            !s.unicodeScalars.contains { $0.value > 0x24F && CharacterSet.letters.contains($0) }
    }
    private static func hans(_ s: String) -> String { (s.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? s).lowercased() }

    private func runAuto() async {
        let store = MusicStore.shared
        // 库里出现过的歌手名（专辑歌手 + MV 合唱名单里的每个人）
        var all = Set<String>()
        for a in store.artists { all.insert(a.name) }
        for a in store.albums { all.insert(a.artist) }
        for t in store.mvs { all.formUnion(MusicStore.artistNames(t.artist)) }
        all = all.filter { $0 != "未知歌手" && !$0.isEmpty }
        // 中文名（简体小写）→ 库里的写法
        var cjk: [String: String] = [:]
        for n in all where Self.hasCJK(n) { cjk[Self.hans(n)] = n }
        guard !cjk.isEmpty else { return }
        var looked = list(lookedKey)
        let block = list(blockKey), manual = list(manualKey)
        let todo = all.filter { Self.isLatin($0) && !Self.hasCJK($0) }
            .filter { let k = $0.lowercased(); return !looked.contains(k) && map[k] == nil && !block.contains(k) && !manual.contains(k) }
            .sorted()
        var changed = false
        for name in todo.prefix(200) {
            if Task.isCancelled { break }
            let k = name.lowercased()
            if let zh = await Self.chineseName(name), let hit = cjk[Self.hans(zh)] {
                map[k] = Self.canon(hit)
                changed = true
            }
            looked.insert(k)
            UserDefaults.standard.set(Array(looked), forKey: lookedKey)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
        if changed { save() }
    }

    /// Apple Music 中国区搜歌手，取前 3 个结果里的中文名
    private static func chineseName(_ name: String) async -> String? {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [.init(name: "term", value: name), .init(name: "entity", value: "musicArtist"),
                        .init(name: "attribute", value: "artistTerm"), .init(name: "limit", value: "3"), .init(name: "country", value: "cn")]
        guard let u = c.url, let (d, r) = try? await URLSession.shared.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200,
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let rs = o["results"] as? [[String: Any]] else { return nil }
        return rs.compactMap { $0["artistName"] as? String }.first { hasCJK($0) }
    }
}

/// 歌手页 ⋯ › 合并到其他歌手
struct ArtistMergeSheet: View {
    let name: String
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = MusicStore.shared
    @State private var q = ""
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("把「\(name)」并到选中的歌手名下（例如 Jay Chou 并到 周杰伦）。只改归类，不改歌曲标签；可以在歌手页 ⋯ 里拆开。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(store.artists.filter { $0.name != name && (q.isEmpty || $0.name.localizedCaseInsensitiveContains(q)) }) { a in
                    Button {
                        ArtistAlias.shared.merge(name, into: a.name)
                        dismiss()
                    } label: {
                        HStack {
                            Text(a.name).foregroundStyle(.primary)
                            Spacer()
                            Text("\(a.albums.count) 张").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .searchable(text: $q, prompt: "搜索歌手")
            .navigationTitle("合并到其他歌手")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}
