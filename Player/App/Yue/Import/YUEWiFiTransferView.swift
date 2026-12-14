// 来自「书斋」，合并进「阅」（2026-12-13）
import SwiftUI
import UIKit

/// Wi-Fi 传书页（书库右上「+」→ Wi‑Fi 传书）
struct YUEWiFiTransferView: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    private var server: YUEWiFiTransferServer { YUEWiFiTransferServer.shared }

    init() {}

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(isOn: Binding(get: { server.isRunning }, set: { server.toggle($0) })) {
                        Label("开启 Wi-Fi 传书", systemImage: "wifi")
                    }
                }

                if server.isRunning {
                    Section {
                        addressCard
                    } footer: {
                        Text("电脑与手机在同一 Wi‑Fi 下，浏览器打开此地址。传输期间请保持本页面打开，屏幕不会自动锁定。")
                    }
                } else {
                    Section {
                        Text("开启后，在电脑浏览器中即可把 TXT、EPUB、PDF 拖入上传到书架。")
                            .foregroundStyle(.secondary)
                    }
                }

                if library.importingCount > 0 {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在导入 \(library.importingCount) 个文件…")
                        }
                    }
                }

                Section {
                    if server.logs.isEmpty {
                        Text("暂无记录").foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(server.logs.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.footnote.monospacedDigit())
                                .textSelection(.enabled)
                        }
                    }
                } header: {
                    HStack {
                        Text("上传日志")
                        Spacer()
                        if !server.logs.isEmpty {
                            Button("清空") { server.clearLogs() }.font(.caption)
                        }
                    }
                }
            }
            .navigationTitle("Wi‑Fi 传书")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .onAppear { server.refreshAddress() }
            // 离开本页即关闭服务，避免一直占用端口、屏幕常亮
            .onDisappear { server.stop() }
        }
        .tint(.yueAccent)
    }

    @ViewBuilder
    private var addressCard: some View {
        VStack(alignment: .center, spacing: 12) {
            if let address = server.address {
                Text(address)
                    .font(.system(size: 28, weight: .semibold, design: .monospaced))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity)
                HStack(spacing: 16) {
                    Button {
                        UIPasteboard.general.string = address
                        copied = true
                        Task {
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                            copied = false
                        }
                    } label: {
                        Label(copied ? "已复制" : "复制地址", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(YUECapsuleButtonStyle(fill: .yueAccent, foreground: .white))

                    Button {
                        server.refreshAddress()
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(YUECapsuleButtonStyle(fill: Color(.secondarySystemFill), foreground: .yueAccent))
                }
            } else {
                Text("未检测到 Wi-Fi 地址")
                    .font(.title3.weight(.semibold))
                Text("请连接 Wi-Fi 后点刷新").foregroundStyle(.secondary)
                Button("刷新") { server.refreshAddress() }
                    .buttonStyle(YUECapsuleButtonStyle(fill: Color(.secondarySystemFill), foreground: .yueAccent))
            }
        }
        .padding(.vertical, 8)
    }
}
