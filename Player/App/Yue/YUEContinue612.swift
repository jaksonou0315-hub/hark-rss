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

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                // 775 标题移到顶部中间：与返回钮同行居中（标题字本身居中，棕点在右上），
                // 副标题居中对齐标题下；标题26不变
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    HStack(alignment: .top, spacing: 5) {
                        Text("继续阅读")
                            .font(YUEPkg621.serif(26))   // 774 标题30→26
                        Circle().fill(EbookHomeInk769.accent)
                            .frame(width: 7, height: 7)
                            .padding(.top, 6)
                    }
                    .offset(x: 6)   // 抵消棕点+间距占宽，标题字真居中
                    Spacer(minLength: 0)
                }
                .accessibilityAddTraits(.isHeader)
                Text("共 \(shown612.count) 本 · 按最近阅读排序")   // 621 副题计数随筛选（全部/本周/本月/更早）
                    .font(.system(size: 13))
                    .foregroundStyle(EbookHomeInk769.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 6)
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
                    VStack(spacing: 12) {
                        ForEach(Array(shown612.enumerated()), id: \.element.id) { i, b in
                            row612(b, big: i == 0)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)   // 774 边距16→20（返回钮仍626统一左16）
            .padding(.top, 12)   // 775 标题上移与返回钮同行（钮顶6高42中心27，标题26行高约31中心约27.5）
            // 621 底距与首页一致 26：底栏占高约 104（菜单 70+Home 区 34），
            // 末卡距屏底 130、距底栏胶囊顶约 30 不被压
            .padding(.bottom, 26)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .overlay(alignment: .topLeading) {   // 626 返回钮固定安全区顶+6、左16，不随滚动
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(EbookHomeInk769.primary)
                    .frame(width: 42, height: 42)
                    .background { Circle().fill(.white.opacity(0.45)) }
                    .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 1))
                    .glass(in: Circle(), interactive: true)
                    .shadow(color: Color(red: 0.314, green: 0.216, blue: 0.118).opacity(0.10),
                            radius: 6, x: 0, y: 4)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回").hit44(1)   // 663 返回钮42扩命中区
            .padding(.leading, 16).padding(.top, 6)
        }
        .background { EbookHomeInk769.bg.ignoresSafeArea() }   // 774 769底#F6EDE0
        .foregroundStyle(EbookHomeInk769.primary)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .environment(\.colorScheme, .light)
        .dynamicTypeSize(.large)   // 字号锁定，不跟系统文字大小
        .onAppear { library.objectWillChange.send() }
        .alert("从阅读库移除《\(pendingRemove?.title ?? "")》？", isPresented: Binding(
            get: { pendingRemove != nil },
            set: { if !$0 { pendingRemove = nil } })) {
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
