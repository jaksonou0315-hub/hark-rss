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

    static let fullPx: Int = {
        let b = UIScreen.main.bounds
        return min(2600, Int(max(b.width, b.height) * UIScreen.main.scale))
    }()

    init(book: ReadBook, chapter: Int?) {
        self.book = book
        let p = ReadingStore.shared.prog(book.id)
        let def = UserDefaults.standard.string(forKey: "reading.comicDir") ?? "rtl"
        direction = p?.direction ?? def
        let c = max(0, min(chapter ?? p?.chapter ?? 0, book.chapters.count - 1))
        self.chapter = c
        if let p, p.chapter == c { startPage = p.page } else { startPage = 0 }
    }

    var isVertical: Bool { direction == "vertical" }
    var isDouble: Bool { direction.hasSuffix("2") }
    var isRTL: Bool { direction.hasPrefix("rtl") }
    var chapterTitle: String { book.chapters.indices.contains(chapter) ? book.chapters[chapter].title : "" }
    var title: String { book.isSeries ? "\(book.title) · \(chapterTitle)" : book.title }
    var hasPrev: Bool { chapter > 0 }
    var hasNext: Bool { chapter + 1 < book.chapters.count }

    /// startPage: nil = 第 0 页，-1 = 最后一页
    func open(_ c: Int, at start: Int?) async {
        guard book.chapters.indices.contains(c) else { return }
        gen += 1
        let g = gen
        loading = true; error = nil
        source = nil; count = 0
        cache.removeAllObjects(); thumbs.removeAllObjects()
        loadingKeys.values.forEach { $0.cancel() }; loadingKeys = [:]
        chapter = c
        let ch = book.chapters[c]
        do {
            let src: ReadPageSource
            switch ch.format {
            case .images:
                let files = try await ReadingFiles.images(book.sourceId, ch.file)
                src = ReadFolderPages(sid: book.sourceId, files: files)
            case .zip, .rar:
                let url = try await ReadingFiles.local(book.sourceId, ch.file)
                // 有的 .cbr 其实是 ZIP，照样能开
                guard ReadZip.isZip(url) else {
                    throw AppError.message(ch.format == .rar ? "暂不支持 RAR（CBR）格式。可以把它转成 CBZ / ZIP 后再添加。" : "不是有效的 ZIP / CBZ 文件")
                }
                let z = try await Task.detached { try ReadZip(url: url) }.value
                src = ReadZipPages(zip: z, entries: z.imageEntries)
            case .pdf:
                let url = try await ReadingFiles.local(book.sourceId, ch.file)
                guard let doc = PDFDocument(url: url) else { throw AppError.message("PDF 打不开") }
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
            Task { _ = await self.image(i, px: px) }
        }
    }

    func save() {
        guard count > 0 else { return }
        var p = ReadingStore.shared.prog(book.id) ?? ReadProgress()
        p.chapter = chapter; p.page = page; p.pages = count; p.direction = direction
        p.percent = min(1, (Double(chapter) + Double(page + 1) / Double(count)) / Double(max(1, book.chapters.count)))
        ReadingStore.shared.setProgress(book.id, p)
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
        minimumZoomScale = 1; maximumZoomScale = 4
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

    override func layoutSubviews() {
        super.layoutSubviews()
        if zoomScale <= 1.001 { iv.frame = bounds; contentSize = bounds.size }
    }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { iv }
    func setImage(_ i: UIImage?) {
        if iv.image !== i { iv.image = i; if zoomScale != 1 { setZoomScale(1, animated: false) } }
    }
    @objc private func doubleTap(_ g: UITapGestureRecognizer) {
        if zoomScale > 1.01 { setZoomScale(1, animated: true); return }
        let p = g.location(in: iv)
        let w = bounds.width / 2.5, h = bounds.height / 2.5
        zoom(to: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), animated: true)
    }
    @objc private func singleTap(_ g: UITapGestureRecognizer) {
        let p = g.location(in: self)
        onTap?(CGPoint(x: p.x - contentOffset.x, y: p.y - contentOffset.y), bounds.size)
    }
}

struct ReadZoomImage: UIViewRepresentable {
    let image: UIImage?
    var onTap: (CGPoint, CGSize) -> Void
    func makeUIView(context: Context) -> ReadZoomScroll { let v = ReadZoomScroll(frame: .zero); v.onTap = onTap; return v }
    func updateUIView(_ v: ReadZoomScroll, context: Context) { v.onTap = onTap; v.setImage(image) }
}

struct ReadComicPageView: View {
    let vm: ReadComicVM
    let index: Int
    let gen: Int
    let px: Int
    var zoom = true
    var onTap: (CGPoint, CGSize) -> Void
    @State private var img: UIImage?
    var body: some View {
        ZStack {
            if zoom {
                ReadZoomImage(image: img, onTap: onTap)
            } else if let img {
                Image(uiImage: img).resizable().scaledToFit()
            }
            if img == nil { ProgressView().tint(.gray) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: "\(gen)-\(index)-\(px)") { img = await vm.image(index, px: px) }
    }
}

struct ReadComicStripPage: View {
    let vm: ReadComicVM
    let index: Int
    let gen: Int
    let width: CGFloat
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
        .task(id: "\(gen)-\(index)") { img = await vm.image(index, px: min(ReadComicVM.fullPx, Int(width * UIScreen.main.scale))) }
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

    init(book: ReadBook, chapter: Int?) {
        _vm = StateObject(wrappedValue: ReadComicVM(book: book, chapter: chapter))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                (whiteBG ? Color.white : Color.black).ignoresSafeArea()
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
            vm.save(); vm.prefetch()
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = keepAwake }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; vm.save(); ReadingStore.shared.touch() }
        .sheet(isPresented: $showTOC) { toc }
    }

    // MARK: content

    @ViewBuilder private func content(_ size: CGSize) -> some View {
        if vm.isVertical {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(0..<vm.count, id: \.self) { i in
                        ReadComicStripPage(vm: vm, index: i, gen: vm.gen, width: size.width).id(i)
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
                    ReadComicPageView(vm: vm, index: i, gen: vm.gen, px: ReadComicVM.fullPx) { loc, s in tap(loc, s) }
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
            ReadComicPageView(vm: vm, index: i, gen: vm.gen, px: ReadComicVM.fullPx * 2 / 3, zoom: false) { _, _ in }
        } else {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private var chapterEnd: some View {
        VStack(spacing: 12) {
            Text(vm.hasNext ? "本话完" : "已经是最后一话").font(.footnote).foregroundStyle(.gray)
            if vm.hasNext {
                Button { Task { await vm.open(vm.chapter + 1, at: 0); vPos = 0 } } label: {
                    Text("下一话").font(.headline).padding(.horizontal, 30).frame(height: 44)
                }
                .buttonStyle(.plain).foregroundStyle(.white)
                .glass(in: Capsule(), interactive: true)
            }
        }
        .padding(.vertical, 40)
    }

    private func tap(_ p: CGPoint, _ s: CGSize) {
        let x = p.x / max(1, s.width)
        if chrome || (x > 0.3 && x < 0.7) { withAnimation(.easeInOut(duration: 0.2)) { chrome.toggle() }; return }
        let forward = (x >= 0.7) != vm.isRTL
        forward ? goNext() : goPrev()
    }

    private var step: Int { vm.isDouble ? 2 : 1 }

    private func goNext() {
        if vm.page + step < vm.count { withAnimation { vm.page += step } }
        else if vm.hasNext { Task { await vm.open(vm.chapter + 1, at: 0) } }
        else { toast = "已经是最后一页" }
    }
    private func goPrev() {
        if vm.page - step >= 0 { withAnimation { vm.page -= step } }
        else if vm.page > 0 { withAnimation { vm.page = 0 } }
        else if vm.hasPrev { Task { await vm.open(vm.chapter - 1, at: -1) } }
        else { toast = "已经是第一页" }
    }
    private func jump(_ i: Int) {
        let t = max(0, min(vm.count - 1, i))
        vm.page = vm.isDouble ? t - t % 2 : t
        if vm.isVertical { vPos = vm.page }
    }

    // MARK: chrome

    private var topBar: some View {
        HStack(spacing: 6) {
            Button { dismiss() } label: { Image(systemName: "chevron.left").font(.title3.weight(.semibold)).frame(width: 44, height: 44) }
            Spacer(minLength: 4)
            Text(vm.title).font(.headline).lineLimit(1)
            Spacer(minLength: 4)
            Button { showTOC = true } label: { Image(systemName: "list.bullet").font(.title3).frame(width: 44, height: 44) }
                .disabled(vm.book.chapters.count < 2 && vm.count == 0)
            LockedMenu {
                Section("背景") {
                    Button { whiteBG = false } label: { Label("黑色", systemImage: whiteBG ? "circle" : "checkmark.circle.fill") }
                    Button { whiteBG = true } label: { Label("白色", systemImage: whiteBG ? "checkmark.circle.fill" : "circle") }
                }
                Section {
                    Toggle("阅读时屏幕常亮", isOn: $keepAwake)
                }
            } label: {
                Image(systemName: "gearshape").font(.title3).frame(width: 44, height: 44)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .glass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .onChange(of: keepAwake) { _, v in UIApplication.shared.isIdleTimerDisabled = v }
    }

    private var bottomPanel: some View {
        VStack(spacing: 14) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) {
                        ForEach(0..<vm.count, id: \.self) { i in
                            ReadComicThumb(vm: vm, index: i, gen: vm.gen)
                                .frame(width: 54, height: 76)
                                .overlay { if i == vm.page { RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(.white, lineWidth: 2) } }
                                .onTapGesture { jump(i) }
                                .id(i)
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .scrollIndicators(.hidden)
                .frame(height: 80)
                .environment(\.layoutDirection, vm.isRTL && !vm.isVertical ? .rightToLeft : .leftToRight)
                .onAppear { proxy.scrollTo(vm.page, anchor: .center) }
                .onChange(of: vm.page) { _, p in withAnimation { proxy.scrollTo(p, anchor: .center) } }
            }
            Text("\((sliding ? Int(slider) : vm.page) + 1) / \(vm.count)")
                .font(.headline.monospacedDigit())
                .padding(.horizontal, 16).frame(height: 32)
                .glass(in: Capsule())
            if vm.count > 1 {
                Slider(value: $slider, in: 0...Double(vm.count - 1), step: 1, onEditingChanged: { editing in
                    sliding = editing
                    if !editing { jump(Int(slider)) }
                })
                .tint(.white)
                .environment(\.layoutDirection, vm.isRTL && !vm.isVertical ? .rightToLeft : .leftToRight)
                .onAppear { slider = Double(vm.page) }
            }
            HStack(spacing: 8) {
                modeButton("右→左", on: vm.isRTL && !vm.isVertical) { vm.setDirection(vm.isDouble ? "rtl2" : "rtl") }
                modeButton("左→右", on: !vm.isRTL && !vm.isVertical) { vm.setDirection(vm.isDouble ? "ltr2" : "ltr") }
                modeButton("竖向滚动", on: vm.isVertical) { vm.setDirection("vertical") }
                modeButton("双页", on: vm.isDouble) {
                    if vm.isDouble { vm.setDirection(vm.isRTL ? "rtl" : "ltr") }
                    else { vm.setDirection(vm.isVertical || vm.isRTL ? "rtl2" : "ltr2") }
                }
            }
            HStack(spacing: 12) {
                chapterButton("上一话", enabled: vm.hasPrev) { Task { await vm.open(vm.chapter - 1, at: 0); vPos = 0 } }
                chapterButton("下一话", enabled: vm.hasNext) { Task { await vm.open(vm.chapter + 1, at: 0); vPos = 0 } }
            }
        }
        .foregroundStyle(.white)
        .padding(16)
        .glass(in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private func modeButton(_ t: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).font(.subheadline.weight(on ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).frame(height: 38)
                .background { if on { Capsule().fill(.white.opacity(0.3)) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glass(in: Capsule(), interactive: true)
    }

    private func chapterButton(_ t: String, enabled: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).font(.headline).frame(maxWidth: .infinity).frame(height: 46).contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glass(in: Capsule(), interactive: true)
        .opacity(enabled ? 1 : 0.4)
        .disabled(!enabled)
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
        .presentationDetents([.medium, .large])
    }
}
