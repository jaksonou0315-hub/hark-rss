// 1.23.274 液态玻璃 2.0：背景 = 本书封面铺满模糊 + 磨砂；输入框 / 胶囊改玻璃、象牙白文字、金色标签（标签仍在输入框上方），字段与按钮不变。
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
        static let barHeight: CGFloat = 60       // 顶栏 / 面板头
        static let coverW: CGFloat = 136
        static let coverH: CGFloat = 198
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
        static let bottomPad: CGFloat = 28
        static let panelTop: CGFloat = 347       // 面板顶边距页顶
        static let panelRadius: CGFloat = 20
        static let thumbW: CGFloat = 50
        static let thumbH: CGFloat = 74
        static let rowLineH: CGFloat = 23.5
        static let wPhoto: CGFloat = 112         // 1.23.264 三颗胶囊固定宽
        static let wLookup: CGFloat = 100
    }

    // 1.23.274 液态玻璃 2.0：深色玻璃底 + 象牙白文字 + 金色标签（不再在 body 里取封面色）
    private static let ink = YUEInk.ivory                       // 标题
    private static let textInk = YUEInk.ivory                   // 输入文字
    private static let gray = YUEInk.gold                       // 标签 / 副标题
    private static let divider = YUEInk.gold.opacity(0.22)
    private static let placeholder = YUEInk.ivory.opacity(0.42)

    /// 金色强调（取消、聚焦描边、胶囊文字）
    private var accent: Color { YUEInk.gold }

    var body: some View {
        ZStack(alignment: .top) {
            // 1.23.274 玻璃页：本书封面铺满模糊 + 一层磨砂
            YUECoverBackdrop(book: book)
            Rectangle().fill(.ultraThinMaterial).opacity(0.55).ignoresSafeArea().allowsHitTesting(false)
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
        .environment(\.colorScheme, .dark)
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

    // MARK: 顶栏：取消 · 编辑信息 · 完成

    private var topBar: some View {
        barRow(title: "编辑信息") {
            Button { dismiss() } label: {
                Text("取消").font(.system(size: 17)).foregroundStyle(accent)
            }
            .buttonStyle(.plain)
        } trailing: {
            if saving {
                ProgressView().tint(accent)
            } else {
                Button { focus = nil; save() } label: {
                    Text("完成").font(.system(size: 17, weight: .bold)).foregroundStyle(YUEInk.vermilionLight)
                }
                .buttonStyle(.plain)
            }
        }
        .zIndex(1)
    }

    /// 60pt 高的一行：左右各 80pt 固定宽，标题衬线 23pt 居中，文字中线距顶 35pt
    private func barRow<L: View, T: View>(title: String,
                                          @ViewBuilder leading: () -> L,
                                          @ViewBuilder trailing: () -> T) -> some View {
        HStack(spacing: 0) {
            leading().frame(width: 80, height: 44, alignment: .leading)
            Spacer(minLength: 0)
            Text(title)
                .font(.system(size: 23, weight: .semibold, design: .serif))
                .foregroundStyle(Self.ink)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 0)
            trailing().frame(width: 80, height: 44, alignment: .trailing)
        }
        .padding(.horizontal, M.side)
        .frame(height: 44)
        .padding(.top, 13)
        .padding(.bottom, 3)
        .frame(height: M.barHeight)
    }

    // MARK: 表单

    private var form: some View {
        ScrollView(.vertical) {
            VStack(spacing: 0) {
                coverPreview
                    .frame(width: M.coverW, height: M.coverH)
                    .contentShape(Rectangle())
                    .contextMenu { coverMenu }
                    .padding(.top, M.coverTop)

                HStack(spacing: M.buttonGap) {
                    PhotosPicker(selection: $photoItem, matching: .images, photoLibrary: .shared()) {
                        Text("从相册选择")
                    }
                    .buttonStyle(capsuleStyle(M.wPhoto))
                    Button("联网查找") { openOnline() }
                        .buttonStyle(capsuleStyle(M.wLookup))
                    Button("网页查找") { focus = nil; showWebLookup = true }   // 1.23.264
                        .buttonStyle(capsuleStyle(M.wLookup))
                }
                .frame(height: M.buttonH)
                .padding(.top, M.buttonsTop)

                VStack(alignment: .leading, spacing: 0) {
                    label("书名")
                    lineField("书名", text: $title, field: .title)
                    label("作者").padding(.top, M.fieldGap)
                    lineField("作者", text: $author, field: .author)
                    label("出版社").padding(.top, M.fieldGap)
                    lineField("出版社", text: $publisher, field: .publisher)
                    label("简介").padding(.top, M.fieldGap)
                    summaryField
                }
                .padding(.horizontal, M.side)
                .padding(.top, M.firstLabelTop)
                .padding(.bottom, M.bottomPad)
            }
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .contentMargins(.bottom, keyboardHeight, for: .scrollContent)   // 只多出可手动滚动的余量，不移动内容
        .scrollPosition($scrollPos)
        .onScrollPhaseChange { _, phase in userScrolling = phase.isScrolling }
        .onScrollGeometryChange(for: CGFloat.self) { g in
            g.contentOffset.y + g.contentInsets.top
        } action: { _, y in
            // 手指拖动或没在输入时记下位置；输入中被系统自动滚动就无动画复位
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

    /// 1.23.258：米灰胶囊跟阅通道统一尺寸（高 44、17 semibold）。
    /// 1.23.264 加了第三颗「网页查找」：三颗改固定宽（112 + 100 + 100 + 间距 18 = 330，窄屏也放得下、不随文字跳）
    private func capsuleStyle(_ w: CGFloat) -> YUECapsuleButtonStyle {
        YUECapsuleButtonStyle(fill: YUEInk.glassTint, foreground: accent, width: .fixed(w), glass: true)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(Self.gray)
            .frame(height: M.labelH, alignment: .leading)
            .padding(.bottom, M.labelGap)
    }

    private func lineField(_ prompt: String, text: Binding<String>, field: Field) -> some View {
        TextField("", text: text, prompt: Text(prompt).foregroundColor(Self.placeholder))
            .font(.system(size: 17))
            .foregroundStyle(Self.textInk)
            .focused($focus, equals: field)
            .submitLabel(.next)
            .onSubmit { advance(from: field) }
            .padding(.horizontal, M.fieldInset)
            .frame(maxWidth: .infinity)
            .frame(height: M.fieldH)
            .yueGlass(RoundedRectangle(cornerRadius: M.fieldRadius, style: .continuous))
            .overlay(focusRing(focus == field))
            .contentShape(RoundedRectangle(cornerRadius: M.fieldRadius, style: .continuous))
            .onTapGesture { focus = field }
    }

    private var summaryField: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $summary)
                .font(.system(size: 17))
                .lineSpacing(5)
                .foregroundStyle(Self.textInk)
                .scrollContentBackground(.hidden)
                .focused($focus, equals: .summary)
                .padding(.horizontal, M.fieldInset - 5)   // UITextView 自带 5pt 行边距
                .padding(.vertical, 6)
            if summary.isEmpty {
                Text("写几句这本书讲什么…")
                    .font(.system(size: 17))
                    .foregroundStyle(Self.placeholder)
                    .padding(.leading, M.fieldInset)
                    .padding(.top, 14)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: M.summaryH)
        .yueGlass(RoundedRectangle(cornerRadius: M.fieldRadius, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: M.fieldRadius, style: .continuous))
        .overlay(focusRing(focus == .summary))
    }

    /// 聚焦描边：始终在，只改透明度（不影响布局）
    private func focusRing(_ on: Bool) -> some View {
        RoundedRectangle(cornerRadius: M.fieldRadius, style: .continuous)
            .strokeBorder(accent, lineWidth: 2)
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
            barRow(title: "联网查找") {
                Button { closeOnline() } label: {
                    Text("返回").font(.system(size: 17)).foregroundStyle(accent)
                }
                .buttonStyle(.plain)
            } trailing: {
                Color.clear
            }
            Text("点一行，应用它的简介和出版社")
                .font(.system(size: 15))
                .foregroundStyle(Self.gray)
                .lineLimit(1)
                .frame(height: 20)
                .padding(.top, 4)
                .padding(.bottom, 14)
            Self.divider.frame(height: 1).padding(.horizontal, M.side)

            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    if searching {
                        statusLine("正在查找…")
                    } else if searched && candidates.isEmpty {
                        statusLine("没有找到匹配的书目，可以改改书名或作者再试。")
                    } else {
                        ForEach(candidates) { c in
                            Button {
                                Task {
                                    await apply(c)
                                    closeOnline()
                                }
                            } label: { candidateRow(c) }
                            .buttonStyle(.plain)
                            .disabled(applyingID != nil)
                            if c.id != candidates.last?.id {
                                Self.divider.frame(height: 1)
                            }
                        }
                    }
                }
                .padding(.horizontal, M.side)
                .padding(.top, 9)
                .padding(.bottom, 34)
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: M.panelRadius, topTrailingRadius: M.panelRadius, style: .continuous)
                .fill(.regularMaterial)
                .overlay(UnevenRoundedRectangle(topLeadingRadius: M.panelRadius, topTrailingRadius: M.panelRadius, style: .continuous)
                    .fill(YUEInk.warmBase.opacity(0.55)))
                .overlay(UnevenRoundedRectangle(topLeadingRadius: M.panelRadius, topTrailingRadius: M.panelRadius, style: .continuous)
                    .stroke(YUEInk.rim, lineWidth: 0.8))
                .shadow(color: .black.opacity(0.25), radius: 10, y: -3)
        )
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: M.panelRadius, topTrailingRadius: M.panelRadius, style: .continuous))
        .contentShape(Rectangle())
    }

    private func statusLine(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15))
            .foregroundStyle(Self.gray)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: M.rowLineH)
            .padding(.top, 12)
    }

    private func candidateRow(_ c: YUEMetadataCandidate) -> some View {
        HStack(alignment: .center, spacing: 16) {
            candidateThumb(c)
            VStack(alignment: .leading, spacing: 0) {
                Text(c.title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Self.ink)
                    .lineLimit(1)
                    .frame(height: M.rowLineH, alignment: .leading)
                Text(metaLine(c))
                    .font(.system(size: 15))
                    .foregroundStyle(Self.gray)
                    .lineLimit(1)
                    .frame(height: M.rowLineH, alignment: .leading)
                Text("来源：\(c.source)")
                    .font(.system(size: 15))
                    .foregroundStyle(Self.gray)
                    .lineLimit(1)
                    .frame(height: M.rowLineH, alignment: .leading)
            }
            Spacer(minLength: 0)
            ZStack {
                if applyingID == c.id { ProgressView().tint(accent) }
            }
            .frame(width: 20, height: 20)
        }
        .frame(height: M.thumbH)
        .padding(.top, 12)
        .padding(.bottom, 11)
        .contentShape(Rectangle())
    }

    private func metaLine(_ c: YUEMetadataCandidate) -> String {
        var parts: [String] = []
        if !c.author.isEmpty { parts.append(c.author) }
        if let p = c.publisher, !p.isEmpty { parts.append(p) }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    /// 50×74 色块（按书名固定颜色 + 左侧书脊），有封面图就盖上
    private func candidateThumb(_ c: YUEMetadataCandidate) -> some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        return ZStack(alignment: .leading) {
            Color(hex: YUEBookParser.stableColor(for: c.title))
            AsyncImage(url: c.coverURL) { phase in
                if let img = phase.image {
                    img.resizable().scaledToFill()
                } else {
                    Color.clear
                }
            }
            .frame(width: M.thumbW, height: M.thumbH)
            .clipped()
            Color.black.opacity(0.14).frame(width: 3)
        }
        .frame(width: M.thumbW, height: M.thumbH)
        .clipShape(shape)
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
