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

// 961 frontend 崩溃避让：View struct 不再标 @MainActor（body 本就主线程，model 类保留）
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
    @State private var searchError933: String? = nil   // 933 断网不再空白/装没找到
    @State private var applyingID: UUID?
    @State private var saving = false
    @State private var message: String?

    @State private var confirmDiscard937 = false   // 937 取消时有未保存改动先确认，不静默丢
    @State private var showOnline = false
    // 1.23.584 联网查找弹窗先弹三分之一、抓手上拖展开
    @State private var showWebLookup = false
    @State private var source617 = 0          // 617 封面来源 seg：0相册 1联网 2网页查找
    @State private var onlineQuery617 = ""    // 617 联网弹窗搜索胶囊（可改词重查）
    @State private var searchTask621: Task<Void, Never>?   // 621 查找中改词：取消旧查、代次防旧结果覆盖
    @State private var searchGen621 = 0
    @FocusState private var focus: Field?
    enum Field: Hashable { case title, author, publisher, summary }

    // 滚动锁：聚焦输入/键盘弹出时页面不被系统自动滚动
    // 834 锁值放非观察引用盒：原 @State 每帧滚动都改 lockedY/userScrolling，
    // 整页重绘连带 TextField/UITextView 更新，选区被重置跳掉没法复制
    @State private var scrollPos = ScrollPosition(edge: .top)
    private final class ScrollLock834 { var lockedY: CGFloat = 0; var userScrolling = false }
    @State private var scrollLock834 = ScrollLock834()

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

    // 958 内联 Binding 抽显式类型计算属性（减 body 类型推断负担，逻辑不变）
    private var messageBinding958: Binding<Bool> {
        Binding<Bool>(get: { message != nil }, set: { if !$0 { message = nil } })
    }

    // 958 内联 Binding 抽显式类型计算属性（逻辑不变）
    private var summaryFocusBinding958: Binding<Bool> {
        Binding<Bool>(get: { focus == .summary },
                      set: { on in
                          if on { focus = .summary }
                          else if focus == .summary { focus = nil }
                      })
    }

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
        // 937 有未保存改动时下滑关 sheet 不静默丢改动（走「取消」确认放弃）
        .interactiveDismissDisabled(isDirty937)
        .confirmationDialog("放弃未保存的改动？", isPresented: $confirmDiscard937, titleVisibility: .visible) {
            Button("放弃改动", role: .destructive) { dismiss() }
            Button("继续编辑", role: .cancel) {}
        } message: {
            Text("书名、作者、出版社、简介或封面的改动还没保存，放弃后不会写回书架。")
        }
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
        // 834 不再监听键盘高度改 @State：长按选字唤起键盘时整页重绘会打掉选区；
        // C路834 底部留白随 focus 有无切换（选字时 focus 已定不切换），无键盘不留340空白
        .alert("提示", isPresented: messageBinding958) {
            Button("好") { message = nil }
        } message: { Text(message ?? "") }
        .sheet(isPresented: $showWebLookup, onDismiss: { source617 = 0 }) {   // 621 关网页回位相册
            let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
            YUEWebLookupView(query: t.isEmpty ? book.title : t,
                             current: YUEWebLookupFill(title: title, author: author, publisher: publisher, summary: summary),
                             accent: Self.orange) { fill in applyWeb(fill) }
                .environment(\.colorScheme, .light)
                .dynamicTypeSize(.large)
                .sheetSize623(.large)   // 623 网页查找整页 large（清底/隐抓手保留整页设计）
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
            Button { if isDirty937 { confirmDiscard937 = true } else { dismiss() } } label: {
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
                .buttonStyle(.plain).hit44(5)   // 663 完成胶囊34扩命中区
            }
        }
        .padding(.horizontal, 16)   // 626 左右统一16，安全区顶+6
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
        .contentMargins(.bottom, focus == nil ? 0 : 340, for: .scrollContent)   // C路834 留白只在键盘起时给，无键盘不留340空白（原固定340）
        .scrollPosition($scrollPos)
        .onScrollPhaseChange { _, phase in scrollLock834.userScrolling = phase.isScrolling }
        .onScrollGeometryChange(for: CGFloat.self) { g in
            g.contentOffset.y + g.contentInsets.top
        } action: { _, y in
            if scrollLock834.userScrolling || focus == nil || showOnline {
                scrollLock834.lockedY = y
            } else if abs(y - scrollLock834.lockedY) > 0.5 {
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { scrollPos.scrollTo(y: scrollLock834.lockedY) }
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
            .buttonStyle(.plain).hit44(5)   // 663 封面来源 seg34扩命中区
            .simultaneousGesture(TapGesture().onEnded { source617 = 0 })   // 621 点相册即置位
            Button { source617 = 1; openOnline() } label: {
                segItem617("globe", "联网", on: source617 == 1)
            }
            .buttonStyle(.plain).hit44(5)   // 663 封面来源 seg34扩命中区
            Button { source617 = 2; focus = nil; showWebLookup = true } label: {
                segItem617("magnifyingglass", "网页查找", on: source617 == 2)
            }
            .buttonStyle(.plain).hit44(5)   // 663 封面来源 seg34扩命中区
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
                .contentShape(Rectangle())
                .onTapGesture { focus = field }   // 834 只标签点按聚焦，整行 tap 会抢长按选字、松手重置选区
            TextField("", text: text,
                      prompt: Text(prompt).foregroundColor(Self.faint)).tint(.textSelection833)
                .font(.system(size: 16))
                .foregroundStyle(Self.ink)
                .focused($focus, equals: field)
                .submitLabel(.next)
                .onSubmit { advance(from: field) }
            if !text.wrappedValue.isEmpty {
                Button { text.wrappedValue = "" } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(Color(red: 125/255, green: 106/255, blue: 87/255))   // 809 清除×原白字压ink18%浅圆=白压白，改深棕灰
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
    }

    // 621 简介横线纸：行高恒 25 与横线对齐（首线距顶 38），横线在编辑器内容层随滚动
    private var summaryCard: some View {
        ZStack(alignment: .topLeading) {
            RuledSummaryEditor621(text: $summary, focused: summaryFocusBinding958)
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

    /// 937 草稿与原书有无差异（取消/下滑关时据此确认，不静默丢改动）
    private var isDirty937: Bool {
        hasCoverChange
            || title != book.title
            || author != book.author
            || publisher != (book.publisher ?? "")
            || summary != (book.summary ?? "")
    }

    /// 预览：新图片 / 默认封面 / 当前封面（详情页同款 YUECover）
    // 961 frontend 崩溃避让：switch+关联值+嵌套条件不再走 ViewBuilder，AnyView 写死（同 Gate 口径）
    private var coverPreview: AnyView {
        switch coverChange {
        case .image(let data):
            if let img = UIImage(data: data) {
                return AnyView(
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
                            radius: 8, x: 0, y: 8))
            }
            return AnyView(YUECover(book: previewBook))
        case .restoreDefault:
            return AnyView(YUECover(book: defaultCoverBook))
        case .unchanged:
            return AnyView(YUECover(book: previewBook))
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
        withAnimation(.easeOut(duration: 0.28)) { showOnline = true }
        startSearch621()
    }

    private func closeOnline() {
        source617 = 0   // 621 关联网回位相册（转网页时随后置 2）
        cancelSearch621()
        withAnimation(.easeOut(duration: 0.25)) { showOnline = false }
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
        searchError933 = nil
        searchTask621 = Task { await search(gen621: gen, override617: override617) }
    }

    private var queryText: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = t.isEmpty ? book.title : t
        let a = author.trimmingCharacters(in: .whitespacesAndNewlines)
        return a.isEmpty ? name : "\(name) · \(a)"
    }

    private var onlineLayer: some View {
        // 623 联网查找改系统 sheet .fixed（固定 62% 可上拉 large，结果
        // 列表内部滚动、加载中高度不变），奶油底+噪点保留
        SystemSheet623(size: .fixed, background: {
            ZStack {
                Color.paperBG623
                Image(uiImage: YUEPkg621.noiseTile621).resizable(resizingMode: .tile).opacity(0.5)
            }.ignoresSafeArea()
        }, onClose: { closeOnline() }) {
            onlineSheet.dynamicTypeSize(.large)
        }
    }

    private var onlineSheet: some View {
        VStack(spacing: 0) {
            onlineHeader958
            onlineSearch958

            onlineResults958

            onlineWebLookup958
        }
        .padding(.horizontal, 18)
        .padding(.top, 20)
        .padding(.bottom, 20)   // 600 内容底距 20
    }

    // 958 拆大 onlineSheet 避 swift-frontend 崩：以下各段原样搬出，布局/颜色/功能不变
    private var onlineHeader958: some View {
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
    }

    private var onlineSearch958: some View {
        // 966 修 opaque 无 return：原两并列顶层表达式（胶囊+副标题）包 VStack(spacing:0)，原在 spacing:0 的 VStack 内，布局不变
        VStack(spacing: 0) {
        // 617 包 .srch 搜索胶囊：真实查询词，可改词回车重查
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 18)).foregroundStyle(Self.sub)   // 621 图标18
            TextField("书名 · 作者", text: $onlineQuery617).tint(.textSelection833)
                .tapBlankDismissKeyboard801()   // 801 点空白收键盘
                .font(.system(size: 15)).foregroundStyle(Self.ink)
                .submitLabel(.search)
                .onSubmit { startSearch621(override617: onlineQuery617) }   // 621 查找中改词也重查
            if !onlineQuery617.isEmpty {
                Button { onlineQuery617 = "" } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color(red: 125/255, green: 106/255, blue: 87/255))   // 809 同上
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
        }
    }

    private var onlineResults958: some View {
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
                } else if let searchError933 {
                    VStack(spacing: 10) {
                        statusRow("联网查找失败：\(searchError933)。检查网络后重试。", icon: "wifi.slash")
                        retryOnline933
                    }
                } else if searched && candidates.isEmpty {
                    VStack(spacing: 10) {
                        statusRow("没有找到匹配的书目，可以改改书名或作者再试。", icon: "book.closed")
                        retryOnline933
                    }
                } else {
                    ForEach(Array(candidates.enumerated()), id: \.element.id) { i, c in
                        if i > 0 { Rectangle().fill(Self.sep).frame(height: 1).padding(.leading, 16) }
                        candidateCard(c)
                    }
                }
            }
            .yuePkgGroup621()   // 621 包 .grp 平面组卡 + 双影
        }
        .scrollIndicators(.hidden)
    }

    private var onlineWebLookup958: some View {
        Button {
            closeOnline()
            Task {
                try? await Task.sleep(for: .milliseconds(450))   // 623 等 sheet 收完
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

    private var retryOnline933: some View {
        Button("重新查找") { startSearch621(override617: onlineQuery617) }
            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 20).frame(height: 40)
            .background(Self.orange, in: Capsule()).buttonStyle(.plain).hit44(2)
            .padding(.bottom, 12)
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
            .disabled(applyingID != nil).hit44(6)   // 663 应用胶囊32扩命中区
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
        let result = await YUEMetadataFetcher.searchDetailed933(
            title: o.isEmpty ? (t.isEmpty ? book.title : t) : o,
            author: o.isEmpty ? author : "",
            originalTitle: YUEZhFold.originalTitle(in: summary) ?? YUEZhFold.originalTitle(in: book.summary))
        // 621 已被新词取消/取代的旧查不写回、不关查找态
        guard gen == searchGen621, !Task.isCancelled else { return }
        candidates = result.list
        searchError933 = result.error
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
        var coverFailed933 = false
        if let url = c.coverURL {
            if let data = await YUEMetadataFetcher.downloadImage(url) {
                coverChange = .image(data)
                applied.append("封面")
            } else { coverFailed933 = true }
        }
        if let s = c.summary, !s.isEmpty { summary = s; applied.append("简介") }
        if let p = c.publisher, !p.isEmpty { publisher = p; applied.append("出版社") }
        // 933 封面下载失败不再静默（其余填了也说清）
        if coverFailed933 {
            message = applied.isEmpty ? "封面下载失败，请检查网络后重试"
                                      : "封面下载失败，其余已填入"
        } else if applied.isEmpty { message = "这一项没有可用的封面、简介或出版社" }
    }

    private func save() {
        var b = library.books.first { $0.id == book.id } ?? book
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // 937 书名清空原静默保留旧名像没保存成功；明说拦截，其余改动也不先写一半
        guard !t.isEmpty else { message = "书名不能为空，填好书名后再点「完成」。"; return }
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
        tv.tintColor = .systemBlue   // 833 简介选区深蓝，棕 tint 压奶油卡看不见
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
        // 834 编辑中绝不回写 attributedText（会清选区）；外部写回也保选区位置
        if tv.text != text, !tv.isFirstResponder {
            let sel = tv.selectedRange
            tv.attributedText = NSAttributedString(string: text, attributes: Self.attrs)
            let loc = min(sel.location, (text as NSString).length)
            tv.selectedRange = NSRange(location: loc, length: 0)
        }
        // 834 只在焦点真变化时动 first responder，重复 update 不碰（防选区跳掉）
        if focused != context.coordinator.lastFocused834 {
            context.coordinator.lastFocused834 = focused
            if focused, !tv.isFirstResponder {
                DispatchQueue.main.async { tv.becomeFirstResponder() }
            } else if !focused, tv.isFirstResponder {
                tv.resignFirstResponder()
            }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: RuledSummaryEditor621
        var lastFocused834 = false
        init(_ parent: RuledSummaryEditor621) { self.parent = parent }
        func textViewDidChange(_ tv: UITextView) { parent.text = tv.text }
        func textViewDidBeginEditing(_ tv: UITextView) { lastFocused834 = true; if !parent.focused { parent.focused = true } }
        func textViewDidEndEditing(_ tv: UITextView) { lastFocused834 = false; if parent.focused { parent.focused = false } }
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
