import SwiftUI

// 1.23.249 电子书主页换成「阅」样式：当前阅读 / 阅读目标 / 书库（6 本 → 显示更多 = 书库页）
// 只用于电子书，漫画、影视、音乐不走这里。

enum Yue {
    static let accent = Color(red: 250 / 255, green: 120 / 255, blue: 33 / 255)
    static let card = Color(red: 0.95, green: 0.95, blue: 0.97)
    static let sec = Color(white: 0.56)
    static func title(_ t: String) -> some View {
        Text(t).font(.system(size: 22, weight: .bold, design: .serif))
    }
}

// MARK: 阅读目标（本机记录阅读时长）

@MainActor
final class ReadGoals: ObservableObject {
    static let shared = ReadGoals()
    @Published var dailyMinutes: Int { didSet { UserDefaults.standard.set(dailyMinutes, forKey: "reading.goal.minutes") } }
    @Published var yearTarget: Int { didSet { UserDefaults.standard.set(yearTarget, forKey: "reading.goal.year") } }
    @Published private(set) var days: [String: Int]   // yyyy-MM-dd → 秒
    private var since: Date?

    private init() {
        let u = UserDefaults.standard
        days = (u.dictionary(forKey: "reading.goal.days") as? [String: Int]) ?? [:]
        dailyMinutes = u.object(forKey: "reading.goal.minutes") as? Int ?? 10
        yearTarget = u.object(forKey: "reading.goal.year") as? Int ?? 12
    }
    static func key(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    func begin() { if since == nil { since = Date() } }
    func end() {
        guard let s = since else { return }
        since = nil
        let sec = Int(Date().timeIntervalSince(s))
        guard sec > 2 && sec < 6 * 3600 else { return }
        days[Self.key(Date()), default: 0] += sec
        UserDefaults.standard.set(days, forKey: "reading.goal.days")
    }
    func minutes(_ d: Date) -> Int { (days[Self.key(d)] ?? 0) / 60 }
    var todayMinutes: Int { minutes(Date()) }
    private func hit(_ d: Date) -> Bool { minutes(d) >= max(1, dailyMinutes) }
    /// 连续达标天数（今天还没达标不打断）
    var streak: Int {
        let cal = Calendar.current
        var d = Date(), n = 0
        if !hit(d) { d = cal.date(byAdding: .day, value: -1, to: d)! }
        while hit(d) { n += 1; d = cal.date(byAdding: .day, value: -1, to: d)! }
        return n
    }
    var longest: Int {
        let cal = Calendar.current
        let ds = days.keys.sorted()
        guard let f = ds.first else { return 0 }
        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd"
        guard var d = fmt.date(from: f) else { return streak }
        var best = 0, run = 0
        while d <= Date() {
            if hit(d) { run += 1; best = max(best, run) } else { run = 0 }
            d = cal.date(byAdding: .day, value: 1, to: d)!
        }
        return max(best, streak)
    }
    /// 本周一到周日是否达标
    var week: [Bool?] {
        var cal = Calendar(identifier: .gregorian); cal.firstWeekday = 2
        let start = cal.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
        let today = cal.startOfDay(for: Date())
        return (0..<7).map { i in
            let d = cal.date(byAdding: .day, value: i, to: start)!
            return d > today ? nil : hit(d)
        }
    }
}

// MARK: 主页内容

struct YueHomeContent: View {
    @ObservedObject private var store = ReadingStore.shared
    @ObservedObject private var goals = ReadGoals.shared
    let all: [ReadBook]
    let open: (ReadBook, Bool) -> Void
    let menu: (ReadBook) -> AnyView
    @State private var showLib = false
    @State private var editGoal = false

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            current
            goalCard
            library
        }
        .navigationDestination(isPresented: $showLib) { YueLibraryView(open: open, menu: menu) }
        .sheet(isPresented: $editGoal) { YueGoalSheet().presentationDetents([.height(330)]) }
    }

    // 当前阅读
    @ViewBuilder private var current: some View {
        let first: (ReadBook, ReadProgress?)? = store.continueList(.ebook).first.map { ($0.0, Optional($0.1)) }
            ?? all.sorted { $0.added > $1.added }.first.map { ($0, nil) }
        if let first {
            let b = first.0, p = first.1
            VStack(alignment: .leading, spacing: 12) {
                Yue.title("当前阅读").padding(.horizontal, 20)
                Button { open(b, true) } label: { hero(b, p) }
                    .buttonStyle(.plain)
                    .lockedContextMenu { menu(b) }
            }
        }
    }
    private func hero(_ b: ReadBook, _ p: ReadProgress?) -> some View {
        let pct = Int(((p?.percent ?? 0) * 100).rounded())
        return HStack(spacing: 18) {
            ReadingCoverView(book: b).frame(width: 118, height: 172)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
            VStack(alignment: .leading, spacing: 8) {
                Text(ReadingMeta.displayTitle(b)).font(.system(size: 21, weight: .bold, design: .serif)).lineLimit(2)
                if let a = b.author { Text(a).font(.subheadline).foregroundStyle(Yue.sec).lineLimit(1) }
                Text(p == nil ? "还没开始读" : "已读 \(pct)%").font(.footnote).foregroundStyle(Yue.sec)
                Text(p == nil ? "开始" : "继续").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    .padding(.horizontal, 26).frame(height: 36)
                    .background(Capsule().fill(Color(white: 0.2).opacity(0.85)))
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background {
            ZStack {
                ReadingCoverView(book: b).blur(radius: 40).scaleEffect(1.6)
                Color.white.opacity(0.62)
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .padding(.horizontal, 20)
        .contentShape(Rectangle())
    }

    // 阅读目标
    private var goalCard: some View {
        let today = goals.todayMinutes, target = max(1, goals.dailyMinutes)
        let year = Calendar.current.component(.year, from: Date())
        let done = all.filter { b in
            guard let p = store.prog(b.id), p.percent >= 0.999 else { return false }
            return Calendar.current.component(.year, from: p.updated) == year
        }.count
        return VStack(alignment: .leading, spacing: 12) {
            Yue.title("阅读目标").padding(.horizontal, 20)
            Button { editGoal = true } label: {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 22) {
                        ZStack {
                            Circle().stroke(Color.black.opacity(0.08), lineWidth: 9)
                            Circle().trim(from: 0, to: min(1, CGFloat(today) / CGFloat(target)))
                                .stroke(Yue.accent, style: StrokeStyle(lineWidth: 9, lineCap: .round)).rotationEffect(.degrees(-90))
                            VStack(spacing: 0) {
                                Text("\(today)").font(.title2.bold().monospacedDigit())
                                Text("分钟").font(.caption2).foregroundStyle(Yue.sec)
                            }
                        }
                        .frame(width: 76, height: 76)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("今日阅读").font(.caption).foregroundStyle(Yue.sec)
                            Text("\(today) / \(target) 分钟").font(.title3.bold().monospacedDigit())
                            Text(today >= target ? "今天的目标完成了" : "再读 \(target - today) 分钟就达成目标")
                                .font(.footnote).foregroundStyle(Yue.sec)
                        }
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 6) {
                        Text("连续阅读 \(goals.streak) 天").font(.subheadline.bold())
                        Text("· 最长 \(goals.longest) 天").font(.subheadline).foregroundStyle(Yue.sec)
                    }
                    HStack(spacing: 12) {
                        ForEach(Array(goals.week.enumerated()), id: \.offset) { i, ok in
                            Text(["一", "二", "三", "四", "五", "六", "日"][i]).font(.caption2.weight(.semibold))
                                .foregroundStyle(ok == true ? Color.white : Yue.sec)
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(ok == true ? Yue.accent : Color.black.opacity(0.06)))
                        }
                    }
                    HStack {
                        Text("\(String(year)) 年已读完 \(done) / \(goals.yearTarget) 本").font(.subheadline)
                        Spacer()
                        Capsule().fill(Color.black.opacity(0.08)).frame(width: 130, height: 5)
                            .overlay(alignment: .leading) {
                                Capsule().fill(Yue.accent).frame(width: 130 * min(1, CGFloat(done) / CGFloat(max(1, goals.yearTarget))), height: 5)
                            }
                    }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Yue.card))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
        }
    }

    // 书库 6 本
    private var library: some View {
        let six = Array(all.sorted { (store.prog($0.id)?.updated ?? $0.added) > (store.prog($1.id)?.updated ?? $1.added) }.prefix(6))
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Yue.title("书库")
                Spacer()
                Button { showLib = true } label: {
                    HStack(spacing: 2) { Text("显示更多"); Image(systemName: "chevron.right").font(.caption.weight(.semibold)) }
                        .font(.subheadline).foregroundStyle(Yue.accent)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            YueGrid(books: six, open: open, menu: menu).padding(.horizontal, 20)
        }
    }
}

struct YueBookCell: View {
    @ObservedObject private var store = ReadingStore.shared
    let b: ReadBook
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear.aspectRatio(0.69, contentMode: .fit)
                .overlay { ReadingCoverView(book: b) }
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 5, y: 3)
            Text(ReadingMeta.displayTitle(b)).font(.footnote.weight(.medium)).lineLimit(1)
            state
        }
    }
    @ViewBuilder private var state: some View {
        if let p = store.prog(b.id) {
            if p.percent >= 0.999 { Text("已读完").font(.caption2).foregroundStyle(Yue.sec) }
            else { Text("已读 \(max(1, Int((p.percent * 100).rounded())))%").font(.caption2).foregroundStyle(Yue.accent) }
        } else {
            Text("新").font(.caption2).foregroundStyle(Yue.sec)
        }
    }
}

struct YueGrid: View {
    let books: [ReadBook]
    let open: (ReadBook, Bool) -> Void
    let menu: (ReadBook) -> AnyView
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: 3)
    var body: some View {
        LazyVGrid(columns: cols, spacing: 20) {
            ForEach(books) { b in
                Button { open(b, false) } label: { YueBookCell(b: b) }
                    .buttonStyle(.plain)
                    .lockedContextMenu { menu(b) }
            }
        }
    }
}

// MARK: 书库页

struct YueLibraryView: View {
    @ObservedObject private var store = ReadingStore.shared
    let open: (ReadBook, Bool) -> Void
    let menu: (ReadBook) -> AnyView
    @State private var q = ""
    @State private var shelf = 0
    @AppStorage("reading.yue.list") private var asList = false

    private var all: [ReadBook] { store.list(.ebook).sorted { ReadExt.natural($0.title, $1.title) } }
    private func inShelf(_ b: ReadBook, _ s: Int) -> Bool {
        let p = store.prog(b.id)
        switch s {
        case 1: return p != nil && p!.percent < 0.999
        case 2: return p == nil
        case 3: return (p?.percent ?? 0) >= 0.999
        default: return true
        }
    }
    private var shown: [ReadBook] {
        let base = all.filter { inShelf($0, shelf) }
        let t = q.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return base }
        let hit = Set(ReadingSearch.match(base, t).map(\.id))
        return base.filter { hit.contains($0.id) || ($0.author ?? "").localizedCaseInsensitiveContains(t) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("书库").font(.system(size: 34, weight: .bold)).padding(.horizontal, 20)
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Yue.sec)
                    TextField("书名或作者", text: $q).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !q.isEmpty { Button { q = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Yue.sec) }.buttonStyle(.plain) }
                }
                .padding(.horizontal, 12).frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Yue.card))
                .padding(.horizontal, 20)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(0..<4, id: \.self) { i in
                            let n = all.filter { inShelf($0, i) }.count
                            Button { shelf = i } label: {
                                Text("\(["全部", "在读", "未读", "已读完"][i]) \(n)").font(.subheadline.weight(.medium))
                                    .foregroundStyle(shelf == i ? Color.white : Color.primary)
                                    .padding(.horizontal, 14).frame(height: 32)
                                    .background(Capsule().fill(shelf == i ? Color(white: 0.11) : Yue.card))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                HStack(alignment: .firstTextBaseline) {
                    Yue.title(["全部书籍", "在读", "未读", "已读完"][shelf])
                    Text("\(shown.count)").font(.headline).foregroundStyle(Yue.sec)
                    Spacer()
                    HStack(spacing: 2) {
                        modeBtn("square.grid.2x2", on: !asList) { asList = false }
                        modeBtn("list.bullet", on: asList) { asList = true }
                    }
                    .padding(2)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Yue.card))
                }
                .padding(.horizontal, 20)
                if shown.isEmpty {
                    Text(q.isEmpty ? "这里还没有书" : "没有找到「\(q)」").font(.footnote).foregroundStyle(Yue.sec)
                        .frame(maxWidth: .infinity).padding(.top, 40)
                } else if asList {
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { b in
                            Button { open(b, false) } label: { listRow(b) }
                                .buttonStyle(.plain)
                                .lockedContextMenu { menu(b) }
                        }
                    }
                    .padding(.horizontal, 20)
                } else {
                    YueGrid(books: shown, open: open, menu: menu).padding(.horizontal, 20)
                }
            }
            .padding(.top, 8).padding(.bottom, 60)
        }
        .scrollIndicators(.hidden)
        .background(Color.white.ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
    private func modeBtn(_ icon: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.footnote.weight(.semibold)).foregroundStyle(on ? Color.primary : Yue.sec)
                .frame(width: 40, height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(on ? Color.white : Color.clear))
        }
        .buttonStyle(.plain)
    }
    private func listRow(_ b: ReadBook) -> some View {
        HStack(spacing: 14) {
            ReadingCoverView(book: b).frame(width: 46, height: 66)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(ReadingMeta.displayTitle(b)).font(.body.weight(.medium)).lineLimit(1)
                if let a = b.author { Text(a).font(.caption).foregroundStyle(Yue.sec).lineLimit(1) }
            }
            Spacer()
            if let p = store.prog(b.id) {
                Text(p.percent >= 0.999 ? "已读完" : "\(Int((p.percent * 100).rounded()))%")
                    .font(.caption).foregroundStyle(p.percent >= 0.999 ? Yue.sec : Yue.accent)
            } else {
                Text("新").font(.caption).foregroundStyle(Yue.sec)
            }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

// MARK: 目标设置

struct YueGoalSheet: View {
    @ObservedObject private var goals = ReadGoals.shared
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("阅读目标").font(.title3.bold())
                Spacer()
                Button("完成") { dismiss() }.foregroundStyle(Yue.accent)
            }
            Stepper(value: $goals.dailyMinutes, in: 5...240, step: 5) {
                HStack { Text("每天阅读"); Spacer(); Text("\(goals.dailyMinutes) 分钟").foregroundStyle(Yue.sec) }
            }
            Stepper(value: $goals.yearTarget, in: 1...365) {
                HStack { Text("每年读完"); Spacer(); Text("\(goals.yearTarget) 本").foregroundStyle(Yue.sec) }
            }
            Text("阅读时长只在打开电子书时记录，存在本机。").font(.footnote).foregroundStyle(Yue.sec)
            Spacer()
        }
        .padding(24)
        .tint(Yue.accent)
    }
}
