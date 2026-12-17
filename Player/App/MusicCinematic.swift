import SwiftUI
import CoreMotion
import Observation

// 1.23.355 专辑页 / 歌手页背景动画加回（源自 1.23.252 第五阶段电影级背景，342 随专属配色一并删除）；
// 1.23.358 音乐播放页也加回（NowPlayingBackdrop 叠同一层，电台 / 有声书 / 播客不叠）：
//   1. CinematicAmbient：封面 / 歌手图 4 个颜色的 MeshGradient，TimelineView 长周期（约 55–90 秒）小幅流动
//   2. CinematicBlobs：3 个大光斑（主色径向渐变，不用逐帧 .blur），40–60 秒一圈缓慢漂移
//   3. CinematicFilm：Metal .colorEffect（MusicCinematic.metal）胶片颗粒 + 暗角 + 偶尔一道光扫
//   4. 视差：光斑跟陀螺仪轻微偏移（CinematicGyro，CoreMotion，按引用计数开停），并额外跟滚动
// 默认开，不恢复专属配色开关 / 设置入口，旧偏好一律忽略。保流畅：流动 / 光斑 10fps、胶片 12fps、陀螺仪 15Hz；
// 低电量、减弱动态效果、thermalState ≥ serious、App 非前台时自动回到现有静态背景；页面被盖住时暂停并释放陀螺仪。

// MARK: - 系统状态（低电量 / 发热）

@MainActor @Observable
final class CinematicEnv {
    static let shared = CinematicEnv()

    private(set) var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    private(set) var hot = CinematicEnv.isHot()
    @ObservationIgnored private var tokens: [NSObjectProtocol] = []
    @ObservationIgnored private var warmed = false

    private init() {
        let nc = NotificationCenter.default
        tokens.append(nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { CinematicEnv.shared.refresh() }
        })
        tokens.append(nc.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { CinematicEnv.shared.refresh() }
        })
    }

    nonisolated static func isHot() -> Bool {
        ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    }

    func refresh() {
        let l = ProcessInfo.processInfo.isLowPowerModeEnabled
        let h = CinematicEnv.isHot()
        if l != lowPower { lowPower = l }
        if h != hot { hot = h }
    }

    /// 系统条件允许动画（不含页面可见）
    func calm(reduceMotion: Bool, phase: ScenePhase) -> Bool {
        !reduceMotion && !lowPower && !hot && phase == .active
    }

    /// 第一次用到时后台预编译着色器（第一帧不卡）
    func prewarm() {
        guard !warmed else { return }
        warmed = true
        Task {
            try? await ShaderLibrary.cinematicFilm(.float2(CGSize(width: 1, height: 1)), .float(0), .float(0), .float(0), .float(0))
                .compile(as: .colorEffect)
        }
    }
}

// MARK: - 陀螺仪（引用计数：有页面要用才开，最后一个释放就停）

@MainActor @Observable
final class CinematicGyro {
    static let shared = CinematicGyro()

    /// 平滑后的倾斜量，-1…1（向右倾 x 为负：背景往反方向挪）
    private(set) var x: CGFloat = 0
    private(set) var y: CGFloat = 0

    @ObservationIgnored private let mm = CMMotionManager()
    @ObservationIgnored private var users = 0
    @ObservationIgnored private var bx = 0.0
    @ObservationIgnored private var by = 0.0
    @ObservationIgnored private var hasBase = false
    @ObservationIgnored private var sx = 0.0
    @ObservationIgnored private var sy = 0.0

    func retain() {
        users += 1
        if users == 1 { start() }
    }

    func release() {
        users = max(0, users - 1)
        if users == 0 { stop() }
    }

    private func start() {
        guard mm.isDeviceMotionAvailable, !mm.isDeviceMotionActive else { return }
        hasBase = false
        mm.deviceMotionUpdateInterval = 1.0 / 15   // 1.23.355 视差慢动，15Hz 保流畅
        mm.startDeviceMotionUpdates(to: .main) { m, _ in
            guard let g = m?.gravity else { return }
            let gx = g.x, gy = g.y
            MainActor.assumeIsolated { CinematicGyro.shared.feed(gx, gy) }
        }
    }

    private func stop() {
        if mm.isDeviceMotionActive { mm.stopDeviceMotionUpdates() }
        hasBase = false
        sx = 0; sy = 0
        if x != 0 || y != 0 {
            withAnimation(.easeOut(duration: 0.4)) { x = 0; y = 0 }
        }
    }

    private func feed(_ gx: Double, _ gy: Double) {
        if !hasBase { bx = gx; by = gy; hasBase = true }
        // 基准慢慢跟着手的姿势走（任何拿法都回到中间），偏移只反映最近的小幅倾斜
        bx += (gx - bx) * 0.015
        by += (gy - by) * 0.015
        let tx = min(max(-(gx - bx) / 0.25, -1), 1)
        let ty = min(max((gy - by) / 0.25, -1), 1)
        sx += (tx - sx) * 0.15
        sy += (ty - sy) * 0.15
        let nx = CGFloat(sx), ny = CGFloat(sy)
        // 变化很小就不写，少触发重画
        if abs(nx - x) > 0.003 { x = nx }
        if abs(ny - y) > 0.003 { y = ny }
    }
}

/// 页面显示且需要视差时持有陀螺仪，消失 / 不需要时释放
struct CinematicGyroLease: ViewModifier {
    let active: Bool
    @State private var held = false

    func body(content: Content) -> some View {
        content
            .onAppear { set(active) }
            .onDisappear { set(false) }
            .onChange(of: active) { _, a in set(a) }
    }

    private func set(_ on: Bool) {
        guard on != held else { return }
        held = on
        if on { CinematicGyro.shared.retain() } else { CinematicGyro.shared.release() }
    }
}

/// 跟陀螺仪轻微偏移（depth = 最大偏移 pt）。只有这个修饰读陀螺仪，背景其余部分不重算
struct CinematicGyroShift: ViewModifier {
    let depth: CGFloat
    let on: Bool
    /// 偏移时略放大，边缘不露底
    var zoom: CGFloat = 1

    @ViewBuilder func body(content: Content) -> some View {
        if on {
            GyroShiftInner(content: content, depth: depth, zoom: zoom)
        } else {
            content
        }
    }
}

private struct GyroShiftInner<C: View>: View {
    let content: C
    let depth: CGFloat
    let zoom: CGFloat
    var body: some View {
        let g = CinematicGyro.shared
        content
            .scaleEffect(zoom)
            .offset(x: g.x * depth, y: g.y * depth)
    }
}

// MARK: - 滚动视差（歌手页 / 专辑页的背景层把 ArtistHeaderScroll 放进环境）

private struct MusicBackdropScrollKey: EnvironmentKey {
    static let defaultValue: ArtistHeaderScroll? = nil
}
extension EnvironmentValues {
    var musicBackdropScroll: ArtistHeaderScroll? {
        get { self[MusicBackdropScrollKey.self] }
        set { self[MusicBackdropScrollKey.self] = newValue }
    }
}

/// 光斑在背景整体 0.2x 平移之外再多走一点（更「近」）；没有滚动对象（播放页）时什么都不做
struct CinematicScrollDepth: ViewModifier {
    var factor: CGFloat = 0.08
    @Environment(\.musicBackdropScroll) private var scroll

    @ViewBuilder func body(content: Content) -> some View {
        if let scroll {
            ScrollDepthInner(content: content, scroll: scroll, factor: factor)
        } else {
            content
        }
    }
}

private struct ScrollDepthInner<C: View>: View {
    let content: C
    let scroll: ArtistHeaderScroll
    let factor: CGFloat
    var body: some View {
        content.offset(y: min(max(-scroll.y * factor, -80), 30))
    }
}

// MARK: - 颜色

extension AlbumPalette {
    /// 电影级背景的 4 个颜色：流动渐变 3 色 + 深色遮罩色
    var cinematic: [Color] {
        let f = flow
        return [f[0], f[1 % f.count], f[2 % f.count], dark]
    }
}

// MARK: - 1. 流动渐变

struct CinematicAmbient: View {
    let colors: [Color]
    var animated: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 10, paused: !animated)) { tl in
            mesh(tl.date.timeIntervalSinceReferenceDate)
        }
        .allowsHitTesting(false)
    }

    private func mesh(_ t: Double) -> some View {
        // 周期约 55–90 秒，幅度 0.08（小）
        func s(_ period: Double, _ a: Double) -> Float { Float(sin(t * 2 * Double.pi / period + a) * 0.08) }
        let pts: [SIMD2<Float>] = [
            [0, 0], [0.5 + s(71, 0), 0], [1, 0],
            [0, 0.5 + s(63, 1)], [0.5 + s(83, 2), 0.5 + s(57, 3)], [1, 0.5 + s(77, 4)],
            [0, 1], [0.5 + s(89, 5), 1], [1, 1]
        ]
        let c = colors.count >= 4 ? colors : colors + Array(repeating: colors.last ?? .black, count: max(0, 4 - colors.count))
        return MeshGradient(width: 3, height: 3, points: pts,
                            colors: [c[0], c[1], c[2],
                                     c[3], c[0], c[1],
                                     c[2], c[3], c[0]],
                            smoothsColors: true)
    }
}

// MARK: - 2. 漂移光斑

struct CinematicBlobs: View {
    let colors: [Color]
    var animated: Bool
    var count = 3

    var body: some View {
        GeometryReader { g in
            TimelineView(.animation(minimumInterval: 1.0 / 10, paused: !animated)) { tl in
                let t = tl.date.timeIntervalSinceReferenceDate
                ZStack {
                    ForEach(0..<max(count, 1), id: \.self) { i in
                        let c = colors.isEmpty ? Color.white : colors[i % colors.count]
                        let d = max(g.size.width, g.size.height) * (i < 3 ? 0.78 : 0.42)
                        Circle()
                            .fill(RadialGradient(colors: [c.opacity(0.6), c.opacity(0)], center: .center,
                                                 startRadius: 0, endRadius: d / 2))
                            .frame(width: d, height: d)
                            .position(CinematicBlobs.pos(i, t, g.size))
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }

    /// 每个光斑绕自己的锚点慢慢转（40–60 秒一圈，各自相位不同）
    static func pos(_ i: Int, _ t: Double, _ s: CGSize) -> CGPoint {
        let anchors: [(Double, Double)] = [(0.22, 0.24), (0.8, 0.42), (0.38, 0.78), (0.65, 0.15), (0.12, 0.6), (0.9, 0.85)]
        let a = anchors[i % anchors.count]
        let fi = Double(i)
        let px = 40.0 + fi.truncatingRemainder(dividingBy: 3) * 9.0
        let py = 52.0 + fi.truncatingRemainder(dividingBy: 4) * 2.5
        let x = a.0 + 0.12 * sin(t * 2 * Double.pi / px + fi * 1.7)
        let y = a.1 + 0.10 * cos(t * 2 * Double.pi / py + fi * 2.3)
        return CGPoint(x: x * s.width, y: y * s.height)
    }
}

// MARK: - 3. 胶片层（Metal）

struct CinematicFilm: View {
    var animated: Bool
    /// 时间从 App 启动算起（Float 精度够）
    private static let epoch = Date()

    var body: some View {
        GeometryReader { g in
            TimelineView(.animation(minimumInterval: 1.0 / 12, paused: !animated)) { tl in
                let t = Float(tl.date.timeIntervalSince(CinematicFilm.epoch))
                Rectangle()
                    .fill(Color.black)
                    .colorEffect(ShaderLibrary.cinematicFilm(.float2(g.size), .float(t),
                                                             .float(0.07), .float(0.5), .float(0.07)))
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 专辑页 / 歌手页共用动画层

/// 叠在现有静态背景之上、内容之下的电影级动画层。默认开且无设置入口；
/// 系统降级时整层不画，露出 354 的专辑海报背景 / 339 的歌手主色背景。
struct CinematicBackdropOverlay: View {
    let palette: AlbumPalette?
    @State private var visible = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let active = palette != nil && CinematicEnv.shared.calm(reduceMotion: reduceMotion, phase: phase)
        ZStack {
            if active, let palette {
                CinematicAmbient(colors: palette.cinematic, animated: visible)
                    .opacity(0.16)
                CinematicBlobs(colors: palette.flow, animated: visible, count: 3)
                    .modifier(CinematicGyroShift(depth: 16, on: visible))
                    .modifier(CinematicScrollDepth())
                    .opacity(0.16)
                    .blendMode(.plusLighter)
                CinematicFilm(animated: visible)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(.easeInOut(duration: 0.6), value: active)
        .modifier(CinematicGyroLease(active: active && visible))
        .onAppear {
            visible = true
            CinematicEnv.shared.prewarm()
        }
        .onDisappear { visible = false }
    }
}
