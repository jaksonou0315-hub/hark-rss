import SwiftUI

// MARK: - 1.23.447 音乐主页（背景中性深海军蓝，封面本体原色）
// 背景统一 MusicNavyBackdrop（#171937 → 更深海军蓝 + 极淡白晕）：不再放大封面铺背景、
// 不再封面取色延续、无极光色光晕。1.23.464 音乐白色全删，随机/收藏/正在播放全白灰；玻璃 tint 白/中性、
// 真 Liquid Glass 只做 background 在内容之下；尺寸照参考图绝对值，布局比例不变。

enum MusicHomePalette {
    // 主色调
    static let midnightNavy = Color(red: 0.090, green: 0.098, blue: 0.216)  // #171937 午夜海军蓝 55%
    static let deepPurple = Color(red: 0.039, green: 0.047, blue: 0.125)    // 1.23.447 更深海军蓝 #0A0C20（旧名兼容，背景渐变下端）
    static let lightGray = AuroraRGB(r: 0.78, g: 0.78, b: 0.80)            // 1.23.464 浅灰，随机播放渐变尾色
    static let bluePurple = AuroraRGB(r: 0.090, g: 0.098, b: 0.216)         // 1.23.447 海军蓝 #171937（旧名兼容）
    // 强调色（1.23.464 粉全删，改纯白）
    static let accentWhite = AuroraRGB(r: 1, g: 1, b: 1)                    // 纯白重点色
    static let electricBlue = AuroraRGB(r: 0.137, g: 0.165, b: 0.302)       // 1.23.447 中性海军蓝（旧名兼容，不再电光蓝）
    // 辅助/文字
    static let mistGrayWhite = Color(red: 0.84, green: 0.84, blue: 0.86)   // 586 统计/次要数字调亮     // 1.23.385 主页文字/数字浅紫改浅灰（真中性灰，原雾紫白 #A19AC1）
    static let textPrimary = Color.white                                     // #FFFFFF
    static let textSecondary = mistGrayWhite                                 // 次要文字/数字：浅灰
    /// 主按钮白灰渐变（随机播放等重点交互专用，配黑字）
    static var primaryGradient: LinearGradient {
        LinearGradient(colors: [accentWhite.color, lightGray.color],
                       startPoint: .leading, endPoint: .trailing)
    }
    /// 次按钮/卡片透明深紫玻璃 tint
    /// 主页/音乐玻璃统一 tint：深紫 #32294E 与电光蓝 #3E5EAD 各半混合（不发白、不偏饱和蓝）
    static let glassTint = Color(red: 0.145, green: 0.153, blue: 0.173) // 1.23.449 石墨玻璃 tint
    // 旧名兼容别名（全工程调用点不动，值已切新色板）：
    // base = 午夜海军蓝（55% 主底），baseDeep = 深紫（20%，与 base 组成蓝→紫纵深）；
    // blue = 海军蓝别名，cyan = 蓝紫（左下冷光，非真青色）；原粉/紫别名 1.23.464 全删（无引用）
    static let baseDeep = deepPurple
    static let base = midnightNavy
    static let blue = electricBlue
    static let cyan = bluePurple
}

/// 1.23.512 歌名统一规格：所有语言（中/英/日/韩）同一字号字重行高，
/// 不按语言或长短缩字，长歌名单行截断。中心标题/继续听/排行榜共用。
enum MusicHomeSongTitle {
    static let size: CGFloat = 13.5
    static let height: CGFloat = 18
}

struct AuroraRGB: Equatable {
    var r: Double, g: Double, b: Double
    var color: Color { Color(red: r, green: g, blue: b) }
}

/// 1.23.295 背景随机代次：首次打开随机一张，之后每次重新进入主页 / 下拉刷新 +1 触发换一张。
/// 主页内容（MusicHomeV2.onAppear / 下拉刷新）和背景层不在同一棵子树，用共享状态传代次。
@MainActor
final class MusicHomeBackdropShuffle: ObservableObject {
    static let shared = MusicHomeBackdropShuffle()
    @Published private(set) var generation = 0
    /// 1.23.348 当前镜面 cover：各音乐页统一背景共用同一张，进子页不换图
    @Published var currentCover: String?
    private var entered = false
    private init() {}
    /// 主页出现：第一次只记下（背景首次加载本身就是随机的，不多换一次），之后每次进入重新随机
    func enter() {
        if entered { generation += 1 } else { entered = true }
    }
    /// 下拉刷新手动重新随机
    func reshuffle() { generation += 1 }
}

/// 1.23.295 主页滚动收缩进度 0…1（滚动 180pt 到顶格）：MusicView 通道页 ScrollView 量 offset 喂进来，
/// Cover Flow / 播放按钮和顶部通道胶囊按它连续变化（不是阈值跳变）。
/// 量化到 0.01 才发布，避免滚动时每像素整页重算。
@MainActor
final class MusicHomeScrollState: ObservableObject {
    static let shared = MusicHomeScrollState()
    @Published private(set) var progress: CGFloat = 0
    private init() {}
    func reset954() { if progress != 0 { progress = 0 } }   // 954 离开主页复位，胶囊/播放钮不残留收缩错位
    func update(offsetY y: CGFloat) {
        let p = min(max(y / 180, 0), 1)
        let q = (p * 100).rounded() / 100
        if abs(q - progress) > 0.001 { progress = q }
    }
}

/// 1.23.295 顶部通道胶囊随主页滚动连续淡出（只动透明度，不动结构 / 功能）：
/// 单独小视图订阅滚动进度，MusicView 本体不订阅，滚动时不整页重算。
/// 1.23.296 真机淡到 0.35 仍透字压内容：淡到 0.12 + 背后垫深色毛玻璃底，进度过 0.6 禁用点按，滚回恢复。
struct MusicHomeScrollFade<Content: View>: View {
    var active: Bool
    @ViewBuilder var content: Content
    @ObservedObject private var scroll = MusicHomeScrollState.shared
    var body: some View {
        let p = active ? scroll.progress : 0
        content
            .background {
                MusicHomeGlass(shape: Capsule(), tint: Color.black.opacity(0.08), clear: false)   // 781 白底主页淡灰底（只音乐主页 active）
                    .padding(.horizontal, -8).padding(.vertical, -4)
                    .opacity(p)
            }
            .opacity(1 - 0.88 * p)
            // 935 看得见就能点：原 p≥0.6 关触摸但透明度还有 0.47，胶囊看得见点不动；
            // 淡到近乎不可见（p≥0.95，opacity≤0.16）才关
            .allowsHitTesting(p < 0.95)
    }
}

/// 1.23.344 滚动收缩隔离：只有这个小包装订阅滚动进度，MusicHomeV2 本体不订阅。
/// 旧版进度量化 0.01（每滚约 1.8pt 发布一次）触发整页 body 重算——flowAlbums 排序洗牌、
/// topArtists 全曲库扫描、排行榜 entries、recentAlbums 排序全在滚动帧里跑，是主页卡顿主因。
/// 现在滚动帧只改 hero / 播放按钮的 scale/offset/opacity（纯变换，不重排不重算数据）。
struct MusicHomeShrink<Content: View>: View {
    var hero: Bool
    @ViewBuilder var content: Content
    @ObservedObject private var scroll = MusicHomeScrollState.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let p = scroll.progress
        let shrink = reduceMotion ? 0 : p
        content
            .scaleEffect(hero ? 1 - 0.22 * shrink : 1 - 0.06 * shrink, anchor: .top)
            .offset(y: hero ? -26 * shrink : -16 * shrink)
            .opacity(hero ? 1 - 0.85 * p : 1 - 0.45 * p)
            // 935 同上：hero 原 p≥0.7 关触摸时 opacity 还有 0.4，看得见点不动；淡近不可见才关
            .allowsHitTesting(!hero || p < 0.95)
    }
}

/// 1.23.447 音乐统一背景：中性深海军蓝（#171937 → 更深海军蓝 #0A0C20）+ 极淡白晕。
/// 不再放大封面铺背景、不再封面取色延续、无极光色光晕；封面/歌手照片本体在内容层原样保留。
/// 只填满调用方给的框（不自己 ignoresSafeArea），整屏用时调用方加 ignoresSafeArea；玻璃仍在内容之下
struct MusicNavyBackdrop: View {
    var body: some View {
        GeometryReader { g in
            let w = max(g.size.width, 1), h = max(g.size.height, 1)
            ZStack {
                LinearGradient(colors: [MusicHomePalette.base, MusicHomePalette.baseDeep],
                               startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Color.white.opacity(0.07), .clear],
                               center: UnitPoint(x: 0.85, y: 0.04), startRadius: 0, endRadius: w * 0.85)
                RadialGradient(colors: [Color.white.opacity(0.04), .clear],
                               center: UnitPoint(x: 0.04, y: 0.55), startRadius: 0, endRadius: w * 0.80)
                RadialGradient(colors: [Color.white.opacity(0.03), .clear],
                               center: UnitPoint(x: 0.60, y: 0.96), startRadius: 0, endRadius: w * 0.90)
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 1.23.361 毛玻璃雾面层，1.23.386 减轻：白雾收一档让封面轮廓透出来，
/// 中段补一层淡淡深压保白字 / 浅灰次要字对比，顶部 / 底部压深保状态栏与底部文字。
/// 静态渐变不跑 Material 逐帧采样，滚动不掉帧。音乐页统一背景 / 专辑 / 歌手共用同一层
struct MusicFrostedVeil: View {
    var body: some View {
        ZStack {
            LinearGradient(stops: [.init(color: .white.opacity(0.08), location: 0),
                                   .init(color: .white.opacity(0.04), location: 0.45),
                                   .init(color: .white.opacity(0.01), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: [.init(color: MusicHomePalette.baseDeep.opacity(0.20), location: 0),
                                   .init(color: MusicHomePalette.baseDeep.opacity(0.12), location: 0.25),
                                   .init(color: MusicHomePalette.baseDeep.opacity(0.14), location: 0.72),
                                   .init(color: MusicHomePalette.baseDeep.opacity(0.34), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 1.23.497 音乐主页背景：CinematicArtworkBackgroundEngine，只跟 Cover Flow
/// 中心专辑（MusicHomeV2 防抖后喂图）；继续听/收藏/排行榜共用当前首页背景，
/// 不各自触发切换。顶部柔和渐变与上下遮罩在引擎视图内。
struct MusicHomeBackdrop: View {
    @EnvironmentObject private var artworkEngine: CinematicArtworkBackgroundEngine
    var body: some View {
        CinematicArtworkBackground(engine: artworkEngine, light586: true)   // 586 主页背景取大封面主色淡铺
    }
}

/// 1.23.447 兼容保留：原随机封面放大背景已撤，不再加载/随机任何封面，只占位不画
struct MusicHomeRandomBackdrop: View {
    var width: CGFloat
    var height: CGFloat
    var body: some View {
        Color.clear.frame(width: width, height: height)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// 1.23.447 兼容保留：原放大封面模糊层已撤，传入的图不再显示，只画中性海军蓝
struct MusicHomeBackdropLayer: View {
    var image: UIImage
    var width: CGFloat
    var height: CGFloat
    var mainScale: CGFloat = 1.12
    var mainBlur: CGFloat = 12
    var bleedScale: CGFloat = 1.45
    var bleedBlur: CGFloat = 32
    var body: some View {
        MusicNavyBackdrop().frame(width: width, height: height).clipped()
    }
}

/// 1.23.447 指定封面版背景已撤：cover/playerStyle 只为 API 兼容保留，不加载封面，
/// 收藏专辑/歌手等调用页统一中性深海军蓝（封面本体在内容层原样显示）
struct MusicCoverBackdrop: View {
    var cover: String?
    var playerStyle = false
    var body: some View { BackgroundCrossfade(key: cover ?? "").ignoresSafeArea() }
}

/// 1.23.361 音乐页统一背景：与主页同一张放大专辑封面（386 轻模糊 + 晕开，主页子页一致）。
/// 歌手详情 / 专辑详情与单曲 EP / 播放页保留各自海报，不用这个
struct MusicUnifiedBackdrop: View {
    var body: some View { MusicHomeBackdrop() }
}

/// 1.23.288 音乐背景整屏铺在音乐通道后面，跟着分页左右滑（同有声书 / 电台页的做法）；
/// 1.23.361 全部音乐标签统一放大专辑背景（同一张封面，主页子页无差别）
struct MusicHomeChannelBackdrop: View {
    var index: Int?
    var on: Bool
    /// 1.23.390 歌手页指定歌手图（人物照优先、封面兜底）：非空时背景换播放页标准 + 这张图，
    /// 不再用主页随机专辑封面；其他标签传 nil 照旧
    var artistCover: String? = nil
    @ObservedObject private var drift = MusicChannelDrift.shared

    var body: some View {
        if on, let index, drift.width > 0 {
            let d: CGFloat = CGFloat(index) - drift.position
            if abs(d) < 1 {
                // 781 音乐通道整页白底（主页/专辑/歌手/歌曲/歌单/MV/OST/文件夹同一张，跟着分页滑）；
                // artistCover 不再喂背景。歌手/专辑详情、播放页走各自背景，不用这层。
                Color.white.ignoresSafeArea()
                .offset(x: d * drift.width)
            }
        }
    }
}

/// 1.23.447 静态垫底/sheet 背景：同主页中性深海军蓝
struct MusicArtistListBackdrop: View {
    var body: some View { MusicNavyBackdrop().ignoresSafeArea() }
}

// MARK: Liquid Glass 2.0 主页玻璃（1.23.297 全部真 glassEffect，465 复核）
// 大卡片/胶囊/圆钮全部 Glass.clear 透明清玻璃，胶囊/圆钮加 interactive（按压真玻璃形变）；
// tint 默认石墨与参考图同色系，白色场景传白 tint。
// iOS 26 以下退回原 Material 模拟（ultraThinMaterial + 叠层 + 白灰高光边），仅回退。

struct MusicHomeGlass<S: Shape>: View {
    var shape: S
    var tint: Color? = nil
    /// 兼容参数（465 全部 Glass.clear，胶囊/圆钮靠 interactive 区分）
    var clear: Bool = true
    var interactive: Bool = false
    /// 1.23.391 领奖台透明光滑玻璃不要任何线段：rim=false 时不画高光描边
    var rim: Bool = true
    var shadow604: Bool = true   // 604 Cover Flow 玻璃框关自带影，防与卡面影双层黑框
    @Environment(\.isWhitePage758) private var white781   // 781 白底玻璃淡灰 tint/灰边/淡影

    private var glassTint: Color {
        // 默认深紫+电光蓝混合 tint（色板 token），与子页 MusicGlassSurface 同一档；781 白底淡灰
        tint ?? (white781 ? Color.black.opacity(0.04) : MusicHomePalette.glassTint.opacity(0.14))
    }

    var body: some View {
        base
            .overlay {
                if rim {
                    // 边框白→灰高光渐变、亮度克制（约 12%→5%），玻璃更通透不塑料
                    // 1.23.315 高光边向子页靠拢一半（粉 0.28/白 0.16/蓝 0.24），两套玻璃质感汇合
                    shape.stroke(LinearGradient(colors: white781
                                                 ? [.black.opacity(0.10), .black.opacity(0.04), .black.opacity(0.08)]
                                                 : [Color.white.opacity(0.42),
                                                    Color.white.opacity(0.16),
                                                    Color.white.opacity(0.28)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
                }
            }
            .shadow(color: Color.black.opacity(shadow604 ? (white781 ? 0.08 : 0.28) : 0), radius: shadow604 ? 10 : 0, y: shadow604 ? 5 : 0)
            // 935 玻璃描边/静态面不吃触摸（压行尾钮时长按被吞）；interactive 玻璃保留按压形变触摸
            .allowsHitTesting(interactive)
    }

    @ViewBuilder private var base: some View {
        if #available(iOS 26.0, *) {
            // 1.23.322 全部透明清玻璃，极光透过卡片清晰可见
            Color.clear.glassEffect(Glass.clear.tint(glassTint).interactive(interactive), in: shape)
        } else {
            // 旧系统回退与真玻璃同 tint：深紫+电光蓝压住 material，不发白
            ZStack {
                shape.fill(.ultraThinMaterial).opacity(0.22)
                shape.fill(white781 ? Color.black.opacity(0.04) : MusicHomePalette.glassTint.opacity(0.16))
                shape.fill(LinearGradient(colors: white781
                                          ? [.black.opacity(0.03), .black.opacity(0.01), .black.opacity(0.02)]
                                          : [Color.white.opacity(0.07), Color.white.opacity(0.015),
                                             Color.white.opacity(0.05)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                if let tint { shape.fill(tint) }
            }
        }
    }
}

extension View {
    /// 1.23.288 主页玻璃卡
    func musicHomeGlass(_ r: CGFloat = 18, tint: Color? = nil) -> some View {
        background { MusicHomeGlass(shape: RoundedRectangle(cornerRadius: r, style: .continuous), tint: tint) }
    }
    func musicHomeGlassCapsule(tint: Color? = nil) -> some View {
        background { MusicHomeGlass(shape: Capsule(), tint: tint, clear: false, interactive: true) }
    }
    /// 586 玻璃只留顶栏/底栏/大封面：主页列表卡改淡底（644 白 8%）、无描边无阴影；781 白底浅灰卡 #F6F6F9
    func musicHomeFlat586(_ r: CGFloat = 16) -> some View {
        modifier(MusicHomeFlat586Mod781(r: r))
    }
}

private struct MusicHomeFlat586Mod781: ViewModifier {
    var r: CGFloat
    @Environment(\.isWhitePage758) private var white781
    func body(content: Content) -> some View {
        content.background {
            RoundedRectangle(cornerRadius: r, style: .continuous)
                .fill(white781 ? SourceInk759.card : Color.white.opacity(0.08))
        }
    }
}

/// 1.23.295 专辑按压（用户 AlbumPressStyle 规格）：scale 0.94、高光增强、阴影半径缩小，
/// spring(response 0.28, damping 0.68) 弹性恢复。border=true 时再叠一圈高光边框
/// （最近添加整卡用；Cover Flow 卡自带玻璃框，只用缩放/高光/阴影）。
/// 减弱动态效果时只轻微缩放。NavigationLink / Button 都能用，不影响长按菜单。
struct MusicHomeAlbumPressStyle: ButtonStyle {
    var border = false
    /// 按下缩放（Cover Flow 高级交互规格 0.96；其余专辑卡沿用 0.94）
    var pressedScale: CGFloat = 0.94
    /// 按下透明度（Cover Flow AlbumPressStyle 规格 0.88；其余专辑卡不降）
    var pressedOpacity: Double = 1
    /// 按压弹簧阻尼（Cover Flow 规格 0.65；其余专辑卡沿用 0.68）
    var pressedDamping: Double = 0.68
    /// 511 Cover Flow 卡不要整卡白影（滑动时露矩形黑/白块）
    var plainShadow = false
    /// 515 侧边卡点击无动作时关掉按压反馈，避免看起来像可点切换；
    /// Button 本身保留以维持长按菜单与卡片视图身份，横滚由 ScrollView 接管。
    var pressFeedback = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        let pressed = pressFeedback && configuration.isPressed
        configuration.label
            .scaleEffect(pressed ? (reduceMotion ? max(pressedScale, 0.98) : pressedScale) : 1)
            .opacity(pressed ? pressedOpacity : 1)
            .offset(y: pressed && !reduceMotion ? 2 : 0)   // 1.23.315 压入玻璃：变小加下沉加影收缩
            .brightness(pressed ? 0.03 : 0)
            .overlay {
                if border {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.primary.opacity(pressed ? 0.35 : 0), lineWidth: 1)   // 781 白底按压边翻黑
                }
            }
            .shadow(color: Color.primary.opacity(plainShadow ? 0 : (pressed ? 0.24 : 0.08)),   // 781 白底淡黑影
                    radius: plainShadow ? 0 : (pressed ? 5 : 15))
            .animation(.spring(response: 0.28, dampingFraction: pressedDamping), value: pressed)
    }
}

/// 1.23.295 卡片按压（动画规范 220ms）：比专辑按压更轻，scale 0.97 + 轻高光
struct MusicHomeCardPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .scaleEffect(pressed && !reduceMotion ? 0.97 : 1)
            .offset(y: pressed && !reduceMotion ? 1 : 0)
            .brightness(pressed ? 0.03 : 0)
            .animation(.spring(response: 0.22, dampingFraction: 0.75), value: pressed)
    }
}

/// 主页播放小圆钮（1.23.333 统一行卡播放钮 26，触摸区 36；1.23.347 继续听传 22 收小）
struct MusicHomePlayCircle: View {
    var icon = "play.fill"
    var size: CGFloat = MusicLG.rowPlay
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(Color.primary)   // 781 白底黑图标（深底 primary=白不变）
            .frame(width: size, height: size)
            .background { Circle().fill(Color.primary.opacity(0.08)) }   // 586 列表小钮淡底；781 白底黑8%
            .frame(width: size + 10, height: size + 10)
            .contentShape(Circle())
    }
}

/// 分区标题：字阶 19pt 粗（主页字阶 26 标题/19 分区/16 Cover 标题/15 正文按钮/13 次标题/12 说明/11 脚注/10 角标） + 右边「查看全部 ›」
private struct MusicHomeHeader<Dest: Hashable>: View {
    var title: String
    var route: Dest?
    var body: some View {
        HStack(alignment: .center) {
            Text(title).font(.system(size: 17, weight: .bold)).lineLimit(1)
            Spacer()
            if let route {
                NavigationLink(value: route) { MusicLGSeeAll() }
                    .buttonStyle(.plain)
            }
        }
        .padding(.top, 10).padding(.bottom, 4)   // 1.23.351 分区间距/标题到内容收紧照参考图紧凑密度
    }
}

// MARK: 主页内容区（Cover Flow → 随机/全部播放 → 继续听 → 我的音乐 →
// 听歌排行榜 → 常听艺术家 → 最近添加专辑 → 地区）

struct MusicHomeV2: View {
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    // 1.23.344 不订阅滚动进度（MusicHomeShrink 隔离），滚动帧不重算整页
    @State private var flowCache = MusicDerivedCache<[MusicAlbum]>()
    @State private var artistCache = MusicDerivedCache<[ArtistStat]>()
    @State private var continueCache935 = MusicDerivedCache<[MusicTrack]>()   // 935 继续听缓存
    @State private var recentCache = MusicDerivedCache<[MusicAlbum]>()
    /// 785 Cover Flow 中心专辑 id 上提到 MusicHomeView 持有（本页只收绑定）：
    /// 进分类 tab 时本页 switch 分支销毁、@State 全丢，回主页中心重置到第 3 张；
    /// 父层状态不随 tab 分支销毁，进分类回来停在上次浏览中心（780 口径不变）。
    @Binding var flowId: String?
    // 1.23.511 不订阅引擎发布：预览色变化只该重绘背景层，
    // 环境对象订阅会让整页（含继续听/收藏玻璃胶囊）跟着重绘抖动。
    @State private var fallbackEngine: CinematicArtworkBackgroundEngine?
    // 1.23.499 统一首页状态：Store 管选中/播放/背景/锁定，
    // 协调器管去重调用，图片全走统一引擎
    @State private var homeStore: MusicHomeStore?
    @Environment(\.musicWidth) private var mWidth
    /// 889 双栏只认内容宽 ≥700（旧版还要 regular，分屏同宽会因 sizeClass 不同整页跳变）
    private var wide: Bool { MusicAdaptive889.wide(contentW) }
    @AppStorage(RecentAlbumSort.key) private var recentSort: RecentAlbumSort = .added
    /// 收藏六格：切到音乐页对应标签（与旧版同一组入口）
    var openTab: ((Int) -> Void)? = nil

    /// 内容区宽度（量到的；还没量到用窗口宽 − 两边 16）。尺寸一律用参考图绝对值，不随它放大
    private var contentW: CGFloat { mWidth > 0 ? mWidth : max(0, Device.windowSize.width - 32) }

    private var entries: [(Int, String, String, String)] {
        // 1.23.585 文件夹改 OST 并移到 MV 前面（tab 7 只显示 OST 专辑）
        [(1, "歌手", "music.mic", "\(MusicLG.count(store.artists.count)) 位"),
         (2, "歌曲", "music.note", "\(MusicLG.count(store.musicTracks.count)) 首"),
         (0, "专辑", "opticaldisc.fill", "\(MusicLG.count(store.albums.count)) 张"),
         (7, "OST", "film.fill", "\(MusicLG.count(store.ostAlbums585.count)) 张"),
         (6, "MV", "play.tv", "\(MusicLG.count(store.mvs.count)) 个"),
         (4, "歌单", "music.note.list", "\(user.playlists.count) 个")]
    }

    var body: some View {
        let all = store.musicTracks
        let flow = flowAlbums()
        VStack(alignment: .leading, spacing: 0) {
            // 1.23.323 自绘「音乐」标题/搜索/⋯ 已取消（系统导航顶部已有），内容直接从 Cover Flow 开始上移不留空白
            // 1.23.344 滚动收缩走 MusicHomeShrink 隔离订阅，数值与旧版一致
            if !flow.isEmpty {
                MusicHomeShrink(hero: true) {
                    MusicHomeFlowHero(albums: flow, current: $flowId, width: contentW + 32,
                                      onPreviewAlbum: { id in homeStore?.previewAlbum(id) },
                                      // 1.23.508 点击中央专辑真正播放（复用 MusicPlayer，
                                      // 与专辑页 player.play(album.tracks) 同一入口）；
                                      // 正在播这张时点按暂停/继续，不重开队列。
                                      onPlayAlbum: { album in
                                          if player.current?.albumKey == album.id {
                                              player.toggle()
                                          } else {
                                              player.play(album.tracks)
                                          }
                                      })
                                      // 780 播放只锁背景跟播放专辑（syncPlaybackLock），
                                      // Cover Flow 中心不跟播放走，滑动浏览自由停留不跳回
                        .padding(.horizontal, -16)
                }
            }
            MusicHomeShrink(hero: false) {
                playButtons(all)
                    .padding(.top, flow.isEmpty ? 0 : 8)
            }
            continueSection
            favoritesSection
            if wide {
                HStack(alignment: .top, spacing: 16) {
                    MusicHomeChart().frame(maxWidth: .infinity, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: 0) { recentAlbumsSection }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                artistsSection
            } else {
                MusicHomeChart()
                artistsSection
                recentAlbumsSection
            }
            MusicRegionRow()
        }
        // 889 跨 700 断点时双栏/单栏、收藏单排/双排平滑过渡，不再整页瞬时跳变
        .animation(.snappy(duration: 0.32), value: wide)
        .foregroundStyle(Color.primary)   // 781 白底深字（浅色环境 primary=黑）
        // 1.23.499 统一状态：滑动中 previewAlbum 只更新已缓存预览颜色不切图，
        // 停稳（flowId 变化防抖 350ms）selectAlbum 正式切封面；
        // 播放中背景锁定正在播放专辑，首页滑动不改背景。
        .task(id: flowId) {
            try? await Task.sleep(for: .milliseconds(150))   // 591 停稳150ms即Commit（原350背景滞后跳变）
            guard !Task.isCancelled, let flowId else { return }
            ensureHomeStore().selectAlbum(flowId)
        }
        .task(id: flow.map(\.id).joined(separator: ",")) {
            // 658 预热降级：进页先等 400ms 让首帧/用户立刻滑动优先，
            // 再 utility 预热中心 ±5（768 flow 档），不抢当前帧
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await ensureHomeStore().warmFlow591(flow)
        }
        .task(id: flowId) {
            // 658 中心停稳 600ms 后补预热新中心 ±5，滑动中不预热
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, flowId != nil else { return }
            await ensureHomeStore().warmFlow591(flowAlbums())
        }
        .onChange(of: player.playing) { _, _ in syncPlaybackLock() }
        .onChange(of: player.current?.id) { _, _ in syncPlaybackLock() }
        .onChange(of: MusicExpand.shared.presented) { _, presented in
            guard !presented else { return }
            syncPlaybackLock()
            ensureHomeStore().restoreBackground() // 播放器收起后恢复背景
        }
        .onAppear {
            let store = ensureHomeStore()
            store.syncAlbums(flowAlbums())
            syncPlaybackLock()
            if store.isBackgroundLocked {
                store.restoreBackground() // 播放中锁定播放专辑，不随机
            } else {
                store.randomPosterOnEntry() // 1.23.516 每次进首页随机海报换背景（同一引擎）
            }
        }
    }

    /// 轮播：每次打开随机 20 张（同一次运行内顺序不变，与旧版一致）
    /// 1.23.344 缓存：旧版每次 body 都全专辑排序+洗牌（1750 张），现按曲库规模指纹缓存
    private func flowAlbums() -> [MusicAlbum] {
        let key = MusicLibKey.mix([store.albums.count, store.musicTracks.count,
                                   store.albums.first?.id.hashValue ?? 0, store.albums.last?.id.hashValue ?? 0])
        return flowCache.get(key) {
            Array(LaunchShuffle.shuffled(store.albums.sorted { $0.id < $1.id }, salt: 2).prefix(20))
        }
    }

    private func ensureHomeStore() -> MusicHomeStore {
        if let homeStore { return homeStore }
        let engine = CinematicArtworkBackgroundEngine.shared ?? {
            let e = CinematicArtworkBackgroundEngine(); fallbackEngine = e; return e
        }()
        let created = MusicHomeStore(engine: engine)
        created.syncAlbums(flowAlbums())
        homeStore = created
        return created
    }

    /// 播放状态 → 背景锁定：音乐播放中锁正在播放专辑，
    /// 暂停/停止恢复跟随选中；电台/有声书不锁首页背景。
    private func syncPlaybackLock() {
        let store = ensureHomeStore()
        if player.playing, let track = player.current,
           self.store.kind(of: track) == .music {
            store.playAlbum(track.albumKey, cover: track.cover)
        } else if store.isBackgroundLocked, !MusicExpand.shared.presented {
            // 播放器展开时暂停不解锁抢背景，收起时再同步
            store.stopPlayback()
        }
    }

    // MARK: 随机播放 / 全部播放（1.23.334 与专辑/歌手统一 MusicLGPlayPair：高 38 压扁、
    // 随机白灰渐变+辉光、全部播放透明深紫玻璃、两颗等宽间距 12）

    private func playButtons(_ all: [MusicTrack]) -> some View {
        MusicLGPlayPair(playTitle: "播放全部", shuffleTitle: "随机播放全部",   // 586 一看知播整个曲库
                        disabled: all.isEmpty, shuffleFirst: true, flat586: true, solidPlay631: true,   // 644 播放全部实心白16%，随机白不变
                        onPlay: { player.play(all) },
                        onShuffle: { player.play(all, shuffled: true) })
        .frame(maxWidth: 520)
        // 889 内距连续（旧版 wide 时 28→20 跳一格）；宽屏内距被 520 限宽吃掉、样子不变
        .padding(.horizontal, max(20, floor(contentW * 0.07)))
        .frame(maxWidth: .infinity)
    }

    // MARK: 继续听（1.23.384 歌名 15/歌手 10/时长 8.5，卡面压暗保对比；347 自动缩字、播放钮 22；高 54，封面 36）

    @ViewBuilder private var continueSection: some View {
        // 889 继续听列数按实际宽连续增（卡 ≥~170；手机 2 列不变，540 起 3 列、720 起 4 列，
        // 旧版 699 是 2 列大卡、700 突变 3 列，且宽屏卡宽可达 350 稀疏）
        let cols: Int = max(2, min(4, Int((contentW + 7) / 177)))
        // 935 继续听走缓存（原 body 每次 resolve 全最近列表+逐首判类型）
        let list = continueCache935.get(MusicLibKey.mix([MusicLibKey.ids(user.recent),
            store.musicTracks.count, MusicStore.books.tracks.count, cols])) {
            Array(user.resolve(user.recent).filter { store.kind(of: $0) == .music }.prefix(cols * 2))
        }
        if !list.isEmpty {
            MusicHomeHeader(title: "继续听", route: MusicRoute.recent)
            let gap: CGFloat = 7
            let cardW: CGFloat = floor((contentW - gap * CGFloat(cols - 1)) / CGFloat(cols))
            let grid: [GridItem] = Array(repeating: GridItem(.fixed(cardW), spacing: gap), count: cols)
            LazyVGrid(columns: grid, alignment: .leading, spacing: gap) {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, t in   // 731 id用歌曲id不用下标
                    continueCard(t, list: list, index: i, width: cardW)
                        .transition(.identity)   // 731 重排只位移不淡入淡出，文字不叠
                }
            }
            .animation(.snappy(duration: 0.32), value: list.map(\.id))
        }
    }

    private func continueCard(_ t: MusicTrack, list: [MusicTrack], index i: Int, width: CGFloat) -> some View {
        let now: Bool = player.current?.id == t.id
        return Button { player.play(list, start: i) } label: {
            HStack(spacing: 7) {
                MusicCover(cover: t.cover, size: MusicLG.rowCover, corner: 9, gen: (t.title, t.artist)).musicCoverRim(9, enabled: false)   // 644 去玻璃亮边
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(.system(size: MusicHomeSongTitle.size, weight: .semibold))
                        .lineLimit(1).truncationMode(.tail)
                        .frame(height: MusicHomeSongTitle.height, alignment: .leading)
                        .foregroundStyle(Color.primary)   // 781 白底深字（正在放不再靠白提亮）
                    // 1.23.350 歌手名缩小一档并提亮：雾紫白在亮白灰卡面上看不清
                    Text(t.artist).font(.system(size: 9))
                        .foregroundStyle(Color.primary.opacity(0.65))
                        .lineLimit(1).truncationMode(.tail)
                        .frame(height: 12, alignment: .leading) // 511 小一档+固定行高单行截断
                    continueProgress(t, now: now)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                MusicHomePlayCircle(icon: now && player.playing ? "speaker.wave.2.fill" : "play.fill", size: 20)
            }
            .padding(.leading, 8).padding(.trailing, 4)
            .frame(width: width, height: 54)
            .contentShape(Rectangle())
            // 1.23.350 卡面压暗：清玻璃 tint 0.14 挡不住亮白灰镜面背景透入，
            // 深紫 tint 抬到 0.30、玻璃后垫午夜海军蓝 0.32，歌手名/时长才看得清；
            // 只压继续听卡，全局玻璃与背景不动，极光仍透过
            .musicHomeFlat586(16)   // 586 淡底无描边
        }
        .buttonStyle(MusicHomeCardPressStyle())
        .lockedContextMenu { TrackMenu(tracks: [t]) }
    }

    /// 正在放：真实进度 + 已播/总长；没在放：白色最短一截 + 灰底 + 总长（不记每首进度，不画假进度）
    @ViewBuilder private func continueProgress(_ t: MusicTrack, now: Bool) -> some View {
        if now {
            MusicClockView { e in
                HStack(spacing: 6) {   // 586 时长挪进度条右边同行
                    MusicHairline(frac: e / max(player.duration, 1), color: Color.white, trackOpacity644: 0.15)   // 644 .bar；781 白底 Hairline 内翻黑
                    Text("\(MusicTime.text(e)) / \(MusicTime.text(player.duration))")
                        .font(.system(size: 9)).monospacedDigit().foregroundStyle(Color.primary.opacity(0.65))
                        .fixedSize()
                }
            }
            .padding(.top, 1)
        } else if let d = t.duration {
            HStack(spacing: 6) {   // 586 时长与进度条同行右端
                MusicHairline(frac: 0, color: Color.white, trackOpacity644: 0.15)
                Text(MusicTime.text(d)).font(.system(size: 9)).monospacedDigit().foregroundStyle(Color.primary.opacity(0.65))
                    .fixedSize()
            }
            .padding(.top, 1)
        }
    }

    // MARK: 我的音乐（634 标题改名；左「我喜欢的」大卡约 132 宽，右 3×2 格高 52）

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 650 标题旁「查看全部」取消，只留标题（收藏主页入口仍在「我喜欢的」大格/歌单页）
            Text("我的音乐").font(.system(size: 17, weight: .bold)).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 10).padding(.bottom, 4)
            if wide {
                HStack(spacing: 10) {
                    if let openTab {
                        ForEach(entries, id: \.0) { e in entryTile(e, open: openTab, height: 68) }
                    }
                    likedTile(height: 68, compact: true).frame(width: 128)
                }
            } else {
                let gap: CGFloat = 7
                let likedW: CGFloat = min(126, floor(contentW * 0.32))   // 1.23.305 我喜欢的大卡约屏宽 35%
                let tileH: CGFloat = 46
                HStack(alignment: .top, spacing: 8) {
                    likedTile(height: tileH * 2 + gap, compact: false)
                        .frame(width: likedW)
                    if let openTab {
                        VStack(spacing: gap) {
                            HStack(spacing: gap) { ForEach(entries.prefix(3), id: \.0) { entryTile($0, open: openTab, height: tileH) } }
                            HStack(spacing: gap) { ForEach(entries.suffix(3), id: \.0) { entryTile($0, open: openTab, height: tileH) } }
                        }
                    }
                }
            }
        }
    }

    private func entryTile(_ e: (Int, String, String, String), open: @escaping (Int) -> Void, height: CGFloat) -> some View {
        Button { open(e.0) } label: {
            VStack(spacing: 1) {
                // 1.23.342 我的收藏标志图标与字体调小（满了）：图标 17→14、名 12→11、数量 11→10
                Image(systemName: e.2).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.primary)
                    .frame(height: 16)
                Text(e.1).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                Text(e.3).font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.55))   // 634 count；781 白底黑55%
                    .lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity).frame(height: height)
            .contentShape(Rectangle())
            .background {   // 634 六小格平淡底圆角 20；781 白底浅灰卡 #F6F6F9
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(SourceInk759.card)
            }
        }
        .buttonStyle(MusicHomeCardPressStyle())
    }

    private func likedTile(height: CGFloat, compact: Bool) -> some View {
        // 712 大格右上播放图标取消，点大格进收藏不变
        return NavigationLink(value: MusicRoute.favorites) {
                VStack(spacing: compact ? 2 : 4) {
                    MusicLGHeart(size: compact ? 20 : 26, pink634: true)   // 634 大格粉心 #ff6b8b、filter none
                    Text("我喜欢的").font(.system(size: compact ? 11 : 12, weight: .semibold)).lineLimit(1)
                    Text("\(MusicLG.count(user.favorites.count)) 首")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.primary.opacity(0.6)).lineLimit(1)   // 634 count；781 粉底上深字（粉心/粉底 #ff6b8b 不变）
                }
                .frame(maxWidth: .infinity).frame(height: height)
                .contentShape(Rectangle())
                .background {   // 634 .my-music-liked 粉底 rgba(255,107,139,.16)、圆角 20、无玻璃无描边无影
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Color(red: 1, green: 107 / 255, blue: 139 / 255).opacity(0.16))
                }
            }
        .buttonStyle(.plain)
    }

    // MARK: 常听艺术家（647 主页只显示前 10，无查看全部；无播放记录整块不显示）

    @ViewBuilder private var artistsSection: some View {
        let top = topArtists()
        if !top.isEmpty {
            Text("常听艺术家").font(.system(size: 17, weight: .bold)).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 10).padding(.bottom, 4)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {   // 647 .top10 gap 14
                    ForEach(top, id: \.name) { a in
                        NavigationLink(value: MusicZoom.artistRoute(a.name, "home")) {
                            VStack(spacing: 0) {
                                // 1.23.289 不再把整个头像复合视图登记为 zoom 来源（真机整圆不可见），
                                // 点进歌手页走普通推入；头像本身改用 MusicCover，保证必然显示
                                MusicHomeArtistAvatar(name: a.name, candidates: a.covers, side: 76, noRing633: true, shadow644: true)   // 647 .t10 img 76 圆、无环、影 0/6/16 黑30%
                                Text(ArtistAlias.display(a.name)).font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Color.primary)
                                    .lineLimit(1).truncationMode(.tail)
                                    .padding(.top, 8)   // 647 .t10 .name 上距 8
                                Text("\(a.plays) 次").font(.system(size: 11)).foregroundStyle(Color.primary.opacity(0.55))
                                    .padding(.top, 2)   // 647 .t10 .plays 上距 2
                            }
                            .frame(width: 76)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 2).padding(.bottom, 4)
            }
            .padding(.horizontal, -16)
        }
    }

    private struct ArtistStat { var name: String; var covers: [String]; var plays: Int }

    /// 1.23.288 头像兜底链：已缓存歌手照 → 最常听那首歌的封面 → 任一专辑封面 → 任一曲目封面。
    /// 旧版只取「第一张有封面的专辑」，那张图加载失败 / 还在下载时就是空灰圈
    private func topArtists() -> [ArtistStat] {
        // 1.23.344 缓存：旧版每次 body 全歌手/专辑/曲目扫描算播放数（9211 首），
        // 现按曲库规模+总播放数指纹缓存，播放数变化才重算
        let key = MusicLibKey.mix([store.artists.count, store.musicTracks.count,
                                   user.plays.count, user.playLog.count])   // 935 key 去 plays 全表求和，播放变化看 playLog 计数
        return artistCache.get(key) { computeTopArtists() }
    }

    private func computeTopArtists() -> [ArtistStat] {
        store.artists.compactMap { a -> ArtistStat? in
            let tracks = a.albums.flatMap(\.tracks)
            let n = tracks.reduce(0) { $0 + (user.plays[$1.id] ?? 0) }
            guard n > 0 else { return nil }
            var covers: [String] = []
            func add(_ c: String?) {
                if let c, !c.isEmpty, !covers.contains(c) { covers.append(c) }
            }
            add(ArtistPhotoStore.cachedPhoto(ArtistAlias.canon(a.name)))
            add(tracks.max { (user.plays[$0.id] ?? 0) < (user.plays[$1.id] ?? 0) }?.cover)
            a.albums.forEach { add($0.cover) }
            tracks.forEach { add($0.cover) }
            return ArtistStat(name: a.name, covers: Array(covers.prefix(6)), plays: n)
        }
        .sorted { $0.plays > $1.plays }
        .prefix(10).map { $0 }   // 647 只取听过的（n > 0 已过滤）按次数降序最多 10 位
    }

    // MARK: 最近添加专辑（1.23.296 相框外宽 96、间距 10，露第 4 张；标题旁排序胶囊）

    @ViewBuilder private var recentAlbumsSection: some View {
        // 1.23.344 缓存：recentAlbums 全曲目建索引+全专辑排序，旧版每次 body 跑
        let list = recentCache.get(MusicLibKey.mix([store.albums.count, store.musicTracks.count,
                                                    recentSort.rawValue.hashValue])) {
            recentSort.apply(Array(store.recentAlbums().prefix(15)))
        }
        if !list.isEmpty {
            HStack(alignment: .center) {   // 586 排序移进查看全部页（⋯ 底部弹窗已有），主页只留统一节标题
                Text("最近添加专辑").font(.system(size: 17, weight: .bold)).lineLimit(1)
                Spacer()
                NavigationLink(value: MusicRoute.recentAlbums) { MusicLGSeeAll() }
                    .buttonStyle(.plain)
            }
            .padding(.top, 10).padding(.bottom, 4)
            if wide {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8, alignment: .top)],
                          alignment: .leading, spacing: 10) {
                    ForEach(list) { a in
                        NavigationLink(value: MusicZoom.route(a.id, "recent")) { recentTile(a, outer: nil) }
                            .buttonStyle(MusicHomeAlbumPressStyle(plainShadow: true))   // 644 去封面细边/白影
                            .albumLongPress807(a)   // 807 长按底部弹窗
                    }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 8) {
                        ForEach(list) { a in
                            // 889 横滑封面随宽连续长到 96（手机 72 不变），跨断点进网格时尺寸接近、不跳
                            NavigationLink(value: MusicZoom.route(a.id, "recent")) { recentTile(a, outer: min(96, max(72, floor(contentW * 0.16)))) }   // 1.23.305 最近添加封面约屏宽 20%（4 张+露下一张）
                                .buttonStyle(MusicHomeAlbumPressStyle(plainShadow: true))   // 644 去封面细边/白影
                                .albumLongPress807(a)   // 807 长按底部弹窗
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 2)
                }
                .padding(.horizontal, -16)
            }
        }
    }

    private func recentTile(_ a: MusicAlbum, outer: CGFloat?) -> some View {
        // 586 封面写简短专辑名（底部渐隐压字），下面歌名一行、艺术家一行；小封面不用玻璃框
        let side = outer ?? 88
        return VStack(alignment: .leading, spacing: 2) {
            ZStack(alignment: .bottomLeading) {
                MusicCover(cover: a.cover, size: side, corner: 14, gen: (a.title, a.artist))
                    .musicZoomSource(a.id, row: "recent", corner: 14)
                LinearGradient(colors: [.clear, Color.black.opacity(0.68)],   // 809 封面白字渐隐加深，亮封面不白压白
                               startPoint: .center, endPoint: .bottom)
                    .frame(width: side, height: side * 0.55)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text(a.title.isEmpty ? "未知专辑" : ReleaseType886.clean(a.title))   // 886 封面压字只干净标题
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(Color.white)
                    .lineLimit(1).truncationMode(.tail)
                    .shadow(color: Color.black.opacity(0.5), radius: 3, y: 1)
                    .padding(.horizontal, 8).padding(.bottom, 7)
                    .frame(width: side, alignment: .leading)
            }
            .frame(width: side, height: side)
            .shadow(color: Color.black.opacity(0.35), radius: 8, y: 6)   // 644 .recent-album img 影 0/6/16 黑35%
            .padding(.bottom, 4)
            Text(a.tracks.first?.title ?? a.title).font(.system(size: 12, weight: .medium))
                .lineLimit(1).truncationMode(.tail)
            Text(ArtistAlias.display(a.artist)).font(.system(size: 11.5))
                .foregroundStyle(Color.secondary)   // 781 白底次要灰
                .lineLimit(1).truncationMode(.tail)
        }
        .frame(width: outer, alignment: .leading)
    }
}

/// 1.23.296 艺术家头像：候选图逐个试真实封面/歌手照（缓存歌手照 → 最常听曲目 → 专辑 → 曲目，
/// 都拿不到再联网核对歌手照），全部失败才露渐变 + 首字母垫底。
/// 旧版把第一张候选交给 MusicCover，它的生成封面兜底会画「纯色块 + 歌手名文字」（真机 Secret），
/// 不像头像；新版不用生成封面。结构保持简单（无 zoom 登记，1.23.289 整圆不可见的教训）。
struct MusicHomeArtistAvatar: View {
    var name: String
    var candidates: [String]
    var side: CGFloat
    var noRing633 = false   // 633 收藏歌手页去外圈环，头像即 side 圆形照片（其余调用点原样）
    var shadow644 = false   // 644 主页常听艺术家头像影 0/6/16 黑30%

    /// 1.23.302 歌手列表 / 地区页共用候选链（与主页常听艺术家同一套）：
    /// 已缓存歌手照 → 专辑封面 → 曲目封面，去重封顶 6 张；都失败组件内再联网核对歌手照，
    /// 最后渐变 + 首字母垫底，不会出现空圆。只扫到凑满为止，649 位长列表不全量遍历曲目
    // 935 候选链缓存：歌手列表/搜索/地区逐格 body 调用，原每格主线程扫专辑+曲目+查照片缓存
    @MainActor private static var candidateCache935: [String: (key: Int, value: [String])] = [:]
    @MainActor static func candidateCovers(for a: MusicArtist) -> [String] {
        let photo935 = ArtistPhotoStore.cachedPhoto(ArtistAlias.canon(a.name))
        let key935 = MusicLibKey.mix([a.albums.count, a.albums.first?.id.hashValue ?? 0,
                                      a.albums.last?.id.hashValue ?? 0,
                                      a.albums.reduce(0) { $0 ^ ($1.cover?.hashValue ?? 0) },
                                      photo935?.hashValue ?? 0])
        if let hit = candidateCache935[a.name], hit.key == key935 { return hit.value }
        let value935 = candidateCoversUncached935(for: a, photo: photo935)
        if candidateCache935.count > 512 { candidateCache935.removeAll() }
        candidateCache935[a.name] = (key935, value935)
        return value935
    }
    @MainActor private static func candidateCoversUncached935(for a: MusicArtist, photo: String?) -> [String] {
        var out: [String] = []
        func add(_ c: String?) {
            if let c, !c.isEmpty, !out.contains(c), out.count < 6 { out.append(c) }
        }
        add(photo)
        for al in a.albums {
            add(al.cover)
            if out.count >= 6 { break }
        }
        if out.count < 6 {
            for al in a.albums {
                for t in al.tracks {
                    add(t.cover)
                    if out.count >= 6 { break }
                }
                if out.count >= 6 { break }
            }
        }
        return out
    }
    @State private var image: UIImage?
    @State private var loadedKey: String?

    private var hue: Double {
        let h = name.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return Double(h % 360) / 360
    }

    // 1.23.335 厚玻璃环照参考图：总直径不变（side + 8，与各调用点既有占位一致），
    // 环宽约总直径 12%（旧版固定 4pt 只剩细粉边），头像内径相应收小
    private var outer: CGFloat { noRing633 ? side : side + 8 }
    private var ring: CGFloat { noRing633 ? 0 : outer * 0.12 }
    private var inner: CGFloat { outer - ring * 2 }

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(hue: hue, saturation: 0.55, brightness: 0.55),
                                                  Color(hue: (hue + 0.14).truncatingRemainder(dividingBy: 1),
                                                        saturation: 0.65, brightness: 0.32)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: inner, height: inner)
            Text(String(ArtistAlias.display(name).prefix(1)))
                .font(.system(size: inner * 0.36, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.9))
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: inner, height: inner)
                    .clipped()
                    .transition(.opacity)
            }
        }
        .frame(width: inner, height: inner)
        .clipShape(Circle())
        .padding(ring)
        // 深紫透明清玻璃厚环（真 Glass.clear，极光透过环身；玻璃只做 background 不盖头像）
        .background { if !noRing633 { Circle().fill(Color.primary.opacity(0.08)) } }   // 586 头像环淡底；781 白底淡灰环
        .shadow(color: Color.black.opacity(shadow644 ? 0.3 : 0), radius: shadow644 ? 8 : 0, y: shadow644 ? 6 : 0)
        .task(id: name + "|" + candidates.joined(separator: ",")) { await load() }
    }

    private func load() async {
        let key = name + "|" + candidates.joined(separator: ",")
        if loadedKey == key, image != nil { return }
        // 先同步查内存缓存，命中立刻显示
        for c in candidates {
            if let m = ArtworkManager.cached(c, .thumb) ?? ArtworkManager.cached(c, .hero) {
                image = m; loadedKey = key; return
            }
        }
        // 候选逐个试：一张坏了 / 下不到就换下一张（不显示生成封面）
        for c in candidates {
            if Task.isCancelled { return }
            await MusicCoverGate935.shared.acquire()   // 935 头像解码同封面限并发
            if Task.isCancelled { await MusicCoverGate935.shared.release(); return }
            let got = await ArtworkManager.shared.image(c, .thumb)
            await MusicCoverGate935.shared.release()
            if let got {
                if Task.isCancelled { return }
                withAnimation(.easeOut(duration: 0.18)) { image = got }
                loadedKey = key
                return
            }
        }
        // 还没有：联网查核对过的歌手照（与歌手页同一套），查到再换上
        if let photo = await ArtistPhotoStore.photo(ArtistAlias.canon(name)),
           let got = await ArtworkManager.shared.image(photo, .thumb) {
            if Task.isCancelled { return }
            withAnimation(.easeOut(duration: 0.18)) { image = got }
            loadedKey = key
        }
    }
}

// MARK: Cover Flow（1.23.288 重写，1.23.292 借鉴 CinematicMusicApp v3/v10 手感）
// 旧版问题：初始 pos = 0，左边没有专辑，整排看起来偏右；标题宽度不够被硬截断。
// 新版：中间卡固定约 150pt 居中，从第 3 张起步（左右都有封面），两侧斜放露出，
// 标题居中 + 省略号 + 可缩字号。拖动 / 点侧卡 / 点中间进专辑 / 长按菜单与旧版一致。
// 1.23.292 没有换成 v3 的 ScrollView + scrollTransition + viewAligned 吸附，原因：
// 参考图是「第一张侧卡露出较多、第二张只露边」的非均匀间距（first=0.80 卡宽、之后每张
// 只再走 0.36 卡宽），ScrollView 只能均匀 spacing，做不出这个压缩排布；且中间卡要登记
// zoom 来源、侧卡点按居中、横拖要暂停外层通道翻页（MusicPagerGate），换滚动实现风险大。
// 改为吸收 v3/v10 的吸附手感：速度投影（predictedEndTranslation 估算落点，
// 可甩 1–3 张、小拖动回弹到原位），手指位移与第一张侧卡 1:1 跟随，
// 首尾橡皮筋阻尼，居中卡变化时轻触觉反馈。
// 1.23.295 按用户 Motion 规格定版几何：中间缩放 1.0、左右 0.80、透视旋转 32°、
// Spring response 0.45 / damping 0.82（滑动约 450ms），倒影跟随封面同步变化。

/// 683 自绘 CoverFlow 变换（用户 CoverFlowView 代码数值）：
/// 相邻间距 0.60 卡宽、更远每张再走 0.30，侧边倾斜上限 50°，
/// 缩放 1-近*0.14-远*0.10 模拟 Z 后退，压暗近*0.25+远*0.25；
/// p=0 静止时绝对正对（角度/压暗归零）。
struct FlowTransform683 {
    let x: CGFloat
    let angle: Double
    let scale: CGFloat
    let dim: Double

    static func calculate(p: CGFloat, size: CGFloat) -> FlowTransform683 {
        if abs(p) < 0.0001 { return FlowTransform683(x: 0, angle: 0, scale: 1, dim: 0) }
        let a = abs(p)
        let sign: CGFloat = p < 0 ? -1 : 1
        let near = min(a, 1)
        let far = max(0, min(a - 1, 2))
        return FlowTransform683(
            x: sign * (near * 0.60 * size + far * 0.30 * size),
            angle: -Double(max(-1, min(1, p))) * 50,
            scale: 1 - near * 0.14 - far * 0.10,
            dim: Double(near * 0.25 + far * 0.25))
    }
}

/// 511 非发布状态盒：普通类属性赋值不触发 SwiftUI 重绘，
/// 预览/浏览变化只走回调与标题赋值，不整棵重算 hero。
/// （683 换自绘容器时定义被误删、引用残留，710 编译修复恢复，
/// 行为与 511 原口径一致，布局颜色零改动。）
final class FlowPreviewBox511 {
    var id: String?
}

/// Cover Flow 自绘拖动容器（683 按用户 CoverFlowView 代码，取代
/// 505 ScrollView+viewAligned 与 681 打开居中定位）：
/// ZStack 按连续位置 p 排卡，封面占屏宽 52%（iPad wide 封顶 272），
/// DragGesture 跟手、速度投影吸附（一次最多甩一张）、首尾橡皮筋，
/// 弹簧 response 0.42 / damping 0.86；只渲染中心 ±3.5 张。
/// preview（拖动最近中心）与 selected（吸附定版 current）分离，
/// 背景预览/标题/圆点跟最近中心，中心点按播放/暂停、侧卡点按
/// 不动作（515）、长按菜单均保留。780 播放不锁中心：滑动浏览
/// 自由停留不跳回播放专辑，背景仍由播放锁定跟播放专辑。
/// 511 非发布状态盒：预览变化不触发 SwiftUI 重绘整棵 hero。
struct MusicHomeFlowHero: View {
    let albums: [MusicAlbum]
    @Binding var current: String?
    /// 全宽（内容宽 + 两边 16）
    var width: CGFloat
    /// 滑动中最近中心专辑预览（拖动只更新预览颜色，吸附才正式切封面）。
    var onPreviewAlbum: ((String) -> Void)? = nil
    /// 点击中央专辑播放（父层复用 MusicPlayer 真实播放逻辑）。
    var onPlayAlbum: ((MusicAlbum) -> Void)? = nil
    /// 683 自绘拖动状态：position 为已吸附位置（张），dragX 跟手位移，
    /// 当前连续位置 = rubber(position - dragX / step)
    @State private var position683: CGFloat = 2
    @State private var dragX683: CGFloat = 0
    @State private var isDragging683 = false
    /// 拖动松手后短暂抑制中心点按，防 Button 把拖动误报成点击播放
    @State private var suppressTapUntil683 = Date.distantPast
    // 511 preview 状态放非发布盒子：最近中心变化只回调预览色，
    // 不触发 hero（卡片+标题+圆点）整棵重算造成跳变/残影。
    @State private var previewBox = FlowPreviewBox511()
    /// 543 标题跟随最近中心：拖动中最近中心变化即换标题/圆点
    /// （只在最近中心切换时赋值，非逐帧；定版 current 逻辑不变）。
    @State private var titlePreviewID: String?
    /// 吸附定版触觉计数：只在中心专辑真正切换并停稳时 +1，
    /// 拖动预览不震、首次出现不震（初始 0 不触发）。
    @State private var centerHapticTrigger = 0
    @GestureState private var dragActive711 = false   // 711 手势取消时自动复位
    @State private var flowAxis935 = 0   // 935 横拖轴锁：1=横向接管 2=竖滚本手势不接管

    /// 785 进分类回来 hero 重建时，首帧就落在父层保存的中心（current），
    /// 不先闪第 3 张再靠 onAppear sync 拽回；current 无效才第 3 张起步（原口径）。
    init(albums: [MusicAlbum], current: Binding<String?>, width: CGFloat,
         onPreviewAlbum: ((String) -> Void)? = nil,
         onPlayAlbum: ((MusicAlbum) -> Void)? = nil) {
        self.albums = albums
        self._current = current
        self.width = width
        self.onPreviewAlbum = onPreviewAlbum
        self.onPlayAlbum = onPlayAlbum
        let idx = current.wrappedValue.flatMap { id in albums.firstIndex { $0.id == id } }
            ?? min(2, max(0, albums.count - 1))
        _position683 = State(initialValue: CGFloat(idx))
        _titlePreviewID = State(initialValue: albums.indices.contains(idx) ? albums[idx].id : nil)
        let box = FlowPreviewBox511()
        box.id = albums.indices.contains(idx) ? albums[idx].id : nil
        _previewBox = State(initialValue: box)
    }

    // 683 封面占屏宽 52%（586 的 62% 作废）；889 改连续封顶 272（旧版 wide 切换时
    // 卡宽从 52%≈364 瞬缩到 272，分屏拖过断点整排跳变；手机 440→229 不变）
    private var cardWidth: CGFloat { min(width * 0.52, 272) }
    private var step683: CGFloat { cardWidth * 0.60 }   // 683 相邻封面间距 0.60 卡宽
    private var containerHeight: CGFloat { cardWidth * 1.38 + 4 }   // 封面 + 间距 4 + 倒影 38%
    private var pos: Int {
        albums.firstIndex { $0.id == (titlePreviewID ?? current) } ?? min(2, max(0, albums.count - 1))
    }
    private var selected: MusicAlbum? {
        albums.first { $0.id == (titlePreviewID ?? current) } ?? (albums.indices.contains(pos) ? albums[pos] : albums.first)
    }
    /// 683 当前连续位置（含橡皮筋），拖动中逐帧算
    private var currentPos683: CGFloat { rubber683(position683 - dragX683 / max(step683, 1)) }

    var body: some View {
        VStack(spacing: 0) {
            flow
            dots
            if let a = selected {
                // 1.23.508 中央卡点按改播放后，进专辑入口移到下方标题
                // （zoom 来源仍登记在中央卡上，转场不变）
                NavigationLink(value: MusicZoom.route(a.id, "flow")) {
                    VStack(spacing: 1) {
                        // 511 固定字号/行高：长标题截断不缩字，高度不随长短变，
                        // 下面胶囊不被挤压抖动；无切换动画防新旧标题重叠残影。
                        AlbumTitle886(rawTitle: a.title, size: 17, weight: .semibold, alignment: .center)   // 886
                            .contentTransition(.identity)   // 591 换标题瞬时替换，不与旧标题交叉重叠
                            .frame(height: 22)
                        Text(ArtistAlias.display(a.artist))
                            .contentTransition(.identity)
                            .font(.system(size: 13))
                            .foregroundStyle(Color.secondary)   // 781 白底歌手灰字
                            .lineLimit(1).truncationMode(.tail)
                            .frame(height: 16)
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .transaction { $0.animation = nil }   // 591 标题/歌手切换不带任何隐式动画
                .accessibilityLabel("查看专辑 \(a.title)")
                .padding(.horizontal, 32)
                .padding(.top, 4)
            }
        }
        .foregroundStyle(Color.primary)   // 781 白底标题深字，封面卡本体不变
        .onAppear { sync(animated: false) }   // 780 进页中心停在上次浏览位置，不跳播放专辑
        .onChange(of: current) { _, newID in
            // 外部改中心（非本页吸附写回）：弹簧滑过去；拖动中不抢
            guard let newID, !isDragging683,
                  let idx = albums.firstIndex(where: { $0.id == newID }),
                  Int(position683.rounded()) != idx else { return }
            snap683(to: idx, commit: false)
        }
        .onChange(of: albums.map(\.id)) { _, _ in sync(animated: false) }
        .onDisappear {
            // 711 离页兜底复位，防拖动状态残留锁通道翻页
            isDragging683 = false; dragX683 = 0
            MusicPagerGate.shared.set(false)
        }
        .onChange(of: dragActive711) { _, active in
            // 711 手势被系统取消（来电/长按抢占等）时 onEnded 不来，靠 GestureState 复位兜底
            if !active, isDragging683 { cancelDrag711() }
        }
    }

    private var flow: some View {
        let cur = currentPos683
        return ZStack {
            // 683 只渲染中心 ±3.5 张（代码 |p|>3 透明，再多渲染无意义，
            // 也保住 658 的流畅：同屏最多 8 张、倒影同走 flow 档）
            ForEach(Array(albums.enumerated()).filter { abs(CGFloat($0.offset) - cur) <= 3.5 },
                    id: \.element.id) { idx, album in
                let p683 = CGFloat(idx) - cur
                let t = FlowTransform683.calculate(p: p683, size: cardWidth)
                flowCard(album, idx: idx, dim683: t.dim)
                    .frame(width: cardWidth, height: containerHeight)
                    .scaleEffect(t.scale)
                    .rotation3DEffect(.degrees(t.angle), axis: (x: 0, y: 1, z: 0),
                                      anchor: .center, perspective: 0.45)
                    .offset(x: t.x)
                    .zIndex(-Double(abs(p683)))
                    .opacity(abs(p683) > 3 ? 0 : 1)
                    // 935 隐形卡（|p|>3）不可点/不可长按/不进无障碍树（原透明仍吃触摸挡可见卡）
                    .allowsHitTesting(abs(p683) <= 3)
                    .accessibilityHidden(abs(p683) > 3)
            }
        }
        .frame(width: width, height: containerHeight, alignment: .top)
        .contentShape(Rectangle())
        .clipped()
        // 683 自绘横拖：与纵向滚动/长按菜单/中心点按同时识别，
        // 只在横向占优时接管；横拖期间暂停外层通道翻页
        .simultaneousGesture(
            DragGesture(minimumDistance: 8)
                .updating($dragActive711) { _, state, _ in state = true }
                .onChanged { v in
                    // 935 轴锁：首次显著位移定横/竖，竖滚起手后中途转横不再被 Cover Flow 抢走
                    if flowAxis935 == 0 {
                        flowAxis935 = abs(v.translation.width) > abs(v.translation.height) ? 1 : 2
                    }
                    guard flowAxis935 == 1 else { return }
                    if !isDragging683 {
                        isDragging683 = true
                        MusicPagerGate.shared.set(true)
                    }
                    dragX683 = v.translation.width
                    // 935 到头接力：首/尾继续向外拖过 70 释放通道翻页 gate，
                    // 外层 pager 可接手（手势已捕获时至少下一次滑动不被锁）
                    let atStart935 = position683 <= 0 && v.translation.width > 70
                    let atEnd935 = position683 >= CGFloat(max(0, albums.count - 1)) && v.translation.width < -70
                    if atStart935 || atEnd935 { MusicPagerGate.shared.set(false) }
                    updatePreview683()
                }
                .onEnded { v in
                    flowAxis935 = 0
                    guard isDragging683 else { return }
                    isDragging683 = false
                    MusicPagerGate.shared.set(false)
                    let base = currentPos683
                    // 速度投影估落点，一次最多甩一张（用户代码口径）
                    let projected = position683 - v.predictedEndTranslation.width / max(step683, 1)
                    var target = projected.rounded()
                    target = min(max(target, base.rounded() - 1), base.rounded() + 1)
                    // 935 吸附吞点收窄：小拖动回弹且中心没换不抑制点按（原无条件吞 0.35 秒，
                    // 回弹后立刻点中心播放被吞）；真滑动/换中心才抑制防误播
                    if abs(v.translation.width) > 24 || Int(target) != Int(position683.rounded()) {
                        suppressTapUntil683 = Date().addingTimeInterval(0.35)
                    }
                    // 先无动画接住当前位置，再弹簧吸附
                    var tx = Transaction(); tx.disablesAnimations = true
                    withTransaction(tx) { position683 = base; dragX683 = 0 }
                    snap683(to: Int(target))
                }
        )
        .sensoryFeedback(.impact(weight: .light), trigger: centerHapticTrigger)
    }

    /// 711 拖动取消复位：清 gate/浏览态，弹簧吸附回最近中心
    private func cancelDrag711() {
        isDragging683 = false
        flowAxis935 = 0
        MusicPagerGate.shared.set(false)
        if abs(dragX683) > 24 { suppressTapUntil683 = Date().addingTimeInterval(0.35) }   // 935 同上小位移不吞点
        let base = currentPos683
        var tx = Transaction(); tx.disablesAnimations = true
        withTransaction(tx) { position683 = base; dragX683 = 0 }
        snap683(to: Int(base.rounded()))
    }

    /// 683 首尾橡皮筋：超出范围阻尼 0.6（用户代码公式）
    private func rubber683(_ p: CGFloat) -> CGFloat {
        let last = CGFloat(max(0, albums.count - 1))
        if p < 0 { return -(1 - 1 / (1 - p * 0.9)) * 0.6 }
        if p > last { let o = p - last; return last + (1 - 1 / (1 + o * 0.9)) * 0.6 }
        return p
    }

    /// 683 拖动中最近中心变化才更新标题/圆点/背景预览（非逐帧赋值）
    private func updatePreview683() {
        guard !albums.isEmpty else { return }
        let nearest = min(max(Int(currentPos683.rounded()), 0), albums.count - 1)
        let nearestID = albums[nearest].id
        guard previewBox.id != nearestID else { return }
        previewBox.id = nearestID
        var tx = Transaction(); tx.disablesAnimations = true
        withTransaction(tx) { titlePreviewID = nearestID }   // 604 标题瞬时换，不带双影
        onPreviewAlbum?(nearestID)
    }

    /// 683 弹簧吸附到第 index 张并定版中心（未播放时背景跟随中心；
    /// 播放中背景锁定播放专辑，中心停在浏览位置不跳回，780）。
    private func snap683(to index: Int, commit: Bool = true) {
        guard !albums.isEmpty else { return }
        let i = min(max(index, 0), albums.count - 1)
        withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
            position683 = CGFloat(i)
        }
        let id = albums[i].id
        previewBox.id = id
        var tx = Transaction(); tx.disablesAnimations = true
        withTransaction(tx) { titlePreviewID = id }
        onPreviewAlbum?(id)
        if commit, current != id {
            current = id
            centerHapticTrigger += 1   // 中心真正切换才轻震
        }
    }

    @ViewBuilder private func flowCard(_ a: MusicAlbum, idx: Int, dim683: Double) -> some View {
        let isCenter = idx == pos
        // 683 压暗随连续位置逐帧变（dim683），倒影同走 flow 档复用
        // 已解码图；只渲染中心 ±3.5 张，逐帧重算范围有限
        let face = MusicHomeFlowCard(album: a, width: cardWidth, zoom: true, dim683: dim683)
        // 511 中央/侧边同一 Button 结构：isCenter 变化不换视图身份。
        // 515 侧卡点按不动作（代码示例的点侧卡吸附不采用），
        // Button 保留只为长按菜单/身份连续；中央卡点按播放/暂停保留，
        // 拖动松手后 0.35 秒内抑制点按防误播。
        Button {
            guard isCenter, !isDragging683, Date() >= suppressTapUntil683 else { return }
            onPlayAlbum?(a)
        } label: { face }
        .buttonStyle(MusicHomeAlbumPressStyle(pressedScale: 0.96, pressedOpacity: 0.88, pressedDamping: 0.65, plainShadow: true, pressFeedback: isCenter && !isDragging683))
        .disabled(isCenter && a.tracks.isEmpty)
        .albumLongPress807(a)   // 807 长按底部弹窗
        .accessibilityAddTraits(isCenter ? .isSelected : [])
        .accessibilityHint(isCenter ? "点按播放这张专辑" : "滑动切换到这张专辑")
        .accessibilityLabel("\(a.title)，\(a.artist)")
    }

    private var dots: some View {
        let count = albums.count
        let lo: Int = max(0, min(pos - 2, count - 5))
        let hi: Int = min(count - 1, lo + 4)
        return HStack(spacing: 4) {
            if count > 1, lo <= hi {
                ForEach(lo...hi, id: \.self) { i in
                    let on = i == pos
                    let edge = (i == lo && lo > 0) || (i == hi && hi < count - 1)
                    Capsule()
                        .fill(Color.primary.opacity(on ? 0.9 : 0.35))   // 781 白底圆点翻黑
                        .frame(width: on ? 12 : (edge ? 3 : 4), height: edge && !on ? 3 : 4)
                }
            }
        }
        .frame(height: 5)
        .transaction { $0.animation = nil }   // 591 圆点跟随中心瞬时切换
        .accessibilityHidden(true)
    }

    /// 首次 / 列表变化：current 没定就从第 3 张起步，定位到选中专辑
    private func sync(animated: Bool) {
        guard !albums.isEmpty else { return }
        let idx: Int
        if let current, let i = albums.firstIndex(where: { $0.id == current }) {
            idx = i
        } else {
            idx = min(2, albums.count - 1)
            current = albums[idx].id
        }
        previewBox.id = albums[idx].id
        titlePreviewID = albums[idx].id
        if animated {
            snap683(to: idx, commit: false)
        } else {
            var tx = Transaction(); tx.disablesAnimations = true
            withTransaction(tx) { position683 = CGFloat(idx); dragX683 = 0 }
        }
    }
}

/// 一张 Cover Flow 卡（683 按用户代码）：方封面圆角 16 + 下方倒影。
/// 去 644 的 inset 占位，封面就是卡宽；倒影高 38% 卡高、间距 4、
/// 不透明度 0.25、渐隐遮罩；压暗黑遮罩随连续位置变。
private struct MusicHomeFlowCard: View {
    let album: MusicAlbum
    let width: CGFloat
    let zoom: Bool
    var dim683: Double = 0

    var body: some View {
        VStack(spacing: 4) {
            face
            reflectionView
        }
        .frame(width: width, height: width * 1.38 + 4, alignment: .top)
        .contentShape(Rectangle())
    }

    private var face: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        // 658 flow 768 档（原 hero 1200 档过重、缓存互相挤出）
        let img = MusicCover(cover: album.cover, size: width, corner: 16, gen: (album.title, album.artist), flow658: true)
            .clipShape(shape)
        return Group {
            if zoom {
                img.musicZoomSource(album.id, row: "flow", corner: 16)
            } else {
                img
            }
        }
        .frame(width: width, height: width)
        .overlay {
            if dim683 > 0.005 {
                shape.fill(Color.black.opacity(dim683))
            }
        }
        .shadow(color: Color.black.opacity(0.45), radius: 18, y: 14)
    }

    private var reflectionView: some View {
        // 683 镜面倒影：同图 y 翻转、可见高 38% 卡高、不透明度 0.25、
        // 遮罩上实下透明渐隐；与卡面同走 flow 档查同一张已解码图，
        // 不二次解码。压暗遮罩与卡面同值，侧卡倒影同步变暗。
        MusicCover(cover: album.cover, size: width, corner: 16, gen: (album.title, album.artist), flow658: true)
            .overlay {
                if dim683 > 0.005 {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.black.opacity(dim683))
                }
            }
            .scaleEffect(x: 1, y: -1, anchor: .center)
            .frame(width: width, height: width, alignment: .top)
            .clipped()
            .opacity(0.25)
            .mask {
                // 遮罩在整图 38% 处淡完，正好对应可见倒影段（用户代码）
                LinearGradient(stops: [.init(color: .black, location: 0),
                                       .init(color: .clear, location: 0.38)],
                               startPoint: .top, endPoint: .bottom)
            }
            .frame(width: width, height: width * 0.38, alignment: .top)
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: 听歌排行榜（1.23.288 重写主页版；整页仍用旧 MusicChartSection）
// 数据逻辑与旧版一致：歌曲 / 艺术家 / 专辑 × 本周 / 本月 / 今年 / 全部，前三领奖台 + 4–6 行 + 展开前 20。
// 视觉按参考图：通透椭圆玻璃台（无白色实心填充），封面 1 号 96 / 2·3 号 80，名次章 28，行高 56。

struct MusicHomeChart: View {
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var user = MusicUserData.shared
    // 935 不观察 player（只为点按播放）：播放进度发布不再重绘主页排行榜
    @State private var period: ChartPeriod = .week
    @State private var kind: ChartKind = .songs
    @State private var expanded = false
    @State private var entriesCache = MusicDerivedCache<[ChartEntry]>()

    var body: some View {
        let list = entries()
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                Text("听歌排行榜").font(.system(size: 17, weight: .bold)).lineLimit(1)
                Image(systemName: "crown.fill").font(.system(size: 15)).foregroundStyle(.yellow)
                    .shadow(color: .yellow.opacity(0.45), radius: 5)
                Spacer(minLength: 8)
                NavigationLink(value: MusicRoute.chart) { MusicLGSeeAll() }.buttonStyle(.plain)
            }
            .padding(.top, 10).padding(.bottom, 4)   // 586 各节标题统一
            filters
            if list.isEmpty {
                // 586 空状态缩成一行小字
                HStack(spacing: 6) {
                    Image(systemName: "chart.bar.xaxis").font(.system(size: 12))
                    Text("\(period.rawValue)还没有播放记录，听过的歌会按次数排在这里")
                        .font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.8)
                }
                .foregroundStyle(Color.secondary)
                .frame(maxWidth: .infinity).frame(height: 44)
                .musicHomeFlat586(14).padding(.top, 8)
            } else {
                podium(Array(list.prefix(3))).padding(.top, 8)
                rows(list)
                Text("根据本机的播放记录统计。").font(.system(size: 11)).foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity).padding(.top, 6)
            }
        }
    }

    /// 1.23.346 类型与时段平排一行（照参考图）：左歌曲/艺术家/专辑胶囊，右本周/本月/今年/全部玻璃分段，字号内距压小放得下
    private var filters: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(ChartKind.allCases) { k in
                    let on: Bool = kind == k
                    Button { kind = k; expanded = false } label: {
                        Text(k.rawValue).font(.system(size: 12, weight: on ? .semibold : .regular))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .foregroundStyle(on ? Color.white : Color.primary.opacity(0.75))   // 781 选中黑底白字/未选深字
                            .padding(.horizontal, 9).frame(height: 24)
                            .background { Capsule().fill(on ? Color.black : Color.primary.opacity(0.05)) }
                            .frame(height: 44).contentShape(Rectangle())   // 935 筛选胶囊命中补满 44（视觉胶囊不变）
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Spacer(minLength: 6)
            HStack(spacing: 0) {
                ForEach(Array(ChartPeriod.allCases.enumerated()), id: \.element.id) { i, p in
                    let on: Bool = period == p
                    if i > 0 {
                        Rectangle().fill(Color.primary.opacity(on || period == ChartPeriod.allCases[i - 1] ? 0 : 0.15))
                            .frame(width: 0.5, height: 13)
                    }
                    Button { period = p; expanded = false } label: {
                        Text(p.rawValue).font(.system(size: 12, weight: on ? .semibold : .regular))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .foregroundStyle(on ? Color.white : Color.primary.opacity(0.75))   // 781 选中黑底白字
                            .padding(.horizontal, 7).frame(height: 22)
                            .background {
                                if on {
                                    Capsule().fill(Color.black)
                                }
                            }
                            .frame(height: 44).contentShape(Rectangle())   // 935 筛选胶囊命中补满 44（视觉胶囊不变）
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 3)
            .frame(height: 26)
            .background { Capsule().fill(Color.primary.opacity(0.05)) }   // 781 分段底黑5%
            .frame(height: 40)
            .fixedSize()
        }
    }

    // MARK: 领奖台

    /// 1.23.466 领奖台：海报玻璃贴合封面；下方增加平面台阶
    /// （2-1-3 高低、液态玻璃 2.0、只要平面不要 3D），三台共用一条平面基线。
    /// 1.23.467 封面上方去掉 1/2/3 数字和 2/3 名皇冠，只留第一名的皇冠。
    private func podium(_ top: [ChartEntry]) -> some View {
        let order: [Int] = [1, 0, 2].filter { $0 < top.count }
        return VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 6) { // 682 三列间距6
                ForEach(order, id: \.self) { i in
                    podiumColumn(top[i], rank: i + 1)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal, 2)
    }

    private func podiumColumn(_ e: ChartEntry, rank: Int) -> some View {
        let first: Bool = rank == 1
        let side: CGFloat = first ? 88 : 72 // 682 封面88/72
        let round: Bool = kind == .artists
        let corner: CGFloat = round ? side / 2 : 14
        return VStack(spacing: 0) { // 682 收紧：组内固定距
            // 1.23.467 封面上方只留第一名的皇冠，1/2/3 数字和 2/3 名皇冠去掉；
            // 682 无占位，三列底部对齐
            if first {
                Image(systemName: "crown.fill")
                    .font(.title3)
                    .foregroundStyle(.yellow)
                    .padding(.bottom, 4)
                    .accessibilityHidden(true)
            }
            tap(e) {
                MusicCover(cover: e.cover, size: side, corner: corner, gen: (e.title, e.sub))
                    .shadow(color: Color.black.opacity(0.3), radius: 8, y: 6)
            }
            // 歌名白，歌手/次数浅灰
            // 713 封面+歌名+歌手整体：歌名自然高（两行规则保留），歌手紧贴歌名下3，
            // 不再三列共用预留行高——一行歌名不再被两行歌名拉开与歌手的间距
            VStack(spacing: 3) {
                Text(e.title).font(.system(size: MusicHomeSongTitle.size, weight: .semibold))
                    .foregroundStyle(Color.primary)   // 781 白底深字，领奖台本体锁定不变
                    .multilineTextAlignment(.center)
                    .lineLimit(2).truncationMode(.tail)
                Text(e.sub.isEmpty ? "\(e.count) 次" : "\(e.sub) · \(e.count) 次")
                    .font(.caption2).monospacedDigit()
                    .foregroundStyle(Color.primary.opacity(0.65))
                    .lineLimit(1).truncationMode(.tail)
            }
            .padding(.top, 10) // 713 封面到歌名10，歌名歌手间距3
            .padding(.horizontal, 4)
            // 下方平面台阶：1 最高、2 次之、3 最低，底边与基线齐平
            MusicFlatPodiumStep466(rank: rank,
                                   height: rank == 1 ? 74 : (rank == 2 ? 56 : 44), // 682 台高74/56/44
                                   cover: e.cover, flat644: true)   // 682 金/绿实色
                .padding(.top, 12) // 713 文字组到台子12
        }
    }

    // MARK: 4 名以后行卡（1.23.333 高 48，封面 36，播放圆钮 26）

    @ViewBuilder private func rows(_ list: [ChartEntry]) -> some View {
        if list.count > 3 {
            let rest = Array(list.dropFirst(3).prefix(expanded ? 17 : 3))
            VStack(spacing: 6) {
                ForEach(Array(rest.enumerated()), id: \.element.id) { i, e in
                    row(e, rank: i + 4)
                }
            }
            .padding(.top, 8)
            if list.count > 6 {
                Button { withAnimation { expanded.toggle() } } label: {
                    Text(expanded ? "收起" : "展开前 \(min(20, list.count)) 名")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Color.primary)
                        .padding(.horizontal, 14).frame(height: 27)
                        .background { Capsule().fill(Color.primary.opacity(0.05)) }
                        .frame(height: 44).contentShape(Rectangle())   // 935 展开钮命中补满 44
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .padding(.top, 6)
            }
        }
    }

    private func row(_ e: ChartEntry, rank: Int) -> some View {
        let round: Bool = kind == .artists
        return HStack(spacing: 8) {
            tap(e) {
                HStack(spacing: 10) {
                    Text("\(rank)").font(.system(size: 13.5, weight: .medium)).monospacedDigit()
                        .foregroundStyle(Color.primary.opacity(0.85)).frame(width: 22)
                    MusicCover(cover: e.cover, size: MusicLG.rowCover, corner: round ? MusicLG.rowCover / 2 : 9, gen: (e.title, e.sub))
                        .musicCoverRim(round ? MusicLG.rowCover / 2 : 9, enabled: false)   // 644 去玻璃亮边
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(e.title).font(.system(size: MusicHomeSongTitle.size, weight: .semibold))
                                .lineLimit(1).truncationMode(.tail)
                                .frame(height: MusicHomeSongTitle.height, alignment: .leading)
                            if e.isNew {
                                Text("新上榜").font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(Color.primary.opacity(0.75))   // 781 新上榜深字淡底
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)) }
                            }
                        }
                        if !e.sub.isEmpty {
                            Text(e.sub).font(.system(size: 10.5)).foregroundStyle(Color.secondary)
                                .lineLimit(1).truncationMode(.tail)
                                .frame(height: 14, alignment: .leading) // 511 小一档固定行高
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(e.count) 次").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(Color.primary.opacity(0.88)).lineLimit(1).fixedSize()
                }
                .contentShape(Rectangle())
            }
            if kind == .songs {
                Button { MusicPlayer.shared.play(e.tracks) } label: { MusicHomePlayCircle() }
                    .buttonStyle(.plain)
                    .accessibilityLabel("播放").hit44(4)
            }
        }
        .padding(.horizontal, 11)
        .frame(height: MusicLG.rowHeight)   // 1.23.333 排行 4 名后行卡压扁统一 48
        .musicHomeFlat586(16)
    }

    @ViewBuilder private func tap<V: View>(_ e: ChartEntry, @ViewBuilder _ content: () -> V) -> some View {
        if kind != .songs, let r = e.route {
            NavigationLink(value: r) { content() }.buttonStyle(.plain)
        } else {
            Button { MusicPlayer.shared.play(e.tracks) } label: { content() }.buttonStyle(.plain)
        }
    }

    // MARK: 数据（与旧 MusicChartSection 同逻辑）

    private func entries() -> [ChartEntry] {
        // 1.23.344 缓存：旧版每次 body 全曲目建字典+播放日志扫描+排序
        let key = MusicLibKey.mix([store.musicTracks.count, user.plays.count,
                                   user.playLog.count,   // 935 key 去 plays 全表求和
                                   period.rawValue.hashValue, kind.rawValue.hashValue])
        return entriesCache.get(key) { computeEntries() }
    }

    private func computeEntries() -> [ChartEntry] {
        let lib = Dictionary(store.musicTracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var cur: [String: Int] = [:], prev: [String: Int] = [:]
        if let (start, prevStart) = period.window {
            for m in user.playLog {
                if m.at >= start { cur[m.id, default: 0] += 1 }
                else if m.at >= prevStart { prev[m.id, default: 0] += 1 }
            }
        } else {
            cur = user.plays
        }
        let showNew = period != .all
        switch kind {
        case .songs:
            let prevTop = Set(prev.sorted { $0.value > $1.value }.prefix(20).map(\.key))
            return cur.compactMap { id, n -> ChartEntry? in
                guard let t = lib[id] else { return nil }
                return ChartEntry(id: id, title: t.title, sub: t.artist, cover: t.cover, count: n,
                                  seconds: Double(n) * (t.duration ?? 0),
                                  isNew: showNew && !prevTop.contains(id), route: nil, tracks: [t])
            }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.title < $1.title }
            .prefix(20).map { e in
                var e = e
                if let t = e.tracks.first, let c = store.album(t.albumKey)?.cover { e.cover = c }
                return e
            }
        case .artists, .albums:
            func group(_ t: MusicTrack) -> String { kind == .artists ? t.albumArtistName : t.albumKey }
            var counts: [String: (Int, Double, [MusicTrack])] = [:]
            for (id, n) in cur {
                if let t = lib[id] {
                    let k = group(t)
                    var v = counts[k] ?? (0, 0, [])
                    v.0 += n; v.1 += Double(n) * (t.duration ?? 0); v.2.append(t)
                    counts[k] = v
                }
            }
            var pc: [String: Int] = [:]
            for (id, n) in prev { if let t = lib[id] { pc[group(t), default: 0] += n } }
            let prevTop = Set(pc.sorted { $0.value > $1.value }.prefix(20).map(\.key))
            return counts.map { k, v -> ChartEntry in
                let t = v.2[0]
                // 1.23.288 艺术家榜封面同样多级兜底：缓存歌手照 → 最常听曲目 → 任一曲目
                var cover: String? = nil
                if kind == .artists {
                    cover = ArtistPhotoStore.cachedPhoto(ArtistAlias.canon(t.albumArtistName))
                }
                if cover == nil {
                    cover = v.2.max { (cur[$0.id] ?? 0) < (cur[$1.id] ?? 0) }?.cover
                        ?? v.2.first { $0.cover != nil }?.cover
                }
                return ChartEntry(id: k,
                                  title: kind == .artists ? t.albumArtistName : (t.album.isEmpty ? "未知专辑" : t.album),
                                  sub: kind == .artists ? "" : t.albumArtistName,
                                  cover: cover, count: v.0, seconds: v.1,
                                  isNew: showNew && !prevTop.contains(k),
                                  route: kind == .artists ? .artist(MusicEntity.artistID(t.albumArtistName)) : .album(k),
                                  tracks: v.2)
            }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.title < $1.title }
            .prefix(20).map { $0 }
        }
    }
}
