// 964 拆文件避 swift-frontend opaque 崩：EPUB 样式参数独立文件，逻辑不变
import SwiftUI
import UIKit

/// 注入到 EPUB 的样式参数（变化时重新注入 CSS，不重新加载）
struct YUEEPUBStyle: Equatable {
    var theme: YUEReaderTheme
    var font: YUEReaderFont
    var customFontName: String
    var fontSize: Double
    var lineSpacing: Double
    /// 字间距 / 左右边距（2026-12-13）：CSS letter-spacing（em）与 body 左右 padding
    var letterSpacing: YUELetterSpacing = .standard
    var margin: YUEPageMargin = .standard
    /// 1.23.271：「翻页方式」选左右翻页时按屏分栏（CSS 多栏 + 横向分页滚动）；上下滚动保持原样
    var paged: Bool = false

    var css: String {
        let ui = font.uiFont(CGFloat(fontSize))
        let family = "'\(ui.familyName)', '\(ui.fontName)', -apple-system, 'PingFang SC'"
        let lineHeight = 1.0 + (lineSpacing + fontSize * 0.6) / fontSize
        return """
        html,body{background:\(theme.bgCSS) !important;color:\(theme.fgCSS) !important;}
        body{font-size:\(Int(fontSize))px !important;line-height:\(String(format: "%.2f", lineHeight)) !important;
        letter-spacing:\(String(format: "%.2f", Double(letterSpacing.em)))em !important;
        font-family:\(family) !important;padding:56px max(\(Int(margin.points))px, calc((100vw - 680px) / 2)) 96px !important;margin:0 !important;
        -webkit-text-size-adjust:none;word-wrap:break-word;}
        p,div,span,li,h1,h2,h3,h4,h5,h6{color:inherit !important;font-family:inherit !important;letter-spacing:inherit !important;}
        p{margin:0 0 \(Int(lineSpacing + fontSize * 0.4))px 0;text-indent:2em;}
        img,svg,image{max-width:100% !important;height:auto !important;}
        a{color:inherit;}
        """ + (paged ? pagedCSS : "")
    }

    /// 分页：html 按视口宽度分栏，每栏一屏；上下边距放在 html 上，每页都有
    private var pagedCSS: String {
        let pad = "max(\(Int(margin.points))px, calc((100vw - 680px) / 2))"
        return """
        html{height:100vh !important;width:100vw !important;margin:0 !important;box-sizing:border-box !important;
        padding:calc(env(safe-area-inset-top) + 44px) \(pad) calc(env(safe-area-inset-bottom) + 48px) \(pad) !important;
        -webkit-column-width:calc(100vw - 2 * \(pad)) !important;column-width:calc(100vw - 2 * \(pad)) !important;
        -webkit-column-gap:calc(2 * \(pad)) !important;column-gap:calc(2 * \(pad)) !important;
        column-fill:auto !important;overflow-y:hidden !important;}
        body{padding:0 !important;margin:0 !important;height:auto !important;}
        img,svg,image{max-height:calc(100vh - 140px) !important;object-fit:contain;break-inside:avoid;}
        """
    }
}

