import SwiftUI

// 1.23.490 所有页面底部菜单统一用影视模块的这个：影视的底部菜单是 RootView 的系统 TabView
// （媒体库/文件源/服务器/设置 + 右侧独立搜索圆钮，iOS 26 液态玻璃胶囊、选中态高亮胶囊、
// 下滑缩小 minimizingTabBar）。音乐/电台/播客/有声书都在媒体库 tab 内，本来就用这一套；
// 电子书/漫画是全屏 cover（电子书原先无底部菜单、漫画自带书架/我的系统 TabView），
// 系统 TabView 没法在 cover 里原样复用，故抽这个同款玻璃胶囊组件给它们套：
// 主胶囊（图标+文字、选中高亮）+ 右侧独立搜索圆钮，尺寸/样式照根菜单。
// 点根菜单项 = 发通知让 RootView 切 tab + 本页 dismiss 退出全屏；各频道自己的功能项保留在主胶囊里。

extension Notification.Name {
    /// 1.23.490 电子书/漫画全屏页点底部菜单根项：object = 根 tab 号（0媒体库 1文件源 2服务器 3设置 4搜索）
    static let harkSwitchRootTab490 = Notification.Name("hark.switchRootTab490")
}

struct HarkBottomMenuItem490: Identifiable {
    let id: String
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void
}

/// 1.23.490 影视同款底部菜单：主玻璃胶囊 + 右侧搜索圆钮。dark = 深色页（白字），浅色页（电子书奶油/漫画纸面）深字。
struct HarkBottomMenu490: View {
    let items: [HarkBottomMenuItem490]
    var dark: Bool = false
    var onSearch: (() -> Void)? = nil
    /// 532 浅色页可选底衬：底色约70%不透明+上方24渐隐，列表字不再透过玻璃成噪点
    var backing: Color? = nil
    /// 579 底部弹窗打开时隐藏底栏：弹窗 overlay 在子页内、底栏是根视图
    /// safeAreaInset，层级上底栏压在弹窗+暗幕之上。隐藏只淡出+停触摸，
    /// safeAreaInset 占高不变，内容不跳；关弹窗恢复。
    var hidden: Bool = false

    private var fg: Color { dark ? .white : Color(red: 0.16, green: 0.13, blue: 0.11) }
    private var fgDim: Color { fg.opacity(0.62) }

    var body: some View {
        menuRow
            .overlay(alignment: .top) {
                if let backing {
                    LinearGradient(colors: [backing.opacity(0), backing.opacity(0.55)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 24)
                        .offset(y: -24)
                        .allowsHitTesting(false)
                }
            }
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
            .accessibilityHidden(hidden)
            .animation(.snappy(duration: 0.25), value: hidden)
    }

    private var menuRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(items) { item in
                    Button(action: item.action) {
                        VStack(spacing: 2) {
                            Image(systemName: item.icon)
                                .font(.system(size: 19, weight: item.selected ? .semibold : .regular))
                            Text(item.title)
                                .font(.system(size: 10, weight: item.selected ? .semibold : .regular))
                                .lineLimit(1)
                        }
                        .foregroundStyle(item.selected ? fg : fgDim)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background {
                            if item.selected {
                                Capsule().fill(fg.opacity(dark ? 0.22 : 0.10))
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(item.selected ? .isSelected : [])
                }
            }
            .padding(4)
            .background { if let backing { Capsule().fill(backing.opacity(0.70)) } }
            .glass(in: Capsule(), interactive: true)

            if let onSearch {
                Button(action: onSearch) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(fg)
                        .frame(width: 60, height: 60)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .background { if let backing { Circle().fill(backing.opacity(0.70)) } }
                .glass(in: Circle(), interactive: true)
                .accessibilityLabel("搜索")
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
        .padding(.top, 4)
    }
}

extension View {
    /// 1.23.490 全屏频道页套影视同款底部菜单（safeAreaInset 占高，内容自动让位，一页式页面预算随可用高走）
    func harkBottomMenu490(items: [HarkBottomMenuItem490], dark: Bool = false,
                           onSearch: (() -> Void)? = nil, backing: Color? = nil,
                           hidden: Bool = false) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            HarkBottomMenu490(items: items, dark: dark, onSearch: onSearch, backing: backing, hidden: hidden)
        }
    }
}

/// 1.23.490 根菜单项动作：通知 RootView 切 tab（调用方随后 dismiss 退出全屏）
enum HarkRootMenu490 {
    static func switchTab(_ tab: Int) {
        NotificationCenter.default.post(name: .harkSwitchRootTab490, object: tab)
    }
}
