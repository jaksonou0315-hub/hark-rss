import SwiftUI

// MARK: - 入睡模式（v4）
// 一键进入：全黑、只留大字时钟和很淡的场景动画；声音自动轻微起伏（JingMixer.drift）；
// 屏幕调暗并保持常亮（离开时恢复）。左上角常驻「退出」；点一下屏幕显示 6 秒控制按钮，长按 1 秒也能退出。
// 闹钟响铃时整屏换成晨光 +「我醒了 / 再睡 9 分钟」。

struct JingSleepView: View {
    @EnvironmentObject var mixer: JingMixer
    @EnvironmentObject var alarm: JingAlarm
    @Environment(\.dismiss) private var dismiss
    @State private var showControls = false
    @State private var hideTask: DispatchWorkItem?
    @State private var savedBrightness: CGFloat = 0.5
    @State private var exitProgress = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            JingScene(strength: alarm.ringing ? 0.6 : 0.3)

            if alarm.ringing { wakeUp } else { night }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .contentShape(Rectangle())
        .onTapGesture { flashControls() }
        .onLongPressGesture(minimumDuration: 1, pressing: { exitProgress = $0 }) { dismiss() }
        .onAppear {
            savedBrightness = UIScreen.main.brightness
            UIScreen.main.brightness = 0.15
            flashControls()
            UIApplication.shared.isIdleTimerDisabled = true
            mixer.drift = true
            if !mixer.isPlaying { mixer.play() }
        }
        .onDisappear {
            UIScreen.main.brightness = savedBrightness
            UIApplication.shared.isIdleTimerDisabled = false
            mixer.drift = false
        }
        .onChange(of: alarm.ringing) { _, r in UIScreen.main.brightness = r ? 0.6 : 0.15 }
    }

    private var night: some View {
        VStack(spacing: 14) {
            Spacer()
            TimelineView(.periodic(from: .now, by: 1)) { tl in
                Text(tl.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                    .font(.system(size: UIDevice.current.userInterfaceIdiom == .pad ? 160 : 88, weight: .ultraLight).monospacedDigit())
                    .foregroundStyle(Color(jhex: 0x8A8D96))
            }
            Text(mixer.title).font(.system(size: 15)).foregroundStyle(Color(jhex: 0x8A8D96))
            VStack(spacing: 6) {
                if mixer.timerMinutes != nil {
                    Text("\(mixer.remainingText) 后渐弱停止")
                }
                if alarm.enabled {
                    Label("\(alarm.label) 鸟鸣叫醒你 · \(alarm.untilText)", systemImage: "alarm")
                }
            }
            .font(.system(size: 13).monospacedDigit())
            .foregroundStyle(Color(jhex: 0x7A7D86))
            Spacer()
            if showControls {
                HStack(spacing: 48) {
                    sleepButton(mixer.isPlaying ? "pause.fill" : "play.fill", mixer.isPlaying ? "暂停" : "播放") { mixer.togglePlay(); flashControls() }
                    sleepButton("xmark", "退出入睡") { dismiss() }
                }
                .transition(.opacity)
            }
            Text(exitProgress ? "继续按住，马上退出…" : "轻点屏幕显示按钮 · 长按 1 秒退出")
                .font(.system(size: 13)).foregroundStyle(Color(jhex: 0x8A8D96))
                .padding(.bottom, 24)
        }
        // v5.1：左上角常驻「退出」，任何时候都看得见、点得到
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Label("退出", systemImage: "chevron.left")
                    .font(.system(size: 15, weight: .medium))
                    .padding(.horizontal, 13).frame(height: 36)
                    .background(Color.white.opacity(0.12), in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.25)))
                    .foregroundStyle(Color(jhex: 0xC8CBD2))
            }
            .padding(.leading, 20).padding(.top, 12)
            .accessibilityLabel("退出入睡模式")
        }
        .animation(.easeInOut(duration: 0.4), value: showControls)
    }

    private var wakeUp: some View {
        ZStack {
            LinearGradient(colors: [Color(jhex: 0xF4C38B).opacity(0.35), Color(jhex: 0xE5C25A).opacity(0.08), .clear],
                           startPoint: .top, endPoint: .center).ignoresSafeArea()
            VStack(spacing: 16) {
                Spacer()
                TimelineView(.periodic(from: .now, by: 1)) { tl in
                    Text(tl.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                        .font(.system(size: UIDevice.current.userInterfaceIdiom == .pad ? 160 : 88, weight: .ultraLight).monospacedDigit())
                }
                Text("早上好，慢慢醒来").font(.system(size: 15)).foregroundStyle(.white.opacity(0.7))
                Spacer()
                VStack(spacing: 16) {   // 978 唤醒按钮列封顶 480 居中（手机宽<480 不变）
                    Button { alarm.dismiss(); dismiss() } label: {
                        Text("我醒了").font(.system(size: 15, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Color(jhex: 0xF4C38B), in: Capsule())
                            .foregroundStyle(.black)
                    }
                    Button { alarm.snooze() } label: {
                        Text("再睡 9 分钟").font(.system(size: 14)).frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 24)
            }
            .padding(.horizontal, 32)
        }
    }

    /// 控制按钮：实心浅色圆 + 下方文字，暗屏下也看得清
    private func sleepButton(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 21, weight: .medium))
                    .frame(width: 60, height: 60)
                    .background(Color.white.opacity(0.18), in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.45), lineWidth: 1.5))
                Text(title).font(.system(size: 13))
            }
            .foregroundStyle(Color(jhex: 0xE6E8EC))
        }
        .accessibilityLabel(title)
    }

    private func flashControls() {
        showControls = true
        hideTask?.cancel()
        let w = DispatchWorkItem { showControls = false }
        hideTask = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
    }
}
