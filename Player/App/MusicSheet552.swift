import SwiftUI

// MARK: - 音乐菜单统一底部弹窗（1.23.552，用户代码包 7 份 HTML 规格）
// 音乐部分全部菜单改底部弹出：音乐首页 / 歌手页 / 编辑歌手信息 /
// 常听歌曲页 / 专辑页 / 歌曲行 / 播放页，同一套弹窗规格——
// 623 起系统 sheet 呈现（BookSheet623 三模式，菜单 .fit），原自绘
// 暗幕/卡框/拖动退役；圆角 28、
// 内边距 0 14 16，抓手 38×5 白 45%（可下滑关闭）；
// 头图 50 圆角 10（歌手圆图）+ 标题 17 半粗 + 副题 13 白 60%；
// 快捷排高 64 圆角 16 间距 8 字 12；组题 13 白 55%（左距 6 下距 6）；
// 组卡圆角 16 白 10% 底、0.5 白 14% 边、组距 10；
// 行高 46 左距 16 字 16、图标占 24 宽右距 14、右值 14 白 60%、
// 箭头白 55%；分隔 0.5 白 13% 左距 54；说明小字 12 白 50%；
// 红字 #ff8a80 只给删除项、单独垫底。iPad 宽封顶 560 居中、
// 高封顶屏高-110 内容内部滚动。底换 Liquid Glass 2.0 Glass.clear +
// 各页主色派生 tint/底衬（HTML 渐变磨砂不照搬、不写死颜色）。

/// 底部弹窗外壳：623 改系统 sheet 呈现（用户代码三模式），
/// 菜单 .fit 高度=内容高；主题底保留：cream 电子书 paperBG+噪点，
/// 其它黑52%+tint42%+clear 玻璃（611 压暗口径，透字不回来）。
/// 调用点仍是 overlay 条件呈现，SystemSheet623 出现即弹 sheet、
/// 下滑/点外关回调 onClose。系统 sheet 贴屏底，底栏被盖住，
/// 最后一项不再被底栏遮（610/600 贴底预留退役）。
struct MusicSheet552<Content: View>: View {
    var tint: Color
    var cream614: Bool = false   // 614 电子书三点菜单奶油实底（2.html），默认深色不变
    var size623: SheetSize623 = .fit
    var neutral667: Bool = false   // 667 有声书播放页弹窗中性深底不用紫、圆角22
    var glass787: Bool = false     // 787 音乐/788 有声书：MusicSheetStyle 玻璃底（无 presentationBackground、圆角38、白字）
    var flat1058: Color? = nil     // 1058 手机有声书400版：平面实底（封面色）去玻璃，圆角38白字；默认nil旧行为不变
    var onClose: () -> Void
    @ViewBuilder var content: () -> Content
    @Environment(\.isWhitePage758) private var whitePage758
    /// 781 音乐白页菜单白底深字；电子书 cream614 奶油、有声书 neutral667 深底优先，不被白标记带偏
    private var white781: Bool { whitePage758 && !cream614 && !neutral667 && !glass787 && flat1058 == nil }

    var body: some View {
        if glass787 {
            // 787/788 玻璃底：不设 presentationBackground，系统液态玻璃；深色环境保白字可读
            SystemSheet623(size: size623, glass787: true, onClose: onClose) {
                sheetContent781
            }
        } else {
        SystemSheet623(size: size623, background: {
            ZStack {
                if let flat1058 {
                    flat1058   // 1058 平面实底，无玻璃无模糊
                } else if neutral667 {
                    Color(red: 0.11, green: 0.11, blue: 0.12)
                } else if cream614 {
                    EbookHomeInk769.bg   // 777 电子书三点菜单纸纹暖米底#F6EDE0（cream614仅电子书首页用）
                    Image(uiImage: YUEPkg621.noiseTile621).resizable(resizingMode: .tile)
                        .opacity(0.5)
                } else if white781 {
                    Color.white   // 781 音乐白页菜单纯白底，分组浅灰卡在子组件
                } else {
                    Color.black.opacity(0.52)
                    tint.opacity(0.42)
                    MusicGlassSurface(shape: Rectangle(), tint: tint.opacity(0.30), clear: true)
                }
            }
            .ignoresSafeArea()
        }, cornerRadius623: flat1058 != nil ? 38 : (neutral667 ? 22 : 28), onClose: onClose) {
            sheetContent781
        }
        }
    }

    @ViewBuilder private var sheetContent781: some View {
        // 781 白/奶油菜单字号锁定不跟系统文字大小变；深底（有声书/电台）保持原缩放不锁
        if cream614 || white781 || glass787 || flat1058 != nil {
            sheetStack781.dynamicTypeSize(.large)   // 字号锁定不跟系统文字大小变
        } else {
            sheetStack781
        }
    }

    private var sheetStack781: some View {
        VStack(spacing: 0) { content() }
            .padding(.horizontal, neutral667 ? 16 : 14)
            .padding(.top, neutral667 ? 8 : (cream614 ? 27 : 25))   // 原抓手区高，系统 dragIndicator 在其上方
            .padding(.bottom, neutral667 ? 16 : 20)   // 600 内容底距，最后一项不贴底
            .frame(maxWidth: 560)   // iPad 菜单宽封顶居中（系统 sheet 本就居中收窄）
            .frame(maxWidth: .infinity)
            .environment(\.colorScheme, (cream614 || white781) ? .light : .dark)
            .environment(\.isWhitePage758, white781)   // 781 把白分支明确传给菜单子组件；奶油/深底传 false 不串色
            .environment(\.isSheetGlass787, glass787)   // 787 子组件切玻璃分组/分隔/字色
            .preferredColorScheme((glass787 || flat1058 != nil) ? .dark : nil)   // 787/1058 白页上也走深色，白字可读
            .foregroundStyle(cream614 ? Color.ink623 : (white781 ? SourceInk759.primary : Color.white))
    }
}

/// 弹窗头：图（50）+ 标题 17 半粗 + 副题 13 白 60%；编辑歌手信息带返回钮
struct MusicSheetHead552<Leading: View>: View {
    var title: String
    var subtitle: String
    var onBack: (() -> Void)? = nil
    @ViewBuilder var leading: () -> Leading
    @Environment(\.isWhitePage758) private var white781   // 781 音乐白页菜单深字/浅灰分组；深底与奶油菜单为 false 原样
    @Environment(\.isSheetGlass787) private var glass787   // 787 玻璃分组白7.5%无描边/分隔SheetDivider/副字白50箭头白30
    
    var body: some View {
        HStack(spacing: 12) {
            if let onBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(white781 ? SourceInk759.primary : Color.white)
                        .frame(width: 34, height: 34)
                        .background { Circle().fill(white781 ? Color.black.opacity(0.06) : Color.white.opacity(0.14)) }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回").hit44(5)   // 663 返回钮34扩命中44，视觉/布局不变
            }
            leading()
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(white781 ? SourceInk759.primary : Color.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 13)).foregroundStyle(white781 ? SourceInk759.secondary : Color.white.opacity(glass787 ? 0.5 : 0.6))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4).padding(.bottom, 14)
    }
}

/// 快捷钮：高 64 圆角 16，图标 + 12 字
/// 652 flat652：播放页菜单平淡底白8%圆角14无玻璃无描边，pinkHeart652 已收藏粉心
struct MusicSheetQuick552: View {
    var title: String
    var icon: String
    var open = false
    var disabled = false
    var flat652 = false
    var pinkHeart652 = false
    var action: () -> Void
    @Environment(\.isWhitePage758) private var white781   // 781 音乐白页菜单深字/浅灰分组；深底与奶油菜单为 false 原样
    @Environment(\.isSheetGlass787) private var glass787   // 787 玻璃分组白7.5%无描边/分隔SheetDivider/副字白50箭头白30
    
    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 21))
                    .foregroundStyle(pinkHeart652
                        ? Color(red: 0xFF / 255, green: 0x6B / 255, blue: 0x8B / 255)   // 781 粉心例外保留
                        : (white781 ? SourceInk759.primary : Color.white))
                Text(title).font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(white781 ? SourceInk759.primary : Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .background {
                if glass787 {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.white.opacity(open ? 0.12 : 0.075))   // 787 sheetGroupGlass 同值无描边
                } else if white781 {
                    // 781 白底快捷格浅灰实底，展开态略深，无玻璃
                    RoundedRectangle(cornerRadius: flat652 ? 14 : 16, style: .continuous)
                        .fill(open ? Color.black.opacity(0.08) : SourceInk759.card)
                } else if flat652 {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(open ? 0.14 : 0.08))
                } else {
                    MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous),
                                      tint: Color.white.opacity(open ? 0.22 : 0.12), clear: true)
                }
            }
            .overlay {
                if glass787 {
                    EmptyView()   // 787 分组无描边
                } else if white781 {
                    RoundedRectangle(cornerRadius: flat652 ? 14 : 16, style: .continuous)
                        .strokeBorder(SourceInk759.cardLine, lineWidth: 0.5)
                } else if !flat652 {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 0.5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: glass787 ? 22 : (flat652 ? 14 : 16), style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }
}

/// 组题：13 白 55%
struct MusicSheetGroupTitle552: View {
    var text: String
    @Environment(\.isWhitePage758) private var white781   // 781 音乐白页菜单深字/浅灰分组；深底与奶油菜单为 false 原样
    @Environment(\.isSheetGlass787) private var glass787   // 787 玻璃分组白7.5%无描边/分隔SheetDivider/副字白50箭头白30
    var body: some View {
        Text(text).font(.system(size: 13)).foregroundStyle(white781 ? SourceInk759.secondary : Color.white.opacity(glass787 ? 0.5 : 0.55))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6).padding(.bottom, 6)
    }
}

/// 组卡：圆角 16 白 10% 玻璃，组距 10（最后一组 0）
/// 652 flat652：播放页菜单平淡底白8%圆角14无玻璃无描边
struct MusicSheetGroup552<Content: View>: View {
    var last = false
    var flat652 = false
    @ViewBuilder var content: () -> Content
    @Environment(\.isWhitePage758) private var white781   // 781 音乐白页菜单深字/浅灰分组；深底与奶油菜单为 false 原样
    @Environment(\.isSheetGlass787) private var glass787   // 787 玻璃分组白7.5%无描边/分隔SheetDivider/副字白50箭头白30
    
    var body: some View {
        VStack(spacing: 0) { content() }
            .background {
                if glass787 {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.white.opacity(0.075))   // 787 sheetGroupGlass 同值
                } else if white781 {
                    // 781 白底分组浅灰卡 #F6F6F9，无玻璃
                    RoundedRectangle(cornerRadius: flat652 ? 14 : 16, style: .continuous)
                        .fill(SourceInk759.card)
                } else if flat652 {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                } else {
                    MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous),
                                      tint: Color.white.opacity(0.10), clear: true)
                }
            }
            .overlay {
                if glass787 {
                    EmptyView()   // 787 分组无描边
                } else if white781 {
                    RoundedRectangle(cornerRadius: flat652 ? 14 : 16, style: .continuous)
                        .strokeBorder(SourceInk759.cardLine, lineWidth: 0.5)
                } else if !flat652 {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: glass787 ? 22 : (flat652 ? 14 : 16), style: .continuous))
            .padding(.bottom, last ? 0 : 10)
    }
}

/// 组内分隔：0.5 白 13% 左距 54；652 flat652 白8%
struct MusicSheetSep552: View {
    var flat652 = false
    @Environment(\.isWhitePage758) private var white781   // 781 音乐白页菜单深字/浅灰分组；深底与奶油菜单为 false 原样
    @Environment(\.isSheetGlass787) private var glass787   // 787 玻璃分组白7.5%无描边/分隔SheetDivider/副字白50箭头白30
    var body: some View {
        if glass787 {
            SheetDivider()   // 787 白10% 左距52
        } else {
            Rectangle().fill(white781 ? SourceInk759.divider : Color.white.opacity(flat652 ? 0.08 : 0.13))
                .frame(height: flat652 ? 1 : 0.5)
                .padding(.leading, 54)
        }
    }
}

/// 菜单行：高 46（带副说明 56），左距 16，图标占 24 右距 14
struct MusicSheetRow552: View {
    var title: String
    var icon: String
    var subtitle: String = ""
    var value: String = ""
    var red = false
    var chevron = false
    var open = false
    var disabled = false
    var flat652 = false   // 652 播放页菜单行高 48（默认 46 不变）
    var action: () -> Void
    @Environment(\.isWhitePage758) private var white781   // 781 音乐白页菜单深字/浅灰分组；深底与奶油菜单为 false 原样
    @Environment(\.isSheetGlass787) private var glass787   // 787 玻璃分组白7.5%无描边/分隔SheetDivider/副字白50箭头白30
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: icon)
                    .font(.system(size: 19))
                    .frame(width: 24)
                    .padding(.trailing, 14)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 16)).lineLimit(1).minimumScaleFactor(0.7)
                    if !subtitle.isEmpty {
                        Text(subtitle).font(.system(size: 11.5))
                            .foregroundStyle(white781 ? SourceInk759.secondary : Color.white.opacity(glass787 ? 0.5 : 0.55)).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if !value.isEmpty {
                    Text(value).font(.system(size: 14))
                        .foregroundStyle(white781 ? SourceInk759.secondary : Color.white.opacity(glass787 ? 0.5 : 0.6))
                        .lineLimit(1)
                }
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(white781 ? SourceInk759.tertiary : Color.white.opacity(glass787 ? 0.3 : 0.55))
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .padding(.leading, 6)
                }
            }
            // 781 白底删除红加深（原 #FF8A80 在白底太淡），普通行深字
            .foregroundStyle(red ? (white781 ? Color.red : Color(red: 1, green: 0.54, blue: 0.5))
                                 : (white781 ? SourceInk759.primary : Color.white))
            .padding(.horizontal, 16)
            .frame(height: subtitle.isEmpty ? (flat652 ? 48 : 46) : 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }
}

/// 展开子行：左缩进对齐主行文字，高 44 字 15
struct MusicSheetSubRow552: View {
    var title: String
    var icon: String
    var action: () -> Void
    @Environment(\.isWhitePage758) private var white781   // 781 音乐白页菜单深字/浅灰分组；深底与奶油菜单为 false 原样
    @Environment(\.isSheetGlass787) private var glass787   // 787 玻璃分组白7.5%无描边/分隔SheetDivider/副字白50箭头白30
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                    .frame(width: 24)
                    .padding(.trailing, 14)
                Text(title).font(.system(size: 15)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 8)
            }
            .foregroundStyle(white781 ? Color.black.opacity(0.85) : Color.white.opacity(glass787 ? 1 : 0.9))
            .padding(.leading, 54).padding(.trailing, 16)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 说明小字：12 白 50%（删除组下「共 N 首…」）
struct MusicSheetNote552: View {
    var text: String
    @Environment(\.isWhitePage758) private var white781   // 781 音乐白页菜单深字/浅灰分组；深底与奶油菜单为 false 原样
    @Environment(\.isSheetGlass787) private var glass787   // 787 玻璃分组白7.5%无描边/分隔SheetDivider/副字白50箭头白30
    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(white781 ? SourceInk759.secondary : Color.white.opacity(0.5))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8).padding(.top, -4).padding(.bottom, 10)
    }
}
