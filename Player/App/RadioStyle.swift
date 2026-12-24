import SwiftUI

// MARK: - 803 电台统一组件（用户 RadioStyle.swift，数值原样，字号锁定）
// 适配（数值不变）：台标是 RadioLogo 真视图（异步封面/生成台标）不是同步 Image，
// Tile/Row/Grid 的 logo 改泛型视图闭包；横边距可传参（页面容器已有边距时补差到总边距，
// 默认值 = 用户原值）；Tile 可选 detail/playing 金圈、Row 可选整行点按/收藏心/搜索高亮、
// SectionHeader trailing 可传视图（查看全部 NavigationLink / 清除钮 / 换一批）。

// MARK: - 统一样式（与「全部电台」一致）
enum RadioStyle {
    static let gold = Color(red: 0.91, green: 0.72, blue: 0.39)        // #E8B864 选中
    static let goldInk = Color(red: 0.23, green: 0.16, blue: 0.07)     // #3A2A12 选中文字
    static let chipFill = Color(red: 0.24, green: 0.18, blue: 0.14).opacity(0.55)
    static let smoke = Color(red: 0.15, green: 0.11, blue: 0.09).opacity(0.55)
    static let secondary = Color.white.opacity(0.5)
}

/// 烟灰玻璃：顶栏圆按钮、搜索框、播放钮共用
struct SmokeGlass<S: Shape>: ViewModifier {
    var shape: S
    /// 818 长列表逐行 lite：只留烟灰平填+描边，不挂 ultraThinMaterial
    /// （每行一个 backdrop blur 是滚动掉帧源；36pt 小圆在深底上与带
    /// material 观感近乎一致，803 烟灰数值不变）
    var lite818 = false
    @ViewBuilder func body(content: Content) -> some View {
        if lite818 {
            content
                .background(RadioStyle.smoke, in: shape)
                .overlay(shape.stroke(.white.opacity(0.10), lineWidth: 0.5))
        } else {
            content
                .background(RadioStyle.smoke, in: shape)
                .background(.ultraThinMaterial.opacity(0.6), in: shape)
                .overlay(shape.stroke(.white.opacity(0.10), lineWidth: 0.5))
        }
    }
}
extension View {
    func smokeGlass<S: Shape>(_ shape: S, lite818: Bool = false) -> some View {
        modifier(SmokeGlass(shape: shape, lite818: lite818))
    }
}

// MARK: - 分类标签（平面，选中金色）
struct RadioChip: View {
    let title: String
    var selected = false
    var icon: String? = nil   // 803 搜索历史时钟图标（可选，数值同原胶囊）
    var action: () -> Void = {}

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selected ? RadioStyle.goldInk : .white.opacity(0.6))
                }
                Text(title)
                    .font(.system(size: 15, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? RadioStyle.goldInk : .white.opacity(0.78))
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .frame(height: 34)
            .background(selected ? RadioStyle.gold : RadioStyle.chipFill, in: .capsule)
            .overlay(Capsule().stroke(.white.opacity(selected ? 0 : 0.08), lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // 818 只纵向扩命中至 44：原 hit44(5) 四边扩，横排间距 8 时相邻胶囊
        // 命中区横向重叠 2pt 会抢点；纵向扩不改布局、横向不越界
        .padding(.vertical, 5).contentShape(Rectangle()).padding(.vertical, -5)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .dynamicTypeSize(.large)
    }
}

// MARK: - 搜索框
struct RadioSearchField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    var onCancel: () -> Void
    var onSubmit: () -> Void = {}
    var horizontalPadding: CGFloat = 16

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.65))
                TextField("", text: $text,
                          prompt: Text("电台名称、频率或分类").foregroundStyle(.white.opacity(0.42))).tint(.textSelection833)
                    .font(.system(size: 17))
                    .foregroundStyle(.white)
                    .tint(RadioStyle.gold)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused(focused)
                    .submitLabel(.search)
                    .onSubmit(onSubmit)
                if !text.isEmpty {
                    Button { text = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.white.opacity(0.4))
                    }
                    .buttonStyle(.plain)
                    .hit44(7)
                    .accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .smokeGlass(Capsule())

            Button("取消", action: onCancel)
                .font(.system(size: 17))
                .foregroundStyle(.white.opacity(0.9))
                .buttonStyle(.plain)
                .hit44(6)   // 800 取消命中区扩至 44（不改布局）
        }
        .padding(.horizontal, horizontalPadding)
        .dynamicTypeSize(.large)
    }
}

// MARK: - 网格图块（全部电台 / 最近收听 共用）
struct RadioStationTile<Logo: View>: View {
    let name: String
    var detail: String? = nil
    var playing = false
    @ViewBuilder var logo: (CGFloat) -> Logo

    var body: some View {
        VStack(spacing: 7) {
            GeometryReader { g in
                logo(g.size.width)
                    .frame(width: g.size.width, height: g.size.width)
                    .clipShape(.rect(cornerRadius: 20, style: .continuous))
                    .overlay {
                        if playing {
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .stroke(RadioStyle.gold, lineWidth: 2)
                        }
                    }
            }
            .aspectRatio(1, contentMode: .fit)
            VStack(spacing: 1) {
                Text(name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(playing ? RadioStyle.gold : .white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let detail {
                    Text(detail)
                        .font(.system(size: 13))
                        .foregroundStyle(RadioStyle.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .dynamicTypeSize(.large)
    }
}

struct RadioGrid<Item: Identifiable, Cell: View>: View {
    let items: [Item]
    var columns = 4
    var horizontalPadding: CGFloat = 20
    @ViewBuilder var cell: (Item) -> Cell

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
                                 count: max(1, columns)),
                  alignment: .leading, spacing: 16) {
            ForEach(items) { item in cell(item) }
        }
        .padding(.horizontal, horizontalPadding)
    }
}

// MARK: - 结果行（无大卡片）
struct RadioStationRow<Logo: View>: View {
    let name: String
    let detail: String          // 如「外语 · 直播」
    var isPlaying = false   // 当前台（金名）；paused 时图标仍为播放
    var paused = false
    var favorite = false
    var highlight: String? = nil   // 803 搜索命中词金色高亮
    var horizontalPadding: CGFloat = 20
    @ViewBuilder var logo: () -> Logo
    var onTap: (() -> Void)? = nil
    var onPlay: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            // 818 整行点按与行内播放钮拆成两个不重叠的 Button（原整行
            // onTapGesture 叠在播放 Button 之上可能双触发 toggle：点播放
            // 播了又被整行手势暂停）；左半（台标/台名/空白）走 onTap ?? onPlay，
            // 播放钮只走 onPlay，toggle 语义与真机现状一致、只触发一次
            Button(action: onTap ?? onPlay) {
                HStack(spacing: 14) {
                    logo()
                        .frame(width: 50, height: 50)
                        .clipShape(.rect(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(attributedName)
                                .font(.system(size: 16, weight: .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            if favorite {
                                Image(systemName: "heart.fill").font(.system(size: 11))
                                    .foregroundStyle(Color(red: 1, green: 0.42, blue: 0.46))
                            }
                        }
                        Text(detail)
                            .font(.system(size: 13))
                            .foregroundStyle(RadioStyle.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 8)
                }
                .frame(height: 68)   // 818 左半命中高与整行 68 一致（原整行手势口径）
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Button(action: onPlay) {
                Image(systemName: isPlaying && !paused ? "pause.fill" : "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .offset(x: isPlaying && !paused ? 0 : 1.5)
                    .frame(width: 36, height: 36)
                    .smokeGlass(Circle(), lite818: true)   // 818 长列表逐行去 material（见 SmokeGlass）
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .hit44(4)
            .accessibilityLabel(isPlaying && !paused ? "暂停" : "播放")
        }
        .frame(height: 68)
        .padding(.horizontal, horizontalPadding)
        .dynamicTypeSize(.large)
    }

    private var attributedName: AttributedString {
        var out = AttributedString(name)
        out.foregroundColor = isPlaying ? RadioStyle.gold : .white
        guard let t = highlight?.trimmingCharacters(in: .whitespaces), !t.isEmpty,
              let r = name.range(of: t, options: .caseInsensitive) else { return out }
        let lo: Int = name.distance(from: name.startIndex, to: r.lowerBound)
        let hi: Int = name.distance(from: name.startIndex, to: r.upperBound)
        let start: AttributedString.Index = out.index(out.startIndex, offsetByCharacters: lo)
        let end: AttributedString.Index = out.index(out.startIndex, offsetByCharacters: hi)
        out[start..<end].foregroundColor = RadioStyle.gold
        return out
    }
}

/// 行间分割线：白 9%，让出图标
struct RadioRowDivider: View {
    var leading: CGFloat = 84
    var trailing: CGFloat = 20
    var body: some View {
        Rectangle().fill(.white.opacity(0.09)).frame(height: 0.5)
            .padding(.leading, leading).padding(.trailing, trailing)
    }
}

// MARK: - 分区标题
struct RadioSectionHeader<Trailing: View>: View {
    let title: String
    var horizontalPadding: CGFloat = 20
    var topPadding: CGFloat = 22
    var bottomPadding: CGFloat = 12
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
            Spacer()
            trailing()
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.top, topPadding)
        .padding(.bottom, bottomPadding)
        .dynamicTypeSize(.large)
    }
}

extension RadioSectionHeader where Trailing == Text {
    init(title: String, trailing: String? = nil,
         horizontalPadding: CGFloat = 20, topPadding: CGFloat = 22, bottomPadding: CGFloat = 12) {
        self.title = title
        self.horizontalPadding = horizontalPadding
        self.topPadding = topPadding
        self.bottomPadding = bottomPadding
        self.trailing = { Text(trailing ?? "").font(.system(size: 14)).foregroundStyle(.white.opacity(0.45)) }
    }
}
