import SwiftUI

// MARK: - 音乐菜单统一底部弹窗（1.23.552，用户代码包 7 份 HTML 规格）
// 音乐部分全部菜单改底部弹出：音乐首页 / 歌手页 / 编辑歌手信息 /
// 常听歌曲页 / 专辑页 / 歌曲行 / 播放页，同一套弹窗规格——
// 暗幕 rgba(8,12,10,.42) 点外关闭；弹窗左右/底距 8、圆角 38、
// 内边距 0 14 16，抓手 38×5 白 45%（可下滑关闭）；
// 头图 50 圆角 10（歌手圆图）+ 标题 17 半粗 + 副题 13 白 60%；
// 快捷排高 64 圆角 16 间距 8 字 12；组题 13 白 55%（左距 6 下距 6）；
// 组卡圆角 16 白 10% 底、0.5 白 14% 边、组距 10；
// 行高 46 左距 16 字 16、图标占 24 宽右距 14、右值 14 白 60%、
// 箭头白 55%；分隔 0.5 白 13% 左距 54；说明小字 12 白 50%；
// 红字 #ff8a80 只给删除项、单独垫底。iPad 宽封顶 560 居中、
// 高封顶屏高-110 内容内部滚动。底换 Liquid Glass 2.0 Glass.clear +
// 各页主色派生 tint/底衬（HTML 渐变磨砂不照搬、不写死颜色）。

/// 底部弹窗外壳：暗幕 + 底部滑入卡。
/// 1.23.584 先只弹出到屏幕三分之一，抓手往上拖展开到内容全高
/// （封顶屏高-110），展开态往下拖先收回三分之一、再拖关闭；
/// 内容比三分之一还矮时按内容高弹出（不留空玻璃）。内容可滚动。
struct MusicSheet552<Content: View>: View {
    var tint: Color
    var onClose: () -> Void
    @ViewBuilder var content: () -> Content
    @State private var expanded584 = false
    @State private var contentH584: CGFloat = 0
    @State private var drag584: CGFloat = 0   // 正=往下拖，负=往上拖
    @State private var dragging592 = false    // 592 拖抓手时锁内容滚动

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                // 592 暗幕单独淡入淡出，卡只滑入不叠 opacity（双动画文字发虚）
                Color(red: 8 / 255, green: 12 / 255, blue: 10 / 255).opacity(0.42)
                    .ignoresSafeArea()
                    .transition(.opacity)
                    .onTapGesture { onClose() }
                // 592 不再 ignoresSafeArea：GeometryReader 落在安全区内，
                // 安全区底边已含系统底栏/自绘底栏占高，卡底距 8 即在底栏上方
                card(screenH: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom,
                     availH: geo.size.height)
                    .frame(maxWidth: min(geo.size.width - 16, 560))
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom))   // 592 只滑不淡，文字不发虚
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .environment(\.colorScheme, .dark)
        // 开着锁后台刷新（同 LockedMenu），弹窗背后列表不重排、弹窗不跳
        .onAppear { MenuGate.opened() }
        .onDisappear { MenuGate.closed() }
    }

    /// 当前卡高：未展开 = min(内容高, 屏高/3)，展开 = min(内容高, 屏高-110)；
    /// 拖动中跟手增减（往下拖变矮即下滑观感，往上拖变高）
    private func cardH584(screenH: CGFloat, availH: CGFloat) -> CGFloat {
        // 592 展开封顶不超安全区可用高（底边在底栏上方、顶不顶状态栏）
        let maxH = max(min(screenH - 110, availH - 16), 240)
        let natural = contentH584 > 0 ? contentH584 : screenH / 3
        // 展开至少到屏高 62%（目录那种懒加载长列表量高会偏小，靠内部滚动补）
        let grown = natural > screenH / 3 ? max(natural, screenH * 0.62) : natural
        let base = expanded584 ? min(grown, maxH) : min(natural, screenH / 3)
        return min(max(base - drag584, 120), maxH)
    }

    private func card(screenH: CGFloat, availH: CGFloat) -> some View {
        // 592 抓手移出 ScrollView：原先抓手在滚动区内，上拖时内容滚动与
        // 卡高增长双手势同时跑，文字被双重位移成模糊双影；拖抓手时锁滚动
        VStack(spacing: 0) {
            Capsule().fill(Color.white.opacity(0.45))
                .frame(width: 38, height: 5)
                .frame(maxWidth: .infinity)
                .frame(height: 25)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { v in dragging592 = true; drag584 = v.translation.height }
                        .onEnded { v in
                            dragging592 = false
                            let dy = v.translation.height
                            let spring = Animation.spring(response: 0.32, dampingFraction: 0.86)
                            if dy < -60 || v.predictedEndTranslation.height < -140 {
                                withAnimation(spring) { expanded584 = true; drag584 = 0 }
                            } else if expanded584 && contentH584 > screenH / 3 && dy > 60 {
                                withAnimation(spring) { expanded584 = false; drag584 = 0 }
                            } else if !expanded584
                                        && (dy > 80 || v.predictedEndTranslation.height > 160) {
                                onClose()
                            } else {
                                withAnimation(spring) { drag584 = 0 }
                            }
                        }
                )
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) { content() }
                    .padding(.horizontal, 14).padding(.bottom, 16)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                        // 内容高含抓手 25，与原量高口径一致
                        if abs(h + 25 - contentH584) > 0.5 { contentH584 = h + 25 }
                    }
            }
            .scrollDisabled(dragging592)
        }
        .frame(height: cardH584(screenH: screenH, availH: availH))
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 38, style: .continuous)
                    .fill(tint.opacity(0.34))
                MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 38, style: .continuous),
                                  tint: tint.opacity(0.35), clear: true)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 38, style: .continuous)
                .stroke(Color.white.opacity(0.35), lineWidth: 0.5)
        }
        .shadow(color: Color.black.opacity(0.3), radius: 20, y: -5)
        .foregroundStyle(Color.white)
    }
}

/// 弹窗头：图（50）+ 标题 17 半粗 + 副题 13 白 60%；编辑歌手信息带返回钮
struct MusicSheetHead552<Leading: View>: View {
    var title: String
    var subtitle: String
    var onBack: (() -> Void)? = nil
    @ViewBuilder var leading: () -> Leading

    var body: some View {
        HStack(spacing: 12) {
            if let onBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 34, height: 34)
                        .background { Circle().fill(Color.white.opacity(0.14)) }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
            }
            leading()
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.6))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4).padding(.bottom, 14)
    }
}

/// 快捷钮：高 64 圆角 16，图标 + 12 字
struct MusicSheetQuick552: View {
    var title: String
    var icon: String
    var open = false
    var disabled = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 21))
                Text(title).font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .background {
                MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous),
                                  tint: Color.white.opacity(open ? 0.22 : 0.12), clear: true)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.18), lineWidth: 0.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }
}

/// 组题：13 白 55%
struct MusicSheetGroupTitle552: View {
    var text: String
    var body: some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.55))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6).padding(.bottom, 6)
    }
}

/// 组卡：圆角 16 白 10% 玻璃，组距 10（最后一组 0）
struct MusicSheetGroup552<Content: View>: View {
    var last = false
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(spacing: 0) { content() }
            .background {
                MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous),
                                  tint: Color.white.opacity(0.10), clear: true)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.bottom, last ? 0 : 10)
    }
}

/// 组内分隔：0.5 白 13% 左距 54
struct MusicSheetSep552: View {
    var body: some View {
        Rectangle().fill(Color.white.opacity(0.13))
            .frame(height: 0.5)
            .padding(.leading, 54)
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
    var action: () -> Void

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
                            .foregroundStyle(Color.white.opacity(0.55)).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if !value.isEmpty {
                    Text(value).font(.system(size: 14))
                        .foregroundStyle(Color.white.opacity(0.6))
                        .lineLimit(1)
                }
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .padding(.leading, 6)
                }
            }
            .foregroundStyle(red ? Color(red: 1, green: 0.54, blue: 0.5) : Color.white)
            .padding(.horizontal, 16)
            .frame(height: subtitle.isEmpty ? 46 : 56)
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
            .foregroundStyle(Color.white.opacity(0.9))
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
    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.5))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8).padding(.top, -4).padding(.bottom, 10)
    }
}
