import SwiftUI
import UIKit
import CoreMotion
import Observation

// 1.23.252 补 第五阶段 电影级背景（只给音乐专辑页 / 歌手页 / 播放页的背景；音乐主页固定深色、其他频道不碰）
// 叠在 DynamicAlbumBackground 里的可开关图层（都在背景层里，不碰前景内容 / 播放控件）：
//   1. CinematicAmbient：封面 4 个颜色的 MeshGradient，TimelineView(.animation) 长周期（约 55–90 秒）小幅流动
//   2. CinematicBlobs：2–3 个大光斑（封面色径向渐变，不用逐帧 .blur），40–60 秒一圈缓慢漂移
//   3. CinematicFilm：Metal .colorEffect（MusicCinematic.metal）胶片颗粒 + 暗角 + 偶尔一道光扫，单独一层叠在最上面
//   4. 视差：模糊封面 / 光斑跟陀螺仪轻微偏移（CinematicGyro，CoreMotion，按引用计数开停），光斑额外跟滚动（歌手页 / 专辑页）
// 自动降级（直接回到静态模糊背景、所有动画停）：低电量模式、减弱动态效果、thermalState ≥ serious、App 后台 / 非活跃（scenePhase）；
// 页面被盖住（onDisappear）时 TimelineView 暂停、陀螺仪释放。降帧：流动/光斑 15fps、胶片 20fps（长周期慢动，足够顺滑省电）。
// 设置：音乐 ⋯ 菜单「电影级背景」总开关（默认开）+「背景效果设置…」页（总开关、当前状态、底部折叠的「开发者选项」：
//   FPS / 内存浮层、各层开关、压力测试）。

// MARK: - 偏好

enum CinematicPrefs {
    /// 总开关（默认开）
    static let master = "music.cinematic"
    static let mesh = "music.cinematic.mesh"
    static let blobs = "music.cinematic.blobs"
    static let shader = "music.cinematic.shader"
    static let parallax = "music.cinematic.parallax"
    /// 开发者：FPS / 内存浮层
    static let hud = "music.cinematic.hud"
    /// 开发者：压力测试（12 个光斑 + 第二层流动渐变）
    static let stress = "music.cinematic.stress"
}

/// 一层背景这一刻用哪些电影级图层；nil = 静态模糊（总开关关 / 降级）
struct CinematicMode: Equatable {
    var mesh: Bool
    var blobs: Bool
    var shader: Bool
    var parallax: Bool
    var stress: Bool
    /// false = 页面被盖住：图层保留但 TimelineView 暂停
    var animated: Bool
}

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

    /// 系统条件允许动画（不含页面可见、总开关）
    func calm(reduceMotion: Bool, phase: ScenePhase) -> Bool {
        !reduceMotion && !lowPower && !hot && phase == .active
    }

    /// 设置页 / 浮层显示的原因
    func reason(reduceMotion: Bool, phase: ScenePhase) -> String? {
        if lowPower { return "低电量模式" }
        if hot { return "手机发热" }
        if reduceMotion { return "减弱动态效果" }
        if phase != .active { return "App 不在前台" }
        return nil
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
        mm.deviceMotionUpdateInterval = 1.0 / 30   // 视差慢动，30Hz 足够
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
    /// 相位偏移（压力测试的第二层用）
    var phase: Double = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: !animated)) { tl in
            mesh(tl.date.timeIntervalSinceReferenceDate + phase)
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
            TimelineView(.animation(minimumInterval: 1.0 / 15, paused: !animated)) { tl in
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
            TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !animated)) { tl in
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

// MARK: - 开发者：FPS / 内存浮层（独立小窗口，不挡点击，不改任何页面布局）

@MainActor
final class CinematicHUD: NSObject {
    static let shared = CinematicHUD()

    private var window: UIWindow?
    private var label: UILabel?
    private var link: CADisplayLink?
    private var frames = 0
    private var last: CFTimeInterval = 0

    func sync() { set(UserDefaults.standard.bool(forKey: CinematicPrefs.hud)) }

    func set(_ on: Bool) { if on { show() } else { hide() } }

    private func show() {
        guard window == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        let top = scene.keyWindow?.safeAreaInsets.top ?? 44
        let w = HUDWindow(windowScene: scene)
        w.frame = CGRect(x: 10, y: top + 2, width: 230, height: 36)
        w.windowLevel = .statusBar + 1
        w.backgroundColor = .clear
        w.isUserInteractionEnabled = false
        let vc = UIViewController()
        vc.view.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        vc.view.layer.cornerRadius = 8
        vc.view.isUserInteractionEnabled = false
        let l = UILabel()
        l.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        l.textColor = .white
        l.numberOfLines = 2
        l.frame = CGRect(x: 8, y: 2, width: 214, height: 32)
        l.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        vc.view.addSubview(l)
        w.rootViewController = vc
        w.isHidden = false
        window = w
        label = l
        frames = 0
        last = CACurrentMediaTime()
        let dl = CADisplayLink(target: self, selector: #selector(tick(_:)))
        // 不强制 120：上限给到屏幕最高，preferred 不设，由系统调度
        dl.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: Float(max(UIScreen.main.maximumFramesPerSecond, 60)), preferred: nil)
        dl.add(to: .main, forMode: .common)
        link = dl
    }

    private func hide() {
        link?.invalidate()
        link = nil
        window?.isHidden = true
        window = nil
        label = nil
    }

    @objc private func tick(_ l: CADisplayLink) {
        frames += 1
        let now = l.timestamp
        let dt = now - last
        guard dt >= 0.5 else { return }
        let fps = Double(frames) / dt
        frames = 0
        last = now
        let env = CinematicEnv.shared
        let master = UserDefaults.standard.object(forKey: CinematicPrefs.master) as? Bool ?? true
        let rm = UIAccessibility.isReduceMotionEnabled
        let state: String
        if !master { state = "电影级 关" }
        else if env.lowPower { state = "降级·低电量" }
        else if env.hot { state = "降级·发热" }
        else if rm { state = "降级·减弱动态" }
        else { state = UserDefaults.standard.bool(forKey: CinematicPrefs.stress) ? "电影级 开·压力测试" : "电影级 开" }
        label?.text = String(format: "%.0f FPS · %.0f MB\n", fps, Self.footprintMB()) + state
    }

    /// 和 Xcode 内存表一致的 phys_footprint
    private static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { q in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), q, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / 1_048_576
    }
}

/// 点击全部穿透
private final class HUDWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}

// MARK: - 设置页（音乐 ⋯ →「背景效果设置…」）

struct MusicCinematicSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @AppStorage(CinematicPrefs.master) private var on = true
    @AppStorage(CinematicPrefs.mesh) private var mesh = true
    @AppStorage(CinematicPrefs.blobs) private var blobs = true
    @AppStorage(CinematicPrefs.shader) private var shader = true
    @AppStorage(CinematicPrefs.parallax) private var parallax = true
    @AppStorage(CinematicPrefs.hud) private var hud = false
    @AppStorage(CinematicPrefs.stress) private var stress = false
    @State private var devOpen = false

    var body: some View {
        let why = CinematicEnv.shared.reason(reduceMotion: reduceMotion, phase: phase)
        NavigationStack {
            Form { Group {
                Section {
                    Toggle("电影级背景", isOn: $on)
                    if on {
                        LabeledContent("当前", value: why.map { "静态背景（\($0)）" } ?? "动态")
                    }
                } footer: {
                    Text("专辑页、歌手页和播放页的背景：封面颜色缓慢流动、柔光漂移、细微胶片颗粒和暗角，随滚动和手机倾斜轻微视差。低电量模式、减弱动态效果、手机发热或 App 不在前台时自动换成静态模糊背景。音乐主页保持深色背景。")
                }
                Section {
                    DisclosureGroup("开发者选项", isExpanded: $devOpen) {
                        Toggle("FPS / 内存浮层", isOn: $hud)
                        Toggle("流动渐变", isOn: $mesh)
                        Toggle("漂移光斑", isOn: $blobs)
                        Toggle("胶片颗粒 / 暗角 / 光扫", isOn: $shader)
                        Toggle("滚动 / 陀螺仪视差", isOn: $parallax)
                        Toggle("压力测试（12 个光斑 + 双层渐变）", isOn: $stress)
                    }
                }
            }.glassRows() }.glassPage(music: true)
            .navigationTitle("背景效果")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .onChange(of: hud) { _, v in CinematicHUD.shared.set(v) }
        }
    }
}
