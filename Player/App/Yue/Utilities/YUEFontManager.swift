// 来自「书斋」，合并进「阅」（2026-12-13）
import Foundation
import CoreText
import UIKit

/// 字体条目：name 为 PostScript 名（用于 UIFont(name:)），空字符串代表系统字体
struct YUEFontEntry: Identifiable, Hashable, Sendable {
    var id: String { name }
    var name: String
    var displayName: String
    var isImported: Bool
}

/// 管理用户导入的字体（存放在 Documents/Fonts/，进程级注册）
final class YUEFontManager {
    static let shared = YUEFontManager()
    static let systemFontName = ""

    private(set) var importedFonts: [YUEFontEntry] = []
    private var registered = Set<String>()
    private let lock = NSLock()

    private init() {}

    /// 启动时调用：注册 Fonts/ 下全部 ttf/otf/ttc
    func registerAllImportedFonts() {
        let dir = YUEFileLocations.fonts
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        var result: [YUEFontEntry] = []
        for url in files where Self.isFontFile(url) {
            result.append(contentsOf: register(url))
        }
        lock.lock(); importedFonts = result; lock.unlock()
    }

    /// 导入字体文件：复制到 Fonts/ 并注册，返回其中的字体条目
    @discardableResult
    func importFont(from source: URL) throws -> [YUEFontEntry] {
        guard Self.isFontFile(source) else {
            throw NSError(domain: "FontManager", code: 1, userInfo: [NSLocalizedDescriptionKey: "不支持的字体格式"])
        }
        let dest = YUEFileLocations.fonts.appendingPathComponent(source.lastPathComponent)
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: source, to: dest)
        let entries = register(dest)
        if entries.isEmpty {
            try? FileManager.default.removeItem(at: dest)
            throw NSError(domain: "FontManager", code: 2, userInfo: [NSLocalizedDescriptionKey: "字体文件无法识别"])
        }
        lock.lock()
        importedFonts.removeAll { e in entries.contains { $0.name == e.name } }
        importedFonts.append(contentsOf: entries)
        lock.unlock()
        return entries
    }

    /// 可选字体：系统 + 内置中文字体 + 导入字体
    func availableFonts() -> [YUEFontEntry] {
        var list: [YUEFontEntry] = [YUEFontEntry(name: Self.systemFontName, displayName: "系统字体", isImported: false)]
        let builtins: [(String, String)] = [
            ("PingFangSC-Regular", "苹方"),
            ("STSongti-SC-Regular", "宋体"),
            ("STKaiti-SC-Regular", "楷体"),
            ("STHeitiSC-Light", "黑体")
        ]
        for (ps, display) in builtins where UIFont(name: ps, size: 12) != nil {
            list.append(YUEFontEntry(name: ps, displayName: display, isImported: false))
        }
        lock.lock(); let imported = importedFonts; lock.unlock()
        list.append(contentsOf: imported)
        return list
    }

    /// 取字体；名称为空或不可用时回退系统字体
    func font(named name: String, size: CGFloat) -> UIFont {
        if !name.isEmpty, let f = UIFont(name: name, size: size) { return f }
        return UIFont.systemFont(ofSize: size)
    }

    /// 删除导入的字体文件（需重启后完全失效）
    func removeImportedFont(_ entry: YUEFontEntry) {
        let files = (try? FileManager.default.contentsOfDirectory(at: YUEFileLocations.fonts, includingPropertiesForKeys: nil)) ?? []
        for url in files where Self.postScriptNames(in: url).contains(entry.name) {
            _ = CTFontManagerUnregisterFontsForURL(url as CFURL, .process, nil)
            try? FileManager.default.removeItem(at: url)
        }
        lock.lock(); importedFonts.removeAll { $0.name == entry.name }; lock.unlock()
    }

    static func isFontFile(_ url: URL) -> Bool {
        ["ttf", "otf", "ttc"].contains(url.pathExtension.lowercased())
    }

    private func register(_ url: URL) -> [YUEFontEntry] {
        let names = Self.postScriptNames(in: url)
        guard !names.isEmpty else { return [] }
        lock.lock(); let already = registered.contains(url.path); lock.unlock()
        if !already {
            var error: Unmanaged<CFError>?
            let ok = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
            if !ok, UIFont(name: names[0], size: 12) == nil { return [] }
            lock.lock(); registered.insert(url.path); lock.unlock()
        }
        return names.map { ps in
            let display = UIFont(name: ps, size: 12)?.familyName ?? ps
            return YUEFontEntry(name: ps, displayName: display, isImported: true)
        }
    }

    static func postScriptNames(in url: URL) -> [String] {
        guard let descs = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] else { return [] }
        return descs.compactMap { CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String }
    }
}
