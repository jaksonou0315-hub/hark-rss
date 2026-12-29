import SwiftUI

// 1.23.612 电子书框架重做第一批：继续阅读页按用户 8.html 全替换（首页「全部」进本页，
// 原先误进书架管理页；书架管理功能保留在我的书架「全部」）。
// 代码包无 !important、无 zoom，单层 CSS 即最终级联；数值照包：页边距 18、返回钮 42、
// 标题 30 衬线 + 浅棕点 7、副题 13、筛选胶囊高 32 间距 8、行卡间距 12 内边距 12/14、
// 首行大卡封面 76×110 题 20 播放钮 44 实棕，其余封面 58×84 题 16.5 播放钮 40 浅棕底。
// 775 继续阅读标题移到顶部中间（与返回钮同行居中、副标题居中标题下，标题26不变）；
// 774 继续阅读页按主页767-769比例色值收：标题26副13、胶囊高32字14、行卡高148
// 封面84×120书名17副12.5、播放钮44、边距20，769色板；功能不动。
// 真实数据：读过的书按最近阅读倒序，全部/本周/本月/更早按真实 lastRead 筛选，
// 点行直达阅读器，长按收藏/取消收藏/从阅读库移除；底栏为 App 统一 chrome 不重复画。

struct YUEContinue612: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.dismiss) private var dismiss
    var onRead: (YUEBook) -> Void

    @State private var filter612 = 0
    @State private var pendingRemove: YUEBook?   // 长按移除先二次确认，同首页/书架口径
    private let filters612 = ["全部", "本周", "本月", "更早"]

    private var readBooks612: [YUEBook] {
        library.books
            .filter { library.progress[$0.id]?.lastRead != nil }
            .sorted {
                (library.progress[$0.id]?.lastRead ?? .distantPast)
                    > (library.progress[$1.id]?.lastRead ?? .distantPast)
            }
    }

    private var shown612: [YUEBook] {
        // 621 本周周一首日，同 YUEReadingGoals.week 口径（gregorian+firstWeekday=2），
        // 不随系统 locale 周日首日漂移
        var cal = Calendar(identifier: .gregorian); cal.firstWeekday = 2
        let now = Date()
        let week = cal.dateInterval(of: .weekOfYear, for: now)
        let month = cal.dateInterval(of: .month, for: now)
        return readBooks612.filter { b in
            guard let d = library.progress[b.id]?.lastRead else { return false }
            switch filter612 {
            case 1: return week?.contains(d) ?? false
            case 2: return month?.contains(d) ?? false
            case 3: return month.map { d < $0.start } ?? false
            default: return true
            }
        }
    }

    // 958 内联 Binding 抽显式类型计算属性（减 body 类型推断负担，逻辑不变）
    private var pendingRemoveBinding958: Binding<Bool> {
        Binding<Bool>(get: { pendingRemove != nil }, set: { if !$0 { pendingRemove = nil } })
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                // 798 标题换 StudyHeaderTitle 居中 28（原文案/副题不变；原衬线26+棕点
                // 随框架去掉，副题 13→14）；titleInset 76 自安全区顶计，顶栏返回钮
                // 在安全区顶+8 高44，标题不被遮挡
                StudyHeaderTitle(title: "继续阅读",
                                 subtitle: "共 \(shown612.count) 本 · 按最近阅读排序",
                                 centered: true)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 0) {
                    // 776 筛选分类胶囊整行居中
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        ForEach(Array(filters612.enumerated()), id: \.offset) { i, name in
                            Button { filter612 = i } label: {
                                Text(name)
                                    .font(.system(size: 14, weight: filter612 == i ? .semibold : .regular))
                                    .foregroundStyle(filter612 == i ? .white
                                                     : EbookHomeInk769.secondary)
                                    .padding(.horizontal, 14)
                                    .frame(height: 32)
                                    .background {
                                        Capsule().fill(filter612 == i ? EbookHomeInk769.accent
                                                       : EbookHomeInk769.tile)
                                    }
                                    .shadow(color: EbookHomeInk769.shadow,
                                            radius: 3, x: 0, y: 2)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(name)
                            .accessibilityAddTraits(filter612 == i ? .isSelected : [])
                            .hit44(6)   // 663 筛选胶囊32扩命中区
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 16)
                    .padding(.bottom, 18)
                    if shown612.isEmpty {
                        Text(readBooks612.isEmpty ? "还没有读过的书，从书架打开一本开始吧" : "这个时间段没有读过的书")
                            .font(.system(size: 14))
                            .foregroundStyle(EbookHomeInk769.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 60)
                    } else {
                        LazyVStack(spacing: 12) {   // 818 长列表懒加载
                            ForEach(Array(shown612.enumerated()), id: \.element.id) { i, b in
                                row612(b, big: i == 0)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)   // 774 边距20（标题自带横边距20，不叠加）
            }
            // 798 底部留白改 studyChrome contentMargins 110（原 padding bottom 26，+84）
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        // 798 返回套 StudyChrome 顶栏（安全区顶+8、左16、玻璃圆钮44，原顶+6）；
        // contentMargins 110 + 隐藏导航栏 + 字号锁定在此，不显菜单
        .studyChrome(onBack: { dismiss() }, showsMenu: false)
        .background { EbookHomeInk769.bg.ignoresSafeArea() }   // 774 769底#F6EDE0
        .foregroundStyle(EbookHomeInk769.primary)
        .navigationBarBackButtonHidden(true)
        .environment(\.colorScheme, .light)
        .onAppear { library.objectWillChange.send() }
        .alert("从阅读库移除《\(pendingRemove?.title ?? "")》？", isPresented: pendingRemoveBinding958) {
            Button("取消", role: .cancel) { pendingRemove = nil }
            Button("移除", role: .destructive) {
                if let b = pendingRemove { library.remove(b) }
                pendingRemove = nil
            }
        } message: { Text("只从阅读库移除，不删源文件。") }
    }

    private func row612(_ b: YUEBook, big: Bool) -> some View {
        let pct = min(1, max(0, library.percent(of: b)))
        let loc = library.locationTitle(of: b)
        let detail = big || loc.isEmpty
            ? "已读 \(Int((pct * 100).rounded()))% · \(pct >= 0.999 ? "已读完" : "还剩 \(YUEPhoneHome.leftText612(library.minutesLeft(of: b)))")"
            : "已读 \(Int((pct * 100).rounded()))% · \(loc)"
        return Button { onRead(b) } label: {
            HStack(alignment: .center, spacing: 14) {
                // 621 YUECover 已自带左4右8圆角+内高光+影，不叠外层 clip/影
                YUECover(book: b)
                    .frame(width: 84, height: 120)   // 774 封面统一84×120（原首行76×110/其余58×84）
                VStack(alignment: .leading, spacing: 0) {
                    Text(b.title)
                        .font(YUEPkg621.serif(17))   // 774 书名统一17
                        .lineLimit(1)
                        .truncationMode(.tail)   // 621 标题不缩字、只省略
                    Text("\(b.author.isEmpty ? "未知作者" : b.author) · \(Self.readDate612(library.progress[b.id]?.lastRead))")
                        .font(.system(size: 12.5))
                        .foregroundStyle(EbookHomeInk769.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)   // 621 作者行不缩字、只省略
                        .padding(.top, 3)
                    Capsule().fill(EbookHomeInk769.track).frame(height: 3)
                        .overlay(alignment: .leading) {
                            GeometryReader { g in
                                Capsule().fill(EbookHomeInk769.accent)
                                    .frame(width: max(pct > 0 ? 3 : 0, g.size.width * pct))
                            }
                        }
                        .padding(.top, 10)
                        .padding(.bottom, 2)
                    Text(detail)
                        .font(.system(size: 12.5))
                        .foregroundStyle(EbookHomeInk769.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .padding(.top, 3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "play.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(big ? .white : EbookHomeInk769.accent)
                    .frame(width: 44, height: 44)   // 774 播放钮统一44
                    .background(Circle().fill(big ? EbookHomeInk769.accent
                                              : EbookHomeInk769.tile))
                    .shadow(color: big ? EbookHomeInk769.accent.opacity(0.35) : .clear,
                            radius: 7, x: 0, y: 6)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)   // 774 封面120+上下14=行卡高148
            .yuePkgCard621(radius: 18, fill: EbookHomeInk769.card)   // 774 769卡#FBF4E9
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .lockedContextMenu {
            Button { library.toggleFavorite(b) } label: {
                Label(b.isFavorite ? "取消收藏" : "收藏",
                      systemImage: b.isFavorite ? "heart.slash" : "heart")
            }
            Button(role: .destructive) { pendingRemove = b } label: {
                Label("从阅读库移除", systemImage: "trash")
            }
        }
        .accessibilityLabel("继续阅读 \(b.title)，已读 \(Int((pct * 100).rounded()))%")
    }

    private static func readDate612(_ d: Date?) -> String {
        guard let d else { return "" }
        if Calendar.current.isDateInToday(d) { return "今天读过" }
        if Calendar.current.isDateInYesterday(d) { return "昨天读过" }
        let c = Calendar.current.dateComponents([.month, .day], from: d)
        return "\(c.month ?? 1)月\(c.day ?? 1)日 读过"
    }
}
