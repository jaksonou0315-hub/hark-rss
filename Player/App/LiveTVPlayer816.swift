import SwiftUI
import AVFoundation
import Combine
import MediaPlayer
import AVKit
import UserNotifications

// 816 IPTV 播放页（设计图口径）：16:9 直播画面 + 频道/节目信息 +
// 上下频道 + 收藏/节目单/线路。真播走系统 AVPlayer（HLS/MP4 等），
// RTSP/UDP 等系统不支持的流明说，不做假钮。独立播放状态，不碰
// 影视 PlayerController / 音乐 MusicPlayer，只经 PlaybackFocus 让位。

struct LivePlayer816: View {
    let channelID: String
    let listIDs: [String]
    var path871: Binding<[LiveRoute816]>? = nil   // 871 「完整节目单」推入 867 时间轴（两处导航栈传入）
    @ObservedObject private var store = IPTVStore.shared   // 839 播放页走 IPTVStore 门面（数据同 LiveTVStore816）
    @ObservedObject private var probe839 = StreamProbe.shared
    @State private var fullScreen839 = false
    @State private var reminders839: Set<String> = []
    @State private var reminderNote851: String? = nil   // 851 提醒失败原因提示
    @State private var stepNote933: String? = nil   // 933 单频道上下台提示
    @AppStorage("av.pip") private var pipEnabled851 = true   // 851 直播 PiP 跟随画中画设置
    @StateObject private var engine = LiveEngine816()
    @State private var currentID: String = ""
    @State private var lineIndex = 0
    @State private var snapshot818: LiveChannel816? = nil   // 818 播放中频道被刷新/删除时保留快照，不成孤儿
    @State private var resumeOnReturn818 = false            // 818 切 tab 离开时在播，回来自动重播
    @State private var tick818 = Date()                     // 818 节目进度每分钟推进
    @State private var inGuide875 = false                   // 875 H13 推入完整节目单期间不停止播放
    @State private var wasPlayingGuide875 = false           // 875 进节目单前在播，返回时无缝续播判定
    @State private var upcoming875: [LiveProgram816] = []   // 875 接下来列表缓存，body 不每帧扫 EPG
    @Environment(\.dismiss) private var dismiss

    private var channel: LiveChannel816? {
        store.channel(currentID.isEmpty ? channelID : currentID) ?? snapshot818
    }
    private var isFailed818: Bool { if case .failed = engine.state { return true }; return false }
    private var channelGone818: Bool {
        !currentID.isEmpty && store.channel(currentID) == nil && snapshot818 != nil
    }
    private var list: [LiveChannel816] { listIDs.compactMap { store.channel($0) } }

    var body: some View {
        GeometryReader { outer858 in
        // 891 iPad 横屏改左右分栏一屏放完（同音乐 890）：左视频+全部播放
        // 功能、右接下来；无节目单数据整栏居中不留空右栏，不再下滑找控件。
        // 手机与 iPad 竖屏/分屏原 ScrollView 单栏不变
        let wide891 = Device.isPad && outer858.size.width > outer858.size.height
            && outer858.size.width >= 900
        if wide891 {
            wideContent891(size: outer858.size)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    videoArea
                    if let c = channel { info(c) }
                    controls()
                    if let c = channel { programArea(c) }
                    Color.clear.frame(height: 90)
                }
                .padding(.horizontal, 20).padding(.top, 14)
                .frame(maxWidth: 900).frame(maxWidth: .infinity)
            }
        }
        }
        .background(LiveBG816().ignoresSafeArea())
        .foregroundStyle(.white)
        .navigationTitle(channel?.name ?? "直播")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)   // 839 播放页隐藏底栏
        .hidesPadBar979()   // 979 iPad 胶囊同藏
        // 872 退出全屏先把画面层仲裁切回竖屏页再关 cover，竖屏 host 立刻挂回
        // layer/drawable；onDismiss 兜底任何未走 onClose 的关闭路径
        .fullScreenCover(isPresented: $fullScreen839, onDismiss: { engine.setSurface872(.inline) }) {
            FullScreenLive839(engine: engine, title: channel?.name ?? "直播",
                              onRetry933: { playCurrent() }) {
                engine.setSurface872(.inline); fullScreen839 = false
            }
        }
        .dynamicTypeSize(.large)
        .overlay(alignment: .top) {
            if let stepNote933 {
                Text(stepNote933).font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(Capsule().fill(.black.opacity(0.65)))
                    .padding(.top, 60)
                    .onTapGesture { self.stepNote933 = nil }
                    .task(id: stepNote933) {
                        try? await Task.sleep(nanoseconds: 2_200_000_000)
                        if self.stepNote933 == stepNote933 { self.stepNote933 = nil }
                    }
            }
        }
        .alert("开播提醒", isPresented: reminderShown851) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(reminderNote851 ?? "")
        }
        .onAppear { playerAppear818() }
        .onReceive(NotificationCenter.default.publisher(for: .liveGuideHidden875)) { _ in guideHidden875() }
        .onDisappear { playerDisappear818() }
        .task { reminders839 = await LiveReminder839.reconcile875() }   // 875 H15 改时孤儿对账后读
        .onChange(of: tick818) { _, _ in refreshUpcoming875() }
        .onChange(of: currentID) { _, _ in refreshUpcoming875() }
        .onChange(of: store.programs) { _, _ in refreshUpcoming875() }
        .task { await tickLoop818() }
        .onChange(of: store.channels) { _, _ in channelsChanged818() }
    }

    // 891 iPad 横屏分栏：有接下来节目才分栏（upcoming875 真数据驱动）；
    // 左栏宽按右栏预留 340+间距算并封顶 760，视频 16:9 高+信息+控件
    // 一屏内放完（11 寸横屏左 760→视频 428+信息约100+控件90+间距36
    // ≈654 < 可用高约760）；右栏节目卡两列纵滚，页面本身不滚
    @ViewBuilder private func wideContent891(size: CGSize) -> some View {
        let hasNext891 = !upcoming875.isEmpty
        if hasNext891, let c = channel {
            let leftW891: CGFloat = min(880, size.width - 40 - 24 - 340,
                                        max(560, (size.height - 240) * 16 / 9))
            HStack(alignment: .top, spacing: 24) {
                leftColumn891(width: leftW891, channel: c, showPrograms: false)
                programAreaWide891(c)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 16)
            .frame(width: size.width, height: size.height, alignment: .top)
            .animation(.spring(response: 0.45, dampingFraction: 0.86), value: hasNext891)
        } else {
            // 无节目单数据：整个播放区居中，宽按可用高反推防超高
            // （信息+控件+接下来空态+间距预留约 330）
            let centerW891: CGFloat = min(900, size.width - 40,
                                          max(480, (size.height - 330) * 16 / 9))
            VStack {
                Spacer(minLength: 0)
                if let c = channel {
                    leftColumn891(width: centerW891, channel: c, showPrograms: true)
                } else {
                    videoArea.frame(width: centerW891)
                    controls(wide858: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .frame(width: size.width, height: size.height)
            .animation(.spring(response: 0.45, dampingFraction: 0.86), value: hasNext891)
        }
    }

    // 891 左栏/居中栏同一组：视频（含 LIVE/线路/PiP/AirPlay/全屏）+
    // 台名信息 + 上一台/播放/下一台/收藏；showPrograms 时带接下来空态
    // 与完整节目单入口（无数据居中态不丢入口）
    private func leftColumn891(width: CGFloat, channel c: LiveChannel816,
                               showPrograms: Bool) -> some View {
        // 894 恢复 891 顺序（视频→台名信息→控件），只把控件位置放好：
        // 视频下 16 接台名、台名下 20 接控件，控件 560 封顶居中
        // （controls wide858），整组在左栏垂直居中不沉底不贴边
        VStack(alignment: .leading, spacing: 0) {
            videoArea
            info(c).padding(.top, 16)
            controls(wide858: true).padding(.top, 20)
            if showPrograms { programArea(c).padding(.top, 18) }
        }
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .center)
    }

    // 891 右栏接下来：标题+完整节目单入口，节目卡两列纵滚（卡仍
    // 871 的 172 宽大卡+铃铛提醒，右栏约 370 起两列刚好）
    private func programAreaWide891(_ c: LiveChannel816) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("接下来").font(.system(size: 20, weight: .bold))
                Spacer()
                if path871 != nil {
                    Button {
                        wasPlayingGuide875 = engine.isPlaying || engine.state == .loading
                        inGuide875 = true
                        path871?.wrappedValue.append(.guide)
                    } label: {
                        Text("完整节目单 ›").font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("完整节目单")
                }
            }
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: [GridItem(.fixed(172), spacing: 14),
                                    GridItem(.fixed(172), spacing: 14)],
                          alignment: .leading, spacing: 18) {
                    ForEach(upcoming875, id: \.stableID818) { p in nextCard871(c, p) }
                }
                .padding(.bottom, 16)
            }
        }
    }

    // 878 编译修复：body 处理逻辑拆命名函数，防 type-check 超时
    private var reminderShown851: Binding<Bool> {
        Binding(get: { reminderNote851 != nil },
                set: { if !$0 { reminderNote851 = nil } })
    }

    private func playerAppear818() {
        refreshUpcoming875()
        engine.onStep818 = { step($0) }
        engine.onResumeRequest818 = { playCurrent() }
        engine.onLineChange818 = { lineIndex = $0 }
        if currentID.isEmpty {
            currentID = channelID; snapshot818 = store.channel(channelID); playCurrent()
        } else if inGuide875 {
            // 875 H13 从完整节目单返回：播放未中断就什么都不做（不重新缓冲）；
            // 节目单里开过别的台把本台暂停了、或引擎已死，才续播/重播
            inGuide875 = false
            if engine.isPlaying || engine.state == .loading {
                // 无缝续播中，不动
            } else if wasPlayingGuide875 {
                if engine.hasPlayer858 && !isFailed818 { engine.toggle() } else { playCurrent() }
            }
            wasPlayingGuide875 = false
        } else if resumeOnReturn818 {
            resumeOnReturn818 = false
            playCurrent()   // 818 切 tab 回来重播当前频道，播放键不再假死
        }
    }

    private func guideHidden875() {
        // 875 H13 在节目单里切 tab 离开：停播并记返回重播，不在别的 tab 后台出声
        guard inGuide875, !engine.isPiPActive839 else { return }
        inGuide875 = false
        resumeOnReturn818 = engine.isPlaying || engine.state == .loading
        engine.stop()
    }

    private func playerDisappear818() {
        if inGuide875 { return }   // 875 H13 只是推入节目单，播放不中断
        if engine.isPiPActive839 { return }   // 839 PiP 中离页不停止
        resumeOnReturn818 = engine.isPlaying || engine.state == .loading
        engine.stop()
    }

    private func tickLoop818() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 30_000_000_000)   // 839 节目进度 30 秒推进
            tick818 = Date()
        }
    }

    private func channelsChanged818() {
        // 818 刷新后 id 变了：按订阅+tvg+名找回同一频道；订阅被删则保留快照继续播
        guard !currentID.isEmpty, store.channel(currentID) == nil, let snap = snapshot818 else { return }
        if let hit = store.channels.first(where: {
            $0.subID == snap.subID && $0.tvgID == snap.tvgID && $0.name == snap.name
        }) {
            currentID = hit.id; snapshot818 = hit
        }
    }

    private var videoArea: some View {
        ZStack {
            Color.black
            if engine.usingVLC858 {
                LiveVLCView858(engine: engine)   // 858 无画兜底 VLC 画面
            } else if engine.player != nil {
                LiveSurface816(engine: engine)
            } else if let c = channel {
                LivePoster816(channel: c, big: true)
            }
            if engine.state == .loading {
                VStack(spacing: 8) {
                    ProgressView().tint(.white).scaleEffect(1.4)
                    Text("正在缓冲…").font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                }
                .padding(.horizontal, 20).padding(.vertical, 14)
                .background(RoundedRectangle(cornerRadius: 14).fill(.black.opacity(0.5)))
            }
            if case .failed(let msg) = engine.state {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 34)).foregroundStyle(.orange)
                    Text(msg).font(.system(size: 14))
                        .multilineTextAlignment(.center).padding(.horizontal, 24)
                    Button("重试") { playCurrent() }
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 22).frame(height: 42)
                        .background(Color.white, in: Capsule())
                }
            }
            VStack {
                HStack {
                    // 875 LIVE 只在真播放/缓冲时亮红；暂停显已暂停，失败/未播不冒充直播中
                    if engine.isPlaying || engine.state == .loading {
                        Text("● LIVE").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 12).frame(height: 26)
                            .background(Color.red, in: Capsule())
                    } else if engine.state == .paused {
                        Text("已暂停").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 12).frame(height: 26)
                            .background(Color.black.opacity(0.55), in: Capsule())
                    }
                    if let c = channel { lineMenu839(c) }
                    Spacer()
                }
                if let note858 = engine.fallbackNote858 {
                    // 858 切内核/无画兜底明说，不黑屏装播放中
                    Text(note858).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).frame(height: 22)
                        .background(Capsule().fill(.black.opacity(0.55)))
                        .padding(.top, 8)
                }
                Spacer()
            }
            .padding(14)
            VStack {
                Spacer()
                HStack(spacing: 8) {
                    Spacer()
                    // 851 失败态/无 player/设置关画中画时隐藏 PiP，不再点按静默无反应
                    // 858 VLC 兜底无 AVPlayerLayer：PiP/AirPlay 藏起不做假钮
                    if AVPictureInPictureController.isPictureInPictureSupported(),
                       pipEnabled851, engine.player != nil, !isFailed818, !engine.usingVLC858 {
                        videoIcon839("pip.enter") { engine.startPiP839() }
                    }
                    if !engine.usingVLC858, engine.player != nil, !isFailed818 {
                        LiveAirPlay839().frame(width: 32, height: 32)
                            .background(Circle().fill(.black.opacity(0.45)))
                    }
                    videoIcon839("arrow.up.left.and.arrow.down.right") { engine.setSurface872(.fullScreen); fullScreen839 = true }
                }
            }
            .padding(10)
        }
        // 875 双击改 simultaneous 不吞内层钮（PiP/全屏/线路/重试）；上下滑换台须
        // 纵向占绝对主导且幅度够，斜滚页面不再误换台；失败态不换台（重试钮优先）
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            engine.setSurface872(.fullScreen); fullScreen839 = true
        })
        .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { v in   // 839 上下滑换台
            guard !isFailed818 else { return }
            let h = v.translation.height, w = v.translation.width
            guard abs(h) > 70, abs(h) > abs(w) * 2 else { return }
            step(h < 0 ? 1 : -1)
        })
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
    }

    // 839 线路菜单：延迟点+毫秒、重新测速（单线路也显示延迟）
    private func lineMenu839(_ c: LiveChannel816) -> some View {
        let urls = c.urls.compactMap { URL(string: $0) }
        return Menu {
            ForEach(c.urls.indices, id: \.self) { i in
                Button { lineIndex = i; playCurrent() } label: {
                    Label("线路 \(i + 1) · \(URL(string: c.urls[i]).flatMap { probe839.health($0)?.label } ?? "未测")",
                          systemImage: i == lineIndex ? "checkmark" : "antenna.radiowaves.left.and.right")
                }
            }
            Button { probe839.retestAll(urls) } label: {
                Label("重新测速", systemImage: "arrow.clockwise")
            }
        } label: {
            let h = c.urls.indices.contains(lineIndex)
                ? URL(string: c.urls[lineIndex]).flatMap { probe839.health($0) } : nil
            HStack(spacing: 5) {
                Circle().fill(h?.color ?? .gray).frame(width: 6, height: 6)
                Text("线路 \(lineIndex + 1) · \(h?.label ?? "···")")
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                if c.urls.count > 1 { Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)) }
            }
            .foregroundStyle(.white)
            .padding(.leading, 8).padding(.trailing, 10).frame(height: 22)
            .background(Capsule().fill(.black.opacity(0.45)))
            .contentShape(Capsule())
        }
    }
    private func videoIcon839(_ name: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: name).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white).frame(width: 32, height: 32)
                .background(Circle().fill(.black.opacity(0.45)))
        }.buttonStyle(.plain)
    }

    private func info(_ c: LiveChannel816) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                LivePoster816(channel: c, big: false)
                    .frame(width: 58, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(c.name).font(.system(size: 28, weight: .bold)).lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            if channelGone818 {
                Text("该频道已从订阅中移除，当前播放不受影响，切频道后无法再回来")
                    .font(.system(size: 12.5)).foregroundStyle(.orange)
            }
            let nn = store.nowNext(for: c, at: tick818)
            if let now = nn.now {
                Text("\(now.title) · \(LiveFmt816.time(now.start))–\(LiveFmt816.time(now.stop))")
                    .font(.system(size: 14.5)).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.25))
                        Capsule().fill(Color.red)
                            .frame(width: g.size.width * min(1, max(0,
                                tick818.timeIntervalSince(now.start) /
                                max(1, now.stop.timeIntervalSince(now.start)))))
                    }
                }.frame(height: 5).padding(.top, 4)
                HStack {
                    Text("已播 \(LiveFmt816.minutes839(tick818.timeIntervalSince(now.start)))")
                    Spacer()
                    Text("还剩 \(LiveFmt816.minutes839(now.stop.timeIntervalSince(tick818)))")
                }
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
            } else {
                Text(c.group).font(.system(size: 14.5)).foregroundStyle(.white.opacity(0.75))
            }
        }
    }

    private func controls(wide858: Bool = false) -> some View {
        // 858 iPad 横屏控件收拢居中 560，不随 1120 宽散开；手机不变
        HStack(alignment: .top) {
            ctl839("backward.fill", "上一台") { step(-1) }
            Spacer()
            Button { if !engine.hasPlayer858 || isFailed818 { playCurrent() } else { engine.toggle() } } label: {
                // 933 加载中显暂停意图（点按暂停缓冲），不再显播放装没在播
                Image(systemName: engine.isPlaying || engine.state == .loading ? "pause.fill" : "play.fill")
                    .font(.system(size: 28, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 72, height: 72)
                    .background(Color.white, in: Circle())
            }.buttonStyle(.plain).offset(y: -8)
            .accessibilityLabel(engine.isPlaying || engine.state == .loading ? "暂停" : "播放")
            Spacer()
            ctl839("forward.fill", "下一台") { step(1) }
            Spacer()
            if let c = channel {
                ctl839(store.favorites.contains(c.id) ? "heart.fill" : "heart", "收藏") {
                    store.toggleFavorite(c)
                }
            }
        }
        .frame(maxWidth: wide858 ? 560 : .infinity)
        .frame(maxWidth: .infinity)
    }
    private func ctl839(_ icon: String, _ title: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 56, height: 56)
                    .background(Circle().fill(.white.opacity(0.08)))
                    .overlay(Circle().strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
                Text(title).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
            }.frame(width: 72)
        }.buttonStyle(.plain).accessibilityLabel(title)
    }

    // 871 接下来改横滑大卡（用户确认 v8 预览）：上半部分原样，
    // 只换下半部分。卡 172 宽、图 104 高圆角 16、间距 14、第三张露头。
    private func refreshUpcoming875() {
        guard let c = channel else { upcoming875 = []; return }
        // 871 跨午夜也取得到：未来 48 小时内接下来 10 个真实节目
        upcoming875 = Array(store.programs867(for: c, from: tick818,
                                              to: tick818.addingTimeInterval(48 * 3600))
            .filter { $0.start > tick818 }
            .sorted { $0.start < $1.start }
            .prefix(10))
    }
    @ViewBuilder private func programArea(_ c: LiveChannel816) -> some View {
        let upcoming = upcoming875
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("接下来").font(.system(size: 20, weight: .bold))
                Spacer()
                if path871 != nil {
                    Button {
                        wasPlayingGuide875 = engine.isPlaying || engine.state == .loading
                        inGuide875 = true   // 875 H13 先标记再推入，onDisappear 不停播
                        path871?.wrappedValue.append(.guide)
                    } label: {
                        Text("完整节目单 ›").font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("完整节目单")
                }
            }
            if upcoming.isEmpty {
                Text("这个频道没有节目单数据").font(.system(size: 13.5))
                    .foregroundStyle(.white.opacity(0.6))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(upcoming, id: \.stableID818) { p in nextCard871(c, p) }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.horizontal, -20)   // 871 横滑贴边，首卡与页面边距 20 对齐
            }
        }
    }
    private func nextCard871(_ c: LiveChannel816, _ p: LiveProgram816) -> some View {
        let rid = LiveReminder839.id(c.id, p)
        let reminded = reminders839.contains(rid)
        return VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                LivePoster816(channel: c, big: false, program847: p)
                    .frame(width: 172, height: 104)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                Text(countdown871(p.start)).font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9).frame(height: 24)
                    .background(Capsule().fill(.black.opacity(0.6)))
                    .padding(8)
            }
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    Text(LiveFmt816.time(p.start)).font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.6))
                }
                Spacer(minLength: 0)
                Button { toggleReminder871(c, p) } label: {
                    Image(systemName: reminded ? "bell.fill" : "bell")
                        .font(.system(size: 16))
                        .foregroundStyle(reminded
                            ? Color(red: 1, green: 0.70, blue: 0.36) : .white.opacity(0.6))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                .accessibilityLabel(reminded ? "取消开播提醒" : "开播提醒")
                .offset(y: -8)
            }
            .frame(width: 172)
        }
        .frame(width: 172)
        // 875 H14 整卡手势删除：原整卡 onTap 与内嵌铃铛 Button 双触发（一开一关抵消），只留铃铛钮
    }
    /// 871 倒计时胶囊文案：按真实开播时间，tick818 每 30 秒推进自动更新
    private func countdown871(_ start: Date) -> String {
        let mins = max(1, Int(ceil(start.timeIntervalSince(tick818) / 60)))
        if mins < 60 { return "\(mins) 分钟后" }
        let h = mins / 60, m = mins % 60
        return m == 0 ? "\(h) 小时后" : "\(h) 小时 \(m) 分后"
    }
    private func toggleReminder871(_ c: LiveChannel816, _ p: LiveProgram816) {
        let rid = LiveReminder839.id(c.id, p)
        Task {
            if reminders839.contains(rid) {
                LiveReminder839.cancel(rid); reminders839.remove(rid)
            } else if let why = await LiveReminder839.schedule851(rid, channel: c.name, item: p) {
                reminderNote851 = why   // 851 失败明说（权限/已过期/系统），不静默
            } else {
                reminders839.insert(rid)
            }
        }
    }

    private func step(_ d: Int) {
        // 818 hero/收藏等不在传入分组时回退全频道列表，上下频道不再假死
        var l = list
        if !l.contains(where: { $0.id == currentID }) { l = store.visibleChannels830 }   // 830 上下频道只在启用源里切
        guard !l.isEmpty else { stepNote933 = "没有可切换的频道"; return }
        // 933 只有一个频道时上下台不再重播本台
        guard l.count > 1 else { stepNote933 = "只有一个频道，无法切换"; return }
        let i = l.firstIndex(where: { $0.id == currentID }) ?? (d > 0 ? -1 : 0)
        let n = (i + d + l.count) % l.count
        currentID = l[n].id
        snapshot818 = l[n]
        // 839 换台先挑已测最快线路，没测过从线路 1 起
        lineIndex = StreamProbe.shared.bestIndex839(l[n].urls.compactMap { URL(string: $0) }) ?? 0
        playCurrent()
    }
    private func playCurrent() {
        guard let c = channel else { return }
        snapshot818 = c
        c.urls.compactMap { URL(string: $0) }.forEach { probe839.request($0) }   // 839 全线路测速
        if store.channel(c.id) != nil { store.markRecent(c) }
        engine.play(c, line: lineIndex, programTitle818: store.nowNext(for: c, at: tick818).now?.title)
    }
}

@MainActor
final class LiveEngine816: NSObject, ObservableObject, AVPictureInPictureControllerDelegate {
    enum State816: Equatable { case idle, loading, playing, paused, failed(String) }
    @Published var state: State816 = .idle
    @Published var player: AVPlayer?
    @Published private(set) var isPiPActive839 = false
    // 858 有声无画兜底：系统内核解不了视频时切现有 VLCEngine 播同一线路
    @Published private(set) var usingVLC858 = false
    @Published private(set) var fallbackNote858: String? = nil
    private var vlc858: VLCEngine?
    private var vlcPoll858: Task<Void, Never>?
    private var noVideoTask858: Task<Void, Never>?
    var hasPlayer858: Bool { player != nil || usingVLC858 }
    var vlcView858: UIView? { vlc858?.view }
    let layer839 = AVPlayerLayer()          // 839 引擎持有画面层，PiP 与页面共用同一层
    // 872 画面层单主人仲裁：竖屏页与全屏 cover 各有一个 host 抢同一 layer/
    // VLC drawable，旧实现靠 updateUIView 谁后跑谁赢，退出全屏时全屏 host
    // 后更新把层抢回即将销毁的 cover，竖屏黑屏。现由引擎声明当前主人，
    // 只有主人 host 能挂层，非主人只放引用不抢；切换经 @Published 通知两边。
    enum LiveSurfaceRole872 { case inline, fullScreen }
    @Published private(set) var activeSurface872: LiveSurfaceRole872 = .inline
    private(set) var surfaceSwitchAt872 = Date.distantPast
    private var surfaceHosts875: Set<LiveSurfaceRole872> = []   // 875 H16 当前真挂着的 host
    private var surfaceWatchdog875: Task<Void, Never>?
    func setSurface872(_ role: LiveSurfaceRole872) {
        surfaceSwitchAt872 = Date()
        if activeSurface872 != role { activeSurface872 = role }
        else { objectWillChange.send() }   // 875 H16 同角色也强制 host 复查挂层，不空操作残留黑屏
        surfaceWatchdog875?.cancel()
        guard role == .fullScreen else { return }
        // 875 H16 全屏 cover 若没真呈现（呈现冲突等），竖屏 host 已放层会黑屏封死：
        // 2 秒内无全屏 host 挂上就仲裁回竖屏，画面恢复
        surfaceWatchdog875 = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, !Task.isCancelled, self.activeSurface872 == .fullScreen,
                  !self.surfaceHosts875.contains(.fullScreen) else { return }
            self.activeSurface872 = .inline
            self.surfaceSwitchAt872 = Date()
        }
    }
    /// 875 H16 host 挂/卸登记；全屏 host 被拆（cover 已关）而仲裁还停在全屏时立即回竖屏
    func noteSurfaceHost875(_ role: LiveSurfaceRole872, attached: Bool) {
        if attached { surfaceHosts875.insert(role) } else { surfaceHosts875.remove(role) }
        if !attached, role == .fullScreen, activeSurface872 == .fullScreen {
            surfaceWatchdog875?.cancel()
            activeSurface872 = .inline
            surfaceSwitchAt872 = Date()
        }
    }
    private var pip839: AVPictureInPictureController?
    var isPlaying: Bool { state == .playing }
    /// 820 失败态（PlaybackFocus 失败释放后遥控放行判定）
    var isFailed820: Bool { if case .failed = state { return true }; return false }
    /// 820 统一失败出口：置失败态 + 停卡死计时 + 释放 PlaybackFocus 并清 NowPlaying，
    /// 不再占着锁屏/遥控让别的播放者被挡；重播走 playCurrent 重新 claim
    private func fail820(_ msg: String) {
        stopPiP875()   // 875 H16 失败清 PiP 窗与状态，不留黑窗
        cancelStall818()
        noVideoTask858?.cancel(); vlcPoll858?.cancel()
        vlc858?.stop(); vlc858 = nil; usingVLC858 = false; fallbackNote858 = nil
        state = .failed(msg)
        PlaybackFocus.shared.releaseLive(self)
    }
    /// 818 锁屏上下频道 / 播放键无 player 时回调页面（切频道、重播当前频道）
    var onStep818: ((Int) -> Void)?
    var onResumeRequest818: (() -> Void)?
    var onLineChange818: ((Int) -> Void)?
    private var statusSub: AnyCancellable?
    private var timeSub: AnyCancellable?
    private var bufferSub: AnyCancellable?
    private var keepUpSub: AnyCancellable?
    private var channel818: LiveChannel816?
    private var line818 = 0
    private var programTitle818: String?
    private var triedLines818: Set<Int> = []
    private var stallTask818: Task<Void, Never>?
    private var artworkCache818: [String: MPMediaItemArtwork] = [:]

    private static weak var currentEngine875: LiveEngine816?
    func play(_ c: LiveChannel816, line: Int, programTitle818: String? = nil) {
        // 875 H13 节目单里开新台：旧播放页引擎还在栈下，先暂停它防双播（返回时续播）
        if let prev = Self.currentEngine875, prev !== self { prev.pauseForFocus818() }
        Self.currentEngine875 = self
        triedLines818 = []
        self.programTitle818 = programTitle818
        start818(c, line: line)
    }

    private func start818(_ c: LiveChannel816, line: Int) {
        Self.currentEngine875 = self
        stop(keepState: true)
        fallbackNote858 = nil
        channel818 = c
        let idx = min(max(0, line), max(0, c.urls.count - 1))
        line818 = idx
        triedLines818.insert(idx)
        guard c.urls.indices.contains(idx), let url = URL(string: c.urls[idx]) else {
            fail820("这个频道没有可用的播放地址"); return
        }
        let scheme = (url.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https" else {
            // 858 RTSP/UDP 等系统内核不支持的流直接走 VLC 内核，不再只报错
            startVLC858(url, note: "已切 VLC 内核播放 \(scheme.uppercased()) 流")
            return
        }
        PlaybackFocus.shared.claimLive(self)   // 818 独立 live owner：暂停音乐/视频/朗读，遥控归直播
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        p.automaticallyWaitsToMinimizeStalling = true
        p.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible   // 818 锁屏/后台继续出声
        player = p
        layer839.player = p
        layer839.videoGravity = .resizeAspect
        state = .loading
        statusSub = item.publisher(for: \.status).sink { [weak self] (s: AVPlayerItem.Status) in
            Task { @MainActor in
                guard let self, self.player === p else { return }
                switch s {
                case .readyToPlay:
                    if self.state == .loading { self.state = .playing; self.updateNowPlaying818() }
                    self.armNoVideo858(item: item, p: p)   // 858 有声无画检测
                case .failed:
                    // 818 主线失败自动切备线，备线都试完才报错
                    if !self.tryNextLine818() {
                        self.fail820("播放失败：\(item.error?.localizedDescription ?? "流不可用或格式不受支持")")
                    }
                default: break
                }
            }
        }
        timeSub = p.publisher(for: \.timeControlStatus).sink { [weak self] (s: AVPlayer.TimeControlStatus) in
            Task { @MainActor in
                guard let self, self.player === p else { return }
                if s == .playing { self.state = .playing; self.cancelStall818(); self.updateNowPlaying818() }
                else if s == .waitingToPlayAtSpecifiedRate, self.state == .playing || self.state == .loading {
                    self.state = .loading   // 818 缓冲中显示转圈
                    self.armStall818()
                } else if s == .paused, self.state == .playing || self.state == .loading {
                    self.state = .paused; self.updateNowPlaying818()
                }
            }
        }
        bufferSub = item.publisher(for: \.isPlaybackBufferEmpty).sink { [weak self] (empty: Bool) in
            Task { @MainActor in
                guard let self, self.player === p, empty,
                      self.state == .playing || self.state == .loading else { return }
                self.state = .loading
                self.armStall818()
            }
        }
        keepUpSub = item.publisher(for: \.isPlaybackLikelyToKeepUp).sink { [weak self] (ok: Bool) in
            Task { @MainActor in
                guard let self, self.player === p, ok, self.state == .loading,
                      p.timeControlStatus != .paused else { return }
                self.state = .playing; self.cancelStall818(); self.updateNowPlaying818()
            }
        }
        armStall818()
        updateNowPlaying818()
        p.play()
    }

    /// 818 卡住 15 秒自动切下一条未试备线；无备线则报错可重试，不无限转圈
    private func armStall818() {
        stallTask818?.cancel()
        stallTask818 = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)   // 839 卡 6 秒自动换线路
            guard let self, !Task.isCancelled, self.state == .loading else { return }
            if !self.tryNextLine818() {
                self.fail820("直播流长时间无数据，点重试或换一条线路")
            }
        }
    }
    private func cancelStall818() { stallTask818?.cancel(); stallTask818 = nil }

    /// 858 有声无画检测 + 875 H19 双向误判修正：
    /// 旧实现 ready 后固定 3+2 秒判一次——暂停/缓冲时 timeControlStatus 非 playing
    /// 直接放行永不复检（漏检黑屏有声）；纯音频流无视频轨被误切 VLC 再被判无画换线；
    /// 全屏迁移瞬时 isReadyForDisplay 假。改：轮询累计「真播放秒数」，满 4 秒才判；
    /// 有画（presentationSize 非零或层就绪）立即放行；资产无视频轨=纯音频线路，
    /// 明说只有音频不切内核；有视频轨却始终无画才切 VLC。
    private func armNoVideo858(item: AVPlayerItem, p: AVPlayer) {
        noVideoTask858?.cancel()
        noVideoTask858 = Task { @MainActor [weak self] in
            var playingSecs875 = 0.0
            var waited875 = 0.0
            while waited875 < 60 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                waited875 += 1
                guard let self, !Task.isCancelled, self.player === p, !self.usingVLC858 else { return }
                if item.presentationSize != .zero || self.layer839.isReadyForDisplay { return }
                guard p.timeControlStatus == .playing else { continue }   // 暂停/缓冲不累计、不判
                playingSecs875 += 1
                guard playingSecs875 >= 4 else { continue }
                // 全屏进出迁移宽限：切换后 2 秒内不判，下一轮再看
                if Date().timeIntervalSince(self.surfaceSwitchAt872) < 2 { continue }
                let videoTracks875 = (try? await item.asset.loadTracks(withMediaType: .video)) ?? []
                guard self.player === p, !self.usingVLC858 else { return }
                if item.presentationSize != .zero || self.layer839.isReadyForDisplay { return }
                if videoTracks875.isEmpty {
                    // 纯音频线路：系统内核出声正常，不切 VLC、不换线，明说无画面
                    if self.fallbackNote858 == nil { self.fallbackNote858 = "该线路只有音频，没有画面" }
                    return
                }
                guard let c = self.channel818, c.urls.indices.contains(self.line818),
                      let url = URL(string: c.urls[self.line818]) else { return }
                self.startVLC858(url, note: "系统内核无画面，已切 VLC 内核")
                return
            }
        }
    }

    /// 858 VLC 兜底播同一线路；VLC 也起不来/仍无画则自动换下一条线路，
    /// 线路试完明说失败。DRM 加密流、需特定 UA/Referer 鉴权的流仍可能不支持。
    private func startVLC858(_ url: URL, note: String) {
        guard let c = channel818 else { return }
        // 875 H16 PiP 中切 VLC：小窗绑的是 AVPlayerLayer，VLC 无此层，
        // 不关窗小窗变黑且状态残留（离页还因 isPiPActive 不停播）。关窗+明说。
        let pipWasOn875 = isPiPActive839 || (pip839?.isPictureInPictureActive ?? false)
        if pipWasOn875 { stopPiP875() }
        PlaybackFocus.shared.claimLive(self)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        noVideoTask858?.cancel(); cancelStall818()
        statusSub?.cancel(); timeSub?.cancel(); bufferSub?.cancel(); keepUpSub?.cancel()
        player?.pause(); player = nil; layer839.player = nil
        vlc858?.stop()
        let v = VLCEngine()
        vlc858 = v
        usingVLC858 = true
        fallbackNote858 = pipWasOn875 ? note + "，画中画已关闭（VLC 内核不支持）" : note
        state = .loading
        v.open(PlayableMedia(url: url, title: c.name, resumeKey: "live858.\(c.id)"))
        vlcPoll858?.cancel()
        // 875 H19+Medium：VLC 慢出画容忍到真播放后 15 秒（旧 6 秒误换线）；
        // 出画后不退场，持续监控 error/ended/长时间缓冲/画面消失，不假播。
        // 用户暂停（state=.paused）时只等恢复，不判死。
        vlcPoll858 = Task { @MainActor [weak self] in
            var playingNoPic875 = 0.0
            var buffering875 = 0.0
            var sawPicture875 = false
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, self.usingVLC858, self.vlc858 === v else { return }
                if v.state == .error || v.state == .ended {
                    if !self.tryNextLine818() {
                        self.fail820("这条线路系统与 VLC 内核都打不开，点重试或换一条线路")
                    }
                    return
                }
                if self.state == .paused { buffering875 = 0; continue }
                if v.isPlaying {
                    buffering875 = 0
                    if self.state == .loading { self.state = .playing; self.updateNowPlaying818() }
                    if v.player.videoSize != .zero {
                        sawPicture875 = true
                        playingNoPic875 = 0
                    } else {
                        playingNoPic875 += 1
                        // 出画前给足 15 秒慢首帧；出画后画面消失 10 秒才判
                        if playingNoPic875 >= (sawPicture875 ? 10 : 15) {
                            if !self.tryNextLine818() {
                                self.fail820("这条线路只有声音没有画面，点重试或换一条线路")
                            }
                            return
                        }
                    }
                } else {
                    // 打开/缓冲中：25 秒无进展才换线（旧总时限 12 秒慢流误杀）
                    buffering875 += 1
                    if self.state == .playing { self.state = .loading }
                    if buffering875 >= 25 {
                        if !self.tryNextLine818() {
                            self.fail820("直播流长时间无数据，点重试或换一条线路")
                        }
                        return
                    }
                }
            }
        }
    }
    @discardableResult
    private func tryNextLine818() -> Bool {
        guard let c = channel818 else { return false }
        // 839 备线挑已测最快的，没测过按顺序
        let urls = c.urls.compactMap { URL(string: $0) }
        guard let next = StreamProbe.shared.bestIndex839(urls, excluding: triedLines818)
            ?? c.urls.indices.first(where: { !triedLines818.contains($0) }) else { return false }
        onLineChange818?(next)
        start818(c, line: next)
        return true
    }

    func toggle() {
        Self.currentEngine875 = self   // 875 续播登记为当前引擎，后开新台才暂停得到它
        // 820 失败 item 的 player 还在但已死：toggle 只会假死，走重播当前频道（同页内播放键口径）
        if isFailed820 { onResumeRequest818?(); return }
        if usingVLC858, let v = vlc858 {   // 858 VLC 兜底时播放键真控 VLC
            // 983 按意图态判（同 AV 路径 waiting 也算在播）：缓冲中
            // v.isPlaying=false，原走 play 分支暂停不了、缓冲完照样播，
            // 且 state 乐观置 .playing 假播。暂停走 state，恢复置
            // .loading 等轮询真出画再转 .playing。
            if state == .playing || state == .loading {
                v.pause(); state = .paused
            } else {
                PlaybackFocus.shared.claimLive(self)
                try? AVAudioSession.sharedInstance().setActive(true)
                v.play(); state = .loading
            }
            updateNowPlaying818(); return
        }
        guard let p = player else { onResumeRequest818?(); return }   // 818 无 player 时重播，不假死
        if p.timeControlStatus == .playing || p.timeControlStatus == .waitingToPlayAtSpecifiedRate {
            p.pause(); state = .paused; cancelStall818(); updateNowPlaying818()
        } else {
            PlaybackFocus.shared.claimLive(self)
            try? AVAudioSession.sharedInstance().setActive(true)
            p.play(); state = .loading; armStall818(); updateNowPlaying818()
        }
    }
    /// 818 被别的播放者 claim / 中断 / 锁屏暂停时让位（保留 player，可恢复）
    func pauseForFocus818() {
        guard state == .playing || state == .loading else { return }
        if usingVLC858 { vlc858?.pause() } else { player?.pause() }
        state = .paused; cancelStall818(); updateNowPlaying818()
    }
    func resumeFromFocus818() {
        guard PlaybackFocus.shared.owner == .live else { return }
        if !hasPlayer858 || isFailed820 { onResumeRequest818?() } else if state == .paused { toggle() }
    }
    func remotePlay818() {
        // 820 锁屏播放键对失败 item 重播当前频道，不 toggle 死 item
        if !hasPlayer858 || isFailed820 { onResumeRequest818?() }
        else if state == .paused { toggle() }
    }
    func remoteToggle818() { toggle() }

    /// 818 锁屏/控制中心信息：频道名 + 当前节目 + LIVE 标记 + logo 封面
    private func updateNowPlaying818() {
        guard PlaybackFocus.shared.owner == .live, let c = channel818 else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: programTitle818 ?? c.name,
            MPMediaItemPropertyArtist: c.name,
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: state == .playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        if let art = artworkCache818[c.logo] { info[MPMediaItemPropertyArtwork] = art }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = state == .playing ? .playing : .paused
        loadArtwork818(c)
    }
    private func loadArtwork818(_ c: LiveChannel816) {
        guard artworkCache818[c.logo] == nil, let url = LiveFmt816.logoURL818(c.logo) else { return }
        Task { @MainActor [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let img = UIImage(data: data), let self else { return }
            let art = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
            self.artworkCache818[c.logo] = art
            if self.channel818?.id == c.id { self.updateNowPlaying818() }
        }
    }

    // 839 画中画：后台模式 audio 已在 Info.plist，PiP 控制器绑引擎画面层
    func startPiP839() {
        // 851 失败态/设置关画中画不启动（入口已隐藏，此处兜底防静默假开）
        guard AVPictureInPictureController.isPictureInPictureSupported(), player != nil,
              !isFailed820, !usingVLC858,
              UserDefaults.standard.object(forKey: "av.pip") as? Bool ?? true else { return }
        if pip839 == nil {
            pip839 = AVPictureInPictureController(playerLayer: layer839)
            pip839?.delegate = self
            pip839?.canStartPictureInPictureAutomaticallyFromInline = true
        }
        pip839?.startPictureInPicture()
    }
    /// 875 H16 关 PiP 并清状态（切 VLC/失败/离页共用），不留黑窗与残留 active
    func stopPiP875() {
        if pip839?.isPictureInPictureActive == true { pip839?.stopPictureInPicture() }
        isPiPActive839 = false
    }
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ c: AVPictureInPictureController) {
        Task { @MainActor in self.isPiPActive839 = true }
    }
    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) {
        Task { @MainActor in self.isPiPActive839 = false }
    }

    func stop(keepState: Bool = false) {
        if !keepState { stopPiP875() }   // 875 H16 离页停播同步关 PiP 窗
        cancelStall818()
        noVideoTask858?.cancel(); vlcPoll858?.cancel()
        vlc858?.stop(); vlc858 = nil; usingVLC858 = false
        if !keepState { fallbackNote858 = nil }
        statusSub?.cancel(); timeSub?.cancel(); bufferSub?.cancel(); keepUpSub?.cancel()
        player?.pause()
        player = nil
        if !keepState { layer839.player = nil }
        if !keepState {
            state = .idle
            channel818 = nil
            PlaybackFocus.shared.releaseLive(self)
            PlaybackFocus.shared.clearLive820(self)   // 820 离页清失败态保留的遥控引用
        }
    }
}

struct LiveSurface816: UIViewRepresentable {
    @ObservedObject var engine: LiveEngine816
    var role872: LiveEngine816.LiveSurfaceRole872 = .inline   // 872 本 host 的仲裁身份
    func makeUIView(context: Context) -> LayerHost839 {
        let v = LayerHost839()
        v.engine875 = engine; v.role875 = role872
        if engine.activeSurface872 == role872 {
            v.attach872(engine.layer839); engine.noteSurfaceHost875(role872, attached: true)
        }
        return v
    }
    func updateUIView(_ v: LayerHost839, context: Context) {
        // 872 只有当前主人挂层；非主人只放引用，绝不把层从主人 host 抢走
        if engine.activeSurface872 == role872 {
            v.attach872(engine.layer839); engine.noteSurfaceHost875(role872, attached: true)
        } else { v.release872() }
    }
    static func dismantleUIView(_ v: LayerHost839, coordinator: ()) {
        // 875 H16 host 被拆登记；全屏 host 拆掉即仲裁回竖屏（不依赖 onDismiss）
        if let e = v.engine875 { e.noteSurfaceHost875(v.role875, attached: false) }
        v.release872()
    }
    final class LayerHost839: UIView {
        weak var engine875: LiveEngine816?
        var role875: LiveEngine816.LiveSurfaceRole872 = .inline
        private var hosted: CALayer?
        func attach872(_ l: CALayer) {
            hosted = l
            if l.superlayer !== layer { layer.addSublayer(l) }   // addSublayer 自动从旧 host 摘下
            setNeedsLayout()
        }
        func release872() { hosted = nil }   // 只放引用，不 removeFromSuperlayer 防抢层
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let hosted, hosted.superlayer === layer else { return }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            hosted.frame = bounds
            CATransaction.commit()
        }
    }
}

/// 858 VLC 兜底画面：VLCEngine 的 drawable view 直接挂入
struct LiveVLCView858: UIViewRepresentable {
    @ObservedObject var engine: LiveEngine816
    var role872: LiveEngine816.LiveSurfaceRole872 = .inline   // 872 drawable 同单主人仲裁
    final class Host875: UIView {
        weak var engine875: LiveEngine816?
        var role875: LiveEngine816.LiveSurfaceRole872 = .inline
    }
    func makeUIView(context: Context) -> Host875 {
        let host = Host875(); host.backgroundColor = .black
        host.engine875 = engine; host.role875 = role872
        if engine.activeSurface872 == role872, let v = engine.vlcView858 {
            pin858(v, in: host); engine.noteSurfaceHost875(role872, attached: true)
        }
        return host
    }
    func updateUIView(_ host: Host875, context: Context) {
        // 872 非主人不抢 drawable（旧实现退出全屏后 drawable 被全屏 host 带走同病）
        guard engine.activeSurface872 == role872, let v = engine.vlcView858 else { return }
        engine.noteSurfaceHost875(role872, attached: true)   // 875 H16 登记主人 host
        if v.superview !== host { pin858(v, in: host) }
    }
    static func dismantleUIView(_ host: Host875, coordinator: ()) {
        if let e = host.engine875 { e.noteSurfaceHost875(host.role875, attached: false) }
    }
    private func pin858(_ v: UIView, in host: UIView) {
        v.removeFromSuperview()
        v.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            v.topAnchor.constraint(equalTo: host.topAnchor),
            v.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
    }
}

// 839 AirPlay 投放钮（系统 RoutePicker，优先视频设备）
struct LiveAirPlay839: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .white
        v.activeTintColor = .systemBlue
        v.prioritizesVideoDevices = true
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}

// 839 全屏：同一引擎画面层，点按显隐控件
struct FullScreenLive839: View {
    @ObservedObject var engine: LiveEngine816
    let title: String
    var onRetry933: () -> Void = {}
    var onClose: () -> Void
    @State private var showUI839 = true
    private var isFailed983: Bool { if case .failed = engine.state { return true }; return false }
    var body: some View {
        // 974 画面按当前几何尺寸显式铺满：旋转后 SwiftUI 尺寸变化必传到
        // host bounds→layer frame/VLC 约束，画面跟横屏走（原只靠 ignoresSafeArea）
        // 983 GeometryReader 尺寸是安全区内尺寸，横屏左右安全区（灵动岛侧）
        // 原 frame 只给安全区宽，画面两侧留黑柱；补上四边安全区才是真铺满，
        // 控件层仍在安全区内不被岛压。
        GeometryReader { geo974 in
        let fullW983 = geo974.size.width + geo974.safeAreaInsets.leading + geo974.safeAreaInsets.trailing
        let fullH983 = geo974.size.height + geo974.safeAreaInsets.top + geo974.safeAreaInsets.bottom
        ZStack {
            Color.black.ignoresSafeArea()
            if engine.usingVLC858 {
                LiveVLCView858(engine: engine, role872: .fullScreen)
                    .frame(width: fullW983, height: fullH983)
                    .ignoresSafeArea()   // 858 全屏同走 VLC 画面
            } else {
                LiveSurface816(engine: engine, role872: .fullScreen)
                    .frame(width: fullW983, height: fullH983)
                    .ignoresSafeArea()
            }
            // 875 点按显隐只挂画面层，控件层钮不再被整层手势吞（点播放顺带藏 UI）
            Color.clear.contentShape(Rectangle())
                .onTapGesture { withAnimation { showUI839.toggle() } }
            // 933 全屏黑屏有状态：缓冲写明，失败明说可重试/退出
            if engine.state == .loading {
                // 983 缓冲卡可点暂停（原 allowsHitTesting(false) 且正压在
                // 中央暂停钮上，缓冲时点哪都暂停不了）；视觉不变
                Button { engine.toggle() } label: {
                    VStack(spacing: 10) {
                        ProgressView().tint(.white).scaleEffect(1.3)
                        Text("正在缓冲…").font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
                    }
                    .padding(.horizontal, 24).padding(.vertical, 18)
                    .background(RoundedRectangle(cornerRadius: 16).fill(.black.opacity(0.55)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("缓冲中，点按暂停")
            } else if case .failed(let msg933) = engine.state {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 32)).foregroundStyle(.orange)
                    Text(msg933).font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white).multilineTextAlignment(.center)
                    HStack(spacing: 12) {
                        Button("重试") { onRetry933() }
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                            .padding(.horizontal, 24).frame(height: 42)
                            .background(Color.white, in: Capsule())
                        Button("退出全屏") { onClose() }
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 22).frame(height: 42)
                            .background(Color.white.opacity(0.18), in: Capsule())
                    }
                }
                .padding(24)
                .background(RoundedRectangle(cornerRadius: 18).fill(.black.opacity(0.6)))
                .padding(.horizontal, 32)
            }
            if showUI839 {
                VStack {
                    HStack {
                        Button(action: onClose) {
                            Image(systemName: "arrow.down.right.and.arrow.up.left")
                                .font(.system(size: 16, weight: .semibold))
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("退出全屏")
                        Text(title).font(.system(size: 17, weight: .bold)).lineLimit(1)
                        Spacer()
                        if !engine.usingVLC858 {
                            LiveAirPlay839().frame(width: 44, height: 44)
                        }
                    }
                    Spacer()
                    // 983 缓冲/失败时中央位是状态卡（可点暂停/重试），不再叠钮
                    if engine.state != .loading && !isFailed983 {
                        Button { engine.toggle() } label: {
                            Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 34, weight: .bold))
                                .frame(width: 64, height: 64).contentShape(Rectangle())
                        }
                        .accessibilityLabel(engine.isPlaying ? "暂停" : "播放")
                    }
                    Spacer()
                }
                .foregroundStyle(.white).padding()
                .background(Color.black.opacity(0.3).ignoresSafeArea().allowsHitTesting(false))
                .transition(.opacity)
            }
        }
        .statusBarHidden(!showUI839)
        .persistentSystemOverlays(.hidden)
        .dynamicTypeSize(.large)
        // 974 点全屏强制横屏（共用入口：跟握持边+重试，旧版 onAppear 单发
        // 请求在 cover 呈现动画期被吞、转了画面也没跟上），退出恢复竖屏
        .onAppear { OrientationLock.enterFullscreen974() }
        .onDisappear { OrientationLock.exitFullscreen974() }
        }
    }
}

extension Notification.Name {
    /// 875 H13 节目单页因切 tab 隐藏（非推入/返回）时通知栈下播放页停播
    static let liveGuideHidden875 = Notification.Name("liveGuideHidden875")
}

// 839 开播提醒：提前 2 分钟本地通知，铃铛开/关真接
// 875 H15 修正：①触发组件带秒（旧只到分钟，2 分半后开播的提醒被截到过去的
// 分钟点，铃铛黄了通知不响/错日）；②临近开播（<2 分钟但还有 >20 秒）改
// 立即后 5 秒提醒，不再假失败也不假成功；③id 带起止+标题哈希，同台同时段
// 不同节目不再撞键互相覆盖；④userInfo 存频道/标题/开播时刻，EPG 改时后
// reconcile875 对账把旧通知迁到新时刻、节目消失/频道删除清孤儿。
enum LiveReminder839 {
    static func id(_ channelID: String, _ p: LiveProgram816) -> String {
        var h: UInt64 = 1469598103934665603
        for b in p.title.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return "iptv2.\(channelID).\(Int(p.start.timeIntervalSince1970)).\(Int(p.stop.timeIntervalSince1970)).\(h)"
    }
    /// 851 返回 nil=已设好，非 nil=失败原因（权限未开/已开播/系统失败），不再静默
    static func schedule851(_ id: String, channel: String, item: LiveProgram816) async -> String? {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else {
            return "通知权限未开启，无法设置开播提醒。请到「设置 › 通知 › Hark 影音」允许通知后再试。"
        }
        let now = Date()
        guard item.start.timeIntervalSince(now) > 20 else {
            return "这个节目已经开播或马上开播，无法再设置提醒。"
        }
        // 875 H15 改时孤儿：同频道同标题、开播时刻差在 12 小时内的旧通知先取消
        let channelID875 = channelIDFrom875(id)
        let pending875 = await center.pendingNotificationRequests()
        let stale875 = pending875.filter { req in
            guard req.identifier != id,
                  let info = req.content.userInfo as? [String: Any],
                  info["ch875"] as? String == channelID875,
                  info["title875"] as? String == item.title,
                  let oldStart = info["start875"] as? Double else { return false }
            return abs(oldStart - item.start.timeIntervalSince1970) < 12 * 3600
        }.map(\.identifier)
        if !stale875.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: stale875)
        }
        let c = UNMutableNotificationContent()
        c.title = "\(channel) 即将开播"
        c.body = "\(LiveFmt816.time(item.start)) \(item.title)"
        c.sound = .default
        c.userInfo = ["ch875": channelID875, "title875": item.title,
                      "start875": item.start.timeIntervalSince1970, "name875": channel]
        // 提前 2 分钟；不足 2 分钟则 5 秒后响（开播前仍能赶上）
        let fire = max(item.start.addingTimeInterval(-120), now.addingTimeInterval(5))
        let comps = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: fire)
        let req = UNNotificationRequest(identifier: id, content: c,
            trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
        do {
            try await center.add(req)
            return nil
        } catch {
            return "提醒设置失败：\(error.localizedDescription)"
        }
    }
    static func cancel(_ id: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
    }
    static func pendingIDs() async -> Set<String> {
        Set(await UNUserNotificationCenter.current().pendingNotificationRequests().map(\.identifier))
    }
    /// 从新格式 id 还原 channelID（iptv2.<channelID>.<start>.<stop>.<hash>，
    /// channelID 自身含点，从尾部剥三段）
    private static func channelIDFrom875(_ id: String) -> String {
        var rest = id.hasPrefix("iptv2.") ? String(id.dropFirst(6)) : id
        for _ in 0..<3 {
            guard let dot = rest.lastIndex(of: ".") else { break }
            rest = String(rest[..<dot])
        }
        return rest
    }
    /// 875 H15 对账：EPG 改时把提醒迁到新时刻；节目已消失/频道已删清孤儿；
    /// 数据未加载完不判（防误删）。返回对账后的待触发 id 集供铃铛显示。
    @MainActor
    static func reconcile875() async -> Set<String> {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let store = IPTVStore.shared
        guard store.loaded820 else { return Set(pending.map(\.identifier)) }
        for req in pending where req.identifier.hasPrefix("iptv2.") {
            guard let info = req.content.userInfo as? [String: Any],
                  let chID = info["ch875"] as? String,
                  let title = info["title875"] as? String,
                  let startEpoch = info["start875"] as? Double else { continue }
            let oldStart = Date(timeIntervalSince1970: startEpoch)
            guard oldStart > Date().addingTimeInterval(-3600) else {
                cancel(req.identifier); continue   // 早已过期的残留
            }
            guard let channel = store.allChannels.first(where: { $0.id == chID }) else {
                cancel(req.identifier); continue   // 频道已删，孤儿清掉
            }
            let window = store.programs867(for: channel,
                                           from: oldStart.addingTimeInterval(-12 * 3600),
                                           to: oldStart.addingTimeInterval(12 * 3600))
            if let moved = window.first(where: { $0.title == title }) {
                let newID = id(chID, moved)
                if newID != req.identifier {
                    // 改时：迁到新时刻（schedule 内含权限/临近判定；失败则保留旧的也不假装）
                    let name = info["name875"] as? String ?? channel.name
                    if await schedule851(newID, channel: name, item: moved) == nil {
                        cancel(req.identifier)
                    }
                }
            } else if oldStart < Date().addingTimeInterval(3 * 86400) {
                cancel(req.identifier)   // EPG 覆盖窗内节目已消失，清孤儿
            }
        }
        return await pendingIDs()
    }
}
