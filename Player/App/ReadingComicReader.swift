import SwiftUI
import UIKit
import PDFKit

// MARK: - 漫画阅读器 1.23.185
// 全屏；点中间出玻璃顶栏 / 底部面板，点左右翻页；右→左 / 左→右 / 竖向滚动 / 双页，每本书记住方向和进度。
// 大图按需加载、前后预取几页，ImageIO 缩小到屏幕大小，NSCache 限总内存。

@MainActor
protocol ReadPageSource: AnyObject {
    var count: Int { get }
    func load(_ i: Int, maxPixel: Int) async -> UIImage?
}

@MainActor
final class ReadZipPages: ReadPageSource {
    let zip: ReadZip
    let entries: [ReadZip.Entry]
    init(zip: ReadZip, entries: [ReadZip.Entry]) { self.zip = zip; self.entries = entries }
    var count: Int { entries.count }
    func load(_ i: Int, maxPixel: Int) async -> UIImage? {
        guard entries.indices.contains(i) else { return nil }
        let z = zip, e = entries[i]
        return await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let d = try? z.data(e) else { return nil }
            return ReadImage.downsample(data: d, maxPixel: maxPixel)
        }.value
    }
}

@MainActor
final class ReadPDFPages: ReadPageSource {
    let doc: PDFDocument
    private let queue = DispatchQueue(label: "reading.pdf.render")
    init(doc: PDFDocument) { self.doc = doc }
    var count: Int { doc.pageCount }
    func load(_ i: Int, maxPixel: Int) async -> UIImage? {
        guard let pg = doc.page(at: i) else { return nil }
        let q = queue
        let sc = UIScreen.main.scale
        return await withCheckedContinuation { (c: CheckedContinuation<UIImage?, Never>) in
            q.async {
                let r = pg.bounds(for: .mediaBox)
                let m = max(r.width, r.height)
                guard m > 0 else { c.resume(returning: nil); return }
                let s = CGFloat(maxPixel) / m / sc
                let img = pg.thumbnail(of: CGSize(width: r.width * s, height: r.height * s), for: .mediaBox)
                c.resume(returning: img)
            }
        }
    }
}

@MainActor
final class ReadFolderPages: ReadPageSource {
    let sid: UUID
    let files: [RemoteFile]
    init(sid: UUID, files: [RemoteFile]) { self.sid = sid; self.files = files }
    var count: Int { files.count }
    func load(_ i: Int, maxPixel: Int) async -> UIImage? {
        guard files.indices.contains(i), let u = try? await ReadingFiles.local(sid, files[i]) else { return nil }
        return await Task.detached(priority: .userInitiated) { ReadImage.downsample(url: u, maxPixel: maxPixel) }.value
    }
}

@MainActor
final class ReadComicVM: ObservableObject {
    let book: ReadBook
    @Published private(set) var chapter: Int
    @Published var page = 0
    @Published private(set) var count = 0
    @Published private(set) var loading = true
    @Published private(set) var error: String?
    @Published var direction: String
    @Published private(set) var gen = 0
    private var source: ReadPageSource?
    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 160 * 1024 * 1024
        c.countLimit = 14
        return c
    }()
    private let thumbs: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 300; return c }()
    private var loadingKeys: [String: Task<UIImage?, Never>] = [:]
    let startPage: Int?

    // 1.23.186 工具：每本书记住的设置、出图缓存、分镜、翻译
    @Published private(set) var fx: ReadComicFX
    @Published private(set) var fxRemembered: Bool
    @Published private(set) var trReady: Set<Int> = []
    @Published var trStatus: String?
    @Published var notice: String?
    let tr = ReadTrBroker()
    private var trMem: [Int: ReadTrPage] = [:]
    private var trTasks: [Int: Task<Void, Never>] = [:]
    private let processed: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 120 * 1024 * 1024
        c.countLimit = 10
        return c
    }()
    private var panelCache: [String: [CGRect]] = [:]

    static let fullPx: Int = {
        let b = UIScreen.main.bounds
        return min(2600, Int(max(b.width, b.height) * UIScreen.main.scale))
    }()

    init(book: ReadBook, chapter: Int?) {
        self.book = book
        let p = ReadingStore.shared.prog(book.id)
        let def = UserDefaults.standard.string(forKey: "reading.comicDir") ?? "rtl"
        direction = p?.direction ?? def
        // 1.23.198 进度先按章节文件 id 定位（重新分组 / 增删话后下标会变）
        let pc = p?.chapterIndex(in: book)
        let c = max(0, min(chapter ?? pc ?? 0, book.chapters.count - 1))
        self.chapter = c
        if let p, pc == c { startPage = p.page } else { startPage = 0 }
        let (f, rem) = ReadComicFXStore.load(book.id)
        fx = f; fxRemembered = rem
    }

    var isVertical: Bool { direction == "vertical" }
    var isDouble: Bool { direction.hasSuffix("2") }
    var isRTL: Bool { direction.hasPrefix("rtl") }
    var chapterTitle: String { book.chapters.indices.contains(chapter) ? book.chapters[chapter].title : "" }
    var title: String { book.isSeries ? "\(book.title) · \(ReadName.label(chapterTitle, series: book.title))" : book.title }
    var hasPrev: Bool { chapter > 0 }
    /// 1.23.198 「下一卷 / 下一话」不跨分段（单行本读完不自动跳进番外）
    var hasNext: Bool { chapter + 1 < book.chapters.count && book.chapters[chapter + 1].section == book.chapters[chapter].section }
    /// 1.23.193 系列按卷：读完一卷接着下一卷
    var isVolumeUnit: Bool { book.chapters.indices.contains(chapter) && ReadName.isVolume(book.chapters[chapter].title) }
    var nextLabel: String { book.chapters.indices.contains(chapter + 1) ? ReadName.label(book.chapters[chapter + 1].title, series: book.title) : "" }

    /// startPage: nil = 第 0 页，-1 = 最后一页
    func open(_ c: Int, at start: Int?) async {
        guard book.chapters.indices.contains(c) else { return }
        gen += 1
        let g = gen
        loading = true; error = nil
        source = nil; count = 0
        cache.removeAllObjects(); thumbs.removeAllObjects(); processed.removeAllObjects(); panelCache = [:]
        resetTranslation()
        loadingKeys.values.forEach { $0.cancel() }; loadingKeys = [:]
        chapter = c
        let ch = book.chapters[c]
        let sid = ch.sid ?? book.sourceId      // 1.23.214 跨来源合并进来的话
        do {
            let src: ReadPageSource
            switch ch.format {
            case .images:
                let files = try await ReadingFiles.images(sid, ch.file)
                src = ReadFolderPages(sid: sid, files: files)
            case .zip, .rar:
                let url = try await ReadingFiles.local(sid, ch.file)
                // 有的 .cbr 其实是 ZIP，照样能开
                guard ReadZip.isZip(url) else {
                    // 1.23.217 RAR / CBR（RAR4 / RAR5）
                    guard ReadRar.isRar(url) else { throw AppError.message("不是有效的 ZIP / CBZ / RAR 文件") }
                    let r: ReadRar
                    do { r = try await Task.detached { try ReadRar(url: url) }.value }
                    catch let e as ReadRarError { throw AppError.message(e.errorDescription ?? "RAR 打不开") }
                    guard !r.imageEntries.isEmpty else { throw AppError.message("RAR 里没有图片") }
                    src = ReadRarPages(rar: r)
                    break
                }
                let z: ReadZip
                do { z = try await Task.detached { try ReadZip(url: url) }.value }
                catch { ReadingFiles.invalidate(sid, ch.file); throw error }     // 1.23.198 坏缓存删掉，下次重新下载
                src = ReadZipPages(zip: z, entries: z.imageEntries)
            case .pdf:
                let url = try await ReadingFiles.local(sid, ch.file)
                // 1.23.198 PDF 在后台线程打开；打不开就删缓存
                guard let doc = await Task.detached(priority: .userInitiated, operation: { ReadBox(PDFDocument(url: url)) }).value.v else {
                    ReadingFiles.invalidate(sid, ch.file); throw AppError.message("PDF 打不开")
                }
                src = ReadPDFPages(doc: doc)
            case .epub, .txt:
                throw AppError.message("这是电子书格式")
            }
            guard g == gen else { return }
            source = src
            count = src.count
            if count == 0 { throw AppError.message("这一话里没有图片") }
            if let s = start { page = s < 0 ? count - 1 : min(max(0, s), count - 1) } else { page = 0 }
            loading = false
            save()
            prefetch()
            translateAround()
        } catch {
            guard g == gen else { return }
            self.error = error.localizedDescription
            loading = false
        }
    }

    func image(_ i: Int, px: Int) async -> UIImage? {
        let key = "\(gen)-\(i)-\(px)"
        if let img = cache.object(forKey: key as NSString) { return img }
        if let t = loadingKeys[key] { return await t.value }
        guard let src = source else { return nil }
        let g = gen
        let t = Task<UIImage?, Never> { @MainActor in await src.load(i, maxPixel: px) }
        loadingKeys[key] = t
        let img = await t.value
        loadingKeys[key] = nil
        if let img, g == gen {
            let cost = Int(img.size.width * img.scale * img.size.height * img.scale * 4)
            cache.setObject(img, forKey: key as NSString, cost: cost)
        }
        return img
    }

    func thumb(_ i: Int) async -> UIImage? {
        let key = "\(gen)-\(i)" as NSString
        if let img = thumbs.object(forKey: key) { return img }
        guard let src = source else { return nil }
        let img = await src.load(i, maxPixel: 200)
        if let img { thumbs.setObject(img, forKey: key) }
        return img
    }

    func prefetch() {
        guard count > 0 else { return }
        let px = isDouble ? Self.fullPx * 2 / 3 : Self.fullPx
        for i in max(0, page - 2)...min(count - 1, page + 3) where i != page {
            Task { _ = await self.display(i, px: px) }
        }
    }

    func save() {
        guard count > 0 else { return }
        var p = ReadingStore.shared.prog(book.id) ?? ReadProgress()
        p.chapter = chapter; p.page = page; p.pages = count; p.direction = direction
        p.percent = min(1, (Double(chapter) + Double(page + 1) / Double(count)) / Double(max(1, book.chapters.count)))
        ReadingStore.shared.setProgress(book.id, p)
    }

    // MARK: 1.23.186 工具

    func updateFX(_ m: (inout ReadComicFX) -> Void) {
        let old = fx
        var f = fx
        m(&f)
        guard f != old else { return }
        fx = f
        ReadComicFXStore.save(f, book.id)
        fxRemembered = true
        fxChanged(from: old)
    }

    private func fxChanged(from old: ReadComicFX) {
        if old.trSig != fx.trSig { resetTranslation() }
        if fx.translate { translateAround() } else { trStatus = nil }
    }

    func applyFXToAll() {
        ReadComicFXStore.applyAll(fx)
        fxRemembered = false
        notice = "已应用到所有书"
    }

    func resetFX() {
        let old = fx
        fx = ReadComicFXStore.reset(book.id)
        fxRemembered = false
        fxChanged(from: old)
        notice = "已恢复默认设置"
    }

    func viewSig(_ i: Int) -> String { fx.renderSig + (fx.translate && trReady.contains(i) ? "-t" : "") }

    /// 显示用的图：原图 + 翻译贴字 + 裁边 / 增强 / 上色 / 滤镜（后台算，内存缓存）
    func display(_ i: Int, px: Int) async -> UIImage? {
        guard let base = await image(i, px: px) else { return nil }
        let f = fx
        let ov: ReadTrPage? = f.translate ? trMem[i] : nil
        let hasOv = ov?.blocks.contains { !$0.dst.isEmpty } ?? false
        guard f.needsRender || hasOv else { return base }
        let key = "\(gen)-\(i)-\(px)-\(f.renderSig)-\(hasOv ? "t" : "")" as NSString
        if let c = processed.object(forKey: key) { return c }
        let g = gen
        let ck: String? = f.colorize ? "\(book.id)|\(chapter)|\(i)|\(px)|\(f.renderSig)|\(hasOv ? "t" : "")" : nil
        if f.colorize && i == page { colorizeAhead(i, px: px) }
        let out = await Task.detached(priority: .userInitiated) { ReadFX.process(base, fx: f, overlay: hasOv ? ov : nil, colorKey: ck) }.value
        if g == gen {
            processed.setObject(out, forKey: key, cost: Int(out.size.width * out.scale * out.size.height * out.scale * 4))
        }
        return out
    }

    /// 1.23.197 上色开着时后台先上后面 1–2 页（ReadColorize 内部一次只跑一页）
    private var colorAhead: Set<Int> = []
    private func colorizeAhead(_ i: Int, px: Int) {
        guard ReadColorize.available, i + 1 < count else { return }
        for j in (i + 1)...min(count - 1, i + 2) where !colorAhead.contains(j) {
            colorAhead.insert(j)
            Task(priority: .utility) { [weak self] in
                _ = await self?.display(j, px: px)
                self?.colorAhead.remove(j)
            }
        }
    }

    /// 分镜：这一页的格子（0…1，按阅读顺序）
    func panels(_ i: Int, px: Int) async -> [CGRect] {
        let key = "\(gen)-\(i)-\(px)-\(fx.renderSig)-\(fx.panel)-\(isRTL)"
        if let p = panelCache[key] { return p }
        guard let img = await display(i, px: px), let cg = ReadFX.cgOf(img) else { return [] }
        let rtl = isRTL, precise = fx.panel == "precise"
        let r = await Task.detached(priority: .userInitiated) { ReadFX.panels(cg, rtl: rtl, precise: precise) }.value
        panelCache[key] = r
        return r
    }

    private func resetTranslation() {
        trTasks.values.forEach { $0.cancel() }
        trTasks = [:]; trMem = [:]; trReady = []; trStatus = nil
    }

    private func trKey(_ i: Int) -> String { "\(book.id)|\(chapter)|\(i)|\(fx.trSig)" }

    /// 当前页 + 后面一两页（预取）
    func translateAround() {
        guard fx.translate, count > 0 else { return }
        for i in page...min(count - 1, page + (isDouble ? 3 : 1)) { requestTranslate(i) }
    }

    func retranslateCurrent() {
        guard count > 0 else { return }
        let i = page
        try? FileManager.default.removeItem(at: ReadTrCache.file(trKey(i)))
        trTasks[i]?.cancel(); trTasks[i] = nil
        trMem[i] = nil; trReady.remove(i)
        if !fx.translate { updateFX { $0.translate = true } } else { requestTranslate(i) }
    }

    func requestTranslate(_ i: Int) {
        guard fx.translate, i >= 0, i < count, trMem[i] == nil, trTasks[i] == nil else { return }
        let g = gen, key = trKey(i), f = fx
        trTasks[i] = Task { @MainActor in
            defer { if g == self.gen && f.trSig == self.fx.trSig { self.trTasks[i] = nil } }
            if let cached = await ReadTrCache.load(key) {
                self.finishTranslate(i, cached, g, f)
                return
            }
            guard let img = await self.image(i, px: Self.fullPx), let cg = ReadFX.cgOf(img) else { return }
            guard g == self.gen, !Task.isCancelled else { return }
            if i == self.page { self.trStatus = "正在识别文字…" }
            var blocks = await Task.detached(priority: .userInitiated) { ReadOCR.recognize(cg, source: f.trSource) }.value
            guard g == self.gen, !Task.isCancelled else { return }
            if !blocks.isEmpty {
                if i == self.page { self.trStatus = "正在翻译…" }
                let texts = blocks.map(\.src)
                do {
                    let out: [String]
                    if f.trEngine == "ai" {
                        out = try await ReadTrEngine.ai(texts, target: f.trTarget)
                    } else {
                        let src = f.trSource == "auto" ? ReadOCR.guess(texts) : f.trSource
                        if let src, src == f.trTarget || (src.hasPrefix("zh") && f.trTarget.hasPrefix("zh") && src == f.trTarget) {
                            out = texts.map { _ in "" }   // 已经是目标语言，不贴字
                        } else {
                            out = try await self.tr.translate(texts, source: src, target: f.trTarget)
                        }
                    }
                    for k in blocks.indices where k < out.count { blocks[k].dst = out[k] }
                } catch {
                    guard g == self.gen, !Task.isCancelled else { return }
                    if i == self.page { self.trStatus = "翻译失败：" + error.localizedDescription }
                    return
                }
            }
            guard g == self.gen, !Task.isCancelled else { return }
            let pg = ReadTrPage(blocks: blocks)
            ReadTrCache.save(pg, key)
            self.finishTranslate(i, pg, g, f)
        }
    }

    private func finishTranslate(_ i: Int, _ p: ReadTrPage, _ g: Int, _ f: ReadComicFX) {
        guard g == gen, f.trSig == fx.trSig else { return }
        trMem[i] = p
        trReady.insert(i)
        if i == page { trStatus = p.blocks.isEmpty ? "这一页没有识别到文字" : nil }
    }

    func setDirection(_ d: String) {
        direction = d
        UserDefaults.standard.set(d, forKey: "reading.comicDir")
        if isDouble { page = page - page % 2 }
        save()
    }
}

// MARK: - 单页（可缩放）

final class ReadZoomScroll: UIScrollView, UIScrollViewDelegate {
    let iv = UIImageView()
    var onTap: ((CGPoint, CGSize) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = 1; maximumZoomScale = 6
        showsVerticalScrollIndicator = false; showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        backgroundColor = .clear
        iv.contentMode = .scaleAspectFit
        addSubview(iv)
        let dt = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
        dt.numberOfTapsRequired = 2
        addGestureRecognizer(dt)
        let st = UITapGestureRecognizer(target: self, action: #selector(singleTap(_:)))
        st.require(toFail: dt)
        addGestureRecognizer(st)
    }
    required init?(coder: NSCoder) { fatalError() }

    // 1.23.194 缩放回弹偏移修复：以前 zoomScale≤1 时（包括捏合回弹、transform 还没还原）直接改 iv.frame，
    // 视图带着缩放 transform 改 frame 会把位置算歪，缩回来后整页偏到一边。现在只在静止且正好 1 倍时排版；
    // 图片视图 = 图片按比例适配后的大小，用 contentInset 居中，放大后拖动只能在图片范围内。
    private var atRest: Bool { !isZooming && !isZoomBouncing && abs(zoomScale - 1) < 0.001 }
    private func fittedSize() -> CGSize {
        guard let img = iv.image, img.size.width > 0, img.size.height > 0, bounds.width > 1, bounds.height > 1 else { return bounds.size }
        let s = min(bounds.width / img.size.width, bounds.height / img.size.height)
        return CGSize(width: floor(img.size.width * s), height: floor(img.size.height * s))
    }
    private func centerContent() {
        let cs = contentSize
        let ix = max(0, (bounds.width - cs.width) / 2), iy = max(0, (bounds.height - cs.height) / 2)
        let ins = UIEdgeInsets(top: iy, left: ix, bottom: iy, right: ix)
        if contentInset != ins { contentInset = ins }
    }
    private func resetLayout() {
        let f = fittedSize()
        iv.transform = .identity
        iv.frame = CGRect(origin: .zero, size: f)
        contentSize = f
        centerContent()
        contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastSize {
            lastSize = bounds.size
            if atRest { resetLayout() }
            if focus != nil { applyFocus(animated: false) }
        } else if atRest, iv.frame.size != fittedSize() || iv.frame.origin != .zero {
            resetLayout()
        }
    }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { iv }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerContent() }
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        guard scale <= 1.001 else { centerContent(); return }
        // 缩回 1 倍：动画回到正中
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            if self.zoomScale != 1 { self.setZoomScale(1, animated: false) }
            self.resetLayout()
        }
    }
    private func resetZoom(animated: Bool) {
        if animated, zoomScale != 1 { setZoomScale(1, animated: true) }    // 结束时 scrollViewDidEndZooming 排回正中
        else { if zoomScale != 1 { setZoomScale(1, animated: false) }; resetLayout() }
    }
    func setImage(_ i: UIImage?) {
        if iv.image !== i {
            iv.image = i
            resetZoom(animated: false)
            if focus != nil { applyFocus(animated: false) }
        }
    }

    // 1.23.186 分镜：放大到某一格（0…1，相对图片）
    private var focus: CGRect?
    private var lastSize: CGSize = .zero
    func setFocus(_ f: CGRect?) {
        guard f != focus else { return }
        focus = f
        applyFocus(animated: true)
    }
    private func applyFocus(animated: Bool) {
        guard bounds.width > 1, bounds.height > 1 else { return }
        guard let f = focus, let img = iv.image, img.size.width > 0, img.size.height > 0 else {
            resetZoom(animated: animated)
            return
        }
        if atRest { resetLayout() }
        let b = iv.bounds.size
        let sc = min(b.width / img.size.width, b.height / img.size.height)
        let dw = img.size.width * sc, dh = img.size.height * sc
        let ox = (b.width - dw) / 2, oy = (b.height - dh) / 2
        var r = CGRect(x: ox + f.minX * dw, y: oy + f.minY * dh, width: f.width * dw, height: f.height * dh)
        r = r.insetBy(dx: -r.width * 0.03, dy: -r.height * 0.03)
        zoom(to: r, animated: animated)
    }
    @objc private func doubleTap(_ g: UITapGestureRecognizer) {
        if zoomScale > 1.01 { resetZoom(animated: true); return }
        // 以点按位置为中心放大 2.5 倍（点在图片外的黑边上就按最近的图片边缘）
        let ib = iv.bounds
        var p = g.location(in: iv)
        p.x = min(max(p.x, ib.minX), ib.maxX); p.y = min(max(p.y, ib.minY), ib.maxY)
        let w = ib.width / 2.5, h = ib.height / 2.5
        zoom(to: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), animated: true)
    }
    @objc private func singleTap(_ g: UITapGestureRecognizer) {
        let p = g.location(in: self)
        onTap?(CGPoint(x: p.x - contentOffset.x, y: p.y - contentOffset.y), bounds.size)
    }
}

struct ReadZoomImage: UIViewRepresentable {
    let image: UIImage?
    var focus: CGRect? = nil
    var onTap: (CGPoint, CGSize) -> Void
    func makeUIView(context: Context) -> ReadZoomScroll { let v = ReadZoomScroll(frame: .zero); v.onTap = onTap; return v }
    func updateUIView(_ v: ReadZoomScroll, context: Context) { v.onTap = onTap; v.setImage(image); v.setFocus(focus) }
}

struct ReadComicPageView: View {
    let vm: ReadComicVM
    let index: Int
    let gen: Int
    let px: Int
    var sig = ""
    var focus: CGRect? = nil
    var zoom = true
    var onTap: (CGPoint, CGSize) -> Void
    @State private var img: UIImage?
    var body: some View {
        ZStack {
            if zoom {
                ReadZoomImage(image: img, focus: focus, onTap: onTap)
            } else if let img {
                Image(uiImage: img).resizable().scaledToFit()
            }
            if img == nil { ProgressView().tint(.gray) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: "\(gen)-\(index)-\(px)-\(sig)") { if let i = await vm.display(index, px: px) { img = i } }
    }
}

struct ReadComicStripPage: View {
    let vm: ReadComicVM
    let index: Int
    let gen: Int
    let width: CGFloat
    var sig = ""
    @State private var img: UIImage?
    var body: some View {
        Group {
            if let img {
                Image(uiImage: img).resizable().scaledToFit()
                    .frame(width: width, height: width * img.size.height / max(1, img.size.width))
            } else {
                ProgressView().tint(.gray).frame(width: width, height: width * 1.4)
            }
        }
        .task(id: "\(gen)-\(index)-\(sig)") { if let i = await vm.display(index, px: min(ReadComicVM.fullPx, Int(width * UIScreen.main.scale))) { img = i } }
    }
}

struct ReadComicThumb: View {
    let vm: ReadComicVM
    let index: Int
    let gen: Int
    @State private var img: UIImage?
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.12))
            if let img { Image(uiImage: img).resizable().scaledToFill() }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: "\(gen)-\(index)") { img = await vm.thumb(index) }
    }
}

// MARK: - Reader

struct ReadingComicReader: View {
    @StateObject private var vm: ReadComicVM
    @Environment(\.dismiss) private var dismiss
    @AppStorage("reading.comicWhiteBG") private var whiteBG = false
    @AppStorage("reading.keepAwake") private var keepAwake = true
    @State private var chrome = false
    @State private var showTOC = false
    @State private var vPos: Int?
    @State private var slider: Double = 0
    @State private var sliding = false
    @State private var toast: String?
    // 1.23.186
    @State private var showFilter = false
    @State private var showTranslate = false
    @State private var showGesture = false
    @State private var showThumbs = false
    @State private var panelRects: [CGRect] = []
    @State private var panelIdx = 0
    @State private var wantLastPanel = false
    @State private var markTick = 0
    // 1.23.248 墨与纸样式：工具面板可收起；自动巡航
    @State private var showTools = true
    @State private var cruising = false
    @State private var showCruise = false
    @AppStorage("reading.cruiseSec") private var cruiseSec = 8

    init(book: ReadBook, chapter: Int?) {
        _vm = StateObject(wrappedValue: ReadComicVM(book: book, chapter: chapter))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                (whiteBG ? Color.white : Color.black).ignoresSafeArea()
                ReadTranslateHost(broker: vm.tr)
                if vm.loading {
                    ProgressView("正在打开…").tint(.gray).foregroundStyle(.gray)
                } else if let e = vm.error {
                    VStack(spacing: 14) {
                        Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                        Text(e).multilineTextAlignment(.center).padding(.horizontal, 30)
                        Button("返回") { dismiss() }.padding(.horizontal, 22).frame(height: 40).glass(in: Capsule(), interactive: true)
                    }
                    .foregroundStyle(whiteBG ? .black : .white)
                } else {
                    content(geo.size)
                }
                if chrome || vm.error != nil {
                    VStack(spacing: 0) {
                        topBar
                        Spacer()
                        if chrome && !vm.loading && vm.error == nil { bottomPanel }
                    }
                    .transition(.opacity)
                }
                if let st = vm.trStatus, !chrome {
                    VStack {
                        Label(st, systemImage: st.hasPrefix("正在") ? "character.bubble" : "exclamationmark.bubble")
                            .font(.caption).foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .glass(in: Capsule())
                            .padding(.top, 8)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .task(id: st) {
                        guard !st.hasPrefix("正在") else { return }
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        if vm.trStatus == st { vm.trStatus = nil }
                    }
                }
                if let t = toast {
                    Text(t).font(.footnote).padding(.horizontal, 16).padding(.vertical, 10).glass(in: Capsule())
                        .task(id: t) { try? await Task.sleep(nanoseconds: 1_600_000_000); if toast == t { toast = nil } }
                }
            }
        }
        .statusBarHidden(!chrome)
        .persistentSystemOverlays(.hidden)
        .task { await vm.open(vm.chapter, at: vm.startPage) }
        .onChange(of: vm.page) { _, p in
            if !sliding { slider = Double(p) }
            panelRects = []
            vm.save(); vm.prefetch(); vm.translateAround()
        }
        .onChange(of: vm.notice) { _, n in if let n { toast = n; vm.notice = nil } }
        .task(id: "\(vm.gen)-\(vm.page)-\(vm.fx.panel)-\(vm.fx.renderSig)-\(vm.direction)-\(vm.loading)") { await loadPanels() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = keepAwake }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; vm.save(); ReadingStore.shared.touch() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in vm.save(); ReadingStore.shared.flushNow() }   // 1.23.198
        .sheet(isPresented: $showTOC) { toc }
        .sheet(isPresented: $showTranslate) { ReadTranslateSheet(vm: vm) }
        .sheet(isPresented: $showGesture) { ReadGestureSheet(vm: vm) }
        .sheet(isPresented: $showCruise) { cruiseSheet }
        .task(id: cruising) {
            // 1.23.248 自动巡航：每页停 cruiseSec 秒，读到本话结尾接着下一话；到最后一页自动停
            while cruising, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(max(2, cruiseSec)) * 1_000_000_000)
                guard cruising, !Task.isCancelled else { break }
                if vm.page + step >= vm.count && !vm.hasNext { cruising = false; toast = "已经是最后一页"; break }
                if vm.isVertical, vm.page + 1 < vm.count { withAnimation { jump(vm.page + 1) } } else { goNext() }
            }
        }
    }

    private var cruiseSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("每页停留多久，到时间自动翻到下一页；读到本话结尾会接着下一话。").font(.footnote).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach([5, 8, 12, 20], id: \.self) { sec in
                        Button { cruiseSec = sec } label: {
                            Text("\(sec) 秒").font(.subheadline.weight(.semibold).monospacedDigit())
                                .frame(maxWidth: .infinity).frame(height: 40)
                                .background { if cruiseSec == sec { Capsule().fill(.white.opacity(0.24)) } }
                                .contentShape(Capsule())
                                .glass(in: Capsule(), interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Stepper("微调时长：\(cruiseSec) 秒", value: $cruiseSec, in: 2...60)
                Button { showCruise = false; chrome = false; cruising = true } label: {
                    Label("以 \(cruiseSec) 秒开始巡航", systemImage: "play.fill").font(.headline)
                        .frame(maxWidth: .infinity).frame(height: 48).contentShape(Capsule())
                        .glass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
            .padding(16)
            .navigationTitle("自动巡航").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showCruise = false } } }
        }
        .presentationDetents([.fraction(1/3), .large])
        .preferredColorScheme(.dark)
    }

    // MARK: 分镜

    private var panelActive: Bool { vm.fx.panel != "off" && !vm.isVertical && !vm.isDouble && !panelRects.isEmpty }

    private func loadPanels() async {
        guard !vm.loading, vm.error == nil, vm.fx.panel != "off", !vm.isVertical, !vm.isDouble, vm.count > 0 else {
            panelRects = []; panelIdx = 0; wantLastPanel = false
            return
        }
        let p = vm.page
        let r = await vm.panels(p, px: ReadComicVM.fullPx)
        guard p == vm.page, !Task.isCancelled else { return }
        panelIdx = wantLastPanel ? max(0, r.count - 1) : 0
        wantLastPanel = false
        panelRects = r
    }

    private func focus(for i: Int) -> CGRect? {
        guard panelActive, i == vm.page else { return nil }
        return panelRects[min(max(0, panelIdx), panelRects.count - 1)]
    }

    // MARK: content

    @ViewBuilder private func content(_ size: CGSize) -> some View {
        if vm.isVertical {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(0..<vm.count, id: \.self) { i in
                        ReadComicStripPage(vm: vm, index: i, gen: vm.gen, width: size.width, sig: vm.viewSig(i)).id(i)
                    }
                    chapterEnd
                }
                .scrollTargetLayout()
            }
            .scrollPosition(id: $vPos, anchor: .top)
            .scrollIndicators(.hidden)
            .hideTopEdge()
            .ignoresSafeArea()
            .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { chrome.toggle() } }
            .onAppear { vPos = vm.page }
            .onChange(of: vPos) { _, v in if let v, v != vm.page { vm.page = v } }
            .id("v-\(vm.gen)")
        } else if vm.isDouble {
            let spreads = (vm.count + 1) / 2
            TabView(selection: Binding(get: { vm.page / 2 }, set: { vm.page = $0 * 2 })) {
                ForEach(0..<spreads, id: \.self) { s in
                    HStack(spacing: 0) {
                        // 双页：先读的一页在右边（右→左）或左边（左→右）
                        let first = s * 2, second = s * 2 + 1
                        let left = vm.isRTL ? second : first
                        let right = vm.isRTL ? first : second
                        half(left)
                        half(right)
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { loc in tap(loc, size) }
                    .tag(s)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .environment(\.layoutDirection, vm.isRTL ? .rightToLeft : .leftToRight)
            .ignoresSafeArea()
            .id("d-\(vm.gen)-\(vm.direction)")
        } else {
            TabView(selection: $vm.page) {
                ForEach(0..<vm.count, id: \.self) { i in
                    ReadComicPageView(vm: vm, index: i, gen: vm.gen, px: ReadComicVM.fullPx, sig: vm.viewSig(i), focus: focus(for: i)) { loc, s in tap(loc, s) }
                        .environment(\.layoutDirection, .leftToRight)
                        .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .environment(\.layoutDirection, vm.isRTL ? .rightToLeft : .leftToRight)
            .ignoresSafeArea()
            .id("p-\(vm.gen)-\(vm.direction)")
        }
    }

    @ViewBuilder private func half(_ i: Int) -> some View {
        if i < vm.count {
            ReadComicPageView(vm: vm, index: i, gen: vm.gen, px: ReadComicVM.fullPx * 2 / 3, sig: vm.viewSig(i), zoom: false) { _, _ in }
        } else {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private var chapterEnd: some View {
        VStack(spacing: 12) {
            Text(vm.hasNext ? (vm.isVolumeUnit ? "本卷完" : "本话完") : (vm.isVolumeUnit ? "已经是最后一卷" : "已经是最后一话")).font(.footnote).foregroundStyle(.gray)
            if vm.hasNext {
                Button { Task { await vm.open(vm.chapter + 1, at: 0); vPos = 0 } } label: {
                    VStack(spacing: 2) {
                        Text(vm.isVolumeUnit ? "下一卷" : "下一话").font(.headline)
                        Text(vm.nextLabel).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    }
                    .padding(.horizontal, 30).frame(height: 54)
                }
                .buttonStyle(.plain).foregroundStyle(.white)
                .glass(in: Capsule(), interactive: true)
            }
        }
        .padding(.vertical, 40)
    }

    private func tap(_ p: CGPoint, _ s: CGSize) {
        let x = p.x / max(1, s.width)
        if chrome { withAnimation(.easeInOut(duration: 0.2)) { chrome = false; showFilter = false }; return }
        if (x > 0.3 && x < 0.7) || !(vm.fx.tapTurn || panelActive) {
            withAnimation(.easeInOut(duration: 0.2)) { chrome.toggle() }
            return
        }
        let forward = (x >= 0.7) != vm.isRTL
        forward ? goNext() : goPrev()
    }

    private var step: Int { vm.isDouble ? 2 : 1 }

    private func goNext() {
        if panelActive && panelIdx + 1 < panelRects.count { panelIdx += 1; return }
        wantLastPanel = false
        if vm.page + step < vm.count { withAnimation { vm.page += step } }
        else if vm.hasNext { toast = "\(vm.isVolumeUnit ? "下一卷" : "下一话")：\(vm.nextLabel)"; Task { await vm.open(vm.chapter + 1, at: 0) } }
        else { toast = "已经是最后一页" }
    }
    private func goPrev() {
        if panelActive && panelIdx > 0 { panelIdx -= 1; return }
        wantLastPanel = vm.fx.panel != "off"
        if vm.page - step >= 0 { withAnimation { vm.page -= step } }
        else if vm.page > 0 { withAnimation { vm.page = 0 } }
        else if vm.hasPrev { Task { await vm.open(vm.chapter - 1, at: -1) } }
        else { wantLastPanel = false; toast = "已经是第一页" }
    }
    private func jump(_ i: Int) {
        guard vm.count > 0 else { return }
        let t = max(0, min(vm.count - 1, i))
        wantLastPanel = false
        vm.page = vm.isDouble ? t - t % 2 : t
        if vm.isVertical { vPos = vm.page }
    }

    // MARK: chrome

    private var percent: Int {
        guard vm.count > 0 else { return 0 }
        let v = (Double(vm.chapter) + Double(vm.page + 1) / Double(vm.count)) / Double(max(1, vm.book.chapters.count))
        return Int((min(1, v) * 100).rounded())
    }

    private var pageMark: ReadBookmark? {
        _ = markTick
        return ReadingStore.shared.marks(vm.book.id).first { $0.chapter == vm.chapter && $0.page == vm.page }
    }

    private func toggleMark() {
        guard vm.count > 0 else { return }
        if let m = pageMark {
            ReadingStore.shared.removeMark(vm.book.id, m.id)
            toast = "已取消收藏这一页"
        } else {
            let label = (vm.book.isSeries ? vm.chapterTitle + " · " : "") + "第 \(vm.page + 1) 页"
            ReadingStore.shared.addMark(vm.book.id, ReadBookmark(chapter: vm.chapter, fraction: Double(vm.page) / Double(max(1, vm.count)), page: vm.page, label: label))
            toast = "已收藏这一页"
        }
        markTick += 1
    }

    /// 1.23.248 墨与纸：40 的无色透明玻璃圆按钮
    private func circleButton(_ icon: String, on: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium)).foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background { if on { Circle().fill(.white.opacity(0.24)) } }
                .contentShape(Circle())
                .glass(in: Circle(), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(IconA11y443.label(icon))
        .hit44(2)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            circleButton("xmark") { dismiss() }
            // 点标题打开目录
            Button { if vm.book.chapters.count > 1 { showTOC = true } } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text(vm.book.isSeries ? vm.chapterTitle : vm.book.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        if vm.book.chapters.count > 1 { Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)) }
                    }
                    if vm.count > 0 {
                        Text("第 \(vm.page + 1) / \(vm.count) 页 · \(percent)%").font(.system(size: 13).monospacedDigit()).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    }
                }
                .foregroundStyle(.white)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer(minLength: 4)
            // 收起 / 展开下方工具面板
            circleButton("chevron.down") { withAnimation(.snappy) { showTools.toggle() } }
                .accessibilityLabel(showTools ? "收起工具面板" : "展开工具面板")
                .rotationEffect(.degrees(showTools ? 0 : 180))
            circleButton(pageMark != nil ? "heart.fill" : "heart", on: pageMark != nil) { toggleMark() }
                .accessibilityLabel(pageMark != nil ? "取消标记本页" : "标记本页")
                .disabled(vm.count == 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
    }

    @ViewBuilder private var bottomPanel: some View {
        if showFilter {
            ReadFilterBar(vm: vm) { withAnimation(.easeInOut(duration: 0.2)) { showFilter = false } }
                .transition(.move(edge: .bottom).combined(with: .opacity))
        } else {
            VStack(spacing: 10) {
                if showThumbs { thumbStrip }
                pageBar
                if showTools {
                    // 1.23.248 墨与纸：三排胶囊 + 页脚，外面一块无色透明玻璃背板
                    InkReaderTools(vm: vm, cruising: cruising, cruiseSec: cruiseSec,
                                   onFilter: { withAnimation(.easeInOut(duration: 0.2)) { showFilter = true } },
                                   onTranslate: { showTranslate = true },
                                   onGesture: { showGesture = true },
                                   onCruise: { if cruising { cruising = false } else { showCruise = true } })
                        .padding(10)
                        .glass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
            .transition(.opacity)
        }
    }

    private func stepButton(_ back: Bool) -> some View {
        Button { jump(vm.page + (back ? -10 : 10)) } label: {
            HStack(spacing: 2) {
                if back { Image(systemName: "chevron.backward.2") }
                Text("10")
                if !back { Image(systemName: "chevron.forward.2") }
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 10).frame(height: 32)
            .contentShape(Capsule())
            .glass(in: Capsule(), interactive: true)
        }
        .buttonStyle(.plain)
    }

    private var pageBar: some View {
        HStack(spacing: 10) {
            stepButton(true)
            HStack(spacing: 0) {
                Text("\((sliding ? Int(slider) : vm.page) + 1)")
                Text(" / \(vm.count)")
            }
            .foregroundStyle(.white.opacity(0.7))
            .font(.system(size: 12).monospacedDigit())
            .fixedSize()
            if vm.count > 1 {
                Slider(value: $slider, in: 0...Double(vm.count - 1), step: 1, onEditingChanged: { editing in
                    sliding = editing
                    if !editing { jump(Int(slider)) }
                })
                .tint(.white)
                .environment(\.layoutDirection, vm.isRTL && !vm.isVertical ? .rightToLeft : .leftToRight)
                .onAppear { slider = Double(vm.page) }
            } else {
                Spacer()
            }
            stepButton(false)
            Rectangle().fill(.white.opacity(0.25)).frame(width: 1, height: 22)
            Button { withAnimation(.easeInOut(duration: 0.2)) { showThumbs.toggle() } } label: {
                Image(systemName: "list.bullet.rectangle").font(.system(size: 18))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(showThumbs ? Color.white.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showThumbs ? "收起缩略图" : "显示缩略图")
            .hit44(4)
        }
        .padding(.horizontal, 4)
        .frame(height: 40)
        .glass(in: Capsule())
    }

    private var thumbStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    ForEach(0..<vm.count, id: \.self) { i in
                        ReadComicThumb(vm: vm, index: i, gen: vm.gen)
                            .frame(width: 66, height: 96)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(i == vm.page ? Color.white : .white.opacity(0.12), lineWidth: i == vm.page ? 2.5 : 0.8) }
                            .onTapGesture { jump(i) }
                            .accessibilityAddTraits(.isButton)
                            .accessibilityLabel("第\(i + 1)页")
                            .id(i)
                    }
                }
                .padding(.horizontal, 10)
            }
            .scrollIndicators(.hidden)
            .frame(height: 116)
            .environment(\.layoutDirection, vm.isRTL && !vm.isVertical ? .rightToLeft : .leftToRight)
            .glass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .onAppear { proxy.scrollTo(vm.page, anchor: .center) }
            .onChange(of: vm.page) { _, p in withAnimation { proxy.scrollTo(p, anchor: .center) } }
        }
    }

    private var toc: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    Group {
                        ForEach(Array(vm.book.chapters.enumerated()), id: \.element.id) { i, c in
                            Button {
                                showTOC = false
                                Task { await vm.open(i, at: 0); vPos = 0 }
                            } label: {
                                HStack {
                                    Text(c.title).lineLimit(1)
                                    Spacer()
                                    if i == vm.chapter { Image(systemName: "checkmark").foregroundStyle(.tint) }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(i)
                        }
                    }
                    .glassRows()
                }
                .scrollContentBackground(.hidden).hideTopEdge()
                .background { TimeMeshBackground() }
                .onAppear { proxy.scrollTo(vm.chapter, anchor: .center) }
            }
            .navigationTitle("目录（\(vm.book.chapters.count) 话）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showTOC = false } } }
        }
        .presentationDetents([.fraction(1/3), .large])
    }
}
