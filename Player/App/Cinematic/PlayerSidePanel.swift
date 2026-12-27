import SwiftUI
import UIKit

// MARK: - 815 播放器侧边面板（用户 PlayerSidePanel.swift 数值原样）
// 横屏右侧浮动宽 340、竖屏底部 sheet；现供字幕搜索中心（906 AI助手已删，其余面板改全屏浮层）。
// 818：删未使用的 PlayerPanel 死代码（真实面板枚举是 CPPlayerPanel）；面板内状态（页签/季/分页）
// 改 Binding 上提到 CPPlayerScreen，横竖旋转重建容器不重置。

// MARK: - 容器：横屏右侧浮动，竖屏底部
struct PlayerSidePanel<Content: View>: View {
    let title: String
    var trailingNote: String? = nil
    /// 横屏 340；竖屏 sheet 传 nil 撑满 sheet 宽（数值口径不变，只是不再窄一截）
    var width: CGFloat? = 340
    /// 内容自带滚动时关掉容器 ScrollView，避免双层滚动
    var scrollsContent = true
    var onClose: () -> Void
    /// 818 横屏浮动面板键盘高度：播放页 ignoresSafeArea，键盘不会自动顶起面板，手动补底内边距
    @State private var keyboardHeight818: CGFloat = 0
    @ViewBuilder var content: () -> Content

    /// 818 底内边距 16（与横/顶一致）；横屏再加键盘避让，
    /// 竖屏 sheet 系统自己避让键盘，不重复加。外层 padding 10 已占屏底 10，键盘高扣掉它。
    private var bottomPadding818: CGFloat {
        guard width != nil else { return 16 }
        return 16 + max(0, keyboardHeight818 - 10)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).font(.system(size: 18, weight: .bold))
                if let trailingNote {
                    Text(trailingNote).font(.system(size: 13)).foregroundStyle(.white.opacity(0.5))
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
                        .frame(width: 30, height: 30)
                        .background(.white.opacity(0.12), in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭面板")
            }
            if scrollsContent {
                ScrollView { content() }.scrollIndicators(.hidden)
            } else {
                content()
            }
        }
        .foregroundStyle(.white)
        .padding([.horizontal, .top], 16)
        .padding(.bottom, bottomPadding818)
        .frame(width: width)
        .frame(maxWidth: width == nil ? .infinity : nil, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(white: 0.09).opacity(0.78), in: .rect(cornerRadius: 26, style: .continuous))
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(.white.opacity(0.10), lineWidth: 0.5))
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(.large)   // 字号锁定
        .padding(10)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard width != nil,
                  let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            // 只认贴屏底的键盘（iPad 浮动键盘不顶面板）；frame 为屏幕坐标，与 key window 高比
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            let screenH = (windows.first(where: \.isKeyWindow) ?? windows.first)?.bounds.height ?? frame.maxY
            let h = frame.maxY >= screenH - 1 ? frame.height : 0
            let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
            withAnimation(.easeOut(duration: duration)) { keyboardHeight818 = h }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { note in
            let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
            withAnimation(.easeOut(duration: duration)) { keyboardHeight818 = 0 }
        }
    }
}

// MARK: - 分段切换
// 818 段数 ≤4 照用户数值等分；>4（250 集分页 / 10 季）改横滑，每段最小宽 56 不挤压截断，选中段自动滚入
struct PanelSegment<T: Hashable>: View {
    let items: [(T, String)]
    @Binding var selection: T
    @Namespace private var ns

    private func segment(_ v: T, _ t: String, fill: Bool) -> some View {
        Text(t)
            .font(.system(size: 13, weight: v == selection ? .semibold : .regular))
            .foregroundStyle(.white.opacity(v == selection ? 1 : 0.7))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, fill ? 0 : 12)
            .frame(maxWidth: fill ? .infinity : nil)
            .frame(minWidth: fill ? nil : 56)
            .frame(height: 30)
            .background { if v == selection {
                RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.18))
                    .matchedGeometryEffect(id: "seg", in: ns) } }
            .contentShape(.rect)
            .onTapGesture { withAnimation(.snappy(duration: 0.25)) { selection = v } }
    }

    var body: some View {
        Group {
            if items.count <= 4 {
                HStack(spacing: 0) {
                    ForEach(items, id: \.0) { v, t in segment(v, t, fill: true) }
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(items, id: \.0) { v, t in segment(v, t, fill: false).id(v) }
                        }
                    }
                    .onAppear { proxy.scrollTo(selection, anchor: .center) }
                    .onChange(of: selection) { _, v in
                        withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo(v, anchor: .center) }
                    }
                }
            }
        }
        .padding(2)
        .background(.white.opacity(0.08), in: .rect(cornerRadius: 10))
    }
}

// 905 旧字幕与音频侧面板（SubtitleAudioPanel/CPSubtitleAudioSidePanel）删净，改三栏全屏浮层
