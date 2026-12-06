import SwiftUI

// MARK: - 1.23.41 品牌入口（用户 2026-12-06 13:30 确认的设计）
// 首页「最近更新」下面一排可横滑的品牌 logo；点进去是品牌专属页：
// 导航栏标题位置是品牌 logo（1.23.42），下面 8 张大海报轮播（该品牌最近添加），再下面「电影」「动画电影」「动画」「电视剧」四排，空的不显示。

/// 首页那排 logo 里的一张卡片
struct BrandLogoCard: View {
    let studio: Groupings.Studio
    var body: some View {
        ZStack {
            LinearGradient(colors: [studio.tint, studio.tint.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(studio.logo).resizable().scaledToFit()
                .padding(.horizontal, 16).padding(.vertical, 14)
        }
        .frame(width: 136, height: 76)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// 品牌专属页
struct BrandPageView: View {
    let studio: Groupings.Studio
    @EnvironmentObject var library: LibraryStore
    @State private var hero: [LibraryItem] = []
    @State private var groups: [BrandGroup] = []
    @State private var pending = false

    struct BrandGroup: Identifiable {
        var id: String { sub.rawValue }
        var sub: Groupings.DisneySub
        var items: [LibraryItem]
    }

    var body: some View {
        ZStack(alignment: .top) {
            HomeStyle.bg.ignoresSafeArea()
            LinearGradient(colors: [studio.tint, studio.tint.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 560)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    if !hero.isEmpty {
                        HeroCarousel(items: hero)          // 和首页一样顶到最上面
                    } else {
                        Color.clear.frame(height: 100)
                    }
                    ForEach(groups) { g in row(g) }
                    if groups.isEmpty {
                        Text("这个品牌还没有内容").font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).padding(.top, 60)
                    }
                }
                .padding(.bottom, 120)
            }
            .scrollIndicators(.hidden)
            .ignoresSafeArea(edges: .top)
        }
        .navigationBarTitleDisplayMode(.inline)
        // 1.23.42：logo 放在导航栏标题位置（和「短剧漫剧」标题同一行，用户 13:46 截图）
        .toolbar {
            ToolbarItem(placement: .principal) {
                Image(studio.logo).resizable().scaledToFit()
                    .frame(maxWidth: 150, maxHeight: 30)
                    .shadow(color: .black.opacity(0.35), radius: 4)
                    .accessibilityLabel(studio.name)
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .onAppear { rebuild() }
        .onReceive(library.$items.debounce(for: .seconds(1.5), scheduler: RunLoop.main)) { _ in rebuild() }
        .onReceive(NotificationCenter.default.publisher(for: .categoryChanged)) { _ in rebuild() }
        .onReceive(NotificationCenter.default.publisher(for: .menuGateFlush)) { _ in
            if pending { pending = false; rebuild() }
        }
    }

    private func row(_ g: BrandGroup) -> some View {
        let title = g.sub.name
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.title3.bold())
                Spacer()
                NavigationLink(value: ShelfRoute.items("\(studio.name) · \(title)", g.items.map(\.id))) {
                    HStack(spacing: 3) { Text("全部 · \(g.items.count)"); Image(systemName: "chevron.right") }
                        .font(.subheadline).foregroundStyle(.white.opacity(0.75))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(g.items.prefix(30)) { it in
                        NavigationLink(value: it) { PosterTile(item: it) }.buttonStyle(.plain).categoryMenu(it)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    /// 长按菜单开着时不重排（MenuGate），关了再补
    private func rebuild() {
        if MenuGate.busy { pending = true; return }
        let st = studio
        let xs = library.items.filter { Groupings.category($0) == st.category }.sorted { $0.added > $1.added }
        let withArt = xs.filter { $0.poster != nil || $0.backdrop != nil }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            hero = Array((withArt.isEmpty ? xs : withArt).prefix(8))
            groups = st.subs.compactMap { c in
                let g = xs.filter { Groupings.studioSub($0, st) == c }
                return g.isEmpty ? nil : BrandGroup(sub: c, items: g)
            }
        }
    }
}
