// 来自「书斋」，合并进「阅」（2026-12-13）
import Foundation
import Observation
import UIKit

/// Wi-Fi 传书服务（单例，主线程）
@MainActor @Observable
final class YUEWiFiTransferServer {
    static let shared = YUEWiFiTransferServer()
    static let port: UInt16 = 8080

    private(set) var isRunning = false
    /// 形如 http://192.168.1.5:8080；未连接 Wi-Fi 时为 nil
    private(set) var address: String?
    /// 日志（新在前，最多 200 条）
    private(set) var logs: [String] = []
    /// 937 本次访问码（每次开启重新生成）；同 Wi-Fi 的人没这个码传不了书
    private(set) var token937 = ""
    /// 937 最近一次启动失败原因（端口占用等），页面明说
    private(set) var lastError937: String?

    @ObservationIgnored private var server: YUEHTTPServer?
    @ObservationIgnored private var importObserver: NSObjectProtocol?

    private init() {
        importObserver = NotificationCenter.default.addObserver(forName: .yueDidImport, object: nil, queue: .main) { note in
            let message = note.userInfo?["message"] as? String
            MainActor.assumeIsolated {
                guard YUEWiFiTransferServer.shared.isRunning, let message else { return }
                YUEWiFiTransferServer.shared.log(message)
            }
        }
    }

    func start() {
        guard server == nil else { return }
        lastError937 = nil
        token937 = String((0..<6).map { _ in "0123456789".randomElement()! })   // 937 6 位访问码
        refreshAddress()
        let s = YUEHTTPServer(port: Self.port, token937: token937)
        s.onLog = { msg in Task { @MainActor in YUEWiFiTransferServer.shared.log(msg) } }
        s.onStateChange = { ready, error in
            Task { @MainActor in YUEWiFiTransferServer.shared.handleState(ready: ready, error: error) }
        }
        do {
            try s.start()
            server = s
            isRunning = true
            UIApplication.shared.isIdleTimerDisabled = true
            log("服务已启动" + (address.map { "：\($0)" } ?? "（未检测到 Wi-Fi 地址）"))
        } catch {
            lastError937 = "启动失败：\(error.localizedDescription)"
            log(lastError937!)
            isRunning = false
        }
    }

    func stop() {
        guard let s = server else { return }
        server = nil
        s.onStateChange = nil
        s.stop()
        isRunning = false
        UIApplication.shared.isIdleTimerDisabled = false
        log("服务已停止")
    }

    func toggle(_ on: Bool) { on ? start() : stop() }

    func refreshAddress() {
        address = YUENetworkUtils.wifiIPv4Address().map {
            "http://\($0):\(Self.port)/" + (token937.isEmpty ? "" : "?t=\(token937)")   // 937 地址带访问码
        }
    }

    func clearLogs() { logs.removeAll() }

    func log(_ message: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        logs.insert("[\(f.string(from: Date()))] \(message)", at: 0)
        if logs.count > 200 { logs.removeLast(logs.count - 200) }
    }

    private func handleState(ready: Bool, error: String?) {
        if let error {
            lastError937 = error   // 937 页面明说（端口占用等）
            log(error)
            server = nil
            isRunning = false
            UIApplication.shared.isIdleTimerDisabled = false
        } else if ready {
            lastError937 = nil
            refreshAddress()
        }
    }
}
