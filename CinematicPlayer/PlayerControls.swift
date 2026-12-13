import SwiftUI

private enum PlayerQuickPanel: String, Identifiable {
    case subtitles, audio, danmaku, more
    var id: String { rawValue }
}

struct PlayerControlOverlay: View {
    @ObservedObject var vm: PlayerViewModel
    @State private var panel: PlayerQuickPanel?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topTrailing) {
                LinearGradient(
                    colors: [.black.opacity(0.72), .clear, .black.opacity(0.76)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 16)
                    centerControls
                    Spacer(minLength: 18)
                    timeline
                    bottomBar
                }
                .padding(.horizontal, max(28, geo.size.width * 0.045))
                .padding(.top, 22)
                .padding(.bottom, 22)

                if let panel {
                    Color.black.opacity(0.12)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(.spring(response: 0.28)) { self.panel = nil } }
                        .zIndex(1)

                    quickPanel(panel, availableHeight: geo.size.height)
                        .frame(width: min(390, geo.size.width * 0.34))
                        .padding(.top, 78)
                        .padding(.trailing, max(28, geo.size.width * 0.045))
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                        .zIndex(2)
                }
            }
            .foregroundStyle(.white)
            .animation(.spring(response: 0.32, dampingFraction: 0.88), value: panel)
        }
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            Button {} label: {
                Image(systemName: "xmark")
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 42, height: 42)
                    .background(.ultraThinMaterial, in: Circle())
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(vm.movieTitle)
                    .font(.system(size: 18, weight: .semibold))
                Text("\(vm.episodeTitle)  ·  1080P")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.66))
            }

            HStack(spacing: 7) {
                Text("HDR")
                    .font(.system(size: 11, weight: .bold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(.white.opacity(0.16), in: Capsule())
                Text("Dolby")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
            }

            Spacer()

            topIcon("text.bubble", active: panel == .danmaku) { toggle(.danmaku) }
            topIcon("captions.bubble", active: panel == .subtitles) { toggle(.subtitles) }
            topIcon("waveform", active: panel == .audio) { toggle(.audio) }
            topIcon("gearshape", active: panel == .more) { toggle(.more) }
            topIcon("ellipsis") { vm.activeSheet = .videoInfo }
        }
    }

    private var centerControls: some View {
        HStack(spacing: 54) {
            Button { vm.skip(-10) } label: {
                Image(systemName: "gobackward.10")
                    .font(.system(size: 27, weight: .regular))
                    .frame(width: 58, height: 58)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.18)))
            }
            Button { vm.togglePlayback() } label: {
                Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 29, weight: .semibold))
                    .frame(width: 76, height: 76)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.32), lineWidth: 1))
                    .shadow(color: .black.opacity(0.22), radius: 18, y: 5)
            }
            Button { vm.skip(10) } label: {
                Image(systemName: "goforward.10")
                    .font(.system(size: 27, weight: .regular))
                    .frame(width: 58, height: 58)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.18)))
            }
        }
        .buttonStyle(.plain)
    }

    private var timeline: some View {
        HStack(spacing: 12) {
            Text(time(vm.currentTime))
            Slider(value: Binding(
                get: { vm.currentTime },
                set: { vm.seek(to: $0) }
            ), in: 0...max(vm.duration, 1))
            .tint(.white)
            Text(time(vm.duration))
        }
        .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
        .padding(.bottom, 8)
    }

    private var bottomBar: some View {
        HStack(spacing: 13) {
            Button {
                vm.setPlaybackRate(vm.playbackRate >= 2 ? 0.75 : vm.playbackRate + 0.25)
            } label: {
                Text(String(format: "%.2gx", vm.playbackRate))
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 54, height: 42)
                    .background(.ultraThinMaterial, in: Capsule())
            }

            Spacer(minLength: 12)

            bottomPill("captions.bubble", "字幕", selected: panel == .subtitles) { toggle(.subtitles) }
            bottomPill("text.bubble", "弹幕", selected: panel == .danmaku) { toggle(.danmaku) }
            bottomPill("sparkles", "AI 助手", selected: vm.showAI) {
                withAnimation(.spring(response: 0.35)) { vm.showAI.toggle() }
                panel = nil
            }
            bottomPill("list.bullet.rectangle", "选集") { vm.activeSheet = .episodes }
            bottomPill("aspectratio", "画面") { toggle(.more) }
            Spacer(minLength: 6)
            Button { vm.controlsVisible = false } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 42, height: 42)
                    .background(.ultraThinMaterial, in: Circle())
            }
        }
    }

    @ViewBuilder
    private func quickPanel(_ kind: PlayerQuickPanel, availableHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            switch kind {
            case .subtitles:
                panelHeader("选择字幕", subtitle: "字幕与翻译")
                if vm.subtitleTracks.isEmpty {
                    Text("当前片源没有读取到内封字幕")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.5))
                        .padding(.vertical, 12)
                } else {
                    ForEach(vm.subtitleTracks) { track in
                        panelRow(
                            "captions.bubble",
                            track.name,
                            detail: "\(track.language) · \(track.kind)",
                            selected: vm.selectedSubtitleTrackID == track.id
                        ) {
                            vm.selectSubtitleTrack(track)
                            panel = nil
                        }
                    }
                }
                panelDivider()
                panelRow("waveform", "AI 实时字幕", detail: vm.liveCaptionEnabled ? "已开启" : "关闭", selected: vm.liveCaptionEnabled) {
                    vm.liveCaptionEnabled.toggle()
                }
                panelRow("sparkles", "AI 翻译", detail: vm.translationMode == .ai ? "已选择" : "使用 AI 翻译", selected: vm.translationMode == .ai) {
                    vm.translationMode = vm.translationMode == .ai ? .off : .ai
                    vm.subtitleMode = .bilingual
                }
                panelRow("translate", "系统翻译", detail: vm.translationMode == .local ? "已选择" : "本地 / 系统翻译", selected: vm.translationMode == .local) {
                    vm.translationMode = vm.translationMode == .local ? .off : .local
                    vm.subtitleMode = .bilingual
                }
                panelRow("xmark.circle", "关闭字幕", detail: nil, selected: false) {
                    vm.selectSubtitleTrack(nil)
                    vm.subtitleMode = .original
                    panel = nil
                }
                panelDivider()
                panelSectionLabel("添加字幕")
                panelRow("magnifyingglass", "搜索字幕", detail: "在线字幕库") {
                    vm.activeSheet = .subtitleSearch
                    panel = nil
                }
                panelRow("externaldrive", "从网盘导入", detail: "连接你的网盘服务") {
                    vm.statusMessage = "请在网盘服务接入后配置导入入口"
                    panel = nil
                }
                panelRow("square.and.arrow.down", "从手机文件导入", detail: "SRT / VTT") {
                    vm.showSubtitleImporter = true
                    vm.activeSheet = .subtitles
                    panel = nil
                }
                panelDivider()
                panelRow("slider.horizontal.3", "字幕显示设置", detail: "字号、位置、延迟") {
                    vm.activeSheet = .subtitles
                    panel = nil
                }

            case .audio:
                panelHeader("音轨", subtitle: "选择片源提供的音频")
                panelRow("speaker.slash", "Disable", detail: "关闭音轨", selected: vm.selectedAudioTrackID == nil) {
                    vm.selectAudioTrack(nil)
                    panel = nil
                }
                if vm.audioTracks.isEmpty {
                    Text("正在读取音轨，或片源未提供可切换音轨")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.5))
                        .padding(.vertical, 12)
                } else {
                    ForEach(vm.audioTracks) { track in
                        panelRow(
                            "waveform",
                            track.name,
                            detail: track.language,
                            selected: vm.selectedAudioTrackID == track.id || (vm.selectedAudioTrackID == nil && track.isDefault)
                        ) {
                            vm.selectAudioTrack(track)
                            panel = nil
                        }
                    }
                }
                panelDivider()
                panelRow("info.circle", "音频与杜比信息", detail: "编码、声道、输出状态") {
                    vm.activeSheet = .videoInfo
                    panel = nil
                }

            case .danmaku:
                panelHeader("弹幕设置", subtitle: "只观看，不提供发送入口")
                Toggle("显示弹幕", isOn: $vm.danmakuEnabled)
                    .tint(.green)
                    .font(.system(size: 14))
                    .padding(.vertical, 12)
                panelRow("sparkles", "影院模式", detail: "轻量 · 沉浸", selected: vm.danmakuStyle == .cinematic) {
                    vm.danmakuStyle = .cinematic
                }
                panelRow("chart.bar", "经典模式", detail: "丰富 · 热闹", selected: vm.danmakuStyle == .classic) {
                    vm.danmakuStyle = .classic
                }
                panelDivider()
                panelRow("magnifyingglass", "搜索弹幕", detail: "按内容、用户和来源搜索") {
                    vm.searchDanmaku()
                    vm.activeSheet = .danmakuSearch
                    panel = nil
                }
                panelRow("slider.horizontal.3", "显示设置", detail: "速度、透明度、字号、屏蔽词") {
                    vm.activeSheet = .danmaku
                    panel = nil
                }

            case .more:
                panelHeader("播放设置", subtitle: "画面与播放信息")
                panelRow("aspectratio", "画面比例", detail: "跟随片源 / 填充 / 拉伸") {
                    vm.activeSheet = .display
                    panel = nil
                }
                panelRow("rectangle.on.rectangle", "画中画 / AirPlay", detail: "系统播放能力") {
                    vm.statusMessage = "请通过 AVKit 与系统路由控制接入"
                    panel = nil
                }
                panelRow("info.circle", "影音规格", detail: "HDR、Dolby、编码与分辨率") {
                    vm.activeSheet = .videoInfo
                    panel = nil
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(maxHeight: min(availableHeight - 110, 610), alignment: .top)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.38), radius: 28, y: 12)
    }

    private func panelHeader(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 17, weight: .semibold))
            Text(subtitle).font(.system(size: 11)).foregroundStyle(.white.opacity(0.48))
        }
        .padding(.bottom, 13)
    }

    private func panelSectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.42))
            .padding(.top, 10)
            .padding(.bottom, 4)
    }

    private func panelDivider() -> some View {
        Rectangle().fill(.white.opacity(0.11)).frame(height: 1).padding(.vertical, 8)
    }

    private func panelRow(
        _ icon: String,
        _ title: String,
        detail: String?,
        selected: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 24)
                    .foregroundStyle(selected ? .white : .white.opacity(0.82))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 14, weight: .medium))
                    if let detail {
                        Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.48))
                    }
                }
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .semibold))
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.32))
                }
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func topIcon(_ symbol: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .frame(width: 42, height: 42)
                .background(active ? AnyShapeStyle(.white.opacity(0.2)) : AnyShapeStyle(.ultraThinMaterial), in: Circle())
                .overlay(Circle().stroke(.white.opacity(active ? 0.34 : 0.14)))
        }
        .buttonStyle(.plain)
    }

    private func bottomPill(_ symbol: String, _ title: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(selected ? AnyShapeStyle(.white.opacity(0.22)) : AnyShapeStyle(.ultraThinMaterial), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(selected ? 0.32 : 0.16)))
        }
        .buttonStyle(.plain)
    }

    private func toggle(_ value: PlayerQuickPanel) {
        panel = panel == value ? nil : value
    }

    private func time(_ seconds: Double) -> String {
        let value = max(0, Int(seconds.isFinite ? seconds : 0))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}
