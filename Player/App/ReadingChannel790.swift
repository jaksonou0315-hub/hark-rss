import SwiftUI
import UIKit

// 1.23.790 阅读频道：电子书 / 漫画共用一个入口，顶部胶囊切换（照预览图）。
// 只共用入口和顶部切换：两边页面、书架、收藏、搜索、阅读器、数据全分开，不合并。
// 两频道原样挂载（YUEEbookChannel / MYZComicChannel 一行功能不动），
// 首次切到才挂载、之后保活，切回来各自导航栈/滚动位置不丢。
// 底栏搜索按当前态：电子书态走电子书内搜索（752），漫画态走漫画内搜索（790 新增，只搜漫画）。

enum ReadingMode790: String {
    case ebook, comic
}

/// 两边主页是否在根页：胶囊只在当前态主页显示，推入子页（书架/详情/我的等）自动藏，
/// 不压子页顶部中间标题。由两边根页 onAppear/onDisappear 写（YUELibraryView / MYZRootView）。
@MainActor
final class ReadingRoot790: ObservableObject {
    static let shared = ReadingRoot790()
    @Published var ebookAtRoot = false
    @Published var comicAtRoot = false
}

struct ReadingChannel790: View {
    @State private var mode: ReadingMode790
    @State private var visitedEbook: Bool
    @State private var visitedComic: Bool
    @ObservedObject private var root790 = ReadingRoot790.shared
    @Environment(\.horizontalSizeClass) private var hSize791
    @State private var firstFrame791 = true   // 791 首次胶囊不闪：根页 onAppear 前先显，落定后按真实根状态
    @AppStorage("reading.mode790") private var savedMode790 = ReadingMode790.ebook.rawValue

    init(initial: ReadingMode790) {
        _mode = State(initialValue: initial)
        _visitedEbook = State(initialValue: initial == .ebook)
        _visitedComic = State(initialValue: initial == .comic)
    }

    private var capsuleVisible: Bool {
        if firstFrame791 { return true }   // 791 入口必在当前态主页，先显免 onAppear 后淡入闪一下
        return mode == .ebook ? root790.ebookAtRoot : root790.comicAtRoot
    }

    var body: some View {
        ZStack {
            Group {
                if visitedEbook {
                    YUEEbookChannel()
                        .opacity(mode == .ebook ? 1 : 0)
                        .allowsHitTesting(mode == .ebook)
                        .accessibilityHidden(mode != .ebook)
                }
                if visitedComic {
                    MYZComicChannel()
                        .opacity(mode == .comic ? 1 : 0)
                        .allowsHitTesting(mode == .comic)
                        .accessibilityHidden(mode != .comic)
                }
            }
            // 795 iPad 胶囊不遮内容：regular 宽时主页顶部预留 56 条给胶囊，
            // 内容整体下移（原顶54悬浮压详情栏一条）；推子页胶囊藏、预留同步收回。
            // 手机胶囊照旧顶8悬浮在主页顶部，不预留、不改设计。
            .padding(.top, hSize791 == .regular && capsuleVisible ? 56 : 0)
        }
        .overlay(alignment: .top) {
            if capsuleVisible {
                capsule790
                    // 电子书态 iPad 右移半个侧栏宽（约160）居中于详情栏，不压侧栏分界
                    .padding(.top, 8)
                    .offset(x: hSize791 == .regular && mode == .ebook ? 160 : 0)
                    .transition(.opacity)
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(0.4))
            firstFrame791 = false
        }
        // 795 首帧 0.4s 内推入子页（根标记落 false）立即结束首帧无条件显示，
        // 胶囊只在主页出现，不悬在子页上等 0.4s 到期
        .onChange(of: root790.ebookAtRoot) { _, atRoot in if !atRoot { firstFrame791 = false } }
        .onChange(of: root790.comicAtRoot) { _, atRoot in if !atRoot { firstFrame791 = false } }
        .animation(.easeInOut(duration: 0.2), value: capsuleVisible)
        .animation(.easeInOut(duration: 0.2), value: mode)
        .dynamicTypeSize(.large)   // 字号锁定，不跟系统文字大小变
        .onAppear { savedMode790 = mode.rawValue }
    }

    // 预览图胶囊：宽 196、高 40，选中深棕底白字，未选白半透明底深字
    private var capsule790: some View {
        HStack(spacing: 0) {
            segment790(.ebook, title: "电子书")
            segment790(.comic, title: "漫画")
        }
        .frame(width: 190, height: 34)
        .padding(3)   // 总尺寸 196×40 照预览
        .background(Color.white.opacity(0.72), in: Capsule())
        .shadow(color: Color.black.opacity(0.10), radius: 10, y: 3)
    }

    private func segment790(_ m: ReadingMode790, title: String) -> some View {
        Button {
            guard mode != m else { return }
            // 791 切态收键盘：隐藏态（opacity 0）搜索框的键盘不会自己收，切换前先 resign
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            // 791 首次切到对面先置根标记：对面主页挂载 onAppear 前胶囊不消失再闪回；
            // 已访问过的保活栈按其真实根状态（子页不显）不预置
            if m == .ebook {
                if !visitedEbook { ReadingRoot790.shared.ebookAtRoot = true }
                visitedEbook = true
            } else {
                if !visitedComic { ReadingRoot790.shared.comicAtRoot = true }
                visitedComic = true
            }
            mode = m
            savedMode790 = m.rawValue
        } label: {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(mode == m ? Color.white
                                            : Color(red: 0.23, green: 0.16, blue: 0.11))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if mode == m {
                        Capsule().fill(Color(red: 0.23, green: 0.16, blue: 0.11))   // #3B2A1C 深棕
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(mode == m ? [.isSelected] : [])
    }
}

// MARK: - 漫画内搜索（790：底栏搜索按当前态，漫画态只搜漫画，不进全局搜索）

struct ComicSearch790: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var focused: Bool

    private var results: [Book] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let base = library.books
        guard !q.isEmpty else { return base }
        // 795 与电子书搜索同折叠口径（YUEZhFold 简繁/全半角/标点空格不敏感），
        // 繁体漫画名搜简体能中；只改匹配，不改显示文字
        return base.filter { YUEZhFold.contains([$0.title, $0.author ?? ""], query: q) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    searchField790
                    if results.isEmpty {
                        Text(query.isEmpty ? "书架里还没有漫画" : "没有找到「\(query)」")
                            .font(.system(size: 15))
                            .foregroundStyle(Ink.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 60)
                    } else {
                        Text(query.isEmpty ? "全部漫画 · \(results.count)" : "找到 \(results.count) 部")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Ink.ink)
                        // 791 iPad 不三列撑满（封面过大）：自适应列封顶 150，手机仍约三列
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 150), spacing: 16, alignment: .top)],
                                  alignment: .leading, spacing: 20) {
                            ForEach(results) { b in
                                NavigationLink { BookDetailView(bookID: b.id) } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Cover(book: b, radius: 12)
                                        Text(b.title)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(Ink.ink)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        if let a = b.author, !a.isEmpty {
                                            Text(a)
                                                .font(.system(size: 12))
                                                .foregroundStyle(Ink.muted)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 64)
                .padding(.bottom, 40)
            }
            .background(MangaPaperBackground())
            .overlay(alignment: .top) {
                HStack {
                    // 791 顶钮规格与漫画各页统一：MangaTopCircle580（40白圆/1.2描边/硬影）+顶距6左16
                    Button { dismiss() } label: {
                        MangaTopCircle580 { MangaTopBack580() }
                    }
                    .buttonStyle(.plain)
                    .hit44(2)
                    .accessibilityLabel("返回")
                    Spacer()
                    Text("搜索漫画")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Ink.ink)
                    Spacer()
                    Color.clear.frame(width: 40, height: 40)
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
            }
            .toolbar(.hidden, for: .navigationBar)
            // 791 详情作者死钮修：本搜索是独立 NavigationStack，原没注册作者/书籍
            // value 路由，详情页作者行（MYZPersonRoute）点了无响应；栈根单份注册同漫画主页
            .navigationDestination(for: MYZPersonRoute.self) { r in MYZPersonView(name: r.name) }
            .navigationDestination(for: MYZBookRoute.self) { r in BookDetailView(bookID: r.id) }
        }
        .preferredColorScheme(.light)
        .dynamicTypeSize(.large)   // 字号锁定
        .task {
            try? await Task.sleep(for: .seconds(0.35))
            focused = true
        }
    }

    private var searchField790: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Ink.muted)
            TextField("搜索漫画名 / 作者", text: $query)
                .font(.system(size: 15))
                .foregroundStyle(Ink.ink)
                .focused($focused)
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Ink.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(Color.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
