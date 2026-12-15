import SwiftUI

// 1.23.274 阅 iPhone 主页「液态玻璃 2.0」：
// 背景 = 当前阅读这本书的封面（铺满、模糊、压暗）；上半屏 = 封面 +「当前阅读」书名作者 + 已读 / 剩余 +「继续阅读」朱红玻璃钮；
// 下半屏 =「阅读目标」大玻璃卡（金色枯笔圆相 / 今日还差 / 连续·最长 / 本周七点 / 年度读完 + 刻度）；
// 再下面 =「书库」排（最近三本），「显示更多 ›」推入书架页。尺寸全按实际屏幕宽高算。

struct YUEPhoneHome: View {
    @EnvironmentObject var library: YUELibrary
    @EnvironmentObject var stats: YUEReadingStats
    var onRead: (YUEBook) -> Void

    var body: some View {
        GeometryReader { g in
            ScrollView(.vertical) {
                page(g.size)
            }
            .scrollIndicators(.hidden)
        }
        .background { YUECoverBackdrop(book: library.backdropBook) }
        .toolbar(.hidden, for: .navigationBar)
        .environment(\.colorScheme, .dark)
    }

    private func page(_ size: CGSize) -> some View {
        let w: CGFloat = max(0, min(size.width, 640) - 40)
        return VStack(alignment: .leading, spacing: 24) {
            header
            heroSection(width: w, screen: size)
            YUEGoalsGlassCard(width: w)
            YUEHomeLibraryRow(width: w)
        }
        .frame(width: w, alignment: .leading)
        .padding(.bottom, 40)
        .frame(maxWidth: .infinity)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("閱")
                .font(YUEInk.serif(30, .bold))
                .foregroundStyle(YUEInk.ivory)
            YUESeal(text: "书", size: 22)
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func heroSection(width: CGFloat, screen: CGSize) -> some View {
        if let b = library.currentlyReading {
            YUEHomeHero(book: b, width: width, screenHeight: screen.height, onRead: onRead)
        }
    }
}

// MARK: - 当前阅读（上半屏）

struct YUEHomeHero: View {
    @EnvironmentObject var library: YUELibrary
    let book: YUEBook
    let width: CGFloat
    let screenHeight: CGFloat
    var onRead: (YUEBook) -> Void

    /// 封面高：屏高 32%，夹在 180–340，且宽不超过内容宽 55%
    private var coverH: CGFloat {
        let h: CGFloat = min(max(screenHeight * 0.32, 180), 340)
        return min(h, width * 0.55 * 1.5)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            YUECover(book: book)
                .frame(width: coverH / 1.5, height: coverH)
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(YUEInk.rim, lineWidth: 0.8))
                .frame(maxWidth: .infinity)
                .padding(.bottom, 20)
            titleBlock
            YUEGoldRule().padding(.vertical, 12)
            statusRow
        }
        .frame(minHeight: screenHeight * 0.46, alignment: .bottom)
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("当前阅读")
                .font(YUEInk.serif(15))
                .foregroundStyle(YUEInk.gold)
            Text(book.title)
                .font(YUEInk.serif(30, .bold))
                .foregroundStyle(YUEInk.ivory)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            Text(book.author)
                .font(YUEInk.serif(15))
                .foregroundStyle(YUEInk.ivory.opacity(0.72))
                .lineLimit(1)
        }
    }

    private var progressText: String {
        let pct = Int(library.percent(of: book) * 100)
        return "已读 \(pct)% · 剩余约 \(library.minutesLeft(of: book)) 分钟"
    }

    private var statusRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                statusText
                Spacer(minLength: 8)
                readButton
            }
            VStack(alignment: .leading, spacing: 12) {
                statusText
                readButton
            }
        }
    }

    private var statusText: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(progressText)
                .font(YUEInk.serif(14))
                .foregroundStyle(YUEInk.ivory.opacity(0.85))
                .lineLimit(1)
                .fixedSize()
            YUEHairline(value: library.percent(of: book))
                .frame(width: 150)
        }
    }

    private var readButton: some View {
        Button("继续阅读") { onRead(book) }
            .buttonStyle(YUEVermilionButtonStyle())
            .fixedSize()
    }
}

// MARK: - 阅读目标（下半屏大玻璃卡）

struct YUEGoalsGlassCard: View {
    @EnvironmentObject var stats: YUEReadingStats
    let width: CGFloat
    @State private var editing = false

    private static let weekdays: [String] = ["一", "二", "三", "四", "五", "六", "日"]

    private var inner: CGFloat { max(0, width - 40) }
    private var ensoSize: CGFloat { min(inner * 0.44, 170) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            HStack(alignment: .center, spacing: 18) {
                ensoButton
                rightColumn
            }
            YUEGoldRule()
            yearBlock
        }
        .padding(20)
        .frame(width: width, alignment: .leading)
        .yueGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .sheet(isPresented: $editing) { YUEGoalSettings().presentationDetents([.height(300)]) }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("阅读目标")
                .font(YUEInk.serif(20, .bold))
                .foregroundStyle(YUEInk.gold)
            Spacer()
            Button { editing = true } label: {
                Text("调整")
                    .font(YUEInk.serif(16))
                    .foregroundStyle(YUEInk.gold)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(height: 28)
    }

    /// 圆相（点了也打开「调整阅读目标」，同原来的圆环）
    private var ensoButton: some View {
        Button { editing = true } label: {
            ZStack {
                YUEEnso(progress: stats.todayProgress, lineWidth: max(6, ensoSize * 0.06))
                VStack(spacing: 0) {
                    Text("\(stats.todayMinutes)")
                        .font(YUEInk.serif(ensoSize * 0.30, .medium).monospacedDigit())
                        .foregroundStyle(YUEInk.ivory)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text("/\(stats.dailyGoal) 分钟")
                        .font(YUEInk.serif(13))
                        .foregroundStyle(YUEInk.gold)
                        .lineLimit(1)
                }
                .padding(ensoSize * 0.16)
            }
            .frame(width: ensoSize, height: ensoSize)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("今日阅读 \(stats.todayMinutes) / \(stats.dailyGoal) 分钟")
    }

    private var todayLine: Text {
        if stats.todayProgress >= 1 {
            return Text("今日 ").foregroundStyle(YUEInk.ivory) + Text("目标达成").foregroundStyle(YUEInk.gold)
        }
        let left: Int = max(0, stats.dailyGoal - stats.todayMinutes)
        return Text("今日 ").foregroundStyle(YUEInk.ivory) + Text("还差 \(left) 分钟").foregroundStyle(YUEInk.gold)
    }

    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            todayLine
                .font(YUEInk.serif(17, .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text("连续 \(stats.streak) 天 · 最长 \(stats.longestStreak) 天")
                .font(YUEInk.serif(15))
                .foregroundStyle(YUEInk.ivory.opacity(0.9))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            weekDots
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var weekDots: some View {
        let days: [Date] = stats.week
        return HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { i in
                dot(days[i], label: Self.weekdays[i])
            }
        }
    }

    private func dot(_ d: Date, label: String) -> some View {
        let met: Bool = stats.met(d)
        let today: Bool = Calendar.current.isDateInToday(d)
        let ring: Color = today ? YUEInk.vermilionLight : YUEInk.ivory.opacity(0.45)
        return VStack(spacing: 5) {
            ZStack {
                Circle().fill(met ? YUEInk.gold : Color.clear)
                Circle().stroke(met ? YUEInk.gold : ring, lineWidth: 1)
            }
            .frame(width: 9, height: 9)
            Text(label)
                .font(YUEInk.serif(12))
                .foregroundStyle(today ? YUEInk.vermilionLight : YUEInk.ivory.opacity(0.75))
        }
        .frame(maxWidth: .infinity)
    }

    private var yearText: String {
        let y = String(Calendar.current.component(.year, from: .now))
        return "\(y) 年已读完 \(stats.finishedThisYear) / \(stats.yearlyGoal) 本"
    }

    private var yearBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(yearText)
                .font(YUEInk.serif(16, .medium))
                .foregroundStyle(YUEInk.gold)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            YUEYearTicks(done: stats.finishedThisYear, total: stats.yearlyGoal)
                .frame(height: 14)
        }
    }
}

// MARK: - 主页「书库」排：最近三本，「显示更多 ›」推入书架页

struct YUEHomeLibraryRow: View {
    @EnvironmentObject var library: YUELibrary
    let width: CGFloat

    private var spacing: CGFloat { 14 }
    private var cellW: CGFloat { max(1, (width - spacing * 2) / 3) }
    private var coverH: CGFloat { cellW * 1.5 }

    var body: some View {
        let items: [YUEBook] = Array(library.recentOrder.prefix(3))
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                header
                shelf(items)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            HStack(spacing: 8) {
                Text("书库")
                    .font(YUEInk.serif(20, .bold))
                    .foregroundStyle(YUEInk.ivory)
                YUESeal(text: "书", size: 20)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            .yueGlass(Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer()
            NavigationLink(value: YUEShelfRoute.shelf) {
                HStack(spacing: 2) {
                    Text("显示更多")
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                }
                .font(YUEInk.serif(16))
                .foregroundStyle(YUEInk.gold)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func shelf(_ items: [YUEBook]) -> some View {
        ZStack(alignment: .topLeading) {
            plank
            HStack(alignment: .top, spacing: spacing) {
                ForEach(0..<3, id: \.self) { i in
                    slot(items, i)
                }
            }
        }
        .frame(width: width, alignment: .topLeading)
    }

    /// 玻璃搁板：横在封面底边
    private var plank: some View {
        Color.clear
            .frame(width: width + 12, height: 8)
            .yueGlass(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .offset(x: -6, y: coverH - 3)
    }

    @ViewBuilder private func slot(_ items: [YUEBook], _ i: Int) -> some View {
        if i < items.count {
            cell(items[i])
        } else {
            Color.clear.frame(width: cellW, height: 1)
        }
    }

    private func cell(_ b: YUEBook) -> some View {
        NavigationLink(value: YUEZoom.route(b, "yhome")) {
            VStack(spacing: 6) {
                YUECover(book: b)
                    .frame(width: cellW, height: coverH)
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(YUEInk.rim, lineWidth: 0.8))
                    .bookZoomSource(YUEZoom.src(b.id, "yhome"), corner: 4)      // 1.23.269 封面 → 详情页 zoom
                    .padding(.bottom, 6)
                Text(b.title)
                    .font(YUEInk.serif(14, .medium))
                    .foregroundStyle(YUEInk.ivory)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                Text(library.percentLabel(of: b))
                    .font(YUEInk.serif(12))
                    .foregroundStyle(YUEInk.gold)
                    .lineLimit(1)
            }
            .frame(width: cellW)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
