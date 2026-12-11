import SwiftUI

// 1.23.101：长按里的「移到分类」改成一项，点了弹出独立面板选分类。
// 长菜单（20 多项）在片库刷新时会跳动，面板不受影响（用户 2026-12-09「长按移动选项又开始乱跳」）。
@MainActor
final class CategoryPicker: ObservableObject {
    static let shared = CategoryPicker()
    @Published var item: LibraryItem?
}

struct CategorySheet: View {
    let item: LibraryItem
    @Environment(\.dismiss) private var dismiss
    private let cols = [GridItem(.adaptive(minimum: 96), spacing: 10)]
    var body: some View {
        let cur = Groupings.category(item)
        let manual = Groupings.categoryOverride(item.id) != nil
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(CategoryMenuItems.groups.enumerated()), id: \.offset) { _, g in
                        Text(g.0).font(.headline).foregroundStyle(.secondary)
                        LazyVGrid(columns: cols, spacing: 10) {
                            ForEach(g.1, id: \.self) { c in
                                Button { Groupings.setCategory(item.id, c); dismiss() } label: {
                                    VStack(spacing: 6) {
                                        Image(systemName: c == cur ? "checkmark.circle.fill" : c.icon).font(.title3)
                                        Text(c.name).font(.footnote).lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity).frame(height: 64)
                                    .foregroundStyle(c == cur ? Color.accentColor : .white)
                                    .background(Color.white.opacity(c == cur ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 12))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    if manual {
                        Button { Groupings.setCategory(item.id, nil); dismiss() } label: {
                            Label("恢复自动分类（\(Groupings.autoCategory(item).name)）", systemImage: "arrow.uturn.backward")
                                .frame(maxWidth: .infinity).frame(height: 46)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain)
                    }
                }.padding(20)
            }
            .navigationTitle("移到分类（当前：\(cur.name)）").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .onAppear { MenuGate.reset() }   // 1.23.179
        }
        .presentationDetents([.medium, .large])
    }
}
