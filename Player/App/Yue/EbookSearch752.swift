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
    @State private var didAutoFocus937 = false   // 937 只首次进页自动弹键盘，详情返回不重弹
    @Namespace private var zoomNS   // 作者页封面 zoom 转场（本栈自己的 Namespace）

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var results: [YUEBook] {
        guard !trimmed.isEmpty else { return [] }
        // 简繁/全半角/标点空格折叠，同书库搜索口径（YUEZhFold），繁体书名搜简体能中
        return library.books.filter { YUEZhFold.contains([$0.title, $0.author], query: trimmed) }
    }

    /// 937 iPad 结果列宽：原恒 3 列 92 宽靠左，iPad 640 容器右半空置；
    /// 宽容器加列（≥560 五列、≥460 四列，同书架 791 口径），手机 92×128 不变
    private var columnCount937: Int {
        let win = Device.windowSize.width
        let container = min(win > 0 ? win : UIScreen.main.bounds.width, 640)
        if container >= 560 { return 5 }
        if container >= 460 { return 4 }
        return 3
    }
    private var coverSize937: CGSize {
        if columnCount937 == 3 { return CGSize(width: S750(92), height: S750(128)) }
        let win = Device.windowSize.width
        let container = min(win > 0 ? win : UIScreen.main.bounds.width, 640)
        let n = CGFloat(columnCount937)
        let w = max(0, (container - S750(28) * 2 - S750(29) * (n - 1)) / n)
        return CGSize(width: w, height: w * 128 / 92)
    }
    private var columns: [GridItem] {
        Array(repeating: GridItem(.fixed(coverSize937.width), spacing: S750(29), alignment: .top),
              count: columnCount937)
    }

    var body: some View {
        NavigationStack(path: $path752) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    hero
                    content.padding(.top, S750(12))
                }
                // 798 底部留白改 studyChrome contentMargins 110（原 contentBottomInset
                // =S750(110)：390 宽等值、440 宽约 -14）
                .frame(maxWidth: 640, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(EbookInk750.bg.ignoresSafeArea())
            .ignoresSafeArea(edges: .top)
            // 798 套 StudyChrome 只取 contentMargins 110 + 隐藏导航栏 + 字号锁定：
            // 518 搜索页口径无顶返回钮（现状 791 overlay 返回钮与口径冲突，本批移除，
            // 退出只走左缘右滑 searchSwipeBack518），故 onBack nil、不显菜单，
            // 顶栏为空不渲染按钮。推入详情/作者后走其自带返回。
            .studyChrome(onBack: nil, showsMenu: false)
            .navigationDestination(for: YUEBook.self) { EbookDetailView751(book: $0, onRead: { reading = $0 }) }
            // 作者页点书推 YUEBookRoute，本栈必须注册，否则搜索→详情→作者→点书无响应
            .navigationDestination(for: YUEBookRoute.self) { r in
                EbookDetailView751(book: r.book, onRead: { reading = $0 }).readingZoomDestination(r.src)
            }
            .navigationDestination(for: YUEAuthorRoute.self) { YUEAuthorView(name: $0.name) }
        }
        .environment(\.detailZoomNS, zoomNS)
        // 搜索页左缘右滑退出（同 518 搜索口径）；已推详情/作者时不触发，交给系统返回
        .searchSwipeBackCover813(enabled: { path752.isEmpty }) { dismiss() }   // 813 整页跟手滑出
        // 818 VoiceOver 出口：518 口径视觉不加返回钮，原只有左缘右滑 VO 用户无出口；
        // escape（双指搓）与搜索框上的「关闭搜索」自定义动作同走 dismiss，推入详情时不误关整页
        .accessibilityAction(.escape) { if path752.isEmpty { dismiss() } }
        .tapBlankDismissKeyboard801()   // 801 点空白收键盘
        .preferredColorScheme(.light)
        .dynamicTypeSize(.large)
        .fullScreenCover(item: $reading) { YUEBookReader(book: $0).environmentObject(stats).dynamicTypeSize(.large) }
        .onAppear {
            // 937 返回自动弹键盘修：onAppear 在详情/作者 pop 回来时也触发，
            // 原每次都重弹键盘盖住结果；只首次进页弹，已推子页也不弹
            guard !didAutoFocus937 else { return }
            didAutoFocus937 = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                if path752.isEmpty { focused = true }
            }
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

                // 798 标题换 StudyHeaderTitle 左对齐（现状左对齐，文案/副题不变）：
                // 26 粗体 ink + 副题 14（原衬线 S750(24)/S750(13)），左缘 20
                // （原返回钮占位后约 72）。hero 贴物理顶，titleInset 76 以安全区顶
                // 为原点外加安全区高补齐（同首页/书架 798 口径），标题顶=安全区+76、
                // 底≈安全区+130；搜索框 S750(196) 位置不变，440 屏顶 221 与标题底
                // 约 189 间距约 32 不遮挡（390 屏约 19）
                StudyHeaderTitle(title: "搜索", subtitle: "在书架里找书")
                    .padding(.top, ReaderTop.top791 - 6)
                    .frame(width: w, alignment: .topLeading)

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
                      prompt: Text("搜索书名或作者").foregroundStyle(EbookInk750.tertiary)).tint(.textSelection833)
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
                .hit44(11)   // 818 清除钮约 20pt 命中区扩至约 44（视觉不变）
                .accessibilityLabel("清除")
            }
        }
        .padding(.horizontal, S750(22))
        .frame(height: HeroMetrics750.shelfHeight)
        .card750(radius: S750(20))
        .accessibilityAction(named: "关闭搜索") { if path752.isEmpty { dismiss() } }   // 818 VO 自定义动作出口（转子「操作」里）
    }

    // MARK: 内容
    @ViewBuilder
    private var content: some View {
        if trimmed.isEmpty {
            // 937 只有示例书时「共 0 本书」像空库：示例书可搜，明说
            hint(icon: "books.vertical", title: "输入书名或作者",
                 subtitle: library.shelfBookCount == 0 && !library.books.isEmpty
                     ? "书架里只有示例书，可搜示例书名试试"
                     : "共 \(library.shelfBookCount) 本书")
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
                    .frame(width: coverSize937.width, height: coverSize937.height)
                    .shadow(color: EbookInk750.shadow, radius: S750(6), y: S750(3))
            } else {
                BookCover750(book: b, size: coverSize937)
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
        .frame(width: coverSize937.width, alignment: .leading)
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

}
