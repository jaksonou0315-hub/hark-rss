import SwiftUI

// 705 添加结果提示（按用户 SwiftUI）：网盘 / 文件服务器 / 影视服务器共用。
// 成功、重复走顶部浮动 toast（3 秒自动收起、可上滑关掉、带触感反馈）；
// 失败在添加表单里用 AddErrorCard705，带重试。
// 代码里的 HarkStyle.accent / cardBorder / harkCard 本仓没有对应符号，
// 动作色用设置线一致的绿色，卡片底用 684 同款深卡（white 0.16×85%、圆角 24、白 8% 描边）。

enum AddResult705: Equatable, Identifiable {
    case success(name: String, sourceID: UUID)
    case duplicate(name: String, sourceID: UUID)
    case failure(name: String, reason: String)

    var id: String {
        switch self {
        case .success(let n, let i): return "ok-\(i)-\(n)"
        case .duplicate(let n, let i): return "dup-\(i)-\(n)"
        case .failure(let n, let r): return "fail-\(n)-\(r)"
        }
    }
    var sourceID: UUID? {
        switch self {
        case .success(_, let i), .duplicate(_, let i): return i
        case .failure: return nil
        }
    }
    var icon: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .duplicate: return "exclamationmark.circle.fill"
        case .failure: return "xmark.octagon.fill"
        }
    }
    var tint: Color {
        switch self {
        case .success: return .green
        case .duplicate: return .orange
        case .failure: return .red
        }
    }
    var title: String {
        switch self {
        case .success: return "添加成功"
        case .duplicate: return "重复添加"
        case .failure: return "添加失败"
        }
    }
    var message: String {
        switch self {
        case .success(let n, _): return "\(n) 已连接"
        case .duplicate(let n, _): return "\(n) 已在列表中"
        case .failure(_, let r): return r
        }
    }
    var actionTitle: String {
        switch self {
        case .success: return "浏览"
        case .duplicate: return "查看"
        case .failure: return "重试"
        }
    }
    var feedback: SensoryFeedback {
        switch self {
        case .success: return .success
        case .duplicate: return .warning
        case .failure: return .error
        }
    }
}

/// 添加表单在 sheet 里，保存成功/重复后表单要关掉，toast 必须由宿主页（文件源/服务器）弹。
/// 表单把结果交给这个中心，宿主页挂 addResultToast705 统一呈现并处理「浏览/查看」跳转。
@MainActor
final class AddResultCenter705: ObservableObject {
    static let shared = AddResultCenter705()
    @Published var result: AddResult705?
    /// 表单内 toast 点「浏览」：关表单后由宿主页推入该来源根目录
    @Published var browseRequest705: UUID?
    func show(_ r: AddResult705) { result = r }
    /// 711 单宿主按 kind 路由：影视服务器只在服务器 tab 弹，网盘/文件服务器只在
    /// 文件源 tab 弹，两宿主同时挂载也不会双弹或推错栈。
    func resultBinding711(mediaServer: Bool) -> Binding<AddResult705?> {
        Binding(get: {
            guard let r = self.result, let id = r.sourceID,
                  let s = SourceStore.shared.source(id),
                  s.kind.isMediaServer == mediaServer else { return nil }
            return r
        }, set: { self.result = $0 })
    }
}

// 顶部浮动提示：成功、重复用它；失败在表单里用 AddErrorCard705
struct AddResultToast705: View {
    let result: AddResult705
    var onAction: () -> Void = {}
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: result.icon)
                .font(.system(size: 26))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, result.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                Text(result.message).font(.system(size: 13)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(result.actionTitle, action: onAction)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.green)
        }
        .padding(.horizontal, 16)
        .frame(height: 64)
        .background(Capsule().fill(.ultraThinMaterial).environment(\.colorScheme, .dark))
        .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
        .padding(.horizontal, 24)
    }
}

// 任何页面加 .addResultToast705($result) 就能弹：3 秒自动收起，可上滑关掉
struct AddResultToastModifier705: ViewModifier {
    @Binding var result: AddResult705?
    var onAction: (AddResult705) -> Void
    @State private var hideTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let r = result {
                AddResultToast705(result: r) { onAction(r); dismiss() }
                    .padding(.top, 72)   // 落在标题行下方
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .gesture(DragGesture().onEnded { if $0.translation.height < -10 { dismiss() } })
                    .onAppear { schedule() }
                    .onChange(of: r) { _, _ in schedule() }
                    .sensoryFeedback(r.feedback, trigger: r)
            }
        }
        .animation(.spring(duration: 0.35), value: result)
    }
    private func schedule() {
        hideTask?.cancel()
        hideTask = Task { try? await Task.sleep(for: .seconds(3)); if !Task.isCancelled { dismiss() } }
    }
    private func dismiss() { result = nil }
}

extension View {
    func addResultToast705(_ result: Binding<AddResult705?>,
                           onAction: @escaping (AddResult705) -> Void = { _ in }) -> some View {
        modifier(AddResultToastModifier705(result: result, onAction: onAction))
    }
}

// 表单里的失败卡
struct AddErrorCard705: View {
    let reason: String
    var onRetry: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 22))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .red)
            VStack(alignment: .leading, spacing: 4) {
                Text("添加失败").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                Text(reason).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
            }
            Spacer(minLength: 8)
            Button("重试", action: onRetry)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.green)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(Color(white: 0.16).opacity(0.85)))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(Color.red.opacity(0.12)).allowsHitTesting(false))
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}
