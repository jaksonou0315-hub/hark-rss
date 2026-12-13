import Foundation

// 1.23.251 电子书改用「阅」原版（Player/App/Yue/）后，旧阅读器 / 声音广场的文件已删除。
// 这里只留旧朗读引擎（ReadingSpeech / EdgeTTS / Kokoro 模型管理，PlaybackFocus、设置页还在用）需要的两样：
// 按书声音偏好 ReadVoicePref（原样从 ReadingVoicePlaza.swift 搬来）和 自定义字体序号起点 ReadEbookStyle.fonts。

enum ReadEbookStyle {
    static let fonts: [(String, String)] = [
        ("系统", "-apple-system, 'PingFang SC', sans-serif"),
        ("宋体", "'Songti SC', 'STSong', serif"),
        ("楷体", "'Kaiti SC', 'STKaiti', serif"),
        ("黑体", "'Heiti SC', 'PingFang SC', sans-serif"),
    ]
}

enum ReadVoicePref {
    /// 当前打开的书（阅读器打开时设置，关掉时清空）
    static var bookId: String?
    static func key(_ book: String) -> String { "reading.bookVoice." + book }
    /// 本书专用声音
    static var override: String? { bookId.flatMap { UserDefaults.standard.string(forKey: key($0)) } }

    static var defaultId: String {
        let d = UserDefaults.standard
        switch d.integer(forKey: "reading.ttsEngine") {
        case 2: return "e:" + (d.string(forKey: "reading.edgeVoice").flatMap { v in EdgeVoices.all.contains { $0.id == v } ? v : nil } ?? EdgeVoices.all[0].id)
        case 1: return "k:\(d.object(forKey: "reading.kokoroVoice") as? Int ?? KokoroVoices.defaultVoice)"
        default: return "s"
        }
    }
    static var currentId: String { override ?? defaultId }

    static func setDefault(_ vid: String) {
        let d = UserDefaults.standard
        if vid.hasPrefix("e:") { d.set(String(vid.dropFirst(2)), forKey: "reading.edgeVoice"); d.set(2, forKey: "reading.ttsEngine") }
        else if vid.hasPrefix("k:"), let sid = Int(vid.dropFirst(2)) { d.set(sid, forKey: "reading.kokoroVoice"); d.set(1, forKey: "reading.ttsEngine") }
        else { d.set(0, forKey: "reading.ttsEngine") }
    }
    static func setBook(_ book: String, _ vid: String?) {
        UserDefaults.standard.set(vid, forKey: key(book))
    }
    /// 点行选用：本书有专用声音就改专用，否则改默认
    static func choose(_ vid: String) {
        if let b = bookId, override != nil { setBook(b, vid) } else { setDefault(vid) }
        touchRecent(vid)
    }

    static var favorites: [String] {
        get { UserDefaults.standard.stringArray(forKey: "reading.voiceFav") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "reading.voiceFav") }
    }
    static var recent: [String] {
        get { UserDefaults.standard.stringArray(forKey: "reading.voiceRecent") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "reading.voiceRecent") }
    }
    static func touchRecent(_ vid: String) {
        var r = recent.filter { $0 != vid }
        r.insert(vid, at: 0)
        recent = Array(r.prefix(20))
    }
}

