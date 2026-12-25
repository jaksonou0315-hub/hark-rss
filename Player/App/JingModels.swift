import SwiftUI
import UIKit
import AVFoundation

// MARK: - 数据模型

enum JingCategory: String, CaseIterable, Identifiable {
    case rain = "雨声", nature = "自然", animal = "动物", place = "场所", transport = "交通", urban = "城市", things = "物品", calm = "冥想", noise = "噪音"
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
        // v5 新增 70 个
        JingSound(id: "heavy-rain", name: "大雨", symbol: "cloud.heavyrain", category: .rain, tint: Color(jhex: 0x5E7FA8)),
        JingSound(id: "car-rain", name: "雨打车顶", symbol: "car", category: .rain, tint: Color(jhex: 0x7A8CA0)),
        JingSound(id: "leaf-rain", name: "雨打树叶", symbol: "leaf", category: .rain, tint: Color(jhex: 0x7FB08A)),
        JingSound(id: "umbrella", name: "雨打伞", symbol: "umbrella", category: .rain, tint: Color(jhex: 0x8E9FD0)),
        JingSound(id: "window-rain", name: "雨打窗户", symbol: "window.vertical.closed", category: .rain, tint: Color(jhex: 0x9AB4CC)),
        JingSound(id: "breeze", name: "微风", symbol: "wind", category: .nature, tint: Color(jhex: 0xB8CCB0)),
        JingSound(id: "gale", name: "呼啸狂风", symbol: "tornado", category: .nature, tint: Color(jhex: 0x8A97A8)),
        JingSound(id: "droplets", name: "水滴", symbol: "drop", category: .nature, tint: Color(jhex: 0x7DC4D8)),
        JingSound(id: "waterfall", name: "瀑布", symbol: "water.waves", category: .nature, tint: Color(jhex: 0x6AAFC9)),
        JingSound(id: "jungle", name: "热带丛林", symbol: "leaf.circle", category: .nature, tint: Color(jhex: 0x5FA36A)),
        JingSound(id: "snow", name: "踩雪", symbol: "snowflake", category: .nature, tint: Color(jhex: 0xDCE6F0)),
        JingSound(id: "gravel", name: "踩碎石", symbol: "shoeprints.fill", category: .nature, tint: Color(jhex: 0xA8A090)),
        JingSound(id: "leaves", name: "踩落叶", symbol: "leaf.fill", category: .nature, tint: Color(jhex: 0xD08A4E)),
        JingSound(id: "owl", name: "猫头鹰", symbol: "moon.stars", category: .animal, tint: Color(jhex: 0xB0A07A)),
        JingSound(id: "frog", name: "青蛙", symbol: "drop.circle", category: .animal, tint: Color(jhex: 0x7FBF6A)),
        JingSound(id: "whale", name: "鲸鱼", symbol: "fish", category: .animal, tint: Color(jhex: 0x4F7FB8)),
        JingSound(id: "woodpecker", name: "啄木鸟", symbol: "tree", category: .animal, tint: Color(jhex: 0xB07A5A)),
        JingSound(id: "beehive", name: "蜜蜂", symbol: "hexagon", category: .animal, tint: Color(jhex: 0xE8B840)),
        JingSound(id: "crows", name: "乌鸦", symbol: "bird", category: .animal, tint: Color(jhex: 0x7A7F8A)),
        JingSound(id: "wolf", name: "狼嚎", symbol: "moon", category: .animal, tint: Color(jhex: 0x9AA0B8)),
        JingSound(id: "horse", name: "马蹄", symbol: "hare", category: .animal, tint: Color(jhex: 0xB08A6A)),
        JingSound(id: "sheep", name: "羊", symbol: "cloud", category: .animal, tint: Color(jhex: 0xE0DCCF)),
        JingSound(id: "cows", name: "牛", symbol: "sun.max", category: .animal, tint: Color(jhex: 0xC8B07A)),
        JingSound(id: "chickens", name: "鸡", symbol: "sunrise", category: .animal, tint: Color(jhex: 0xE8A060)),
        JingSound(id: "dog", name: "狗叫", symbol: "pawprint", category: .animal, tint: Color(jhex: 0xC09A70)),
        JingSound(id: "library", name: "图书馆", symbol: "books.vertical", category: .place, tint: Color(jhex: 0xB8A37A)),
        JingSound(id: "office", name: "办公室", symbol: "desktopcomputer", category: .place, tint: Color(jhex: 0x9AA8B8)),
        JingSound(id: "temple", name: "寺庙", symbol: "building.columns", category: .place, tint: Color(jhex: 0xD0A060)),
        JingSound(id: "church", name: "教堂", symbol: "building", category: .place, tint: Color(jhex: 0xB8A0D0)),
        JingSound(id: "village", name: "夜晚村庄", symbol: "house", category: .place, tint: Color(jhex: 0xD8B870)),
        JingSound(id: "underwater", name: "水下", symbol: "water.waves.and.arrow.down", category: .place, tint: Color(jhex: 0x3F8FB0)),
        JingSound(id: "restaurant", name: "餐厅", symbol: "fork.knife", category: .place, tint: Color(jhex: 0xD0906A)),
        JingSound(id: "bar", name: "热闹酒吧", symbol: "wineglass", category: .place, tint: Color(jhex: 0xC0707A)),
        JingSound(id: "supermarket", name: "超市", symbol: "cart", category: .place, tint: Color(jhex: 0x8AB89A)),
        JingSound(id: "laundry", name: "洗衣房", symbol: "washer", category: .place, tint: Color(jhex: 0x9AC0D0)),
        JingSound(id: "lab", name: "实验室", symbol: "flask", category: .place, tint: Color(jhex: 0x8AD0C0)),
        JingSound(id: "airport", name: "机场", symbol: "airplane.departure", category: .place, tint: Color(jhex: 0xA0B0C8)),
        JingSound(id: "subway", name: "地铁站", symbol: "tram", category: .place, tint: Color(jhex: 0xA8A8B8)),
        JingSound(id: "carousel", name: "旋转木马", symbol: "sparkles", category: .place, tint: Color(jhex: 0xE0A8C8)),
        JingSound(id: "construction", name: "工地", symbol: "hammer", category: .place, tint: Color(jhex: 0xD8A848)),
        JingSound(id: "clock", name: "老时钟", symbol: "clock", category: .things, tint: Color(jhex: 0xC8A878)),
        JingSound(id: "chimes", name: "风铃", symbol: "bell", category: .things, tint: Color(jhex: 0xC8D8E0)),
        JingSound(id: "keyboard", name: "键盘", symbol: "keyboard", category: .things, tint: Color(jhex: 0xA8B0C0)),
        JingSound(id: "typewriter", name: "打字机", symbol: "doc.text", category: .things, tint: Color(jhex: 0xB8A890)),
        JingSound(id: "paper", name: "翻书页", symbol: "book", category: .things, tint: Color(jhex: 0xE0D8C0)),
        JingSound(id: "vinyl", name: "黑胶唱片", symbol: "opticaldisc", category: .things, tint: Color(jhex: 0xC07A7A)),
        JingSound(id: "kettle", name: "烧水", symbol: "cup.and.saucer", category: .things, tint: Color(jhex: 0xD0B090)),
        JingSound(id: "bubbles", name: "气泡", symbol: "bubbles.and.sparkles", category: .things, tint: Color(jhex: 0x8AD0E0)),
        JingSound(id: "dryer", name: "烘干机", symbol: "dryer", category: .things, tint: Color(jhex: 0xB0B8C8)),
        JingSound(id: "washer", name: "洗衣机", symbol: "washer", category: .things, tint: Color(jhex: 0x90B8D8)),
        JingSound(id: "wipers", name: "雨刮", symbol: "car.rear", category: .things, tint: Color(jhex: 0x8A9AB0)),
        JingSound(id: "radio", name: "收音机调频", symbol: "radio", category: .things, tint: Color(jhex: 0xC8A0A0)),
        JingSound(id: "projector", name: "幻灯机", symbol: "video", category: .things, tint: Color(jhex: 0xD8C890)),
        JingSound(id: "morse", name: "摩斯电码", symbol: "dot.radiowaves.right", category: .things, tint: Color(jhex: 0xA0C8A0)),
        JingSound(id: "airplane", name: "飞机机舱", symbol: "airplane", category: .transport, tint: Color(jhex: 0xA8B8D0)),
        JingSound(id: "rowing", name: "划船", symbol: "oar.2.crossed", category: .transport, tint: Color(jhex: 0x7AB0B8)),
        JingSound(id: "sailboat", name: "帆船", symbol: "sailboat", category: .transport, tint: Color(jhex: 0x8AC0D8)),
        JingSound(id: "submarine", name: "潜水艇", symbol: "water.waves", category: .transport, tint: Color(jhex: 0x4A7A98)),
        JingSound(id: "train-pass", name: "火车经过", symbol: "train.side.front.car", category: .transport, tint: Color(jhex: 0xA09888)),
        JingSound(id: "street", name: "繁忙街道", symbol: "building.2", category: .urban, tint: Color(jhex: 0xB0A898)),
        JingSound(id: "highway", name: "公路", symbol: "road.lanes", category: .urban, tint: Color(jhex: 0x9098A8)),
        JingSound(id: "road", name: "路边", symbol: "car.side", category: .urban, tint: Color(jhex: 0xA0A8B0)),
        JingSound(id: "traffic", name: "车流", symbol: "car.2", category: .urban, tint: Color(jhex: 0xC0A080)),
        JingSound(id: "crowd", name: "人群", symbol: "person.3", category: .urban, tint: Color(jhex: 0xB8A0A0)),
        JingSound(id: "fireworks", name: "烟花", symbol: "sparkle", category: .urban, tint: Color(jhex: 0xE890B0)),
        JingSound(id: "alpha", name: "α 放松", symbol: "waveform.path", category: .calm, tint: Color(jhex: 0x9BC4A8)),
        JingSound(id: "theta", name: "θ 冥想", symbol: "waveform.path", category: .calm, tint: Color(jhex: 0xA89BD0)),
        JingSound(id: "delta", name: "δ 深睡", symbol: "waveform.path", category: .calm, tint: Color(jhex: 0x7A8AC8)),
        JingSound(id: "beta", name: "β 专注", symbol: "waveform.path", category: .calm, tint: Color(jhex: 0xD0B07A)),
        JingSound(id: "gamma", name: "γ 清醒", symbol: "waveform.path", category: .calm, tint: Color(jhex: 0xD08A9A)),
        JingSound(id: "white-noise", name: "白噪音",   symbol: "waveform",             category: .noise,  tint: Color(jhex: 0xD9D9D9)),
        JingSound(id: "pink-noise",  name: "粉噪音",   symbol: "waveform.path",        category: .noise,  tint: Color(jhex: 0xE3A6B8)),
        JingSound(id: "brown-noise", name: "棕噪音",   symbol: "waveform.path.ecg",    category: .noise,  tint: Color(jhex: 0xA67C5B)),
        JingSound(id: "fan",         name: "风扇",     symbol: "fan",                  category: .noise,  tint: Color(jhex: 0xA9B4C2)),
    ]
}

// MARK: - 混音器
// 音频：Sounds/ 里 14 个 m4a，文件名 = JingSound.id，已做响度统一（约 -20 LUFS）和首尾交叉淡化，循环无缝。
// v2 优化：淡入淡出、按结束时间计时（不漂移）、来电/拔耳机自动暂停、锁屏控制、记住上次的声音与设置。

/// 851 睡眠记录：一次真实播放会话（开始时间 + 时长 + 声音组合），存 UserDefaults
struct JingSleepRecord851: Identifiable, Codable {
    var id = UUID()
    var start: Date
    var seconds: Double
    var title: String
}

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
    /// 851 后台播放开关（我的页）：关 = 切到后台自动暂停；开 = 后台继续（音频后台模式）
    @Published var backgroundPlay851: Bool = UserDefaults.standard.object(forKey: "jing.backgroundPlay") as? Bool ?? true {
        didSet { UserDefaults.standard.set(backgroundPlay851, forKey: "jing.backgroundPlay") }
    }
    /// 851 真实睡眠记录（新在前，最多留 60 条）
    @Published private(set) var sleepRecords851: [JingSleepRecord851] = {
        guard let d = UserDefaults.standard.data(forKey: "jing.sleepRecords"),
              let a = try? JSONDecoder().decode([JingSleepRecord851].self, from: d) else { return [] }
        return a
    }()
    private var sessionStart851: Date?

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
            // 1.23.247 按需下载：没下过的先下载，下好再打开
            guard JingDownloads.isReady(s.id) else {
                JingDownloads.shared.fetch(s.id) { [weak self] ok in
                    guard ok, let self, !self.isOn(s) else { return }
                    self.toggle(s)
                }
                return
            }
            volumes[s.id] = 0.6
            let p = makePlayer(s.id)
            if isPlaying, let p {
                p.volume = 0; p.play()
                p.setVolume(target(s.id), fadeDuration: 1.2)
            } else {
                play()
            }
        }
        persist()
    }

    func setVolume(_ s: JingSound, _ v: Double) {
        guard isOn(s) else { return }
        volumes[s.id] = min(1, max(0, v))
        players[s.id]?.volume = target(s.id)
        // 1.23.380 拖动中不逐帧写盘，松手时 persistVolumes()
    }

    func persistVolumes() { persist() }

    /// 一次性换成一组声音（载入保存的混音用），不会逐个触发播放
    func setLevels(_ levels: [String: Double]) {
        // 1.23.247 混音里有没下载的声音：先下载，全部下好再载入
        let missing = levels.keys.filter { !JingDownloads.isReady($0) }
        if !missing.isEmpty {
            var left = missing.count
            for id in missing {
                JingDownloads.shared.fetch(id) { [weak self] _ in
                    left -= 1
                    if left == 0 { self?.setLevels(levels.filter { JingDownloads.isReady($0.key) }) }
                }
            }
            return
        }
        for (id, p) in players where levels[id] == nil { fadeAndStop(p); players[id] = nil }
        volumes = levels
        for id in levels.keys where players[id] == nil {
            if let p = makePlayer(id), isPlaying { p.volume = 0; p.play(); p.setVolume(target(id), fadeDuration: 1.2) }
        }
        players.forEach { id, p in if isPlaying { p.setVolume(target(id), fadeDuration: 0.4) } }
        persist()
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
        if sessionStart851 == nil { sessionStart851 = Date() }   // 851 记一次真实播放会话
        startTicker()
    }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        recordSession851()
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
    }

    func togglePlay() { isPlaying ? pause() : play() }

    func setTimer(_ minutes: Int?) {
        timerMinutes = minutes
        remaining = TimeInterval((minutes ?? 0) * 60)
        endDate = (isPlaying && minutes != nil) ? Date().addingTimeInterval(remaining) : nil
        updateMaster(); applyVolumes()
        persist()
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


    var remainingText: String {
        guard timerMinutes != nil else { return "未定时" }
        let r = Int(max(remaining, 0).rounded(.up))
        return r >= 3600 ? String(format: "%d:%02d:%02d", r / 3600, r % 3600 / 60, r % 60)
                         : String(format: "%02d:%02d", r / 60, r % 60)
    }

    // MARK: 文件

    private func makePlayer(_ id: String) -> AVAudioPlayer? {
        if let p = players[id] { return p }
        // 1.23.247 打包的或已按需下载的
        let url = JingDownloads.local(id)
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

    /// 851 会话结束落一条睡眠记录（不足 1 分钟的试听不记，免得刷屏）
    private func recordSession851() {
        guard let start = sessionStart851 else { return }
        sessionStart851 = nil
        let secs = Date().timeIntervalSince(start)
        guard secs >= 60 else { return }
        sleepRecords851.insert(JingSleepRecord851(start: start, seconds: secs, title: title), at: 0)
        if sleepRecords851.count > 60 { sleepRecords851 = Array(sleepRecords851.prefix(60)) }
        if let d = try? JSONEncoder().encode(sleepRecords851) {
            UserDefaults.standard.set(d, forKey: "jing.sleepRecords")
        }
    }

    private func observeSession() {
        // 851 后台播放关：切后台真暂停（开则靠音频后台模式继续，不动）
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            guard let self, !self.backgroundPlay851, self.isPlaying else { return }
            self.pause()
        }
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

    // 851 锁屏/控制中心归音乐播放器管，环境音不抢：原空 updateNowPlaying 与 JingLive 空实现及全部调用已删，不留摆设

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
        volumes = saved.filter { id, _ in JingSound.all.contains { $0.id == id } && JingDownloads.isReady(id) }
        volumes.keys.forEach { _ = makePlayer($0) }
        if let savedTimer {
            timerMinutes = savedTimer == 0 ? nil : savedTimer
            remaining = TimeInterval(savedTimer * 60)
        }
        if let savedFade { fadeOut = savedFade }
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

func jingTimerLabel(_ m: Int?) -> String {
    guard let m else { return "不限" }
    return m < 60 ? "\(m) 分钟" : "\(m / 60) 小时"
}

