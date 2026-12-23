import SwiftUI

// MARK: - 811 歌手页横排分类（用户代码原样接入）
// region 接现有严格地区分类 MusicRegions（华语 cpop / 欧美 west / 日韩 jpop+kpop，
// 东南亚/拉丁/泰越/动漫/其他只在「全部」）；kind 男/女/组合工程无性别/组合数据
// （MusicArtist 只有 name/albums，刮削与编辑字段均无此项），按用户注释该三分类
// matches 恒 false、被 availableFilters 隐藏，不靠名字猜性别；将来有数据再接。

enum ArtistFilter: String, CaseIterable, Identifiable {
    case all = "全部", chinese = "华语", western = "欧美", jpkr = "日韩"
    case male = "男歌手", female = "女歌手", group = "组合"
    var id: String { rawValue }

    func matches(region: MusicRegion?) -> Bool {
        switch self {
        case .all:     return true
        case .chinese: return region == .cpop
        case .western: return region == .west
        case .jpkr:    return region == .jpop || region == .kpop
        case .male, .female, .group: return false   // 811 无 kind 数据，隐藏
        }
    }
}

// MARK: - 横排标签
struct ArtistFilterBar: View {
    let filters: [ArtistFilter]
    @Binding var selection: ArtistFilter
    @Namespace private var ns

    private let ink = Color(red: 0.11, green: 0.11, blue: 0.118)      // #1C1C1E
    private let chipFill = Color(red: 0.95, green: 0.95, blue: 0.96)  // #F2F2F5

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(filters) { f in
                        let on = f == selection
                        Text(f.rawValue)
                            .font(.system(size: 15, weight: on ? .semibold : .regular))
                            .foregroundStyle(on ? .white : Color(red: 0.24, green: 0.24, blue: 0.26))
                            .padding(.horizontal, 16)
                            .frame(height: 34)
                            .background {
                                if on {
                                    Capsule().fill(ink).matchedGeometryEffect(id: "chip", in: ns)
                                } else {
                                    Capsule().fill(chipFill)
                                }
                            }
                            .contentShape(.capsule)
                            .id(f)
                            .onTapGesture {
                                withAnimation(.snappy(duration: 0.28)) { selection = f }
                                withAnimation { proxy.scrollTo(f, anchor: .center) }
                            }
                            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)   // 818
                    }
                }
                .padding(.horizontal, 20)   // 811 调用方负边距出血，首胶囊距屏边 20（用户原值）
            }
        }
        .frame(height: 52)
        .sensoryFeedback(.selection, trigger: selection)
        .dynamicTypeSize(.large)   // 字号锁定
    }
}
