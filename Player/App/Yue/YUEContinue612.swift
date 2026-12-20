import SwiftUI

// 1.23.612 电子书框架重做第一批：继续阅读页按用户 8.html 全替换（首页「全部」进本页，
// 原先误进书架管理页；书架管理功能保留在我的书架「全部」）。
// 代码包无 !important、无 zoom，单层 CSS 即最终级联；数值照包：页边距 18、返回钮 42、
// 标题 30 衬线 + 浅棕点 7、副题 13、筛选胶囊高 32 间距 8、行卡间距 12 内边距 12/14、
// 首行大卡封面 76×110 题 20 播放钮 44 实棕，其余封面 58×84 题 16.5 播放钮 40 浅棕底。
// 真实数据：读过的书按最近阅读倒序，全部/本周/本月/更早按真实 lastRead 筛选，
// 点行直达阅读器，长按收藏/取消收藏/从阅读库移除；底栏为 App 统一 chrome 不重复画。

struct YUEContinue612: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.dismiss) private var dismiss
    var onRead: (YUEBook) -> Void

    @State private var filter612 = 0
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
        let cal = Calendar.current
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
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(YUEPhoneHome.ink612)
                        .frame(width: 42, height: 42)
                        .background { Circle().fill(.white.opacity(0.45)) }
                        .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 1))
                        .glass(in: Circle(), interactive: true)
                        .shadow(color: Color(red: 0.314, green: 0.216, blue: 0.118).opacity(0.10),
                                radius: 6, x: 0, y: 4)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
                HStack(alignment: .top, spacing: 5) {
                    Text("继续阅读")
                        .font(.system(size: 30, weight: .bold, design: .serif))
                    Circle().fill(YUEPhoneHome.light612)
                        .frame(width: 7, height: 7)
                        .padding(.top, 6)
                }
                .padding(.top, 18)
                .accessibilityAddTraits(.isHeader)
                Text("共 \(readBooks612.count) 本 · 按最近阅读排序")
                    .font(.system(size: 13))
                    .foregroundStyle(YUEPhoneHome.sub612)
                    .padding(.top, 6)
                HStack(spacing: 8) {
                    ForEach(Array(filters612.enumerated()), id: \.offset) { i, name in
                        Button { filter612 = i } label: {
                            Text(name)
                                .font(.system(size: 14, weight: filter612 == i ? .semibold : .regular))
                                .foregroundStyle(filter612 == i ? .white
                                                 : Color(red: 0.431, green: 0.361, blue: 0.290))
                                .padding(.horizontal, 14)
                                .frame(height: 32)
                                .background {
                                    Capsule().fill(filter612 == i ? YUEPhoneHome.accent612
                                                   : YUEPhoneHome.card612)
                                }
                                .shadow(color: Color(red: 0.314, green: 0.216, blue: 0.118).opacity(0.06),
                                        radius: 3, x: 0, y: 2)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(name)
                        .accessibilityAddTraits(filter612 == i ? .isSelected : [])
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 16)
                .padding(.bottom, 18)
                if shown612.isEmpty {
                    Text(readBooks612.isEmpty ? "还没有读过的书，从书架打开一本开始吧" : "这个时间段没有读过的书")
                        .font(.system(size: 14))
                        .foregroundStyle(YUEPhoneHome.sub612)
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
            .padding(.horizontal, 18)
            .padding(.top, 50)   // 615 包 main 上距50 贴物理顶（原安全区内8，返回钮下移约17）
            .padding(.bottom, 40)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .ignoresSafeArea(edges: .top)
        .background(YUEPhoneHome.bg612)
        .foregroundStyle(YUEPhoneHome.ink612)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .environment(\.colorScheme, .light)
        .onAppear { library.objectWillChange.send() }
    }

    private func row612(_ b: YUEBook, big: Bool) -> some View {
        let pct = min(1, max(0, library.percent(of: b)))
        let loc = library.locationTitle(of: b)
        let detail = big || loc.isEmpty
            ? "已读 \(Int((pct * 100).rounded()))% · \(pct >= 0.999 ? "已读完" : "还剩 \(YUEPhoneHome.leftText612(library.minutesLeft(of: b)))")"
            : "已读 \(Int((pct * 100).rounded()))% · \(loc)"
        return Button { onRead(b) } label: {
            HStack(alignment: .center, spacing: 14) {
                YUECover(book: b)
                    .frame(width: big ? 76 : 58, height: big ? 110 : 84)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 4,
                                                      bottomTrailingRadius: 8, topTrailingRadius: 8,
                                                      style: .continuous))
                    .shadow(color: Color(red: 0.235, green: 0.157, blue: 0.078).opacity(0.22),
                            radius: 8, x: 0, y: 8)
                VStack(alignment: .leading, spacing: 0) {
                    Text(b.title)
                        .font(.system(size: big ? 20 : 16.5, weight: .bold, design: .serif))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("\(b.author.isEmpty ? "未知作者" : b.author) · \(Self.readDate612(library.progress[b.id]?.lastRead))")
                        .font(.system(size: 12.5))
                        .foregroundStyle(YUEPhoneHome.sub612)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .padding(.top, 3)
                    Capsule().fill(YUEPhoneHome.accent612.opacity(0.15)).frame(height: 3)
                        .overlay(alignment: .leading) {
                            GeometryReader { g in
                                Capsule().fill(YUEPhoneHome.accent612)
                                    .frame(width: max(pct > 0 ? 3 : 0, g.size.width * pct))
                            }
                        }
                        .padding(.top, 10)
                        .padding(.bottom, 2)
                    Text(detail)
                        .font(.system(size: 12.5))
                        .foregroundStyle(YUEPhoneHome.sub612)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .padding(.top, 3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "play.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(big ? .white : YUEPhoneHome.accent612)
                    .frame(width: big ? 44 : 40, height: big ? 44 : 40)
                    .background(Circle().fill(big ? YUEPhoneHome.accent612
                                              : YUEPhoneHome.accent612.opacity(0.12)))
                    .shadow(color: big ? YUEPhoneHome.accent612.opacity(0.35) : .clear,
                            radius: 7, x: 0, y: 6)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(YUEPhoneHome.card612) }
            .glass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: Color(red: 0.314, green: 0.216, blue: 0.118).opacity(0.10),
                    radius: 10, x: 0, y: 8)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .lockedContextMenu {
            Button { library.toggleFavorite(b) } label: {
                Label(b.isFavorite ? "取消收藏" : "收藏",
                      systemImage: b.isFavorite ? "heart.slash" : "heart")
            }
            Button(role: .destructive) { library.remove(b) } label: {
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
