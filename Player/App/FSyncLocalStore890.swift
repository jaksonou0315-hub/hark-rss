// 890 FolderSync 包落地（类名加 FSync*890 前缀防碰撞，算法/数值原样）
import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// 一条可同步的记录。payload 为 nil 表示已删除（墓碑）。
struct FSyncItem890: Codable, Equatable {
    var domain: String      // 分类：progress / library / prefs ...
    var id: String          // 该分类内的主键，例如书或曲目的稳定 ID
    var payload: String?    // JSON 字符串；nil = 删除
    var counter: Int64      // 版本（混合时钟，毫秒）
    var device: String      // 写入它的设备
    var updatedAt: Double   // 仅用于显示

    /// 后写者胜：counter 大的赢，相等比设备 ID。
    func wins(over other: FSyncItem890) -> Bool {
        counter != other.counter ? counter > other.counter : device > other.device
    }
}

/// 本地 SQLite：App 唯一的数据真相，不放进 iCloud。
final class FSyncLocalStore890 {
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "FSync890.LocalStore")
    let deviceID: String

    /// filename 为普通文件名时放 Application Support；含 "/" 按绝对路径；
    /// ":memory:" 为内存库（桥接降级链用）。
    init(filename: String = "app.sqlite", deviceID: String) throws {
        self.deviceID = deviceID
        let path: String
        if filename == ":memory:" || filename.contains("/") {
            path = filename
        } else {
            let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
            path = dir.appendingPathComponent(filename).path
        }
        guard sqlite3_open(path, &db) == SQLITE_OK else {
            if db != nil { sqlite3_close(db); db = nil }
            throw FSyncError890.sqlite("无法打开数据库")
        }
        do {
            try exec("PRAGMA journal_mode=WAL;")
            try exec("PRAGMA busy_timeout=5000;")
            try exec("""
                CREATE TABLE IF NOT EXISTS sync_items(
                    domain TEXT NOT NULL,
                    id TEXT NOT NULL,
                    payload TEXT,
                    counter INTEGER NOT NULL,
                    device TEXT NOT NULL,
                    updated_at REAL NOT NULL,
                    PRIMARY KEY(domain, id)
                );
                """)
        } catch {
            sqlite3_close(db)
            db = nil
            throw error
        }
    }

    /// 降级空库：所有降级路径都失败时桥接用它占位，读写抛错/返回空，
    /// App 不崩，同步在设置页明说不可用。
    private init(degradedDeviceID: String) {
        self.deviceID = degradedDeviceID
        self.db = nil
    }

    static func degraded890(deviceID: String) -> FSyncLocalStore890 {
        FSyncLocalStore890(degradedDeviceID: deviceID)
    }


    deinit { sqlite3_close(db) }

    // MARK: - 890 桥接用（原始 payload，避免二次编码；含墓碑）

    func allItems890(domain: String) throws -> [FSyncItem890] { try items(domain: domain) }

    func putPayload890(_ payload: String, domain: String, id: String) throws {
        try write(domain: domain, id: id, payload: payload)
    }

    /// 896：墓碑删除（payload=nil），桥接 collect 用
    func deletePayload890(domain: String, id: String) throws {
        try write(domain: domain, id: id, payload: nil)
    }

    /// 890 登录域关闭撤回：清本机该域记录（不打墓碑，别台已登录不受影响）
    func purgeDomain890(_ domain: String) throws {
        try queue.sync {
            var stmt: OpaquePointer?
            try prepare("DELETE FROM sync_items WHERE domain=?", &stmt)
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, domain, -1, SQLITE_TRANSIENT)
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw lastError() }
        }
    }

    // MARK: - 同步引擎用

    /// 本机写入：counter = max(当前毫秒时间, 见过的最大值 + 1)
    /// 混合时钟：没互相同步过的两台设备，也是真正后改的那台赢；
    /// 某台设备时钟偏快，也不会让之后的修改输掉。
    private func write(domain: String, id: String, payload: String?) throws {
        try queue.sync {
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            let maxSeen = try maxCounter()
            // 溢出防护：库里若已有极端 counter（恶意/损坏文件写入），
            // maxSeen + 1 会陷阱崩溃；merge 已钳制入境 counter，这里再兜底
            let bumped = maxSeen >= Int64.max - 1 ? nowMs : maxSeen + 1
            let next = max(nowMs, bumped)
            let item = FSyncItem890(domain: domain, id: id, payload: payload, counter: next,
                                device: deviceID, updatedAt: Date().timeIntervalSince1970)
            try upsert(item)
        }
        NotificationCenter.default.post(name: .fsyncStoreDidChange890, object: self, userInfo: ["domain": domain])
    }

    /// 合并别的设备的记录，只在对方更新时覆盖。返回实际改变了的分类。
    @discardableResult
    func merge(_ incoming: [FSyncItem890]) throws -> Set<String> {
        var changed = Set<String>()
        // 入境校验：counter 钳到「现在 + 366 天」内，防未来时间/Int64.max
        // 毒化混合时钟让本机之后所有写入溢出或永远输；超大 payload 跳过
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let counterCap = nowMs + 366 * 86_400_000
        let sanitized: [FSyncItem890] = incoming.compactMap { raw in
            guard !raw.domain.isEmpty, raw.domain.count <= 64,
                  !raw.id.isEmpty, raw.id.count <= 1024,
                  (raw.payload?.utf8.count ?? 0) <= 16 * 1024 * 1024 else { return nil }
            var item = raw
            item.counter = min(max(item.counter, 0), counterCap)
            if !item.updatedAt.isFinite || item.updatedAt < 0 {
                item.updatedAt = Date().timeIntervalSince1970
            }
            return item
        }
        try queue.sync {
            try exec("BEGIN IMMEDIATE;")
            do {
                for item in sanitized {
                    if let local = try itemUnlocked(domain: item.domain, id: item.id), !item.wins(over: local) {
                        continue
                    }
                    try upsert(item)
                    changed.insert(item.domain)
                }
                try exec("COMMIT;")
            } catch {
                try? exec("ROLLBACK;")
                throw error
            }
        }
        return changed
    }

    /// 本机写过的全部记录（含墓碑），用于导出到自己的同步文件。
    func itemsWrittenHere(domain: String) throws -> [FSyncItem890] {
        try queue.sync {
            try query("SELECT domain,id,payload,counter,device,updated_at FROM sync_items WHERE domain=? AND device=?",
                      [domain, deviceID])
        }
    }


    // MARK: - 内部

    private func itemUnlocked(domain: String, id: String) throws -> FSyncItem890? {
        try query("SELECT domain,id,payload,counter,device,updated_at FROM sync_items WHERE domain=? AND id=?",
                  [domain, id]).first
    }

    private func items(domain: String) throws -> [FSyncItem890] {
        try queue.sync {
            try query("SELECT domain,id,payload,counter,device,updated_at FROM sync_items WHERE domain=?", [domain])
        }
    }

    private func maxCounter() throws -> Int64 {
        var stmt: OpaquePointer?
        try prepare("SELECT IFNULL(MAX(counter),0) FROM sync_items", &stmt)
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? sqlite3_column_int64(stmt, 0) : 0
    }

    private func upsert(_ i: FSyncItem890) throws {
        var stmt: OpaquePointer?
        try prepare("""
            INSERT OR REPLACE INTO sync_items(domain,id,payload,counter,device,updated_at)
            VALUES(?,?,?,?,?,?)
            """, &stmt)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, i.domain, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 2, i.id, -1, SQLITE_TRANSIENT)
        if let p = i.payload { sqlite3_bind_text(stmt, 3, p, -1, SQLITE_TRANSIENT) } else { sqlite3_bind_null(stmt, 3) }
        sqlite3_bind_int64(stmt, 4, i.counter)
        sqlite3_bind_text(stmt, 5, i.device, -1, SQLITE_TRANSIENT)
        sqlite3_bind_double(stmt, 6, i.updatedAt)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw lastError() }
    }

    private func query(_ sql: String, _ args: [String]) throws -> [FSyncItem890] {
        var stmt: OpaquePointer?
        try prepare(sql, &stmt)
        defer { sqlite3_finalize(stmt) }
        for (n, a) in args.enumerated() { sqlite3_bind_text(stmt, Int32(n + 1), a, -1, SQLITE_TRANSIENT) }
        var out: [FSyncItem890] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let payload = sqlite3_column_type(stmt, 2) == SQLITE_NULL ? nil : columnText(stmt, 2)
            out.append(FSyncItem890(domain: columnText(stmt, 0),
                                id: columnText(stmt, 1),
                                payload: payload,
                                counter: sqlite3_column_int64(stmt, 3),
                                device: columnText(stmt, 4),
                                updatedAt: sqlite3_column_double(stmt, 5)))
        }
        return out
    }

    private func prepare(_ sql: String, _ stmt: inout OpaquePointer?) throws {
        guard db != nil else { throw FSyncError890.sqlite("本地同步数据库不可用") }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw lastError() }
    }

    private func exec(_ sql: String) throws {
        guard db != nil else { throw FSyncError890.sqlite("本地同步数据库不可用") }
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw lastError() }
    }

    private func lastError() -> FSyncError890 {
        guard let db else { return .sqlite("本地同步数据库不可用") }
        return .sqlite(String(cString: sqlite3_errmsg(db)))
    }

    private func columnText(_ stmt: OpaquePointer?, _ index: Int32) -> String {
        guard let c = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: c)
    }
}

extension Notification.Name {
    /// 本机改了数据（同步引擎据此安排导出）
    static let fsyncStoreDidChange890 = Notification.Name("FSync890LocalStoreDidChange")
}
