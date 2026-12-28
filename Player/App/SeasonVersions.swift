import Foundation
import SwiftUI

/// One season of a show found in several folders that hold the same episodes (原声 / 国语 …).
/// Each folder is a version; the detail page picks one and only that folder's episodes are listed / played next.
@MainActor
final class SeasonVersions: ObservableObject {
    static let shared = SeasonVersions()
    private static let key = "seasonVersions.picked"
    @Published private(set) var picked: [String: String] = (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:]
    nonisolated static func slot(_ itemId: String, _ season: Int?) -> String { "\(itemId)#\(season ?? 1)" }
    func pick(_ itemId: String, _ season: Int?, _ version: String) {
        picked[Self.slot(itemId, season)] = version
        UserDefaults.standard.set(picked, forKey: Self.key)
    }
    nonisolated static func stored(_ itemId: String, _ season: Int?) -> String? {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: String])?[slot(itemId, season)]
    }
}

extension LibraryFile {
    /// source + folder: files of one version share it
    var versionKey: String {
        let dir = file.meta["dirPath"] ?? (file.path as NSString).deletingLastPathComponent
        return sourceId.uuidString + "|" + dir
    }
    var versionFolder: String { file.meta["dirPath"] ?? (file.path as NSString).deletingLastPathComponent }
    var versionName: String {
        let n = (versionFolder as NSString).lastPathComponent
        return n.isEmpty ? "版本" : n
    }
}

extension LibraryItem {
    private func sortEps(_ a: [LibraryFile]) -> [LibraryFile] {
        a.sorted { ($0.episode ?? 0, $0.file.name) < ($1.episode ?? 0, $1.file.name) }
    }
    /// Folders of this season that are versions of each other (they share episode numbers). Biggest first.
    /// Folders that just split a season (1–50 / 51–100) don't overlap and stay as one list.
    func versions(season: Int?) -> [[LibraryFile]] {
        let all = files.filter { $0.season == season }
        let groups = Dictionary(grouping: all, by: \.versionKey).values.map { sortEps(Array($0)) }
        guard groups.count > 1 else { return [] }
        let sets = groups.map { Set($0.compactMap(\.episode)) }
        var overlap = false
        for i in sets.indices { for j in sets.indices where j > i && !sets[i].isDisjoint(with: sets[j]) { overlap = true } }
        guard overlap else { return [] }
        return groups.sorted { $0.count != $1.count ? $0.count > $1.count : $0[0].versionFolder < $1[0].versionFolder }
    }
    func pickedVersion(season: Int?) -> [LibraryFile]? {
        let vs = versions(season: season)
        guard !vs.isEmpty else { return nil }
        if let k = SeasonVersions.stored(id, season), let v = vs.first(where: { $0.first?.versionKey == k }) { return v }
        return vs[0]
    }
    func episodes(season: Int?) -> [LibraryFile] {
        pickedVersion(season: season) ?? sortEps(files.filter { $0.season == season })
    }
}

struct SeasonVersionSheet: View {
    let item: LibraryItem
    let season: Int?
    @EnvironmentObject var sources: SourceStore
    @ObservedObject private var store = SeasonVersions.shared
    @Environment(\.dismiss) private var dismiss
    @State private var contentH605: CGFloat = 0   // 605 版本卡自然高(量内层, 不量外层防自锁)

    var body: some View {
        let vs = item.versions(season: season)
        let cur = item.pickedVersion(season: season)?.first?.versionKey
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(vs, id: \.first!.versionKey) { v in
                        let f = v[0]
                        Button {
                            store.pick(item.id, season, f.versionKey)
                            dismiss()
                        } label: {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 10) {
                                    row("文件源", sources.source(f.sourceId)?.name ?? "未知")
                                    row("文件夹", f.versionFolder)
                                    row("文件", f.file.name + (v.count > 1 ? " 等 \(v.count) 个文件" : ""))
                                    row("已匹配集数", "\(Set(v.compactMap(\.episode)).count)")
                                }
                                Spacer(minLength: 8)
                                Image(systemName: f.versionKey == cur ? "largecircle.fill.circle" : "circle")
                                    .font(.system(size: 20)).foregroundStyle(.white)   // 942 选中白勾不用系统蓝
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white.opacity(f.versionKey == cur ? 0.14 : 0.075)))
                            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(f.versionKey == cur ? 0.5 : 0.10), lineWidth: 0.7))   // 942 玻璃分组卡取代系统灰卡
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
                // 605 量 ScrollView 内层 VStack 自然高(含16边距, 路径换行也算准)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentH605 = $0 }
            }
            .videoSheet942(poster: Device.isPad ? (item.backdrop ?? item.poster) : (item.poster ?? item.backdrop))   // 942 海报底取代系统 grouped 灰
            .navigationTitle("选择第 \(season ?? 1) 季的版本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("关闭") } }
        }
        // 605 1个版本约306贴合不再临界空(内层高+导航栏44+底部20, 封顶屏高/3), 多版本先1/3上拉 large;
        // 未量到先屏高/3, 量到后系统动画收紧
        .sheetSize623(.fixed)   // 623 含导航栈/列表归fixed
    }

    private var detentH605: CGFloat {
        let cap = Device.windowSize.height / 3
        return contentH605 > 0 ? min(contentH605 + 44 + 20, cap) : cap
    }

    private func row(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(k).font(.system(size: 12)).foregroundStyle(.secondary)
            Text(v).font(.system(size: 15)).foregroundStyle(.primary).multilineTextAlignment(.leading)
        }
    }
}
