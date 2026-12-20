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
                    Text(sub).font(.system(size: 14)).foregroundStyle(MusicSub597.sub)
                        .monospacedDigit().lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 头右操作胶囊（.act：15/600、内边距 7/14、圆角 16、白 10% 清玻璃）
struct MusicSubAct597: View {
    var title: String
    var disabled = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                .foregroundStyle(Color.white)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .background {
                    MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous),
                                      tint: Color.white.opacity(0.10), clear: true, interactive: true)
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
    var onPlay: () -> Void
    var onShuffle: () -> Void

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
            .foregroundStyle(white ? MusicSub597.ink : Color.white)
            .frame(maxWidth: .infinity).frame(height: 44)
            .contentShape(Capsule())
            .background {
                if white {
                    Capsule().fill(Color.white)
                } else {
                    MusicGlassSurface(shape: Capsule(), tint: Color.white.opacity(0.12),
                                      clear: true, interactive: true)
                }
            }
        }
        .buttonStyle(MusicHomeCardPressStyle())
    }
}

/// 一排排序/筛选胶囊（自然宽左对齐；选中白底 #111 字，未选白 7% 清玻璃、白 72% 字）
struct MusicSubChips597: View {
    var items: [String]
    var selected: String?
    var tap: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(items, id: \.self) { s in
                    let on = s == selected
                    Button { tap(s) } label: {
                        Text(s).font(.system(size: 13, weight: on ? .semibold : .regular))
                            .lineLimit(1)
                            .foregroundStyle(on ? MusicSub597.ink : Color.white.opacity(0.72))
                            .padding(.horizontal, 13).padding(.vertical, 7)
                            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .background {
                                if on {
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill(Color.white)
                                } else {
                                    MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous),
                                                      tint: Color.white.opacity(0.07),
                                                      clear: true, interactive: true, rim: false)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 2)
        }
        .padding(.horizontal, -16)
        .scrollClipDisabled()
    }
}

extension View {
    /// 列表大容器（.list：白 6% 清玻璃、圆角 18、上下内边距 2，玻璃在行之下）
    func musicSubList597() -> some View {
        padding(.vertical, 2)
            .background {
                MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 18, style: .continuous),
                                  tint: Color.white.opacity(0.06), clear: true, rim: false)
            }
    }

    /// 分区题行（.sec：20/700，上距 26 下距 12 由调用处间距给）
    func musicSubSection597() -> some View {
        font(.system(size: 20, weight: .bold)).lineLimit(1)
    }
}

/// 行间分隔线（左 66 = 内边距 12 + 封面 44 + 间距 12 − 2，右 12，白 7%）
struct MusicSubDivider597: View {
    var leading: CGFloat = 66
    var body: some View {
        Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)
            .padding(.leading, leading).padding(.trailing, 12)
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
    var action: () -> Void
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var offline = MusicOffline.shared
    @ObservedObject private var fav = FavoriteManager.shared
    @State private var heartPressed = false

    var body: some View {
        let now = player.current?.id == track.id
        let sel = select?.on == true
        HStack(spacing: 12) {
            Button { if sel { select?.toggle() } else { action() } } label: {
                HStack(spacing: 12) {
                    if sel { MusicCheck(on: select?.picked == true) }
                    ZStack {
                        MusicCover(cover: track.cover, size: 44, corner: 9)
                        if now {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.black.opacity(0.45)).frame(width: 44, height: 44)
                            MusicLGBars(playing: player.playing)
                        }
                    }
                    .musicCoverRim(9)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.white).lineLimit(1).truncationMode(.tail)
                        Text(subtitle).font(.system(size: 12))
                            .foregroundStyle(MusicSub597.sub).lineLimit(1).truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if offline.downloading.contains(track.id) { ProgressView().controlSize(.mini) }
            trailingView(sel: sel)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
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
                    .foregroundStyle(Color.white)
                    .scaleEffect(heartPressed ? 1.35 : 1)
                    .frame(width: 36, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(fav.isTrackFavorite(track.id) ? "取消收藏" : "收藏")
        case .formatMenu:
            MusicSubFormatTag597(track: track)
            if !sel { menuButton }
        case .menuOnly:
            if !sel { menuButton }
        case .durationMenu:
            if let d = track.duration {
                Text(MusicTime.text(d)).font(.system(size: 12)).monospacedDigit()
                    .foregroundStyle(MusicSub597.sub)
            }
            if !sel { menuButton }
        }
    }

    private var menuButton: some View {
        TrackMenu550Button(track: track) {
            Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.55))
                .frame(width: 32, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("更多").hit44(4)
    }
}

/// 格式小牌（.tag：10 白 50%、白 18% 描边、圆角 5、内边距 1/5；不认识的扩展名不显示）
struct MusicSubFormatTag597: View {
    var track: MusicTrack
    private static let known: Set<String> = ["flac", "alac", "m4a", "mp3", "aac", "wav",
                                             "aiff", "aif", "ape", "wv", "dsf", "dff", "ogg", "opus"]
    var body: some View {
        let e = track.file.ext
        if Self.known.contains(e) {
            Text(e == "m4a" ? "M4A" : e.uppercased())
                .font(.system(size: 10)).foregroundStyle(Color.white.opacity(0.5))
                .padding(.horizontal, 5).padding(.vertical, 1)
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                }
        }
    }
}
