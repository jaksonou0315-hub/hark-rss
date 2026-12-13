import Foundation
import AVFoundation
import UserNotifications

// MARK: - 鸟鸣唤醒闹钟（v4）
// 原理：iOS 不允许普通 App 在后台随时出声，但「正在播放音频」的 App 可以一直活着。
// 所以睡眠定时结束后，如果开了闹钟，就循环播放一段静音保活；到点后播晨间鸟鸣，
// 音量 90 秒内从 0 慢慢升到 80%，不吓人。同时排一条本地通知兜底（App 被杀掉也能响一声）。
// 需要：Background Modes → Audio（v1 已开）。首次开启会请求通知权限。

final class JingAlarm: ObservableObject {
    static let shared = JingAlarm()
    @Published var enabled: Bool { didSet { save(); reschedule() } }
    @Published var hour: Int { didSet { save(); reschedule() } }
    @Published var minute: Int { didSet { save(); reschedule() } }
    @Published private(set) var ringing = false

    private var keepAlive: AVAudioPlayer?
    private var birds: AVAudioPlayer?
    private var timer: Timer?
    private let store = UserDefaults.standard

    init() {
        enabled = store.bool(forKey: "jing.alarm.on")
        hour = store.object(forKey: "jing.alarm.h") as? Int ?? 7
        minute = store.object(forKey: "jing.alarm.m") as? Int ?? 0
    }

    var label: String { String(format: "%02d:%02d", hour, minute) }

    /// 下一次响铃时间（今天已过就是明天）
    var nextFire: Date {
        let cal = Calendar.current
        let today = cal.date(bySettingHour: hour, minute: minute, second: 0, of: .now) ?? .now
        return today > .now ? today : cal.date(byAdding: .day, value: 1, to: today) ?? today
    }

    /// 距离响铃还有多久，给入睡模式显示「7 小时 20 分后叫你」
    var untilText: String {
        let m = Int(nextFire.timeIntervalSinceNow / 60)
        return m >= 60 ? "\(m / 60) 小时 \(m % 60) 分后" : "\(m) 分钟后"
    }

    /// 绑定到 JingMixer：开始播放时就开始盯时间，定时结束后接管保活
    func attach(to mixer: JingMixer) {
        mixer.onTimerFinished = { [weak self] in self?.startKeepAlive() }
        reschedule()
    }

    private func reschedule() {
        timer?.invalidate(); timer = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["jing.alarm"])
        JingLive.shared.alarmText = enabled ? "\(label) 鸟鸣唤醒" : nil
        guard enabled else { stopKeepAlive(); return }

        let t = Timer(fire: nextFire, interval: 0, repeats: false) { [weak self] _ in self?.fire() }
        RunLoop.main.add(t, forMode: .common)
        timer = t

        // 兜底通知
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        let c = UNMutableNotificationContent()
        c.title = "早上好"
        c.body = "该起床了，今天也慢慢来。"
        c.sound = .default
        let comps = Calendar.current.dateComponents([.hour, .minute], from: nextFire)
        center.add(UNNotificationRequest(identifier: "jing.alarm", content: c,
                                         trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
    }

    private func startKeepAlive() {
        guard enabled, keepAlive == nil,
              let url = Bundle.main.url(forResource: "silence", withExtension: "m4a"),
              let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.numberOfLoops = -1; p.volume = 0; p.play()
        keepAlive = p
    }

    private func stopKeepAlive() { keepAlive?.stop(); keepAlive = nil }

    private func fire() {
        guard enabled, let url = Bundle.main.url(forResource: "birds", withExtension: "m4a"),
              let p = try? AVAudioPlayer(contentsOf: url) else { return }
        let jsess = AVAudioSession.sharedInstance()
        if jsess.category != .playback { try? jsess.setCategory(.playback, mode: .default, policy: .longFormAudio) }
        try? jsess.setActive(true)
        p.numberOfLoops = -1; p.volume = 0; p.play()
        p.setVolume(0.8, fadeDuration: 90)      // 90 秒慢慢变大
        birds = p
        stopKeepAlive()
        ringing = true
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["jing.alarm"])
    }

    /// 「我醒了」
    func dismiss() {
        birds?.setVolume(0, fadeDuration: 1.5)
        let b = birds
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { b?.stop() }
        birds = nil
        ringing = false
        reschedule()          // 排好明天的
    }

    /// 「再睡 9 分钟」
    func snooze() {
        birds?.stop(); birds = nil
        ringing = false
        startKeepAlive()
        let t = Timer(fire: Date().addingTimeInterval(9 * 60), interval: 0, repeats: false) { [weak self] _ in self?.fire() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func save() {
        store.set(enabled, forKey: "jing.alarm.on")
        store.set(hour, forKey: "jing.alarm.h")
        store.set(minute, forKey: "jing.alarm.m")
    }
}
