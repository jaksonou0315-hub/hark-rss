import SwiftUI
import UIKit

/// 1.23.467 出包：漫画/电子书/电台三张用户原图背景（461/462/463）。
/// 1.23.535 电子书背景换用户代码包奶油风背景图（704×1520，原比例 scaledToFill，
/// 同名资源 ebook_cream_bg 覆盖，EbookCreamBackground 全部调用点同步）；花瓶图新增。
/// GitHub snapshot 推送只收 UTF-8，二进制 jpg 推不上去；原图以 base64 文本
/// （Resources/*.b64.txt）随包，运行时解码回原图字节，不压缩、不改尺寸，
/// 显示仍 scaledToFill 原比例（不要扩大变小）。解码结果缓存，只解一次。
enum BgImages467 {
    static let manga: UIImage? = load("manga_paper_bg.b64")
    static let ebook: UIImage? = load("ebook_cream_bg.b64")
    static let radio: UIImage? = load("radio_vintage_bg.b64")
    /// 1.23.481 电子书书架层板胡桃木纹理条（用户上传 PBR color 图裁山纹带、横向，
    /// 1200×88）；normal/roughness/displacement SwiftUI 用不上，只用 color 图。
    static let walnutShelf: UIImage? = load("walnut_shelf.b64")
    /// 1.23.535 代码包香薰花瓶图（透明底，电子书首页我的收藏层右下摆件）。
    static let ebookVase535: UIImage? = load("ebook_vase535.b64")
    /// 1.23.612 电子书首页 hero 山水图（用户 1.html 内嵌原图 900×704，不压缩改尺寸）。
    static let ebookHero612: UIImage? = load("ebook_hero612.b64")
    /// 1.23.562 播客背景换用户麦克风耳机咖啡杯奶油暖图（704×1520，JPEG q88，
    /// 原比例 scaledToFill；679 起 PodcastBackground 模糊22压暗3% 全部播客页共用，
    /// 播放页改当前封面模糊60压暗8%，563 模糊版资产不再引用）。
    static let podcast562: UIImage? = load("podcast_cream_bg.b64")
    /// 1.23.720 电子书纸质水墨背景包（用户 zip README 对应）：01 首页 852×1846、
    /// 02 我的书架/03 我的收藏/04 详情约 370×1000，原图字节不压缩改尺寸，
    /// scaledToFill 原比例铺满（不要扩大变小）；05 备用未用。
    static let ebookHome720: UIImage? = load("ebook_home720.b64")
    static let ebookShelf720: UIImage? = load("ebook_shelf720.b64")
    static let ebookFav720: UIImage? = load("ebook_fav720.b64")
    static let ebookDetail720: UIImage? = load("ebook_detail720.b64")
    /// 1.23.736 电子书书房顶图（用户上传猫图 1125×840，原字节 b64 不压缩改尺寸）：
    /// 主页/书架共用 EbookHero736 顶图，取代 733/734 的 720 的 01/02 图作顶图
    /// （03 收藏/04 详情口径不变，01/02 资源仍随包）。
    static let ebookHero736: UIImage? = load("ebook_hero736.b64")
    /// 1.23.750 电子书首页新头图 ebook_hero（用户 EbookHome.zip @3x 1170×1562
    /// 原字节 b64，等效 Assets 命名 ebook_hero；主页专用，书架仍猫图 736）。
    static let ebookHero750: UIImage? = load("ebook_hero.b64")

    private static func load(_ name: String) -> UIImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8),
              let data = Data(base64Encoded: text, options: .ignoreUnknownCharacters)
        else { return nil }
        return UIImage(data: data)
    }
}

/// 1.23.720 电子书四页纸质水墨背景：原比例 scaledToFill 铺满全屏，
/// 图缺失回退包底 #F4EBDD；不加噪点（图自带宣纸纹理）、不压暗。
struct EbookPaperBg720: View {
    let image: UIImage?
    var body: some View {
        GeometryReader { g in
            ZStack {
                Color(red: 244/255, green: 235/255, blue: 221/255)
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: g.size.width, height: g.size.height)
                        .clipped()
                }
            }
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// 1.23.736 电子书书房顶图（用户 EbookHero 代码原样数值）：图铺满顶状态栏
/// （height+safeTop）、brightness 0.06/saturation 0.95、左上径向提亮
/// （0.75/0.45→clear，半径宽×0.9）、下沿渐隐 mask（0/0.45 实、0.8 处 0.3、底 clear）
/// 露出纸色背景；标题 content 压图上，左右 20、顶 safeTop+64 让开玻璃返回键。
/// 图源为 BgImages467.ebookHero736（原字节 b64，等效 Assets 的 ebook_hero）；
/// safeTop 取 geo 与窗口 inset 较大者，防 ScrollView ignoresSafeArea 后 geo 报 0 顶留空。
struct EbookHero736<Content: View>: View {
    var height: CGFloat = 240              // 主页 240，书架 300
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { geo in
            let top = max(geo.safeAreaInsets.top, MusicExpandHost.windowInsets.top)
            ZStack(alignment: .topLeading) {
                if let img = BgImages467.ebookHero736 {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: height + top)
                        .brightness(0.06)
                        .saturation(0.95)
                        .clipped()
                        .overlay(
                            RadialGradient(
                                colors: [Color(red: 0.98, green: 0.953, blue: 0.918).opacity(0.75),
                                         Color(red: 0.98, green: 0.953, blue: 0.918).opacity(0.45),
                                         .clear],
                                center: .topLeading,
                                startRadius: 0,
                                endRadius: geo.size.width * 0.9
                            )
                        )
                        .mask(
                            LinearGradient(stops: [
                                .init(color: .black, location: 0),
                                .init(color: .black, location: 0.45),
                                .init(color: .black.opacity(0.3), location: 0.8),
                                .init(color: .clear, location: 1)
                            ], startPoint: .top, endPoint: .bottom)
                        )
                }
                content()
                    .padding(.horizontal, 20)
                    .padding(.top, top + 64)
            }
            .ignoresSafeArea(edges: .top)
        }
        .frame(height: height)
    }
}

/// 1.23.736 纸色背景（用户代码）：#F6EEE4→#EFE4D6 纵向渐变铺满，
/// 主页/书架页底共用，顶图下沿渐隐露出此纸色。
struct EbookPaperBackground736: View {
    var body: some View {
        LinearGradient(
            colors: [Color(red: 0xF6/255, green: 0xEE/255, blue: 0xE4/255),
                     Color(red: 0xEF/255, green: 0xE4/255, blue: 0xD6/255)],
            startPoint: .top, endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}

extension View {
    func ebookBackground736() -> some View { background(EbookPaperBackground736()) }
}

// 1.23.467 CI rerun: previous run queued 15min then cancelled (runner not acquired).
