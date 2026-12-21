import SwiftUI
import CoreImage

// 页面 2：书籍详情 —— 封面、出版社、简介、进度、目录，点任意章节直接读
// 1.23.444 书籍主页真入口按定版图改：奶油暖底 + 深棕字，返回 /「书籍详情」/ 编辑，
// 头部玻璃大卡（左 2:3 封面盖略大玻璃框、右格式/出版社胶囊、衬线书名、作者、简介、真实统计），
// 琥珀「继续阅读」大胶囊（无播放钮，评分/人数无数据不写）；
// 1.23.482 继续阅读胶囊右侧加心形收藏圆钮（真功能：toggleFavorite 持久化，
// 收藏后进主页「我的收藏」层与收藏页；实心琥珀=已收藏，空心=未收藏）。
// 已读进度线，目录默认从正在读章列 5 章、可查看全部，当前章蜜桃高亮、章节旁播放圆钮。
// 液态玻璃 2.0：.glass（Glass.clear）在内容之下，封面盖在略大玻璃框之上不被折射。
// 491 章节名显示清理（§ 等首尾装饰符号剥掉，YUEChapterTitle491）；顶栏奶油玻璃底衬 564 已去掉，背景透到顶。
// 532 详情清单：简介13无衬线2行、平面封面112×168、按钮/爱心52等高、删重复时长、目录统一、底栏遮罩。
// 617 按 9_书籍详情.html 全替换（无 !important/zoom）：底 #F4EBDD、封面模糊晕高460
// opacity.4、卡 #E9DCC8 圆角16 内边距16、封面112×164 圆角4/8、题25衬线、作者15棕、
// 格式签描边、简介12.5两行、统计三格、继续钮高60圆角30棕+心形60×60圆角20、
// 进度条高4、目录题19衬线、章行序号34圆角10/题15.5衬线/播放34圆；功能全保留。
// 620 逐项对照 9.html 补齐：sepia(.45) 封面晕、全页噪点纹理（body:before）、
// 头部/目录卡与继续/心形改平面卡（.card/.grp 内高光+双影，去玻璃折射）、
// 字距行高/统计空格/展开与查看全部字形照包；章节序号取标题数字（前置页不占号）、
// 继续副题只留章名去重、滚动底距130、当前行前后分隔线隐藏（.cr.now）。
// 621 小项：衬线包字体、封面重复 clip/高光/影删（YUECover 自带）、统计竖线 margin6 居中、
// 章节播放图标16、目录默认 4 章 + 查看全部。
struct YUEBookDetailView: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let book: YUEBook
    var onRead: (YUEBook) -> Void

    @State private var summaryExpanded = false
    @State private var tocExpanded = false
    @State private var editing = false
    /// 标题区淡入（减弱动态效果时只淡入不位移）
    @State private var shown = false
    @State private var backdropImg617: UIImage?

    // 1.23.444 奶油定版配色（与电子书主页 YUEPhoneHome 一致）
    private static let ink = Color(red: 48/255, green: 40/255, blue: 32/255)       // #302820
    private static let sub = Color(red: 141/255, green: 122/255, blue: 102/255)   // #8D7A66
    private static let introInk = Color(red: 125/255, green: 106/255, blue: 87/255) // #7D6A57
    private static let amber = Color(red: 152/255, green: 97/255, blue: 59/255)   // #98613B
    private static let light617 = Color(red: 181/255, green: 138/255, blue: 85/255) // #B58A55
    private static let card617 = Color(red: 233/255, green: 220/255, blue: 200/255) // #E9DCC8
    private static let bg617 = Color(red: 244/255, green: 235/255, blue: 221/255)   // #F4EBDD
    private static let shadowBrown620 = Color(red: 80/255, green: 55/255, blue: 30/255) // rgba(80,55,30,*)

    /// 620 包 body:before 噪点平铺图：180x180 棕色细噪点（feTurbulence 近似，确定性生成只做一次）
    private static let noiseTile620: UIImage = {
        let size = CGSize(width: 180, height: 180)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            var seed: UInt64 = 0x9E3779B97F4A7C15
            func rnd() -> CGFloat {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat((seed >> 33) & 0xFFFF) / 65535
            }
            for _ in 0..<9000 {
                let a = 0.09 * (0.35 + 0.65 * rnd())
                ctx.cgContext.setFillColor(UIColor(red: 0.35, green: 0.25, blue: 0.15, alpha: a).cgColor)
                ctx.cgContext.fill(CGRect(x: rnd() * 180, y: rnd() * 180, width: 1, height: 1))
            }
        }
    }()

    /// 620 包 .dbg filter blur(40) sepia(.45) saturate(1.2)：blur 在视图层，sepia+饱和预处理一次
    private static func sepia620(_ img: UIImage) -> UIImage {
        guard let ci = CIImage(image: img),
              let sepia = CIFilter(name: "CISepiaTone", parameters: [kCIInputImageKey: ci, kCIInputIntensityKey: 0.45]),
              let out1 = sepia.outputImage,
              let sat = CIFilter(name: "CIColorControls", parameters: [kCIInputImageKey: out1, kCIInputSaturationKey: 1.2]),
              let out2 = sat.outputImage,
              let cg = CIContext(options: [.useSoftwareRenderer: false]).createCGImage(out2, from: out2.extent)
        else { return img }
        return UIImage(cgImage: cg, scale: img.scale, orientation: img.imageOrientation)
    }

    /// 书库里的最新版本（编辑后标题 / 封面 / 简介立即刷新）；书被删时退回传入的副本
    private var current: YUEBook { library.books.first { $0.id == book.id } ?? book }
    private var isPhone: Bool { sizeClass != .regular }

    var body: some View {
        let book = current
        GeometryReader { g in
            ScrollView(.vertical) {
                page(book, width: max(0, min(g.size.width - 36, 640)))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 18)
                    .padding(.bottom, 130) // 620 包 main 底距110，App 底栏胶囊+安全区更高，130 末行不被压住
            }
            .scrollIndicators(.hidden)
        }
        .background { detailBackdrop617(book) }
        .foregroundStyle(Self.ink)
        .modifier(DetailChrome(isPhone: isPhone,
                               back: { dismiss() }, edit: { editing = true }))
        .sheet(isPresented: $editing) {
            YUEEditBookInfoView(book: current).environmentObject(library).sheetSize623(.large)
        }
        // 1.23.487 作者页走 value 链接 + 栈根 YUEAuthorRoute 单份注册，本页不注册 destination
        .onAppear { if !shown { shown = true } }
        .tint(Self.amber)
        .environment(\.colorScheme, .light)
    }

    /// 617 包 .dbg：封面模糊40+sepia 顶部晕高460 opacity.4，30% 后渐隐到底色；
    /// 无封面图时纯底 #F4EBDD（不造假图）。封面只查缓存，后台读。
    private func detailBackdrop617(_ book: YUEBook) -> some View {
        ZStack(alignment: .top) {
            Self.bg617
            if let img = backdropImg617 {
                Image(uiImage: img).resizable().scaledToFill()
                    .frame(height: 460).frame(maxWidth: .infinity)
                    .clipped()
                    .blur(radius: 40) // sepia(.45)+saturate(1.2) 已在 sepia620 预处理
                    .opacity(0.4)
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.3),
                                                  .init(color: .clear, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
            }
            // 620 包 body:before 全页噪点：180 平铺、opacity.5、棕色 alpha.09，盖在底与封面晕上、内容之下
            Image(uiImage: Self.noiseTile620).resizable(resizingMode: .tile)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(0.5)
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
        .task(id: book.coverURL?.path) {
            var raw = YUECoverArt.cachedImage(for: book)
            if raw == nil { raw = await YUECoverArt.loadImage(for: book) }
            backdropImg617 = raw.map(Self.sepia620)
        }
    }

    private func page(_ book: YUEBook, width: CGFloat) -> some View {
        VStack(spacing: 0) {
            headerCard(book, width: width)
                .staggerIn(shown, 0, reduceMotion)
            readSection(book)
                .staggerIn(shown, 1, reduceMotion)
            tocSection(book)
                .staggerIn(shown, 2, reduceMotion)
        }
        .frame(width: width)
    }

    // MARK: 头部玻璃大卡：左封面，右胶囊 / 书名 / 作者 / 简介，底部真实统计

    private func headerCard(_ book: YUEBook, width: CGFloat) -> some View {
        let coverW: CGFloat = isPhone ? min(112, width * 0.313) : 118 // 617 封面112×164
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                cover(book, width: coverW)
                VStack(alignment: .leading, spacing: 0) {
                    Text(book.title)
                        .font(YUEPkg621.serif(25))
                        .lineSpacing(1) // 620 包 .dt line-height1.2
                        .lineLimit(3)
                        .minimumScaleFactor(0.7)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    authorLine(book).padding(.top, 6)
                    metaChip(book).padding(.top, 10)
                    introBlock(book).padding(.top, 10)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            statsRow(book).padding(.top, 14)
                .overlay(alignment: .top) { Rectangle().fill(Self.ink.opacity(0.10)).frame(height: 1) }
                .padding(.top, 16)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Self.card617) }
        .overlay(alignment: .top) { // 620 包 .card inset 0 1px 0 rgba(255,255,255,.55)
            Rectangle().fill(.white.opacity(0.55)).frame(height: 1).padding(.horizontal, 16)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: Self.shadowBrown620.opacity(0.06), radius: 1.5, y: 2)
        .shadow(color: Self.shadowBrown620.opacity(0.10), radius: 10, y: 8)
    }

    /// 617 封面112×164（包 .cv）；621 clip左4右8/内高光/影由 YUECover 自带，不重复
    private func cover(_ book: YUEBook, width: CGFloat) -> some View {
        YUECover(book: book)
            .frame(width: width, height: width * 164 / 112)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(book.title)封面")
    }

    /// 分类胶囊：只写真实的格式与出版社（有才显示），不编流派
    private func metaChip(_ book: YUEBook) -> some View {
        let publisher = book.publisher?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let text = publisher.isEmpty ? book.format.displayName : "\(book.format.displayName) · \(publisher)"
        return Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Self.amber)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 10).padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Self.amber.opacity(0.30), lineWidth: 1))
    }

    // MARK: 作者（可点进作者页；多人先选一位；没有可识别人名时纯文字）

    @ViewBuilder private func authorLine(_ book: YUEBook) -> some View {
        let author = book.author.trimmingCharacters(in: .whitespacesAndNewlines)
        if !author.isEmpty {
            let names = YUEZhFold.people(book.author)
            if names.isEmpty {
                Text(author)
                    .font(.system(size: 15))
                    .foregroundStyle(Self.amber)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            } else if names.count == 1 {
                NavigationLink(value: YUEAuthorRoute(name: names[0])) { authorLabel(author, chevron: "chevron.right") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("作者 \(author)，查看作者页").hit44(10)   // 663 作者行24扩命中区
            } else {
                // 作者 + 译者等多人：点了先选是哪一位
                Menu {
                    ForEach(names, id: \.self) { n in
                        NavigationLink(n, value: YUEAuthorRoute(name: n))
                    }
                } label: { authorLabel(author, chevron: "chevron.down") }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .accessibilityLabel("作者 \(author)，选择一位查看作者页").hit44(10)   // 663 作者行24扩命中区
            }
        }
    }

    private func authorLabel(_ author: String, chevron: String) -> some View {
        HStack(spacing: 4) {
            Text(author)
                .font(.system(size: 15))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.leading)
            if chevron == "chevron.right" {
                Text("›").font(.system(size: 15)) // 620 包 .da 内文 ›
            } else {
                Image(systemName: chevron)
                    .font(.caption2.weight(.semibold))
            }
        }
        .foregroundStyle(Self.amber)
        .frame(minHeight: 24, alignment: .leading)
        .contentShape(Rectangle())
    }

    // MARK: 简介 / 开篇（默认 4 行，展开 / 收起）

    @ViewBuilder private func introBlock(_ book: YUEBook) -> some View {
        if let intro = introText(book) {
            let long = intro.text.count > 36 || intro.text.contains("\n")
            VStack(alignment: .leading, spacing: 0) {
                if intro.title == "开篇" {
                    Text("开篇")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Self.amber)
                }
                Text(intro.text)
                    .font(.system(size: 12.5))
                    .lineSpacing(5) // 620 包 .di line-height1.6
                    .foregroundStyle(Self.introInk)
                    .lineLimit(summaryExpanded ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if long {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { summaryExpanded.toggle() }
                    } label: {
                        Text(summaryExpanded ? "收起 ⌃" : "展开 ⌄") // 620 包 .dm 字形
                        .font(.system(size: 12.5))
                        .foregroundStyle(Self.amber)
                        .padding(.top, 4) // 620 包 .dm margin-top4
                        .padding(.bottom, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(summaryExpanded ? "收起简介" : "展开简介").hit44(10)   // 663 展开/收起小字扩命中区
                }
            }
        }
    }

    /// 有简介显示「简介」；没有时显示正文前 120 字作为「开篇」（PDF 无正文文本则不显示）
    private func introText(_ book: YUEBook) -> (title: String, text: String)? {
        if let s = book.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return ("简介", s)
        }
        // EPUB 第一节常是封面 / 扉页，跳过太短的
        var firstShort: String?
        var body: String?
        for chapter in book.chapters {
            let text = chapter.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.count >= 40 { body = text; break }
            if firstShort == nil, !text.isEmpty { firstShort = text }
        }
        guard let body = body ?? firstShort else { return nil }
        let flat = body.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{3000}"))) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !flat.isEmpty else { return nil }
        return ("开篇", flat.count > 120 ? String(flat.prefix(120)) + "…" : flat)
    }

    // MARK: 真实统计：总章节或总页数 / 总字数（PDF 为目录条数）/ 预计或还剩时长

    private func statsRow(_ book: YUEBook) -> some View {
        let p = library.progress(of: book)
        let pct = library.percent(of: book)
        let minutes = library.minutesLeft(of: book)
        return HStack(alignment: .center, spacing: 0) {   // 621 竖线 margin6 且整行居中对齐
            if book.format == .pdf {
                stat(icon: "doc.text", value: "\(book.pageCount ?? 0) 页", label: "总页数")
                statDivider
                stat(icon: "list.bullet", value: book.chapters.isEmpty ? "—" : "\(book.chapters.count) 条", label: "目录")
            } else {
                stat(icon: "list.bullet", value: "\(book.chapters.count) 章", label: "总章节")
                statDivider
                stat(icon: "text.alignleft",
                     value: book.wordCount > 0 ? wordStat620(book.wordCount) : "—",
                     label: "总字数")
            }
            statDivider
            if pct >= 0.999 {
                stat(icon: "checkmark.circle", value: "已读完", label: "阅读状态")
            } else if minutes > 0 {
                stat(icon: "clock", value: durationText(minutes),
                     label: p.lastRead == nil ? "预计时长" : "还剩时长")
            } else {
                stat(icon: "clock", value: "—", label: "预计时长")
            }
        }
    }

    private var statDivider: some View {
        Rectangle().fill(Self.ink.opacity(0.10)).frame(width: 1, height: 30)
            .padding(.horizontal, 6)   // 621 包竖线 margin 0 6px
    }

    private func stat(icon: String, value: String, label: String) -> some View {
        HStack(alignment: .center, spacing: 6) { // 620 包 .ds grid align-items:center
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(Self.light617)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(value)
                    .font(.system(size: 14, weight: .bold).monospacedDigit()) // 620 包 .ds b 粗体
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Text(label)
                    .font(.system(size: 11))
                    .foregroundStyle(Self.sub)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label) \(value)")
    }

    // MARK: 继续阅读 / 开始阅读琥珀大胶囊（无播放图标）+ 心形收藏 + 已读进度线

    private func readSection(_ book: YUEBook) -> some View {
        let p = library.progress(of: book)
        let pct = min(1, max(0, library.percent(of: book)))
        // 620 副题只留章名（包示例位置号与章名重复，用户真机指出）
        let loc = library.locationTitle(of: book)
        let title = p.lastRead == nil ? "开始阅读" : "继续阅读"
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
            Button { onRead(book) } label: {
                ZStack {
                    VStack(spacing: 1) {
                        Text(title)
                            .font(YUEPkg621.serif(18))
                        if !loc.isEmpty {
                            Text(loc)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.white.opacity(0.8))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .padding(.horizontal, 36)
                        }
                    }
                    HStack {
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    .padding(.trailing, 22)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 60)
                .background { RoundedRectangle(cornerRadius: 30, style: .continuous).fill(Self.amber) }
                .shadow(color: Self.amber.opacity(0.30), radius: 9, x: 0, y: 8) // 620 包 .go2 平面+0 8px 18px
                .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc.isEmpty ? title : "\(title)，\(loc)")
            favoriteButton(book)
            }
            .padding(.top, 16)

            HStack(spacing: 12) {
                Text("已读 \(percentText(pct))%")
                Capsule().fill(Self.amber.opacity(0.15)).frame(height: 4)
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Capsule().fill(Self.light617)
                                .frame(width: pct > 0 ? max(4, g.size.width * pct) : 0)
                        }
                    }
            }
            .padding(.top, 14)
            .font(.system(size: 12.5))
            .foregroundStyle(Self.sub)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(pct >= 0.999 ? "已读完" : "已读 \(percentText(pct))%")
        }
    }

    /// 482 心形收藏钮（532 与继续阅读同高52圆角方块）：奶油玻璃圆，实心琥珀=已收藏 / 空心深棕=未收藏，点按即时切换并持久化
    private func favoriteButton(_ book: YUEBook) -> some View {
        let fav = library.books.first { $0.id == book.id }?.isFavorite ?? book.isFavorite
        return Button { library.toggleFavorite(book) } label: {
            Image(systemName: fav ? "heart.fill" : "heart")
                .font(.system(size: 22))
                .foregroundStyle(Self.amber)
                .frame(width: 60, height: 60)
                .background { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Self.card617) }
                .shadow(color: Self.shadowBrown620.opacity(0.10), radius: 7, y: 6) // 620 包 .hb 平面+0 6px 14px
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fav ? "取消收藏" : "收藏")
        .accessibilityAddTraits(fav ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }

    // MARK: 目录：默认从正在读章列 4 章，查看全部展开 / 收起

    private func tocSection(_ book: YUEBook) -> some View {
        let p = library.progress(of: book)
        let currentPos = currentChapterPos(book, p)
        let visible = visibleChapters(book, currentPos: currentPos)
        let badges = chapterBadges620(book)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("目录")
                    .font(YUEPkg621.serif(19))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text("共 \(book.chapters.count) 章")
                    .font(.system(size: 13))
                    .foregroundStyle(Self.sub)
            }
            .padding(.horizontal, 2).padding(.top, 24).padding(.bottom, 12)
            VStack(spacing: 0) {
                if book.chapters.isEmpty {
                    Text("这本书没有目录，可点上方按钮开始阅读。")
                        .font(.subheadline)
                        .foregroundStyle(Self.sub)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(visible.indices, id: \.self) { i in
                            let item = visible[i]
                            tocRow(book, item.chapter, pos: item.pos, badge: badges[item.pos], currentPos: currentPos, started: p.lastRead != nil)
                            // 620 包 .cr.now 前后分隔线隐藏
                            if i != visible.count - 1, item.pos != currentPos, visible[i + 1].pos != currentPos {
                                Rectangle().fill(Self.ink.opacity(0.08)).frame(height: 1)
                                    .padding(.leading, 56).padding(.trailing, 10)
                            }
                        }
                    }
                    if book.chapters.count > 4 {   // 621 默认 4 章，余下查看全部
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { tocExpanded.toggle() }
                        } label: {
                            Text(tocExpanded ? "收起章节 ⌃" : "查看全部章节 ⌄") // 620 包 .all2 字形
                            .font(.system(size: 13.5))
                            .foregroundStyle(Self.amber)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 12).padding(.bottom, 8) // 620 包 .all2 padding12px 0 8px
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(tocExpanded ? "收起章节" : "查看全部 \(book.chapters.count) 章").hit44(4)   // 663 查看全部章节约36扩命中区
                    }
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Self.card617) }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: Self.shadowBrown620.opacity(0.05), radius: 1.5, y: 2) // 620 包 .grp 平面双影
            .shadow(color: Self.shadowBrown620.opacity(0.08), radius: 10, y: 8)
        }
    }

    /// 正在读的章节在目录里的位置（没开始读为 nil）；PDF 按大纲页码找当前条目
    private func currentChapterPos(_ book: YUEBook, _ p: YUEProgress) -> Int? {
        guard p.lastRead != nil, !book.chapters.isEmpty else { return nil }
        if book.format == .pdf {
            var found: Int?
            for (i, c) in book.chapters.enumerated() {
                if let page = c.pageIndex, page <= p.chapter { found = i }
            }
            return found
        }
        if let i = book.chapters.firstIndex(where: { $0.id == p.chapter }) { return i }
        return min(max(p.chapter, 0), book.chapters.count - 1)
    }

    /// 默认从正在读章起列 4 章（未开始从第一章）；展开后全部
    private func visibleChapters(_ book: YUEBook, currentPos: Int?) -> [(pos: Int, chapter: YUEChapter)] {
        let all = Array(book.chapters.enumerated()).map { (pos: $0.offset, chapter: $0.element) }
        if tocExpanded { return all }
        let start = currentPos ?? 0
        return Array(all.dropFirst(start).prefix(4))
    }

    private func tocRow(_ book: YUEBook, _ c: YUEChapter, pos: Int, badge: String, currentPos: Int?, started: Bool) -> some View {
        let here = started && currentPos == pos
        let done = started && (currentPos.map { pos < $0 } ?? false)
        let meta = chapterMeta(book, c)
        return HStack(spacing: 12) {
            Button { openChapter(book, c) } label: {
                HStack(spacing: 12) {
                    Text(badge) // 620 序号取标题数字/过滤前置页
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                        .foregroundStyle(here ? .white : Self.amber) // 620 包 .cn 无已读变淡
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(width: 34, height: 34)
                        .background {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(here ? Self.amber : Self.amber.opacity(0.10))
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(c.displayTitle491)
                                .font(YUEPkg621.serif(15.5))
                                .foregroundStyle(Self.ink) // 620 包 .ct 无已读变淡
                                .lineLimit(2)
                                .minimumScaleFactor(0.85)
                                .multilineTextAlignment(.leading)
                        }
                        if here {
                            Text("正在读")
                                .font(.system(size: 11))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8).padding(.vertical, 1)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Self.amber))
                                .padding(.top, 1)
                        }
                    }
                    Spacer(minLength: 8)
                    if !meta.isEmpty {
                        Text(meta)
                            .font(.system(size: 12))
                            .foregroundStyle(Self.sub)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(chapterLabel(c, here: here, done: done, meta: meta))

            Button { openChapter(book, c) } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 16, weight: .semibold)) // 621 包 .cp 图标16
                    .foregroundStyle(here ? .white : Self.amber)
                    .frame(width: 34, height: 34)
                    .background { Circle().fill(here ? Self.amber : Self.amber.opacity(0.10)) }
                    .contentShape(Circle())
                    .hit44(5)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("从\(c.displayTitle491)开始读")
        }
        .padding(.horizontal, 10).padding(.vertical, 12)
        .background {
            if here {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Self.light617.opacity(0.18))
            }
        }
    }

    /// 点行或播放钮都走原逻辑：PDF 的进度按页记，目录项跳到它所在的页
    private func openChapter(_ book: YUEBook, _ c: YUEChapter) {
        library.update(book, chapter: book.format == .pdf ? (c.pageIndex ?? 0) : c.id, offset: 0)
        onRead(book)
    }

    /// 章节右侧真实数据：字数 / 分钟；PDF 为大纲所在页码
    private func chapterMeta(_ book: YUEBook, _ c: YUEChapter) -> String {
        if book.format == .pdf {
            guard let page = c.pageIndex else { return "" }
            return "第\(page + 1)页"
        }
        let count = c.text.count
        guard count > 0 else { return "" }
        let minutes = max(1, Int((Double(count) / 400).rounded(.up)))
        return "\(wordText(count))字 · \(minutes)分钟"
    }

    private func chapterLabel(_ c: YUEChapter, here: Bool, done: Bool, meta: String) -> String {
        var parts = [c.displayTitle491] // 620 无障碍不拼位置号
        if here { parts.append("正在读") }
        if done { parts.append("已读") }
        if !meta.isEmpty { parts.append(meta) }
        return parts.joined(separator: "，")
    }

    // MARK: 数字格式


    /// 620 统计字数带空格照包
    private func wordStat620(_ n: Int) -> String {
        guard n >= 10_000 else { return "\(n) 字" }
        let text = String(format: "%.1f", Double(n) / 10_000)
        return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + " 万字"
    }

    /// 620 章节序号：标题含第X章/节/回/话取 X，前置页不占号（徽标 ·），
    /// 楔子/序章/番外等特殊章用字徽标，其余无号章按正文顺序递增。顺序与点开逻辑不动。
    private func chapterBadges620(_ book: YUEBook) -> [String] {
        if book.format == .pdf { return book.chapters.indices.map { "\($0 + 1)" } }
        let front = ["封面", "扉页", "版权页", "版权信息", "版权", "目录页", "目录", "献词", "题词",
                     "前言", "序言", "引言", "导言", "出版说明", "编者按", "内容简介", "作者简介",
                     "译者序", "自序", "代序", "序", "cover", "titlepage", "copyright",
                     "contents", "dedication", "preface", "foreword", "introduction"]
        let special = ["楔子", "序章", "序幕", "引子", "番外", "后记", "尾声", "结语", "终章", "大结局"]
        var next = 1
        return book.chapters.map { c in
            let t = c.displayTitle491.trimmingCharacters(in: .whitespacesAndNewlines)
            let flat = t.replacingOccurrences(of: " ", with: "").lowercased()
            if front.contains(where: { flat == $0 || flat.hasPrefix($0 + "页") || flat.hasPrefix($0 + ":") || flat.hasPrefix($0 + "：") }) {
                return "·"
            }
            if let sp = special.first(where: { flat.hasPrefix($0) }) {
                return String(sp.prefix(2))
            }
            if let n = explicitChapterNo620(t) {
                next = n + 1
                return "\(n)"
            }
            defer { next += 1 }
            return "\(next)"
        }
    }

    /// 标题里的显式章号：第X章/节/回/话、Chapter X、行首数字
    private func explicitChapterNo620(_ t: String) -> Int? {
        if let r = t.range(of: #"第\s*([0-9０-９]+|[零〇一二三四五六七八九十百千万两]+)\s*[章节回话]"#, options: .regularExpression) {
            let inner = t[r].dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
            return number620(String(inner))
        }
        if let r = t.range(of: #"(?i)(chapter|chap\.?|episode|ep\.?)\s*([0-9]+)"#, options: .regularExpression) {
            return Int(t[r].filter { $0.isNumber })
        }
        if let r = t.range(of: #"^([0-9]{1,4})[.、:：\-—\s]"#, options: .regularExpression) {
            if let n = Int(t[r].filter { $0.isNumber }), n > 0, !t.hasPrefix("\(n)年") { return n }
        }
        return nil
    }

    /// 阿拉伯（全角转半角）/中文数字转 Int（支持十百千万）
    private func number620(_ s: String) -> Int? {
        let half = s.unicodeScalars.map { sc -> Character in
            (0xFF10...0xFF19).contains(sc.value) ? Character(UnicodeScalar(sc.value - 0xFEE0)!) : Character(sc)
        }
        if let n = Int(String(half)) { return n }
        let digit: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
                                       "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        let unit: [Character: Int] = ["十": 10, "百": 100, "千": 1000, "万": 10000]
        var total = 0, section = 0, current: Int?
        for ch in s {
            if let d = digit[ch] { current = d }
            else if let u = unit[ch] {
                if u == 10000 { section = (section + (current ?? 0)) * u; total += section; section = 0 }
                else { section += (current ?? 1) * u }
                current = nil
            } else { return nil }
        }
        let result = total + section + (current ?? 0)
        return result > 0 ? result : nil
    }

    private func wordText(_ n: Int) -> String {
        guard n >= 10_000 else { return "\(n)" }
        let text = String(format: "%.1f万", Double(n) / 10_000)
        return text.hasSuffix(".0万") ? String(text.dropLast(3)) + "万" : text
    }

    private func durationText(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) 分钟" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) 小时" : "\(minutes / 60) 小时 \(rest) 分" // 620 包统计空格
    }

    private func percentText(_ pct: Double) -> Int {
        if pct >= 0.999 { return 100 }
        if pct <= 0 { return 0 }
        return min(99, max(1, Int((pct * 100).rounded())))
    }
}

/// 详情页顶栏。iPhone 自绘：返回玻璃圆钮 +「书籍详情」居中 + 右上「编辑」玻璃胶囊，
/// 浮在列表上方固定不动，边缘右滑返回由 SwipeBack.swift 保留。
/// iPad 保留系统导航栏（侧栏按钮还在）+ 工具栏「编辑」，标题同为「书籍详情」。
private struct DetailChrome: ViewModifier {
    let isPhone: Bool
    let back: () -> Void
    let edit: () -> Void

    private static let ink = Color(red: 48/255, green: 40/255, blue: 32/255)
    private static let amber = Color(red: 152/255, green: 97/255, blue: 59/255)

    @ViewBuilder
    func body(content: Content) -> some View {
        if isPhone {
            content
                .toolbar(.hidden, for: .navigationBar)
                .navigationBarBackButtonHidden(true)
                .safeAreaInset(edge: .top, spacing: 0) {
                    ZStack {
                        Text("书籍详情")
                            .font(YUEPkg621.serif(18))
                        .foregroundStyle(Self.ink)
                        .accessibilityAddTraits(.isHeader)
                        HStack {
                            Button(action: back) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(Self.ink)
                                    .frame(width: 42, height: 42)
                                    .background { Circle().fill(.white.opacity(0.45)) }
                                    .glass(in: Circle(), interactive: true)
                                    .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 1))
                                    .shadow(color: Color(red: 80/255, green: 55/255, blue: 30/255).opacity(0.10), radius: 6, y: 4) // 620 包 .cbtn 0 4px 12px
                                    .contentShape(Circle())
                                    .hit44(1)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("返回")
                            Spacer(minLength: 0)
                            Button(action: edit) {
                                Text("编辑")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Self.amber)
                                    .padding(.horizontal, 16)
                                    .frame(height: 42)
                                    .background { Capsule().fill(.white.opacity(0.45)) }
                                    .glass(in: Capsule(), interactive: true)
                                    .overlay(Capsule().stroke(.white.opacity(0.8), lineWidth: 1))
                                    .shadow(color: Color(red: 80/255, green: 55/255, blue: 30/255).opacity(0.10), radius: 6, y: 4) // 620 包 .cbtn 0 4px 12px
                                    .contentShape(Capsule())
                                    .hit44(1)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("编辑书籍信息")
                        }
                    }
                    .padding(.horizontal, 16)   // 626 左右统一16
                    .padding(.top, 6)   // 626 安全区顶+6
                    .padding(.bottom, 0)
                    .frame(maxWidth: .infinity)
                    // 564 去掉 491 顶栏整条奶油玻璃色块：背景图直接透到顶，
                    // 返回/编辑靠自身玻璃圆钮/胶囊，标题无底衬
                }
        } else {
            content
                .navigationTitle("书籍详情")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("编辑", action: edit)
                    }
                }
        }
    }
}
