import SwiftUI

// 1.23.101：长按里的「移到分类」改成一项，点了弹出独立面板选分类。
// 1.23.183：多选「移到分类」和详情页 ⋯ 也统一用这个面板（用户 2026-12-11：面板更稳定不乱跳）。
struct CategoryPick: Identifiable {
    struct Extra { let name: String; let icon: String; let run: () -> Void }
    let id = UUID()
    let ids: [String]
    var current: Groupings.Category? = nil
    var autoName: String? = nil          // 有手动分类时显示「恢复自动分类（X）」
    var showRestore = false
    var extras: [(String, [Extra])] = []   // BL / 厂牌子分类
    var onPick: ((Groupings.Category?) -> Void)? = nil
}

@MainActor
final class CategoryPicker: ObservableObject {
    static let shared = CategoryPicker()
    @Published var pick: CategoryPick?
    /// 单部影片（长按 / 详情页 ⋯）
    var item: LibraryItem? {
        get { nil }
        set {
            guard let it = newValue else { pick = nil; return }
            let manual = Groupings.categoryOverride(it.id) != nil
            pick = CategoryPick(ids: [it.id], current: Groupings.category(it),
                                autoName: Groupings.autoCategory(it).name, showRestore: manual)
        }
    }
}

struct CategorySheet: View {
    let pick: CategoryPick
    @Environment(\.dismiss) private var dismiss
    private let cols = [GridItem(.adaptive(minimum: 96), spacing: 10)]

    private func choose(_ c: Groupings.Category?) {
        if let f = pick.onPick { f(c) }
        else if pick.ids.count == 1 { Groupings.setCategory(pick.ids[0], c) }
        else { Groupings.setCategory(pick.ids, c) }
        dismiss()
    }

    private func tile(_ name: String, _ icon: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: on ? "checkmark.circle.fill" : icon).font(.title3)
                Text(name).font(.footnote).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity).frame(height: 64)
            .foregroundStyle(on ? Color.accentColor : .white)
            .background(Color.white.opacity(on ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain)
    }

    var body: some View {
        let cur = pick.current
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(pick.extras.enumerated()), id: \.offset) { _, g in
                        Text(g.0).font(.headline).foregroundStyle(.secondary)
                        LazyVGrid(columns: cols, spacing: 10) {
                            ForEach(Array(g.1.enumerated()), id: \.offset) { _, e in
                                tile(e.name, e.icon, on: false) { e.run(); dismiss() }
                            }
                        }
                    }
                    ForEach(Array(CategoryMenuItems.groups.enumerated()), id: \.offset) { _, g in
                        Text(g.0).font(.headline).foregroundStyle(.secondary)
                        LazyVGrid(columns: cols, spacing: 10) {
                            ForEach(g.1, id: \.self) { c in
                                tile(c.name, c.icon, on: c == cur) { choose(c) }
                            }
                        }
                    }
                    if pick.showRestore {
                        Button { choose(nil) } label: {
                            Label("恢复自动分类" + (pick.autoName.map { "（\($0)）" } ?? ""), systemImage: "arrow.uturn.backward")
                                .frame(maxWidth: .infinity).frame(height: 46)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain)
                    }
                }.padding(20)
            }
            .navigationTitle(pick.ids.count > 1 ? "移到分类（\(pick.ids.count) 部）"
                             : "移到分类" + (cur.map { "（当前：\($0.name)）" } ?? ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .onAppear { MenuGate.reset() }   // 1.23.179
        }
        .sheetSize623(.fixed)   // 623 固定62%可上拉large
        // 849 白字格钉深底：原无呈现底/不钉深色，从白页呈现时白字压浅玻璃
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .presentationBackground { NeutralNavyBackdrop() }
    }
}
