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
    /// 原比例 scaledToFill，PodAddBackground 全部调用点同步）。
    static let podcast562: UIImage? = load("podcast_cream_bg.b64")
    /// 1.23.563 播客播放页专用背景：同图模糊版带同心弧（704×1520，JPEG q88，
    /// 原比例 scaledToFill）；只播放页用，其他播客页保持 562 清晰图。
    static let podcastPlayer563: UIImage? = load("podcast_player_bg.b64")

    private static func load(_ name: String) -> UIImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8),
              let data = Data(base64Encoded: text, options: .ignoreUnknownCharacters)
        else { return nil }
        return UIImage(data: data)
    }
}

// 1.23.467 CI rerun: previous run queued 15min then cancelled (runner not acquired).
