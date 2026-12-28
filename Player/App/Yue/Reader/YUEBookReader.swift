// 按格式选择阅读器（合并书斋，2026-12-13）
import SwiftUI

/// TXT → 阅原有的 ReaderView（TextKit 分页、双页、听书、书签、高亮、搜索）
/// EPUB → EPUBReaderView（WKWebView）
/// PDF → PDFReaderView（PDFKit）
struct YUEBookReader: View {
    let book: YUEBook

    var body: some View {
        // Hark 影音：网盘书第一次打开先下载、解析（YUEBridgeGate），本机书直接进阅读器
        YUEBridgeGate(book: book) { book in
        switch book.format {
        case .txt: AnyView(YUEReaderView(book: book))
        case .epub: AnyView(YUEEPUBReaderView(book: book))
        case .pdf: AnyView(YUEPDFReaderView(book: book))
        }
        }
    }
}
