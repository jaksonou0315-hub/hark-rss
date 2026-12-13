import SwiftUI

struct DanmakuOverlay: View {
    let messages: [DanmakuMessage]
    let currentTime: Double
    let enabled: Bool
    let style: DanmakuStyle
    let opacity: Double
    let fontSize: Double
    let speed: Double
    let density: Double
    let offset: Double

    var body: some View {
        GeometryReader { geometry in
            if enabled {
                ForEach(messages) { message in
                    let elapsed = currentTime + offset - message.time
                    if elapsed >= 0 && elapsed < 8 {
                        let progress = elapsed / 8
                        Text(message.text)
                            .font(.system(
                                size: style == .cinematic ? fontSize * 0.9 : fontSize,
                                weight: style == .cinematic ? .medium : .semibold
                            ))
                            .foregroundStyle(message.color)
                            .shadow(color: .black.opacity(0.85), radius: 3)
                            .opacity(opacity * (style == .cinematic ? 0.82 : 1))
                            .fixedSize()
                            .position(
                                x: geometry.size.width * (1.1 - progress * speed * 1.35),
                                y: geometry.size.height * (0.12 + CGFloat(message.id.hashValue.magnitude % 5) * 0.075 * density)
                            )
                    }
                }
            }
        }
    }
}

struct SubtitleOverlay: View {
    let cue: SubtitleCue?
    let mode: SubtitleDisplayMode
    let fontSize: Double
    let verticalOffset: Double

    var body: some View {
        GeometryReader { geometry in
            VStack {
                Spacer()
                if let cue {
                    VStack(spacing: 5) {
                        if mode != .translated {
                            Text(cue.original)
                                .font(.system(size: fontSize, weight: .semibold))
                        }
                        if mode != .original, let translated = cue.translated {
                            Text(translated)
                                .font(.system(size: fontSize * 0.78, weight: .medium))
                        }
                    }
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.95), radius: 5)
                    .padding(.horizontal, 35)
                    .padding(.bottom, geometry.size.height * verticalOffset)
                }
            }
        }
    }
}

struct AIAssistantPanel: View {
    @ObservedObject var vm: PlayerViewModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "sparkles").foregroundStyle(.cyan)
                Text("AI 观影助手").font(.headline)
                Spacer()
                Button { withAnimation { vm.showAI = false } } label: {
                    Image(systemName: "xmark").padding(9).background(.white.opacity(0.1), in: Circle())
                }
            }
            .padding(18)

            Divider().overlay(.white.opacity(0.1))

            VStack(alignment: .leading, spacing: 5) {
                Text(vm.movieTitle).font(.subheadline.weight(.semibold))
                Text("\(vm.episodeTitle) · \(Int(vm.currentTime)) 秒")
                    .font(.caption).foregroundStyle(.white.opacity(0.6))
                Text("有什么想了解的？").font(.title3.weight(.semibold)).padding(.top, 8)
                ForEach(["解释当前剧情", "介绍当前角色", "翻译这句台词", "总结当前片段"], id: \.self) { prompt in
                    Button {
                        vm.aiQuestion = prompt
                        vm.sendAIQuestion()
                    } label: {
                        HStack {
                            Text(prompt)
                            Spacer()
                            Image(systemName: "arrow.up.left").font(.caption)
                        }
                        .font(.subheadline)
                        .padding(11)
                        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            .padding(16)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(vm.aiMessages.enumerated()), id: \.offset) { entry in
                        HStack {
                            if entry.element.isUser { Spacer(minLength: 25) }
                            Text(entry.element.text)
                                .font(.footnote)
                                .padding(11)
                                .background(entry.element.isUser ? Color.blue.opacity(0.3) : Color.white.opacity(0.08),
                                            in: RoundedRectangle(cornerRadius: 13))
                            if !entry.element.isUser { Spacer(minLength: 15) }
                        }
                    }
                }
                .padding(.horizontal, 15)
            }

            HStack {
                TextField("问问 AI...", text: $vm.aiQuestion, axis: .vertical)
                    .lineLimit(1...3)
                Button { vm.sendAIQuestion() } label: {
                    Image(systemName: "arrow.up")
                        .foregroundStyle(.black)
                        .frame(width: 34, height: 34)
                        .background(.white, in: Circle())
                }
            }
            .padding(10)
            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 15))
            .padding(14)
        }
        .foregroundStyle(.white)
        .background(.ultraThinMaterial)
        .overlay(alignment: .leading) { Rectangle().fill(.white.opacity(0.13)).frame(width: 1) }
    }
}
