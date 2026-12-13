import SwiftUI
import AVFoundation
import MediaPlayer

// MARK: - 数据模型

enum JingCategory: String, CaseIterable, Identifiable {
    case rain = "雨声", nature = "自然", animal = "动物", place = "场所", calm = "冥想", noise = "噪音"
    var id: String { rawValue }
}

struct JingSound: Identifiable, Hashable {
    let id: String          // 同时作为音频文件名（不含扩展名），如 rain.mp3
    let name: String
    let symbol: String      // SF Symbols
    let category: JingCategory
    let tint: Color
}

extension JingSound {
    static let all: [JingSound] = [
        JingSound(id: "rain",        name: "小雨",     symbol: "cloud.drizzle",        category: .rain,   tint: Color(jhex: 0x7FA7C9)),
        JingSound(id: "thunder",     name: "雷雨",     symbol: "cloud.bolt.rain",      category: .rain,   tint: Color(jhex: 0x6C7BA8)),
        JingSound(id: "tent",        name: "雨打帐篷", symbol: "tent",                 category: .rain,   tint: Color(jhex: 0x8FA88A)),
        JingSound(id: "waves",       name: "海浪",     symbol: "water.waves",          category: .nature, tint: Color(jhex: 0x5FB3B3)),
        JingSound(id: "stream",      name: "溪流",     symbol: "drop",                 category: .nature, tint: Color(jhex: 0x6FC2D0)),
        JingSound(id: "fire",        name: "篝火",     symbol: "flame",                category: .nature, tint: Color(jhex: 0xE8875B)),
        JingSound(id: "wind",        name: "森林风",   symbol: "wind",                 category: .nature, tint: Color(jhex: 0x8DB580)),
        JingSound(id: "crickets",    name: "夏夜虫鸣", symbol: "moon.stars",           category: .animal, tint: Color(jhex: 0x9C8FD0)),
        JingSound(id: "birds",       name: "晨间鸟鸣", symbol: "bird",                 category: .animal, tint: Color(jhex: 0xE5C25A)),
        JingSound(id: "seagulls",    name: "海鸥",     symbol: "bird.fill",            category: .animal, tint: Color(jhex: 0x9FC6D8)),
        JingSound(id: "cat",         name: "猫咪呼噜", symbol: "cat",                  category: .animal, tint: Color(jhex: 0xE0A878)),
        JingSound(id: "cafe",        name: "咖啡馆",   symbol: "cup.and.saucer",       category: .place,  tint: Color(jhex: 0xB98B65)),
        JingSound(id: "train",       name: "火车车厢", symbol: "tram",                 category: .place,  tint: Color(jhex: 0x8F9BA8)),
        JingSound(id: "bowl",        name: "颂钵",     symbol: "circle.circle",        category: .calm,   tint: Color(jhex: 0xD9B46A)),
        JingSound(id: "white-noise", name: "白噪音",   symbol: "waveform",             category: .noise,  tint: Color(jhex: 0xD9D9D9)),
        JingSound(id: "pink-noise",  name: "粉噪音",   symbol: "waveform.path",        category: .noise,  tint: Color(jhex: 0xE3A6B8)),
        JingSound(id: "brown-noise", name: "棕噪音",   symbol: "waveform.path.ecg",    category: .noise,  tint: Color(jhex: 0xA67C5B)),
        JingSound(id: "fan",         name: "风扇",     symbol: "fan",                  category: .noise,  tint: Color(jhex: 0xA9B4C2)),
    ]
}

// MARK: - 混音器
// 音频：Sounds/ 里 14 个 m4a，文件名 = JingSound.id，已做响度统一（约 -20 LUFS）和首尾交叉淡化，循环无缝。
// v2 优化：淡入淡出、按结束时间计时（不漂移）、来电/拔耳机自动暂停、锁屏控制、记住上次的声音与设置。

final class JingMixer: ObservableObject {
    /// 1.23.245 环境音单独通道：自己的播放器，不经过 MusicPlayer，可以和音乐同时放
    static let shared = JingMixer()
    @Published private(set) var volumes: [String: Double] = [:]   // id -> 0...1
    @Published private(set) var isPlaying = false
    @Published private(set) var timerMinutes: Int? = 30
    @Published private(set) var remaining: TimeInterval = 30 * 60
    @Published var fadeOut = true { didSet { persist() } }
    /// 入睡模式：每个声音音量缓慢起伏 ±12%，像真实环境一样不单调
    @Published var drift = false

    /// 定时结束时回调（闹钟用来接管后台保活）
    var onTimerFinished: (() -> Void)?
    private var driftClock: Double = 0

    private var players: [String: AVAudioPlayer] = [:]
    private var ticker: Timer?
    private var endDate: Date?
    private var master: Float = 1            // 定时渐弱系数 0...1
    private var pauseToken = 0               // 防止「淡出后暂停」与再次播放打架
    private var resumeAfterInterruption = false
    private let store = UserDefaults.standard

    init() {
        restore()
        observeSession()
    }

    var active: [JingSound] { JingSound.all.filter { volumes[$0.id] != nil } }
    func isOn(_ s: JingSound) -> Bool { volumes[s.id] != nil }
    func volume(_ s: JingSound) -> Double { volumes[s.id] ?? 0 }

    var title: String {
        switch active.count {
        case 0: return "未选择声音"
        case 1, 2: return active.map(\.name).joined(separator: " + ")
        default: return "\(active[0].name) 等 \(active.count) 个声音"
        }
    }

    // MARK: 声音开关与音量

    func toggle(_ s: JingSound) {
        if isOn(s) {
            volumes[s.id] = nil
            if let p = players.removeValue(forKey: s.id) { fadeAndStop(p) }
            if active.isEmpty { pause() }
        } else {
            volumes[s.id] = 0.6
            let p = makePlayer(s.id)
            if isPlaying, let p {
                p.volume = 0; p.play()
                p.setVolume(target(s.id), fadeDuration: 1.2)
            } else {
                play()
            }
        }
        persist(); updateNowPlaying()
        JingLive.shared.sync(self)
    }

    func setVolume(_ s: JingSound, _ v: Double) {
        guard isOn(s) else { return }
        volumes[s.id] = min(1, max(0, v))
        players[s.id]?.volume = target(s.id)
        persist()
    }

    /// 一次性换成一组声音（载入保存的混音用），不会逐个触发播放
    func setLevels(_ levels: [String: Double]) {
        for (id, p) in players where levels[id] == nil { fadeAndStop(p); players[id] = nil }
        volumes = levels
        for id in levels.keys where players[id] == nil {
            if let p = makePlayer(id), isPlaying { p.volume = 0; p.play(); p.setVolume(target(id), fadeDuration: 1.2) }
        }
        players.forEach { id, p in if isPlaying { p.setVolume(target(id), fadeDuration: 0.4) } }
        persist(); updateNowPlaying()
    }

    // MARK: 播放控制

    func play() {
        guard !active.isEmpty else { return }
        let jsess = AVAudioSession.sharedInstance()
        if jsess.category != .playback { try? jsess.setCategory(.playback, mode: .default, policy: .longFormAudio) }
        try? jsess.setActive(true)
        pauseToken += 1
        if remaining <= 0 { remaining = TimeInterval((timerMinutes ?? 0) * 60) }
        if timerMinutes != nil { endDate = Date().addingTimeInterval(remaining) }
        updateMaster()
        for (id, p) in players {
            if !p.isPlaying { p.volume = 0; p.play() }
            p.setVolume(target(id), fadeDuration: 1.5)       // 柔和淡入
        }
        isPlaying = true
        startTicker()
        updateNowPlaying()
        JingLive.shared.sync(self)
    }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        ticker?.invalidate(); ticker = nil
        if timerMinutes != nil, let endDate { remaining = max(0, endDate.timeIntervalSinceNow) }
        endDate = nil
        pauseToken += 1
        let token = pauseToken
        players.values.forEach { $0.setVolume(0, fadeDuration: 0.6) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
            guard let self, self.pauseToken == token else { return }
            self.players.values.forEach { $0.pause() }
        }
        updateNowPlaying()
        JingLive.shared.sync(self)
    }

    func togglePlay() { isPlaying ? pause() : play() }

    func setTimer(_ minutes: Int?) {
        timerMinutes = minutes
        remaining = TimeInterval((minutes ?? 0) * 60)
        endDate = (isPlaying && minutes != nil) ? Date().addingTimeInterval(remaining) : nil
        updateMaster(); applyVolumes()
        persist()
        JingLive.shared.sync(self)
    }

    // MARK: 计时（按结束时间算，后台/卡顿都不会漂移）

    private func startTicker() {
        ticker?.invalidate()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)       // 滚动列表时也不停
        ticker = t
    }

    private func tick() {
        guard isPlaying else { return }
        driftClock += 0.5
        if timerMinutes != nil, let endDate {
            remaining = max(0, endDate.timeIntervalSinceNow)
            updateMaster()
        }
        applyVolumes()
        if timerMinutes != nil, endDate != nil, remaining <= 0 {
            pause()
            remaining = TimeInterval((timerMinutes ?? 0) * 60)   // 下次播放重新计时
            master = 1
            onTimerFinished?()
        }
    }

    /// 结束前 60 秒线性渐弱
    private func updateMaster() {
        master = (fadeOut && timerMinutes != nil && remaining < 60) ? Float(max(remaining, 0) / 60) : 1
    }

    private func target(_ id: String) -> Float {
        var v = (volumes[id] ?? 0) * Double(master)
        if drift {
            // 每个声音用不同的慢周期（40~90 秒）起伏，叠在一起就不会有机械感
            let seed = Double(id.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 997 }) / 997
            let period = 40 + 50 * seed
            v *= 1 + 0.12 * sin(driftClock / period * 2 * .pi + seed * 6.28)
        }
        return Float(min(1, max(0, v)))
    }
    private func applyVolumes() { players.forEach { id, p in p.volume = target(id) } }

    /// 定时停止的时刻（给锁屏 / 灵动岛倒计时用）
    var stopDate: Date? { isPlaying ? endDate : nil }

    var remainingText: String {
        guard timerMinutes != nil else { return "未定时" }
        let r = Int(max(remaining, 0).rounded(.up))
        return r >= 3600 ? String(format: "%d:%02d:%02d", r / 3600, r % 3600 / 60, r % 60)
                         : String(format: "%02d:%02d", r / 60, r % 60)
    }

    // MARK: 文件

    private func makePlayer(_ id: String) -> AVAudioPlayer? {
        if let p = players[id] { return p }
        let url = ["m4a", "mp3", "wav", "caf"].lazy.compactMap {
            Bundle.main.url(forResource: id, withExtension: $0)
                ?? Bundle.main.url(forResource: id, withExtension: $0, subdirectory: "Sounds")
        }.first
        guard let url, let p = try? AVAudioPlayer(contentsOf: url) else { return nil }
        p.numberOfLoops = -1; p.volume = 0; p.prepareToPlay()
        players[id] = p
        return p
    }

    private func fadeAndStop(_ p: AVAudioPlayer) {
        p.setVolume(0, fadeDuration: 0.5)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { p.stop() }
    }

    // MARK: 来电 / 拔耳机

    private func observeSession() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .began {
                self.resumeAfterInterruption = self.isPlaying
                self.pause()
            } else if let o = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
                      AVAudioSession.InterruptionOptions(rawValue: o).contains(.shouldResume),
                      self.resumeAfterInterruption {
                self.play()
            }
        }
        nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            guard let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            self?.pause()        // 拔掉耳机不外放
        }
    }

    // MARK: 锁屏 / 控制中心

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in self?.play(); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.togglePlay(); return .success }
    }

    /// 锁屏 / 控制中心归音乐播放器管，环境音不抢
    private func updateNowPlaying() {}
    private func updateNowPlayingUnused() {
        guard !active.isEmpty else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "静",
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
    }

    // MARK: 记住上次

    private func persist() {
        store.set(volumes, forKey: "jing.levels")
        store.set(fadeOut, forKey: "jing.fadeOut")
        store.set(timerMinutes ?? 0, forKey: "jing.timer")
    }

    private func restore() {
        // 先把存档全部读出来，再赋值（fadeOut 的 didSet 会写回存档）
        let saved = store.dictionary(forKey: "jing.levels") as? [String: Double] ?? [:]
        let savedFade = store.object(forKey: "jing.fadeOut") as? Bool
        let savedTimer = store.object(forKey: "jing.timer") as? Int
        volumes = saved.filter { id, _ in JingSound.all.contains { $0.id == id } }
        volumes.keys.forEach { _ = makePlayer($0) }
        if let savedTimer {
            timerMinutes = savedTimer == 0 ? nil : savedTimer
            remaining = TimeInterval(savedTimer * 60)
        }
        if let savedFade { fadeOut = savedFade }
        updateNowPlaying()
    }
}

// MARK: - 小工具

extension Color {
    init(jhex hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}

let jingTimerOptions: [Int?] = [15, 30, 45, 60, 120, nil]
func jingTimerLabel(_ m: Int?) -> String {
    guard let m else { return "不限" }
    return m < 60 ? "\(m) 分钟" : "\(m / 60) 小时"
}

/// 灵动岛暂不做（需要 Widget 扩展），先留空
final class JingLive {
    static let shared = JingLive()
    var alarmText: String?
    func sync(_ m: JingMixer) {}
}
