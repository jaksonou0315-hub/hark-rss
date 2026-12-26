// 890 FolderSync 包落地（类名加 FSync*890 前缀防碰撞）
// 895 全修 A：Keychain 读/写失败不崩、不用每次启动换新 ID——降级到
// UserDefaults 持久 ID 并明说；ID 做长度/字符集校验（防路径穿越与空 ID）。
import Foundation
import Security

/// 本机设备 ID：存 Keychain，卸载重装后仍不变（同一签名/访问组内）。
/// Keychain 不可用时降级 UserDefaults 持久保存（重装会换 ID，旧目录残留
/// 由引擎旧文件检测提示清理），绝不每次启动生成新 ID。
enum FSyncDeviceIdentity890 {
    private static let service = "FolderSync"
    private static let account = "deviceID"
    private static let fallbackKey = "fsync890.deviceID.fallback"

    /// 桥接初始化用：永不抛错。warning 非 nil 时设置页明说降级原因。
    static func currentWithFallback890() -> (id: String, warning: String?) {
        do {
            return (try current(), nil)
        } catch {
            if let saved = UserDefaults.standard.string(forKey: fallbackKey),
               isValid890(saved) {
                return (saved, "设备 ID 无法存入钥匙串，已改存本机（重装后同步目录会换新）")
            }
            let id = UUID().uuidString
            UserDefaults.standard.set(id, forKey: fallbackKey)
            return (id, "设备 ID 无法存入钥匙串，已改存本机（重装后同步目录会换新）")
        }
    }

    static func current() throws -> String {
        if let existing = try read(), isValid890(existing) { return existing }
        // 已存 ID 损坏/非法（空、超长、含路径字符）：换新并覆盖
        let id = UUID().uuidString
        try save(id)
        return id
    }

    /// 设备 ID 会拼进 Devices/<ID> 路径：只允许字母数字与 -_，长度 1...128，
    /// 且不能是 . 或 ..（路径穿越）
    static func isValid890(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 128, id != ".", id != ".." else { return false }
        return id.allSatisfy { ch in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_")
        }
    }

    private static func read() throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw FSyncError890.keychain(status)
        }
        return String(data: data, encoding: .utf8)
    }

    private static func save(_ id: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data(id.utf8),
        ]
        var status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecDuplicateItem {
            // 已有条目（损坏 ID 覆盖场景）：更新而不是报错
            let match: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
            ]
            let update: [String: Any] = [kSecValueData as String: Data(id.utf8)]
            status = SecItemUpdate(match as CFDictionary, update as CFDictionary)
        }
        guard status == errSecSuccess else { throw FSyncError890.keychain(status) }
    }
}

enum FSyncError890: LocalizedError {
    case keychain(OSStatus)
    case sqlite(String)
    case folderUnavailable
    case notConnected

    var errorDescription: String? {
        switch self {
        case .keychain(let s): return "无法读取设备 ID（Keychain \(s)）"
        case .sqlite(let m): return "数据库错误：\(m)"
        case .folderUnavailable: return "同步文件夹不可用，请重新选择"
        case .notConnected: return "还没有选择同步文件夹"
        }
    }
}
