import SwiftUI

// 1.23.444 电子书主页真机不对修复：
// 根因：1.23.413 的奶油书架改在 ReadingHomeView 上，但那个页面全工程没有任何入口打开它；
// 真入口是媒体库右上角电子书 → YUEEbookChannel → YUELibraryView → iPhone 走本页 YUEPhoneHome，
// 一直是旧的深色「閱」封面背景页，所以 441 真机还是旧样子。
// 1.23.457 真机图修正：卡整体缩小（继续阅读封面104→84、目标/本周等宽、层板封面92→72），
// 目标卡「再读 N 分钟」不再截断、本周星期标签对齐基线，层板封面底部书名叠层去掉（与封面自带书名/作者重叠）。
// 1.23.458 书摆放按定版图：不再横滑一排封面+层板下书名；我的书架=4 本封面朝外+5 本书脊朝外+右侧 1 本斜靠，
// 最近上架=3 本封面朝外+4 本书脊朝外+右侧 1 本封面朝外，全部底边齐平立在木层板上、层板下无书名，
// 超出陈列本数的书进「管理 / 查看全部」看全。
// 1.23.474 电子书主页再按设计图（用户发图指还是没改好，先阅读目标同图）：
// 阅读目标照图——靶心玻璃圆+阅读目标/今日·M月d日、大环（% 与今日/目标分钟在环内）+
// 右侧「再读 N 分钟/即可完成今日目标」+左下火焰连续阅读胶囊，本周同高（星期在柱上、
// 柱高按真实分钟、底部趋势共 N 小时 N 分）；整页按图比例但保持缩小档（卡高/封面/字号
// 均小于设计图绝对尺寸，393 屏不超屏），真实数据不写假分钟/假连续天数。
// 1.23.475 书架精修（用户裁图指书本排列/最右边摆件/实木书架）：封面组间距宽、书脊紧贴且
// 粗细按真实书厚不一（总宽守预算），我的书架右侧黄铜书挡+斜靠书+盆栽半出画，最近上架右侧
// 干枝玻璃瓶，层板改厚实木（顶面受光+木纹木节+墙面柔影），封面/书脊加页边与书脊带细节。
// 1.23.476 书架大小按图（用户指主页下面我的书架/最近上架部分大小按设计图来）：475 为给摆件
// 让位把封面收到 50×75，比图里小一档；本版按图实测比例放大回封面 55×82.5（约屏宽 14%）、
// 书脊同高，区头标题/副题/右侧入口同步放大一档，整排仍 361 基准等比缩放不超屏（靠收窄
// 封面组间距与书脊总预算腾位置，摆件/层板/排列不变）。
// 1.23.477 书架区头文字贴墙（用户指「我的书架」这些文字就像贴在墙壁上一样，要阴影效果）：
// 我的书架/最近上架区头（标题+副题+右侧管理/查看全部）不加卡片/玻璃，直接压在奶油墙面上，
// 墨色略透墙、字距微开，叠上沿奶油高光+右下暖棕柔影的双层阴影，像印/贴在墙上；
// 继续阅读区头不变（它下面是玻璃卡），大小/排列/层板/摆件/路由全不动。
// 1.23.478 阅读目标整卡按用户裁图：左卡厚液态玻璃（右上大弧气泡折射边+顶部高光+
// 右下暖橙反光，装饰层全在内容之下、真 Glass.clear），右本周薄玻璃；整行按图实测比例
// 左约 66% / 右约 32% / 间距约 2.5%，同高 150（393 屏内容宽 361：左 236、右 116），
// 靶心圆、标题日期、环 78、再读文案、左下连续胶囊与本周星期柱/总时长一并按图排，真实数据。
// 1.23.479 取消问候语与右上加号（用户指）：头部只留日期一行，问候大字/副句/加号菜单全删，
// 省下约 60pt 给下面区块；导入/Wi-Fi/自动补全在我的书架管理页加号菜单里照旧，空书库时空卡内给导入按钮。
// 1.23.480 日期行也取消 + 一页全显示不用滑（用户指设计图一页全显、做出来的要滑）：
// 头部整删，继续阅读直接顶上；去掉 ScrollView，GeometryReader 按安全区内可用高度排版，
// 四块（继续阅读/阅读目标+本周/我的书架/最近上架）+区头自然高约 663（393 基线，481 层板变薄后），
// 多余高度由区块间弹性间距吸收（单段封顶 48），可用高不足 700 时整页等比缩放（锚点顶部、
// frame 同步）兜住小屏与 Dynamic Type，绝不把最近上架挤出屏。比例向设计图靠：继续阅读
// 封面约屏宽 23.5%（393→92×138、440→103×155）为全页最高块，目标/本周同高 150 左66/右32
// （478 厚/薄玻璃保留），书架封面 53×80、整排与摆件完整在屏内（盆栽/干枝瓶不再半出画），
// 区头 17/副题 12。本周星期标签固定行高同基线、柱轨道底边齐平、零分钟留轨道。
// 卡片白色填充再降（继续阅读 0.38→0.16、目标/本周玻璃层填充约减半），奶油底透入，
// 真 Glass.clear 不变。真实数据/路由/导入入口/原有顶底菜单全不动，不加设计图问候/头像/铃铛/底部菜单。
// 1.23.481 书架层板换用户胡桃木 PBR 纹理（不要太厚、看得清纹理）：层板总高 13→10.5
// （顶面 2.5 提亮 + 正面 8，393 基线；440 真机约 11.9），正面+顶面整张用纹理条图
// （walnut_shelf.b64.txt，1200×88，横向山纹，scaledToFill 裁切不拉糊），不再代码画假
// 木纹/木节；底边深线+墙面挡光影保留，解码失败回退原渐变层板。书 bottom padding
// 13→10.5、plank 总高 98→95.5，两层共省 5（393）进弹性间距，一页全显示不变。
// 1.23.482 按新设计图区头改名 + 我的收藏真功能（用户指）：我的书架右侧「管理」改「更多」
// （仍进原书架管理页，多选/筛选/排序/导入不丢）；第二层「最近上架」改「我的收藏」、
// 「查看全部」改「更多」，数据换成真收藏的书（YUEBook.isFavorite/favoritedAt，详情页心形+
// 层板长按收藏/取消，library.json/drive.json 持久化，旧数据 decodeIfPresent 兼容）；
// 无收藏时层板保留、板上空文案，高度不变一页预算不破；更多进收藏页（.favorites），
// 原 .recent 路由已删无残留。继续阅读「全部」不动。
// 1.23.489 书架按用户图尺寸/阴影 + 电子书主页 6 处真机问题一起改（攒批不出包）：
// 量图（1125px≈440pt，2.557px/pt）：我的书架字≈17.6pt、第二层标题≈13.7、副题≈11、
// 右侧入口≈11.7、封面≈55×96、书脊≈15 宽。落码（361 基准 u，440 时 u≈1.13）：
// 我的书架 18 / 我的收藏 14 两层分开、副题 11、更多 12；封面 48.7×85u（440=55×96，
// 封面图 scaledToFill 裁切不拉伸）、书脊总预算 56/50u 同高 85u，层板总高仍 95.5u
// 一页预算不变；斜靠书框收窄+盆栽缩小不再重叠。阴影按图：光从右上，书左下柔影+
// 接触影、层板下墙面挡光影带加深加长，胡桃木纹理放大裁切+对比增强看得清、板厚不变。
// 6 处：三卡白填充再降奶油透入、气泡弧描边保留看得见、橙反光收局部；弹性间距
// 上限 48→26 不摊大空档，空收藏层高 95.5→72u；继续阅读过滤 Cover 等占位章节名与
// 晋江VIP/完结/收藏数垃圾简介（无干净简介不显示那行）；本周柱按固定刻度
// max(60,每日目标) 分钟满格，不再按最高一天归一化。文案我的书架/我的收藏→更多保留，
// 不加图里底部菜单。
// 1.23.535 运用用户代码包（阅读首页 HTML）排版改首页 + 代码包奶油背景图换电子书背景：
// 继续阅读卡按包（左右边距20、卡圆角22内边距16、封面88×118、正在读纯文字12、书名18、
// 作者13、引文12、已读/还剩在橙进度条上方、右下深色圆播放钮44）；阅读目标/本周按包
// （间距12、本周宽124、环60、连续胶囊移右上、目标字13/日期11、本周柱34高星期在柱下）；
// 书架书本保持531尺寸（440约66×115，与包76×114协调不超屏）、胡桃木层板保留，
// 我的收藏右下摆件换代码包香薰花瓶图（高约112、不遮书）。既定规则不带回：无问候/日期/加号、
// 更多/我的收藏文案、一页不滚动、影视款底栏、真实数据、Glass.clear。背景图见 EbookCreamBackground。
// 1.23.537 电子书首页比例对齐代码包预览（真机反馈不一样）：根源是 body 把 VStack 帧高
// 强制=g.height/scale 且继续卡/目标卡内有无上限 Spacer，余量全被卡内 Spacer 吸收把卡撑高
// （真机继续卡约屏高27% vs 预览17%），书架被顶出屏。改：各块定高（继续卡150/目标行120/
// 层板95.5u），卡内 Spacer 去掉/封顶，弹性间距只在区块间（上限30），整页按自然高
// (440约669/393约644) 与可用高算缩放。书本回489尺寸48.7×85u(440=55×96)，播放钮44→38，
// 花瓶78u。无问候/更多/我的收藏/真实数据/玻璃/新背景/底栏不变。
// 1.23.538 底部书架（我的收藏层）移到底部菜单栏上方完整显示（用户指）：整页以底栏顶
// （safeAreaInset 菜单占高约70，GeometryReader 可用高已扣除）为下限底锚定，收藏区头+
// 书本+层板完整落在菜单上方，层板底距菜单顶10pt不被遮挡；余量优先进三段区块间距
// （等分、单段封顶60，超出进顶部留白），矮屏等比缩放锚定底部保收藏层完整。一页不滚动。
// 本版把定版图（奶油暖底、继续阅读大玻璃卡、阅读目标+本周、我的书架/我的收藏木质层板）
// 落到真入口本页，数据走阅自己的真实进度与阅读分钟（不写假分钟）；无搜索标识、不加图中底部菜单，
// 点书进详情（zoom 照旧），继续阅读直达阅读器。

struct YUEPhoneHome: View {
    @EnvironmentObject var library: YUELibrary
    @EnvironmentObject var stats: YUEReadingStats
    var onRead: (YUEBook) -> Void

    @State private var importing = false
    @State private var showWiFi = false
    @State private var editingGoal = false

    private static let ink = Color(red: 0.23, green: 0.16, blue: 0.11)
    private static let sub = Color(red: 0.45, green: 0.36, blue: 0.28)
    private static let amber = ReadingHomeView.amber

    var body: some View {
        // 480 一页全显示不用滑：GeometryReader 拿到安全区内可用高度（原有顶/底菜单
        // 若占位也已扣除），四块自然高约 663（393 基线，481 层板 13→10.5 后），余量进弹性间距；
        // 可用高 < 700（小屏/Dynamic Type 放大）整页等比缩小锚定顶部，最近上架不出屏。
        GeometryReader { g in
            let contentW = min(g.size.width, 640)
            // 538 自然高按定高块实算：顶6+继续(29+6+150)+目标120+书架层(46+95.5u)
            // +收藏层(46+95.5u，空收藏72u)+间距3×14+底10（层板底距底栏顶10）
            let plankH538 = 106 * (contentW - 8) / 361 // 577修正 代码包最终覆盖书114×zoom.96≈109+层板23-重叠6≈127(440)=106u
            let favPlankH538 = (library.favoriteBooks.isEmpty ? 86 : 106) * (contentW - 8) / 361
            let natural538 = 6 + 103 + 182 + 14 + 120 + 14 + (34 + plankH538) + 14 + (30 + favPlankH538) + 10 // 577修正 问候103(含隐藏日期占位)+继续182
            let scale = min(1, g.size.height / natural538)
            VStack(alignment: .leading, spacing: 0) {
                if library.books.isEmpty {
                    Spacer(minLength: 0)
                    emptyCard
                    Spacer(minLength: 0)
                } else {
                    greeting577
                    continueSection(width: contentW)
                    sectionGap
                    goalRow
                    sectionGap
                    shelfSection
                    sectionGap
                    favoritesSection
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 10) // 538 收藏层板底距底栏顶10，整层完整在菜单上方
            // 538 帧高填满可用高（底栏 safeAreaInset 已扣除）并底锚定：余量进区块间距，
            // 间距封顶后仍有余量进顶部留白；矮屏 scale<1 等比收，收藏层始终贴底完整
            .frame(width: contentW, height: g.size.height / scale, alignment: .bottom)
            .scaleEffect(scale, anchor: .bottom)
            .frame(width: g.size.width, height: g.size.height, alignment: .bottom)
        }
        .background { EbookCreamBackground() }
        .foregroundStyle(Self.ink)
        // 480 一页版式封顶语义字号放大（固定字号本就不随 Dynamic Type 变），
        // 配合上面的等比缩放，放大字号也不会把最近上架挤出屏
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .toolbar(.hidden, for: .navigationBar)
        .environment(\.colorScheme, .light)
        .modifier(YUEImportHandling(importing: $importing, showWiFi: $showWiFi))
        .sheet(isPresented: $editingGoal) { YUEGoalSettings().presentationDetents([.height(250), .large]) }   // 605 内容约245(含导航栏)初始档贴合不空, 可上拉
        .onAppear { library.objectWillChange.send() }   // 519 返回书架立即按最新 lastRead 刷新继续收听
    }

    /// 577 代码包问候头：日期13/标题28/副题14，px20 pt8 pb20（动态时段+真实日期）
    private var greeting577: some View {
        let now = Date()
        let hour = Calendar.current.component(.hour, from: now)
        let hello = hour < 12 ? "上午好" : (hour < 18 ? "下午好" : "晚上好")
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "M月d日 EEEE"
        return VStack(alignment: .leading, spacing: 0) {
            // 577修正 代码包最终覆盖 #currentDate{visibility:hidden}：日期不显示、占位保留
            Text(f.string(from: now)).font(.system(size: 13)).opacity(0).padding(.bottom, 4).accessibilityHidden(true)
            Text("\(hello)，阅读者").font(.system(size: 28, weight: .semibold)).foregroundStyle(Self.ink)
            Text("今天也留一点时间给自己。").font(.system(size: 14)).foregroundStyle(Self.sub).padding(.top, 4)
        }
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 20)
    }

    /// 480 区块间弹性间距：吸收一页多余高度，不把内容顶出屏
    private var sectionGap: some View {
        // 538 余量优先进三段区块间距等分（卡内不吸收），单段封顶60防过空，
        // 超出部分由整页底锚定留在顶部；收藏层始终贴底栏上方
        Spacer(minLength: 10).frame(maxHeight: 60)
    }

    private var emptyCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "books.vertical").font(.system(size: 46)).foregroundStyle(Self.amber)
            Text("还没有电子书").font(.headline)
            Text("从「文件」导入，或到「文件源」里长按放电子书的文件夹，选「添加到阅读库」→「电子书」。支持 EPUB、PDF 和 TXT。")
                .font(.footnote)
                .foregroundStyle(Self.sub)
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button { importing = true } label: {
                    Label("从「文件」导入", systemImage: "folder")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 14).padding(.vertical, 9)
                }
                .glass(in: Capsule(), interactive: true)
                Button { showWiFi = true } label: {
                    Label("Wi‑Fi 传书", systemImage: "wifi")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 14).padding(.vertical, 9)
                }
                .glass(in: Capsule(), interactive: true)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background { RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.white.opacity(0.38)) }
        .glass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 16)
    }

    // MARK: 区头

    private func sectionHeader(_ title: String, sub: String? = nil, trailing: String,
                               route: YUEShelfRoute = .shelf, big: Bool = false,
                               titleSize489: CGFloat = 17, horizontal535: CGFloat = 16) -> some View {
        NavigationLink(value: route) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .top, spacing: 3) {
                        Text(title)
                            .font(.system(size: big ? titleSize489 : 17, weight: .semibold, design: .serif))
                            .tracking(big ? 0.4 : 0)
                            .foregroundStyle(Self.ink.opacity(big ? 0.94 : 1))
                        Circle().fill(Self.amber).frame(width: 5, height: 5).padding(.top, 3)
                    }
                    if let sub {
                        Text(sub)
                            .font(.system(size: big ? (titleSize489 > 11 ? 8 : 7) : 12)) // 577 代码副题8/7
                            .tracking(big ? 0.6 : 0)
                            .foregroundStyle(Self.sub.opacity(big ? 0.92 : 1))
                    }
                }
                Spacer()
                Text(trailing)
                    .font(.system(size: big ? (titleSize489 > 11 ? 9 : 8) : 13)) // 577 代码管理9/查看全部8
                    .tracking(big ? 0.4 : 0)
                    .foregroundStyle(Self.sub.opacity(big ? 0.92 : 1))
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(Self.sub.opacity(big ? 0.92 : 1))
            }
            // 477 贴墙阴影（只书架/最近上架 big 区头）：无卡片无玻璃，文字直接压墙面，
            // 上沿奶油高光 + 右下暖棕柔影，像墨字印/贴在墙壁上；继续阅读区头不加。
            .modifier(YUEWallText477(enabled: big))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, horizontal535)
        .accessibilityLabel("\(title)，\(trailing)")
    }

    // MARK: 继续阅读大玻璃卡

    @ViewBuilder private func continueSection(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) { // 577 代码 mb-3
            sectionHeader("继续阅读", trailing: "全部", horizontal535: 20)
            if let b = library.currentlyReading {
                Button { onRead(b) } label: { continueCard(b, started: true, width: width) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("继续阅读 \(b.title)")
            } else if let b = library.books.max(by: { $0.addedAt < $1.addedAt }) {
                NavigationLink(value: YUEZoom.route(b, "yhome")) { continueCard(b, started: false, width: width) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("最近上架 \(b.title)，还未开始")
            }
        }
    }

    private func continueCard(_ b: YUEBook, started: Bool, width: CGFloat) -> some View {
        let pct = min(1, max(0, library.percent(of: b)))
        let loc = Self.cleanLoc489(library.locationTitle(of: b))
        // 480 封面约屏宽 23.5%（设计图 24.7%）：393→92×138，440→103×155，iPad 封顶 106
        let coverW = min(88, max(72, width * 0.20)) // 535 代码包封面 88×118（440）
        return HStack(alignment: .top, spacing: 16) {
            cover(b, width: coverW)
                .bookZoomSource(YUEZoom.src(b.id, "yhome"), corner: 8)
            VStack(alignment: .leading, spacing: 6) {
                Text(started ? (loc.isEmpty ? "正在读" : "正在读 · \(loc)") : "最近上架 · 还未开始")
                    .font(.system(size: 12))
                    .foregroundStyle(Self.sub)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(b.title)
                    .font(.system(size: 18, weight: .semibold, design: .serif))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                let byline = [b.author, b.publisher ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                if !byline.isEmpty {
                    Text(byline).font(.system(size: 13)).foregroundStyle(Self.sub)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                if let s = Self.cleanSummary489(b.summary) {
                    Text("“\(s)”").font(.system(size: 12, design: .serif)).foregroundStyle(Self.sub)
                        .lineLimit(2).minimumScaleFactor(0.85)
                }
                Spacer(minLength: 4)
                HStack {
                    Text("已读 \(Int((pct * 100).rounded()))%")
                    Spacer()
                    Text(pct >= 0.999 ? "已读完" : "还剩 \(Self.leftText474(library.minutesLeft(of: b)))")
                }
                .font(.system(size: 11))
                .foregroundStyle(Self.sub)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.trailing, 56) // 577 播放钮44+间距
                Capsule().fill(Color.black.opacity(0.10)).frame(height: 6)
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Capsule().fill(LinearGradient(colors: ([Color(red: 0.98, green: 0.60, blue: 0.20), Color(red: 0.96, green: 0.72, blue: 0.28)] as [Color]), startPoint: .leading, endPoint: .trailing)).frame(width: max(6, g.size.width * pct))
                        }
                    }
                    .padding(.trailing, 56) // 577 播放钮44+间距
            }
        }
        .padding(16)
        .frame(height: 150) // 537 定高150≈预览屏高17%(852)，不再被 Spacer 撑高
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "play.fill").font(.system(size: 15))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44) // 577 代码 w-11 h-11
                .background(Circle().fill(Color(red: 0.16, green: 0.14, blue: 0.13).opacity(0.95)))
                .shadow(color: .black.opacity(0.25), radius: 8, x: 0, y: 4)
                .padding(16)
                .allowsHitTesting(false)
        }
        .background { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white.opacity(0.07)) }
        .glass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 20)
        .contentShape(Rectangle())
    }

    /// 2:3 封面 + 书脊侧阴影 + 页边高光
    private func cover(_ b: YUEBook, width: CGFloat) -> some View {
        YUECover(book: b)
            .frame(width: width, height: width * 118 / 88)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .leading) { Rectangle().fill(.black.opacity(0.18)).frame(width: 5) }
            .overlay(alignment: .trailing) { Rectangle().fill(.white.opacity(0.35)).frame(width: 1.5) }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 10, x: 0, y: 6)
    }

    /// 设计图口径「还剩 5 小时 12 分」（真实剩余分钟换算，不足 1 小时只显分钟）
    private static func leftText474(_ m: Int) -> String {
        m >= 60 ? "\(m / 60) 小时 \(m % 60) 分" : "\(m) 分钟"
    }

    /// 489 占位章节名过滤：Cover/封面/扉页等不显示，只写「正在读」
    private static func cleanLoc489(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let junk: Set<String> = ["cover", "封面", "扉页", "title page", "copyright",
                                 "版权页", "目录", "contents", "table of contents", "书名页"]
        return junk.contains(t.lowercased()) ? "" : t
    }

    /// 489 垃圾简介过滤：晋江VIP/完结日期/收藏数等元数据整行不显示，无干净简介返回 nil
    private static func cleanSummary489(_ raw: String?) -> String? {
        guard var t = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        let junk = ["晋江", "VIP", "vip", "收藏数", "完結", "完结", "首发", "连载中", "最新章节"]
        if junk.contains(where: { t.contains($0) }) { return nil }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "✿✪★☆“”\" "))
        return t.isEmpty ? nil : t
    }

    // MARK: 阅读目标 + 本周（真实分钟）

    private var goalRow: some View {
        // 478 按裁图实测：左卡约占整行 66%、右卡约 32%、间距约 2.5%；
        // 393 屏内容宽 361 时左 236 / 间距 9 / 右 116，同高 150，不超屏。
        GeometryReader { g in
            HStack(alignment: .top, spacing: 12) {
                goalCard
                weekCard.frame(width: min(124, g.size.width * 0.31)) // 535 代码包本周宽124
            }
        }
        .frame(height: 120) // 535 代码包目标行约110-120，531的128收至120
        .padding(.horizontal, 20)
    }

    private var goalDateLine: String {
        let c = Calendar.current.dateComponents([.month, .day], from: Date())
        return "今日 · \(c.month ?? 1)月\(c.day ?? 1)日"
    }

    private var goalCard: some View {
        Button { editingGoal = true } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Image(systemName: "target").font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Self.sub)
                        .frame(width: 18, height: 18)
                        .overlay(Circle().stroke(Self.sub.opacity(0.55), lineWidth: 1.5))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("阅读目标").font(.system(size: 13, weight: .medium))
                        Text(goalDateLine)
                            .font(.system(size: 11)).foregroundStyle(Self.sub)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                HStack(spacing: 12) {
                    ZStack {
                        Circle().stroke(Color(red: 0.72, green: 0.58, blue: 0.44).opacity(0.16), lineWidth: 9)
                        Circle().trim(from: 0, to: max(0.02, stats.todayProgress))
                            .stroke(LinearGradient(colors: ([Color(red: 0.98, green: 0.76, blue: 0.48),
                                                           Color(red: 0.92, green: 0.55, blue: 0.22)] as [Color]),
                                                   startPoint: .top, endPoint: .bottom),
                                    style: StrokeStyle(lineWidth: 9, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        VStack(spacing: 1) {
                            Text("\(Int((stats.todayProgress * 100).rounded()))%")
                                .font(.system(size: 15, weight: .bold))
                            Text("\(stats.todayMinutes) / \(stats.dailyGoal) 分钟")
                                .font(.system(size: 7.5)).foregroundStyle(Self.sub)
                                .lineLimit(1).minimumScaleFactor(0.65)
                        }
                    }
                    .frame(width: 60, height: 60) // 535 代码包环60
                    VStack(alignment: .leading, spacing: 4) {
                        (Text(stats.todayProgress >= 1 ? "目标达成" : "再读 ")
                            + Text(stats.todayProgress >= 1 ? "" : "\(max(0, stats.dailyGoal - stats.todayMinutes))")
                                .foregroundStyle(Color(red: 0.92, green: 0.45, blue: 0.10))
                            + Text(stats.todayProgress >= 1 ? "" : " 分钟"))
                            .font(.system(size: 14, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                        Text(stats.todayProgress >= 1 ? "今天读得很棒" : "即可完成今日目标")
                            .font(.system(size: 11)).foregroundStyle(Self.sub)
                            .lineLimit(1).minimumScaleFactor(0.75)
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 3) {
                    Image(systemName: "flame.fill")
                    Text(stats.streak > 0 ? "连续阅读 \(stats.streak) 天" : "开始连续阅读")
                }
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color(red: 0.92, green: 0.45, blue: 0.10))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(.white.opacity(0.65)))
                    .overlay(Capsule().stroke(.white.opacity(0.55), lineWidth: 0.8))
                    .padding(12)
                    .allowsHitTesting(false)
            }
            .background { YUEGoalThickGlass478() }
            .glass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("阅读目标，今日 \(stats.todayMinutes) / \(stats.dailyGoal) 分钟，点按调整")
    }

    private var weekCard: some View {
        let days = stats.week
        let mins = days.map { stats.minutes(on: $0) }
        let peak = max(60, stats.dailyGoal) // 489 固定刻度满格，不按最高一天归一化
        let total = mins.reduce(0, +)
        return VStack(alignment: .leading, spacing: 7) {
            Text("本周").font(.system(size: 13, weight: .medium))
            // 480 星期标签固定行高整齐一排同基线，柱轨道 52 高底边齐平，零分钟留轨道不飘标签
            HStack(alignment: .top, spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    let today = Calendar.current.isDateInToday(days[i])
                    VStack(spacing: 4) {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Color(red: 0.72, green: 0.62, blue: 0.52).opacity(0.22))
                                .frame(width: 11, height: 34)
                            if mins[i] > 0 {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(LinearGradient(colors: ([Color(red: 0.94, green: 0.70, blue: 0.46),
                                                                  Color(red: 0.88, green: 0.53, blue: 0.26)] as [Color]),
                                                         startPoint: .top, endPoint: .bottom))
                                    .frame(width: 11, height: max(6, 34 * min(1, CGFloat(mins[i]) / CGFloat(peak))))
                            }
                        }
                        Text(["一", "二", "三", "四", "五", "六", "日"][i])
                            .font(.system(size: 10, weight: today ? .semibold : .regular))
                            .foregroundStyle(today ? Color(red: 0.92, green: 0.45, blue: 0.10) : Self.sub)
                            .frame(height: 14)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 52, alignment: .top)
            Label(total >= 60 ? "共 \(total / 60) 小时 \(total % 60) 分" : "共 \(total) 分钟",
                  systemImage: "chart.line.uptrend.xyaxis")
                .font(.system(size: 10)).foregroundStyle(Self.sub)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { YUEWeekThinGlass478() }
        .glass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("本周阅读共 \(total) 分钟")
    }

    // MARK: 我的书架 / 我的收藏：按定版图摆放（封面朝外 + 书脊朝外 + 右侧一本）

    private var shelfSection: some View {
        let sorted = library.books.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return VStack(alignment: .leading, spacing: 6) {
            // 482 入口改名「更多」，仍进原书架管理页（.shelf）
            sectionHeader("我的书架", sub: "木质层板 · 正在收藏", trailing: "管理", big: true, titleSize489: 13, horizontal535: 16) // 577修正 代码13/8/管理9，区头左右距16(px-1+最终padding12)
            plank(sorted, source: "yshelf444", faceCount: 5, spineCount: 4, leaning: false, showVase577: false) // 577修正 代码5封面+4书脊，上排无花瓶
        }
    }

    /// 482 我的收藏：真收藏的书（收藏时间倒序）；无收藏时层板+空文案，不拿别的书冒充
    private var favoritesSection: some View {
        let favs = library.favoriteBooks
        return VStack(alignment: .leading, spacing: 6) {
            sectionHeader("我的收藏", sub: "2:3 封面 · 立放陈列", trailing: "查看全部", route: .favorites, big: true, titleSize489: 10, horizontal535: 16) // 577修正 代码第二层10/7/查看全部8，区头左右距16，数据保留真收藏
            plank(favs, source: "yfav482", faceCount: 4, spineCount: 3, leaning: false, showVase577: true, // 577修正 代码4封面+3书脊，花瓶只在下排
                  emptyHint: favs.isEmpty ? "还没有收藏，长按书架上的书点「收藏」" : nil)
        }
    }

    /// 475 书架精修（照用户裁图）：封面组间距宽、书脊组紧贴且粗细按书厚不一，
    /// 我的书架右侧黄铜书挡+斜靠一本+盆栽摆件，最近上架右侧干枝玻璃瓶摆件，
    /// 层板改厚实木（顶面受光+正面木纹/木节+底边深线+墙面阴影）。
    /// 476 大小按图：封面 55×82.5（2:3，约屏宽 14% 同设计图实测）、书脊同高，
    /// 整排 361 基准等比缩放不超屏，层板下无书名；
    /// 超出陈列本数的进「管理 / 查看全部」。摆件纯装饰不挡点按。
    private func plank(_ books: [YUEBook], source: String,
                       faceCount: Int, spineCount: Int, leaning: Bool,
                       showVase577: Bool = false,
                       emptyHint: String? = nil) -> some View {
        let faces = Array(books.prefix(faceCount))
        let spines = Array(books.dropFirst(faceCount).prefix(spineCount))
        let last = books.dropFirst(faceCount + spineCount).first
        let spineBudget: CGFloat = 37 // 577修正 代码包最终覆盖书脊11×zoom.96≈10.6(440)=8.8u，4本预算37u
        let widths = spineWidths475(spines, budget: spineBudget)
        let heightU489: CGFloat = emptyHint != nil ? 86 : 106 // 577修正 最终覆盖书高114×.96≈109(440)=91u+层板23-重叠6
        return GeometryReader { g in
            let u = g.size.width / 361
            ZStack(alignment: .bottomLeading) {
                plankBar(width: g.size.width + 32, u: u)
                    .offset(x: -16)
                HStack(alignment: .bottom, spacing: 0) {
                    HStack(alignment: .bottom, spacing: 1 * u) { // 577修正 最终覆盖封面 margin-right1px
                        ForEach(faces) { b in
                            plankLink(b, source: source) { plankFace(b, source: source, u: u) }
                        }
                    }
                    if !spines.isEmpty {
                        Color.clear.frame(width: 5 * u, height: 1) // 577修正 末封面 margin6 与书脊组间隔
                        HStack(alignment: .bottom, spacing: 1 * u) { // 577 代码书脊 mr-[1px]
                            ForEach(Array(spines.enumerated()), id: \.element.id) { i, b in
                                plankLink(b, source: source) { plankSpine(b, width: widths[i], u: u) }
                            }
                        }
                    }
                    if let last, leaning { // 577 代码本数 exact，无额外一本
                        if leaning {
                            Color.clear.frame(width: 2 * u, height: 1)
                            bookend475(u: u)
                            Color.clear.frame(width: 1 * u, height: 1)
                            plankLink(last, source: source) {
                                plankFace(last, source: source, u: u)
                                    .rotationEffect(.degrees(12), anchor: .bottomLeading)
                                    .frame(width: 56 * u, height: 92 * u, alignment: .bottomLeading)
                            }
                        } else {
                            Color.clear.frame(width: 12 * u, height: 1)
                            plankLink(last, source: source) { plankFace(last, source: source, u: u) }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 14.5 * u) // 577修正 书底落在台面，层板23-重叠6(440)
            }
            .frame(width: g.size.width, height: heightU489 * u, alignment: .bottomLeading)
            .overlay(alignment: .bottomLeading) {
                // 482 空收藏文案压在层板上方墙面，层板与总高不变，一页预算不破
                if let emptyHint {
                    Text(emptyHint)
                        .font(.system(size: 12 * u))
                        .foregroundStyle(Self.sub)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.leading, 2 * u)
                        .padding(.trailing, 64 * u)
                        .padding(.bottom, 26 * u)
                        .accessibilityLabel(emptyHint)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                Group {
                    if showVase577, let vase = BgImages467.ebookVase535 {
                        // 577修正 花瓶只在下排（原 leaning=false 两排都画、重复一瓶压上排书脊）；
                        // 最终覆盖 height112×zoom.96≈108(440)=90u，right14 bottom16
                        Image(uiImage: vase)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 48 * u, height: (emptyHint != nil ? 72 : 90) * u, alignment: .bottomTrailing)
                            .shadow(color: Color(red: 0.35, green: 0.22, blue: 0.12).opacity(0.30), radius: 4 * u, x: -2 * u, y: 3 * u)
                    } else if showVase577 { vase475(u: u) }
                }
                .padding(.bottom, 13 * u)
                .padding(.trailing, 12 * u)
                .offset(x: 0) // 480 摆件完整在屏内，不再半出画被切
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .brightness(-0.2).saturation(0.93) // 577修正 代码包最终覆盖两排 filter:brightness(.8) saturate(.93)
        .aspectRatio(CGSize(width: 361, height: heightU489), contentMode: .fit)
        .padding(.horizontal, 4) // 577 代码 px-1
    }

    /// 书脊粗细按真实书厚（页数/章数）不一，总宽守预算不超屏，单本封顶 14
    private func spineWidths475(_ books: [YUEBook], budget: CGFloat) -> [CGFloat] {
        guard !books.isEmpty else { return [] }
        let weights = books.map { b -> Double in
            let n = b.pageCount ?? max(1, b.chapters.count * 18)
            return min(1.25, 0.75 + 0.18 * log10(Double(max(10, n))))
        }
        let sum = weights.reduce(0, +)
        return weights.map { min(10, budget * CGFloat($0 / sum)) } // 577修正 书脊约8.8u(440约10.6)
    }

    /// 层板上单本书的点按/长按：点进详情（zoom 照旧），长按收藏/取消收藏 + 从阅读库移除
    private func plankLink<Content: View>(_ b: YUEBook, source: String,
                                          @ViewBuilder content: () -> Content) -> some View {
        let fav = library.books.first { $0.id == b.id }?.isFavorite ?? b.isFavorite
        return NavigationLink(value: YUEZoom.route(b, source)) { content() }
            .buttonStyle(.plain)
            .lockedContextMenu {
                Button { library.toggleFavorite(b) } label: {
                    Label(fav ? "取消收藏" : "收藏", systemImage: fav ? "heart.slash" : "heart")
                }
                Button(role: .destructive) { library.remove(b) } label: {
                    Label("从阅读库移除", systemImage: "trash")
                }
            }
            .accessibilityLabel(b.author.isEmpty ? b.title : "\(b.title)，\(b.author)")
    }

    /// 封面朝外：近直角书角、左侧书脊压痕+铰链线、右侧/底部页边（奶油页块），无封面纯色封面缩字
    private func plankFace(_ b: YUEBook, source: String, u: CGFloat) -> some View {
        // 490 编译修复：颜色数组显式 [Color] + 拆子表达式，防类型推断超时（数值不变）
        let spineShade: [Color] = [.black.opacity(0.22), .black.opacity(0.06), .clear]
        let pageEdge: [Color] = [.white.opacity(0.10),
                                 Color(red: 0.96, green: 0.92, blue: 0.84).opacity(0.90)]
        let pageBottom: [Color] = [.clear,
                                   Color(red: 0.94, green: 0.89, blue: 0.80).opacity(0.85)]
        let softShadow: Color = Color(red: 0.35, green: 0.22, blue: 0.12).opacity(0.34)
        let base = YUECover(book: b)
            .frame(width: 122 * u, height: 182.8 * u) // 577修正 最终覆盖封面76×114×zoom.96≈73×109(440)
            .scaleEffect(0.5)
            .frame(width: 61 * u, height: 91.4 * u) // 577修正 440屏约73×109
            .overlay(alignment: .leading) {
                LinearGradient(colors: spineShade, startPoint: .leading, endPoint: .trailing)
                    .frame(width: 5 * u)
            }
            .overlay(alignment: .leading) {
                Rectangle().fill(Color.black.opacity(0.16)).frame(width: max(0.6, 0.8 * u))
                    .padding(.leading, 3.4 * u)
            }
            .overlay(alignment: .trailing) {
                LinearGradient(colors: pageEdge, startPoint: .leading, endPoint: .trailing)
                    .frame(width: 1.8 * u)
            }
            .overlay(alignment: .bottom) {
                LinearGradient(colors: pageBottom, startPoint: .top, endPoint: .bottom)
                    .frame(height: 1.6 * u)
            }
        return base
            .clipShape(RoundedRectangle(cornerRadius: 2.2 * u, style: .continuous))
            .shadow(color: softShadow, radius: 5 * u, x: -3 * u, y: 4 * u) // 489 光从右上，左下柔影
            .shadow(color: Color.black.opacity(0.25), radius: 1.6 * u, x: -1 * u, y: 1 * u) // 接触影
            .bookZoomSource(YUEZoom.src(b.id, source), corner: 2)
            .contentShape(Rectangle())
    }

    /// 书脊朝外：封面平均色脊面、两侧压暗中间受光，上下凸起书脊带、书名竖排、
    /// 作者竖排在下、底部出版社小标记（同真书脊）
    private func plankSpine(_ b: YUEBook, width w: CGFloat, u: CGFloat) -> some View {
        let hex = b.coverHex
        let lum = 0.299 * Double((hex >> 16) & 0xFF) + 0.587 * Double((hex >> 8) & 0xFF)
            + 0.114 * Double(hex & 0xFF)
        let fg: Color = lum > 150 ? Color(red: 0.20, green: 0.14, blue: 0.09) : .white
        return ZStack {
            RoundedRectangle(cornerRadius: 1.6 * u, style: .continuous)
                .fill(Color(hex: hex))
            LinearGradient(colors: ([.black.opacity(0.30), .clear, .white.opacity(0.18), .black.opacity(0.24)] as [Color]),
                           startPoint: .leading, endPoint: .trailing)
                .clipShape(RoundedRectangle(cornerRadius: 1.6 * u, style: .continuous))
            VStack(spacing: 2 * u) {
                Rectangle().fill(fg.opacity(0.50)).frame(height: max(0.7, 1.1 * u))
                    .padding(.horizontal, 1.6 * u)
                Text(String(b.title.prefix(6)).map(String.init).joined(separator: "\n"))
                    .font(.system(size: min(8.2, max(6.0, (w - 2.4) * 0.92)) * u, weight: .semibold, design: .serif))
                    .foregroundStyle(fg)
                    .lineSpacing(-2 * u)
                    .multilineTextAlignment(.center)
                Spacer(minLength: 1 * u)
                if !b.author.isEmpty {
                    Text(String(b.author.prefix(3)).map(String.init).joined(separator: "\n"))
                        .font(.system(size: 5.8 * u, design: .serif))
                        .foregroundStyle(fg.opacity(0.85))
                        .lineSpacing(-1.6 * u)
                        .multilineTextAlignment(.center)
                }
                ZStack {
                    RoundedRectangle(cornerRadius: 1 * u).stroke(fg.opacity(0.65), lineWidth: max(0.5, 0.7 * u))
                    Circle().fill(fg.opacity(0.65)).frame(width: 1.6 * u, height: 1.6 * u)
                }
                .frame(width: 5 * u, height: 5 * u)
                Rectangle().fill(fg.opacity(0.50)).frame(height: max(0.7, 1.1 * u))
                    .padding(.horizontal, 1.6 * u)
            }
            .padding(.vertical, 4 * u)
            .padding(.horizontal, 1.2 * u)
        }
        .frame(width: w * u, height: 91.4 * u) // 577修正 书脊高同封面109(440)
        .shadow(color: Color(red: 0.35, green: 0.22, blue: 0.12).opacity(0.30), radius: 4 * u, x: -2 * u, y: 3.5 * u)
        .shadow(color: .black.opacity(0.22), radius: 1.4 * u, x: -0.8 * u, y: 1 * u)
        .contentShape(Rectangle())
    }

    /// 黄铜书挡（475 摆件）：竖板+底脚 L 形，挡住斜靠的书
    private func bookend475(u: CGFloat) -> some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 1 * u)
                .fill(LinearGradient(colors: ([Color(red: 0.62, green: 0.44, blue: 0.20),
                                              Color(red: 0.82, green: 0.63, blue: 0.34),
                                              Color(red: 0.52, green: 0.36, blue: 0.16)] as [Color]),
                                     startPoint: .leading, endPoint: .trailing))
                .frame(width: 10 * u, height: 2.6 * u)
            RoundedRectangle(cornerRadius: 1.4 * u)
                .fill(LinearGradient(colors: ([Color(red: 0.86, green: 0.68, blue: 0.38),
                                              Color(red: 0.66, green: 0.47, blue: 0.22),
                                              Color(red: 0.46, green: 0.31, blue: 0.14)] as [Color]),
                                     startPoint: .leading, endPoint: .trailing))
                .frame(width: 5.5 * u, height: 34 * u)
                .overlay(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.35)).frame(width: max(0.6, 0.9 * u))
                }
                .clipShape(RoundedRectangle(cornerRadius: 1.4 * u))
                .shadow(color: .black.opacity(0.25), radius: 2 * u, x: 1.5 * u, y: 2 * u)
        }
        .frame(width: 6.5 * u, height: 34 * u, alignment: .bottomTrailing)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 盆栽摆件（475，我的书架最右，照图半出画）：陶盆+绿叶，压在斜靠书右下
    private func plant475(u: CGFloat) -> some View {
        let angles: [Double] = [-40, -24, -9, 7, 22, 38]
        return ZStack(alignment: .bottom) {
            ForEach(Array(angles.enumerated()), id: \.offset) { i, a in
                Ellipse()
                    .fill(Color(red: 0.30 + 0.03 * Double(i % 3),
                                green: 0.46 + 0.04 * Double(i % 2),
                                blue: 0.26).opacity(0.92))
                    .frame(width: 9 * u, height: 21 * u)
                    .rotationEffect(.degrees(a), anchor: .bottom)
                    .offset(x: CGFloat(sin(a * .pi / 180)) * 11 * u, y: -24 * u)
            }
            Path { p in
                p.move(to: CGPoint(x: 2 * u, y: 0))
                p.addLine(to: CGPoint(x: 28 * u, y: 0))
                p.addLine(to: CGPoint(x: 24.5 * u, y: 21 * u))
                p.addLine(to: CGPoint(x: 5.5 * u, y: 21 * u))
                p.closeSubpath()
            }
            .fill(LinearGradient(colors: ([Color(red: 0.62, green: 0.55, blue: 0.48),
                                          Color(red: 0.44, green: 0.38, blue: 0.32)] as [Color]),
                                 startPoint: .leading, endPoint: .trailing))
            .frame(width: 30 * u, height: 21 * u)
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: 1.6 * u)
                    .fill(Color(red: 0.55, green: 0.48, blue: 0.41))
                    .frame(width: 31 * u, height: 4.5 * u)
            }
            .shadow(color: .black.opacity(0.28), radius: 3 * u, x: 2 * u, y: 3 * u)
        }
        .frame(width: 34 * u, height: 50 * u, alignment: .bottom)
    }

    /// 干枝玻璃瓶摆件（475，最近上架最右，照图）：细枝+小芽+透明瓶身
    private func vase475(u: CGFloat) -> some View {
        let angles: [Double] = [-26, -14, -4, 8, 20]
        return ZStack(alignment: .bottom) {
            ForEach(Array(angles.enumerated()), id: \.offset) { i, a in
                ZStack(alignment: .top) {
                    Capsule()
                        .fill(Color(red: 0.55, green: 0.42, blue: 0.28).opacity(0.85))
                        .frame(width: max(0.8, 1.3 * u), height: 52 * u)
                    ForEach(0..<4, id: \.self) { j in
                        Ellipse()
                            .fill(Color(red: 0.72, green: 0.58, blue: 0.38).opacity(0.90))
                            .frame(width: 4.6 * u, height: 7 * u)
                            .rotationEffect(.degrees(j % 2 == 0 ? -32 : 32))
                            .offset(x: (j % 2 == 0 ? -3.4 : 3.4) * u,
                                    y: CGFloat(j) * 9 * u + 2 * u)
                    }
                }
                .frame(width: 10 * u, height: 54 * u, alignment: .top)
                .rotationEffect(.degrees(a), anchor: .bottom)
                .offset(y: -30 * u)
                .opacity(0.75 + 0.06 * Double(i))
            }
            Path { p in
                p.move(to: CGPoint(x: 9 * u, y: 0))
                p.addLine(to: CGPoint(x: 17 * u, y: 0))
                p.addCurve(to: CGPoint(x: 24 * u, y: 16 * u),
                           control1: CGPoint(x: 17.5 * u, y: 7 * u),
                           control2: CGPoint(x: 24 * u, y: 9 * u))
                p.addLine(to: CGPoint(x: 24 * u, y: 30 * u))
                p.addQuadCurve(to: CGPoint(x: 2 * u, y: 30 * u),
                               control: CGPoint(x: 13 * u, y: 34.5 * u))
                p.addLine(to: CGPoint(x: 2 * u, y: 16 * u))
                p.addCurve(to: CGPoint(x: 9 * u, y: 0),
                           control1: CGPoint(x: 2 * u, y: 9 * u),
                           control2: CGPoint(x: 8.5 * u, y: 7 * u))
                p.closeSubpath()
            }
            .fill(LinearGradient(colors: ([.white.opacity(0.34), .white.opacity(0.10),
                                          Color(red: 0.78, green: 0.66, blue: 0.50).opacity(0.28)] as [Color]),
                                 startPoint: .leading, endPoint: .trailing))
            .frame(width: 26 * u, height: 33 * u)
            .overlay(alignment: .leading) {
                Capsule().fill(.white.opacity(0.45))
                    .frame(width: 2.4 * u, height: 18 * u)
                    .padding(.leading, 4.5 * u)
                    .padding(.bottom, 5 * u)
            }
            .shadow(color: .black.opacity(0.22), radius: 3 * u, x: 2 * u, y: 3 * u)
        }
        .frame(width: 54 * u, height: 88 * u, alignment: .bottom)
    }

    /// 胡桃木层板（481 用户 PBR 纹理，不要太厚、看得清纹理）：通栏薄板总高 10.5u
    /// （顶面 2.5u 提亮受光 + 正面 8u），整张纹理条横向顺层板、scaledToFill 按
    /// 层板宽高比裁切（不纵向拉伸拉糊，山纹看得清），顶面叠浅色高光不盖纹理，
    /// 前缘接缝线+底边深线+下方墙面挡光影做立体。纹理解码失败回退原渐变层板。
    private func plankBar(width: CGFloat, u: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            // 下方墙面挡光影（板下近深远淡）
            LinearGradient(stops: ([.init(color: Color(red: 0.32, green: 0.20, blue: 0.11).opacity(0.40), location: 0),
                                   .init(color: Color(red: 0.35, green: 0.22, blue: 0.12).opacity(0.18), location: 0.35),
                                   .init(color: .clear, location: 1)] as [Gradient.Stop]),
                           startPoint: .top, endPoint: .bottom)
                .frame(width: width, height: 22 * u) // 489 挡光影带近深远羽化
                .offset(y: 22.5 * u) // 577 台面10+正脸14
            if let img = BgImages467.walnutShelf {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .contrast(1.38).saturation(1.18).brightness(-0.03) // 489 木纹看得清
                    .frame(width: width * 1.7, height: 22.5 * u) // 577 台面+正脸
                    .offset(x: -width * 0.35)
                    .frame(width: width, height: 22.5 * u, alignment: .leading)
                    .clipped()
            } else {
                // 回退：原暖棕渐变层板（纹理资源缺失/解码失败时不白板）
                LinearGradient(colors: ([Color(red: 0.66, green: 0.46, blue: 0.29),
                                        Color(red: 0.56, green: 0.37, blue: 0.22),
                                        Color(red: 0.42, green: 0.26, blue: 0.15)] as [Color]),
                               startPoint: .top, endPoint: .bottom)
                    .frame(width: width, height: 22.5 * u)
            }
            // 顶面提亮一档（浅色渐变叠纹理上，不盖住木纹）
            LinearGradient(colors: ([Color(red: 1.0, green: 0.92, blue: 0.78).opacity(0.20),
                                    Color(red: 1.0, green: 0.90, blue: 0.74).opacity(0.07)] as [Color]),
                           startPoint: .top, endPoint: .bottom)
                .frame(width: width, height: 2.5 * u)
            // 正面下半渐深，托出厚度感
            LinearGradient(colors: ([.clear, Color.black.opacity(0.20)] as [Color]),
                           startPoint: .top, endPoint: .bottom)
                .frame(width: width, height: 8 * u)
                .offset(y: 2.5 * u)
            // 顶面前缘高光线 + 顶面/正面接缝线 + 底边深线
            Rectangle().fill(.white.opacity(0.45)).frame(width: width, height: max(0.6, 0.9 * u))
            Rectangle().fill(.black.opacity(0.28)).frame(width: width, height: max(0.6, 0.9 * u))
                .offset(y: 2.5 * u)
            Rectangle().fill(.black.opacity(0.36)).frame(width: width, height: max(0.8, 1.1 * u))
                .offset(y: 21.4 * u)
        }
        .frame(width: width, height: 22.5 * u, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

/// 478 阅读目标厚液态玻璃背景层（全在文字之下）：透明清玻璃让奶油底透入，
/// 右上大水滴气泡弧面（亮折光边+内侧第二道弧+弧内微亮）、顶部高光、
/// 右下暖橙反光晕、厚边内阴影；不是毛玻璃、不是半透明白卡。
/// 真 Glass.clear 由调用点 .glass(in:) 叠加，本层只画折光与反光。
private struct YUEGoalThickGlass478: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
            ZStack {
                shape.fill(LinearGradient(colors: ([Color.white.opacity(0.07),
                                                   Color(red: 0.99, green: 0.94, blue: 0.86).opacity(0.04),
                                                   Color(red: 0.96, green: 0.85, blue: 0.70).opacity(0.05)] as [Color]),
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                // 右下暖橙反光（先画，压在气泡弧之下）
                Circle()
                    .fill(RadialGradient(colors: ([Color(red: 0.96, green: 0.66, blue: 0.34).opacity(0.20),
                                                  Color(red: 0.96, green: 0.66, blue: 0.34).opacity(0)] as [Color]),
                                         center: .center, startRadius: 2, endRadius: w * 0.20))
                    .frame(width: w * 0.42, height: w * 0.42)
                    .position(x: w * 0.93, y: h * 0.98) // 489 局部反光不整片橙晕
                    .blur(radius: 6)
                // 右上水滴气泡：大椭圆弧面从卡顶垂到右侧中段
                Ellipse()
                    .fill(RadialGradient(colors: ([Color.white.opacity(0.32),
                                                  Color.white.opacity(0.10),
                                                  Color.white.opacity(0.02)] as [Color]),
                                         center: UnitPoint(x: 0.32, y: 0.22),
                                         startRadius: 4, endRadius: w * 0.52))
                    .frame(width: w * 0.92, height: h * 1.28)
                    .position(x: w * 0.86, y: h * 0.16)
                Ellipse()
                    .stroke(LinearGradient(colors: ([Color.white.opacity(0.95),
                                                    Color.white.opacity(0.55),
                                                    Color(red: 0.92, green: 0.76, blue: 0.58).opacity(0.35)] as [Color]),
                                           startPoint: .top, endPoint: .bottom),
                            lineWidth: 1.9) // 489 气泡弧描边看得见
                    .frame(width: w * 0.92, height: h * 1.28)
                    .position(x: w * 0.86, y: h * 0.16)
                // 气泡内侧第二道折光弧（更淡、略内收）
                Ellipse()
                    .stroke(Color.white.opacity(0.38), lineWidth: 1)
                    .frame(width: w * 0.84, height: h * 1.16)
                    .position(x: w * 0.86, y: h * 0.16)
                // 顶部横向高光带
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: ([Color.white.opacity(0.55), Color.white.opacity(0)] as [Color]),
                                         startPoint: .top, endPoint: .bottom))
                    .frame(height: h * 0.30)
                    .position(x: w / 2, y: h * 0.15)
                    .blur(radius: 5)
                // 厚玻璃边：外圈亮边 + 内圈暖棕内阴影
                shape.stroke(LinearGradient(colors: ([Color.white.opacity(0.95),
                                                     Color.white.opacity(0.35),
                                                     Color(red: 0.88, green: 0.72, blue: 0.54).opacity(0.55)] as [Color]),
                                            startPoint: .topLeading, endPoint: .bottomTrailing),
                             lineWidth: 1.4)
                shape.inset(by: 2.2)
                    .stroke(Color(red: 0.62, green: 0.44, blue: 0.28).opacity(0.14), lineWidth: 2.4)
                    .blur(radius: 1.6)
            }
            .clipShape(shape)
            .shadow(color: Color(red: 0.55, green: 0.38, blue: 0.22).opacity(0.20),
                    radius: 13, x: 0, y: 6)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 478 本周薄平玻璃背景层（文字之下）：比左卡薄、平，无气泡弧，
/// 只留奶油透入、顶部一点高光和细亮边。
private struct YUEWeekThinGlass478: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        ZStack {
            shape.fill(LinearGradient(colors: ([Color.white.opacity(0.06),
                                               Color(red: 0.98, green: 0.93, blue: 0.85).opacity(0.03)] as [Color]),
                                      startPoint: .top, endPoint: .bottom))
            shape.stroke(LinearGradient(colors: ([Color.white.opacity(0.85),
                                                 Color(red: 0.88, green: 0.74, blue: 0.58).opacity(0.45)] as [Color]),
                                        startPoint: .topLeading, endPoint: .bottomTrailing),
                         lineWidth: 1)
        }
        .shadow(color: Color(red: 0.55, green: 0.38, blue: 0.22).opacity(0.13),
                radius: 9, x: 0, y: 4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 477 书架区头文字贴墙阴影：上沿奶油高光（光从上方来、字缘受光）+
/// 右下暖棕柔影（字贴在墙面上投下的浅影），两层都极淡，不糊字、不做浮起卡片感。
private struct YUEWallText477: ViewModifier {
    var enabled: Bool
    func body(content: Content) -> some View {
        if enabled {
            content
                .shadow(color: Color(red: 1.0, green: 0.97, blue: 0.90).opacity(0.65),
                        radius: 0, x: -0.4, y: -0.7)
                .shadow(color: Color(red: 0.42, green: 0.28, blue: 0.16).opacity(0.28),
                        radius: 1.6, x: 0.7, y: 1.2)
        } else {
            content
        }
    }
}
