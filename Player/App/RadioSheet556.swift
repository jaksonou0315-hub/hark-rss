import SwiftUI

// MARK: - 电台三页 ⋯ 菜单改底部弹窗（1.23.556，用户代码包 3 份 HTML）
// 电台首页 / 全部电台 / 电台播放页。HTML 是三页整页效果图（深棕
// 复古底 #1a120c/#2a1c10 + 琥珀 #f5c06a），无单独菜单规格：弹窗
// 复用 552 MusicSheet552 统一规格（暗幕点外关闭、左右底距 8、
// 圆角 38、抓手下滑关闭、头图 50+标题 17+副题 13、快捷排高 64、
// 组卡圆角 16、行高 46、iPad 宽封顶 560），tint 换电台深棕派生，
// Liquid Glass 2.0 Glass.clear，HTML 磨砂不照搬。页面布局 / 背景图
// 原比例 / 播放页一屏不动，只换菜单呈现；功能与原菜单一致。

enum RadioSheet556 {
    /// 深棕 tint（HTML 底 #2a1c10 提亮派生，玻璃下压得住白字）
    static let tint = Color(red: 0.42, green: 0.27, blue: 0.14)
    /// 琥珀强调（HTML #f5c06a）
    static let amber = Color(red: 0.96, green: 0.75, blue: 0.42)
}

/// 弹窗里的推页行（NavigationLink 版 MusicSheetRow552，样式一致）
struct RadioSheetLinkRow556: View {
    var title: String
    var icon: String
    var route: RadioPage
    var onTap: () -> Void
    @Environment(\.musicStackID) private var stack623

    var body: some View {
        // 623 系统 sheet 内无导航栈，NavigationLink 会失效；改关弹窗后
        // 经 musicOpenRoute 推入所在栈（同 TrackMenu 前往歌手口径）
        Button {
            onTap()
            let stack = stack623 ?? "home"
            let r = MusicRoute.radio(route)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                NotificationCenter.default.post(name: .musicOpenRoute, object: nil,
                                                userInfo: ["stack": stack, "route": r])
            }
        } label: {
            HStack(spacing: 0) {
                Image(systemName: icon)
                    .font(.system(size: 19))
                    .frame(width: 24)
                    .padding(.trailing, 14)
                Text(title).font(.system(size: 16)).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.55))
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 16)
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 电台首页 ⋯（原自绘小面板：导入 / 排序 / 订阅 / 设置）

struct RadioHomeSheet556: View {
    @ObservedObject private var radio = RadioStore.shared
    var onImport: () -> Void
    var onSort: () -> Void
    var onClose: () -> Void

    var body: some View {
        MusicSheet552(tint: RadioSheet556.tint, onClose: onClose) {
            MusicSheetHead552(title: "电台",
                              subtitle: "\(radio.stations.count) 个电台 · 实时收听") {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 22))
                    .foregroundStyle(RadioSheet556.amber)
                    .frame(width: 50, height: 50)
                    .background { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.14)) }
            }
            MusicSheetGroup552 {
                MusicSheetRow552(title: "导入电台", icon: "square.and.arrow.down") { onImport() }
                MusicSheetSep552()
                MusicSheetRow552(title: "排序", icon: "arrow.up.arrow.down") { onSort() }
                MusicSheetSep552()
                RadioSheetLinkRow556(title: "电台订阅", icon: "dot.radiowaves.up.forward",
                                     route: .subs, onTap: onClose)
            }
            MusicSheetGroup552(last: true) {
                RadioSheetLinkRow556(title: "设置", icon: "gearshape",
                                     route: .settings, onTap: onClose)
            }
        }
    }
}

// MARK: - 全部电台 ⋯（原系统菜单：选择 / 竖排 / 网格）

struct RadioMoreSheet556: View {
    var count: Int
    var grid: Bool
    var onSelect: () -> Void
    var onLayout: (Bool) -> Void
    var onClose: () -> Void

    var body: some View {
        MusicSheet552(tint: RadioSheet556.tint, onClose: onClose) {
            MusicSheetHead552(title: "全部电台",
                              subtitle: "共 \(count) 台 · 实时收听") {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 22))
                    .foregroundStyle(RadioSheet556.amber)
                    .frame(width: 50, height: 50)
                    .background { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.14)) }
            }
            MusicSheetGroup552 {
                MusicSheetRow552(title: "选择", icon: "checkmark.circle",
                                 subtitle: "多选后可删除电台") { onSelect() }
            }
            MusicSheetGroupTitle552(text: "布局")
            MusicSheetGroup552(last: true) {
                MusicSheetRow552(title: "竖排", icon: "list.bullet",
                                 value: grid ? "" : "当前") { onLayout(false) }
                MusicSheetSep552()
                MusicSheetRow552(title: "网格", icon: "square.grid.2x2",
                                 value: grid ? "当前" : "") { onLayout(true) }
            }
        }
    }
}

// MARK: - 电台播放页 ⋯（原系统菜单：睡眠定时 / 收藏 / 分享）

struct RadioPlayerSheet556: View {
    var station: RadioStation
    var fav: Bool
    var sleepValue: String
    var onSleep: () -> Void
    var onFav: () -> Void
    var onClose: () -> Void

    var body: some View {
        MusicSheet552(tint: RadioSheet556.tint, onClose: onClose) {
            MusicSheetHead552(title: station.name,
                              subtitle: "\(RadioCategory.of(station)) · \(RadioStore.formatLabel(station))") {
                RadioLogo(station: station, size: 50)
            }
            HStack(spacing: 8) {
                MusicSheetQuick552(title: fav ? "取消收藏" : "收藏",
                                   icon: fav ? "heart.fill" : "heart") { onFav() }
                MusicSheetQuick552(title: "睡眠定时",
                                   icon: sleepValue.isEmpty ? "moon" : "moon.fill") { onSleep() }
                shareQuick
            }
            .padding(.bottom, 10)
            if !sleepValue.isEmpty {
                MusicSheetGroup552(last: true) {
                    MusicSheetRow552(title: "睡眠定时", icon: "moon.fill",
                                     value: sleepValue) { onSleep() }
                }
            }
        }
    }

    @ViewBuilder private var shareQuick: some View {
        if let u = URL(string: station.url) {
            ShareLink(item: u, subject: Text(station.name), message: Text(station.name)) {
                VStack(spacing: 5) {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 21))
                    Text("分享").font(.system(size: 12)).lineLimit(1)
                }
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity)
                .frame(height: 64)
                .background {
                    MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous),
                                      tint: Color.white.opacity(0.12), clear: true)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 0.5)
                }
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture().onEnded { onClose() })
        }
    }
}
