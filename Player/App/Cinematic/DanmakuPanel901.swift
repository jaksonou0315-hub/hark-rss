import SwiftUI

// MARK: - 901 弹幕设置面板（用户代码包，手机 + iPad）
// PlayerType 字阶供播放页面板共用；数值按包原值，字号锁定不跟系统。

struct PlayerType901 {
    let header: Font
    let body: Font
    let bodyBold: Font
    let secondary: Font
    let hPadding: CGFloat
    let columnGap: CGFloat
    let rowSpacing: CGFloat

    static let phone = PlayerType901(
        header: .system(size: 15, weight: .semibold),
        body: .system(size: 15),
        bodyBold: .system(size: 15, weight: .bold),
        secondary: .system(size: 13),
        hPadding: 24, columnGap: 48, rowSpacing: 18)

    static let pad = PlayerType901(
        header: .system(size: 17, weight: .semibold),
        body: .system(size: 17),
        bodyBold: .system(size: 17, weight: .bold),
        secondary: .system(size: 15),
        hPadding: 48, columnGap: 72, rowSpacing: 24)
}

// 904 PlayerType 环境注入无人读（面板按 sizeClass 直取）死代码删

// MARK: - 面板（桥接真实 DanmakuStore / 设置键）

struct DanmakuPanel901: View {
    @ObservedObject var vm: CPPlayerViewModel
    @ObservedObject var store: DanmakuStore
    @Environment(\.horizontalSizeClass) private var hClass
    @Environment(\.verticalSizeClass) private var vClass

    // 901 本视图按 sizeClass 直取字阶
    private var t: PlayerType901 { (hClass == .regular && vClass == .regular) ? .pad : .phone }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topTrailing) {
                Rectangle().fill(.ultraThinMaterial).overlay(Color.black.opacity(0.55)).ignoresSafeArea()   // 904 半透：调不透明度/字号/速度能看见身后弹幕，不盲调

                Group {
                    if geo.size.width >= geo.size.height {
                        HStack(alignment: .top, spacing: t.columnGap) {
                            leftColumn901
                            rightColumn901
                        }
                    } else {
                        // 901 竖屏：包为横屏双列，竖屏同字阶上下排，右列自滚
                        VStack(alignment: .leading, spacing: t.rowSpacing) {
                            leftColumn901
                            rightColumn901
                        }
                    }
                }
                .padding(.horizontal, t.hPadding)
                .padding(.top, geo.size.width >= geo.size.height ? 20 : 56)   // 904 竖屏避开右上关闭钮，不压弹幕开关
                .padding(.bottom, 16)

                Button { vm.closePanel() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 20, weight: .light))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 44, height: 44)
                }
                .padding(.trailing, t.hPadding - 12)
                .padding(.top, 8)
                .accessibilityLabel("关闭弹幕设置")
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    // MARK: 左列

    private var leftColumn901: some View {
        VStack(alignment: .leading, spacing: t.rowSpacing) {
            HStack {
                Text("弹幕显示").font(t.header).foregroundStyle(.white.opacity(0.5))
                Spacer()
                Toggle("", isOn: $vm.danmakuEnabled)
                    .labelsHidden()
                    .tint(.white.opacity(0.6))
                    .scaleEffect(0.8)
            }
            .frame(height: 32)

            Group {
                HStack {
                    Text("显示风格").font(t.body)
                    Spacer()
                    ForEach(["影院模式", "经典模式"], id: \.self) { s in
                        Button { vm.danmakuMode = s } label: {
                            HStack(spacing: 6) {
                                if vm.danmakuMode == s {
                                    Image(systemName: "checkmark").font(t.secondary.weight(.semibold))
                                }
                                Text(s)
                                    .font(vm.danmakuMode == s ? t.bodyBold : t.body)
                                    .foregroundStyle(vm.danmakuMode == s ? .white : .white.opacity(0.45))
                            }
                        }
                        .padding(.leading, 16)
                    }
                }

                Divider().overlay(Color.white.opacity(0.15))

                DanmakuSliderRow901(t: t, label: "不透明度", value: $vm.danmakuOpacity, range: 0.1...1,
                                    text: "\(Int(vm.danmakuOpacity * 100))%")
                DanmakuSliderRow901(t: t, label: "字号", value: $vm.danmakuFontSize, range: 12...36, step: 1,
                                    text: "\(Int(vm.danmakuFontSize))pt")
                DanmakuSliderRow901(t: t, label: "速度", value: $vm.danmakuSpeed, range: 0.5...2, step: 0.1,
                                    text: String(format: "%.1fx", vm.danmakuSpeed))

                HStack {
                    Text("时间偏移").font(t.body)
                    Spacer()
                    Button { vm.danmakuOffset901 = max(-30, vm.danmakuOffset901 - 0.5) } label: {
                        Image(systemName: "minus").frame(width: 32, height: 32)
                    }
                    Text(offsetText901)
                        .font(t.body.monospacedDigit())
                        .frame(minWidth: 52)
                    Button { vm.danmakuOffset901 = min(30, vm.danmakuOffset901 + 0.5) } label: {
                        Image(systemName: "plus").frame(width: 32, height: 32)
                    }
                }
                .font(t.body)
            }
            .disabled(!vm.danmakuEnabled)
            .opacity(vm.danmakuEnabled ? 1 : 0.35)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var offsetText901: String {
        let v = vm.danmakuOffset901
        if v == 0 { return "0.0s" }
        return String(format: "%+.1fs", v)
    }

    // MARK: 右列

    private var rightColumn901: some View {
        VStack(alignment: .leading, spacing: t.rowSpacing) {
            Text("弹幕源").font(t.header).foregroundStyle(.white.opacity(0.5))
                .frame(height: 32)

            Button { vm.showDanmakuSearch = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                    Text("搜索弹幕")
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.white.opacity(0.4))
                }
                .font(t.body)
                .contentShape(Rectangle())
            }

            Divider().overlay(Color.white.opacity(0.15))

            if store.candidates.isEmpty {
                Text(store.searching ? "匹配中…" : (vm.danmakuEnabled ? "未找到弹幕" : "弹幕已关闭，搜索选源会自动开启")).font(t.body).foregroundStyle(.white.opacity(0.45))
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: t.rowSpacing) {
                        ForEach(store.candidates) { cand in
                            let selected = store.current?.id == cand.id
                            Button {
                                store.markManualPick904()
                                vm.danmakuEnabled = true
                                Task { await store.choose(cand) }
                            } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Image(systemName: "checkmark")
                                        .font(t.secondary.weight(.semibold))
                                        .opacity(selected ? 1 : 0)
                                        .frame(width: 18)
                                    Text(cand.title)
                                        .font(selected ? t.bodyBold : t.body)
                                        .foregroundStyle(selected ? .white : .white.opacity(0.55))
                                        .multilineTextAlignment(.leading)
                                    // 901 条数只有已加载的当前源有真数；未选源显示服务器名，不编条数
                                    Text(selected && !store.comments.isEmpty
                                         ? "\(store.comments.count.formatted()) 条" : cand.server)
                                        .font(t.secondary)
                                        .foregroundStyle(.white.opacity(0.4))
                                }
                                .contentShape(Rectangle())
                            }
                        }
                    }
                }
            }

            if !store.status.isEmpty {
                Text(store.status).font(t.secondary).foregroundStyle(.white.opacity(0.45))
            }

        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, 44) // room for the close button
    }
}

// MARK: - Slider row

private struct DanmakuSliderRow901: View {
    let t: PlayerType901
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(label).font(t.body)
                Spacer()
                Text(text).font(t.body.monospacedDigit()).foregroundStyle(.white.opacity(0.5))
            }
            Group {
                if let step {
                    Slider(value: $value, in: range, step: step)
                } else {
                    Slider(value: $value, in: range)
                }
            }
            .tint(.white)
            .controlSize(.mini)
        }
    }
}
