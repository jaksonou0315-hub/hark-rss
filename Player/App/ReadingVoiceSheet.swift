import SwiftUI

// MARK: - 电子书朗读设置 1.23.187：引擎（系统语音 / Kokoro 人声）、人声模型下载、音色、语速、试听

struct ReadingVoiceList: View {
    @ObservedObject private var km = ReadingKokoro.shared
    @ObservedObject private var tts = ReadingSpeech.shared
    @AppStorage("reading.ttsEngine") private var engine = 0
    @AppStorage("reading.kokoroVoice") private var voice = KokoroVoices.defaultVoice
    @AppStorage("reading.ttsSpeed") private var speed = 1.0
    @AppStorage("reading.edgeVoice") private var edgeVoice = EdgeVoices.all[0].id
    @State private var askDelete = false
    @State private var group = 0

    private func fmt(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }

    var body: some View {
            List {
                Group {
                    Section {
                        Picker("引擎", selection: $engine) {
                            Text("系统语音").tag(0)
                            Text("Kokoro 人声").tag(1)
                            Text("Edge 人声").tag(2)
                        }
                        .pickerStyle(.segmented)
                        if engine == 1 && !km.isReady {
                            Text("Kokoro 人声模型还没下载好，朗读时先用系统语音。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } header: { Text("引擎") }

                    if engine == 1 || km.phase != .none {
                        Section {
                            modelRows
                        } header: { Text("Kokoro 人声模型") } footer: {
                            Text("Kokoro v1.1 多语种（中文 + 英文混读，103 种音色），fp32 原版精度，完全离线。下载约 348 MB，解压后约 390 MB，朗读时约占 800 MB 内存；存在本机阅读目录，不进 iCloud 备份。也可在 设置 › 存储与缓存 › 朗读人声模型 删除。")
                        }
                    }

                    Section {
                        HStack(spacing: 10) {
                            Image(systemName: "tortoise").foregroundStyle(.secondary)
                            Slider(value: $speed, in: 0.5...2.0, step: 0.05)
                            Image(systemName: "hare").foregroundStyle(.secondary)
                            Text(String(format: "%.2f×", speed)).font(.footnote.monospacedDigit()).frame(width: 48, alignment: .trailing)
                        }
                        Button {
                            if tts.previewing { tts.stopPreview() } else { tts.preview() }
                        } label: {
                            HStack {
                                Label(tts.previewing ? "停止试听" : "试听", systemImage: tts.previewing ? "stop.circle" : "play.circle")
                                Spacer()
                                Text(engine == 2 ? EdgeVoices.info(edgeVoice).name : (engine == 1 && km.isReady ? KokoroVoices.title(voice) : "系统语音"))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } header: { Text("语速") }

                    if engine == 2 {
                        Section {
                            ForEach(EdgeVoices.all, id: \.id) { v in
                                Button { edgeVoice = v.id } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(v.name)
                                            Text(v.desc).font(.caption2).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if edgeVoice == v.id { Image(systemName: "checkmark").foregroundStyle(.tint) }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        } header: { Text("Edge 音色") } footer: {
                            Text("微软 Edge「大声朗读」在线人声，需要联网；连不上时自动改用系统语音。微软改接口时可能暂时失效。")
                        }
                    }

                    if engine == 1 && km.isReady {
                        Section {
                            Picker("", selection: $group) {
                                Text("中文女声").tag(0)
                                Text("中文男声").tag(1)
                                Text("英文").tag(2)
                            }
                            .pickerStyle(.segmented)
                            ForEach(KokoroVoices.ids(group: group), id: \.self) { sid in
                                Button { voice = sid } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(KokoroVoices.title(sid))
                                            Text("\(KokoroVoices.code(sid)) · #\(sid)").font(.caption2).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if voice == sid { Image(systemName: "checkmark").foregroundStyle(.tint) }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        } header: { Text("音色（\(KokoroVoices.names.count) 种）") } footer: {
                            Text("中文音色也能读英文单词；换音色后，正在朗读的会在后面一两句生效。")
                        }
                    }
                }
                .glassRows()
            }
            .scrollContentBackground(.hidden).hideTopEdge()
            .background { TimeMeshBackground() }
            .navigationTitle("人声与引擎")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                km.refresh()
                group = KokoroVoices.group(voice)
            }
            .alert("删除 Kokoro 人声模型？", isPresented: $askDelete) {
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) { km.deleteModel() }
            } message: { Text("会释放约 \(fmt(max(km.diskBytes, km.received))) 空间，朗读改用系统语音；以后可以重新下载。") }
    }

    @ViewBuilder private var modelRows: some View {
        switch km.phase {
        case .none:
            Button { km.startDownload() } label: {
                HStack {
                    Label("下载人声模型", systemImage: "arrow.down.circle")
                    Spacer()
                    Text(fmt(ReadingKokoro.expectedSize)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        case .downloading, .paused:
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: Double(km.received), total: Double(max(1, km.total)))
                HStack {
                    Text(km.phase == .paused ? "已暂停" : "正在下载…").font(.footnote)
                    Spacer()
                    Text("\(fmt(km.received)) / \(fmt(km.total))").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 20) {
                if km.phase == .paused {
                    Button { km.startDownload() } label: { Label("继续", systemImage: "play.fill") }
                } else {
                    Button { km.pauseDownload() } label: { Label("暂停", systemImage: "pause.fill") }
                }
                Spacer()
                Button(role: .destructive) { askDelete = true } label: { Label("删除", systemImage: "trash") }
            }
            .buttonStyle(.borderless)
            if km.phase == .downloading {
                Text("下载时请保持 Hark 影音在前台；中断了可以继续，从断点接着下。").font(.caption).foregroundStyle(.secondary)
            }
        case .extracting:
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: km.extractProgress)
                Text("正在解压…（约 1 分钟，请保持 App 在前台）").font(.footnote)
            }
        case .ready:
            HStack {
                Label("已下载", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Spacer()
                Text(fmt(km.diskBytes)).foregroundStyle(.secondary).monospacedDigit()
            }
            Button(role: .destructive) { askDelete = true } label: { Label("删除人声模型", systemImage: "trash") }
                .buttonStyle(.borderless)
        case .failed(let msg):
            Text(msg).font(.footnote).foregroundStyle(.red)
            HStack(spacing: 20) {
                Button { km.startDownload() } label: { Label("重试", systemImage: "arrow.clockwise") }
                Spacer()
                if km.hasPartial {
                    Button(role: .destructive) { askDelete = true } label: { Label("删除", systemImage: "trash") }
                }
            }
            .buttonStyle(.borderless)
        }
    }
}
