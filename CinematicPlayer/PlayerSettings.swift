import SwiftUI

struct PlayerSettingsSheet: View {
    @ObservedObject var vm: PlayerViewModel
    let sheet: PlayerSheet
    @Binding var showFileImporter: Bool
    @State private var newKeyword = ""

    var body: some View {
        NavigationStack {
            Group {
                switch sheet {
                case .danmaku:
                    danmakuSettings
                case .danmakuSearch:
                    danmakuSearch
                case .subtitles:
                    subtitleSettings
                case .subtitleSearch:
                    subtitleSearch
                case .audio:
                    audioSettings
                case .videoInfo:
                    mediaInfo
                case .episodes:
                    episodes
                case .display:
                    displaySettings
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { vm.activeSheet = nil }
                }
            }
        }
    }

    private var danmakuSettings: some View {
        Form {
            Section("显示") {
                Toggle("开启弹幕", isOn: $vm.danmakuEnabled)
                Picker("显示风格", selection: $vm.danmakuStyle) {
                    ForEach(DanmakuStyle.allCases) { Text($0.rawValue).tag($0) }
                }
                VStack(alignment: .leading) {
                    valueLabel("透明度", value: "\(Int(vm.danmakuOpacity * 100))%")
                    Slider(value: $vm.danmakuOpacity, in: 0.1...1)
                }
                VStack(alignment: .leading) {
                    valueLabel("字号", value: "\(Int(vm.danmakuFontSize)) pt")
                    Slider(value: $vm.danmakuFontSize, in: 12...34, step: 1)
                }
                VStack(alignment: .leading) {
                    valueLabel("滚动速度", value: String(format: "%.1fx", vm.danmakuSpeed))
                    Slider(value: $vm.danmakuSpeed, in: 0.4...2.5)
                }
                VStack(alignment: .leading) {
                    valueLabel("轨道密度", value: "\(Int(vm.danmakuVerticalDensity * 100))%")
                    Slider(value: $vm.danmakuVerticalDensity, in: 0.2...1)
                }
                VStack(alignment: .leading) {
                    valueLabel("时间偏移", value: String(format: "%.1f 秒", vm.danmakuTimeOffset))
                    Slider(value: $vm.danmakuTimeOffset, in: -10...10, step: 0.1)
                }
            }
            Section("弹幕来源") {
                ForEach(DanmakuSource.allCases) { source in
                    Toggle(source.rawValue, isOn: Binding(
                        get: { vm.selectedDanmakuSources.contains(source) },
                        set: { enabled in
                            if enabled { vm.selectedDanmakuSources.insert(source) }
                            else { vm.selectedDanmakuSources.remove(source) }
                        }
                    ))
                }
            }
            Section("关键词屏蔽") {
                HStack {
                    TextField("输入屏蔽词", text: $vm.newBlockedKeyword)
                    Button("添加") { vm.addBlockedKeyword() }
                }
                ForEach(vm.blockedKeywords, id: \.self) { word in
                    HStack {
                        Text(word)
                        Spacer()
                        Button(role: .destructive) {
                            vm.blockedKeywords.removeAll { $0 == word }
                        } label: { Image(systemName: "trash") }
                    }
                }
            }
            Section {
                Button {
                    vm.activeSheet = .danmakuSearch
                    vm.searchDanmaku()
                } label: {
                    Label("搜索弹幕", systemImage: "magnifyingglass")
                }
            }
        }
    }

    private var danmakuSearch: some View {
        VStack(spacing: 12) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索弹幕内容或用户", text: $vm.danmakuSearchText)
                    .onChange(of: vm.danmakuSearchText) { _, _ in vm.searchDanmaku() }
            }
            .padding(12)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
            Picker("来源", selection: $vm.danmakuSearchSource) {
                Text("全部来源").tag(DanmakuSource?.none)
                ForEach(DanmakuSource.allCases) { source in
                    Text(source.rawValue).tag(Optional(source))
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: vm.danmakuSearchSource) { _, _ in vm.searchDanmaku() }

            List(vm.danmakuSearchResults) { item in
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.text).font(.body)
                    HStack {
                        Text(item.userName)
                        Text("·")
                        Text(item.source.rawValue)
                        Text("·")
                        Text(time(item.time))
                        Spacer()
                        Label("\(item.likes)", systemImage: "heart")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    vm.seek(to: item.time)
                    vm.activeSheet = nil
                }
            }
            .listStyle(.plain)
        }
        .padding()
        .onAppear { vm.searchDanmaku() }
    }

    private var subtitleSettings: some View {
        Form {
            Section("字幕轨道") {
                if vm.subtitleTracks.isEmpty {
                    Text("没有检测到内封字幕轨道")
                        .foregroundStyle(.secondary)
                }
                ForEach(vm.subtitleTracks) { track in
                    Button {
                        vm.selectSubtitleTrack(track)
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(track.name)
                                Text(track.kind + " · " + track.language)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if vm.selectedSubtitleTrackID == track.id {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                }
                Button("关闭内封字幕") { vm.selectSubtitleTrack(nil) }
            }
            Section("外挂字幕") {
                Button {
                    showFileImporter = true
                } label: {
                    Label("导入 SRT / WebVTT", systemImage: "doc.badge.plus")
                }
                Text("当前示例解析 SRT 和 WebVTT。ASS / SSA 需要单独接入 libass 等渲染方案。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("字幕显示") {
                Picker("显示方式", selection: $vm.subtitleMode) {
                    ForEach(SubtitleDisplayMode.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("翻译引擎", selection: $vm.translationMode) {
                    ForEach(SubtitleTranslationMode.allCases) { Text($0.rawValue).tag($0) }
                }
                VStack(alignment: .leading) {
                    valueLabel("字幕字号", value: "\(Int(vm.subtitleFontSize)) pt")
                    Slider(value: $vm.subtitleFontSize, in: 14...38, step: 1)
                }
                VStack(alignment: .leading) {
                    valueLabel("字幕垂直位置", value: "\(Int(vm.subtitleVerticalOffset * 100))%")
                    Slider(value: $vm.subtitleVerticalOffset, in: 0.04...0.3)
                }
                VStack(alignment: .leading) {
                    valueLabel("字幕同步", value: String(format: "%.1f 秒", vm.subtitleDelay))
                    Slider(value: $vm.subtitleDelay, in: -10...10, step: 0.1)
                }
            }
            Section {
                Button {
                    vm.activeSheet = .subtitleSearch
                    vm.searchSubtitles()
                } label: {
                    Label("搜索字幕台词", systemImage: "text.magnifyingglass")
                }
            }
        }
    }

    private var subtitleSearch: some View {
        VStack(spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索台词", text: $vm.subtitleSearchText)
                    .onChange(of: vm.subtitleSearchText) { _, _ in vm.searchSubtitles() }
            }
            .padding(12)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            List(vm.subtitleSearchResults) { cue in
                VStack(alignment: .leading, spacing: 5) {
                    Text(cue.original)
                    Text(time(cue.start)).font(.caption).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    vm.seek(to: cue.start)
                    vm.activeSheet = nil
                }
            }
            .listStyle(.plain)
        }
        .padding()
        .onAppear { vm.searchSubtitles() }
    }

    private var audioSettings: some View {
        List {
            Section("音轨选择") {
                if vm.audioTracks.isEmpty {
                    Text("没有检测到可选音轨").foregroundStyle(.secondary)
                }
                ForEach(vm.audioTracks) { track in
                    Button {
                        vm.selectAudioTrack(track)
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(track.name)
                                Text(track.language + (track.isDefault ? " · 默认" : ""))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if vm.selectedAudioTrackID == track.id {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                }
            }
            Section("播放速度") {
                ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0], id: \.self) { rate in
                    Button {
                        vm.setPlaybackRate(Float(rate))
                    } label: {
                        HStack {
                            Text("\(rate, specifier: "%.2g")×")
                            Spacer()
                            if Double(vm.playbackRate) == rate {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                }
            }
        }
    }

    private var mediaInfo: some View {
        List {
            Section("视频") {
                infoRow("视频编码", vm.mediaInfo.videoCodec)
                infoRow("分辨率", vm.mediaInfo.resolution)
                infoRow("动态范围", vm.mediaInfo.dynamicRange)
                infoRow("HDR 显示资格", vm.mediaInfo.hdrDisplayEligible ? "设备报告支持" : "设备未报告支持")
            }
            Section("音频") {
                infoRow("音频编码", vm.mediaInfo.audioCodec)
                infoRow("声道", vm.mediaInfo.audioChannels)
            }
            Section("格式说明") {
                Text("Dolby Vision 与 Dolby Atmos 的实际播放，需要片源编码/封装、设备、系统版本及音频输出链路共同支持。此页面展示的是可读取的媒体元数据和设备 HDR 资格，不会仅凭设备能力宣称当前正在播放杜比格式。")
                    .font(.footnote).foregroundStyle(.secondary)
                ForEach(vm.mediaInfo.notes, id: \.self) { note in
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var episodes: some View {
        List {
            Section("当前剧集") {
                Label("第 1 集", systemImage: "checkmark.circle.fill")
                Text("将此列表替换为你的剧集 API 数据。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var displaySettings: some View {
        Form {
            Section("画面比例") {
                Text("适应 · 填充 · 拉伸 · 16:9 · 4:3")
            }
            Section("输出") {
                Toggle("允许 AirPlay", isOn: .constant(true))
                Text("画中画和外接显示支持需要结合 AVKit 与应用生命周期进一步接入。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var title: String {
        switch sheet {
        case .danmaku: "弹幕设置"
        case .danmakuSearch: "弹幕搜索"
        case .subtitles: "字幕中心"
        case .subtitleSearch: "字幕搜索"
        case .audio: "音轨与播放速度"
        case .videoInfo: "影音规格"
        case .episodes: "选集"
        case .display: "画面设置"
        }
    }

    private func valueLabel(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
    }

    private func time(_ seconds: Double) -> String {
        let value = max(0, Int(seconds))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}
