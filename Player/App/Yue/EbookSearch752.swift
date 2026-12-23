import SwiftUI

// 771 搜索颜色对齐769色板（EbookInk750改等值：底#F6EDE0/卡#FBF4E9/主字#3B2A20/副字#8A7663/棕#9A6A45/格#F3E7D7）。
// 1.23.757 电子书搜索页按用户 EbookSearchView 代码整换 752 样式（和首页/书架统一）：
// 头图复用 ebook_hero（BgImages467.ebookHero750）上移44、230起渐变、标题奶油光晕，
// 标题行（返回+搜索/在书架里找书）、196位置搜索框高72、288位置分区标题、
// 三列92×128书格（列距29、边距28、行距22）；依赖750 EbookInk750/EbookSize750/
// EbookText750/HeroMetrics750/S750/card750/BookCover750不重复定义；
// 不含底栏（频道底栏搜索打开的fullScreenCover内无底栏）、字号锁定dynamicTypeSize(.large)、
// 390等比缩放。只搜电子书书名和作者（本地，简繁/全半角/标点空格折叠 YUEZhFold），
// 不退出频道、不进全局搜索，其他分类不出现；无搜索历史/热门/网络搜索。
// 进页面自动弹键盘，空关键词显提示，无结果显“没有找到”，点书进751详情。
struct EbookSearch752: View {
    @EnvironmentObject var library: YUELibrary
    @EnvironmentObject var stats: YUEReadingStats
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var reading: YUEBook?
    @State private var path752 = NavigationPath()   // 右滑退出只在搜索根页生效，推了详情/作者走系统返回
    @FocusState private var focused: Bool
    @Namespace private var zoomNS   // 作者页封面 zoom 转场（本栈自己的 Namespace）

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var results: [YUEBook] {
        guard !trimmed.isEmpty else { return [] }
        // 简繁/全半角/标点空格折叠，同书库搜索口径（YUEZhFold），繁体书名搜简体能中
        return library.books.filter { YUEZhFold.contains([$0.title, $0.author], query: trimmed) }
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.fixed(S750(92)), spacing: S750(29), alignment: .top), count: 3)
    }

    var body: some View {
        NavigationStack(path: $path752) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    hero
                    content.padding(.top, S750(12))
                }
                .padding(.bottom, EbookSize750.contentBottomInset)
                .frame(maxWidth: 640, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(EbookInk750.bg.ignoresSafeArea())
            .ignoresSafeArea(edges: .top)
            .toolbar(.hidden, for: .navigationBar)
            .overlay(alignment: .topLeading) {
                // 返回钮固定不随内容滚（标题/搜索框仍在 hero 里随滚，初始位置不变）
                if path752.isEmpty {
                    circleButton("chevron.left") { dismiss() }
                        .accessibilityLabel("返回")
                        .padding(.leading, S750(16))
                        .padding(.top, S750(64))
                }
            }
            .navigationDestination(for: YUEBook.self) { EbookDetailView751(book: $0, onRead: { reading = $0 }) }
            // 作者页点书推 YUEBookRoute，本栈必须注册，否则搜索→详情→作者→点书无响应
            .navigationDestination(for: YUEBookRoute.self) { r in
                EbookDetailView751(book: r.book, onRead: { reading = $0 }).readingZoomDestination(r.src)
            }
            .navigationDestination(for: YUEAuthorRoute.self) { YUEAuthorView(name: $0.name) }
        }
        .environment(\.detailZoomNS, zoomNS)
        // 搜索页左缘右滑退出（同 518 搜索口径）；已推详情/作者时不触发，交给系统返回
        .searchSwipeBack518 { if path752.isEmpty { dismiss() } }
        .preferredColorScheme(.light)
        .dynamicTypeSize(.large)
        .fullScreenCover(item: $reading) { YUEBookReader(book: $0).environmentObject(stats).dynamicTypeSize(.large) }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { focused = true }
        }
    }

    // MARK: 头部：和书架同一套位置
    private var hero: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .topLeading) {
                Group {
                    if let img = BgImages467.ebookHero750 {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        EbookInk750.tile
                    }
                }
                .frame(width: w, height: w * HeroMetrics750.imageAspect, alignment: .top)
                .clipped()
                .offset(y: -HeroMetrics750.imageShift)
                .overlay(alignment: .top) {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: HeroMetrics750.fadeStart)
                        LinearGradient(colors: [EbookInk750.bg.opacity(0), EbookInk750.bg],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: HeroMetrics750.fadeLength)
                        EbookInk750.bg
                    }
                }
                .overlay(alignment: .topLeading) {
                    LinearGradient(colors: [EbookInk750.bg.opacity(0.7), EbookInk750.bg.opacity(0)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: S750(300), height: S750(120))
                        .blur(radius: S750(10))
                        .offset(y: S750(60))
                }

                // 标题行（和书架一样，右边不放按钮）
                HStack(alignment: .center, spacing: S750(12)) {
                    Color.clear.frame(width: S750(40), height: S750(40))   // 返回钮在固定层，占位保标题位置
                    VStack(alignment: .leading, spacing: S750(4)) {
                        Text("搜索")
                            .font(.system(size: S750(24), weight: .bold, design: .serif))
                            .foregroundStyle(EbookInk750.primary)
                        Text("在书架里找书")
                            .font(.system(size: S750(13)))
                            .foregroundStyle(EbookInk750.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, S750(16))
                .padding(.top, S750(64))
                .frame(width: w)

                // 搜索框：在书架数字卡的位置，同宽同高同圆角
                searchField
                    .padding(.horizontal, EbookSize750.margin)
                    .offset(y: HeroMetrics750.shelfTop)

                // 分区标题：在“我的书籍”的位置
                HStack(alignment: .firstTextBaseline) {
                    Text("搜索结果")
                        .font(EbookText750.section)
                        .foregroundStyle(EbookInk750.primary)
                    Spacer()
                    if !trimmed.isEmpty {
                        Text("\(results.count) 本")
                            .font(.system(size: S750(14)))
                            .foregroundStyle(EbookInk750.tertiary)
                    }
                }
                .padding(.horizontal, EbookSize750.margin)
                .offset(y: S750(288))
            }
            .frame(width: w, alignment: .topLeading)
        }
        .frame(height: S750(316))
    }

    private var searchField: some View {
        HStack(spacing: S750(12)) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: S750(20), weight: .medium))
                .foregroundStyle(EbookInk750.accent)
                .frame(width: S750(28))
            TextField("", text: $query,
                      prompt: Text("搜索书名或作者").foregroundStyle(EbookInk750.tertiary))
                .font(.system(size: S750(16)))
                .foregroundStyle(EbookInk750.primary)
                .tint(EbookInk750.accent)
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: S750(18)))
                        .foregroundStyle(EbookInk750.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除")
            }
        }
        .padding(.horizontal, S750(22))
        .frame(height: HeroMetrics750.shelfHeight)
        .card750(radius: S750(20))
    }

    // MARK: 内容
    @ViewBuilder
    private var content: some View {
        if trimmed.isEmpty {
            hint(icon: "books.vertical", title: "输入书名或作者", subtitle: "共 \(library.shelfBookCount) 本书")
        } else if results.isEmpty {
            hint(icon: "magnifyingglass", title: "没有找到“\(trimmed)”", subtitle: "换个书名或作者试试")
        } else {
            LazyVGrid(columns: columns, alignment: .leading, spacing: S750(22)) {
                ForEach(results) { b in
                    NavigationLink(value: b) { shelfItem(b) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(b.title)
                }
            }
            .padding(.horizontal, S750(28))
        }
    }

    // 书格同书架 ShelfItem：封面92×128、书名14、已读%/未读12，无封面奶油底+书名
    private func shelfItem(_ b: YUEBook) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if b.coverFile == nil {
                RoundedRectangle(cornerRadius: EbookSize750.coverRadius, style: .continuous)
                    .fill(LinearGradient(colors: [EbookInk750.card, EbookInk750.tile],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(
                        Text(b.title)
                            .font(.system(size: S750(15), weight: .semibold, design: .serif))
                            .foregroundStyle(EbookInk750.secondary)
                            .multilineTextAlignment(.center)
                            .padding(S750(10))
                    )
                    .overlay(RoundedRectangle(cornerRadius: EbookSize750.coverRadius, style: .continuous)
                        .strokeBorder(EbookInk750.border, lineWidth: 1))
                    .frame(width: S750(92), height: S750(128))
                    .shadow(color: EbookInk750.shadow, radius: S750(6), y: S750(3))
            } else {
                BookCover750(book: b, size: CGSize(width: S750(92), height: S750(128)))
            }
            Text(b.title)
                .font(.system(size: S750(14), weight: .semibold))
                .foregroundStyle(EbookInk750.primary)
                .lineLimit(1)
                .padding(.top, S750(8))
            Text(statusText(b))
                .font(.system(size: S750(12)))
                .foregroundStyle(EbookInk750.secondary)
                .lineLimit(1)
                .padding(.top, S750(2))
        }
        .frame(width: S750(92), alignment: .leading)
        .contentShape(Rectangle())
    }

    private func statusText(_ b: YUEBook) -> String {
        let p = Int((library.percent(of: b) * 100).rounded())
        return p > 0 ? "已读 \(p)%" : "未读"
    }

    private func hint(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: S750(10)) {
            Image(systemName: icon)
                .font(.system(size: S750(34), weight: .light))
                .foregroundStyle(EbookInk750.accent.opacity(0.7))
            Text(title)
                .font(.system(size: S750(16), weight: .semibold))
                .foregroundStyle(EbookInk750.primary)
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(EbookText750.meta)
                .foregroundStyle(EbookInk750.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, S750(60))
    }

    private func circleButton(_ systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: S750(16), weight: .semibold))
                .foregroundStyle(EbookInk750.primary)
                .frame(width: S750(40), height: S750(40))
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.6), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

}
