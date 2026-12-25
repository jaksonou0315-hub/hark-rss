// 851 旧漫画阅读器死代码族已清空（原 ReadingComicReader 约 1076 行 + ReadingComicTools 约 451 行）。
// 全仓 grep 确认：ReadingComicReader / ReadComicVM / ReadZipPages / ReadPDFPages / ReadFolderPages /
// ReadZoomScroll / ReadZoomImage / ReadComicPageView / ReadComicStripPage / ReadComicThumb /
// ReadChip / ReadComicToolsPanel / ReadFilterBar / ReadTranslateSheet / ReadGestureSheet /
// InkReaderChip / InkReaderTools / ReadToolsSheetGlassBackground 等符号在两文件之外零引用；
// 现行漫画阅读走 MoYuZhi ReaderView。849 对这两文件弹窗底色的改动随清空作废（无引用、无影响）。
// 推送不能删文件，故留此说明文件。ReadPageSource 协议随之移除，ReadingRar 里仅供旧阅读器的
// ReadRarPages 一并删除（ReadRar 本体仍被 MYZBridge/ReadingStore 使用，未动）。
import Foundation
