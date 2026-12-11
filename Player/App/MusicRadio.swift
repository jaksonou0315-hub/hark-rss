import SwiftUI
import UniformTypeIdentifiers

// MARK: - 电台（1.23.00）：自己添加直播流地址，或导入 M3U / M3U8 列表

struct RadioStation: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var url: String
    var logo: String?
    var group: String?
    /// 来自哪个订阅（刷新订阅时整体替换）
    var subId: UUID?
}

struct RadioSub: Codable, Identifiable, Hashable {
    var id = UUID()
    var url: String
    var updated: Date?
}

@MainActor
final class RadioStore: ObservableObject {
    static let shared = RadioStore()
    /// 电台不属于任何文件源，播放器靠这个 id 认出来
    static let sid = UUID(uuidString: "5A1D0000-0000-4000-8000-00000000AD10")!

    @Published private(set) var stations: [RadioStation] = []
    @Published private(set) var subs: [RadioSub] = []
    /// 首页大卡默认显示的台
    @Published private(set) var homeId: UUID?
    private struct Saved: Codable { var stations: [RadioStation]; var subs: [RadioSub]?; var homeId: UUID? }
    /// 1.23.188：电台自己的目录，旧的 Music/radio.json 第一次启动时复制过来
    private static var file: URL { ChannelDirs.radio.appendingPathComponent("radio.json") }

    private init() {
        ChannelDirs.adopt(MusicStore.dir.appendingPathComponent("radio.json"), Self.file)
        if let d = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            stations = s.stations; subs = s.subs ?? []; homeId = s.homeId
        }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(Saved(stations: stations, subs: subs, homeId: homeId)) { try? d.write(to: Self.file, options: .atomic) }
    }

    func setHome(_ id: UUID?) { homeId = id; save() }
    func sortByName() {
        stations.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        save()
    }

    /// 添加订阅：下载 M3U，台都挂在这个订阅下；返回导入个数
    func addSub(_ url: String) async throws -> Int {
        let u = url.trimmed
        guard URL(string: u)?.scheme != nil else { throw URLError(.badURL) }
        if let old = subs.first(where: { $0.url == u }) { return try await refresh(old.id) }
        let sub = RadioSub(url: u)
        subs.append(sub)
        save()
        do { return try await refresh(sub.id) } catch { subs.removeAll { $0.id == sub.id }; save(); throw error }
    }

    /// 重新下载订阅，替换它原来的台（手动加的不动）
    @discardableResult
    func refresh(_ id: UUID) async throws -> Int {
        guard let sub = subs.first(where: { $0.id == id }), let u = URL(string: sub.url) else { return 0 }
        let (d, _) = try await URLSession.shared.data(from: u)
        let text = MusicCue.decode(d) ?? String(decoding: d, as: UTF8.self)   // A14 M3U 编码检测（GBK/Big5）
        let parsed = Self.parse(text).map { var s = $0; s.subId = id; return s }
        guard !parsed.isEmpty else { throw URLError(.cannotParseResponse) }
        let old = Dictionary(stations.filter { $0.subId == id }.map { ($0.url, $0.id) }, uniquingKeysWith: { a, _ in a })
        let keep = parsed.map { s -> RadioStation in var s = s; if let i = old[s.url] { s.id = i }; return s }
        if let i = stations.firstIndex(where: { $0.subId == id }) {
            stations.removeAll { $0.subId == id }
            stations.insert(contentsOf: keep, at: min(i, stations.count))
        } else {
            stations.append(contentsOf: keep)
        }
        if let i = subs.firstIndex(where: { $0.id == id }) { subs[i].updated = Date() }
        save()
        return keep.count
    }

    func removeSub(_ id: UUID) {
        subs.removeAll { $0.id == id }
        stations.removeAll { $0.subId == id }
        save()
    }

    func refreshAll() async {
        for s in subs { _ = try? await refresh(s.id) }
    }

    @discardableResult
    func add(name: String, url: String, logo: String? = nil) -> Bool {
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: u), parsed.scheme != nil, !stations.contains(where: { $0.url == u }) else { return false }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        stations.append(RadioStation(name: n.isEmpty ? (parsed.host ?? "电台") : n, url: u, logo: logo?.isEmpty == false ? logo : nil))
        save()
        return true
    }

    func rename(_ id: UUID, _ name: String) {
        guard let i = stations.firstIndex(where: { $0.id == id }), !name.trimmed.isEmpty else { return }
        stations[i].name = name.trimmed
        save()
    }

    func remove(_ ids: Set<UUID>) { stations.removeAll { ids.contains($0.id) }; save() }
    func removeAll() { stations = []; subs = []; homeId = nil; save() }
    func move(from: IndexSet, to: Int) { stations.move(fromOffsets: from, toOffset: to); save() }

    /// 解析 M3U：#EXTINF 行带 tvg-logo / group-title，逗号后是台名，下一行是地址。纯地址列表也行。返回新增个数。
    func importM3U(_ text: String) -> Int {
        var added = 0
        for s in Self.parse(text) where !stations.contains(where: { $0.url == s.url }) {
            stations.append(s); added += 1
        }
        if added > 0 { save() }
        return added
    }

    nonisolated static func parse(_ text: String) -> [RadioStation] {
        var out: [RadioStation] = []
        var seen = Set<String>()
        var name = "", logo: String?, group: String?
        func attr(_ line: String, _ key: String) -> String? {
            guard let r = line.range(of: key + "=\"") else { return nil }
            let rest = line[r.upperBound...]
            guard let end = rest.firstIndex(of: "\"") else { return nil }
            let v = String(rest[..<end]).trimmingCharacters(in: .whitespaces)
            return v.isEmpty ? nil : v
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXTINF") {
                name = line.split(separator: ",", maxSplits: 1).count > 1 ? String(line.split(separator: ",", maxSplits: 1)[1]).trimmed : ""
                logo = attr(line, "tvg-logo")
                group = attr(line, "group-title")
            } else if line.hasPrefix("#") {
                continue
            } else if line.contains("://") {
                // 「台名,地址」这种 txt 格式也认
                var u = line, n = name
                if n.isEmpty, let c = line.lastIndex(of: ","), line[line.index(after: c)...].contains("://") {
                    n = String(line[..<c]).trimmed
                    u = String(line[line.index(after: c)...]).trimmed
                }
                if !seen.contains(u), URL(string: u) != nil {
                    seen.insert(u)
                    out.append(RadioStation(name: n.isEmpty ? (URL(string: u)?.host ?? "电台") : n, url: u, logo: logo, group: group))
                }
                name = ""; logo = nil; group = nil
            }
        }
        return out
    }

    func track(_ s: RadioStation) -> MusicTrack {
        let u = URL(string: s.url)
        let f = RemoteFile(id: s.url, name: s.name + "." + (u?.pathExtension.isEmpty == false ? u!.pathExtension : "stream"), path: s.url, isDir: false)
        return MusicTrack(id: "radio:" + s.id.uuidString, sourceId: Self.sid, folderId: Self.sid, file: f,
                          title: s.name, artist: s.group ?? "电台", album: "电台", track: nil, disc: nil, duration: nil, cover: s.logo)
    }

    var tracks: [MusicTrack] { stations.map(track) }
    static func isRadio(_ t: MusicTrack) -> Bool { t.sourceId == sid }
    static func streamType(_ s: RadioStation) -> String {
        let e = (URL(string: s.url)?.pathExtension ?? "").lowercased()
        if e == "m3u8" { return "HLS" }
        if e.isEmpty { return URL(string: s.url)?.scheme?.uppercased() ?? "" }
        return e.uppercased()
    }
}

/// 音乐页顶部「电台」分类下的内容
struct MusicRadioSection: View {
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared

    private let cols = [GridItem(.adaptive(minimum: Device.isPad ? 130 : 100), spacing: 14)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if radio.stations.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 40)).foregroundStyle(.secondary)
                    Text("还没有电台").font(.headline)
                    Text("可以手动添加直播地址（m3u8 / mp3 / aac 等），批量粘贴，或添加 M3U 订阅链接，台名、台标和分组会一起读进来。")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    NavigationLink(value: MusicRoute.radioManage) { Label("添加电台", systemImage: "plus") }
                        .buttonStyle(.borderedProminent).tint(.pink)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 40)
            } else {
                hero
                HStack {
                    Text("我的电台").font(.title3.bold())
                    Spacer()
                    NavigationLink(value: MusicRoute.radioManage) {
                        Text("管理 · \(radio.stations.count)").font(.subheadline.weight(.medium)).foregroundStyle(Color.pink)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 8)
                LazyVGrid(columns: cols, spacing: 16) {
                    ForEach(radio.stations) { s in stationTile(s) }
                }
            }
        }
    }

    private var playingStation: RadioStation? {
        guard let c = player.current, RadioStore.isRadio(c) else { return nil }
        return radio.stations.first { "radio:" + $0.id.uuidString == c.id }
    }

    /// 顶部大卡：正在放的台（没在放就是首页电台 / 第一个），上一台 / 播放 / 下一台
    private var hero: some View {
        let s = playingStation ?? radio.stations.first { $0.id == radio.homeId } ?? radio.stations[0]
        let idx = radio.stations.firstIndex(of: s) ?? 0
        let live = playingStation != nil
        return HStack(spacing: 16) {
            RadioLogo(station: s, size: 110)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("电台", systemImage: "radio").font(.caption.weight(.semibold))
                    Spacer()
                    Text("\(idx + 1) / \(radio.stations.count)").font(.caption).monospacedDigit()
                }
                .foregroundStyle(.white.opacity(0.8))
                Text(s.name).font(.headline).foregroundStyle(.white).lineLimit(2)
                Text(RadioStore.streamType(s)).font(.caption).foregroundStyle(.white.opacity(0.7))
                HStack(spacing: 14) {
                    circle("chevron.left") { step(-1, from: idx) }
                    Button {
                        if live { player.toggle() } else { play(idx) }
                    } label: {
                        Image(systemName: live && player.playing ? "pause.fill" : "play.fill").font(.title3)
                            .foregroundStyle(Color.red).frame(width: 46, height: 46).background(.white, in: Circle())
                    }
                    circle("chevron.right") { step(1, from: idx) }
                }
                .padding(.top, 4)
            }
        }
        .padding(16)
        .glassCard(24)   // 1.23.91 去掉大红底，跟音乐首页一样的玻璃卡
        .buttonStyle(.plain)
    }

    private func circle(_ icon: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.subheadline.weight(.bold)).foregroundStyle(.white)
                .frame(width: 34, height: 34).background(.white.opacity(0.18), in: Circle())
        }
    }

    private func step(_ d: Int, from i: Int) {
        let n = radio.stations.count
        guard n > 0 else { return }
        play(((i + d) % n + n) % n)
    }

    private func play(_ i: Int) { player.play(radio.tracks, start: i) }

    private func stationTile(_ s: RadioStation) -> some View {
        let on = playingStation?.id == s.id
        let side: CGFloat = Device.isPad ? 130 : 100
        return Button {
            if let i = radio.stations.firstIndex(of: s) { on ? player.toggle() : play(i) }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                RadioLogo(station: s, size: side)
                    .overlay { if on { RoundedRectangle(cornerRadius: side * 0.18, style: .continuous).stroke(Color.pink, lineWidth: 3) } }
                Text(s.name).font(.footnote.weight(.medium)).lineLimit(1)
                    .foregroundStyle(on ? Color.pink : .primary)
                Text(s.group ?? RadioStore.streamType(s)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .lockedContextMenu { RadioStationMenu(station: s) }
    }
}

struct RadioLogo: View {
    var station: RadioStation
    var size: CGFloat
    static func hue(_ s: String) -> Double {
        var h: UInt32 = 2166136261
        for b in s.utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return Double(h % 360) / 360
    }
    /// "BCC中广流行" → ("BCC", "中广流行")；"Capital FM" → ("Capital", "FM")；纯中文 → 前 4 字 + 余下
    static func split(_ n: String) -> (String, String) {
        let t = n.trimmingCharacters(in: .whitespaces)
        let latin = t.prefix { $0.isASCII && $0 != " " }
        if !latin.isEmpty && latin.count < t.count {
            return (String(latin), t.dropFirst(latin.count).trimmingCharacters(in: .whitespaces))
        }
        if latin.isEmpty && t.count > 4 { return (String(t.prefix(4)), String(t.dropFirst(4))) }
        return (t, "")
    }
    var body: some View {
        if station.logo != nil {
            MusicCover(cover: station.logo, size: size, corner: size * 0.18)
        } else {
            // 1.23.91 没台标：按台名生成——稳定配色渐变 + 台名大字（不再是一排一样的灰色收音机）
            let (top, sub) = Self.split(station.name)
            let h = Self.hue(station.name)
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color(hue: h, saturation: 0.55, brightness: 0.72), Color(hue: fmod(h + 0.08, 1), saturation: 0.7, brightness: 0.38)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: size * 0.13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55)).padding(size * 0.1)
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 0)
                    Text(top).font(.system(size: size * 0.22, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.5)
                    if !sub.isEmpty { Text(sub).font(.system(size: size * 0.13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6).opacity(0.85) }
                }
                .foregroundStyle(.white).padding(size * 0.1).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
            .clipShape(RoundedRectangle(cornerRadius: size * 0.18, style: .continuous))
            .frame(width: size, height: size)
        }
    }
}

struct RadioStationMenu: View {
    var station: RadioStation
    @ObservedObject private var radio = RadioStore.shared
    var body: some View {
        Button { radio.setHome(radio.homeId == station.id ? nil : station.id) } label: {
            Label(radio.homeId == station.id ? "取消首页电台" : "设为首页电台", systemImage: "house")
        }
        Button { UIPasteboard.general.string = station.url } label: { Label("复制地址", systemImage: "doc.on.doc") }
        Button(role: .destructive) { radio.remove([station.id]) } label: { Label("删除", systemImage: "trash") }
    }
}

/// 管理电台：搜索、订阅、批量添加、排序、删除
struct RadioManageView: View {
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var q = ""
    @State private var adding = false
    @State private var subbing = false
    @State private var batch = false
    @State private var importFile = false
    @State private var name = ""
    @State private var url = ""
    @State private var subURL = ""
    @State private var batchText = ""
    @State private var note: String?
    @State private var busy = false
    @State private var renaming: RadioStation?
    @State private var newName = ""

    private var list: [RadioStation] {
        q.isEmpty ? radio.stations : radio.stations.filter {
            $0.name.localizedCaseInsensitiveContains(q) || ($0.group ?? "").localizedCaseInsensitiveContains(q) || $0.url.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        List { Group {
            if !radio.subs.isEmpty || note != nil || busy {
                Section {
                    if busy { HStack { ProgressView(); Text("正在下载…").foregroundStyle(.secondary) } }
                    if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                    ForEach(radio.subs) { s in
                        HStack {
                            Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Color.pink)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.url).font(.footnote).lineLimit(1).truncationMode(.middle)
                                Text("\(radio.stations.filter { $0.subId == s.id }.count) 个台" + (s.updated.map { " · " + $0.formatted(.relative(presentation: .named)) + "更新" } ?? ""))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) { radio.removeSub(s.id) } label: { Label("删除订阅", systemImage: "trash") }
                            Button { run { let n = try await radio.refresh(s.id); return "更新了 \(n) 个台。" } } label: { Label("更新", systemImage: "arrow.clockwise") }.tint(.blue)
                        }
                    }
                } header: { Text(radio.subs.isEmpty ? "" : "\(radio.subs.count) 份订阅") }
            }
            Section {
                ForEach(list) { s in
                    let i = (radio.stations.firstIndex(of: s) ?? 0)
                    Button { player.play(radio.tracks, start: i) } label: {
                        HStack(spacing: 12) {
                            RadioLogo(station: s, size: 52)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 4) {
                                    Text(s.name).fontWeight(.medium).lineLimit(1)
                                    if radio.homeId == s.id { Image(systemName: "house.fill").font(.caption2).foregroundStyle(Color.pink) }
                                }
                                Text("#\(i + 1) · \(RadioStore.streamType(s))" + (s.group.map { " · " + $0 } ?? ""))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            LockedMenu {
                                Button { newName = s.name; renaming = s } label: { Label("重命名", systemImage: "pencil") }
                                RadioStationMenu(station: s)
                            } label: { Image(systemName: "ellipsis").frame(width: 32, height: 32) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { idx in radio.remove(Set(idx.map { list[$0].id })) }
                .onMove(perform: q.isEmpty ? moveRows : nil)
            }
        }.glassRows() }.glassPage(music: true)
        .navigationTitle("电台")
        .searchable(text: $q, prompt: "搜索电台、分组或地址")
        .refreshable { if !radio.subs.isEmpty { await radio.refreshAll(); note = "订阅已更新。" } }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                LockedMenu {
                    Button { batch = true } label: { Label("批量添加电台", systemImage: "text.badge.plus") }
                    Button { adding = true } label: { Label("添加电台", systemImage: "plus") }
                    Button { subbing = true } label: { Label("添加订阅", systemImage: "arrow.triangle.2.circlepath") }
                    Button { importFile = true } label: { Label("从文件导入 M3U", systemImage: "doc") }
                    Divider()
                    Button { radio.sortByName() } label: { Label("按名称排序", systemImage: "arrow.up.arrow.down") }
                    if !radio.stations.isEmpty {
                        Button(role: .destructive) { radio.removeAll() } label: { Label("删除全部电台", systemImage: "trash") }
                    }
                } label: { Image(systemName: "plus") }
            }
            ToolbarItem(placement: .topBarTrailing) { ZhEditButton() }
        }
        .alert("添加电台", isPresented: $adding) {
            TextField("台名（可不填）", text: $name)
            TextField("直播地址 https://…", text: $url).textInputAutocapitalization(.never).keyboardType(.URL)
            Button("添加") {
                note = radio.add(name: name, url: url) ? nil : "地址无效或已经添加过。"
                name = ""; url = ""
            }
            Button("取消", role: .cancel) { name = ""; url = "" }
        }
        .alert("添加订阅", isPresented: $subbing) {
            TextField("M3U 链接 https://…", text: $subURL).textInputAutocapitalization(.never).keyboardType(.URL)
            Button("添加") { let u = subURL; subURL = ""; run { let n = try await radio.addSub(u); return "订阅导入了 \(n) 个台。" } }
            Button("取消", role: .cancel) { subURL = "" }
        } message: { Text("订阅里的台会跟着链接更新，下拉这个页面就能刷新。") }
        .alert("重命名", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("台名", text: $newName)
            Button("好") { if let r = renaming { radio.rename(r.id, newName) }; renaming = nil }
            Button("取消", role: .cancel) { renaming = nil }
        }
        .sheet(isPresented: $batch) {
            NavigationStack {
                TextEditor(text: $batchText)
                    .font(.footnote.monospaced())
                    .padding(.horizontal)
                    .overlay(alignment: .topLeading) {
                        if batchText.isEmpty {
                            Text("每行一个：台名,地址\n或直接粘贴 M3U 内容").font(.footnote).foregroundStyle(.tertiary).padding(.horizontal, 22).padding(.top, 8).allowsHitTesting(false)
                        }
                    }
                    .navigationTitle("批量添加电台").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消") { batch = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("添加") { note = "添加了 \(radio.importM3U(batchText)) 个电台。"; batchText = ""; batch = false }
                                .disabled(batchText.trimmed.isEmpty)
                        }
                    }
            }
        }
        .fileImporter(isPresented: $importFile, allowedContentTypes: [UTType(filenameExtension: "m3u") ?? .plainText, UTType(filenameExtension: "m3u8") ?? .plainText, .plainText], allowsMultipleSelection: false) { r in
            guard case .success(let urls) = r, let u = urls.first else { return }
            let ok = u.startAccessingSecurityScopedResource()
            defer { if ok { u.stopAccessingSecurityScopedResource() } }
            if let d = try? Data(contentsOf: u) {
                let text = String(data: d, encoding: .utf8) ?? String(decoding: d, as: UTF8.self)
                note = "导入了 \(radio.importM3U(text)) 个电台。"
            } else { note = "读不了这个文件。" }
        }
    }

    private var moveRows: ((IndexSet, Int) -> Void)? { { radio.move(from: $0, to: $1) } }

    private func run(_ work: @escaping @MainActor () async throws -> String) {
        busy = true
        Task { @MainActor in
            do { note = try await work() } catch { note = "失败：\(error.localizedDescription)" }
            busy = false
        }
    }
}
