// 1.23.424 联网查找照定版图：奶油暖底液态玻璃 2.0，返回/联网查找，点一行应用简介出版社，结果玻璃卡。
// 1.23.423 照定版图：奶油暖底液态玻璃 2.0，封面 2:3 盖略大透明玻璃框（玻璃在封面之下），
// 相册/联网/网页查找三段玻璃胶囊，书名/作者/出版社/简介玻璃卡（图标+字数+清除），取消/完成玻璃胶囊。字段与功能不变。
// 封面与简介（2026-12-13）：编辑书籍信息 —— 书名、作者、出版社、简介；相册换封面 / 恢复默认 / 联网查找
// 1.23.257：界面照录屏重做（白底、无卡片/Form）。尺寸全部固定（录屏 1020px 宽屏幕 ÷ 2.595 ≈ pt）：
// 顶栏 60（文字中线 35）· 封面 136×198 · 胶囊 44 高（1.23.258 统一，原 113/98×50）· 标签 14pt 高 20 · 输入框 347×50 圆角 12 · 简介框 172 高 ·
// 「联网查找」面板顶边固定在页顶下 347pt，从底部升起盖住下半页，不推动下层。
// 键盘：整页 ignoresSafeArea(.keyboard)，聚焦时不自动滚动（ScrollLock 把非手势滚动复位），只在键盘出现时给底部留出可手动滚动的余量。
import SwiftUI
import PhotosUI

@MainActor
struct YUEEditBookInfoView: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.dismiss) private var dismiss
    let book: YUEBook

    @State private var title: String
    @State private var author: String
    @State private var publisher: String
    @State private var summary: String
    @State private var coverChange: CoverChange = .unchanged
    @State private var photoItem: PhotosPickerItem?

    @State private var candidates: [YUEMetadataCandidate] = []
    @State private var searching = false
    @State private var searched = false
    @State private var applyingID: UUID?
    @State private var saving = false
    @State private var message: String?

    @State private var showOnline = false
    @State private var showWebLookup = false   // 1.23.264 网页查找
    @FocusState private var focus: Field?
    enum Field: Hashable { case title, author, publisher, summary }

    // 滚动锁：聚焦输入/键盘弹出时页面不被系统自动滚动
    @State private var scrollPos = ScrollPosition(edge: .top)
    @State private var lockedY: CGFloat = 0
    @State private var userScrolling = false
    @State private var keyboardHeight: CGFloat = 0

    /// 封面的待保存改动（点「保存」才写文件）
    enum CoverChange {
        case unchanged
        case image(Data)          // 相册或联网候选的图片
        case restoreDefault       // EPUB/PDF 回到导入时的 cover.jpg；TXT 回到纯色封面
    }

    init(book: YUEBook) {
        self.book = book
        _title = State(initialValue: book.title)
        _author = State(initialValue: book.author)
        _publisher = State(initialValue: book.publisher ?? "")
        _summary = State(initialValue: book.summary ?? "")
    }

    // MARK: 固定尺寸与配色（录屏取值）

    private enum M {
        static let side: CGFloat = 23            // 左右边距
        static let barHeight: CGFloat = 52   // 1.23.460 收一档       // 顶栏 / 面板头
        static let coverW: CGFloat = 118
        static let coverH: CGFloat = 177
        static let coverTop: CGFloat = 14        // 顶栏下 → 封面
        static let buttonsTop: CGFloat = 15      // 封面下 → 胶囊
        static let buttonH: CGFloat = YUECapsuleMetrics.height   // 1.23.258 统一胶囊 44（原 50，宽 113/98 改为随文字 + 左右 22）
        static let buttonGap: CGFloat = 9
        static let firstLabelTop: CGFloat = 24   // 胶囊下 → 第一个标签
        static let labelH: CGFloat = 20
        static let labelGap: CGFloat = 6         // 标签 → 输入框
        static let fieldGap: CGFloat = 15        // 输入框 → 下一个标签
        static let fieldH: CGFloat = 50
        static let fieldRadius: CGFloat = 12
        static let fieldInset: CGFloat = 17      // 输入框文字左右内边距
        static let summaryH: CGFloat = 172
        static let bottomPad: CGFloat = 22
        static let panelTop: CGFloat = 305       // 面板顶边距页顶
        static let panelRadius: CGFloat = 20
        static let wPhoto: CGFloat = 112         // 1.23.264 三颗胶囊固定宽
        static let wLookup: CGFloat = 100
    }

    // 1.23.423 奶油暖底配色（与电子书主页/笔记页一致）
    private static let ink = Color(red: 0.30, green: 0.20, blue: 0.12)       // 深棕标题/输入
    private static let textInk = Color(red: 0.30, green: 0.20, blue: 0.12)
    private static let gray = Color(red: 0.55, green: 0.44, blue: 0.34)      // 浅棕副题
    private static let divider = Color(red: 0.55, green: 0.44, blue: 0.34).opacity(0.25)
    private static let placeholder = Color(red: 0.55, green: 0.44, blue: 0.34).opacity(0.55)
    private static let peach = Color(red: 0.95, green: 0.62, blue: 0.38)
    private static let creamTint = Color(red: 1.0, green: 0.85, blue: 0.72)

    /// 蜜桃强调（完成、聚焦描边）
    private var accent: Color { Self.peach }

    var body: some View {
        ZStack(alignment: .top) {
            EbookCreamBackground()
            VStack(spacing: 0) {
                topBar
                form
            }
            if showOnline {
                VStack(spacing: 0) {
                    Color.clear.frame(height: M.panelTop).allowsHitTesting(false)
                    onlinePanel
                }
                .ignoresSafeArea(.container, edges: .bottom)
                .transition(.move(edge: .bottom))
                .zIndex(1)
            }
        }
        .ignoresSafeArea(.keyboard)
        .environment(\.colorScheme, .light)
        .tint(accent)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), UIImage(data: data) != nil {
                    coverChange = .image(data)
                } else {
                    message = "无法读取这张照片"
                }
                photoItem = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { n in
            if let end = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect { keyboardHeight = end.height }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardHeight = 0
        }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        } message: { Text(message ?? "") }
        .sheet(isPresented: $showWebLookup) {
            let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
            YUEWebLookupView(query: t.isEmpty ? book.title : t,
                             current: YUEWebLookupFill(title: title, author: author, publisher: publisher, summary: summary),
                             accent: YUEInk.darkGold) { fill in applyWeb(fill) }
                .environment(\.colorScheme, .light)
        }
    }

    /// 网页查找确认后写回草稿（不保存，仍需点「完成」）
    private func applyWeb(_ fill: YUEWebLookupFill) {
        if let d = fill.coverJPEG { coverChange = .image(d) }
        if let t = fill.title { title = t }
        if let a = fill.author { author = a }
        if let p = fill.publisher { publisher = p }
        if let s = fill.summary { summary = s }
        if fill.coverFailed {
            // 等网页查找的抽屉收起后再弹，避免和 dismiss 抢
            Task { try? await Task.sleep(for: .milliseconds(600)); message = "封面下载失败，其余已填入" }
        }
    }

    // MARK: 顶栏：取消 · 编辑书籍信息 · 完成（玻璃胶囊照定版图）

    private var topBar: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Text("取消").font(.system(size: 15, weight: .semibold)).foregroundStyle(Self.gray)
                    .padding(.horizontal, 15).frame(height: 38).contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .background { Capsule().fill(Color.white.opacity(0.45)) }
            .glass(in: Capsule(), tint: Self.creamTint.opacity(0.25), interactive: true)
            Spacer(minLength: 0)
            Text("编辑书籍信息")
                .font(.system(size: 19, weight: .bold, design: .serif))
                .foregroundStyle(Self.ink).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            if saving {
                ProgressView().tint(accent).frame(width: 68, height: 38)
            } else {
                Button { focus = nil; save() } label: {
                    Text("完成").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 17).frame(height: 38)
                        .background { Capsule().fill(LinearGradient(colors: [Self.peach.opacity(0.75), Self.peach],
                                                                    startPoint: .topLeading, endPoint: .bottomTrailing)) }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glass(in: Capsule(), tint: Self.peach.opacity(0.35), interactive: true)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: M.barHeight)
        .zIndex(1)
    }

    // MARK: 表单

    private var form: some View {
        ScrollView(.vertical) {
            VStack(spacing: 13) {
                coverRow
                sourceBar
                fieldCard(icon: "book.fill", tint: Self.peach, label: "书名",
                          prompt: "书名", text: $title, field: .title)
                fieldCard(icon: "person.fill", tint: Color(red: 0.45, green: 0.72, blue: 0.52), label: "作者",
                          prompt: "作者", text: $author, field: .author)
                fieldCard(icon: "building.2.fill", tint: Color(red: 0.52, green: 0.64, blue: 0.78), label: "出版社",
                          prompt: "出版社", text: $publisher, field: .publisher)
                summaryCard
                HStack(spacing: 6) {
                    Image(systemName: "info.circle").font(.caption)
                    Text("信息将同步至您的书架").font(.caption)
                }
                .foregroundStyle(Self.gray)
                .frame(maxWidth: .infinity).frame(height: 34)
                .background { Capsule().fill(Color.white.opacity(0.35)) }
                .glass(in: Capsule(), tint: Self.creamTint.opacity(0.18))
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, M.bottomPad)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .contentMargins(.bottom, keyboardHeight, for: .scrollContent)
        .scrollPosition($scrollPos)
        .onScrollPhaseChange { _, phase in userScrolling = phase.isScrolling }
        .onScrollGeometryChange(for: CGFloat.self) { g in
            g.contentOffset.y + g.contentInsets.top
        } action: { _, y in
            if userScrolling || focus == nil || showOnline {
                lockedY = y
            } else if abs(y - lockedY) > 0.5 {
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { scrollPos.scrollTo(y: lockedY) }
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
    }

    // 封面 2:3 盖略大透明玻璃框（玻璃在封面之下不折射糊图）+ 右侧说明照定版图
    private var coverRow: some View {
        HStack(alignment: .top, spacing: 15) {
            ZStack {
                Color.clear
                    .frame(width: M.coverW + 10, height: M.coverH + 10)
                    .background { RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Color.white.opacity(0.35)) }
                    .glass(in: RoundedRectangle(cornerRadius: 17, style: .continuous), tint: Self.creamTint.opacity(0.20))
                coverPreview
                    .frame(width: M.coverW, height: M.coverH)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(alignment: .bottom) { coverBottomBar }
            }
            .contentShape(Rectangle())
            .contextMenu { coverMenu }
            VStack(alignment: .leading, spacing: 10) {
                Text("书籍封面").font(.system(size: 19, weight: .bold, design: .serif)).foregroundStyle(Self.ink)
                Text("建议使用 2:3 竖版封面，支持 JPG、PNG，上传后将自动裁切为标准比例。")
                    .font(.footnote).foregroundStyle(Self.gray).lineSpacing(3)
                HStack(spacing: 5) {
                    Image(systemName: "sparkles").font(.caption.weight(.semibold))
                    Text("1200 × 1800 px 推荐").font(.caption.weight(.semibold))
                }
                .foregroundStyle(Self.gray)
                .padding(.horizontal, 10).frame(height: 30)
                .background { Capsule().fill(Color.white.opacity(0.40)) }
                .glass(in: Capsule(), tint: Self.creamTint.opacity(0.20))
            }
            .padding(.top, 8)
            Spacer(minLength: 0)
        }
    }

    private var coverBottomBar: some View {
        PhotosPicker(selection: $photoItem, matching: .images, photoLibrary: .shared()) {
            HStack(spacing: 6) {
                Image(systemName: "camera.fill").font(.subheadline)
                Text("更换封面").font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                Text("2 : 3").font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7).frame(height: 20)
                    .background { Capsule().fill(Color.white.opacity(0.30)) }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 11).frame(height: 38)
            .background { Rectangle().fill(Color.black.opacity(0.38)) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // 相册 / 联网 / 网页查找三段玻璃胶囊（功能不变）
    private var sourceBar: some View {
        HStack(spacing: 0) {
            PhotosPicker(selection: $photoItem, matching: .images, photoLibrary: .shared()) {
                sourceLabel("photo.on.rectangle", "相册", active: true)
            }
            .buttonStyle(.plain)
            sourceDivider
            Button { openOnline() } label: { sourceLabel("globe", "联网", active: false) }
                .buttonStyle(.plain)
            sourceDivider
            Button { focus = nil; showWebLookup = true } label: { sourceLabel("magnifyingglass", "网页查找", active: false) }
                .buttonStyle(.plain)
        }
        .padding(5)
        .background { Capsule().fill(Color.white.opacity(0.42)) }
        .glass(in: Capsule(), tint: Self.creamTint.opacity(0.20))
    }

    private func sourceLabel(_ icon: String, _ text: String, active: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.subheadline.weight(.semibold))
            Text(text).font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(active ? Self.peach : Self.gray)
        .frame(maxWidth: .infinity).frame(height: 41)
        .background { if active { Capsule().fill(Self.peach.opacity(0.22)) } }
        .contentShape(Capsule())
    }

    private var sourceDivider: some View {
        Rectangle().fill(Self.divider).frame(width: 0.7, height: 26)
    }

    // 字段玻璃卡：图标 + 标签 + 字数（真实字数，不设假上限）+ 输入 + 清除照定版图
    private func fieldCard(icon: String, tint: Color, label: String,
                           prompt: String, text: Binding<String>, field: Field) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            cardHeader(icon: icon, tint: tint, label: label, count: text.wrappedValue.count)
            Rectangle().fill(Self.divider).frame(height: 0.7)
            HStack(spacing: 8) {
                TextField("", text: text, prompt: Text(prompt).foregroundColor(Self.placeholder))
                    .font(.system(size: 15))
                    .foregroundStyle(Self.textInk)
                    .focused($focus, equals: field)
                    .submitLabel(.next)
                    .onSubmit { advance(from: field) }
                if !text.wrappedValue.isEmpty {
                    Button { text.wrappedValue = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Self.gray.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除\(label)")
                    .hit44(10)
                }
            }
            .padding(.horizontal, 14).frame(height: 47)
        }
        .background { RoundedRectangle(cornerRadius: 19, style: .continuous).fill(Color.white.opacity(0.42)) }
        .glass(in: RoundedRectangle(cornerRadius: 19, style: .continuous), tint: Self.creamTint.opacity(0.20))
        .overlay(focusRing(focus == field))
        .contentShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
        .onTapGesture { focus = field }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            cardHeader(icon: "text.alignleft", tint: Color(red: 0.78, green: 0.60, blue: 0.85),
                       label: "简介", count: summary.count)
            Rectangle().fill(Self.divider).frame(height: 0.7)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $summary)
                    .font(.system(size: 15))
                    .lineSpacing(4)
                    .foregroundStyle(Self.textInk)
                    .scrollContentBackground(.hidden)
                    .focused($focus, equals: .summary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                if summary.isEmpty {
                    Text("写几句这本书讲什么…")
                        .font(.system(size: 15))
                        .foregroundStyle(Self.placeholder)
                        .padding(.leading, 16)
                        .padding(.top, 14)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 132)
        }
        .background { RoundedRectangle(cornerRadius: 19, style: .continuous).fill(Color.white.opacity(0.42)) }
        .glass(in: RoundedRectangle(cornerRadius: 19, style: .continuous), tint: Self.creamTint.opacity(0.20))
        .overlay(focusRing(focus == .summary))
    }

    private func cardHeader(icon: String, tint: Color, label: String, count: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.opacity(0.75)) }
            Text(label).font(.system(size: 15, weight: .semibold)).foregroundStyle(Self.ink)
            Spacer(minLength: 0)
            Text("\(count) 字").font(.caption).foregroundStyle(Self.gray)
        }
        .padding(.horizontal, 14).frame(height: 48)
    }

    /// 聚焦描边：始终在，只改透明度（不影响布局）
    private func focusRing(_ on: Bool) -> some View {
        RoundedRectangle(cornerRadius: 19, style: .continuous)
            .strokeBorder(accent, lineWidth: 1.6)
            .opacity(on ? 1 : 0)
            .allowsHitTesting(false)
    }

    private func advance(from field: Field) {
        switch field {
        case .title: focus = .author
        case .author: focus = .publisher
        case .publisher: focus = .summary
        case .summary: focus = nil
        }
    }

    // MARK: 封面

    /// 长按封面：恢复默认 / 撤销改动（不占可见位置）
    @ViewBuilder private var coverMenu: some View {
        Button {
            coverChange = .restoreDefault
        } label: {
            Label("恢复默认封面", systemImage: "arrow.uturn.backward")
        }
        if hasCoverChange {
            Button(role: .destructive) {
                coverChange = .unchanged
            } label: {
                Label("撤销封面改动", systemImage: "xmark.circle")
            }
        }
    }

    private var hasCoverChange: Bool {
        if case .unchanged = coverChange { return false }
        return true
    }

    /// 预览：新图片 / 默认封面 / 当前封面（详情页同款 YUECover，书脊 + 阴影）
    @ViewBuilder private var coverPreview: some View {
        switch coverChange {
        case .image(let data):
            if let img = UIImage(data: data) {
                ZStack(alignment: .leading) {
                    Color.clear
                        .overlay(Image(uiImage: img).resizable().scaledToFill())
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    LinearGradient(colors: [.black.opacity(0.22), .white.opacity(0.18), .clear],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: 10)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .frame(width: M.coverW, height: M.coverH)
                .shadow(color: .black.opacity(0.10), radius: 1, y: 1)
                .shadow(color: .black.opacity(0.18), radius: 10, y: 6)
            } else {
                YUECover(book: previewBook)
            }
        case .restoreDefault:
            YUECover(book: defaultCoverBook)
        case .unchanged:
            YUECover(book: previewBook)
        }
    }

    /// 当前封面 + 正在编辑的书名作者（纯色封面上的字跟着变）
    private var previewBook: YUEBook {
        var b = book
        b.title = title.isEmpty ? book.title : title
        b.author = author
        return b
    }

    private var defaultCoverBook: YUEBook {
        var b = previewBook
        b.coverFile = YUECoverArt.defaultCoverFile(for: book)
        return b
    }

    // MARK: 联网查找面板

    private func openOnline() {
        focus = nil
        withAnimation(.easeOut(duration: 0.28)) { showOnline = true }
        Task { await search() }
    }

    private func closeOnline() {
        withAnimation(.easeOut(duration: 0.25)) { showOnline = false }
    }

    private var onlinePanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { closeOnline() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.subheadline.weight(.bold))
                        Text("返回").font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(Self.gray)
                    .padding(.horizontal, 14).frame(height: 38).contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .background { Capsule().fill(Color.white.opacity(0.45)) }
                .glass(in: Capsule(), tint: Self.creamTint.opacity(0.25), interactive: true)
                Spacer(minLength: 0)
                Text("联网查找")
                    .font(.system(size: 18, weight: .bold, design: .serif)).foregroundStyle(Self.ink)
                Spacer(minLength: 0)
                Color.clear.frame(width: 76, height: 38)
            }
            .padding(.horizontal, 16).padding(.top, 12)
            VStack(alignment: .leading, spacing: 5) {
                Text("联网查找书籍")
                    .font(.system(size: 24, weight: .bold, design: .serif)).foregroundStyle(Self.ink)
                Text("点一行，应用它的简介和出版社")
                    .font(.system(size: 13)).foregroundStyle(Self.gray)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 10)

            ScrollView(.vertical) {
                VStack(spacing: 11) {
                    if searching {
                        statusCard("正在查找…", icon: "magnifyingglass")
                    } else if searched && candidates.isEmpty {
                        statusCard("没有找到匹配的书目，可以改改书名或作者再试。", icon: "book.closed")
                    } else {
                        if !candidates.isEmpty {
                            Text("找到 \(candidates.count) 条结果")
                                .font(.system(size: 14, weight: .semibold)).foregroundStyle(Self.gray)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(candidates) { c in
                            Button {
                                Task {
                                    await apply(c)
                                    closeOnline()
                                }
                            } label: { candidateCard(c) }
                            .buttonStyle(.plain)
                            .disabled(applyingID != nil)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 26)
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            ZStack {
                UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24, style: .continuous)
                    .fill(Color(red: 0.98, green: 0.94, blue: 0.88).opacity(0.96))
                EbookCreamBackground()
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24, style: .continuous))
            }
            .overlay(UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24, style: .continuous)
                .stroke(Color.white.opacity(0.65), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.22), radius: 12, y: -3)
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24, style: .continuous))
        .contentShape(Rectangle())
    }

    private func statusCard(_ text: String, icon: String) -> some View {
        HStack(spacing: 12) {
            if searching { ProgressView().tint(accent) }
            else { Image(systemName: icon).foregroundStyle(Self.gray) }
            Text(text).font(.system(size: 14)).foregroundStyle(Self.gray)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(15)
        .background { RoundedRectangle(cornerRadius: 19, style: .continuous).fill(Color.white.opacity(0.42)) }
        .glass(in: RoundedRectangle(cornerRadius: 19, style: .continuous), tint: Self.creamTint.opacity(0.20))
    }

    private func candidateCard(_ c: YUEMetadataCandidate) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 13) {
                candidateThumb(c)
                VStack(alignment: .leading, spacing: 7) {
                    Text(c.title)
                        .font(.system(size: 17, weight: .bold, design: .serif)).foregroundStyle(Self.ink)
                        .lineLimit(2).multilineTextAlignment(.leading)
                    if !c.author.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "person.circle").font(.subheadline)
                            Text(c.author).font(.system(size: 13)).lineLimit(1)
                        }
                        .foregroundStyle(Self.gray)
                    }
                    if !c.source.isEmpty {
                        Text(c.source).font(.caption.weight(.semibold)).foregroundStyle(Self.gray)
                            .padding(.horizontal, 10).frame(height: 26)
                            .background { Capsule().fill(Self.peach.opacity(0.16)) }
                    }
                }
                Spacer(minLength: 0)
                if applyingID == c.id { ProgressView().tint(accent) }
            }
            if let summary = c.summary, !summary.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Text("应用简介").font(.system(size: 14, weight: .bold)).foregroundStyle(Self.ink)
                    Text(summary).font(.system(size: 13)).foregroundStyle(Self.gray)
                        .lineLimit(3).lineSpacing(4).multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.38)) }
            }
            if let publisher = c.publisher, !publisher.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "building.columns").font(.subheadline).foregroundStyle(Self.peach)
                    Text("出版社").font(.system(size: 14, weight: .bold)).foregroundStyle(Self.ink)
                    Text(publisher).font(.system(size: 14)).foregroundStyle(Self.gray).lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            HStack(spacing: 6) {
                Text("使用此书").font(.system(size: 15, weight: .bold))
                Image(systemName: "checkmark").font(.subheadline.weight(.bold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity).frame(height: 44)
            .background { Capsule().fill(LinearGradient(colors: [Self.peach.opacity(0.78), Self.peach],
                                                        startPoint: .topLeading, endPoint: .bottomTrailing)) }
            .glass(in: Capsule(), tint: Self.peach.opacity(0.30), interactive: true)
        }
        .padding(15)
        .background { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white.opacity(0.42)) }
        .glass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), tint: Self.creamTint.opacity(0.20))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// 56×84 封面（2:3，玻璃在封面之下不折射糊图），有封面图就盖上
    private func candidateThumb(_ c: YUEMetadataCandidate) -> some View {
        ZStack {
            Color.clear.frame(width: 64, height: 92)
                .background { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.35)) }
                .glass(in: RoundedRectangle(cornerRadius: 14, style: .continuous), tint: Self.creamTint.opacity(0.20))
            ZStack(alignment: .leading) {
                Color(hex: YUEBookParser.stableColor(for: c.title))
                AsyncImage(url: c.coverURL) { phase in
                    if let img = phase.image { img.resizable().scaledToFill() }
                    else { Color.clear }
                }
                .frame(width: 56, height: 84).clipped()
                Color.black.opacity(0.14).frame(width: 3)
            }
            .frame(width: 56, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    // MARK: 动作

    private func search() async {
        guard !searching else { return }
        searching = true
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        candidates = await YUEMetadataFetcher.search(title: t.isEmpty ? book.title : t, author: author,
                                                     originalTitle: YUEZhFold.originalTitle(in: summary) ?? YUEZhFold.originalTitle(in: book.summary))
        searching = false
        searched = true
    }

    /// 应用候选：封面（下载成功才换）、简介、出版社
    private func apply(_ c: YUEMetadataCandidate) async {
        applyingID = c.id
        defer { applyingID = nil }
        var applied: [String] = []
        if let url = c.coverURL {
            if let data = await YUEMetadataFetcher.downloadImage(url) {
                coverChange = .image(data)
                applied.append("封面")
            }
        }
        if let s = c.summary, !s.isEmpty { summary = s; applied.append("简介") }
        if let p = c.publisher, !p.isEmpty { publisher = p; applied.append("出版社") }
        if applied.isEmpty { message = "这一项没有可用的封面、简介或出版社" }
    }

    private func save() {
        var b = library.books.first { $0.id == book.id } ?? book
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = author.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = publisher.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        b.title = t.isEmpty ? b.title : t
        b.author = a.isEmpty ? "未知作者" : a
        b.publisher = p.isEmpty ? nil : p
        b.summary = s.isEmpty ? nil : s

        switch coverChange {
        case .unchanged:
            library.update(b)
            dismiss()
        case .restoreDefault:
            let def = YUECoverArt.defaultCoverFile(for: b)
            b.coverFile = def
            if def != nil {
                var probe = b
                probe.coverFile = def
                if let c = YUECoverArt.averageColor(for: probe) { b.coverHex = YUECoverArt.hex(of: c) }
            } else {
                // 没有默认封面图：回到按书名固定的纯色
                b.coverHex = YUEBookParser.stableColor(for: b.title)
            }
            library.update(b)
            dismiss()
        case .image(let data):
            saving = true
            let bookID = b.id
            let edited = b
            Task {
                let stored = await Task.detached(priority: .userInitiated) {
                    YUECoverArt.storeNew(data, for: bookID, tag: "custom")
                }.value
                var final = edited
                if let stored {
                    final.coverFile = stored.file
                    final.coverHex = stored.hex
                } else {
                    message = "封面保存失败，其余信息已保存"
                }
                library.update(final)
                saving = false
                if stored != nil { dismiss() }
            }
        }
    }
}
