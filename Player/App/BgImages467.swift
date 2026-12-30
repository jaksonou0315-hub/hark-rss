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
    /// 1.23.720 电子书纸质水墨背景包 03 我的收藏图（约 370×1000，原图字节
    /// 不压缩改尺寸，scaledToFill 原比例铺满）：收藏页仍在用，保留。
    /// 01 首页/02 书架/04 详情三图与 736 书房猫图在 750/751/753 整换后零调用，
    /// 已删代码引用（对应 .b64 资源文件待推送时一并清除，本地不删文件）。
    static let ebookFav720: UIImage? = load("ebook_fav720.b64")
    /// 1.23.750 电子书首页新头图 ebook_hero（用户 EbookHome.zip @3x 1170×1562
    /// 原字节 b64，等效 Assets 命名 ebook_hero；主页/书架/搜索共用）。
    static let ebookHero750: UIImage? = load("ebook_hero.b64")
    /// 1.23.980 iPad 电子书新素材（用户 zip 原字节 b64）：竖/横头图（阳光书房橘猫）
    /// + 竖/横奶油窗影背景，2064×2752 / 2752×2064；仅 iPad 电子书主页用，手机不动。
    static let ebookPadHeaderPortrait980: UIImage? = load("ebook_header_ipad_portrait980.b64")
    static let ebookPadBgPortrait980: UIImage? = load("ebook_bg_ipad_portrait980.b64")
    static let ebookPadHeaderLandscape980: UIImage? = load("ebook_header_ipad_landscape980.b64")
    static let ebookPadBgLandscape980: UIImage? = load("ebook_bg_ipad_landscape980.b64")
    /// 1.23.981 iPad 漫画背景新素材（用户 zip 原字节 b64）：竖/横黑白分镜纸
    /// 2064×2752 / 2752×2064；仅 iPad 漫画页用，scaledToFill 原比例居中裁切
    /// 绝不拉伸，手机漫画背景 manga 不动。
    static let mangaPadBgPortrait981: UIImage? = load("manga_bg_ipad_portrait981.b64")
    static let mangaPadBgLandscape981: UIImage? = load("manga_bg_ipad_landscape981.b64")

    private static func load(_ name: String) -> UIImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8),
              let data = Data(base64Encoded: text, options: .ignoreUnknownCharacters)
        else { return nil }
        return UIImage(data: data)
    }
}

/// 1.23.720 电子书收藏页纸质水墨背景：原比例 scaledToFill 铺满全屏，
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

// 1.23.467 CI rerun: previous run queued 15min then cancelled (runner not acquired).
