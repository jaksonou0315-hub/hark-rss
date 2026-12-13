import SwiftUI

// MARK: - 入睡模式（v4）
// 一键进入：全黑、只留大字时钟和很淡的场景动画；声音自动轻微起伏（JingMixer.drift）；
// 屏幕调暗并保持常亮（离开时恢复）。点一下屏幕 3 秒内显示控制，长按 1 秒退出。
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
            UIScreen.main.brightness = 0.08
            UIApplication.shared.isIdleTimerDisabled = true
            mixer.drift = true
            if !mixer.isPlaying { mixer.play() }
        }
        .onDisappear {
            UIScreen.main.brightness = savedBrightness
            UIApplication.shared.isIdleTimerDisabled = false
            mixer.drift = false
        }
        .onChange(of: alarm.ringing) { _, r in UIScreen.main.brightness = r ? 0.6 : 0.08 }
    }

    private var night: some View {
        VStack(spacing: 14) {
            Spacer()
            TimelineView(.periodic(from: .now, by: 1)) { tl in
                Text(tl.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                    .font(.system(size: 88, weight: .ultraLight).monospacedDigit())
                    .foregroundStyle(Color(jhex: 0x8A8D96))
            }
            Text(mixer.title).font(.system(size: 15)).foregroundStyle(Color(jhex: 0x5A5D66))
            VStack(spacing: 6) {
                if mixer.timerMinutes != nil {
                    Text("\(mixer.remainingText) 后渐弱停止")
                }
                if alarm.enabled {
                    Label("\(alarm.label) 鸟鸣叫醒你 · \(alarm.untilText)", systemImage: "alarm")
                }
            }
            .font(.system(size: 13).monospacedDigit())
            .foregroundStyle(Color(jhex: 0x4A4D55))
            Spacer()
            if showControls {
                HStack(spacing: 40) {
                    Button { mixer.togglePlay() } label: {
                        Image(systemName: mixer.isPlaying ? "pause" : "play").font(.system(size: 24, weight: .light))
                            .frame(width: 64, height: 64)
                            .overlay(Circle().stroke(Color.white.opacity(0.15)))
                    }
                    Button { dismiss() } label: {
                        Image(systemName: "sun.max").font(.system(size: 22, weight: .light))
                            .frame(width: 64, height: 64)
                            .overlay(Circle().stroke(Color.white.opacity(0.15)))
                    }
                }
                .foregroundStyle(Color(jhex: 0x8A8D96))
                .transition(.opacity)
            }
            Text(exitProgress ? "松手前继续按住…" : "轻点显示控制 · 长按退出")
                .font(.system(size: 12)).foregroundStyle(Color(jhex: 0x33363C))
                .padding(.bottom, 24)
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
                        .font(.system(size: 88, weight: .ultraLight).monospacedDigit())
                }
                Text("早上好，慢慢醒来").font(.system(size: 17)).foregroundStyle(.white.opacity(0.7))
                Spacer()
                Button { alarm.dismiss(); dismiss() } label: {
                    Text("我醒了").font(.system(size: 17, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(Color(jhex: 0xF4C38B), in: Capsule())
                        .foregroundStyle(.black)
                }
                Button { alarm.snooze() } label: {
                    Text("再睡 9 分钟").font(.system(size: 15)).frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(.white.opacity(0.7))
                }
                .padding(.bottom, 24)
            }
            .padding(.horizontal, 32)
        }
    }

    private func flashControls() {
        showControls = true
        hideTask?.cancel()
        let w = DispatchWorkItem { showControls = false }
        hideTask = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: w)
    }
}
