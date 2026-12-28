// 890 FolderSync 包落地（类名加 FSync*890 前缀防碰撞，算法/数值原样）
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit

/// 文件夹选择器：直接用 UIKit，避开 SwiftUI fileImporter 在自签包/iOS 26 上选不了的问题。
@MainActor
final class FSyncFolderPicker890: NSObject, UIDocumentPickerDelegate {
    static let shared = FSyncFolderPicker890()
    private var completion: ((Result<URL, PickError>) -> Void)?

    enum PickError: LocalizedError {
        case cancelled, nothingSelected, multiple, busy, presentFailed
        var errorDescription: String? {
            switch self {
            // 取消不是错误：调用处应静默（errorDescription 为 nil）。
            // 注意漫画导入处 MYZComicApp 用 ?? "已取消选择文件夹" 兜底，
            // 会把取消误报成错误，需调用处改为只在非 cancelled 时提示。
            case .cancelled: return nil
            case .nothingSelected: return "没有选中文件夹，请进到同步文件夹里再点「打开」"
            case .multiple: return "只能选一个同步文件夹"
            case .busy: return "文件夹选择器已打开，请先完成当前选择"
            case .presentFailed: return "文件夹选择器没能打开，请稍后再试"
            }
        }
    }

    func pick(_ completion: @escaping (Result<URL, PickError>) -> Void) {
        // 在途保护：上一个选择还没回调完（含收起动画期）不重弹，
        // 新调用立即收到 busy 回调，不静默吞掉
        guard self.completion == nil else {
            completion(.failure(.busy))
            return
        }
        guard let top = topViewController(), top.presentedViewController == nil else {
            completion(.failure(.presentFailed))
            return
        }
        self.completion = completion
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        // 选文件夹必须单选：进文件夹点「打开」即选当前文件夹。
        // 多选时「打开」只认勾选项，没勾选会一直转圈（2026-12-27 录屏复现）
        picker.allowsMultipleSelection = false
        picker.delegate = self
        top.present(picker, animated: true) { [weak self, weak picker] in
            // 呈现失败（被其他弹窗挡住/正在收起等）必须回调，不能悬空
            guard let self, let picker, picker.presentingViewController == nil,
                  self.completion != nil else { return }
            self.finish(.failure(.presentFailed))
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let result: Result<URL, PickError>
        switch urls.count {
        case 0: result = .failure(.nothingSelected)
        case 1: result = .success(urls[0])
        default: result = .failure(.multiple)
        }
        finish(result)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finish(.failure(.cancelled))
    }

    private func finish(_ result: Result<URL, PickError>) {
        guard let done = completion else { return }
        // 等选择器收起再回调，否则紧接着弹的提示会被吞掉；
        // 回调送达前 completion 不清空，在途保护覆盖收起动画期
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.completion = nil
            done(result)
        }
    }

    private func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var top = (scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first)?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        // 顶层正在收起时呈现会失败，交给 pick 回调 presentFailed
        if top?.isBeingDismissed == true { return nil }
        return top
    }
}
#endif

/// 设置页里的「多设备同步」一节（890：开关绑 isConnected，取消保持关不重弹；
/// 域开关与立即同步接 FSyncBridge890，字号锁定走 SettingsMetrics）。
struct FSyncSettingsSection890: View {
    @ObservedObject private var bridge = FSyncBridge890.shared
    @ObservedObject private var sync = FSyncBridge890.shared.engine
    @State private var pendingAlignTick895 = 0   // 895 pendingAlign 计数刷新

    var body: some View {
        Group {
            mainSection890
            if sync.isConnected {
                domainsSection890
                statusSection890
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: FSyncPendingAlign890.libraryChangedNotification)) { _ in
            pendingAlignTick895 += 1
        }
    }

    private var mainSection890: some View {
        SettingsSection(footer: "在 iCloud Drive 里新建或选一个文件夹，所有设备选同一个。进文件夹后点右上「打开」就是选这个文件夹，App 会在里面自动建同步文件。删掉这个文件夹需要重新选择。直播源、播客与电台地址可能内嵌账号密码，会明文存在该文件夹中。在本机删光一类数据会同步清空别台。", dividerInset: 16) {
            PlainToggleRow687(title: "iCloud 同步",
                              subtitle: "在设备间同步收藏、进度、直播源和设置",
                              isOn: Binding(
                                get: { sync.isConnected },
                                set: { on in
                                    // 919：没连上时收到 false 是开关把乐观状态弹回，
                                    // 不是用户要关，不许拿它杀掉在途连接；
                                    // 真连上后关才 disconnect
                                    if on { pickFolder() }
                                    else if sync.isConnected { sync.disconnect() }
                                }))
            if let diag = sync.diag919 {
                PlainRow687(title: "连接诊断", subtitle: diag) { EmptyView() }
            }
            if sync.isConnected {
                PlainRow687(title: "文件夹", subtitle: sync.folderName) {
                    Button("更换") { pickFolder() }
                        .font(.system(size: SettingsMetrics.valueSize))
                        .foregroundStyle(.blue)
                }
            }
            if let message = sync.errorMessage {
                PlainRow687(title: "同步出错", subtitle: message) {
                    Button("重新选择") { pickFolder() }
                        .font(.system(size: SettingsMetrics.valueSize))
                        .foregroundStyle(.blue)
                }
            }
            if let warning = bridge.storeWarning890 {
                PlainRow687(title: "本地同步库", subtitle: warning) { EmptyView() }
            }
            if FSyncPendingAlign890.libraryEntryCount > 0
                || !FSyncPendingAlign890.pendingSources952.isEmpty {
                // 952 列出待对齐来源名 + 一键重建（绕过本机删除意图，
                // 建待登录占位源后影视/文件夹条目自动对齐落地）
                PlainRow687(title: "待对齐来源",
                            subtitle: pendingAlignText952) {
                    Button("重建来源") {
                        FSyncPendingAlign890.rebuildPending952()
                    }
                    .font(.system(size: SettingsMetrics.valueSize))
                    .foregroundStyle(.blue)
                }
                .id(pendingAlignTick895)
            }
            if sync.pendingWithdrawCount890 > 0 {
                PlainRow687(title: "待撤回文件",
                            subtitle: "\(sync.pendingWithdrawCount890) 个已关闭域的发布文件还没删掉，连接后会自动重试删除") {
                    EmptyView()
                }
            }
            if let legacy = sync.legacyWarning890 {
                PlainRow687(title: "旧版同步残留", subtitle: legacy) {
                    Button("清理") {
                        Task { @MainActor in await sync.cleanupLegacy890() }
                    }
                    .font(.system(size: SettingsMetrics.valueSize))
                    .foregroundStyle(.blue)
                }
            }
        }
    }

    private var pendingAlignText952: String {
        let names = FSyncPendingAlign890.pendingSources952
            .map { $0.cfg.name.isEmpty ? $0.cfg.kind : $0.cfg.name }
        let who = names.isEmpty
            ? "\(FSyncPendingAlign890.librarySourceCount) 个来源"
            : names.joined(separator: "、")
        return "\(FSyncPendingAlign890.libraryEntryCount) 条影视记录涉及 \(who)，本机还没有对应来源。点「重建来源」建好后自动对齐同步，之后在来源里重新登录即可"
    }

    private var domainsSection890: some View {
        SettingsSection(title: "同步内容", dividerInset: 16) {
            ForEach(FSyncDomain890.allCases, id: \.rawValue) { domain in
                PlainToggleRow687(title: domain.title890, subtitle: domain.note890, isOn: Binding(
                    get: { bridge.domainEnabled890(domain) },
                    set: { bridge.domainOn890[domain.rawValue] = $0 }))
            }
        }
    }

    private var statusSection890: some View {
        SettingsSection(dividerInset: 16) {
            PlainRow687(title: "上次同步", subtitle: lastSyncText890) {
                if sync.isSyncing { ProgressView() }
            }
            Button {
                Task { @MainActor in await bridge.syncNow890(manual: true) }
            } label: {
                Text(sync.isSyncing ? "同步中…" : "立即同步")
                    .font(.system(size: SettingsMetrics.titleSize, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Color(white: 0.12), in: Capsule())
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(sync.isSyncing)
        }
    }

    private var lastSyncText890: String {
        guard let date = sync.lastSyncedAt else { return "还没有同步记录" }
        let s = Date().timeIntervalSince(date)
        if s < 60 { return "刚刚" }
        if s < 3600 { return "\(Int(s / 60)) 分钟前" }
        if s < 86400 { return "\(Int(s / 3600)) 小时前" }
        let f = DateFormatter()
        f.dateFormat = "M月d日 HH:mm"
        return f.string(from: date)
    }

    private func pickFolder() {
        #if canImport(UIKit)
        sync.setDiag919("① 已打开选择器：进同步文件夹后，点右上「打开」")
        FSyncFolderPicker890.shared.pick { result in
            switch result {
            case .success(let url):
                sync.setDiag919("② 已选「\(url.lastPathComponent)」，正在连接…")
                Task { await sync.connect(to: url) }
            case .failure(let error):
                // 919 取消也不静默：诊断行明说停在哪一步
                if case .cancelled = error {
                    sync.setDiag919("② 已取消选择，同步未开启")
                } else {
                    sync.setDiag919("✗ 选择失败：\(error.errorDescription ?? "未知原因")")
                }
                sync.errorMessage = error.errorDescription
            }
        }
        #endif
    }
}
