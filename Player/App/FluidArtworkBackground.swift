// SPDX-License-Identifier: AGPL-3.0-or-later
// Standalone extraction of Coda's NowPlayingFluidBackground (iOS 16+).
// ============================================================
// 用途：播放器的 Metal 流动背景（封面三层旋转 + 音乐透镜扭曲 + 调色）
// 依赖：ArtworkPalette.swift（ArtworkColors），iOS 16+。
// 替换方法：
// 1. 把本文件和 FluidAudioAnalyzer.swift 拖进工程。
// 2. 删掉播放器页旧的背景（渐变 / 模糊图 / 旧动画）。
// 3. 放在播放器 ZStack 最底层：
//      FluidArtworkBackground(artwork: coverImage,
//                             artworkKey: coverURL,
//                             colors: ArtworkPalette.extract(from: coverImage.cgImage!, cacheKey: coverURL),
//                             playing: isPlaying,
//                             audio: analyzer)   // 不要律动就传 nil
// 4. 切歌时换 artwork 即可，会自动 0.6 秒交叉过渡。
// 注意：暂停时流动停止、光斑慢慢回落；开“减弱动态效果”时静止。
// ============================================================
// Composition reference: MeloX (GPL-3.0). See github.com/Wow-CaiCai/Coda.
import CoreImage
import MetalKit
import os
import QuartzCore
import SwiftUI
import UIKit

/// 793 流动背景诊断日志：shader/纹理失败不再静默静止，控制台可查
private let fluidLog793 = Logger(subsystem: "HarkPlayer", category: "FluidBackground793")

// MARK: - Audio input

/// Anything that can supply six background band levels (0...1) and kick/melody
/// onsets. `FluidAudioAnalyzer` in the companion file implements it; pass nil
/// for a background that only flows.
@MainActor
protocol FluidAudioLevels: AnyObject {
    var isLive: Bool { get }
    func backgroundLevel(at index: Int) -> Float
    func takeOnsets() -> (bass: Float, melody: Float)
}

// MARK: - SwiftUI entry

/// 795 High6：无缝背景下传的流动层亮度上限（相对封面底边 strip 峰值，
/// 公式在 SeamlessCoverBackground.ceiling795）。nil = 不额外封顶（iPad/无封面
/// 兜底走原 ceiling 0.68）；有值时 shader ceiling = min(原值, 该值)，
/// 流动层最亮不超封面底边。律动仍只动 scale/offset/opacity，不叠白。
private struct FluidCeiling795Key: EnvironmentKey {
    static let defaultValue: Float? = nil
}

extension EnvironmentValues {
    var fluidCeiling795: Float? {
        get { self[FluidCeiling795Key.self] }
        set { self[FluidCeiling795Key.self] = newValue }
    }
}

struct FluidArtworkBackground: View {
    let artwork: UIImage?
    var artworkKey: String?
    var colors: ArtworkColors = .fallback
    var playing: Bool = true
    weak var audio: FluidAudioLevels?
    /// 1075 律动光斑上下全屏铺开（原全在下半 y0.58–0.90）；MV 锁定页传 false 原样
    var fullSpots1075: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.fluidCeiling795) private var ceiling795

    var body: some View {
        FluidBackgroundSurface(artwork: artwork, artworkKey: artworkKey, colors: colors, audio: audio,
            running: playing && !reduceMotion,
            dark: colorScheme == .dark, increasedContrast: contrast == .increased,
            reduceMotion: reduceMotion, ceilingCap795: ceiling795 ?? 1, fullSpots1075: fullSpots1075)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .ignoresSafeArea()
    }
}

private struct FluidBackgroundSurface: UIViewRepresentable {
    let artwork: UIImage?
    let artworkKey: String?
    let colors: ArtworkColors
    weak var audio: FluidAudioLevels?
    let running: Bool
    let dark: Bool
    let increasedContrast: Bool
    let reduceMotion: Bool
    let ceilingCap795: Float
    let fullSpots1075: Bool

    func makeUIView(context: Context) -> FluidBackgroundNativeView {
        let view = FluidBackgroundNativeView(frame: .zero)
        updateUIView(view, context: context)
        return view
    }

    func updateUIView(_ view: FluidBackgroundNativeView, context: Context) {
        view.audio = audio
        view.update(artwork: artwork, artworkKey: artworkKey, colors: colors, running: running, dark: dark,
                    increasedContrast: increasedContrast, reduceMotion: reduceMotion,
                    ceilingCap795: ceilingCap795, fullSpots1075: fullSpots1075)
    }
}

// MARK: - Motion model

/// Per-band response for the background's lenses.
///
/// Each band passes through two one-pole stages: an envelope that rises faster
/// than it falls, then a symmetric low-pass. The cascade gives an S-shaped
/// response with no single-frame jump, so a spot swells and settles within a
/// beat instead of snapping to it. Kick and melodic onsets add the original
/// design's accents at reduced strength, eased over a few frames; the flow
/// clock follows the slow overall energy and only briefly, slightly, a kick.
struct FluidBackgroundMotion {
    static let bandCount = 6

    private(set) var time: Double = 0
    /// Smoothed spot levels, `0...1`, one per background band.
    private(set) var bands = [Double](repeating: 0, count: bandCount)
    /// Slow average across all bands, for a barely perceptible overall breath.
    private(set) var energy: Double = 0
    private var envelopes = [Double](repeating: 0, count: bandCount)
    /// Kick and melodic-note accents carried over from the original design at
    /// reduced strength. Each eases toward its onset envelope over a few frames
    /// instead of taking the peak in one.
    private(set) var pulse: Double = 0
    private(set) var melodyPulse: Double = 0
    /// Sustained melodic level and treble, smoothed.
    private(set) var melody: Double = 0
    private(set) var detail: Double = 0
    private var pulseTarget: Double = 0
    private var melodyPulseTarget: Double = 0

    /// Kick and bass breathe slowest; air is quickest but drawn smallest.
    private static let rise: [Double] = [0.04, 0.04, 0.045, 0.045, 0.035, 0.035]   // 793 跟 beat 更快
    private static let fall: [Double] = [0.20, 0.19, 0.21, 0.21, 0.17, 0.15]   // 793 回落不再拖泥带水
    private static let settle: [Double] = [0.04, 0.04, 0.045, 0.045, 0.035, 0.035]   // 793 减一层平滑滞后
    /// Base pace of the flow, relative to the original artwork-flow design.
    static let flowRate = 2.6   // 793 流动肉眼可确认（原 1.47 太慢读成静止）
    /// How much the full overall energy speeds the flow up.
    private static let flowBoost = 0.8
    /// How much a kick briefly speeds the flow up.
    private static let pulseBoost = 0.35
    /// Time for an accent to ease toward a new onset peak.
    private static let accentRise = 0.03
    /// The adaptive spectrum window keeps every band moving across `0...1`;
    /// the bottom of that range is a band idling, and must not shimmer.
    private static let floor = 0.04   // 793 低电平也进律动（原 0.12 把日常 beat 吃掉）

    /// True once every spot has come to rest, so a paused player can stop drawing.
    var isAtRest: Bool {
        energy < 0.001 && pulse < 0.001 && melodyPulse < 0.001 && melody < 0.001 && detail < 0.001
            && bands.allSatisfy { $0 < 0.001 }
    }

    /// - Parameters:
    ///   - levels: Raw band levels; missing or invalid entries count as silence.
    ///   - bassOnset: Kick onset strength from the audio thread, `0...1`.
    ///   - melodyOnset: Melodic onset strength from the audio thread, `0...1`.
    ///   - flowing: False while paused: the spots settle but the flow holds its place.
    mutating func advance(delta: Double, levels: [Double], bassOnset: Double = 0, melodyOnset: Double = 0,
                          flowing: Bool = true) {
        guard delta.isFinite else { return }
        let dt = min(max(delta, 0), 0.1)
        guard dt > 0 else { return }
        func unit(_ value: Double) -> Double { value.isFinite ? min(max(value, 0), 1) : 0 }
        func level(_ i: Int) -> Double { i < levels.count ? unit(levels[i]) : 0 }
        // Onset envelopes as in the original design, then eased so a kick
        // swells over two or three frames rather than landing in one.
        pulseTarget = max(unit(bassOnset), pulseTarget * exp(-dt / 0.32))   // 793 鼓点余韵留久一点看得见
        melodyPulseTarget = max(unit(melodyOnset), melodyPulseTarget * exp(-dt / 0.38))
        pulse += (pulseTarget - pulse) * (1 - exp(-dt / (pulseTarget > pulse ? Self.accentRise : 0.12)))
        melodyPulse += (melodyPulseTarget - melodyPulse)
            * (1 - exp(-dt / (melodyPulseTarget > melodyPulse ? Self.accentRise : 0.12)))
        let melodicSample = level(2) * 0.35 + level(3) * 0.65
        melody += (melodicSample - melody) * (1 - exp(-dt / (melodicSample > melody ? 0.12 : 0.40)))
        let treble = (level(4) + level(5)) * 0.5
        detail += (treble - detail) * (1 - exp(-dt / (treble > detail ? 0.10 : 0.28)))
        if flowing {
            time += dt * Self.flowRate * (1 + energy * Self.flowBoost + pulse * Self.pulseBoost)
        }
        var total = 0.0
        for i in 0..<Self.bandCount {
            let raw = i < levels.count && levels[i].isFinite ? min(max(levels[i], 0), 1) : 0
            let target = max(0, raw - Self.floor) / (1 - Self.floor)
            let envelope = envelopes[i]
            let constant = target > envelope ? Self.rise[i] : Self.fall[i]
            envelopes[i] = envelope + (target - envelope) * (1 - exp(-dt / constant))
            bands[i] += (envelopes[i] - bands[i]) * (1 - exp(-dt / Self.settle[i]))
            total += bands[i]
        }
        let overall = total / Double(Self.bandCount)
        energy += (overall - energy) * (1 - exp(-dt / 0.5))
    }

    /// Drops every spot to rest at once (Reduce Motion). The flow keeps its place.
    mutating func silence() {
        bands = [Double](repeating: 0, count: Self.bandCount)
        envelopes = bands
        energy = 0
        pulse = 0
        melodyPulse = 0
        pulseTarget = 0
        melodyPulseTarget = 0
        melody = 0
        detail = 0
    }
}

// MARK: - Metal renderer

/// Shared pipeline; every frame changes only a small set of uniforms. Artwork is
/// softened once on a worker, not blurred again at full iPad resolution per frame.
/// See ThirdPartyNotices/MeloX.md for the upstream composition reference.
final class ArtworkFlowRenderer: @unchecked Sendable {
    // Creating the first device/library/pipeline can take hundreds of milliseconds.
    // Even the first caller only creates a task; compilation never runs on the UI thread.
    private static let preparation = Task.detached(priority: .userInitiated) { ArtworkFlowRenderer() }
    static func prepared() async -> ArtworkFlowRenderer { await preparation.value }
    let preparedOnMainThread: Bool
    let device: MTLDevice?
    let queue: MTLCommandQueue?
    private let pipeline: MTLRenderPipelineState?
    private let slots = DispatchSemaphore(value: 3)

    /// Mirrors the MSL `Uniforms`; both sides align the SIMD4 fields to 16 bytes.
    struct Uniforms {
        var size: SIMD2<Float>
        var time: Float
        var darkness: Float
        var blend: Float
        var contrast: Float
        var energy: Float = 0
        var pulse: Float = 0
        /// Spot levels for background bands 0–3 and 4–5 (`z`/`w` unused).
        var bandsLow: SIMD4<Float> = .zero
        var bandsHigh: SIMD4<Float> = .zero
        var melodyPulse: Float = 0
        var melody: Float = 0
        var detail: Float = 0
        /// 795 流动层亮度上限（相对 strip 峰值）；1 = 不额外封顶
        var ceilingCap: Float = 1
        /// 1075 1 = 光斑全屏分布，0 = 原下半分布（MV）
        var fullSpots: Float = 0

        init(size: SIMD2<Float>, time: Float, darkness: Float, blend: Float, contrast: Float,
             energy: Float = 0, bands: [Float] = [], pulse: Float = 0, melodyPulse: Float = 0,
             melody: Float = 0, detail: Float = 0, ceilingCap: Float = 1, fullSpots: Float = 0) {
            self.size = size
            self.time = time
            self.darkness = darkness
            self.blend = blend
            self.contrast = contrast
            self.energy = energy
            self.pulse = pulse
            self.melodyPulse = melodyPulse
            self.melody = melody
            self.detail = detail
            self.ceilingCap = ceilingCap
            self.fullSpots = fullSpots
            func band(_ i: Int) -> Float { i < bands.count ? bands[i] : 0 }
            bandsLow = SIMD4(band(0), band(1), band(2), band(3))
            bandsHigh = SIMD4(band(4), band(5), 0, 0)
        }
    }

    private init() {
        preparedOnMainThread = Thread.isMainThread
        let device = MTLCreateSystemDefaultDevice()
        self.device = device
        queue = device?.makeCommandQueue()
        do {
            guard let device else {
                pipeline = nil
                fluidLog793.error("793 Metal device unavailable, fluid background fallback only")
                return
            }
            let library = try device.makeLibrary(source: Self.shader, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "artworkFlowVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "artworkFlowFragment")
            guard descriptor.vertexFunction != nil, descriptor.fragmentFunction != nil else {
                pipeline = nil
                fluidLog793.error("793 shader function missing, fluid background fallback only")
                return
            }
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            pipeline = nil
            fluidLog793.error("793 shader/pipeline failed: \(String(describing: error), privacy: .public)")
        }
    }

    var isAvailable: Bool { pipeline != nil && queue != nil }

    func texture(from image: CGImage) throws -> MTLTexture? {
        guard let device else { return nil }
        return try MTKTextureLoader(device: device).newTexture(cgImage: image, options: [
            .SRGB: false, .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue)
        ])
    }

    /// Returns the command buffer so host checks can read the real rendered pixels.
    @discardableResult
    func render(target: MTLTexture, current: MTLTexture, previous: MTLTexture?,
                uniforms: Uniforms, drawable: CAMetalDrawable? = nil) -> MTLCommandBuffer? {
        guard let pipeline, let queue, slots.wait(timeout: .now()) == .success else { return nil }
        guard let command = queue.makeCommandBuffer() else { slots.signal(); return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            slots.signal()
            return nil
        }
        var uniforms = uniforms
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(current, index: 0)
        encoder.setFragmentTexture(previous ?? current, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        if let drawable { command.present(drawable) }
        let slots = slots
        command.addCompletedHandler { _ in slots.signal() }
        command.commit()
        return command
    }

    /// Keeping MSL as a library source also supports this shared Swift package on
    /// iPadOS 16, without SwiftUI's iOS 17+ layerEffect or a bundled metallib lookup.
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Vertex { float4 position [[position]]; float2 uv; };
    struct Uniforms {
        float2 size;
        float time, darkness, blend, contrast, energy, pulse;
        float4 bandsLow, bandsHigh;
        float melodyPulse, melody, detail, ceilingCap, fullSpots;
    };
    vertex Vertex artworkFlowVertex(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        return { float4(p * 2.0 - 1.0, 0.0, 1.0), float2(p.x, 1.0 - p.y) };
    }
    float2 rotatePoint(float2 p, float angle) {
        float s = sin(angle), c = cos(angle);
        return float2(c * p.x + s * p.y, c * p.y - s * p.x);
    }
    // The kick and bass, already eased by the motion model, give the whole
    // picture a swell. It rises over a beat, never in a single frame.
    float lowSwell(constant Uniforms &u) {
        return u.bandsLow.x * 0.6 + u.bandsLow.y * 0.4;
    }
    /// The colours come only from here: the original design's free-rotating
    /// cover layers. Bands never tint or lighten them, they only bend them.
    float3 coverLayers(texture2d<float> image, float2 uv, constant Uniforms &u) {
        constexpr sampler sampling(coord::normalized, address::clamp_to_edge, filter::linear);
        float2 point = (uv - 0.5) * u.size;
        float side = max(u.size.x, u.size.y);
        float t = u.time;
        float zoom = 1.0 + u.energy * 0.07 + lowSwell(u) * 0.17 + u.pulse * 0.20 + u.melodyPulse * 0.10;   // 795 fold 封顶下调后靠 zoom 补律动可见性
        // Independent, slow rotations reveal several regions of the same cover.
        // The diagonal-sized base never exposes a corner in either orientation.
        float2 base = rotatePoint(point, t * 0.11) / (length(u.size) * zoom) + 0.5;   // 793 底图旋转加快
        float3 color = image.sample(sampling, base).rgb;
        for (uint i = 1; i < 3; ++i) {
            float angle = i == 1 ? -t * 0.14 + 1.7 : t * 0.09 + 3.8;   // 793 两层反向旋转加快
            float2 offset = i == 1 ? float2(-0.36, -0.27) : float2(0.32, 0.30);
            offset += float2(sin(t * 0.16 + i), cos(t * 0.12 + i)) * (0.16 + u.melody * 0.09);   // 793 漂移加大
            float2 sampleUV = rotatePoint(point / (side * zoom) - offset, angle) + 0.5;
            float edge = min(min(sampleUV.x, sampleUV.y), min(1.0 - sampleUV.x, 1.0 - sampleUV.y));
            float alpha = smoothstep(0.0, 0.24, edge) * 0.78;
            color = mix(color, image.sample(sampling, sampleUV).rgb, alpha);
        }
        return color;
    }
    // One soft lens per background band. Low bands are large and near the
    // bottom, high bands small and near the top. A band moves its region purely
    // through shape: the artwork under it magnifies, twists and stretches along
    // an ellipse while the lens drifts outward. With every band at rest the
    // picture is exactly the original artwork flow.
    // 795 高频光斑下移：794 mask 在 r*0.9（r≈0.46 时 y≈0.41）到 r*1.3（y≈0.60）
    // 才渐显，旧 y 0.46/0.52 高频光斑只剩约 25%/58% 强度被 mask 吃掉。
    // 新分布 y 0.58–0.90：最高频 home y 0.58 处 mask 约 90%，漂移上探
    // 0.09 到 0.49 时仍约 41%，不再弱于低频；r*0.9 封面下沿无流动不变
    // （mask 定版未动）。iPad/横屏无 mask，下半分布仍成立不挤底。
    constant float2 spotHome[6] = {
        float2(0.22, 0.90), float2(0.80, 0.84), float2(0.28, 0.76),
        float2(0.74, 0.70), float2(0.44, 0.64), float2(0.84, 0.58)
    };
    // 1075 全屏分布：低频靠底、高频靠顶（原设计口径），上下都有律动；
    // fullSpots=0（MV 锁定页）走原下半分布不变。
    constant float2 spotHomeFull1075[6] = {
        float2(0.22, 0.88), float2(0.80, 0.76), float2(0.28, 0.60),
        float2(0.74, 0.44), float2(0.44, 0.28), float2(0.84, 0.13)
    };
    constant float spotRadius[6] = { 0.66, 0.60, 0.52, 0.48, 0.42, 0.36 };   // 793 光斑放大
    /// How strongly each band magnifies the artwork under its lens.
    constant float spotLens[6] = { 0.76, 0.71, 0.61, 0.59, 0.56, 0.56 };   // 795 透镜再放大补 fold 下调（合并拉力 cap 0.62 不变防翻面）
    /// How far each band twists it, in radians, alternating direction.
    constant float spotTwist[6] = { 0.60, -0.55, 0.52, -0.52, 0.55, -0.58 };   // 795 扭转加大补 fold 下调
    float spotLevel(uint i, constant Uniforms &u) {
        return i < 4 ? u.bandsLow[i] : u.bandsHigh[i - 4];
    }
    float2 spotCenter(uint i, float level, constant Uniforms &u) {
        float phase = float(i) * 1.7;
        float2 home = mix(spotHome[i], spotHomeFull1075[i], clamp(u.fullSpots, 0.0, 1.0));   // 1077 平滑迁移不跳变
        float2 outward = normalize(home - 0.5);
        float2 c = home + float2(sin(u.time * 0.11 + phase), cos(u.time * 0.10 + phase * 1.3)) * 0.09
            + outward * level * 0.18;   // 793 光斑漂移+律动外扩加大
        return clamp(c, float2(0.02), float2(0.98));   // 1077 顶底光斑不飘出画面削弱律动
    }
    float2 spotLensUV(float2 screenUV, constant Uniforms &u) {
        float2 aspect = u.size / min(u.size.x, u.size.y);
        float2 shift = float2(0.0);
        float pull = 0.0;
        for (uint i = 0; i < 6; ++i) {
            float level = spotLevel(i, u);
            if (level < 0.001) continue;
            float2 delta = (screenUV - spotCenter(i, level, u)) * aspect;
            // Stretched along a slowly turning axis: a loud band bends an ellipse.
            float2 local = rotatePoint(delta, u.time * 0.09 + float(i) * 1.1);
            local *= float2(1.0 / (1.0 + level * 0.95), 1.0 + level * 0.32);   // 793 椭圆拉伸加大
            float radius = spotRadius[i] * (0.85 + level * 0.35);   // 793 光斑随电平胀缩
            float falloff = exp(-dot(local, local) / (radius * radius)) * level;
            float2 twisted = rotatePoint(delta, spotTwist[i] * falloff);
            float weight = falloff * spotLens[i];
            shift += (twisted * (1.0 - weight) - delta) / aspect;
            pull += weight;
        }
        // Where loud lenses overlap, cap the combined pull so the artwork never
        // folds over itself; it only magnifies harder.
        return screenUV + shift * min(1.0, 0.62 / max(pull, 0.001));   // 793 合并拉力上限放宽
    }
    float3 artworkComposition(texture2d<float> image, float2 lensUV, float2 flowUV, constant Uniforms &u) {
        constexpr sampler sampling(coord::normalized, address::clamp_to_edge, filter::linear);
        float3 flow = coverLayers(image, flowUV, u);
        // Drift and tilt the softened cover without warping its large shapes.
        float2 imageSize = float2(image.get_width(), image.get_height());
        float shortSide = min(u.size.x, u.size.y);
        float2 motifSize = imageSize / max(imageSize.x, imageSize.y) * shortSide * 1.42;
        float wide = smoothstep(1.0, 1.6, u.size.x / u.size.y);
        float2 center = float2(mix(0.5, 0.65, wide), 0.48);
        float t = u.time;
        float2 drift = float2(sin(t * 0.42) * 0.12, sin(t * 0.34) * 0.08) * shortSide;   // 793 主图漂移加快加大
        float tilt = sin(t * 0.30) * 0.16;   // 793 倾斜摆动加大
        float breathing = 1.0 + u.energy * 0.035 + lowSwell(u) * 0.14 + u.pulse * 0.07;   // 793 呼吸/鼓点胀缩 ~2.5x
        float2 point = (lensUV - center) * u.size - drift;
        float2 motifUV = rotatePoint(point, tilt) / (motifSize * breathing) + 0.5;
        // Feather the cover into the moving colors so its rectangular edge disappears.
        float2 margin = min(motifUV, 1.0 - motifUV);
        float2 feather = smoothstep(float2(0.0), float2(0.18), margin);
        return mix(flow, image.sample(sampling, motifUV).rgb, 0.54 * feather.x * feather.y);
    }
    fragment float4 artworkFlowFragment(Vertex v [[stage_in]],
        constant Uniforms &u [[buffer(0)]], texture2d<float> current [[texture(0)]],
        texture2d<float> previous [[texture(1)]]) {
        // The band lenses bend both the flowing layers and the motif. Shading
        // below keeps using the unbent screen position, so it never pumps.
        float2 lensUV = spotLensUV(v.uv, u);
        float2 uv = lensUV;
        float2 p = uv - 0.5;
        float t = u.time;
        // A continuous warp stretches the cover into broad folds at a steady
        // pace; the slow overall energy and the eased low end deepen it.
        // Kicks and melodic notes fold at about 60% of the original accents'
        // strength, eased by the motion model.
        // 795 fold 封顶 0.42→0.22（≤0.225 不翻面量级），系数等比收小保动态
        // 范围不早饱和；律动可见性靠 zoom/透镜/扭转/涟漪系数补（见上）。
        float fold = min(0.22, 0.06 + u.energy * 0.03 + lowSwell(u) * 0.10
            + u.pulse * 0.09 + u.melody * 0.05 + u.melodyPulse * 0.04);
        // Treble adds a small local ripple, never whole-surface expansion.
        uv += float2(sin(p.y * 7.0 + t * 0.50), cos(p.x * 6.0 - t * 0.44)) * (u.detail * 0.020);   // 795 高频涟漪再加大，高频律动不弱于低频
        uv += float2(sin(p.y * 4.8 + t * 0.22), cos(p.x * 4.1 - t * 0.19)) * fold;   // 793 折叠波推进加快
        uv = rotatePoint(uv - 0.5, sin(t * 0.16) * 0.18 + u.pulse * 0.09) * 0.84 + 0.5;   // 793 整图摆动+鼓点扭
        float3 color;
        if (u.blend >= 0.999) color = artworkComposition(current, lensUV, uv, u);
        else if (u.blend <= 0.001) color = artworkComposition(previous, lensUV, uv, u);
        else color = mix(artworkComposition(previous, lensUV, uv, u),
                         artworkComposition(current, lensUV, uv, u), u.blend);
        float luminance = dot(color, float3(0.299, 0.587, 0.114));
        color = clamp(luminance + (color - luminance) * 1.65, 0.0, 1.0);
        // The system appearance controls brightness, keeping the cover's hue.
        color *= mix(0.98, 0.73, u.darkness);
        // Compress near-white covers to leave room for the white player chrome.
        float peak = max(color.r, max(color.g, color.b));
        float brightness = dot(color, float3(0.299, 0.587, 0.114));
        // In light appearance a saturated channel can stay brighter than a near-white region.
        float colorAllowance = 0.65 * (1.0 - u.darkness) * (1.0 - u.contrast);
        float highlight = mix(peak, brightness, colorAllowance);
        // 795 ceiling 相对封面底边：u.ceilingCap 由 Seamless 按 strip 峰值下传
        // （min(0.68, max(0.12, stripPeak))），暗底边亮主体时流动层最亮被压到
        // 底边亮度，接缝下不再亮出光带；无下传时 ceilingCap=1 走原绝对上限。
        float ceiling = min(mix(0.80, 0.68, u.darkness) - u.contrast * 0.10, u.ceilingCap);
        color *= min(1.0, ceiling / max(highlight, 0.001));
        float lightBottomShade = smoothstep(0.55, 1.0, v.uv.y) * 0.05;
        float darkBottomShade = smoothstep(0.15, 1.0, v.uv.y) * 0.14;
        float bottomShade = mix(lightBottomShade, darkBottomShade, u.darkness);
        float edgeShade = smoothstep(0.28, 0.75, length(v.uv - 0.5)) * (0.10 * u.darkness);
        color *= 1.0 - bottomShade - edgeShade - u.contrast * 0.10;
        // Break up 8-bit output bands after all grading/shading. Screen-space
        // noise stays fixed when paused/reduced-motion and never flickers with time.
        float noise = fract(52.9829189 * fract(dot(v.position.xy,
            float2(0.06711056, 0.00583715)))) - 0.5;
        color = clamp(max(color, 0.015) + noise / 255.0, 0.0, 1.0);
        return float4(color, 1.0);
    }
    """
}

// MARK: - Texture preparation

enum ArtworkFlowPreparation {
    private static let context = CIContext(options: [
        .cacheIntermediates: false, .workingFormat: CIFormat.RGBAh.rawValue
    ])

    private static func softenedImage(_ image: CGImage) -> CIImage {
        let fit = min(1, 320 / CGFloat(max(image.width, image.height)))
        let width = max(1, (CGFloat(image.width) * fit).rounded())
        let height = max(1, (CGFloat(image.height) * fit).rounded())
        let source = CIImage(cgImage: image).transformed(by: CGAffineTransform(
            scaleX: width / CGFloat(image.width), y: height / CGFloat(image.height)))
        return source.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [
            kCIInputRadiusKey: 14.0
        ]).cropped(to: source.extent)
    }

    static func soften(_ image: CGImage) -> CGImage? {
        let softened = softenedImage(image)
        return context.createCGImage(softened, from: softened.extent)
    }

    /// Keep blurred gradients in half-float precision until the final display pass.
    /// Upload directly: the ordinary CGImage texture-loader path quantizes to 8 bits.
    static func texture(_ image: CGImage, renderer: ArtworkFlowRenderer) -> MTLTexture? {
        guard let device = renderer.device else { return nil }
        let softened = softenedImage(image)
        let width = max(1, Int(ceil(softened.extent.width)))
        let height = max(1, Int(ceil(softened.extent.height)))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,
            width: width, height: height, mipmapped: false)
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        let rowBytes = width * 8
        var pixels = [UInt16](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { bytes in
            guard let address = bytes.baseAddress else { return }
            context.render(softened, toBitmap: address, rowBytes: rowBytes,
                bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .RGBAh,
                colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                withBytes: address, bytesPerRow: rowBytes)
        }
        return texture
    }
}

/// A small bounded cache survives closing the player. Returning to the same cover
/// reuses the softened GPU texture rather than competing with the transition again.
actor ArtworkFlowTextureCache {
    static let shared = ArtworkFlowTextureCache()
    private var tasks: [String: Task<MTLTexture?, Never>] = [:]
    private var order: [String] = []

    func texture(for image: CGImage, key: String?, renderer: ArtworkFlowRenderer) async -> MTLTexture? {
        // 键拼图指纹：同 key 同尺寸换图不命中旧纹理
        let key = key.map { "\($0):\(ArtworkFingerprint.of(image))" }
        if let key, let task = tasks[key] { return await task.value }
        let task = Task.detached(priority: .userInitiated) {
            ArtworkFlowPreparation.texture(image, renderer: renderer)
        }
        if let key {
            tasks[key] = task
            order.append(key)
            while order.count > 4 { tasks.removeValue(forKey: order.removeFirst()) }
        }
        let texture = await task.value
        if texture == nil, let key {
            tasks.removeValue(forKey: key)
            order.removeAll { $0 == key }
        }
        return texture
    }
}

/// Never queue up stale background frames, and never acquire a drawable on the
/// main thread. CAMetalLayer.nextDrawable can wait for the compositor, especially
/// while the whole player is sliding in or out.
final class ArtworkFlowFrameProducer: @unchecked Sendable {
    // Only nextDrawable/present touch this layer on the worker. Geometry stays
    // on the main actor; the command retains its textures through completion.
    struct Frame: @unchecked Sendable {
        let surface: CAMetalLayer
        let renderer: ArtworkFlowRenderer
        let current: MTLTexture
        let previous: MTLTexture?
        let uniforms: ArtworkFlowRenderer.Uniforms

        func draw() {
            guard let drawable = surface.nextDrawable() else { return }
            renderer.render(target: drawable.texture, current: current, previous: previous,
                            uniforms: uniforms, drawable: drawable)
        }
    }

    private let queue = DispatchQueue(label: "fluid-background.artwork-flow", qos: .userInitiated,
                                      autoreleaseFrequency: .workItem)
    private let available = DispatchSemaphore(value: 1)

    @discardableResult
    func submit(_ frame: @escaping @Sendable () -> Void) -> Bool {
        guard available.wait(timeout: .now()) == .success else { return false }
        queue.async { [self] in
            defer { available.signal() }
            frame()
        }
        return true
    }
}

@MainActor
private final class FluidBackgroundLinkTarget: NSObject {
    weak var view: FluidBackgroundNativeView?
    @objc func step(_ link: CADisplayLink) { view?.step(link) }
}

@MainActor
final class FluidBackgroundNativeView: UIView {
    weak var audio: FluidAudioLevels?
    private var renderer: ArtworkFlowRenderer?
    private var surface: CAMetalLayer?
    private let producer = ArtworkFlowFrameProducer()
    private let fallback = CAGradientLayer()
    private let target = FluidBackgroundLinkTarget()
    private var initialization: Task<Void, Never>?
    private var pendingArtwork: (image: CGImage, id: ObjectIdentifier, key: String?)?
    private var link: CADisplayLink?
    private var lastTime: CFTimeInterval?
    private var running = false
    private var needsFrame = false
    private var reducedMotion = false
    private var motion = FluidBackgroundMotion()
    private var bandScratch = [Double](repeating: 0, count: FluidBackgroundMotion.bandCount)
    private var artworkID: ObjectIdentifier?
    private var preparation: Task<Void, Never>?
    private var current: MTLTexture?
    private var previous: MTLTexture?
    private var transitionStart: CFTimeInterval?
    private var dark: Float = 0
    private var targetDark: Float = 0
    private var increasedContrast = false
    // 795 ceiling 平滑：首帧直接落目标（不先亮一帧），之后 0.25s 渐变同 dark
    private var ceiling795: Float = 1
    private var targetCeiling795: Float = 1
    private var ceilingInit795 = false
    private var fullSpots1075 = false   // 1075 光斑全屏分布开关（MV 关）
    private var fullSpotsValue1077: Float = 0   // 1077 平滑值，切换不跳变
    // 795 纹理失败退避：同图身份（key|指纹）失败计数 + 定时重试，上限 5 次
    private var desired795: (image: CGImage, id: ObjectIdentifier, key: String?, identity: String)?
    private var failIdentity795: String?
    private var failCount795 = 0
    private var retryTask795: Task<Void, Never>?
    // 795 封面 nil 宽限：暂时 nil 保留纹理，持续 nil 1.2s 才清回 palette 兜底
    private var nilClearTask795: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isUserInteractionEnabled = false
        layer.addSublayer(fallback)
        NotificationCenter.default.addObserver(self, selector: #selector(suspendRendering),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resumeRendering),
            name: UIApplication.didBecomeActiveNotification, object: nil)
        target.view = self
        initialization = Task { [weak self] in
            let renderer = await ArtworkFlowRenderer.prepared()
            guard !Task.isCancelled, let self else { return }
            guard renderer.isAvailable else {
                fluidLog793.error("793 renderer unavailable, fluid background stays on fallback gradient")
                return
            }
            self.renderer = renderer
            let surface = CAMetalLayer()
            surface.device = renderer.device
            surface.pixelFormat = .bgra8Unorm
            surface.framebufferOnly = true
            surface.isOpaque = true
            surface.isHidden = true
            surface.presentsWithTransaction = false
            self.layer.addSublayer(surface)
            self.surface = surface
            self.layoutSurface()
            if let pending = self.pendingArtwork {
                self.pendingArtwork = nil
                self.prepare(pending.image, id: pending.id, key: pending.key)
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    deinit {
        NotificationCenter.default.removeObserver(self)
        link?.invalidate()
        initialization?.cancel()
        preparation?.cancel()
        retryTask795?.cancel()
        nilClearTask795?.cancel()
    }

    @objc private func suspendRendering() {
        link?.invalidate()
        link = nil
        lastTime = nil
    }

    @objc private func resumeRendering() {
        lastTime = nil
        updateLink()
        drawFrame()
    }

    func update(artwork: UIImage?, artworkKey: String? = nil, colors: ArtworkColors, running: Bool,
                dark: Bool, increasedContrast: Bool, reduceMotion: Bool, ceilingCap795: Float = 1,
                fullSpots1075: Bool = false) {
        let redraw = self.running != running || self.increasedContrast != increasedContrast
            || self.reducedMotion != reduceMotion || (reduceMotion && targetDark != (dark ? 1 : 0))
            || self.fullSpots1075 != fullSpots1075 || abs(targetCeiling795 - ceilingCap795) > 0.001   // 1077 暂停/减弱动态切换也重绘
        self.running = running
        self.reducedMotion = reduceMotion
        self.increasedContrast = increasedContrast
        targetDark = dark ? 1 : 0
        if reduceMotion || window == nil { self.dark = targetDark }
        targetCeiling795 = ceilingCap795
        self.fullSpots1075 = fullSpots1075
        if !ceilingInit795 || reduceMotion || window == nil {
            ceiling795 = targetCeiling795
            fullSpotsValue1077 = fullSpots1075 ? 1 : 0
            ceilingInit795 = true
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // 1077 fallback渐变同受ceiling约束（原只shader封顶，纹理未就绪/Metal失败时浅色palette洗灰）
        func capped1077(_ c: Color) -> CGColor {
            let ui = UIColor(c)
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            ui.getRed(&r, green: &g, blue: &b, alpha: &a)
            let peak = max(r, g, b)
            let cap = CGFloat(ceilingCap795)
            guard peak > cap, peak > 0 else { return ui.cgColor }
            let k = cap / peak
            return UIColor(red: r * k, green: g * k, blue: b * k, alpha: a).cgColor
        }
        fallback.colors = [capped1077(colors.primary), capped1077(colors.secondary)]
        fallback.startPoint = .zero
        fallback.endPoint = CGPoint(x: 1, y: 1)
        fallback.opacity = dark ? 0.73 : 0.98
        CATransaction.commit()
        if let artwork {
            nilClearTask795?.cancel()
            nilClearTask795 = nil
            let id = ObjectIdentifier(artwork)
            if id != artworkID, let image = artwork.cgImage {
                // 795 身份带指纹：同 key 换图重置失败计数；同图失败退避中不重复准备
                let identity = (artworkKey ?? "") + "|" + ArtworkFingerprint.of(image)
                if identity != failIdentity795 {
                    failIdentity795 = identity
                    failCount795 = 0
                    retryTask795?.cancel()
                    retryTask795 = nil
                }
                desired795 = (image, id, artworkKey, identity)
                artworkID = id
                if retryTask795 == nil {
                    if renderer != nil { prepare(image, id: id, key: artworkKey) }
                    else { pendingArtwork = (image, id, artworkKey) }
                }
            }
        } else {
            // 793 封面暂时 nil：保留当前纹理继续流动，清 id 让图回来时（哪怕同一实例）重新准备
            // 795 区分暂时 nil 与换歌无封面：持续 nil 1.2s 仍无图才清纹理回
            // palette 兜底，旧纹理不再永久流动显示上一首；切歌瞬间短暂 nil
            // （<1.2s）不闪。MusicPages 已保留上一套背景图，正常切歌不进这里。
            artworkID = nil
            pendingArtwork = nil
            desired795 = nil
            retryTask795?.cancel()
            retryTask795 = nil
            failIdentity795 = nil
            failCount795 = 0
            if current != nil, nilClearTask795 == nil {
                nilClearTask795 = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    guard !Task.isCancelled, let self, self.desired795 == nil else { return }
                    self.nilClearTask795 = nil
                    self.current = nil
                    self.previous = nil
                    self.transitionStart = nil
                    if let surface = self.surface {
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        surface.isHidden = true
                        CATransaction.commit()
                    }
                    self.updateLink()
                }
            }
        }
        if reduceMotion { motion.silence(); previous = nil; transitionStart = nil }
        updateLink()
        if redraw { drawFrame() }
    }

    private func prepare(_ image: CGImage, id: ObjectIdentifier, key: String?) {
        preparation?.cancel()
        guard let renderer else { return }
        preparation = Task { [weak self] in
            let texture = await ArtworkFlowTextureCache.shared.texture(for: image, key: key, renderer: renderer)
            guard !Task.isCancelled, let self, self.artworkID == id else { return }
            guard let texture else {
                // 795 失败退避：清 id 但不靠下次 update 立即重试（update 高频
                // 调用会无退避刷日志/刷准备）。同图间隔 1/2/4/8s 定时重试，
                // 上限 5 次后停（换图重置）；日志只打第 1 次与放弃时，限频。
                self.artworkID = nil
                self.failCount795 += 1
                let attempt = self.failCount795
                if attempt >= 5 {
                    fluidLog793.error("795 texture preparation failed 5 times, giving up until artwork changes")
                    return
                }
                let delay = min(16.0, pow(2.0, Double(attempt - 1)))   // 1,2,4,8
                if attempt == 1 {
                    fluidLog793.error("795 texture preparation failed, retrying with backoff up to 5 attempts")
                }
                guard let desired = self.desired795 else { return }
                self.retryTask795 = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    guard !Task.isCancelled, let self,
                          self.desired795?.identity == desired.identity else { return }
                    self.retryTask795 = nil
                    self.artworkID = desired.id
                    self.prepare(desired.image, id: desired.id, key: desired.key)
                }
                return
            }
            self.failCount795 = 0
            self.retryTask795?.cancel()
            self.retryTask795 = nil
            self.previous = self.reducedMotion ? nil : self.current
            self.current = texture
            self.transitionStart = self.previous == nil ? nil : CACurrentMediaTime()
            self.updateLink()
            self.drawFrame()
        }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { false }
    override func layoutSubviews() { super.layoutSubviews(); layoutSurface() }
    override func didMoveToWindow() { super.didMoveToWindow(); updateLink(); drawFrame() }

    private func layoutSurface() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if fallback.frame != bounds { fallback.frame = bounds }
        if surface?.frame != bounds { surface?.frame = bounds }
        CATransaction.commit()
        guard let surface, bounds.width > 0, bounds.height > 0 else { return }
        // Render below screen resolution: the image is blurred anyway.
        let limit: CGFloat = ProcessInfo.processInfo.isLowPowerModeEnabled ? 640 : 960
        let fit = min(1, limit / max(bounds.width, bounds.height))
        let size = CGSize(width: max(1, (bounds.width * fit).rounded()),
                          height: max(1, (bounds.height * fit).rounded()))
        guard surface.drawableSize != size else { return }
        surface.drawableSize = size
        updateLink()   // 793 尺寸就绪后补启动 displayLink（bounds 为零时被 guard 拦下的那次）
        drawFrame()
    }

    private func updateLink() {
        guard UIApplication.shared.applicationState != .background else {
            suspendRendering()
            return
        }
        guard window != nil, surface != nil, current != nil,
              running || needsFrame || previous != nil || abs(dark - targetDark) > 0.001
                || abs(ceiling795 - targetCeiling795) > 0.001
                || abs(fullSpotsValue1077 - (fullSpots1075 ? 1 : 0)) > 0.001
                || (!reducedMotion && !motion.isAtRest) else {
            link?.invalidate()
            link = nil
            lastTime = nil
            return
        }
        guard link == nil else { return }
        let display = CADisplayLink(target: target, selector: #selector(FluidBackgroundLinkTarget.step(_:)))
        display.preferredFramesPerSecond = 30
        display.add(to: .main, forMode: .common)
        link = display
    }

    fileprivate func step(_ display: CADisplayLink) {
        let now = CACurrentMediaTime()
        guard let lastTime else { self.lastTime = now; return }
        guard now - lastTime >= 1.0 / 32 else { return }
        let delta = min(now - lastTime, 0.1)
        self.lastTime = now
        dark += (targetDark - dark) * Float(1 - exp(-delta / 0.25))
        ceiling795 += (targetCeiling795 - ceiling795) * Float(1 - exp(-delta / 0.25))
        fullSpotsValue1077 += ((fullSpots1075 ? 1 : 0) - fullSpotsValue1077) * Float(1 - exp(-delta / 0.25))
        let live = running && (audio?.isLive ?? false)
        let onsets: (bass: Float, melody: Float) = audio?.takeOnsets() ?? (bass: 0, melody: 0)
        for i in 0..<FluidBackgroundMotion.bandCount {
            bandScratch[i] = live ? Double(audio?.backgroundLevel(at: i) ?? 0) : 0
        }
        // Paused: the spots settle down instead of snapping off, and the flow holds still.
        motion.advance(delta: delta, levels: bandScratch, bassOnset: live ? Double(onsets.bass) : 0,
                       melodyOnset: live ? Double(onsets.melody) : 0, flowing: running)
        drawFrame()
        updateLink()
    }

    private func drawFrame() {
        guard UIApplication.shared.applicationState != .background else { return }
        guard window != nil, let renderer, let surface, let current,
              bounds.width > 0, bounds.height > 0 else { return }
        let blend = transitionStart.map { min(1, max(0, (CACurrentMediaTime() - $0) / 0.6)) } ?? 1
        let uniforms = ArtworkFlowRenderer.Uniforms(size: SIMD2(Float(bounds.width), Float(bounds.height)),
            time: Float(motion.time), darkness: dark, blend: Float(blend * blend * (3 - 2 * blend)),
            contrast: increasedContrast ? 1 : 0, energy: Float(motion.energy),
            bands: motion.bands.map(Float.init), pulse: Float(motion.pulse),
            melodyPulse: Float(motion.melodyPulse), melody: Float(motion.melody), detail: Float(motion.detail),
            ceilingCap: ceiling795, fullSpots: fullSpotsValue1077)
        let previous = previous
        if surface.isHidden {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            surface.isHidden = false
            CATransaction.commit()
        }
        let frame = ArtworkFlowFrameProducer.Frame(surface: surface, renderer: renderer,
            current: current, previous: previous, uniforms: uniforms)
        needsFrame = !producer.submit { frame.draw() }
        if needsFrame { updateLink() }
        if blend >= 1 { self.previous = nil; transitionStart = nil }
    }
}
