import SwiftUI

// 1.23.676 播客导入结果按用户 SwiftUI：已订阅/重复/失败/OPML 批量统计，
// 贴底 623 fit 档（短结果贴内容、长列表封顶 720 上拉 large）；721 奶油底（原 regularMaterial 深底深字），卡片清玻璃 2.0。

struct PodImportItem676: Identifiable {
    var id = UUID()   // 680 可变：OPML 重试原地更新时保留行身份
    var title: String
    var artwork: String?
    var url: String
    var reason: String = ""
}

struct PodImportResult676: Identifiable {
    var id = UUID()   // 680 可变：重试更新内容保留同一 id，sheet 不关重弹
    enum Kind {
        case success(showId: UUID, title: String, artwork: String?, info: String)
        case duplicate(showId: UUID, title: String, artwork: String?)
        case failure(url: String, hint: String)
        case batch(ok: [PodImportItem676], dup: [PodImportItem676], failed: [PodImportItem676])
    }
    var kind: Kind
}

struct PodcastImportResult676View: View {
    let result: PodImportResult676
    var onPlay: () -> Void = {}
    var onOpen: (UUID) -> Void = { _ in }
    var onEditLink: () -> Void = {}
    var onRetry: (PodImportItem676?) -> Void = { _ in }
    var retrying680: Set<UUID> = []   // 680 正在重试的行 id（busy 时禁用防连点）
    @Environment(\.dismiss) private var dismiss
    private let ink = Color(red: 0.17, green: 0.11, blue: 0.07)
    private let sub = Color(red: 0.42, green: 0.34, blue: 0.27)
    private let green = Color(red: 0.37, green: 0.60, blue: 0.35)
    private let amber = Color(red: 0.78, green: 0.41, blue: 0.16)
    private let red = Color(red: 0.75, green: 0.22, blue: 0.17)

    var body: some View {
        // 623 fit 统一档位：短结果贴内容高、批量长列表封顶 720 可上拉 large；
        // 滚动由 fit 外壳的 ScrollView 提供，这里不再套一层 ScrollView（嵌套量高不准）
            VStack(spacing: 0) {
                switch result.kind {
                case let .success(showId, t, c, info):
                    head("checkmark", green, "已订阅", "已加入订阅播客，最新一期已就绪")
                    show(t, c, info)
                    primary("收听最新一期", onPlay)
                    secondary("查看节目") { onOpen(showId) }
                case let .duplicate(showId, t, c):
                    head("equal", sub, "已经订阅过了", "不用重复添加")
                    show(t, c, "已在订阅中")
                    primary("查看节目") { onOpen(showId) }
                    secondary("好的") { dismiss() }
                case let .failure(url, hint):
                    head("xmark", red, "没能订阅", "这个链接不是有效的 RSS 源")
                    VStack(alignment: .leading, spacing: 6) {
                        Text(url).font(.caption.monospaced()).foregroundStyle(sub).lineLimit(1).truncationMode(.middle)
                        Text(hint).font(.caption).foregroundStyle(sub)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12).podAddGlass(16).padding(.top, 16)
                    primary("修改链接", onEditLink)
                    secondary("重试") { onRetry(nil) }
                case let .batch(ok, dup, failed):
                    let all = ok.count + dup.count + failed.count
                    head(failed.isEmpty ? "checkmark" : "exclamationmark", failed.isEmpty ? green : amber,
                         "导入完成", "OPML 共 \(all) 个订阅源")
                    HStack(spacing: 0) {
                        stat(ok.count, "成功", green); stat(dup.count, "已订阅", sub); stat(failed.count, "失败", red)
                    }
                    .padding(.vertical, 10).podAddGlass(16).padding(.top, 16)
                    if !failed.isEmpty {
                        section("失败")
                        ForEach(failed) { i in
                            row(i) {
                                let busy680: Bool = retrying680.contains(i.id)
                                Button(busy680 ? "重试中…" : "\(i.reason) · 重试") { onRetry(i) }
                                    .font(.caption).foregroundStyle(red)
                                    .frame(minHeight: 44)
                                    .disabled(busy680)
                                    .opacity(busy680 ? 0.45 : 1)
                            }
                        }
                    }
                    if !dup.isEmpty {
                        section("已订阅，已跳过")
                        ForEach(dup) { i in row(i) { Text("已在订阅中").font(.caption).foregroundStyle(sub) } }
                    }
                    primary("完成") { dismiss() }
                }
            }
            .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 12)
        .foregroundStyle(ink)
        .environment(\.colorScheme, .light)
        .sheetSize623(.fit)   // 623 fit（原 medium/large 短结果空半截）；圆角/把手随 623，奶油底不变
        // 721 同播放列表：regularMaterial 深底深字，改奶油底浅底深字
        .presentationBackground { PodAddBackground() }
    }

    private func head(_ icon: String, _ c: Color, _ t: String, _ d: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 24, weight: .bold)).foregroundStyle(.white)
                .frame(width: 56, height: 56).background(c, in: Circle()).padding(.bottom, 6)
            Text(t).font(.title3.weight(.heavy))
            Text(d).font(.footnote).foregroundStyle(sub)
        }
    }
    private func show(_ t: String, _ c: String?, _ info: String) -> some View {
        HStack(spacing: 12) {
            cover(c, 52, title: t)
            VStack(alignment: .leading, spacing: 2) {
                Text(t).font(.subheadline.bold()).lineLimit(1)
                Text(info).font(.caption).foregroundStyle(sub).lineLimit(1)
            }
            Spacer()
        }.padding(10).podAddGlass(16).padding(.top, 16)
    }
    private func stat(_ n: Int, _ t: String, _ c: Color) -> some View {
        VStack(spacing: 2) { Text("\(n)").font(.title2.bold()).foregroundStyle(c); Text(t).font(.caption).foregroundStyle(sub) }
            .frame(maxWidth: .infinity)
    }
    private func section(_ t: String) -> some View {
        Text(t).font(.caption).foregroundStyle(sub).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 14)
    }
    private func row<R: View>(_ i: PodImportItem676, @ViewBuilder trailing: () -> R) -> some View {
        HStack(spacing: 10) {
            cover(i.artwork, 34, title: i.title)
            VStack(alignment: .leading, spacing: 1) {
                Text(i.title).font(.subheadline).lineLimit(1)
                if i.artwork == nil { Text(i.url).font(.caption2.monospaced()).foregroundStyle(sub).lineLimit(1).truncationMode(.middle) }
            }
            Spacer(); trailing()
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
    }
    @ViewBuilder private func cover(_ c: String?, _ s: CGFloat, title: String) -> some View {
        if c != nil {
            MusicCover(cover: c, size: s, corner: s * 0.22, gen: (title, ""))
        } else {
            Image(systemName: "dot.radiowaves.up.forward").font(.caption).foregroundStyle(sub)
                .frame(width: s, height: s)
                .background(Color(red: 0.91, green: 0.85, blue: 0.78), in: RoundedRectangle(cornerRadius: s * 0.22))
        }
    }
    private func primary(_ t: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Text(t).font(.body.bold()).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 50).background(ink, in: Capsule()) }
            .padding(.top, 16)
    }
    private func secondary(_ t: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Text(t).font(.body.bold()).frame(maxWidth: .infinity, minHeight: 50).podAddGlass(25) }
            .padding(.top, 12)
    }
}
