// 1.23.568 编辑书籍信息按用户代码包改版（1编辑书籍信息/2联网查找/3网页查找）：
// 奶油背景同电子书（EbookCreamBackground 原比例），顶栏取消/编辑书籍信息/完成
// （564 无色块，背景透到顶）；封面组卡 84×120 + 从相册选/联网/网页查找小胶囊；
// 基本信息组卡行（书名/作者/出版社，标签 56 + 输入 + 清除）；简介组卡 + 字数；
// 联网查找改底部浮动弹窗（暗幕点外关、抓手下滑关、结果行 + 应用钮、没找到试试网页查找）。
// HTML 磨砂玻璃换 Liquid Glass 2.0 Glass.clear + 白色底衬。字段与功能不变：
// 相册换封面 / 长按恢复默认 / 联网候选应用封面简介出版社 / 网页查找 / 完成保存同步书架。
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
    // 1.23.584 联网查找弹窗先弹三分之一、抓手上拖展开
    @State private var onlineExpanded584 = false
    @State private var onlineDrag584: CGFloat = 0
    @State private var onlineDragging592 = false   // 592 拖抓手时锁列表滚动
    @State private var onlineListH599: CGFloat = 0   // 599 结果列表理想高（量高收卡）
    @State private var onlineClosing608 = false      // 608 关闭滑出中锁暗幕/再拖
    @State private var onlineAtTop608 = true         // 608 内容区下拖交接判定
    @State private var showWebLookup = false
    @FocusState private var focus: Field?
    enum Field: Hashable { case title, author, publisher, summary }

    // 滚动锁：聚焦输入/键盘弹出时页面不被系统自动滚动
    @State private var scrollPos = ScrollPosition(edge: .top)
    @State private var lockedY: CGFloat = 0
    @State private var userScrolling = false
    @State private var keyboardHeight: CGFloat = 0

    /// 封面的待保存改动（点「完成」才写文件）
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

    // 代码包配色（390 基准）：深棕字 #3a2a1c、副字 rgba(60,40,20,.55)、橙 #e0843c
    private static let ink = Color(red: 0.227, green: 0.165, blue: 0.110)
    private static let sub = Color(red: 0.235, green: 0.157, blue: 0.078).opacity(0.55)
    private static let faint = Color(red: 0.235, green: 0.157, blue: 0.078).opacity(0.35)
    private static let sep = Color(red: 0.471, green: 0.314, blue: 0.157).opacity(0.15)
    private static let orange = Color(red: 0.878, green: 0.518, blue: 0.235)
    private static let creamTint = Color(red: 1.0, green: 0.85, blue: 0.72)

    var body: some View {
        ZStack(alignment: .top) {
            EbookCreamBackground()
            VStack(spacing: 0) {
                topBar
                form
            }
            if showOnline {
                onlineLayer
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .ignoresSafeArea(.keyboard)
        .environment(\.colorScheme, .light)
        .tint(Self.orange)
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
                .presentationDetents([.fraction(1/3), .large])
                .presentationBackground(.clear)
                .presentationDragIndicator(.hidden)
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

    // MARK: 顶栏：取消 · 编辑书籍信息 · 完成（无色块，背景透到顶）

    private var topBar: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Text("取消").font(.system(size: 15, weight: .medium)).foregroundStyle(Self.ink)
                    .padding(.horizontal, 16).frame(height: 36).contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .background { Capsule().fill(Color.white.opacity(0.55)) }
            .glass(in: Capsule(), tint: Self.creamTint.opacity(0.25), interactive: true)
            Spacer(minLength: 0)
            Text("编辑书籍信息")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Self.ink).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            if saving {
                ProgressView().tint(Self.orange).frame(width: 62, height: 36)
            } else {
                Button { focus = nil; save() } label: {
                    Text("完成").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 16).frame(height: 36)
                        .background { Capsule().fill(Self.orange) }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .frame(height: 56)
        .zIndex(1)
    }

    // MARK: 表单

    private var form: some View {
        ScrollView(.vertical) {
            VStack(spacing: 0) {
                coverCard
                groupTitle("基本信息").padding(.top, 16)
                basicCard
                groupTitle("简介", trailing: "\(summary.count) 字").padding(.top, 16)
                summaryCard
                HStack(spacing: 5) {
                    Image(systemName: "info.circle").font(.system(size: 13))
                    Text("修改后会同步到你的书架").font(.system(size: 12))
                }
                .foregroundStyle(Color(red: 0.235, green: 0.157, blue: 0.078).opacity(0.5))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6).padding(.vertical, 8)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 22)
            .frame(maxWidth: 640)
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

    private func groupTitle(_ text: String, trailing: String? = nil) -> some View {
        HStack {
            Text(text)
            Spacer(minLength: 0)
            if let trailing { Text(trailing) }
        }
        .font(.system(size: 13))
        .foregroundStyle(Self.sub)
        .padding(.horizontal, 6)
        .padding(.bottom, 6)
    }

    /// 组卡：白底衬 + Liquid Glass 2.0 清玻璃，圆角 18
    private func groupBG(_ radius: CGFloat = 18) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Color.white.opacity(0.55))
    }

    // 封面组卡：84×120 封面 + 右侧从相册选/联网/网页查找
    private var coverCard: some View {
        HStack(alignment: .center, spacing: 14) {
            coverPreview
                .frame(width: 84, height: 120)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: Color(red: 0.314, green: 0.196, blue: 0.078).opacity(0.2), radius: 7, y: 6)
                .contentShape(Rectangle())
                .contextMenu { coverMenu }
            VStack(alignment: .leading, spacing: 0) {
                Text("封面").font(.system(size: 16, weight: .bold)).foregroundStyle(Self.ink)
                Text("2:3 竖版，推荐 1200×1800")
                    .font(.system(size: 12)).foregroundStyle(Self.sub)
                    .padding(.top, 3).padding(.bottom, 10)
                VStack(spacing: 6) {
                    PhotosPicker(selection: $photoItem, matching: .images, photoLibrary: .shared()) {
                        miniLabel("photo.on.rectangle", "从相册选")
                    }
                    .buttonStyle(.plain)
                    HStack(spacing: 6) {
                        Button { openOnline() } label: { miniLabel("globe", "联网") }
                            .buttonStyle(.plain)
                        Button { focus = nil; showWebLookup = true } label: { miniLabel("magnifyingglass", "网页查找") }
                            .buttonStyle(.plain)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background { groupBG() }
        .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), tint: Self.creamTint.opacity(0.20))
    }

    private func miniLabel(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 16))
            Text(text).font(.system(size: 14)).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Self.ink)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity).frame(height: 34)
        .background { Capsule().fill(Color.white.opacity(0.55)) }
        .glass(in: Capsule(), tint: Self.creamTint.opacity(0.22), interactive: true)
        .contentShape(Capsule())
    }

    // 基本信息组卡：行高 48，标签 56，分隔左距 80
    private var basicCard: some View {
        VStack(spacing: 0) {
            fieldRow(label: "书名", prompt: "书名", text: $title, field: .title)
            separator
            fieldRow(label: "作者", prompt: "作者", text: $author, field: .author)
            separator
            fieldRow(label: "出版社", prompt: "选填", text: $publisher, field: .publisher)
        }
        .background { groupBG() }
        .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), tint: Self.creamTint.opacity(0.20))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var separator: some View {
        Rectangle().fill(Self.sep).frame(height: 0.5).padding(.leading, 80)
    }

    private func fieldRow(label: String, prompt: String,
                          text: Binding<String>, field: Field) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 15)).foregroundStyle(Self.sub)
                .frame(width: 56, alignment: .leading)
            TextField("", text: text,
                      prompt: Text(prompt).foregroundColor(Self.faint))
                .font(.system(size: 16))
                .foregroundStyle(Self.ink)
                .focused($focus, equals: field)
                .submitLabel(.next)
                .onSubmit { advance(from: field) }
            if !text.wrappedValue.isEmpty {
                Button { text.wrappedValue = "" } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background { Circle().fill(Color(red: 0.235, green: 0.157, blue: 0.078).opacity(0.22)) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除\(label)")
                .hit44(10)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .onTapGesture { focus = field }
    }

    private var summaryCard: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $summary)
                .font(.system(size: 14.5))
                .lineSpacing(5)
                .foregroundStyle(Self.ink)
                .scrollContentBackground(.hidden)
                .focused($focus, equals: .summary)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
            if summary.isEmpty {
                Text("写几句这本书讲什么…")
                    .font(.system(size: 14.5))
                    .foregroundStyle(Self.faint)
                    .padding(.leading, 14)
                    .padding(.top, 14)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: 118)
        .background { groupBG() }
        .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), tint: Self.creamTint.opacity(0.20))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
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

    /// 预览：新图片 / 默认封面 / 当前封面（详情页同款 YUECover）
    @ViewBuilder private var coverPreview: some View {
        switch coverChange {
        case .image(let data):
            if let img = UIImage(data: data) {
                ZStack(alignment: .leading) {
                    Color.clear
                        .overlay(Image(uiImage: img).resizable().scaledToFill())
                        .clipped()
                    LinearGradient(colors: [.black.opacity(0.22), .white.opacity(0.18), .clear],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: 8)
                }
                .frame(width: 84, height: 120)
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

    // MARK: 联网查找底部弹窗

    private func openOnline() {
        focus = nil
        onlineExpanded584 = false; onlineDrag584 = 0; onlineListH599 = 0; onlineDragging592 = false; onlineClosing608 = false; onlineAtTop608 = true   // 608 重开不残留
        withAnimation(.easeOut(duration: 0.28)) { showOnline = true }
        Task { await search() }
    }

    private func closeOnline() {
        guard !onlineClosing608 else { return }   // 608 滑出中不重复关，防延迟回调误关重开
        withAnimation(.easeOut(duration: 0.25)) { showOnline = false }
    }

    private var queryText: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = t.isEmpty ? book.title : t
        let a = author.trimmingCharacters(in: .whitespacesAndNewlines)
        return a.isEmpty ? name : "\(name) · \(a)"
    }

    private var onlineLayer: some View {
        GeometryReader { geo in
            let pad600 = SheetH599.bottomPad600(safeBottom: geo.safeAreaInsets.bottom)
            ZStack(alignment: .bottom) {
                Color(red: 0.235, green: 0.157, blue: 0.078).opacity(0.22)
                    .ignoresSafeArea()
                    .transition(.opacity)   // 592 暗幕单独淡，卡只滑
                    .onTapGesture { closeOnline() }
                // 600 卡底显式预留底栏，availH 扣差额（同 MusicSheet）
                onlineSheet(screenH: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom,
                            availH: geo.size.height - max(0, pad600 - 8))
                    .padding(.horizontal, 8)
                    .padding(.bottom, pad600)
                    .frame(maxWidth: 640)
                    .transition(.move(edge: .bottom))
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        // 592 不 ignoresSafeArea 底边：安全区含电子书底栏占高，卡底在底栏上方
    }

    /// 1.23.584 联网查找卡高：未展开屏高/3，展开屏高-110，拖动跟手
    private func onlineLayout607(screenH: CGFloat, availH: CGFloat) -> (height: CGFloat, offsetY: CGFloat) {
        // 599 内容高=固定头尾 152+结果列表理想高；607 下拖整卡平移
        let natural = onlineListH599 > 0 ? onlineListH599 + 152 : 0
        return SheetH599.layout607(natural: natural, expanded: onlineExpanded584,
                                   drag: onlineDrag584, screenH: screenH, availH: availH)
    }

    private func onlineSheet(screenH: CGFloat, availH: CGFloat) -> some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color(red: 0.235, green: 0.157, blue: 0.078).opacity(0.2))
                .frame(width: 38, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.top, 8).padding(.bottom, 12)
                .contentShape(Rectangle())
                .modifier(SheetDrag608(expanded: $onlineExpanded584, drag: $onlineDrag584,
                                       dragging: $onlineDragging592, closing: $onlineClosing608,
                                       natural: onlineListH599 + 152, screenH: screenH,
                                       onClose: { showOnline = false }))
            HStack(spacing: 10) {
                Text("联网查找").font(.system(size: 18, weight: .bold)).foregroundStyle(Self.ink)
                Spacer(minLength: 0)
                Button { closeOnline() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background { Circle().fill(Color(red: 0.235, green: 0.157, blue: 0.078).opacity(0.22)) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭联网查找")
                .hit44(8)
            }
            .padding(.bottom, 4)
            Text(onlineSubtitle)
                .font(.system(size: 13)).foregroundStyle(Self.sub)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 12)

            ScrollView(.vertical) {
                VStack(spacing: 10) {
                    if searching {
                        statusRow("正在按「\(queryText)」查找…", icon: "magnifyingglass")
                    } else if searched && candidates.isEmpty {
                        statusRow("没有找到匹配的书目，可以改改书名或作者再试。", icon: "book.closed")
                    } else {
                        ForEach(candidates) { c in candidateCard(c) }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)   // 599 量理想高
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                    if abs(h - onlineListH599) > 0.5 { onlineListH599 = h }
                }
            }
            .scrollIndicators(.hidden)
            .scrollDisabled(onlineDragging592)
            // 608 内容区拖动交接同 MusicSheet
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top }
                action: { _, y in onlineAtTop608 = y <= 1 }
            .modifier(SheetDrag608(expanded: $onlineExpanded584, drag: $onlineDrag584,
                                   dragging: $onlineDragging592, closing: $onlineClosing608,
                                   natural: onlineListH599 + 152, screenH: screenH,
                                   contentMode: true, scrollAtTop: onlineAtTop608,
                                   onClose: { showOnline = false }))
            .frame(maxHeight: .infinity)

            Button {
                closeOnline()
                Task {
                    try? await Task.sleep(for: .milliseconds(300))
                    showWebLookup = true
                }
            } label: {
                HStack(spacing: 2) {
                    Text("没找到想要的？").foregroundStyle(Color(red: 0.235, green: 0.157, blue: 0.078).opacity(0.6))
                    Text("试试网页查找 ›").fontWeight(.semibold).foregroundStyle(Self.orange)
                }
                .font(.system(size: 13.5))
                .frame(maxWidth: .infinity).frame(height: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 20)   // 600 内容底距 20（头尾 142→152）
        .frame(height: onlineLayout607(screenH: screenH, availH: availH).height, alignment: .top)
        .background {
            // 592 玻璃只垫在背景形状上，不再 glassEffect 整卡盖文字（拖动缩放折射糊字）
            ZStack {
                RoundedRectangle(cornerRadius: 36, style: .continuous)
                    .fill(Color(red: 0.980, green: 0.957, blue: 0.925).opacity(0.94))
                Color.clear.glass(in: RoundedRectangle(cornerRadius: 36, style: .continuous),
                                  tint: Self.creamTint.opacity(0.25))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))   // 607 内容裁进卡框
        .shadow(color: Color(red: 0.314, green: 0.196, blue: 0.078).opacity(0.18), radius: 20, y: -5)
        .offset(y: onlineLayout607(screenH: screenH, availH: availH).offsetY)
        .contentShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
    }

    private var onlineSubtitle: String {
        if searching { return "正在查找封面、简介和出版社…" }
        if searched && candidates.isEmpty { return "按「\(queryText)」没有找到结果" }
        return "按「\(queryText)」找到 \(candidates.count) 个结果，点「应用」填入封面、简介和出版社"
    }

    private func statusRow(_ text: String, icon: String) -> some View {
        HStack(spacing: 12) {
            if searching { ProgressView().tint(Self.orange) }
            else { Image(systemName: icon).foregroundStyle(Self.sub) }
            Text(text).font(.system(size: 14)).foregroundStyle(Self.sub)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background { groupBG() }
        .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), tint: Self.creamTint.opacity(0.20))
    }

    private func candidateCard(_ c: YUEMetadataCandidate) -> some View {
        HStack(alignment: .center, spacing: 12) {
            candidateThumb(c)
            VStack(alignment: .leading, spacing: 3) {
                Text(c.title)
                    .font(.system(size: 15.5, weight: .bold)).foregroundStyle(Self.ink)
                    .lineLimit(2).multilineTextAlignment(.leading)
                let meta = [c.author, c.publisher ?? ""]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
                if !meta.isEmpty {
                    Text(meta).font(.system(size: 12.5))
                        .foregroundStyle(Color(red: 0.235, green: 0.157, blue: 0.078).opacity(0.6))
                        .lineLimit(1)
                }
                if !c.source.isEmpty {
                    Text(c.source).font(.system(size: 12.5)).foregroundStyle(Self.orange)
                        .lineLimit(1)
                }
                if let s = c.summary, !s.isEmpty {
                    Text(s).font(.system(size: 12.5)).foregroundStyle(Self.sub)
                        .lineLimit(2).multilineTextAlignment(.leading)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            Button {
                Task {
                    await apply(c)
                    closeOnline()
                }
            } label: {
                if applyingID == c.id {
                    ProgressView().tint(.white).frame(width: 58, height: 32)
                } else {
                    Text("应用").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 32)
                }
            }
            .buttonStyle(.plain)
            .background { Capsule().fill(Self.orange) }
            .contentShape(Capsule())
            .disabled(applyingID != nil)
        }
        .padding(12)
        .background { groupBG() }
        .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), tint: Self.creamTint.opacity(0.20))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    /// 56×84 封面（2:3），有封面图就盖上
    private func candidateThumb(_ c: YUEMetadataCandidate) -> some View {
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
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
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
