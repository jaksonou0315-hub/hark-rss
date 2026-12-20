import SwiftUI

// MARK: - 漫画阅读器工具面板 1.23.186（玻璃卡片，金色强调）

let readGold = Color(red: 0.95, green: 0.76, blue: 0.38)

struct ReadChip: View {
    let title: String
    let icon: String?
    var on = false
    var badge = false
    var chevron = false
    var wide = false
    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.subheadline) }
            Text(title).font(.subheadline.weight(on ? .semibold : .regular)).lineLimit(1).fixedSize()
            if badge && on {
                Text("ON").font(.caption2.bold()).padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Capsule().fill(readGold.opacity(0.25)))
            }
            if chevron { Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).opacity(0.7) }
        }
        .foregroundStyle(on ? readGold : .white)
        .padding(.horizontal, 14)
        .frame(maxWidth: wide ? .infinity : nil)
        .frame(height: 40)
        .background { if on { Capsule().fill(readGold.opacity(0.14)) } }
        .overlay { if on { Capsule().stroke(readGold.opacity(0.85), lineWidth: 1) } }
        .contentShape(Capsule())
        .glass(in: Capsule(), interactive: true)
    }
}

struct ReadComicToolsPanel: View {
    @ObservedObject var vm: ReadComicVM
    var onFilter: () -> Void
    var onTranslate: () -> Void
    var onGesture: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 阅读模式
            HStack(spacing: 8) {
                Button { vm.setDirection(vm.isDouble ? "rtl2" : "rtl") } label: {
                    ReadChip(title: "日漫模式", icon: "arrow.left", on: vm.isRTL && !vm.isVertical, wide: true)
                }
                Button { vm.setDirection(vm.isDouble ? "ltr2" : "ltr") } label: {
                    ReadChip(title: "美漫模式", icon: "arrow.right", on: !vm.isRTL && !vm.isVertical, wide: true)
                }
                Button { vm.setDirection("vertical") } label: {
                    ReadChip(title: "条漫模式", icon: "arrow.down", on: vm.isVertical, wide: true)
                }
            }
            // 画面
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    Button { vm.updateFX { $0.enhance.toggle() } } label: {
                        ReadChip(title: "画质增强", icon: "sparkles", on: vm.fx.enhance, badge: true)
                    }
                    Button { vm.updateFX { $0.autoCrop.toggle() } } label: {
                        ReadChip(title: "智能裁边", icon: "crop", on: vm.fx.autoCrop)
                    }
                    Button { vm.updateFX { $0.colorize.toggle() } } label: {
                        ReadChip(title: "漫画上色", icon: "paintpalette", on: vm.fx.colorize)
                    }
                    LockedMenu {
                        Button { vm.updateFX { $0.panel = "off" } } label: { Label("关闭", systemImage: vm.fx.panel == "off" ? "checkmark" : "xmark.circle") }
                        Button { vm.updateFX { $0.panel = "precise" } } label: { Label("精确（按格子）", systemImage: vm.fx.panel == "precise" ? "checkmark" : "square.grid.2x2") }
                        Button { vm.updateFX { $0.panel = "rough" } } label: { Label("粗略（按行平移）", systemImage: vm.fx.panel == "rough" ? "checkmark" : "rectangle.split.1x2") }
                    } label: {
                        ReadChip(title: "分镜", icon: "square.grid.2x2", on: vm.fx.panel != "off", chevron: true)
                    }
                    Button {
                        if vm.isDouble { vm.setDirection(vm.isRTL ? "rtl" : "ltr") }
                        else { vm.setDirection(vm.isVertical || vm.isRTL ? "rtl2" : "ltr2") }
                    } label: {
                        ReadChip(title: "双页", icon: "book", on: vm.isDouble)
                    }
                }
                .padding(.vertical, 1)
            }
            .scrollIndicators(.hidden)
            // 翻译 / 滤镜 / 操作
            HStack(spacing: 8) {
                LockedMenu {
                    Button { vm.updateFX { $0.translate.toggle() } } label: {
                        Label(vm.fx.translate ? "关闭自动翻译" : "开启自动翻译", systemImage: vm.fx.translate ? "xmark.circle" : "character.bubble")
                    }
                    Button { vm.retranslateCurrent() } label: { Label("重新翻译本页", systemImage: "arrow.clockwise") }
                    Button { onTranslate() } label: { Label("翻译设置…", systemImage: "slider.horizontal.3") }
                } label: {
                    ReadChip(title: "翻译", icon: "character.bubble", on: vm.fx.translate, chevron: true)
                }
                Button(action: onFilter) {
                    ReadChip(title: "滤镜", icon: "camera.filters", on: vm.fx.filter != "none")
                }
                Button(action: onGesture) {
                    Image(systemName: "hand.tap").font(.subheadline)
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40).contentShape(Circle())
                        .glass(in: Circle(), interactive: true)
                }
                .accessibilityLabel("翻页手势")
                .hit44(2)
                Spacer(minLength: 0)
            }
            // 底部
            HStack(spacing: 8) {
                Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(readGold)
                Text(vm.fxRemembered ? "设置已为本书记住" : "正在使用默认设置").font(.footnote).foregroundStyle(.white.opacity(0.8))
                Spacer(minLength: 4)
                Button { vm.applyFXToAll() } label: { Text("应用到所有书").font(.footnote.weight(.medium)).foregroundStyle(readGold) }
                Text("|").font(.footnote).foregroundStyle(.white.opacity(0.3))
                Button { vm.resetFX() } label: { Text("恢复默认").font(.footnote).foregroundStyle(.white.opacity(0.8)) }
            }
            .padding(.horizontal, 4)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 滤镜条

struct ReadFilterBar: View {
    @ObservedObject var vm: ReadComicVM
    var onClose: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Button { vm.updateFX { $0.filter = "none" } } label: {
                Image(systemName: "nosign").font(.subheadline)
                    .foregroundStyle(vm.fx.filter == "none" ? readGold : .white)
                    .frame(width: 40, height: 40)
                    .overlay { if vm.fx.filter == "none" { Circle().stroke(readGold.opacity(0.85), lineWidth: 1) } }
                    .contentShape(Circle())
                    .glass(in: Circle(), interactive: true)
            }
            .accessibilityLabel("无滤镜")
            .hit44(2)
            Button { vm.updateFX { $0.intensity = ($0.intensity + 1) % 3 } } label: {
                ReadChip(title: vm.fx.intensityName, icon: "arrow.triangle.2.circlepath")
            }
            Rectangle().fill(.white.opacity(0.25)).frame(width: 1, height: 22)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(ReadFilterStyle.all) { s in
                            Button { vm.updateFX { $0.filter = s.id } } label: {
                                ReadChip(title: s.name, icon: s.icon, on: vm.fx.filter == s.id)
                            }
                            .id(s.id)
                        }
                    }
                    .padding(.vertical, 1)
                }
                .scrollIndicators(.hidden)
                .onAppear { proxy.scrollTo(vm.fx.filter, anchor: .center) }
            }
            Button(action: onClose) {
                Image(systemName: "xmark").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 40, height: 40).contentShape(Circle())
                    .glass(in: Circle(), interactive: true)
            }
            .accessibilityLabel("关闭滤镜条")
            .hit44(2)
        }
        .buttonStyle(.plain)
        .padding(8)
        .glass(in: Capsule())
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }
}

// MARK: - AI 漫画翻译

struct ReadTranslateSheet: View {
    @ObservedObject var vm: ReadComicVM
    @Environment(\.dismiss) private var dismiss
    @State private var allSource = false
    @State private var allTarget = false

    private let sourceMain = ["auto", "ja", "ko", "en"]
    private let sourceMore = ["zh-Hans", "zh-Hant", "fr", "de", "es", "it", "pt", "ru", "th", "vi"]
    private let targetMain = ["zh-Hans", "zh-Hant", "en", "ja", "ko"]
    private let targetMore = ["fr", "de", "es", "it", "pt", "ru", "th", "vi"]
    private let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Image(systemName: "character.bubble.fill").foregroundStyle(readGold)
                    Text("AI 漫画翻译").font(.headline)
                    Spacer()
                    Button("完成") { dismiss() }.font(.headline).foregroundStyle(readGold)
                }
                HStack(spacing: 12) {
                    Image(systemName: vm.fx.translate ? "checkmark.circle.fill" : "circle").font(.title3)
                        .foregroundStyle(vm.fx.translate ? readGold : .white.opacity(0.6))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("开启漫画自动翻译").font(.headline)
                        Text("端侧离线 OCR 识别与气泡擦除翻译").font(.caption).foregroundStyle(.white.opacity(0.65))
                    }
                    Spacer()
                    Toggle("", isOn: Binding(get: { vm.fx.translate }, set: { v in vm.updateFX { $0.translate = v } }))
                        .labelsHidden().tint(readGold)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(readGold.opacity(vm.fx.translate ? 0.12 : 0.04)))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(readGold.opacity(vm.fx.translate ? 0.5 : 0.15), lineWidth: 1))

                section("翻译引擎", more: nil)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    langButton("本地翻译（离线）", on: vm.fx.trEngine == "local") { vm.updateFX { $0.trEngine = "local" } }
                    langButton("AI 翻译", on: vm.fx.trEngine == "ai") { vm.updateFX { $0.trEngine = "ai" } }
                }
                if vm.fx.trEngine == "ai" && !AITranslateConfig.shared.isReady {
                    Text("AI 翻译要先到 设置 › AI 翻译 填好接口和密钥。").font(.caption).foregroundStyle(.orange)
                }

                section("原文语言", more: $allSource)
                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(sourceMain + (allSource ? sourceMore : []), id: \.self) { c in
                        langButton(ReadOCR.name(c), on: vm.fx.trSource == c) { vm.updateFX { $0.trSource = c } }
                    }
                }

                section("目标语言（翻译为）", more: $allTarget)
                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(targetMain + (allTarget ? targetMore : []), id: \.self) { c in
                        langButton(ReadOCR.name(c), on: vm.fx.trTarget == c) { vm.updateFX { $0.trTarget = c } }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Label("自动识别原文语言，日/韩/英漫画离线翻译", systemImage: "bolt.fill")
                    Text("本地翻译用系统自带的翻译，第一次使用某个语言时系统会提示下载语言包（之后完全离线）。翻译结果按页缓存，可在 设置 › 存储与缓存 › 阅读翻译缓存 清理。")
                        .foregroundStyle(.white.opacity(0.55))
                }
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))
                .labelStyle(GoldIconLabel())
            }
            .padding(20)
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .background { TimeMeshBackground().opacity(0.6) }
        .preferredColorScheme(.dark)
        .presentationDetents([.fraction(1/3), .large])
        .presentationBackground { ReadToolsSheetGlassBackground() }
    }

    private func section(_ t: String, more: Binding<Bool>?) -> some View {
        HStack {
            Text(t).font(.subheadline.weight(.semibold))
            Spacer()
            if let more {
                Button { more.wrappedValue.toggle() } label: {
                    HStack(spacing: 3) {
                        Text(more.wrappedValue ? "收起" : "全部语言")
                        Image(systemName: more.wrappedValue ? "chevron.up" : "chevron.right")
                    }
                    .font(.footnote).foregroundStyle(readGold)
                }
            }
        }
    }

    private func langButton(_ t: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 4) {
                Text(t).lineLimit(1).minimumScaleFactor(0.8)
                if on { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
            }
            .font(.subheadline.weight(on ? .semibold : .regular))
            .foregroundStyle(on ? readGold : .white)
            .frame(maxWidth: .infinity).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(on ? readGold.opacity(0.16) : .white.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(on ? readGold.opacity(0.85) : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
    }
}

private struct GoldIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) { configuration.icon.foregroundStyle(readGold); configuration.title }
    }
}

// MARK: - 操作与显示

struct ReadGestureSheet: View {
    @ObservedObject var vm: ReadComicVM
    @Environment(\.dismiss) private var dismiss
    @AppStorage("reading.comicWhiteBG") private var whiteBG = false
    @AppStorage("reading.keepAwake") private var keepAwake = true

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        Toggle("左右点按翻页", isOn: Binding(get: { vm.fx.tapTurn }, set: { v in vm.updateFX { $0.tapTurn = v } }))
                    } footer: {
                        Text("点屏幕中间呼出菜单；关掉后只能左右滑动翻页。分镜模式下点左右切换上一格 / 下一格。")
                    }
                    Section("背景") {
                        Picker("背景", selection: $whiteBG) {
                            Text("黑色").tag(false)
                            Text("白色").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                    Section {
                        Toggle("阅读时屏幕常亮", isOn: $keepAwake)
                    }
                }
                .glassRows()
            }
            .scrollContentBackground(.hidden)
            .background { TimeMeshBackground() }
            .navigationTitle("操作与显示")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .presentationDetents([.fraction(1/3), .large])
        .onChange(of: keepAwake) { _, v in UIApplication.shared.isIdleTimerDisabled = v }
    }
}

// MARK: - 1.23.248 墨与纸样式工具面板
// 三排等宽玻璃胶囊（32 高、12 号字）+ 页脚，外面一块无色透明玻璃背板（颜色只来自底下的漫画）。
// 选中 = 胶囊里多一层淡白；不用金色。

struct InkReaderChip: View {
    let title: String
    let icon: String?
    var on = false
    var trailing: String? = nil
    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.system(size: 12)) }
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            if let trailing { Image(systemName: trailing).font(.system(size: 10, weight: .semibold)) }
        }
        .foregroundStyle(on ? .white : .white.opacity(0.85))
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity).frame(height: 32)
        .background { if on { Capsule().fill(.white.opacity(0.24)) } }
        .overlay { Capsule().strokeBorder(.white.opacity(on ? 0.45 : 0.12), lineWidth: 0.8) }
        .contentShape(Capsule())
        .glass(in: Capsule(), interactive: true)
    }
}

struct InkReaderTools: View {
    @ObservedObject var vm: ReadComicVM
    var cruising: Bool
    var cruiseSec: Int
    var onFilter: () -> Void
    var onTranslate: () -> Void
    var onGesture: () -> Void
    var onCruise: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button { vm.setDirection(vm.isDouble ? "rtl2" : "rtl") } label: {
                    InkReaderChip(title: "日漫模式", icon: "arrow.left", on: vm.isRTL && !vm.isVertical)
                }
                Button { vm.setDirection(vm.isDouble ? "ltr2" : "ltr") } label: {
                    InkReaderChip(title: "美漫模式", icon: "arrow.right", on: !vm.isRTL && !vm.isVertical)
                }
                Button { vm.setDirection("vertical") } label: {
                    InkReaderChip(title: "条漫模式", icon: "arrow.down", on: vm.isVertical)
                }
            }
            HStack(spacing: 6) {
                Button { vm.updateFX { $0.enhance.toggle() } } label: { InkReaderChip(title: "画质增强", icon: "sparkles", on: vm.fx.enhance) }
                Button { vm.updateFX { $0.autoCrop.toggle() } } label: { InkReaderChip(title: "智能裁边", icon: "crop", on: vm.fx.autoCrop) }
                Button { vm.updateFX { $0.colorize.toggle() } } label: { InkReaderChip(title: "漫画上色", icon: "paintpalette", on: vm.fx.colorize) }
                Button(action: onFilter) { InkReaderChip(title: "滤镜", icon: "camera.filters", on: vm.fx.filter != "none") }
            }
            HStack(spacing: 6) {
                LockedMenu {
                    Button { vm.updateFX { $0.translate.toggle() } } label: {
                        Label(vm.fx.translate ? "关闭自动翻译" : "开启自动翻译", systemImage: vm.fx.translate ? "xmark.circle" : "character.bubble")
                    }
                    Button { vm.retranslateCurrent() } label: { Label("重新翻译本页", systemImage: "arrow.clockwise") }
                    Button { onTranslate() } label: { Label("翻译设置…", systemImage: "slider.horizontal.3") }
                } label: {
                    InkReaderChip(title: "翻译", icon: "character.bubble", on: vm.fx.translate, trailing: "chevron.down")
                }
                Button(action: onCruise) {
                    InkReaderChip(title: cruising ? "巡航中 \(cruiseSec)s" : "自动巡航", icon: cruising ? "pause.fill" : "play.fill", on: cruising)
                }
                Button {
                    if vm.isDouble { vm.setDirection(vm.isRTL ? "rtl" : "ltr") }
                    else { vm.setDirection(vm.isRTL ? "rtl2" : "ltr2") }
                } label: { InkReaderChip(title: "双页", icon: "book.pages", on: vm.isDouble) }
                    .disabled(vm.isVertical).opacity(vm.isVertical ? 0.4 : 1)
                LockedMenu {
                    Section("分镜") {
                        Button { vm.updateFX { $0.panel = "off" } } label: { Label("关闭", systemImage: vm.fx.panel == "off" ? "checkmark" : "xmark.circle") }
                        Button { vm.updateFX { $0.panel = "precise" } } label: { Label("精确（按格子）", systemImage: vm.fx.panel == "precise" ? "checkmark" : "square.grid.2x2") }
                        Button { vm.updateFX { $0.panel = "rough" } } label: { Label("粗略（按行平移）", systemImage: vm.fx.panel == "rough" ? "checkmark" : "rectangle.split.1x2") }
                    }
                    Button { onGesture() } label: { Label("翻页手势…", systemImage: "hand.tap") }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(vm.fx.panel != "off" ? 1 : 0.85))
                        .frame(width: 32, height: 32)
                        .background { if vm.fx.panel != "off" { Circle().fill(.white.opacity(0.24)) } }
                        .overlay { Circle().strokeBorder(.white.opacity(0.12), lineWidth: 0.8) }
                        .contentShape(Circle())
                        .glass(in: Circle(), interactive: true)
                }
                .accessibilityLabel("更多")
                .hit44(3)
            }
            HStack(spacing: 6) {
                Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(.white.opacity(0.7))
                Text(vm.fxRemembered ? "设置已为本书记住" : "本书使用默认设置").font(.caption).foregroundStyle(.white.opacity(0.8))
                Spacer(minLength: 4)
                Button { vm.applyFXToAll() } label: { Text("应用到所有书").font(.caption.weight(.medium)) }
                    .foregroundStyle(vm.fxRemembered ? .white : .white.opacity(0.4)).disabled(!vm.fxRemembered)
                Text("|").font(.caption).foregroundStyle(.white.opacity(0.3))
                Button { vm.resetFX() } label: { Text("恢复默认").font(.caption.weight(.medium)) }
                    .foregroundStyle(vm.fxRemembered ? .white : .white.opacity(0.4)).disabled(!vm.fxRemembered)
            }
            .padding(.horizontal, 2).padding(.top, 2)
        }
        .buttonStyle(.plain)
        .shadow(color: .black.opacity(0.3), radius: 6, y: 1)
    }
}

/// 工具面板 sheet 背景真清玻璃：iOS 26 Glass.clear 深色染色（玻璃在内容之下），旧系统回退 ultraThinMaterial
struct ReadToolsSheetGlassBackground: View {
    var body: some View {
        if #available(iOS 26.0, *) {
            Color.clear.glassEffect(Glass.clear.tint(Color.black.opacity(0.25)), in: Rectangle()).ignoresSafeArea()
        } else {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
        }
    }
}
