import SwiftUI

// MARK: - 899 选集浮层（用户代码包数值原样，手机 + iPad metrics）
// 桥接真实季/集：时长 Resume 总长、简介 episodeOverview、缩略图 still/backdrop、
// 进度 watchedProgress；无数据诚实隐藏不编造。字号按包值写死锁定。

struct Episode899: Identifiable, Hashable {
    let id: String
    let number: Int
    let title: String
    let duration: TimeInterval?     // seconds，nil 不显示
    let synopsis: String            // 空不显示
    let thumbnailURL: URL?
    var progress: Double? = nil     // 0...1
}

struct Season899: Identifiable, Hashable {
    let id: String
    let number: Int
    let episodes: [Episode899]
}

struct PickerMetrics899 {
    let cardWidth: CGFloat
    let cardSpacing: CGFloat
    let hPadding: CGFloat
    let sectionSpacing: CGFloat
    let corner: CGFloat
    let titleFont: CGFloat
    let metaFont: CGFloat
    let synopsisFont: CGFloat
    let synopsisLines: Int
    let pillFont: CGFloat
    let pillHPad: CGFloat
    let pillVPad: CGFloat
    let closeIcon: CGFloat
    let playSize: CGFloat
    let seasonFont: CGFloat
    let seasonSelectedFont: CGFloat
    let seasonSpacing: CGFloat
    let seasonCloseSize: CGFloat

    static let phone = PickerMetrics899(
        cardWidth: 200, cardSpacing: 12, hPadding: 20, sectionSpacing: 12, corner: 8,
        titleFont: 14, metaFont: 12, synopsisFont: 12, synopsisLines: 1,
        pillFont: 15, pillHPad: 14, pillVPad: 7,
        closeIcon: 20, playSize: 38,
        seasonFont: 20, seasonSelectedFont: 22, seasonSpacing: 16, seasonCloseSize: 44)

    static let pad = PickerMetrics899(
        cardWidth: 300, cardSpacing: 20, hPadding: 40, sectionSpacing: 24, corner: 12,
        titleFont: 18, metaFont: 14, synopsisFont: 14, synopsisLines: 2,
        pillFont: 18, pillHPad: 18, pillVPad: 10,
        closeIcon: 24, playSize: 56,
        seasonFont: 28, seasonSelectedFont: 32, seasonSpacing: 24, seasonCloseSize: 56)
}

struct EpisodePickerOverlay899<Footer: View>: View {
    let seasons: [Season899]
    let currentEpisodeID: String
    var onSelect: (Episode899) -> Void
    var onClose: () -> Void
    @ViewBuilder var footer: () -> Footer

    @Environment(\.horizontalSizeClass) private var hClass
    @Environment(\.verticalSizeClass) private var vClass

    @State private var selectedSeasonID: String
    @State private var showSeasonList = false
    @State private var scrolledID: String?

    init(seasons: [Season899],
         currentEpisodeID: String,
         onSelect: @escaping (Episode899) -> Void,
         onClose: @escaping () -> Void,
         @ViewBuilder footer: @escaping () -> Footer) {
        self.seasons = seasons
        self.currentEpisodeID = currentEpisodeID
        self.onSelect = onSelect
        self.onClose = onClose
        self.footer = footer
        let current = seasons.first { $0.episodes.contains { $0.id == currentEpisodeID } }
        _selectedSeasonID = State(initialValue: current?.id ?? seasons.first?.id ?? "")
        _scrolledID = State(initialValue: currentEpisodeID)
    }

    private var m: PickerMetrics899 {
        (hClass == .regular && vClass == .regular) ? .pad : .phone
    }

    private var season: Season899? { seasons.first { $0.id == selectedSeasonID } }

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
                .overlay(Color.black.opacity(0.55))
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: m.sectionSpacing) {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: m.closeIcon, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44, alignment: .leading)
                }
                .accessibilityLabel("关闭选集")

                header
                episodeRow
                Spacer(minLength: 0)
                footer()
            }
            .padding(.horizontal, m.hPadding)
            .padding(.top, 8)
            .padding(.bottom, 16)

            if showSeasonList {
                SeasonListView899(
                    seasons: seasons,
                    selectedID: selectedSeasonID,
                    m: m,
                    onSelect: { s in
                        selectedSeasonID = s.id
                        scrolledID = s.episodes.contains { $0.id == currentEpisodeID }
                            ? currentEpisodeID : s.episodes.first?.id
                        withAnimation(.easeOut(duration: 0.2)) { showSeasonList = false }
                    },
                    onClose: {
                        withAnimation(.easeOut(duration: 0.2)) { showSeasonList = false }
                    }
                )
                .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack {
            if seasons.count > 1, let season {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { showSeasonList = true }
                } label: {
                    HStack(spacing: 5) {
                        Text("第 \(season.number) 季")
                        Image(systemName: "chevron.down")
                            .font(.system(size: m.pillFont * 0.75, weight: .bold))
                    }
                    .font(.system(size: m.pillFont, weight: .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, m.pillHPad)
                    .padding(.vertical, m.pillVPad)
                    .background(Capsule().fill(.white))
                }
                .buttonStyle(.plain)
            } else {
                Text("选集")
                    .font(.system(size: m.pillFont + 2, weight: .bold))
                    .foregroundStyle(.white)
            }

            Spacer()

            if let season {
                Text("全 \(season.episodes.count) 集")
                    .font(.system(size: m.metaFont + 1, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.horizontal, m.pillHPad - 2)
                    .padding(.vertical, m.pillVPad - 1)
                    .background(Capsule().fill(.white.opacity(0.1)))
            }
        }
    }

    private var episodeRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: m.cardSpacing) {
                ForEach(season?.episodes ?? []) { ep in
                    EpisodeCard899(episode: ep, isCurrent: ep.id == currentEpisodeID, m: m)
                        .onTapGesture { onSelect(ep) }
                        .id(ep.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $scrolledID, anchor: .leading)
        .scrollClipDisabled()
    }
}

struct EpisodeCard899: View {
    let episode: Episode899
    let isCurrent: Bool
    let m: PickerMetrics899

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            thumbnail

            Text("\(episode.number). \(episode.title)")
                .font(.system(size: m.titleFont, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.top, 6)

            if let d = episode.duration, d > 0 {
                Text("\(Int(d / 60))分钟")
                    .font(.system(size: m.metaFont))
                    .foregroundStyle(.white.opacity(0.5))
            }

            if !episode.synopsis.isEmpty {
                Text(episode.synopsis)
                    .font(.system(size: m.synopsisFont))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(m.synopsisLines)
            }
        }
        .frame(width: m.cardWidth, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityLabel("第 \(episode.number) 集 \(episode.title)")
    }

    private var thumbnail: some View {
        AsyncImage(url: episode.thumbnailURL) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Color.white.opacity(0.08)
        }
        .frame(width: m.cardWidth, height: m.cardWidth * 9 / 16)
        .clipped()
        .overlay {
            if isCurrent {
                Image(systemName: "play.fill")
                    .font(.system(size: m.playSize * 0.4))
                    .foregroundStyle(.white)
                    .frame(width: m.playSize, height: m.playSize)
                    .background(Circle().fill(.black.opacity(0.45)))
                    .overlay(Circle().stroke(.white, lineWidth: 1.5))
            }
        }
        .overlay(alignment: .bottom) {
            if let p = episode.progress, p > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.white.opacity(0.3))
                        Rectangle().fill(.white).frame(width: geo.size.width * min(p, 1))
                    }
                }
                .frame(height: 3)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: m.corner, style: .continuous))
        .overlay {
            if isCurrent {
                RoundedRectangle(cornerRadius: m.corner, style: .continuous)
                    .stroke(.white, lineWidth: 2)
            }
        }
    }
}

struct SeasonListView899: View {
    let seasons: [Season899]
    let selectedID: String
    let m: PickerMetrics899
    var onSelect: (Season899) -> Void
    var onClose: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.75).ignoresSafeArea()
                .onTapGesture(perform: onClose)

            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: m.seasonSpacing) {
                        ForEach(seasons) { s in
                            let selected = s.id == selectedID
                            Button { onSelect(s) } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("第 \(s.number) 季")
                                        .font(.system(size: selected ? m.seasonSelectedFont : m.seasonFont,
                                                      weight: selected ? .bold : .regular))
                                        .foregroundStyle(selected ? .white : .white.opacity(0.6))
                                    Text("\(s.episodes.count) 集")
                                        .font(.system(size: m.metaFont))
                                        .foregroundStyle(.white.opacity(0.45))
                                }
                            }
                            .buttonStyle(.plain)
                            .id(s.id)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                    .padding(.bottom, m.seasonCloseSize)
                }
                .mask(
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.12),
                        .init(color: .black, location: 0.8),
                        .init(color: .clear, location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                )
                .onAppear { proxy.scrollTo(selectedID, anchor: .center) }
            }

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: m.seasonCloseSize * 0.38, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(width: m.seasonCloseSize, height: m.seasonCloseSize)
                    .background(Circle().fill(.white))
            }
            .buttonStyle(.plain)
            .padding(.bottom, 12)
        }
    }
}

// MARK: - 接真实数据（vm 包装）

/// 899 选集浮层：季/集真实数据，点集 loadEpisode 真切换；
/// 顺序播放 + 进度条原功能保留在底部 footer，不丢。
struct CPEpisodePicker899: View {
    @ObservedObject var vm: CPPlayerViewModel

    private var seasons899: [Season899] {
        var order: [Int] = []
        var map: [Int: [Episode899]] = [:]
        for e in vm.episodes {
            let s = e.seasonNumber899
            if map[s] == nil { order.append(s) }
            // 904 进度/时长现读：当前集用播放中时间，其余现读 Resume（原进页快照不更新）
            var prog904: Double? = nil
            var dur904 = e.duration899
            if e.isCurrent, vm.duration > 0 {
                prog904 = min(1, max(0, vm.currentTime / vm.duration))
                dur904 = vm.duration
            } else if let k = e.resumeKey904 {
                let ms = Resume.get(k), total = Resume.total(k)
                if total > 0 { prog904 = min(1, max(0, Double(ms) / Double(total))); dur904 = Double(total) / 1000 }
            } else if e.watchedProgress > 0 {
                prog904 = e.watchedProgress
            }
            map[s, default: []].append(Episode899(
                id: e.id, number: e.number, title: e.title,
                duration: dur904, synopsis: e.synopsis899,
                thumbnailURL: e.thumbnailURL ?? e.backdropURL ?? e.posterURL,
                progress: (prog904 ?? 0) > 0 ? prog904 : nil))
        }
        return order.sorted().map { Season899(id: "s\($0)", number: $0, episodes: map[$0] ?? []) }
    }

    var body: some View {
        EpisodePickerOverlay899(
            seasons: seasons899,
            currentEpisodeID: vm.selectedEpisodeID,
            onSelect: { ep in
                if let real = vm.episodes.first(where: { $0.id == ep.id }) {
                    vm.loadEpisode(real)
                }
            },
            onClose: { vm.closePanel() },
            footer: {
                VStack(alignment: .leading, spacing: 10) {
                    Button { vm.isSequentialPlayback.toggle() } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold))
                            Text("顺序播放").font(.system(size: 13, weight: .medium))
                        }
                        .foregroundStyle(.white.opacity(vm.isSequentialPlayback ? 1 : 0.4))
                        .frame(height: 24)
                    }
                    .buttonStyle(.plain)
                    CPTimeline(vm: vm).foregroundStyle(.white)
                }
            }
        )
    }
}
