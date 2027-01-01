import SwiftUI

// MARK: - 1.23.597 音乐子页面七页（用户代码包 音乐子页面 1–7）共用件
// 包内无 !important、无 zoom，单层 CSS 即最终级联；七页共用同一套数值：
// 页边距 16（外层已给）、大标题 32/800 行高 1.1、副题 14 白 55% 上距 5、
// 头下距 16；播放对高 44 间距 10 字 15/600 图标 17/15、下距 14；
// 胶囊字 13 内边距 7/13 圆角 16 间距 6、下距 16，选中白底 #111 字；
// 列表容器白 6% 圆角 18 上下内边距 2，行内边距 9/12 间距 12、
// 封面 44 圆角 9、歌名 15/600、次行 12 白 55% 上距 2、
// 分隔线左 66 右 12 白 7%；分区题 20/700 上距 26 下距 12。
// 与既有规则冲突处按既有规则：音乐无粉色（包内心形 #ff7b98、
// 收藏卡粉渐变、顶部粉色晕一律不带回，改白灰）、玻璃走真
// Liquid Glass 2.0 Glass.clear 垫在内容之下（包内 .glass 白 12%
// + blur 只作数值参照）、顶/底浮钮与渐隐是 App 统一 chrome
// （530 子页返回+右上三点、底栏统一），不在页内重复画。

enum MusicSub597 {
    static let sub = Color.white.opacity(0.55)
    static let ink = Color(red: 17 / 255, green: 17 / 255, blue: 17 / 255)   // #111
}

/// 页头：左大标题 + 数量副题，右下对齐操作胶囊（选择 / ＋新建）
struct MusicSubHead597<Trailing: View>: View {
    var title: String
    var sub: String?
    @ViewBuilder var trailing: Trailing
    @Environment(\.isWhitePage758) private var white781   // 781 白底副题翻黑55%

    init(title: String, sub: String?, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.sub = sub
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 32, weight: .heavy)).lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let sub {
                    Text(sub).font(.system(size: 14))
                        .foregroundStyle(white781 ? Color.black.opacity(0.55) : MusicSub597.sub)
                        .monospacedDigit().lineLimit(1).contentTransition(.numericText())   // 811 数量跟随筛选滚动数字
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 635 分类标题移到顶部中间（用户 HTML .nav-title）：分类名 17/700 白 +
/// 数量 12 白60% 上距2，居中；放导航栏 principal 位，左右各留 44 按钮位，
/// 无右上三点时标题依然居中。原左上大标题 32 + 数量块整块删掉。
struct MusicNavTitle635: View {
    var title: String
    var sub: String?
    @Environment(\.isWhitePage758) private var white781   // 781 音乐白页顶栏标题翻黑（调用方挂标记）
    var body: some View {
        VStack(spacing: 2) {
            Text(title).font(.system(size: 17, weight: .bold))
                .foregroundStyle(white781 ? Color.black : Color.white).lineLimit(1).truncationMode(.tail)
            if let sub {
                Text(sub).font(.system(size: 12))
                    .foregroundStyle((white781 ? Color.black : Color.white).opacity(0.6))
                    .monospacedDigit().lineLimit(1)
            }
        }
        .multilineTextAlignment(.center)
        .frame(minWidth: 120)
        .accessibilityElement(children: .combine)
    }
}

/// 头右操作胶囊（.act：15/600、内边距 7/14、圆角 16、白 10% 清玻璃）
struct MusicSubAct597: View {
    var title: String
    var disabled = false
    var action: () -> Void
    @Environment(\.isWhitePage758) private var white781   // 781 白底操作胶囊黑字淡灰底

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                .foregroundStyle(white781 ? Color.black : Color.white)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .background {
                    MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous),
                                      tint: (white781 ? Color.black : Color.white).opacity(0.10), clear: true, interactive: true)
                }
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .hit44(6)
    }
}

/// 随机播放（白底黑字，左）/ 播放全部（白 12% 清玻璃，右）成对胶囊
struct MusicSubPlayPair597: View {
    var disabled = false
    var solidPlay630 = false   // 630 收藏页/637 歌曲页 .btn-play-all 实心白16%无描边无玻璃（其余页原清玻璃）
    var onPlay: () -> Void
    var onShuffle: () -> Void
    @Environment(\.isWhitePage758) private var white781   // 781 白底：随机黑底白字、播放全部黑字浅灰底

    var body: some View {
        HStack(spacing: 10) {
            pill("随机播放", "shuffle", iconSize: 17, white: true, action: onShuffle)
            pill("播放全部", "play.fill", iconSize: 15, white: false, action: onPlay)
        }
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }

    private func pill(_ title: String, _ icon: String, iconSize: CGFloat,
                      white: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: iconSize, weight: .semibold))
                Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(white ? (white781 ? Color.white : MusicSub597.ink)
                             : (white781 ? Color.black : Color.white))
            .frame(maxWidth: .infinity).frame(height: 44)
            .contentShape(Capsule())
            .background {
                if white {
                    Capsule().fill(white781 ? Color.black : Color.white)
                } else if solidPlay630 {
                    Capsule().fill(white781 ? SourceInk759.card : Color.white.opacity(0.16))   // 781 浅灰 #F6F6F9
                } else {
                    MusicGlassSurface(shape: Capsule(),
                                      tint: (white781 ? Color.black : Color.white).opacity(0.12),
                                      clear: true, interactive: true)
                }
            }
        }
        .buttonStyle(MusicHomeCardPressStyle())
    }
}

/// 812 LibraryChipBar 居中版（用户代码）：工程无 LibraryChip/LibrarySortBar/
/// LibraryFilterBar/ChipMetrics，等价件是本共用排序/筛选胶囊条
/// （专辑/OST/歌曲排序、MV/最近筛选），按用户修改落地。
enum ChipMetrics812 {
    static let spacing: CGFloat = 8
    static let sideMargin: CGFloat = 16
    static let topGap: CGFloat = 0   // 上下距由调用处既有 padding 给，不叠加
}

/// 812 通用居中容器：放得下就居中，放不下就靠左横滑（用户原样）
struct CenteredChipRow812<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: ChipMetrics812.spacing) { content() }
                .fixedSize(horizontal: true, vertical: false)   // 818 真测宽，放不下走横滑分支
                .padding(.horizontal, ChipMetrics812.sideMargin)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: ChipMetrics812.spacing) { content() }
                    .padding(.horizontal, ChipMetrics812.sideMargin)
            }
        }
        .frame(maxWidth: .infinity)   // 818 居中分支靠容器居中，不撑测宽
        .padding(.top, ChipMetrics812.topGap)
    }
}

/// 一排排序/筛选胶囊（812 居中版：放得下居中、放不下横滑；选中白底 #111 字，
/// 未选白 7% 清玻璃、白 72% 字；781 白底选中黑底白字、未选黑字浅灰底）
/// 637 歌曲页 flat637：未选改平淡底白 10% 无亮边无玻璃、白 75% 字，选中白底 #111 不变
/// 812 ascending 非 nil 时为排序条：箭头始终占位（未选中隐藏），字重固定 14 medium，
/// 切换选中宽度不变；nil 为筛选条无箭头。
struct MusicSubChips597: View {
    var items: [String]
    var selected: String?
    var flat637 = false
    var ascending: Bool? = nil   // 812 排序方向；nil = 筛选条
    var tap: (String) -> Void
    @Environment(\.isWhitePage758) private var white781   // 781 白底选中黑底白字、未选黑字浅灰底

    var body: some View {
        CenteredChipRow812 {
            ForEach(items, id: \.self) { s in
                let on = s == selected
                Button { tap(s) } label: {
                    // 812 LibraryChip label 原样：字重固定、箭头始终占位
                    HStack(spacing: 4) {
                        Text(s)
                        if let ascending {
                            Image(systemName: ascending ? "arrow.up" : "arrow.down")
                                .font(.system(size: 11, weight: .bold))
                                .opacity(on ? 1 : 0)                 // 未选中隐藏但占位
                                .contentTransition(.symbolEffect(.replace))
                        }
                    }
                    .font(.system(size: 14, weight: .medium))              // 不再随选中变粗
                    .lineLimit(1)
                    .foregroundStyle(on ? (white781 ? Color.white : MusicSub597.ink)
                                     : (white781 ? Color.black : Color.white).opacity(flat637 ? 0.75 : 0.72))
                    .padding(.horizontal, 13).padding(.vertical, 7)
                    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(white781 ? Color.black : Color.white)
                        } else if flat637 {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(white781 ? Color.black.opacity(0.05) : Color.white.opacity(0.10))
                        } else {
                            MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous),
                                              tint: (white781 ? Color.black : Color.white).opacity(0.07),
                                              clear: true, interactive: true, rim: false)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, -16)   // 出血到屏边，sideMargin 16 使首胶囊距屏边 16（同改前）
        .dynamicTypeSize(.large)     // 812 字号锁定
        .sensoryFeedback(.selection, trigger: "\(selected ?? "")|\(ascending.map(String.init) ?? "-")")   // 818 单震
    }
}

extension View {
    /// 列表大容器（.list：白 6% 清玻璃、圆角 18、上下内边距 2，玻璃在行之下；781 白底浅灰卡 #F6F6F9）
    func musicSubList597() -> some View {
        modifier(MusicSubList597Mod781())
    }

    /// 分区题行（.sec：20/700，上距 26 下距 12 由调用处间距给）
    func musicSubSection597() -> some View {
        font(.system(size: 20, weight: .bold)).lineLimit(1)
    }
}

private struct MusicSubList597Mod781: ViewModifier {
    @Environment(\.isWhitePage758) private var white781
    func body(content: Content) -> some View {
        content.padding(.vertical, 2)
            .background {
                if white781 {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(SourceInk759.card)
                } else {
                    MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 18, style: .continuous),
                                      tint: Color.white.opacity(0.06), clear: true, rim: false)
                }
            }
    }
}

/// 行间分隔线（左 66 = 内边距 12 + 封面 44 + 间距 12 − 2，右 12，白 7%）
struct MusicSubDivider597: View {
    var leading: CGFloat = 66
    var trailing: CGFloat = 12
    var opacity: Double = 0.07
    var ink806: Color? = nil   // 806 歌手页按背景明暗显式传墨色
    @Environment(\.colorScheme) private var scheme738   // 738 歌手页浅底时分隔线翻黑，其余深色页不变
    var body: some View {
        Rectangle().fill((ink806 ?? (scheme738 == .dark ? Color.white : Color.black)).opacity(opacity)).frame(height: 1)
            .padding(.leading, leading).padding(.trailing, trailing)
    }
}

/// 七页共用歌曲行：封面 44 / 歌名 15/600 / 次行 12 白 55%；
/// 右侧按页：收藏心（白心，无粉）/ 格式牌+三点 / 时长+三点。
/// 长按菜单与三点底部弹窗走既有 TrackMenu / TrackMenu550Button，不变。
struct MusicSubTrackRow597: View {
    enum Trailing { case heart, formatMenu, durationMenu, menuOnly }   // 606 歌手详情行右侧只有三点
    var track: MusicTrack
    var subtitle: String
    var trailing: Trailing
    var select: MusicSelect? = nil
    var artist628 = false   // 628 歌手页 .song-row：高 56、内边距 6/14（其余页原 12/9 不变）
    var pinkHeart630 = false   // 630 仅收藏页 .fav-heart 粉 #ff6b8b（用户确认，其他音乐页不带粉）
    var playingTitle649 = false   // 649 最近播放正在播放行歌名提亮白/700（封面动画保留，其余页原样）
    var ink806: Color? = nil   // 806 歌手页按背景明暗显式传墨色，不只靠 colorScheme 环境
    var pad1063 = false   // 1063 iPad 歌手页排行行：封面52/歌名16/副题13（默认关，手机不变）
    var action: () -> Void
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var offline = MusicOffline.shared
    @ObservedObject private var fav = FavoriteManager.shared
    @State private var heartPressed = false
    @Environment(\.colorScheme) private var scheme738   // 738 歌手页浅底黑字，其余深色页不变
    private var ink738: Color { ink806 ?? (scheme738 == .dark ? .white : .black) }
    private var sub738: Color { ink738.opacity(0.55) }

    var body: some View {
        let now = player.current?.id == track.id
        let sel = select?.on == true
        HStack(spacing: 12) {
            Button { if sel { select?.toggle() } else { action() } } label: {
                HStack(spacing: 12) {
                    if sel { MusicCheck(on: select?.picked == true, ink806: ink806) }
                    ZStack {
                        MusicCover(cover: track.cover, size: pad1063 ? 52 : 44, corner: 9)
                        if now {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.black.opacity(0.45)).frame(width: pad1063 ? 52 : 44, height: pad1063 ? 52 : 44)
                            MusicLGBars(playing: player.playing, color: .white)   // 781 封面黑罩上小柱保持白，不随白底翻黑
                        }
                    }
                    .musicCoverRim(9)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.system(size: pad1063 ? 16 : 15, weight: playingTitle649 && now ? .bold : .semibold))
                            .foregroundStyle(ink738).lineLimit(1).truncationMode(.tail)
                        Text(subtitle).font(.system(size: pad1063 ? 13 : 12))
                            .foregroundStyle(sub738).lineLimit(1).truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if offline.downloading.contains(track.id) { ProgressView().controlSize(.mini) }
            trailingView(sel: sel)
        }
        .padding(.horizontal, artist628 ? 14 : 12).padding(.vertical, artist628 ? 6 : 9)
        .frame(minHeight: artist628 ? 56 : nil)
        .lockedContextMenu { if !sel { TrackMenu(tracks: [track], onSelect: select?.begin) } }
    }

    @ViewBuilder private func trailingView(sel: Bool) -> some View {
        switch trailing {
        case .heart:
            Button {
                heartPressed = true
                withAnimation(.spring(response: 0.32, dampingFraction: 0.48)) {
                    fav.toggleTrack(track.id)
                }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { heartPressed = false }
            } label: {
                Image(systemName: fav.isTrackFavorite(track.id) ? "heart.fill" : "heart")
                    .font(.system(size: 18))
                    .foregroundStyle(pinkHeart630 && fav.isTrackFavorite(track.id)
                                     ? Color(red: 1, green: 107 / 255, blue: 139 / 255) : ink738)
                    .scaleEffect(heartPressed ? 1.35 : 1)
                    .frame(width: 36, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(fav.isTrackFavorite(track.id) ? "取消收藏" : "收藏")
        case .formatMenu:
            MusicSubFormatTag597(track: track, ink806: ink806)
            if !sel { menuButton }
        case .menuOnly:
            if !sel { menuButton }
        case .durationMenu:
            if let d = track.duration {
                Text(MusicTime.text(d)).font(.system(size: 12)).monospacedDigit()
                    .foregroundStyle(sub738)
            }
            if !sel { menuButton }
        }
    }

    private var menuButton: some View {
        TrackMenu550Button(track: track) {
            Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold))
                .foregroundStyle(sub738)
                .frame(width: 32, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("更多").hit44(4)
    }
}

/// 格式小牌（637 .fmt：10 白 45%、白 18% 描边、圆角 5、内边距 1/5、无底；不认识的扩展名不显示）
struct MusicSubFormatTag597: View {
    var track: MusicTrack
    var ink806: Color? = nil   // 806 浅底格式牌翻黑
    @Environment(\.isWhitePage758) private var white781   // 781 白底格式牌翻黑
    private static let known: Set<String> = ["flac", "alac", "m4a", "mp3", "aac", "wav",
                                             "aiff", "aif", "ape", "wv", "dsf", "dff", "ogg", "opus"]
    var body: some View {
        let e = track.file.ext
        if Self.known.contains(e) {
            Text(e == "m4a" ? "M4A" : e.uppercased())
                .font(.system(size: 10))
                .foregroundStyle((ink806 ?? (white781 ? Color.black : Color.white)).opacity(0.45))
                .padding(.horizontal, 5).padding(.vertical, 1)
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke((ink806 ?? (white781 ? Color.black : Color.white)).opacity(0.18), lineWidth: 1)
                }
        }
    }
}
