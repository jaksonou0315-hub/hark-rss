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

    @AppStorage("theme") private var theme: YUEReaderTheme = .paper
    @AppStorage("mode") private var mode: YUEReadMode = .page

    @State private var document: PDFDocument?
    @State private var loadFailed = false
    @State private var page = 0
    @State private var jumpToken = 0
    @State private var chrome = false
    @State private var showTOC = false

    private var pageCount: Int { document?.pageCount ?? (book.pageCount ?? 0) }
    private var accent: Color { Color.bookAccent(book, dark: theme.isDark) }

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
                                   onTapCenter: { chrome.toggle() })
                        if theme.isDark {
                            Color(white: 0.92).blendMode(.difference).allowsHitTesting(false)
                        }
                    }
                    .compositingGroup()
                    .ignoresSafeArea()
                } else if loadFailed {
                    ContentUnavailableView("无法打开 PDF", systemImage: "doc.questionmark",
                                           description: Text("文件可能已被删除，请重新导入"))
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
        .onAppear { open() }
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
            if scenePhase == .active { stats.add(seconds: 15) }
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

            if pageCount > 0 {
                VStack(spacing: 11) {
                    HStack(spacing: 12) {
                        Button("上一页") { jump(to: page - 1) }.disabled(page == 0)
                        Slider(value: Binding(
                            get: { Double(page) },
                            set: { jump(to: Int($0.rounded())) }),
                            in: 0...Double(max(pageCount - 1, 1)), step: 1)
                        Button("下一页") { jump(to: page + 1) }.disabled(page + 1 >= pageCount)
                    }
                    .font(.footnote)
                    HStack {
                        bottomButton("list.bullet", "目录") { showTOC = true }
                            .popover(isPresented: $showTOC, arrowEdge: .bottom) {
                                outline
                                    .dynamicTypeSize(.large)
                                    .yueReaderPopover446(idealWidth: 400, minHeight: 520)
                                    .sheetSize623(.fixed)   // 623 固定62%可上拉large
                            }
                        bottomButton(theme.isDark ? "sun.max" : "moon", theme.isDark ? "日间" : "夜间") {
                            theme = theme.isDark ? .paper : .night
                        }
                        bottomButton(mode == .page ? "scroll" : "book", mode == .page ? "滚动" : "翻页") {
                            mode = mode == .page ? .scroll : .page
                        }
                    }
                }
                .padding(.horizontal, 15).padding(.top, 11).padding(.bottom, 7)
                .glass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .shadow(color: .black.opacity(0.15), radius: 16, y: 6)
                .padding(.horizontal, 12).padding(.bottom, 8)
            }
        }
    }

    private var outline: some View {
        NavigationStack {
            List(book.chapters) { c in
                Button {
                    jump(to: c.pageIndex ?? 0)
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

    private func open() {
        guard document == nil else { return }
        guard let url = book.fileURL, let doc = PDFDocument(url: url) else { loadFailed = true; return }
        let p = library.progress(of: book)
        page = max(0, min(p.chapter, doc.pageCount - 1))
        document = doc
        jumpToken += 1
        library.update(book, chapter: page, offset: 0)
    }

    private func jump(to p: Int) {
        guard pageCount > 0 else { return }
        page = max(0, min(p, pageCount - 1))
        jumpToken += 1
        library.update(book, chapter: page, offset: 0)
    }

    private func pageChanged(_ idx: Int) {
        guard idx != page else { return }
        page = idx
        library.update(book, chapter: idx, offset: 0)
        if idx >= pageCount - 1 { stats.markFinished(book) }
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

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let v = pdfView else { return }
            if v.currentSelection != nil { v.clearSelection(); return }
            let x = g.location(in: v).x / max(v.bounds.width, 1)
            if x > 0.25 && x < 0.75 { parent.onTapCenter() }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
