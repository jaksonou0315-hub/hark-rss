import SwiftUI
import AVKit
import UniformTypeIdentifiers

struct PlayerScreen: View {
    @StateObject private var vm = PlayerViewModel()
    @State private var showFileImporter = false
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()
                PlayerVideoSurface(player: vm.player)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { toggleControls() }

                DanmakuOverlay(
                    messages: vm.filteredDanmaku,
                    currentTime: vm.currentTime,
                    enabled: vm.danmakuEnabled,
                    style: vm.danmakuStyle,
                    opacity: vm.danmakuOpacity,
                    fontSize: vm.danmakuFontSize,
                    speed: vm.danmakuSpeed,
                    density: vm.danmakuVerticalDensity,
                    offset: vm.danmakuTimeOffset
                )
                .allowsHitTesting(false)

                SubtitleOverlay(
                    cue: vm.visibleSubtitle,
                    mode: vm.subtitleMode,
                    fontSize: vm.subtitleFontSize,
                    verticalOffset: vm.subtitleVerticalOffset
                )
                .allowsHitTesting(false)

                if vm.controlsVisible {
                    PlayerControlOverlay(vm: vm)
                        .transition(.opacity)
                }

                if vm.showAI {
                    Color.black.opacity(0.25)
                        .ignoresSafeArea()
                        .onTapGesture { withAnimation { vm.showAI = false } }
                    AIAssistantPanel(vm: vm)
                        .frame(width: min(410, geometry.size.width * 0.42))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }

                if let message = vm.statusMessage {
                    Text(message)
                        .font(.footnote)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 95)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .sheet(item: $vm.activeSheet) { sheet in
                PlayerSettingsSheet(vm: vm, sheet: sheet, showFileImporter: $showFileImporter)
                    .presentationDetents(sheet == .danmakuSearch || sheet == .subtitleSearch ? [.large] : [.medium, .large])
                    .presentationDragIndicator(.visible)
                    .preferredColorScheme(.dark)
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.plainText, .text],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first { vm.importSubtitle(url: url) }
                case .failure(let error):
                    vm.statusMessage = error.localizedDescription
                }
            }
            .onAppear { scheduleAutoHide() }
            .onDisappear {
                hideTask?.cancel()
                vm.player.pause()
            }
        }
        .ignoresSafeArea()
        .statusBarHidden()
        .preferredColorScheme(.dark)
    }

    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.22)) {
            vm.controlsVisible.toggle()
        }
        if vm.controlsVisible { scheduleAutoHide() }
    }

    private func scheduleAutoHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, !vm.showAI, vm.isPlaying else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                vm.controlsVisible = false
            }
        }
    }
}

struct PlayerVideoSurface: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }
    func updateUIView(_ uiView: PlayerLayerView, context: Context) {
        uiView.playerLayer.player = player
    }
}

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
