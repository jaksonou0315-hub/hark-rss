import SwiftUI

/// 1.23.673 电台导入结果页（用户 SwiftUI）：单个成功 / 失败 / 重复，批量统计成功·重复·失败
/// （失败排最前、重试 / 修改），底部浮动按钮无色块。背景由调用方原样提供，不带背景。
struct RadioImportResultView673: View {
    let result: RadioImportResult673
    var busy: Bool = false
    var onPlay: (RadioStation) -> Void
    var onRetry: ([RadioImportFailure673]) -> Void
    var onEdit: (RadioImportFailure673) -> Void
    var onAddMore: () -> Void
    var onDone: () -> Void
    var onClose: () -> Void
    @State private var showAllDup = false

    private let amber = Color(red: 0.95, green: 0.69, blue: 0.30)
    private let cardFill = Color(red: 0.08, green: 0.05, blue: 0.04).opacity(0.55)
    private let okGreen = Color(red: 0.37, green: 0.76, blue: 0.49)
    private let failRed = Color(red: 1, green: 0.42, blue: 0.42)
    private let ink = Color(red: 0.16, green: 0.10, blue: 0.03)

    var body: some View {
        VStack(spacing: 0) {
            topBar673
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    if result.isSingle, let s = result.added.first { singleOK(s) }
                    else if result.isSingle, let f = result.failures.first { singleFail(f) }
                    else if result.isSingle, let d = result.duplicates.first { singleDup(d) }
                    else { batch }
                }
                .foregroundStyle(.white)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 110)
            }
        }
        .overlay(alignment: .bottom) { footer }
        .noBars669()
    }

    private var topBar673: some View {
        ZStack {
            Text("导入结果").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
            HStack {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // 938 重试 / 保存中不关页，结果要看得见
                .disabled(busy)
                .opacity(busy ? 0.4 : 1)
                .accessibilityLabel("关闭")
                Spacer()
            }
        }
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .padding(.top, 5)
        .padding(.bottom, 5)
    }

    // MARK: 单个成功
    private func singleOK(_ s: RadioStation) -> some View {
        VStack(spacing: 0) {
            // 938 MPV 类地址系统没探通：明说未验证，不装已验能播
            header(okGreen, "checkmark", "已添加 1 个电台",
                   Self.mpvType938(s)
                   ? "这类地址系统探流不了，已按 MPV 可播保存（未验证），点播放试试"
                   : "已放进「\(result.category ?? RadioCategory.of(s))」分类，可以直接播放")
            card {
                row(s, sub: "\(RadioCategory.of(s)) · 刚刚添加") { playButton(s) }
            }.padding(.top, 24)
        }
    }

    /// 938 与 RadioPreview.mpvOnly938 同口径：非 http(s) 协议或 MPV 格式扩展名
    private static func mpvType938(_ s: RadioStation) -> Bool {
        guard let u = URL(string: s.url) else { return false }
        let scheme: String = u.scheme?.lowercased() ?? ""
        if scheme != "http" && scheme != "https" { return true }
        return ["ogg", "oga", "opus", "wma", "ape", "dsf", "dff",
                "wv", "mka", "dts", "thd", "mlp", "tak"].contains(u.pathExtension.lowercased())
    }

    // MARK: 单个失败
    private func singleFail(_ f: RadioImportFailure673) -> some View {
        VStack(spacing: 0) {
            header(failRed, "xmark", "没能添加", "这个链接打不开，也可能不是电台地址")
            VStack(alignment: .leading, spacing: 4) {
                label("你填的链接")
                Text(f.url).font(.system(size: 14)).foregroundStyle(.white.opacity(0.85)).textSelection(.enabled)
                divider
                label("原因")
                Text(f.reason.detail).font(.system(size: 14))
                divider
                Text("可以试试：检查网络 · 确认地址没过期 · ogg / opus / rtsp 这类地址会按 MPV 可播直接保存")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.5)).lineSpacing(4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(cardFill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(.horizontal, 16).padding(.top, 24)
        }
    }

    // MARK: 单个重复
    private func singleDup(_ d: RadioImportDuplicate673) -> some View {
        VStack(spacing: 0) {
            header(amber, "square.on.square", "这个台已经有了", "在\(d.whereIs)里，没有重复添加")
            card {
                row(d.station, sub: RadioCategory.of(d.station)) { playButton(d.station) }
            }.padding(.top, 24)
        }
    }

    // MARK: 批量 / M3U
    private var batch: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                Text(result.added.isEmpty ? "没有新增电台" : "导入完成")
                    .font(.system(size: 21, weight: .heavy))
                Text("共识别 \(result.recognized) 个，新增 \(result.added.count) 个")
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
            }.padding(.top, 14)

            HStack(spacing: 0) {
                stat(result.added.count, "成功", okGreen)
                Rectangle().fill(.white.opacity(0.1)).frame(width: 1, height: 36)
                stat(result.duplicates.count, "重复跳过", amber)
                Rectangle().fill(.white.opacity(0.1)).frame(width: 1, height: 36)
                stat(result.failures.count, "失败", failRed)
            }
            .padding(.vertical, 14)
            .background(cardFill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(.horizontal, 16).padding(.top, 22)

            if !result.failures.isEmpty {
                section("失败", failRed, result.failures.count,
                        action: ("全部重试", { onRetry(result.failures) }))
                card {
                    ForEach(Array(result.failures.enumerated()), id: \.element.id) { i, f in
                        if i > 0 { divider }
                        failureRow(f)
                    }
                }
            }
            if !result.duplicates.isEmpty {
                section("重复跳过", amber, result.duplicates.count)
                card {
                    let shown = showAllDup ? result.duplicates : Array(result.duplicates.prefix(2))
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, d in
                        if i > 0 { divider }
                        // 938 重复台整行可点播放（原只有成功行能点）
                        Button { onPlay(d.station) } label: {
                            row(d.station, sub: "已在\(d.whereIs)里") { EmptyView() }
                        }
                        .buttonStyle(.plain)
                        .disabled(busy)
                        .accessibilityLabel("播放 \(d.station.name)")
                    }
                    if result.duplicates.count > 2 && !showAllDup {
                        divider
                        Button("还有 \(result.duplicates.count - 2) 个 ›") { showAllDup = true }
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                            .buttonStyle(.plain)
                    }
                }
            }
            if !result.added.isEmpty {
                section("成功", okGreen, result.added.count)
                card {
                    ForEach(Array(result.added.enumerated()), id: \.element.id) { i, s in
                        if i > 0 { divider }
                        Button { onPlay(s) } label: {
                            row(s, sub: RadioCategory.of(s)) { EmptyView() }
                        }
                        .buttonStyle(.plain)
                        .disabled(busy)
                        .accessibilityLabel("播放 \(s.name)")
                    }
                }
            }
        }
    }

    // MARK: 底部按钮（浮动，无色块）
    private var footer: some View {
        let failedSingle = result.isSingle && !result.failures.isEmpty
        return HStack(spacing: 10) {
            pill(failedSingle ? "修改链接" : "继续添加", primary: false) {
                if failedSingle, let f = result.failures.first { onEdit(f) } else { onAddMore() }
            }
            .disabled(busy)
            .opacity(busy ? 0.55 : 1)
            pill(failedSingle ? "重试" : (result.isSingle ? "完成" : "去看看"), primary: true) {
                if failedSingle { onRetry(result.failures) } else { onDone() }
            }
            .disabled(busy)
            .opacity(busy ? 0.55 : 1)
        }
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16).padding(.bottom, 12)
    }

    // MARK: 小组件
    private func header(_ color: Color, _ icon: String, _ title: String, _ sub: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 30, weight: .bold)).foregroundStyle(color)
                .frame(width: 76, height: 76).background(color.opacity(0.15), in: Circle())
            Text(title).font(.system(size: 22, weight: .heavy)).padding(.top, 10)
            Text(sub).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
        }
        .padding(.top, 34).padding(.horizontal, 24)
    }

    private func stat(_ n: Int, _ t: String, _ c: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(n)").font(.system(size: 24, weight: .heavy)).foregroundStyle(c)
                .contentTransition(.numericText())
            Text(t).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
        }.frame(maxWidth: .infinity)
    }

    private func section(_ t: String, _ c: Color, _ n: Int,
                         action: (String, () -> Void)? = nil) -> some View {
        HStack(spacing: 6) {
            Circle().fill(c).frame(width: 8, height: 8)
            Text("\(t) \(n)").font(.system(size: 14, weight: .bold))
            Spacer()
            if let action {
                Button(action.0, action: action.1)
                    .font(.system(size: 13)).foregroundStyle(amber)
                    .frame(minHeight: 44).contentShape(Rectangle())
                    .buttonStyle(.plain)
                    .disabled(busy)
            }
        }
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 8)
    }

    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 0) { c() }
            .padding(.horizontal, 14).padding(.vertical, 2)
            .background(cardFill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(.horizontal, 16)
    }

    private func row<T: View>(_ s: RadioStation, sub: String,
                              @ViewBuilder trailing: () -> T) -> some View {
        HStack(spacing: 12) {
            RadioLogo(station: s, size: 40, corner671: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(sub).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    private func failureRow(_ f: RadioImportFailure673) -> some View {
        let fake = RadioStation(name: f.name, url: f.url)
        return HStack(spacing: 12) {
            RadioLogo(station: fake, size: 40, corner671: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(f.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(f.reason.text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            Spacer(minLength: 8)
            if case .timeout = f.reason {
                chip("重试", amber) { onRetry([f]) }
            } else {
                chip("修改", .white) { onEdit(f) }
            }
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    private func playButton(_ s: RadioStation) -> some View {
        Button { onPlay(s) } label: {
            Image(systemName: "play.fill").font(.system(size: 15)).foregroundStyle(ink)
                .frame(width: 40, height: 40).background(amber, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .hit44(2)
        .disabled(busy)
        .opacity(busy ? 0.55 : 1)
        .accessibilityLabel("播放 \(s.name)")
    }

    private func chip(_ t: String, _ c: Color, action: @escaping () -> Void) -> some View {
        Button(t, action: action)
            .font(.system(size: 13)).foregroundStyle(c == .white ? .white.opacity(0.75) : c)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(c.opacity(c == .white ? 0.1 : 0.15), in: RoundedRectangle(cornerRadius: 10))
            .buttonStyle(.plain)
            .hit44(8)
            .disabled(busy)
    }

    private func pill(_ t: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.system(size: 16, weight: .bold))
                .frame(maxWidth: .infinity).frame(height: 50)
                .foregroundStyle(primary ? ink : .white)
                .background(primary ? amber : Color(red: 0.23, green: 0.18, blue: 0.15), in: Capsule())
                .contentShape(Capsule())
        }.buttonStyle(.plain)
    }

    private var divider: some View { Rectangle().fill(.white.opacity(0.07)).frame(height: 1) }
    private func label(_ t: String) -> some View {
        Text(t).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
    }
}
