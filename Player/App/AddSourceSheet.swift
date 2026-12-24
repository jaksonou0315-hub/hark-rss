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

    static let fileServers: [SourceKind] = [.smb, .webdav, .cd2]
    static let mediaServers: [SourceKind] = [.emby, .jellyfin]
    static let drives: [SourceKind] = [.aliyun, .pan115, .baidu, .quark, .guangya, .pan123, .onedrive, .dropbox, .box, .pcloud, .yandex]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    let added = store.sources.filter { $0.kind != .local && !$0.kind.isMediaServer }.count
                    if added > 0 {
                        card {
                            AddSourceRow(icon: "externaldrive.fill.badge.checkmark", tint: .blue, title: "已添加的网盘",
                                         hint: "\(added) 个，可修改、删除、浏览并收藏文件夹") { onManage() }
                        }
                    }
                    header("本地")
                    card {
                        AddSourceRow(icon: "folder.fill", tint: .orange, title: "添加本地文件", hint: "从「文件」选择，导入本机文件") { pickLocal821 = true }
                    }
                    header("文件服务器")
                    card { rows(Self.fileServers) }
                    header("媒体服务器")
                    card { rows(Self.mediaServers) }
                    header("网盘")
                    card {
                        NavigationLink {
                            DriveListPage(onPick: onPick)
                        } label: {
                            AddSourceRowLabel(icon: "cloud.fill", tint: .cyan, title: "网盘", hint: "连接云端文件")
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .navigationTitle("添加来源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.tint(.pink) }
            }
            .containerBackground(.clear, for: .navigation)
        }
        .localFileImport821(picking: $pickLocal821, message: $localMsg821)
        .alert("添加本地文件", isPresented: Binding(get: { localMsg821 != nil }, set: { if !$0 { localMsg821 = nil } })) {
            Button("好") { localMsg821 = nil }
        } message: { Text(localMsg821 ?? "") }
        .dynamicTypeSize(.large)   // 821 字号锁定
        .whitePage758()   // 758 添加来源白底
        .sheetSize623(.fixed)   // 623 固定62%可上拉large
        .presentationBackground { Color.white }   // 758 sheet 呈现底白
    }

    @ViewBuilder private func rows(_ ks: [SourceKind]) -> some View {
        ForEach(Array(ks.enumerated()), id: \.element) { i, k in
            if i > 0 { AddSourceDivider() }
            AddSourceRow(icon: k.icon, tint: k.tint, title: k.title, hint: k.addHint) { onPick(k) }
        }
    }
    private func header(_ t: String) -> some View {
        Text(t).font(.footnote.weight(.medium)).foregroundStyle(.secondary).padding(.leading, 6).padding(.top, 14)
    }
    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 0) { c() }.glass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// 第二页：连接网盘
private struct DriveListPage: View {
    var onPick: (SourceKind) -> Void
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text("可用").font(.footnote.weight(.medium)).foregroundStyle(.secondary).padding(.leading, 6).padding(.top, 8)
                VStack(spacing: 0) {
                    ForEach(Array(AddSourceSheet.drives.enumerated()), id: \.element) { i, k in
                        if i > 0 { AddSourceDivider() }
                        AddSourceRow(icon: k.icon, tint: k.tint, title: k.title, hint: k.addHint) { onPick(k) }
                    }
                }
                .glass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                Text("网盘的登录信息只保存在本机。非官方接口的网盘，接口变化时可能需要更新 App。")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.top, 12)
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .navigationTitle("连接网盘")
        .navigationBarTitleDisplayMode(.inline)
        .containerBackground(.clear, for: .navigation)
    }
}

private struct AddSourceRow: View {
    let icon: String, tint: Color, title: String, hint: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { AddSourceRowLabel(icon: icon, tint: tint, title: title, hint: hint) }
            .buttonStyle(.plain)
    }
}

private struct AddSourceRowLabel: View {
    let icon: String, tint: Color, title: String, hint: String
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(.primary)
                Text(hint).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14).frame(minHeight: 58).contentShape(Rectangle())
    }
}

private struct AddSourceDivider: View {
    var body: some View { Divider().padding(.leading, 60) }
}
