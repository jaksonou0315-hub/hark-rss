// PDF 阅读（改编自「书斋」PDFKitReader，合并进「阅」2026-12-13）
// 进度：Progress.chapter = 页码（0 起）；目录 = PDF 大纲（Chapter.pageIndex）
import SwiftUI
import UIKit
import PDFKit

struct YUEPDFReaderView: View {
    @EnvironmentObject var library: YUELibrary
    @EnvironmentObject var stats: YUEReadingStats
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let book: YUEBook
    private let tick = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    // 937 夜间/翻页按格式分开存：PDF 用自己的键（首次从旧共用键迁移），不再串 TXT/EPUB
    @AppStorage("theme.pdf937") private var theme: YUEReaderTheme = .paper
    @AppStorage("mode.pdf937") private var mode: YUEReadMode = .page

    @State private var document: PDFDocument?
    @State private var loadFailed = false
    @State private var loadReason937: String? = nil   // 937 失败写明原因（缺失/损坏/加密）
    @State private var loading937 = true              // 937 后台打开大文件，加载态明示
    @State private var openSeq937 = 0
    @State private var page = 0
    @State private var jumpToken = 0
    @State private var chrome = false
    @State private var showTOC = false
    @State private var sliderPage937: Double? = nil
    @State private var moved937 = false
    @State private var suppressFinished937 = false
    @State private var lastActive937 = Date.now

    private var pageCount: Int { document?.pageCount ?? (book.pageCount ?? 0) }
    private var accent: Color { Color.bookAccent(book, dark: theme.isDark) }

    // 958 内联 Binding 抽显式类型计算属性（减 body 类型推断负担，逻辑不变）
    private var pageSliderBinding958: Binding<Double> {
        Binding<Double>(get: { sliderPage937 ?? Double(page) }, set: { sliderPage937 = $0 })
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                theme.bg.ignoresSafeArea()
                if let doc = document {
                    // 851 夜间真反色页面内容（原只换背景，白页刺眼）：difference 混合灰白层，
                    // 白页→深灰、黑字→浅字；不吃触摸，工具栏在组外不受影响
                    Group {
                        YUEYuePDFView(document: doc, page: page, jumpToken: jumpToken,
                                   paged: mode == .page,
                                   wide: geo.size.width >= 700 && geo.size.width > geo.size.height * 1.1,
                                   background: UIColor(theme.bg),
                                   onPageChange: { pageChanged($0) },
                                   onTapCenter: { chrome.toggle() },
                                   onPrevPage937: { jump(to: page - 1) },   // 937 左右点按翻页
                                   onNextPage937: { jump(to: page + 1) },
                                   onTapAny937: { lastActive937 = .now })
                        if theme.isDark {
                            Color(white: 0.92).blendMode(.difference).allowsHitTesting(false)
                        }
                    }
                    .compositingGroup()
                    .ignoresSafeArea()
                } else if loadFailed {
                    ContentUnavailableView("无法打开 PDF", systemImage: "doc.questionmark",
                                           description: Text(loadReason937 ?? "文件可能已被删除，请重新导入"))
                } else if loading937 {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在打开 PDF…").font(.subheadline).foregroundStyle(.secondary)
                        Text("大文件可能需要几秒").font(.caption).foregroundStyle(.secondary)
                    }
                }

                // 页脚（常驻，很淡）
                if !chrome && pageCount > 0 {
                    VStack {
                        Spacer()
                        Text("第 \(page + 1) / \(pageCount) 页")
                            .font(.caption2.monospacedDigit()).foregroundStyle(theme.fg.opacity(0.45))
                            .padding(.bottom, 8)
                    }
                    .allowsHitTesting(false)
                }

                if chrome || loadFailed { chromeOverlay.transition(.opacity) }
            }
        }
        .onAppear { migrateFormatPrefs937(); open() }
        .onDisappear { openSeq937 += 1 }   // 937 关掉后后台打开结果不再回写
        .statusBarHidden(!chrome)
        .tint(accent)
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .animation(.easeOut(duration: 0.2), value: chrome)
        .background {
            Group {
                Button("") { jump(to: page + 1) }.keyboardShortcut(.rightArrow, modifiers: [])
                Button("") { jump(to: page - 1) }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("") { showTOC = true; chrome = true }.keyboardShortcut("t")
                Button("") { chrome = false }.keyboardShortcut(.escape, modifiers: [])
            }
            .opacity(0).allowsHitTesting(false)
        }
        .onReceive(tick) { _ in
            // 937 挂机不计时：前台且 3 分钟内有翻页/点按才记
            if scenePhase == .active && Date.now.timeIntervalSince(lastActive937) < 180 {
                stats.add(seconds: 15)
            }
        }
    }

    private var chromeOverlay: some View {
        VStack(spacing: 0) {
            ZStack {
                VStack(spacing: 2) {
                    Text(book.title).font(.system(.subheadline, design: .serif).weight(.semibold)).lineLimit(1)
                    Text(pageCount > 0 ? "第 \(page + 1) / \(pageCount) 页" : "PDF")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 60)
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                            .frame(width: 34, height: 34)
                            .glass(in: Circle(), interactive: true)
                    }
                    .foregroundStyle(.primary)
                    .accessibilityLabel("关闭")
                    .hit44(5)
                    Spacer()
                }
            }
            .padding(.horizontal, 16).padding(.top, 6)

            Spacer()

            if pageCount > 0 || loadFailed {
                VStack(spacing: 11) {
                    HStack(spacing: 12) {
                        Button("上一页") { jump(to: page - 1) }.disabled(page == 0 || loadFailed)
                        // 937 页码滑杆防抖：拖动只预览页码，松手才跳（原逐格跳页+写进度）
                        Slider(value: pageSliderBinding958,
                            in: 0...Double(max(pageCount - 1, 1)), step: 1,
                            onEditingChanged: { editing in
                                if !editing, let v = sliderPage937 {
                                    sliderPage937 = nil
                                    jump(to: Int(v.rounded()), viaJump937: true)
                                }
                            })
                            .disabled(loadFailed || pageCount <= 1)
                        Button("下一页") { jump(to: page + 1) }.disabled(page + 1 >= pageCount || loadFailed)
                    }
                    .font(.footnote)
                    .opacity(loadFailed ? 0.4 : 1)   // 937 失败态禁用看得出来
                    if let v = sliderPage937 {
                        Text("第 \(Int(v.rounded()) + 1) / \(pageCount) 页")
                            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    // 937 失败态假钮禁用并写因；正常态说明 PDF 无书签/笔记/听书（进度自动保存）
                    Text(loadFailed ? (loadReason937 ?? "无法打开，已禁用翻页与目录")
                                    : "进度自动保存 · PDF 暂不支持书签 / 笔记 / 听书")
                        .font(.caption2).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    HStack {
                        bottomButton("list.bullet", "目录") { showTOC = true }
                            .disabled(loadFailed)   // 937 失败态目录禁用，不假装能开
                            .popover(isPresented: $showTOC, arrowEdge: .bottom) {
                                outline
                                    .dynamicTypeSize(.large)
                                    .yueReaderPopover446(idealWidth: 400, minHeight: 520)
                                    .sheetSize623(.fixed)   // 623 固定62%可上拉large
                            }
                        bottomButton(theme.isDark ? "sun.max" : "moon", theme.isDark ? "日间" : "夜间") {
                            theme = theme.isDark ? .paper : .night
                        }
                        .disabled(loadFailed)
                        bottomButton(mode == .page ? "scroll" : "book", mode == .page ? "滚动" : "翻页") {
                            mode = mode == .page ? .scroll : .page
                        }
                        .disabled(loadFailed)
                    }
                    .opacity(loadFailed ? 0.4 : 1)
                }
                .padding(.horizontal, 15).padding(.top, 11).padding(.bottom, 7)
                .glass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .shadow(color: .black.opacity(0.15), radius: 16, y: 6)
                .padding(.horizontal, 12).padding(.bottom, 8)
                .frame(maxWidth: 680)   // 978 阅读器底部工具条封顶680居中，手机不变
            }
        }
    }

    /// 937 无大纲时导入层塞了单条「正文」占位，不拿它假装目录
    private var hasOutline937: Bool {
        !(book.chapters.count <= 1 && (book.chapters.first?.title == "正文" || book.chapters.isEmpty))
    }

    private var outline: some View {
        NavigationStack {
            Group {
            if !hasOutline937 {
                ContentUnavailableView("这本 PDF 没有大纲目录", systemImage: "list.bullet",
                                       description: Text("可用下方滑杆或左右点按翻页，进度会自动保存。PDF 暂不支持书签 / 笔记 / 听书。"))
            } else {
            List(book.chapters) { c in
                Button {
                    jump(to: c.pageIndex ?? 0, viaJump937: true)
                    showTOC = false
                } label: {
                    HStack {
                        Text(c.displayTitle491).foregroundStyle(Color.primary)
                        Spacer()
                        Text("\((c.pageIndex ?? 0) + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.plain)
            }
            }
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func bottomButton(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18))
                Text(title).font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
        }
        .foregroundStyle(accent)
    }

    // MARK: 逻辑

    /// 937 首次打开 PDF 时把旧共用夜间/翻页迁到 PDF 专属键，之后与 TXT/EPUB 互不串
    private func migrateFormatPrefs937() {
        let d = UserDefaults.standard
        if d.object(forKey: "theme.pdf937") == nil,
           let raw = d.string(forKey: "theme"), let t = YUEReaderTheme(rawValue: raw) { theme = t }
        if d.object(forKey: "mode.pdf937") == nil,
           let raw = d.string(forKey: "mode"), let m = YUEReadMode(rawValue: raw) { mode = m }
    }

    private func open() {
        guard document == nil, !loadFailed, openSeq937 == 0 else { return }   // 937 后台打开只启动一次
        guard let url = book.fileURL else {
            loadFailed = true; loading937 = false
            loadReason937 = "这本书的 PDF 文件不存在，请重新导入。"
            return
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            loadFailed = true; loading937 = false
            loadReason937 = "PDF 文件已被删除或移动，请重新导入。"
            return
        }
        // 937 H8 后台打开大文件（原主线程 PDFDocument(url:) 大文件打开冻屏）
        loading937 = true
        openSeq937 += 1
        let seq937 = openSeq937
        let savedPage937 = library.progress(of: book).chapter
        DispatchQueue.global(qos: .userInitiated).async {
            let doc = PDFDocument(url: url)
            DispatchQueue.main.async {
                guard openSeq937 == seq937 else { return }
                loading937 = false
                guard let doc else {
                    loadFailed = true
                    loadReason937 = "PDF 文件损坏或格式不受支持，无法打开，请重新导入。"
                    return
                }
                if doc.isEncrypted && doc.isLocked {
                    loadFailed = true
                    loadReason937 = "这本 PDF 已加密需要密码，暂不支持打开。"
                    return
                }
                guard doc.pageCount > 0 else {
                    loadFailed = true
                    loadReason937 = "这本 PDF 没有可读页面，文件可能已损坏。"
                    return
                }
                // 937 打开不写进度顶最近：只恢复页码，真翻页后才写
                page = max(0, min(savedPage937, doc.pageCount - 1))
                lastActive937 = .now
                document = doc
                jumpToken += 1
            }
        }
    }

    /// viaJump937：滑杆/目录跳页（跳末页不算读完）；顺序翻页不带标记
    private func jump(to p: Int, viaJump937: Bool = false) {
        guard document != nil, pageCount > 0 else { return }
        let target937 = max(0, min(p, pageCount - 1))
        lastActive937 = .now
        suppressFinished937 = viaJump937 && target937 == pageCount - 1
        let changed937 = target937 != page
        page = target937
        jumpToken += 1
        // 937 跳回恢复页不写进度顶最近；真换页才写
        if changed937 || moved937 {
            moved937 = true
            library.update(book, chapter: page, offset: 0)
        }
        if !viaJump937 && page >= pageCount - 1 && changed937 { stats.markFinished(book) }
    }

    private func pageChanged(_ idx: Int) {
        guard pageCount > 0, idx >= 0, idx < pageCount, idx != page else { return }
        page = idx
        moved937 = true
        lastActive937 = .now
        if idx < pageCount - 1 { suppressFinished937 = false }   // 937 离开末页后再翻回算真读完
        library.update(book, chapter: idx, offset: 0)
        if idx >= pageCount - 1 && !suppressFinished937 { stats.markFinished(book) }
    }
}

/// PDFView 封装：翻页（横向）/ 滚动（纵向），宽屏双页
struct YUEYuePDFView: UIViewRepresentable {
    let document: PDFDocument
    let page: Int
    let jumpToken: Int
    let paged: Bool
    let wide: Bool
    let background: UIColor
    var onPageChange: (Int) -> Void
    var onTapCenter: () -> Void
    var onPrevPage937: () -> Void = {}
    var onNextPage937: () -> Void = {}
    var onTapAny937: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.document = document
        v.autoScales = true
        let c = context.coordinator
        c.pdfView = v
        NotificationCenter.default.addObserver(c, selector: #selector(Coordinator.pageChanged),
                                               name: .PDFViewPageChanged, object: v)
        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tapped(_:)))
        tap.delegate = c
        tap.cancelsTouchesInView = false
        // 937 双击缩放不闪工具栏/不误翻页：单击等双击判定失败才触发（双击本身交 PDFView 缩放）
        let doubleTap937 = UITapGestureRecognizer(target: c, action: #selector(Coordinator.doubleTapped937(_:)))
        doubleTap937.numberOfTapsRequired = 2
        doubleTap937.delegate = c
        doubleTap937.cancelsTouchesInView = false
        tap.require(toFail: doubleTap937)
        v.addGestureRecognizer(doubleTap937)
        v.addGestureRecognizer(tap)
        return v
    }

    func updateUIView(_ v: PDFView, context: Context) {
        let c = context.coordinator
        c.parent = self
        v.backgroundColor = background
        let modeKey = "\(paged)|\(wide)"
        if modeKey != c.modeKey {
            c.modeKey = modeKey
            if paged {
                v.displayMode = wide ? .twoUp : .singlePage
                v.usePageViewController(!wide, withViewOptions: nil)
            } else {
                v.usePageViewController(false, withViewOptions: nil)
                v.displayMode = wide ? .twoUpContinuous : .singlePageContinuous
            }
            v.displayDirection = paged ? .horizontal : .vertical
            v.autoScales = true
            c.lastJump = -1
        }
        if jumpToken != c.lastJump {
            c.lastJump = jumpToken
            if let target = document.page(at: page) {
                DispatchQueue.main.async { v.go(to: target) }
            }
        }
    }

    static func dismantleUIView(_ v: PDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: YUEYuePDFView
        weak var pdfView: PDFView?
        var modeKey = ""
        var lastJump = -1

        init(_ p: YUEYuePDFView) { parent = p }

        @objc func pageChanged() {
            guard let v = pdfView, let page = v.currentPage, let doc = v.document else { return }
            let idx = doc.index(for: page)
            DispatchQueue.main.async { self.parent.onPageChange(idx) }
        }

        @objc func doubleTapped937(_ g: UITapGestureRecognizer) {
            parent.onTapAny937()   // 只占位让单击等它失败，缩放由 PDFView 自己处理
        }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let v = pdfView else { return }
            parent.onTapAny937()
            if v.currentSelection != nil { v.clearSelection(); return }
            let x = g.location(in: v).x / max(v.bounds.width, 1)
            // 937 左右点按翻页（原左右点按无反应），中间呼出工具栏；
            // 放大状态下左右点按不翻页（正在看细节/平移），只认中间
            let zoomed937 = v.scaleFactor > v.scaleFactorForSizeToFit * 1.05
            if x <= 0.25 {
                if !zoomed937 { parent.onPrevPage937() }
            } else if x >= 0.75 {
                if !zoomed937 { parent.onNextPage937() }
            } else {
                parent.onTapCenter()
            }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
