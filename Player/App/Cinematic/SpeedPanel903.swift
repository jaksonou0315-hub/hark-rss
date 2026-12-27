import SwiftUI

// MARK: - 903 倍速面板（用户代码包，手机 + iPad）
// PlayerType901 字阶（901 弹幕面板文件）；档位点线可拖可点、选中大圆、震动反馈，数值按包原值。
// 档位保留现有 7 档（含包里没有的 1.75x），桥接 vm.setRate 三引擎真生效；字号包值锁定。

struct SpeedPanel903: View {
    @ObservedObject var vm: CPPlayerViewModel
    var rates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]

    @Environment(\.horizontalSizeClass) private var hClass
    @Environment(\.verticalSizeClass) private var vClass
    private var t: PlayerType901 { (hClass == .regular && vClass == .regular) ? .pad : .phone }

    private var rate: Float { vm.playbackRate }

    /// 904 非档位倍速（如长按锁定 3x）不假选中 1.0x：无选中，点任意档真生效
    private var selectedIndex: Int? {
        rates.firstIndex(where: { abs($0 - rate) < 0.001 })
    }

    var body: some View {
        ZStack(alignment: .top) {
            Rectangle().fill(.ultraThinMaterial).overlay(Color.black.opacity(0.55)).ignoresSafeArea()   // 904 半透能看见画面变速，不盲调

            // Header
            HStack {
                Text("播放速度")
                    .font(t.header)
                    .foregroundStyle(.white.opacity(0.5))
                if selectedIndex == nil {
                    Text("当前 \(String(format: "%g", rate))x")
                        .font(t.secondary)
                        .foregroundStyle(.white.opacity(0.5))
                }
                Spacer()
                Button { vm.closePanel() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 20, weight: .light))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 44, height: 44)
                }
                .padding(.trailing, -12)
                .accessibilityLabel("关闭倍速")
            }
            .padding(.horizontal, t.hPadding)
            .padding(.top, 8)

            // Stops
            GeometryReader { geo in
                let inset: CGFloat = geo.size.width * (geo.size.width < 560 ? 0.08 : 0.12)   // 904 竖屏窄宽收边距，标签不重叠
                let lineWidth = geo.size.width - inset * 2
                let step = lineWidth / CGFloat(rates.count - 1)

                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(.white.opacity(0.4))
                        .frame(width: lineWidth, height: 1.5)
                        .offset(x: inset, y: 15)

                    ForEach(rates.indices, id: \.self) { i in
                        let selected = i == selectedIndex
                        VStack(spacing: 12) {
                            StopDot903(selected: selected)
                                .frame(height: 32)
                            Text(label(for: rates[i], compact: geo.size.width < 560))
                                .font(selected ? t.bodyBold : t.body)
                                .foregroundStyle(selected ? .white : .white.opacity(0.5))
                                .fixedSize()
                        }
                        .frame(width: step)
                        .contentShape(Rectangle())
                        .onTapGesture { select(i) }
                        .position(x: inset + step * CGFloat(i), y: 34)
                        .accessibilityLabel(label(for: rates[i], compact: false))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .frame(width: geo.size.width, height: 72)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { g in
                            let i = Int(((g.location.x - inset) / step).rounded())
                            select(min(max(i, 0), rates.count - 1))
                        }
                )
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.large)
        .sensoryFeedback(.selection, trigger: selectedIndex)
        .animation(.easeOut(duration: 0.15), value: selectedIndex)
    }

    private func select(_ i: Int) {
        if abs(rates[i] - rate) >= 0.001 { vm.setRate(rates[i]) }
    }

    private func label(for r: Float, compact: Bool) -> String {
        if compact, r == 1 { return "1x" }   // 904 竖屏「1x（正常）」太宽压邻档
        let s = r == r.rounded() ? String(format: "%.0fx", r)
              : (r * 4 == (r * 4).rounded() && r * 2 != (r * 2).rounded()
                    ? String(format: "%.2fx", r) : String(format: "%.1fx", r))
        return r == 1 ? "\(s)（正常）" : s
    }
}

private struct StopDot903: View {
    let selected: Bool
    var body: some View {
        ZStack {
            // mask the line inside the circle
            Circle().fill(Color.black.opacity(0.55))
                .frame(width: selected ? 30 : 20, height: selected ? 30 : 20)
            if selected {
                Circle().stroke(.white, lineWidth: 2.5).frame(width: 30, height: 30)
                Circle().fill(.white).frame(width: 18, height: 18)
            } else {
                Circle().stroke(.white.opacity(0.5), lineWidth: 2).frame(width: 20, height: 20)
            }
        }
    }
}
