// 1.23.568 编辑书籍信息按用户代码包改版（1编辑书籍信息/2联网查找/3网页查找）：
// 奶油背景同电子书（EbookCreamBackground 原比例），顶栏取消/编辑书籍信息/完成
// （564 无色块，背景透到顶）；封面组卡 84×120 + 从相册选/联网/网页查找小胶囊；
// 基本信息组卡行（书名/作者/出版社，标签 56 + 输入 + 清除）；简介组卡 + 字数；
// 联网查找改底部浮动弹窗（暗幕点外关、抓手下滑关、结果行 + 应用钮、没找到试试网页查找）。
// HTML 磨砂玻璃换 Liquid Glass 2.0 Glass.clear + 白色底衬。字段与功能不变：
// 相册换封面 / 长按恢复默认 / 联网候选应用封面简介出版社 / 网页查找 / 完成保存同步书架。
// 617 按 3_编辑书籍信息/4_联网查找.html 全替换（无 !important/zoom）：底 #F4EBDD、
// 取消16棕/题18衬线/完成34棕胶囊、封面110×160+更换条、题22衬线作者14棕、
// 标签胶囊、封面来源 seg（相册/联网/网页查找）、组卡 #E9DCC8 圆角16 行52 标签64、
// 简介横线纸、联网弹窗奶油底圆角28+搜索胶囊+骨架行；599-611 弹窗口径不变。
// 621 包小差异：噪点底、平面化去 Glass.clear（完成/seg/组卡/搜索胶囊/结果组/弹窗底）、
// grp 双影、衬线包字体、简介 25 行距横线随滚动、标签换行、seg 关弹窗回位相册、
// 联网骨架 70%/45%、副题恒定、结果行整行应用、查找中改词取消旧查不吞、封面重复 clip/影删（YUECover 自带）。
import SwiftUI
import PhotosUI
import UIKit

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
    @State private var source617 = 0          // 617 封面来源 seg：0相册 1联网 2网页查找
    @State private var onlineQuery617 = ""    // 617 联网弹窗搜索胶囊（可改词重查）
    @State private var searchTask621: Task<Void, Never>?   // 621 查找中改词：取消旧查、代次防旧结果覆盖
    @State private var searchGen621 = 0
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

    // 617 代码包配色：墨 #302820、次字 #8D7A66、棕 #98613B、卡 #E9DCC8、底 #F4EBDD
    private static let ink = Color(red: 48/255, green: 40/255, blue: 32/255)
    private static let sub = Color(red: 141/255, green: 122/255, blue: 102/255)
    private static let faint = Color(red: 179/255, green: 161/255, blue: 140/255)
    private static let sep = Color(red: 48/255, green: 40/255, blue: 32/255).opacity(0.09)
    private static let orange = Color(red: 152/255, green: 97/255, blue: 59/255)
    private static let card617 = Color(red: 233/255, green: 220/255, blue: 200/255)
    private static let bg617 = Color(red: 244/255, green: 235/255, blue: 221/255)

    var body: some View {
        ZStack(alignment: .top) {
            YUEPkg621.pageBackground   // 621 包底 #F4EBDD + 噪点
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
                    coverChange = .image(data); source617 = 0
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
        .sheet(isPresented: $showWebLookup, onDismiss: { source617 = 0 }) {   // 621 关网页回位相册
            let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
            YUEWebLookupView(query: t.isEmpty ? book.title : t,
                             current: YUEWebLookupFill(title: title, author: author, publisher: publisher, summary: summary),
                             accent: Self.orange) { fill in applyWeb(fill) }
                .environment(\.colorScheme, .light)
                .presentationDetents([.large])   // 617 网页查找整页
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
                Text("取消").font(.system(size: 16)).foregroundStyle(Self.orange)
                    .frame(height: 44).contentShape(Rectangle()).hit44(6)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            Text("编辑书籍信息")
                .font(YUEPkg621.serif(18))
                .foregroundStyle(Self.ink).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            if saving {
                ProgressView().tint(Self.orange).frame(width: 62, height: 34)
            } else {
                Button { focus = nil; save() } label: {
                    Text("完成").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 16).frame(height: 34)
                        .background { Capsule().fill(Self.orange) }   // 621 平面胶囊，无玻璃
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .frame(height: 50)
        .zIndex(1)
    }

    // MARK: 表单

    private var form: some View {
        ScrollView(.vertical) {
            VStack(spacing: 0) {
                coverCard.padding(.top, 16)
                groupTitle("封面来源")
                sourceSeg617
                groupTitle("基本信息")
                basicCard
                groupTitle("简介", trailing: "\(summary.count) 字")
                summaryCard
                Text("信息会同步到你的书架")
                    .font(.system(size: 12.5)).foregroundStyle(Self.sub)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 14)
            }
            .padding(.horizontal, 18)
            .padding(.top, 0)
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
        .padding(.horizontal, 4)
        .padding(.top, 20).padding(.bottom, 8)
    }

    // 617 封面行（包 .cov）：110×160 封面+更换条，右题22衬线/作者14棕/标签/说明
    private var coverCard: some View {
        HStack(alignment: .top, spacing: 16) {
            PhotosPicker(selection: $photoItem, matching: .images, photoLibrary: .shared()) {
                ZStack(alignment: .bottom) {
                    coverPreview   // 621 clip/内高光/影由 YUECover 自带，外层不重复
                        .frame(width: 110, height: 160)
                    Text("更换").font(.system(size: 12)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 26)
                        .background { RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(Color(red: 48/255, green: 32/255, blue: 20/255).opacity(0.55)) }
                        .padding(.horizontal, 8).padding(.bottom, 8)
                }
                .frame(width: 110, height: 160)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { coverMenu }
            .accessibilityLabel("更换封面")
            VStack(alignment: .leading, spacing: 0) {
                Text(title.isEmpty ? book.title : title)
                    .font(YUEPkg621.serif(22)).foregroundStyle(Self.ink)
                    .lineLimit(2).minimumScaleFactor(0.8)
                if !author.isEmpty {
                    Text("\(author) ›").font(.system(size: 14)).foregroundStyle(Self.orange)
                        .lineLimit(1).padding(.top, 4)
                }
                TagFlow621(spacing: 6) {   // 621 标签行放不下自动换行
                    ForEach(["2:3 竖版", "JPG / PNG", "1200×1800"], id: \.self) { t in
                        Text(t).font(.system(size: 12)).foregroundStyle(Color(red: 125/255, green: 106/255, blue: 87/255))
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Self.card617) }
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                .padding(.top, 14).padding(.bottom, 8)
                Text("上传后自动裁切").font(.system(size: 12.5)).foregroundStyle(Self.sub)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // 617 封面来源 seg（包 .seg）：相册真选图 / 联网开弹窗 / 网页查找开大弹窗
    private var sourceSeg617: some View {
        HStack(spacing: 0) {
            PhotosPicker(selection: $photoItem, matching: .images, photoLibrary: .shared()) {
                segItem617("photo.on.rectangle", "相册", on: source617 == 0)
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture().onEnded { source617 = 0 })   // 621 点相册即置位
            Button { source617 = 1; openOnline() } label: {
                segItem617("globe", "联网", on: source617 == 1)
            }
            .buttonStyle(.plain)
            Button { source617 = 2; focus = nil; showWebLookup = true } label: {
                segItem617("magnifyingglass", "网页查找", on: source617 == 2)
            }
            .buttonStyle(.plain)
        }
        .padding(3)
        .background { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Self.orange.opacity(0.08)) }   // 621 平面 seg
    }

    private func segItem617(_ icon: String, _ text: String, on: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 15))
            Text(text).font(.system(size: 14, weight: on ? .semibold : .regular)).lineLimit(1)
        }
        .foregroundStyle(on ? .white : Color(red: 125/255, green: 106/255, blue: 87/255))
        .frame(maxWidth: .infinity).frame(height: 34)
        .background { if on { RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Self.orange) } }
        .contentShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
    }

    // 基本信息组卡：行高 52，标签 64，分隔左距 16（617 包 .row）
    private var basicCard: some View {
        VStack(spacing: 0) {
            fieldRow(label: "书名", prompt: "书名", text: $title, field: .title)
            separator
            fieldRow(label: "作者", prompt: "作者", text: $author, field: .author)
            separator
            fieldRow(label: "出版社", prompt: "未填写", text: $publisher, field: .publisher)   // 621 占位照包
        }
        .yuePkgGroup621()   // 621 包 .grp 平面组卡 + 双影
    }

    private var separator: some View {
        Rectangle().fill(Self.sep).frame(height: 1).padding(.leading, 16)
    }

    private func fieldRow(label: String, prompt: String,
                          text: Binding<String>, field: Field) -> some View {
        HStack(spacing: 0) {
            Text(label)
                .font(.system(size: 15)).foregroundStyle(Self.sub)
                .frame(width: 64, alignment: .leading)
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
                        .background { Circle().fill(Self.ink.opacity(0.18)) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除\(label)")
                .hit44(10)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .onTapGesture { focus = field }
    }

    // 621 简介横线纸：行高恒 25 与横线对齐（首线距顶 38），横线在编辑器内容层随滚动
    private var summaryCard: some View {
        ZStack(alignment: .topLeading) {
            RuledSummaryEditor621(text: $summary, focused: Binding(
                get: { focus == .summary },
                set: { on in
                    if on { focus = .summary }
                    else if focus == .summary { focus = nil }
                }))
            if summary.isEmpty {
                Text("写几句这本书讲什么…")
                    .font(.system(size: 14.5))
                    .foregroundStyle(Self.faint)
                    .padding(.leading, 16)
                    .padding(.top, 17)   // 与首行基线对齐（行盒 13+25）
                    .allowsHitTesting(false)
            }
        }
        .frame(height: 118)
        .yuePkgGroup621()   // 621 包 .grp 平面组卡 + 双影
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
                // 621 新图预览同 YUECover .cv：纯图左4右8+内高光+影0/8/16，无书脊渐变
                Color.clear
                    .overlay(Image(uiImage: img).resizable().scaledToFill())
                    .frame(width: 110, height: 160)
                    .overlay(alignment: .top) {
                        Rectangle().fill(Color.white.opacity(0.4)).frame(height: 1)
                    }
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 4,
                                                      bottomTrailingRadius: 8, topTrailingRadius: 8, style: .continuous))
                    .shadow(color: Color(red: 60/255, green: 40/255, blue: 20/255).opacity(0.22),
                            radius: 8, x: 0, y: 8)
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
        onlineQuery617 = queryText
        onlineExpanded584 = false; onlineDrag584 = 0; onlineListH599 = 0; onlineDragging592 = false; onlineClosing608 = false; onlineAtTop608 = true   // 608 重开不残留
        withAnimation(.easeOut(duration: 0.28)) { showOnline = true }
        startSearch621()
    }

    private func closeOnline() {
        guard !onlineClosing608 else { return }   // 608 滑出中不重复关，防延迟回调误关重开
        source617 = 0   // 621 关联网回位相册（转网页时随后置 2）
        cancelSearch621()
        withAnimation(.easeOut(duration: 0.25)) { showOnline = false }
    }

    /// 621 拖拽关闭落点：同 closeOnline 的回位/取消（动画已由拖拽完成）
    private func onlineDragClosed621() {
        showOnline = false
        source617 = 0
        cancelSearch621()
    }

    private func cancelSearch621() {
        searchTask621?.cancel(); searchTask621 = nil
        searchGen621 += 1   // 旧查结果作废
        searching = false
    }

    /// 621 查找中改词重查：取消旧查再发新查，不吞新词
    private func startSearch621(override617: String? = nil) {
        searchTask621?.cancel()
        searchGen621 += 1
        let gen = searchGen621
        searching = true
        searchTask621 = Task { await search(gen621: gen, override617: override617) }
    }

    private var queryText: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = t.isEmpty ? book.title : t
        let a = author.trimmingCharacters(in: .whitespacesAndNewlines)
        return a.isEmpty ? name : "\(name) · \(a)"
    }

    private var onlineLayer: some View {
        GeometryReader { geo in
            // 618 本弹窗在编辑 sheet 内，geo 底边已在 Home 指示条上方，
            // bottomPad610 再加一遍安全区底距把卡抬离屏底约76浮在中间；
            // 改卡底距 geo 底边 8（距屏底约42=Home34+8）贴底弹出
            let pad600: CGFloat = 8
            ZStack(alignment: .bottom) {
                Color(red: 48/255, green: 32/255, blue: 20/255).opacity(0.30)
                    .ignoresSafeArea()
                    .transition(.opacity)   // 592 暗幕单独淡，卡只滑
                    .onTapGesture { closeOnline() }
                // 610 卡底贴底/贴底栏上方，availH 扣差额（同 MusicSheet）
                onlineSheet(screenH: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom,
                            availH: geo.size.height)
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
        // 599 内容高=固定头尾 219+结果列表理想高；607 下拖整卡平移
        let natural = onlineListH599 > 0 ? onlineListH599 + 216 : 0
        return SheetH599.layout607(natural: natural, expanded: onlineExpanded584,
                                   drag: onlineDrag584, screenH: screenH, availH: availH)
    }

    private func onlineSheet(screenH: CGFloat, availH: CGFloat) -> some View {
        // 618 固定头尾实算 216（抓手25+题44+搜索42+副题39+页脚46
        // +底距20）；列表视口高显式 = 卡高-216，页脚钉卡底，
        // 不再靠 ScrollView 在 VStack 里自撑（真机空态卡截断、
        // 页脚下空一截）。自然高 = 216+列表理想高，空态约280
        // 小于屏高/3 约311 整卡收紧不留空。
        let layout618 = onlineLayout607(screenH: screenH, availH: availH)
        return VStack(spacing: 0) {
            Capsule()
                .fill(Self.ink.opacity(0.18))
                .frame(width: 38, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.top, 8).padding(.bottom, 12)
                .contentShape(Rectangle())
                .modifier(SheetDrag608(expanded: $onlineExpanded584, drag: $onlineDrag584,
                                       dragging: $onlineDragging592, closing: $onlineClosing608,
                                       natural: onlineListH599 + 216, screenH: screenH,
                                       onClose: { onlineDragClosed621() }))
            HStack(spacing: 10) {
                Text("联网查找").font(YUEPkg621.serif(22)).foregroundStyle(Self.ink)
                Spacer(minLength: 0)
                Button { closeOnline() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color(red: 125/255, green: 106/255, blue: 87/255))
                        .frame(width: 30, height: 30)
                        .background { Circle().fill(Self.ink.opacity(0.08)) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭联网查找")
                .hit44(7)
            }
            .padding(.bottom, 14)
            // 617 包 .srch 搜索胶囊：真实查询词，可改词回车重查
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 18)).foregroundStyle(Self.sub)   // 621 图标18
                TextField("书名 · 作者", text: $onlineQuery617)
                    .font(.system(size: 15)).foregroundStyle(Self.ink)
                    .submitLabel(.search)
                    .onSubmit { startSearch621(override617: onlineQuery617) }   // 621 查找中改词也重查
                if !onlineQuery617.isEmpty {
                    Button { onlineQuery617 = "" } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 18, height: 18)
                            .background { Circle().fill(Self.ink.opacity(0.18)) }
                    }
                    .buttonStyle(.plain).accessibilityLabel("清除搜索").hit44(10)
                }
            }
            .padding(.horizontal, 16).frame(height: 42)
            .background { Capsule().fill(Self.orange.opacity(0.08)) }   // 621 平面搜索胶囊
            Text(onlineSubtitle)
                .font(.system(size: 12.5)).foregroundStyle(Self.sub)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4).frame(height: 39)

            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    if searching {
                        // 617 包骨架行：转圈行 + 三行占位
                        HStack(spacing: 0) {
                            ProgressView().tint(Self.orange).frame(width: 16, height: 16).padding(.trailing, 10)
                            Text("正在查找…").font(.system(size: 16))   // 621 字16
                                .foregroundStyle(Color(red: 125/255, green: 106/255, blue: 87/255))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16).frame(height: 52)
                        ForEach(0..<3, id: \.self) { _ in
                            Rectangle().fill(Self.ink.opacity(0.08)).frame(height: 1)
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(Self.orange.opacity(0.12)).frame(width: 40, height: 56)
                                // 621 骨架线宽照包 70%/45%（占文字列宽），首线 mt8
                                GeometryReader { g in
                                    VStack(alignment: .leading, spacing: 8) {
                                        Capsule().fill(Self.orange.opacity(0.12))
                                            .frame(width: g.size.width * 0.70, height: 11)
                                            .padding(.top, 8)
                                        Capsule().fill(Self.orange.opacity(0.12))
                                            .frame(width: g.size.width * 0.45, height: 11)
                                    }
                                }
                                .frame(height: 38)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 10)
                        }
                    } else if searched && candidates.isEmpty {
                        statusRow("没有找到匹配的书目，可以改改书名或作者再试。", icon: "book.closed")
                    } else {
                        ForEach(Array(candidates.enumerated()), id: \.element.id) { i, c in
                            if i > 0 { Rectangle().fill(Self.sep).frame(height: 1).padding(.leading, 16) }
                            candidateCard(c)
                        }
                    }
                }
                .yuePkgGroup621()   // 621 包 .grp 平面组卡 + 双影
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
                                   natural: onlineListH599 + 216, screenH: screenH,
                                   contentMode: true, scrollAtTop: onlineAtTop608,
                                   onClose: { onlineDragClosed621() }))
            .frame(height: max(0, layout618.height - 216))

            Button {
                closeOnline()
                Task {
                    try? await Task.sleep(for: .milliseconds(300))
                    source617 = 2
                    showWebLookup = true
                }
            } label: {
                HStack(spacing: 2) {
                    Text("没找到想要的？").foregroundStyle(Self.sub)
                    Text("试试网页查找 ›").fontWeight(.semibold).foregroundStyle(Self.orange)
                }
                .font(.system(size: 13.5))
                .frame(maxWidth: .infinity).frame(height: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 20)   // 600 内容底距 20
        .frame(height: layout618.height, alignment: .top)
        .background {
            // 621 包 .sheet2 平面奶油底圆角28 + 噪点，无玻璃折射
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Self.bg617)
                Image(uiImage: YUEPkg621.noiseTile621).resizable(resizingMode: .tile)
                    .opacity(0.5)
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))   // 607 内容裁进卡框
        .shadow(color: Color(red: 40/255, green: 25/255, blue: 10/255).opacity(0.20), radius: 15, y: -10)   // 621 影 0/-10/30
        .offset(y: layout618.offsetY)
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    // 621 副题文案照包恒定，不随查找状态变
    private var onlineSubtitle: String { "点一条结果，应用它的封面、简介和出版社" }

    private func statusRow(_ text: String, icon: String) -> some View {
        HStack(spacing: 12) {
            if searching { ProgressView().tint(Self.orange) }
            else { Image(systemName: icon).foregroundStyle(Self.sub) }
            Text(text).font(.system(size: 14)).foregroundStyle(Self.sub)
                .multilineTextAlignment(.leading).lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 64)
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
                    Text(s).font(.system(size: 12.5)).foregroundStyle(Color(red: 125/255, green: 106/255, blue: 87/255))
                        .lineLimit(2).multilineTextAlignment(.leading)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            Button {
                applyAndClose621(c)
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
        .padding(.horizontal, 16).padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture { applyAndClose621(c) }   // 621 整行可点应用（同「应用」钮）
        .accessibilityAddTraits(.isButton)
    }

    /// 40×56 封面（617 包骨架 .sq 同尺寸），有封面图就盖上
    private func candidateThumb(_ c: YUEMetadataCandidate) -> some View {
        ZStack(alignment: .leading) {
            Color(hex: YUEBookParser.stableColor(for: c.title))
            AsyncImage(url: c.coverURL) { phase in
                if let img = phase.image { img.resizable().scaledToFill() }
                else { Color.clear }
            }
            .frame(width: 40, height: 56).clipped()
            Color.black.opacity(0.14).frame(width: 3)
        }
        .frame(width: 40, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    // MARK: 动作

    private func search(gen621 gen: Int, override617: String? = nil) async {
        let o = override617?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = await YUEMetadataFetcher.search(title: o.isEmpty ? (t.isEmpty ? book.title : t) : o,
                                                     author: o.isEmpty ? author : "",
                                                     originalTitle: YUEZhFold.originalTitle(in: summary) ?? YUEZhFold.originalTitle(in: book.summary))
        // 621 已被新词取消/取代的旧查不写回、不关查找态
        guard gen == searchGen621, !Task.isCancelled else { return }
        candidates = result
        searching = false
        searched = true
    }

    /// 621 应用入口同步占位：整行点按与「应用」钮即使双触发也只应用一次
    private func applyAndClose621(_ c: YUEMetadataCandidate) {
        guard applyingID == nil else { return }
        applyingID = c.id
        Task {
            await apply(c)
            closeOnline()
        }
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

// MARK: - 621 标签换行布局

/// 标签胶囊一行放不下时换到下一行（行列间距同为 spacing）
private struct TagFlow621: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let sz = v.sizeThatFits(.unspecified)
            if x > 0, x + sz.width > maxW {
                widest = max(widest, x - spacing); x = 0; y += rowH + spacing; rowH = 0
            }
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
        widest = max(widest, x > 0 ? x - spacing : 0)
        return CGSize(width: proposal.width ?? widest, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for v in subviews {
            let sz = v.sizeThatFits(.unspecified)
            if x > 0, x + sz.width > bounds.width {
                x = 0; y += rowH + spacing; rowH = 0
            }
            v.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y),
                    anchor: .topLeading, proposal: ProposedViewSize(sz))
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}

// MARK: - 621 简介横线纸编辑器

/// 行高恒 25（段落 minimum/maximumLineHeight），横线画在内容层子视图里随文字滚动，
/// 首线距内容顶 38（上内距 13 + 首行盒 25），其后每 25 一线，棕 12%。
private struct RuledSummaryEditor621: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool

    private static var attrs: [NSAttributedString.Key: Any] {
        let para = NSMutableParagraphStyle()
        para.minimumLineHeight = 25
        para.maximumLineHeight = 25
        para.lineBreakMode = .byWordWrapping
        return [.font: UIFont.systemFont(ofSize: 14.5),
                .foregroundColor: UIColor(red: 48/255, green: 40/255, blue: 32/255, alpha: 1),
                .paragraphStyle: para]
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> RuledTextView621 {
        let tv = RuledTextView621()
        tv.delegate = context.coordinator
        tv.backgroundColor = .clear
        tv.isOpaque = false
        tv.font = UIFont.systemFont(ofSize: 14.5)
        tv.textColor = UIColor(red: 48/255, green: 40/255, blue: 32/255, alpha: 1)
        tv.tintColor = UIColor(red: 152/255, green: 97/255, blue: 59/255, alpha: 1)
        tv.typingAttributes = Self.attrs
        tv.attributedText = NSAttributedString(string: text, attributes: Self.attrs)
        tv.textContainerInset = UIEdgeInsets(top: 13, left: 11, bottom: 13, right: 11)
        tv.textContainer.lineFragmentPadding = 5   // 正文左距 16，与占位对齐
        tv.showsVerticalScrollIndicator = false
        tv.keyboardDismissMode = .interactive
        tv.accessibilityLabel = "简介"
        return tv
    }

    func updateUIView(_ tv: RuledTextView621, context: Context) {
        context.coordinator.parent = self
        if tv.text != text {   // 外部写回（联网/网页应用简介）
            tv.attributedText = NSAttributedString(string: text, attributes: Self.attrs)
        }
        if focused, !tv.isFirstResponder {
            DispatchQueue.main.async { tv.becomeFirstResponder() }
        } else if !focused, tv.isFirstResponder {
            tv.resignFirstResponder()
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: RuledSummaryEditor621
        init(_ parent: RuledSummaryEditor621) { self.parent = parent }
        func textViewDidChange(_ tv: UITextView) { parent.text = tv.text }
        func textViewDidBeginEditing(_ tv: UITextView) { if !parent.focused { parent.focused = true } }
        func textViewDidEndEditing(_ tv: UITextView) { if parent.focused { parent.focused = false } }
    }
}

private final class RuledTextView621: UITextView {
    private let lines = RuledLinesView621()

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        lines.isUserInteractionEnabled = false
        lines.backgroundColor = .clear
        lines.isOpaque = false
        insertSubview(lines, at: 0)   // 内容层最底，随滚动跟文字走
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let f = CGRect(x: 0, y: 0, width: bounds.width,
                       height: max(bounds.height, contentSize.height))
        if lines.frame != f {
            lines.frame = f
            lines.setNeedsDisplay()
        }
    }
}

private final class RuledLinesView621: UIView {
    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.setStrokeColor(UIColor(red: 152/255, green: 97/255, blue: 59/255, alpha: 0.12).cgColor)
        ctx.setLineWidth(1)
        var y: CGFloat = 38   // 首线距顶 38，其后行高 25 一线
        while y <= bounds.height {
            ctx.move(to: CGPoint(x: 0, y: y + 0.5))
            ctx.addLine(to: CGPoint(x: bounds.width, y: y + 0.5))
            y += 25
        }
        ctx.strokePath()
    }
}
