// SPDX-License-Identifier: AGPL-3.0-or-later
// Standalone extraction of Coda's ArtworkPalette (kaset ColorExtractor approach).
// ============================================================
// 用途：播放器的双色取色（10×10 缩略 + 饱和度加权 + 色相圆周平均）
// 746 接入：NowPlayingView 背景 LinearGradient(primary→secondary)，
// 铺满大封面保留、白字；FluidArtworkBackground 未发，流动背景先删，
// 发来后 colors 参数传同一个 ArtworkColors 即可。
// ============================================================
import CoreGraphics
import SwiftUI

struct ArtworkColors: Equatable {
    var primary: Color
    var secondary: Color

    static let fallback = ArtworkColors(
        primary: Color(red: 0.16, green: 0.16, blue: 0.20),
        secondary: Color(red: 0.09, green: 0.09, blue: 0.12)
    )
}

/// 图内容指纹：8×8 缩略像素 FNV-1a 哈希 + 原尺寸。缓存键只用封面字符串时，
/// 同 key 换图（同名文件被替换/同 URL 内容更新）会命中旧色/旧纹理；
/// 键里拼上指纹，换图即新键。8×8 绘制极便宜，可在查缓存前算。
enum ArtworkFingerprint {
    static func of(_ cgImage: CGImage) -> String {
        let size = 8
        var raw = [UInt8](repeating: 0, count: size * size * 4)
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(data: &raw, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: 4 * size, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: info) else {
            return "\(cgImage.width)x\(cgImage.height)"
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in raw {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        return "\(cgImage.width)x\(cgImage.height)-\(String(hash, radix: 16))"
    }
}

enum ArtworkPalette {
    private final class Box: NSObject {
        let colors: ArtworkColors
        init(_ c: ArtworkColors) { colors = c }
    }
    private nonisolated(unsafe) static let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 256
        return c
    }()

    /// Pass the artwork as a CGImage (UIImage.cgImage / NSImage.cgImage(forProposedRect:...)).
    @MainActor
    static func extract(from image: CGImage, cacheKey: String) -> ArtworkColors {
        // 键拼图指纹：同 cacheKey 换图不命中旧色
        let key = cacheKey + "|" + ArtworkFingerprint.of(image)
        if let hit = cache.object(forKey: key as NSString) { return hit.colors }
        let colors = compute(from: image)
        cache.setObject(Box(colors), forKey: key as NSString)
        return colors
    }

    private static func compute(from cgImage: CGImage) -> ArtworkColors {
        // 1. Shrink to 10x10.
        let size = 10
        let bpp = 4
        var raw = [UInt8](repeating: 0, count: size * size * bpp)
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(data: &raw, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: bpp * size, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: info) else { return .fallback }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

        // 2. RGB -> HSB, weight vivid mid-brightness pixels highest.
        var samples: [(h: CGFloat, s: CGFloat, b: CGFloat, w: CGFloat)] = []
        for y in 0..<size {
            for x in 0..<size {
                let o = (y * size + x) * bpp
                let r = CGFloat(raw[o]) / 255
                let g = CGFloat(raw[o + 1]) / 255
                let bl = CGFloat(raw[o + 2]) / 255
                let a = CGFloat(raw[o + 3]) / 255
                guard a > 0.1 else { continue }

                let maxC = max(r, g, bl)
                let minC = min(r, g, bl)
                let delta = maxC - minC
                var h: CGFloat = 0
                let s: CGFloat = maxC == 0 ? 0 : delta / maxC
                let b = maxC
                if delta > 0.00001 {
                    if r == maxC { h = (g - bl) / delta }
                    else if g == maxC { h = 2 + (bl - r) / delta }
                    else { h = 4 + (r - g) / delta }
                    h /= 6
                    if h < 0 { h += 1 }
                }
                let w = s * (1 - abs(b - 0.55))
                samples.append((h, s, b, max(w, 0.01)))
            }
        }
        guard !samples.isEmpty else { return .fallback }

        // 3. Weighted circular mean of hue.
        var sinSum: CGFloat = 0, cosSum: CGFloat = 0, wSum: CGFloat = 0
        var sSum: CGFloat = 0, bSum: CGFloat = 0
        for p in samples {
            let angle = p.h * 2 * .pi
            sinSum += sin(angle) * p.w
            cosSum += cos(angle) * p.w
            sSum += p.s * p.w
            bSum += p.b * p.w
            wSum += p.w
        }
        var hue = atan2(sinSum, cosSum) / (2 * .pi)
        if hue < 0 { hue += 1 }
        let saturation = min(sSum / wSum * 1.15, 0.72)
        let brightness = bSum / wSum

        // 4. Two colors: a mid primary and a darker, slightly shifted secondary.
        let primary = Color(hue: hue, saturation: saturation,
                            brightness: min(max(brightness, 0.32), 0.5))
        let secondary = Color(hue: (hue + 0.06).truncatingRemainder(dividingBy: 1),
                              saturation: min(saturation * 1.1, 0.8),
                              brightness: min(max(brightness * 0.5, 0.12), 0.26))
        return ArtworkColors(primary: primary, secondary: secondary)
    }
}
