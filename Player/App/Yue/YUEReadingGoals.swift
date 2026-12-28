import SwiftUI

// 阅读目标（类似 Apple 图书）：每日阅读分钟、连续阅读天数、年度读完本数

@MainActor
final class YUEReadingStats: ObservableObject {
    @Published var dailyGoal: Int = UserDefaults.standard.object(forKey: "dailyGoal") as? Int ?? 10 {
        didSet { UserDefaults.standard.set(dailyGoal, forKey: "dailyGoal") }
    }
    @Published var yearlyGoal: Int = UserDefaults.standard.object(forKey: "yearlyGoal") as? Int ?? 12 {
        didSet { UserDefaults.standard.set(yearlyGoal, forKey: "yearlyGoal") }
    }
    @Published private(set) var seconds: [String: Int] = [:]     // "2026-12-13" → 当天阅读秒数
    @Published private(set) var finished: [UUID: Date] = [:]     // 书 → 读完日期

    static let dailyOptions = [5, 10, 15, 30, 60]

    private let url = YUEFileLocations.documents     // Hark 影音：Application Support/Yue（不放文档根目录）
        .appendingPathComponent("stats.json")
    private struct Store: Codable { var seconds: [String: Int]; var finished: [UUID: Date] }
    private let cal = Calendar.current

    init() {
        if let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(Store.self, from: d) {
            seconds = s.seconds; finished = s.finished
        }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(Store(seconds: seconds, finished: finished)) {
            try? d.write(to: url, options: .atomic)
        }
    }

    nonisolated static func key(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    // MARK: 记录

    func add(seconds s: Int, on date: Date = .now) {
        guard s > 0 else { return }
        seconds[Self.key(date), default: 0] += s
        save()
    }

    func markFinished(_ b: YUEBook) {
        guard finished[b.id] == nil else { return }
        finished[b.id] = .now
        save()
    }

    /// 875 stats 域：读完记录按真实日期应用（并集取最早，跨年不串年）
    func applyFinished875(_ id: UUID, _ date: Date) {
        if let cur = finished[id], cur <= date { return }
        finished[id] = date
        save()
    }

    // MARK: 统计

    func minutes(on date: Date) -> Int { (seconds[Self.key(date)] ?? 0) / 60 }
    var todaySeconds733: Int { seconds[Self.key(.now)] ?? 0 }   // 733 真实今日秒数（替示例 3:12）
    /// 733 周日…周六是否达标（真实记录）
    var metWeek733: [Bool] {
        var c = Calendar(identifier: .gregorian); c.firstWeekday = 1
        let start = c.dateInterval(of: .weekOfYear, for: .now)!.start
        return (0..<7).map { met(c.date(byAdding: .day, value: $0, to: start)!) }
    }
    var todayMinutes: Int { minutes(on: .now) }
    var todayProgress: Double { min(1, Double(todayMinutes) / Double(max(dailyGoal, 1))) }
    func met(_ date: Date) -> Bool { minutes(on: date) >= dailyGoal }

    /// 连续达标天数：今天没达标不算断，从昨天往前数
    var streak: Int {
        var day = cal.startOfDay(for: .now)
        if !met(day) { day = cal.date(byAdding: .day, value: -1, to: day)! }
        var n = 0
        while met(day) { n += 1; day = cal.date(byAdding: .day, value: -1, to: day)! }
        return n
    }

    var longestStreak: Int {
        let days = seconds.keys.sorted()
        var best = 0, run = 0
        var prev: Date?
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.calendar = cal
        for k in days {
            guard let d = f.date(from: k), met(d) else { run = 0; prev = nil; continue }
            if let p = prev, cal.dateComponents([.day], from: p, to: d).day == 1 { run += 1 } else { run = 1 }
            best = max(best, run); prev = d
        }
        return max(best, streak)
    }

    /// 本周（周一开始）七天
    var week: [Date] {
        var c = Calendar(identifier: .gregorian); c.firstWeekday = 2
        let start = c.dateInterval(of: .weekOfYear, for: .now)!.start
        return (0..<7).map { c.date(byAdding: .day, value: $0, to: start)! }
    }

    var finishedThisYear: Int {
        let y = cal.component(.year, from: .now)
        return finished.values.filter { cal.component(.year, from: $0) == y }.count
    }
}

// MARK: - 书架上的「阅读目标」卡片

struct YUEReadingGoalsCard: View {
    @EnvironmentObject var stats: YUEReadingStats
    @State private var editing = false
    private let green = Color.yueAccent

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("阅读目标").font(.system(.title3, design: .serif).weight(.bold))
                Spacer()
                Button("调整") { editing = true }.font(.subheadline).hit44(12)   // 663 调整小字扩命中区
            }

            // 今日圆环
            Button { editing = true } label: {
                HStack(spacing: 18) {
                    ZStack {
                        Circle().stroke(green.opacity(0.15), lineWidth: 10)
                        Circle().trim(from: 0, to: stats.todayProgress)
                            .stroke(green, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.easeOut(duration: 0.6), value: stats.todayProgress)
                        if stats.todayProgress >= 1 {
                            Image(systemName: "checkmark").font(.title2.weight(.bold)).foregroundStyle(green)
                        } else {
                            Text("\(stats.todayMinutes)").font(.title2.weight(.semibold).monospacedDigit())
                        }
                    }
                    .frame(width: 84, height: 84)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("今日阅读").font(.caption).foregroundStyle(.secondary)
                        Text("\(stats.todayMinutes) / \(stats.dailyGoal) 分钟")
                            .font(.headline.monospacedDigit())
                        Text(stats.todayProgress >= 1 ? "目标达成 🎉" : "还差 \(stats.dailyGoal - stats.todayMinutes) 分钟")
                            .font(.subheadline).foregroundStyle(stats.todayProgress >= 1 ? green : .secondary)
                    }
                    Spacer()
                }
            }
            .buttonStyle(.plain)

            Divider()

            // 连续阅读 + 本周
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("连续阅读 \(stats.streak) 天").font(.subheadline.weight(.semibold))
                    Text("· 最长 \(stats.longestStreak) 天").font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    ForEach(Array(stats.week.enumerated()), id: \.offset) { i, d in
                        let today = Calendar.current.isDateInToday(d)
                        VStack(spacing: 6) {
                            ZStack {
                                Circle().fill(stats.met(d) ? green : Color.secondary.opacity(0.12))
                                if today && !stats.met(d) { Circle().stroke(green, lineWidth: 2) }
                                if stats.met(d) {
                                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                                }
                            }
                            .frame(width: 24, height: 24)
                            Text(["一", "二", "三", "四", "五", "六", "日"][i]).font(.caption2)
                                .foregroundStyle(today ? green : .secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }

            Divider()

            // 年度目标
            VStack(alignment: .leading, spacing: 10) {
                Text("\(String(Calendar.current.component(.year, from: .now))) 年已读完 \(stats.finishedThisYear) / \(stats.yearlyGoal) 本")
                    .font(.subheadline.weight(.semibold))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 12), spacing: 6) {
                    ForEach(0..<stats.yearlyGoal, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(i < stats.finishedThisYear ? green : Color.secondary.opacity(0.15))
                            .aspectRatio(0.7, contentMode: .fit)
                    }
                }
            }
        }
        .padding(18)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture { editing = true }   // 统计卡整卡点按生效（卡内按钮优先）
        .sheet(isPresented: $editing) { YUEGoalSettings().dynamicTypeSize(.large) }   // 726 fit 奶油底在 YUEGoalSettings 内统一
    }
}

// MARK: - 调整目标

struct YUEGoalSettings: View {
    @EnvironmentObject var stats: YUEReadingStats
    @Environment(\.dismiss) private var dismiss

    // 726 参考电子书主页三点菜单（614/621）：paperBG+噪点、平面组卡
    // #E9DCC8、棕 #98613B、墨字，fit 贴内容；原 Form+fixed 62% 灰玻璃大空退役。
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "target")
                    .font(.system(size: 22))
                    .foregroundStyle(YUEPkg621.amber)
                    .frame(width: 48, height: 48)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(YUEPkg621.card))
                VStack(alignment: .leading, spacing: 3) {
                    Text("调整阅读目标").font(YUEPkg621.serif(20))
                    Text("今日已读 \(stats.todayMinutes) / \(stats.dailyGoal) 分钟")
                        .font(.system(size: 12.5)).foregroundStyle(YUEPkg621.sub)
                }
                Spacer(minLength: 0)
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color(red: 125/255, green: 106/255, blue: 87/255))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(YUEPkg621.ink.opacity(0.08)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain).accessibilityLabel("关闭").hit44(7)
            }
            .padding(.horizontal, 4).padding(.bottom, 16)

            Text("每日阅读").font(.system(size: 13)).foregroundStyle(YUEPkg621.sub)
                .padding(.horizontal, 6).padding(.bottom, 8)
            HStack(spacing: 8) {
                ForEach(YUEReadingStats.dailyOptions, id: \.self) { m in
                    let on = stats.dailyGoal == m
                    Button { stats.dailyGoal = m } label: {
                        Text("\(m) 分")
                            .font(.system(size: 15, weight: on ? .semibold : .regular))
                            .foregroundStyle(on ? Color.white : YUEPkg621.ink)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .background(Capsule().fill(on ? YUEPkg621.amber : YUEPkg621.ink.opacity(0.06)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("每日目标 \(m) 分钟")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(12)
            .yuePkgGroup621()

            Text("年度目标").font(.system(size: 13)).foregroundStyle(YUEPkg621.sub)
                .padding(.horizontal, 6).padding(.top, 16).padding(.bottom, 8)
            HStack(spacing: 12) {
                Image(systemName: "books.vertical")
                    .font(.system(size: 18)).foregroundStyle(YUEPkg621.amber)
                    .frame(width: 30, alignment: .leading)
                Text(stats.yearlyGoal <= 1 ? "每年读完 \(stats.yearlyGoal) 本（已是最少）"
                     : (stats.yearlyGoal >= 100 ? "每年读完 \(stats.yearlyGoal) 本（已是最多）"
                        : "每年读完 \(stats.yearlyGoal) 本"))
                    .font(.system(size: 16)).foregroundStyle(YUEPkg621.ink)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                step726("minus", label: "减少年度目标", disabled: stats.yearlyGoal <= 1) {
                    stats.yearlyGoal = max(1, stats.yearlyGoal - 1)
                }
                step726("plus", label: "增加年度目标", disabled: stats.yearlyGoal >= 100) {
                    stats.yearlyGoal = min(100, stats.yearlyGoal + 1)
                }
            }
            .padding(.horizontal, 16).frame(height: 64)
            .yuePkgGroup621()
        }
        .padding(.horizontal, 18)
        .padding(.top, 27)
        .padding(.bottom, 24)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .foregroundStyle(YUEPkg621.ink)
        .environment(\.colorScheme, .light)
        .sheetSize623(.fit) {
            ZStack {
                Color.paperBG623
                Image(uiImage: YUEPkg621.noiseTile621).resizable(resizingMode: .tile)
                    .opacity(0.5)
            }
            .ignoresSafeArea()
        }
    }

    private func step726(_ icon: String, label: String, disabled: Bool,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(disabled ? YUEPkg621.sub.opacity(0.5) : YUEPkg621.amber)
                .frame(width: 36, height: 36)
                .background(Circle().fill(YUEPkg621.ink.opacity(0.06)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain).disabled(disabled)
        .accessibilityLabel(label)
        .accessibilityHint(disabled ? "已到可调范围的尽头" : "").hit44(4)
    }
}


// MARK: - 733 阅读目标卡（用户代码 Apple Books 式；真实 stats，调整走 726 面板保年度目标）
extension View {
    func glass733(_ r: CGFloat = 20) -> some View {
        background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: r, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(.white.opacity(0.7), lineWidth: 0.5))
            .shadow(color: .brown.opacity(0.12), radius: 14, y: 6)
    }
}

struct YUEReadingGoalCard733: View {
    @EnvironmentObject var stats: YUEReadingStats
    var onEdit: () -> Void
    var onContinue: () -> Void
    @State private var shown: Double = 0
    private let ink = Color(red: 0.169, green: 0.129, blue: 0.094)
    private let sub = Color(red: 0.420, green: 0.357, blue: 0.302)
    private let brown = Color(red: 0.545, green: 0.353, blue: 0.235)
    private let cream = Color(red: 0.984, green: 0.961, blue: 0.918)
    private let track = Color(red: 0.47, green: 0.35, blue: 0.24).opacity(0.12)
    private let days = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
    private var todayIndex: Int { Calendar(identifier: .gregorian).component(.weekday, from: .now) - 1 }
    private var ratio: Double { min(Double(stats.todaySeconds733) / Double(max(stats.dailyGoal, 1) * 60), 1) }
    private var todayText: String { String(format: "%d:%02d", stats.todaySeconds733 / 60, stats.todaySeconds733 % 60) }

    var body: some View {
        VStack(spacing: 0) {
            Text("阅读目标").font(YUEPkg621.serif(18)).foregroundStyle(ink)   // 767 目标卡压缩约82%，一屏看完
            Text("找一本好书，设定一个目标，养成每天阅读的习惯。")
                .font(.system(size: 12)).foregroundStyle(sub).multilineTextAlignment(.center).padding(.top, 4)
            ZStack {
                SemiArc733(progress: 1).stroke(track, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                SemiArc733(progress: shown).stroke(brown, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                VStack(spacing: 2) {
                    Text("今日阅读进度").font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
                    Text(todayText).font(.system(size: 44, weight: .light)).monospacedDigit()
                        .foregroundStyle(ink).contentTransition(.numericText())
                    Button(action: onEdit) {
                        HStack(spacing: 2) {
                            Text("（目标 \(stats.dailyGoal) 分钟）")
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(sub)
                        }
                        .font(.system(size: 13)).foregroundStyle(ink).frame(minHeight: 28)
                    }.buttonStyle(.plain)
                }.offset(y: 16)
            }
            .frame(width: 200, height: 104).padding(.top, 14)
            Button(action: onContinue) {
                Text("继续阅读").font(.system(size: 15, weight: .semibold)).foregroundStyle(cream)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .background(Color(red: 0.129, green: 0.102, blue: 0.078), in: Capsule())
            }.buttonStyle(.plain).padding(.top, 14)
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    dayCircle733(i).frame(maxWidth: .infinity)
                }
            }.padding(.top, 14)
            Text(stats.streak > 0 ? "已连续阅读 \(stats.streak) 天 · 最长 \(stats.longestStreak) 天" : "开启连续阅读新记录")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(ink).padding(.top, 12)
            Text("每天阅读，创造新记录。").font(.system(size: 13)).foregroundStyle(sub).padding(.top, 2)
        }
        .padding(.horizontal, 16).padding(.vertical, 16).glass733(24)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onTapGesture { onEdit() }   // 阅读目标统计卡整卡点按生效（继续阅读按钮优先）
        .onAppear { animate733() }
        .onChange(of: stats.dailyGoal) { shown = 0; animate733() }
        .onChange(of: stats.todaySeconds733) { animate733() }
    }

    private func animate733() {
        withAnimation(.easeOut(duration: 0.9).delay(0.1)) { shown = ratio }
    }

    @ViewBuilder private func dayCircle733(_ i: Int) -> some View {
        ZStack {
            if i == todayIndex {
                Circle().fill(cream)
                Circle().stroke(track, lineWidth: 2.5)
                Circle().trim(from: 0, to: shown)
                    .stroke(brown, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(days[i]).font(.system(size: 12, weight: .bold)).foregroundStyle(ink)
            } else if i < todayIndex {
                Circle().fill(stats.metWeek733[i] ? brown : brown.opacity(0.28))
                Text(days[i]).font(.system(size: 12, weight: .medium)).foregroundStyle(stats.metWeek733[i] ? Color.white.opacity(0.95) : ink)   // 809 未达标brown28%浅底白字近白，改ink；达标实棕保留白
            } else {
                Circle().strokeBorder(brown.opacity(0.15), lineWidth: 1.5)
                Text(days[i]).font(.system(size: 12)).foregroundStyle(Color(red: 0.455, green: 0.396, blue: 0.353))
            }
        }.frame(width: 34, height: 34)
    }
}

struct SemiArc733: Shape {
    var progress: Double
    var animatableData: Double { get { progress } set { progress = newValue } }
    func path(in rect: CGRect) -> Path {
        let r = min(rect.width / 2, rect.height) - 4
        let c = CGPoint(x: rect.midX, y: rect.maxY - 4)
        var p = Path()
        p.addArc(center: c, radius: r, startAngle: .degrees(180),
                 endAngle: .degrees(180 + 180 * progress), clockwise: false)
        return p
    }
}
