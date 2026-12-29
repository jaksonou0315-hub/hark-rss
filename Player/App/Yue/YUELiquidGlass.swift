import SwiftUI

// 958 死代码清理：原液态玻璃/竖排/印章/圆相等零引用符号已删，只剩细线进度与书架路由。

// MARK: - 配色（958 瘦身：只留 YUEHairline 默认 tint 用的 gold，其余成员零引用已删）

enum YUEInk {
    /// 金（小标题、数字强调、细线）
    static let gold = Color(red: 0.882, green: 0.737, blue: 0.494)
}

// MARK: - 细线进度（1.5pt）

struct YUEHairline: View {
    let value: Double
    var tint: Color = YUEInk.gold
    var height: CGFloat = 1.5

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(red: 0.165, green: 0.122, blue: 0.09).opacity(0.14))   // 809 轨原象牙白18%压浅卡白压白，改ink14%
                Capsule().fill(tint).frame(width: g.size.width * CGFloat(clamped))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    private var clamped: Double { max(0, min(1, value)) }
}

// MARK: - 书架路由（iPhone 主页 / 书架共用）

/// iPhone 主页推入的书架页：shelf = 我的书架更多（管理页），
/// favorites = 我的收藏更多（482，原最近上架查看全部已取消）
enum YUEShelfRoute: Hashable {
    case shelf
    case favorites
    case continueReading // 612 继续阅读页（8.html）
    /// 首页阅读状态四格带筛选进书架（值与书架 shelfFilters 同序 1在读/2已读/3想读）
    case shelfFiltered(Int)
    /// 779 我的书籍新页面（全部书籍；筛选/排序初始值与书架同序）
    case allBooks(Int, Int)

    var isShelfManage: Bool {
        switch self {
        case .shelf, .shelfFiltered, .allBooks: return true
        case .favorites, .continueReading: return false
        }
    }
    var initialShelfFilter: Int {
        if case .shelfFiltered(let i) = self { return min(max(i, 0), 3) }
        if case .allBooks(let i, _) = self { return min(max(i, 0), 3) }
        return 0
    }
    var initialSort: Int {
        if case .allBooks(_, let i) = self { return min(max(i, 0), 3) }
        return 0
    }
    var isAllBooksPage: Bool {
        switch self { case .allBooks, .shelfFiltered: return true; default: return false }
    }
}
