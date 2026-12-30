import SwiftUI

// 987 音乐首页底部「失败标签」区块 + 列表页（用户确认预览后做）。
// 数据只接 986 TagJob949 真实失败名单与 reasons986，不造数；没失败整块不显。
// 白底深字同音乐首页，字号锁定（固定数值），iPad 限宽居中由路由 readable 口径承担。

struct FailedTagsSection987: View {
    @ObservedObject private var store = MusicStore.shared

    var body: some View {
        let rows = store.failedTags987
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    Text("失败标签").font(.system(size: 20, weight: .bold)).lineLimit(1)
                    Spacer()
                    NavigationLink(value: MusicRoute.failedTags987) { MusicLGSeeAll() }
                        .buttonStyle(.plain)
                }
                .padding(.top, 26).padding(.bottom, 12)
                NavigationLink(value: MusicRoute.failedTags987) {
                    HStack(spacing: 12) {
                        Image(systemName: "tag")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Color.primary)
                            .frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("失败标签 \(MusicLG.count(rows.count)) 首")
                                .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Text(store.failedTagReasons987.map { "\($0.0) \(MusicLG.count($0.1)) 首" }.joined(separator: " · "))
                                .font(.system(size: 12)).foregroundStyle(Color.black.opacity(0.55))
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.black.opacity(0.35))
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .background {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(SourceInk759.card)
                    }
                }
                .buttonStyle(MusicHomeCardPressStyle())
            }
            .foregroundStyle(Color.primary)
        }
    }
}

struct FailedTagsView987: View {
    @ObservedObject private var store = MusicStore.shared
    @State private var confirmCleanup987 = false

    var body: some View {
        let rows = store.failedTags987
        let groups = Dictionary(grouping: rows, by: \.reason)
        let order = store.failedTagReasons987.map(\.0)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("失败标签").font(.system(size: 22, weight: .bold)).lineLimit(1)
                        Text(rows.isEmpty ? "没有读取失败的标签"
                             : "共 \(MusicLG.count(rows.count)) 首 · 按原因分组")
                            .font(.system(size: 13)).foregroundStyle(Color.black.opacity(0.55)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if !rows.isEmpty {
                        Button {
                            Task { await store.resumeTagJob949(manual949: true) }
                        } label: {
                            Text(store.scanning == nil ? "全部重试" : "已排队")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 16).frame(height: 36)
                                .background(Capsule().fill(Color.black))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 44).padding(.bottom, 8)

                if let scanning = store.scanning {
                    Text("正在处理：\(scanning)")
                        .font(.system(size: 13)).foregroundStyle(Color.black.opacity(0.55))
                        .lineLimit(2).padding(.bottom, 8)
                }
                if let note = store.lastResult, !note.isEmpty {
                    Text(note)
                        .font(.system(size: 13)).foregroundStyle(Color.black.opacity(0.55))
                        .lineLimit(3).padding(.bottom, 8)
                }

                if rows.contains(where: { !$0.exists }) {
                    Button { confirmCleanup987 = true } label: {
                        Text("清理文件不存在的 \(MusicLG.count(rows.filter { !$0.exists }.count)) 首")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.red)
                            .padding(.horizontal, 16).frame(height: 36)
                            .background(Capsule().fill(SourceInk759.card))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 8)
                }

                ForEach(order, id: \.self) { reason in
                    let items = (groups[reason] ?? []).sorted {
                        $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    }
                    Text("\(reason) · \(MusicLG.count(items.count)) 首")
                        .font(.system(size: 15, weight: .bold))
                        .padding(.top, 18).padding(.bottom, 8)
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, row in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.name)
                                        .font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                                    Text(row.reason)
                                        .font(.system(size: 12)).foregroundStyle(Color.black.opacity(0.55))
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Button {
                                    if row.exists {
                                        Task { await store.retryFailedTag987(row.id) }
                                    } else {
                                        confirmCleanup987 = true
                                    }
                                } label: {
                                    Text(row.exists ? "重试" : "清理")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(row.exists ? Color.primary : Color.red)
                                        .padding(.horizontal, 14).frame(height: 32)
                                        .background(Capsule().fill(Color.white))
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .disabled(row.exists && store.scanning != nil)
                                .opacity(row.exists && store.scanning != nil ? 0.45 : 1)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            if idx < items.count - 1 {
                                Divider().padding(.leading, 12)
                            }
                        }
                    }
                    .background {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(SourceInk759.card)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 120)
            .frame(maxWidth: 800)
            .frame(maxWidth: .infinity)
        }
        .whitePage758()   // 白底+light+字号锁定，同地区页
        .whiteTopBar922()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .foregroundStyle(Color.primary)
        .alert("清理失败名单？", isPresented: $confirmCleanup987) {
            Button("取消", role: .cancel) {}
            Button("清理", role: .destructive) { store.cleanupMissingFailedTags987() }
        } message: {
            Text("只把文件已不存在的歌清出失败名单，不删除任何文件。")
        }
    }
}
