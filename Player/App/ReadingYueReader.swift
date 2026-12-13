import SwiftUI

// 1.23.249 电子书阅读页「阅」样式：顶部胶囊栏、底部工具面板、听书小条、听书页
// 声音页（ReadingVoicePlaza）与阅读外观（ReadingLookSheet）保持现状。

extension ReadTheme {
    var yuePanel: Color { self == .black ? Color(white: 0.17) : Color(red: 0.98, green: 0.97, blue: 0.95) }
}

struct YueReaderTopBar: View {
    let title: String
    let author: String?
    let t: ReadTheme
    let back: () -> Void
    let search: () -> Void
    let more: () -> Void
    var body: some View {
        HStack(spacing: 4) {
            Button(action: back) { Image(systemName: "chevron.left").font(.title3.weight(.semibold)).frame(width: 44, height: 44).contentShape(Rectangle()) }
            Spacer(minLength: 4)
            VStack(spacing: 1) {
                Text(title).font(.headline).lineLimit(1)
                if let a = author, !a.isEmpty { Text(a).font(.caption).opacity(0.55).lineLimit(1) }
            }
            Spacer(minLength: 4)
            Button(action: search) { Image(systemName: "magnifyingglass").font(.title3).frame(width: 40, height: 44).contentShape(Rectangle()) }
            Button(action: more) { Image(systemName: "ellipsis").font(.title3).frame(width: 40, height: 44).contentShape(Rectangle()) }
        }
        .buttonStyle(.plain)
        .foregroundStyle(t.fg)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(t.yuePanel).shadow(color: .black.opacity(0.10), radius: 12, y: 4))
        .padding(.horizontal, 14).padding(.top, 4)
    }
}

/// 听书中小条：橙色播放键 · 听书中 · 章名 / 倍速 · 声音 · ✕
struct YueMiniListen: View {
    @ObservedObject private var tts = ReadingSpeech.shared
    let chapter: String
    let voice: String
    let speed: Double
    let t: ReadTheme
    let open: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Button { tts.toggle() } label: {
                ZStack {
                    Circle().fill(Yue.accent)
                    if tts.preparing { ProgressView().tint(.white) }
                    else { Image(systemName: tts.paused ? "play.fill" : "pause.fill").font(.headline).foregroundStyle(.white) }
                }
                .frame(width: 44, height: 44)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(tts.paused ? "已暂停" : "听书中") · \(chapter)").font(.subheadline.bold()).lineLimit(1)
                Text("\(String(format: "%gx", speed)) · \(voice)").font(.caption).opacity(0.55).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { tts.stop() } label: { Image(systemName: "xmark").font(.headline).opacity(0.55).frame(width: 40, height: 40) }
        }
        .buttonStyle(.plain)
        .foregroundStyle(t.fg)
        .padding(.leading, 10).padding(.trailing, 8).padding(.vertical, 8)
        .background(Capsule().fill(t == .black ? Color(white: 0.2) : Color.white).shadow(color: .black.opacity(0.12), radius: 12, y: 4))
        .contentShape(Capsule())
        .onTapGesture(perform: open)
        .padding(.horizontal, 14)
    }
}

/// 听书页：封面、书名章节、当前句、进度、控制、四个快捷项
struct YueListenPage: View {
    @ObservedObject private var tts = ReadingSpeech.shared
    let book: ReadBook
    let title: String
    let chapter: String
    let percent: Double
    let voice: String
    let play: () -> Void
    let prevChapter: () -> Void
    let nextChapter: () -> Void
    let sample: String
    @State private var showVoice = false
    @State private var showTimer = false
    @AppStorage("reading.ttsSpeed") private var speed = 1.0
    @AppStorage("reading.yue.cardSize") private var cardSize = 19
    private var sleepText: String {
        if let e = tts.sleepEnd { return "剩 \(max(1, Int(ceil(e.timeIntervalSinceNow / 60)))) 分" }
        return tts.sleepChapter ? "本章结束" : "定时"
    }
    private var playing: Bool { tts.active && !tts.paused }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                ReadingCoverView(book: book).frame(width: 170, height: 246)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .shadow(color: .black.opacity(0.22), radius: 12, y: 6)
                    .padding(.top, 30)
                VStack(spacing: 4) {
                    Text(title).font(.title2.bold()).lineLimit(1)
                    Text(chapter).font(.subheadline).foregroundStyle(Yue.sec).lineLimit(1)
                }
                Text(tts.sentence ?? (tts.active ? "…" : "点播放开始听书"))
                    .font(.system(size: CGFloat(cardSize), design: .serif))
                    .multilineTextAlignment(.center).lineSpacing(6)
                    .frame(maxWidth: .infinity, minHeight: 110)
                    .padding(20)
                    .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white))
                VStack(spacing: 6) {
                    Capsule().fill(Color.black.opacity(0.08)).frame(height: 5)
                        .overlay(alignment: .leading) {
                            GeometryReader { g in Capsule().fill(Yue.accent).frame(width: max(5, g.size.width * min(1, max(0, percent)))) }
                        }
                    HStack {
                        Text("已读 \(Int((percent * 100).rounded()))%")
                        Spacer()
                        Text(chapter).lineLimit(1)
                    }
                    .font(.caption).foregroundStyle(Yue.sec)
                }
                HStack {
                    Button(action: prevChapter) { Image(systemName: "backward.end.fill").font(.title2).frame(width: 44, height: 44) }
                    Spacer()
                    Button { tts.skipSeconds(-15) } label: { Image(systemName: "gobackward.15").font(.title2).frame(width: 44, height: 44) }
                        .disabled(!tts.active).opacity(tts.active ? 1 : 0.35)
                    Spacer()
                    Button(action: play) {
                        ZStack {
                            Circle().fill(Yue.accent).shadow(color: Yue.accent.opacity(0.35), radius: 10, y: 6)
                            if tts.preparing { ProgressView().tint(.white) }
                            else { Image(systemName: playing ? "pause.fill" : "play.fill").font(.largeTitle).foregroundStyle(.white) }
                        }
                        .frame(width: 78, height: 78)
                    }
                    Spacer()
                    Button { tts.skipSeconds(15) } label: { Image(systemName: "goforward.15").font(.title2).frame(width: 44, height: 44) }
                        .disabled(!tts.active).opacity(tts.active ? 1 : 0.35)
                    Spacer()
                    Button(action: nextChapter) { Image(systemName: "forward.end.fill").font(.title2).frame(width: 44, height: 44) }
                }
                .padding(.horizontal, 6)
                HStack(spacing: 10) {
                    tile("speedometer", String(format: "%gx", speed)) {
                        let steps = [0.75, 1.0, 1.25, 1.5, 2.0]
                        speed = steps[(steps.firstIndex { $0 > speed + 0.01 } ?? 0)]
                    }
                    tile("textformat.size", "字号 \(cardSize)") { cardSize = cardSize >= 26 ? 15 : cardSize + 2 }
                    tile("clock", sleepText) { showTimer = true }
                    tile("person.wave.2", voice) { showVoice = true }
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 30)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color(white: 0.1))
        .background(Color(red: 0.98, green: 0.97, blue: 0.95).ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .sheet(isPresented: $showVoice, onDismiss: { ReadingSpeech.shared.settingsClosed() }) {
            ReadingVoicePlaza(bookId: book.id, sample: sample, onPlay: play).presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showTimer) { ListenPanelSheet(kind: .sleep).presentationDetents([.height(640), .large]) }
    }
    private func tile(_ icon: String, _ text: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.title3)
                    .frame(maxWidth: .infinity).frame(height: 50)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white))
                Text(text).font(.caption).foregroundStyle(Yue.sec).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
    }
}
