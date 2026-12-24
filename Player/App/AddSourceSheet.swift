import SwiftUI

// MARK: - 添加来源（1.23.60，用户要求：文件源右下角 ＋ 弹出玻璃面板，参考录屏 2026-12-07 10:03，只放我们真有的来源）

extension SourceKind {
    /// 「添加来源」里每行下面的一行小字：怎么连 / 怎么登录（和 SourceEditor 里的实际方式一致）
    var addHint: String {
        switch self {
        case .local: return "本机文件"
        case .smb: return "连接 Windows 或 NAS 共享"
        case .webdav: return "Alist、群晖、坚果云等"
        case .cd2: return "列出 CD2 挂载的所有网盘"
        case .emby: return "连接 Emby 媒体库，添加后在「服务器」里"
        case .jellyfin: return "连接 Jellyfin 媒体库，添加后在「服务器」里"
        case .aliyun: return "开放平台，扫码登录"
        case .pan115: return "115 App 扫码登录"
        case .baidu: return "开放平台，扫码登录"
        case .quark: return "夸克 App 扫码登录"
        case .guangya: return "短信登录"
        case .pan123: return "账号密码登录"
        case .pcloud: return "账号密码登录"
        case .onedrive, .dropbox, .box, .yandex: return "网页授权登录"
        }
    }
}

struct AddSourceSheet: View {
    var onPick: (SourceKind) -> Void
    var onManage: () -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = SourceStore.shared
    @State private var pickLocal821 = false
    @State private var localMsg821: String?
    @State private var inDrives831 = false   // 831 连接网盘改同弹窗内切换（原 NavigationLink 推页）

    static let fileServers: [SourceKind] = [.smb, .webdav, .cd2]
    static let mediaServers: [SourceKind] = [.emby, .jellyfin]
    static let drives: [SourceKind] = [.aliyun, .pan115, .baidu, .quark, .guangya, .pan123, .onedrive, .dropbox, .box, .pcloud, .yandex]

    var body: some View {
        // 831 SourceSheetKit：取消胶囊+标题居中、分组卡圆角24、来源行72
        SourceSheet(title: inDrives831 ? "连接网盘" : "添加来源",
                    cancelTitle: inDrives831 ? "返回" : "取消",
                    onCancel: { if inDrives831 { inDrives831 = false } else { dismiss() } }) {
            if inDrives831 {
                SheetSection(title: "可用", note: "网盘的登录信息只保存在本机。非官方接口的网盘，接口变化时可能需要更新 App。") {
                    SheetGroup { rows(Self.drives) }
                }
            } else {
                let added = store.sources.filter { $0.kind != .local && !$0.kind.isMediaServer }.count
                if added > 0 {
                    SheetSection {
                        SheetGroup {
                            SourcePickRow(title: "已添加的网盘", subtitle: "\(added) 个，可修改、删除、浏览并收藏文件夹",
                                          systemImage: "externaldrive.fill.badge.checkmark", tint: .blue) { onManage() }
                        }
                    }
                }
                SheetSection(title: "本地") {
                    SheetGroup {
                        SourcePickRow(title: "添加本地文件", subtitle: "从「文件」选择，导入本机文件",
                                      systemImage: "folder.fill", tint: .orange) { pickLocal821 = true }
                    }
                }
                SheetSection(title: "文件服务器") { SheetGroup { rows(Self.fileServers) } }
                SheetSection(title: "媒体服务器") { SheetGroup { rows(Self.mediaServers) } }
                SheetSection(title: "网盘") {
                    SheetGroup {
                        SourcePickRow(title: "网盘", subtitle: "连接云端文件",
                                      systemImage: "cloud.fill", tint: .cyan) { inDrives831 = true }
                    }
                }
            }
        }
        .localFileImport821(picking: $pickLocal821, message: $localMsg821)
        .alert("添加本地文件", isPresented: Binding(get: { localMsg821 != nil }, set: { if !$0 { localMsg821 = nil } })) {
            Button("好") { localMsg821 = nil }
        } message: { Text(localMsg821 ?? "") }
        .environment(\.colorScheme, .light)   // 758 添加来源浅色（玻璃底上深字）
        .sheetSize623(.fixed)   // 623 固定62%可上拉large
    }

    @ViewBuilder private func rows(_ ks: [SourceKind]) -> some View {
        ForEach(Array(ks.enumerated()), id: \.element) { i, k in
            if i > 0 { SourceSheetDivider831(leading: 76) }
            SourcePickRow(title: k.title, subtitle: k.addHint, systemImage: k.icon, tint: k.tint) { onPick(k) }
        }
    }
}
