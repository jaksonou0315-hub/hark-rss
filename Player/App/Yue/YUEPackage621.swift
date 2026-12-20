import SwiftUI
import UIKit
import CoreText

/// 1.23.621 电子书九页审计补齐：用户新代码包（1-9.html）共通件。
/// 包共通：底 #F4EBDD + body:before 180 平铺棕噪点 opacity.5 alpha.09；
/// .card 平面 #E9DCC8 圆角16 + 顶部内高光白.55 + 双影（0 2 3 rgba(80,55,30,.06) /
/// 0 8 20 rgba(80,55,30,.10)），不是液态玻璃折射；
/// @font-face SerifX（NotoSerifSC-ExtraLight）与 Brush（MaShanZheng-Regular 子集）
/// 原字体以 base64 文本随包（snapshot 只收 UTF-8），运行时注册后按包字形显示，
/// 注册失败回退系统衬线。
enum YUEPkg621 {
    static let bg = Color(red: 244/255, green: 235/255, blue: 221/255)    // #F4EBDD
    static let card = Color(red: 233/255, green: 220/255, blue: 200/255)  // #E9DCC8
    static let ink = Color(red: 48/255, green: 40/255, blue: 32/255)      // #302820
    static let sub = Color(red: 141/255, green: 122/255, blue: 102/255)   // #8D7A66
    static let amber = Color(red: 152/255, green: 97/255, blue: 59/255)   // #98613B
    static let light = Color(red: 181/255, green: 138/255, blue: 85/255)  // #B58A55
    static let shadowBrown = Color(red: 80/255, green: 55/255, blue: 30/255)

    // MARK: 包内字体

    private static let fontsReady621: Bool = {
        var ok = true
        for name in ["ebook_serifx621.b64", "ebook_brush621.b64"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "txt"),
                  let text = try? String(contentsOf: url, encoding: .utf8),
                  let data = Data(base64Encoded: text, options: .ignoreUnknownCharacters)
            else { ok = false; continue }
            let dst = FileManager.default.temporaryDirectory
                .appendingPathComponent(name + ".ttf")
            if !FileManager.default.fileExists(atPath: dst.path) {
                try? data.write(to: dst)
            }
            var err: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(dst as CFURL, .process, &err) {
                // 已注册过也会返回 false，字体能用就不算失败
                if UIFont(name: "NotoSerifSC-ExtraLight", size: 12) == nil
                    && UIFont(name: "MaShanZheng-Regular", size: 12) == nil { ok = false }
            }
        }
        return ok
    }()

    /// 包 .sf / SerifX 衬线（包内 font-weight:700，ExtraLight 字面靠系统合成粗体，同浏览器）
    static func serif(_ size: CGFloat) -> Font {
        _ = fontsReady621
        if UIFont(name: "NotoSerifSC-ExtraLight", size: size) != nil {
            return Font.custom("NotoSerifSC-ExtraLight", size: size).weight(.bold)
        }
        return Font.system(size: size, weight: .bold, design: .serif)
    }

    /// 包首页标语 Brush 书法体
    static func brush(_ size: CGFloat) -> Font {
        _ = fontsReady621
        if UIFont(name: "MaShanZheng-Regular", size: size) != nil {
            return Font.custom("MaShanZheng-Regular", size: size)
        }
        return Font.system(size: size, weight: .bold, design: .serif)
    }

    // MARK: 包 body:before 噪点

    static let noiseTile621: UIImage = {
        let size = CGSize(width: 180, height: 180)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            var seed: UInt64 = 0x9E3779B97F4A7C15
            func rnd() -> CGFloat {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat((seed >> 33) & 0xFFFF) / 65535
            }
            for _ in 0..<9000 {
                let a = 0.09 * (0.35 + 0.65 * rnd())
                ctx.cgContext.setFillColor(UIColor(red: 0.35, green: 0.25, blue: 0.15, alpha: a).cgColor)
                ctx.cgContext.fill(CGRect(x: rnd() * 180, y: rnd() * 180, width: 1, height: 1))
            }
        }
    }()

    /// 全页底：#F4EBDD + 噪点平铺（盖底、内容之下）
    static var pageBackground: some View {
        ZStack {
            bg
            Image(uiImage: noiseTile621).resizable(resizingMode: .tile)
                .opacity(0.5)
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension View {
    /// 包 .card 平面卡：实底 + 顶部 1px 内高光白.55 + 双影，无玻璃折射
    func yuePkgCard621(radius: CGFloat = 16, fill: Color = YUEPkg621.card) -> some View {
        self
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(fill)
                    .overlay(alignment: .top) {
                        Rectangle().fill(Color.white.opacity(0.55))
                            .frame(height: 1).padding(.horizontal, radius)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            }
            .shadow(color: YUEPkg621.shadowBrown.opacity(0.06), radius: 1.5, x: 0, y: 2)
            .shadow(color: YUEPkg621.shadowBrown.opacity(0.10), radius: 10, x: 0, y: 8)
    }

    /// 包 .grp 平面组卡：实底 + 双影（0 2 3 .05 / 0 8 20 .08），无内高光无玻璃
    func yuePkgGroup621(radius: CGFloat = 16, fill: Color = YUEPkg621.card) -> some View {
        self
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill)
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .shadow(color: YUEPkg621.shadowBrown.opacity(0.05), radius: 1.5, x: 0, y: 2)
            .shadow(color: YUEPkg621.shadowBrown.opacity(0.08), radius: 10, x: 0, y: 8)
    }
}
