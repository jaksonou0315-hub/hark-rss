# HarkPlayer version history (condensed)
- 1.0–1.3 (11-20): base player; 夸克/光鸭, AI 实时字幕, 系统翻译; NativePlayer AVPlayer for MP4/MOV (Dolby), MKV in VLC; scan fixes, TrackSheet.
- 1.4–1.7: ThinScrubber, SubtitleStyle; DetailView; HomeView shelves; AITranslator LLM subtitle translation (external subs only).
- 1.8–1.8.2: MoreDrives (123, pCloud, Box, OneDrive/Dropbox/Yandex via api.oplist.org); TMDB cache lock crash fix; listRetrying.
- 1.9–1.11.2: FolderFavorites 文件源 tab, ＋ slot; ScanScheduler (SourceGate, CrawlRun, SnapshotDB); no launch scan, manual scan relists all; favorite-folder search; two-phase scan; count line.
- 1.12–1.12.3: progressive library (publisher + matchLoop, staged until matched); perf; tile tap fix.
- 1.13–1.13.2: detail ⋯ menu (编辑信息, 下载, 标记, 分享, 单片重扫, 移除); back button dup fix; 相关推荐 + scroll-hide top bar.
- 1.14–1.14.2: MPV engine for MKV DV (setting 自动/MPV/VLC); related tap fix; 光鸭 paging fix + background task.
- 1.15–1.15.6: category shelves via TMDB keywords; manual 移到分类; 短剧/演唱会; 短剧 by TMDB networks; list deadline (180s cloud/90s); flat long-press menu, single count line; removed 未观看, shelf order, home top bar hide on scroll.
- 1.15.7 (9efc5b5): native player X toggles with tap, auto-hides 3.5s while playing.
- 1.15.8 (e72a6fd): scan CPU — snapshot walk detached off main, Sidecars per folder (linear), flushIfStale 20s.
- 1.15.9 (d9aef3c): crash closing native player — stop() idempotent.
- 1.15.10 (ac2e6bd): start() aborts if stopped after awaits; stop() no replaceCurrentItem(nil); dismantle pauses; auto-PiP inline off. Untested.
- 1.15.11 (7ea711e): MPV crash breadcrumb (MPVGuard steps); after an MPV crash, auto engine uses VLC and Settings shows the crash step + 重新启用 MPV; EDR setter async. MPV root cause still unknown (crash leaves no .ips).
- 1.15.12 (12cc8e3): MPV crashes inside mpv_initialize (breadcrumb). Added synchronous MPV startup log + 设置 › 播放 › 导出 MPV 日志. Waiting on user's log.
- 1.15.13 (48a733c): MPV crash root cause = libmpv (static in app) bound FFmpeg/libass/freetype/dav1d/harfbuzz symbols to MobileVLCKit's FFmpeg 4.4 → 'libavcodec build 63 incompatible with runtime 58' fatal. CI now force-loads MPVKit static libs (Player/ci/arx.py extracts ar members w/o name collisions, drops vulkan.o from avcodec/swscale; avfilter not force-loaded). Verified no binds to VLCKit except libtasn1. Untested on device.
- 1.16 (ec693fa): 全部 grid multi-select (选择 / long-press 多选) → 移到分类 batch; detail 文件位置 section (drive, meta dirPath set at scan, file names, long-press copy). Untested.
- 1.16.1 (99a0c66): episode/version tiles contentShape (thumbnail taps did nothing); 查看全部 sheet plays after dismiss.
- 1.17 (9a9e26d): BL sub-categories 电影/电视剧/短剧/动画/综艺 (auto from non-BL category, override lib.blsub), tabs on BL page, batch move, long-press.
- 1.17.1 (266cd9a): episode tile first tap selects (文件位置 shows that one episode), second tap plays.
- 1.17.2 (aa70965): episode tap = info card (overview, drive/path/file, 播放), never plays; top 播放 plays picked episode.
- 1.18 (253e81f): 媒体信息 cards 视频/音频/字幕 (MediaInfo.swift: filename hints + VLCMedia network parse, cached mediainfo.v1). HDR range from filename only.
- 1.18.1 (c9c2479): removed 播放 button from episode info card.
- 1.18.2 (0a6e2c0): movie version tap selects (highlight), 媒体信息 + top play follow it; no auto-play.
- 1.18.3 (42b02f3, build 50): rotate-to-landscape left video as thin strip; VideoHost container re-fits engine view, MPV drawableSize follows bounds.
- 1.18.4 (7632d90, build 51): MPV rotation fix = forced VO reconfig (video-aspect-override nudge) since MPVKit moltenvk context only resizes on reconfig; mpv destroy moved onto drain queue (crash in mpv_wait_event).
- 1.18.5 (a62fc58, build 52) pushed, build CANCELLED by user (停止); not delivered: OrientationLock portrait outside player, close rotates first.
- 1.18.6 (ccd323e, build 53): player opens landscape; close snaps to portrait (animations off) and dismisses without slide; app portrait-locked outside player on iPhone (OrientationLock + OrientationDelegate in HarkPlayerApp.swift). Includes 1.18.5.
- 1.18.7 (e7375ce, build 54): PlaybackRouter.play presents player with animations disabled (no slide-up); player onAppear snaps to landscape.
- 1.18.8 (d024928, build 55): FillSlider (SubtitleStyle.swift) for 字幕大小/粗细(weight 0-3, subStyle.weight; bold = weight>=2)/描边/背景不透明度.
- 1.18.9 (0ed52a1, build 56): subtitle colour = ColorSlider spectrum (white left 8%, then hues); presets/ColorPicker removed.
- 1.18.10 (44d5101, build 57): .tp/.trp added to video extensions (Korean TS captures).
- 1.19 (cf4ff5d, build 58): movies grouped by TMDB collection (belongs_to_collection → LibraryItem.collectionId/Name/Poster; #v3 re-enrich) in 电影/动画电影 grids; CollectionTile → ShelfRoute.collection sorted by year.
- 1.20 (7c56e3c, build 59): region sub-tabs (Groupings.region/regionTabs) for 电影/动画电影/电视剧/动画/综艺/纪录片; LibraryItem.regions (ISO) + lang; #v4 re-enrich.
- 1.20.3 (2fd4642, build 62): star button on drive folder rows/tiles; favouriting adds folder to library + delta scan; unfavouriting removes it from library (1.20.1/1.20.2 builds cancelled, folded in).
- 1.20.4 (77ba573, build 63): scan lag fix: enrich batches publishes (60 items/4 s), Groupings category memo + cached override dicts, Home debounce 1.5 s, FolderView smart map off-main. Cause: watchdog 8BADF00D in FolderView.smartItem; Home frozen during 数据同步中.
- 1.20.5 (473e4d3, build 64): removed episode info card (第1季·第1集, drive/path/file) under episode thumbnails in detail view (user asked).
- 1.20.6 (5289d11, build 65, not delivered alone): enrich runs 8 concurrent TMDB detail requests, saves per batch; top pill 「补全分类 剩余 N」. Cause of region tabs all in 其他: enrich unfinished.
- 1.20.7 (62616ae, build 66): full rescan always relists every folder (dropped 15-min verified skip) so new files appear. Delivered with 1.20.6.
- 1.20.8 (953eef8, build 67): 文件源 favourite rows show yellow star (tap = 取消收藏), long-press 重新扫描 / 取消收藏; drive subfolders long-press 重新扫描, plus 编辑匹配 only on a film/show's own folder (direct videos or season dirs). LibraryStore.rescanDir force-crawls one subtree.
- 1.20.9 (bb0e105, build 68): category grid sort menu 添加时间/名称/评分/年份; first tap ascending (年份 从旧到新), repeat tap flips; shared via AppStorage grid.sort/grid.sortAsc.

## 1.20.10 (build 69, 4e28e31) 2026-11-23
- Edge swipe-back works on pages with hidden nav bar/back button (App/SwipeBack.swift: UINavigationController extension sets interactivePopGestureRecognizer delegate). Untested on device.

## 1.20.12 (build 71, ab87501) 2026-11-23
- 电影 grid region tabs: 华语/日韩/欧美/东南亚电影/其他 (Region.th added; TH folded into 东南亚 everywhere). 1.20.11 (泰国电影 tab) superseded, build cancelled.

## 1.20.13 (build 72, 54d10fc) 2026-11-23
- DetailView top bar pinned to window safe-area top (windowTopInset, ignoresSafeArea), buttons 44pt; was sitting too low because hidden nav bar still reserved space.

## 1.20.14 (build 73, d257ced) 2026-11-23
- KeyboardIdle.swift: app-wide keyboard auto-hides 3 s after shown/last keystroke (even with no typing); waits while IME marked text pending. Search views scrollDismissesKeyboard(.immediately).

## 1.20.15 (build 76, 79d9907) 2026-11-23
- Settings top: 「播放体验」 4 tiles (SettingsTile) 播放 / 音画 / 操控 / AI 字幕, each pushes a page (PlaybackSettingsPage, SubtitleSettingsPage as 音画 incl. 杜比兼容 + SubtitleStyleEditor, ControlSettingsPage, AISettingsPage). Lower sections (TMDB, 媒体库, 关于) unchanged per user. New @AppStorage ctl.doubleTap / ctl.seek (5–60 s) / ctl.hide (2–10 s) used in Player.swift (VLC/MPV player).

## 1.21.0 (build 77, 42ea147) — 2026-11-23
- 播放体验 sub-pages rebuilt per user's reference screenshots: 播放 (自动下一集, 记忆进度, 跳片头/回顾, TheIntroDB 在线片头片尾, 跳片尾, 跳预告, 内核), 音画 (默认画面 默认/填充/拉伸, 杜比兼容, 服务器清晰度, 跟随视频方向, 画中画 + 回到桌面自动画中画, 字幕), 操控 (旋转/按钮/快进快退时长/双击/滑动音量亮度/捏合/锁定/默认倍速/长按快进), AI 字幕 (总开关, AI 翻译开关, 模型列表, 用量).
- Player: auto next episode, skip pill, manual intro/credits marks, gestures layer, lock, snapshot to Photos, long-press speed.
- PiP only on native AVPlayer (MP4/MOV); VLC/MPV not supported. Untested on device. 音画 reference image (图二) never received.

## 1.21.1 (build 78, 691935f) — 2026-11-23
- Settings 「刮削源」: TMDB / 豆瓣 cards, horizontal scroll, white frame = selected (user's design). 豆瓣 = TMDB posters/categories + Douban rating & synopsis (Douban.swift: movie.douban.com/j/subject_suggest + m.douban.com/rexxar/api/v2/{movie|tv}/id, no key). LibraryItem dbId/dbRating/dbIntro; LibraryStore.enrichDouban (sequential, 0.6 s pause). Detail shows 豆瓣 badge linking to subject. Untested.

## 1.21.2 (build 79, 3fd78aa) — 2026-11-23
- BL detection: user reported BL all landing in 电影/电视剧. Douban lookup now runs for every source (not only 豆瓣 source); Douban genre 「同性」 → BL unless TMDB marks GL. Added TMDB keywords gay relationship etc. LibraryItem.dbGenres. Untested.

## 1.21.3 (build 80, a2d5428) 2026-11-23
- 编辑信息：选中剧集结果时卡片内出现 第N季 / 第N集 下拉（季数、集数取自 TMDB）和 确认 按钮。确认后按文件名排序，从所选集开始依次编号，季集写入 overrides，重扫保留。未真机测试。

## 1.21.4 (build 81, dff28c4) 2026-11-23
- 编辑信息 季/集 改为弹出数字网格选择页（NumberGridPicker），修复长剧下拉菜单卡顿后跳回顶部。未真机测试。

## 1.21.5 (build 82, 6b3194f) 2026-11-23
- 搜索页空白状态：历史记录（AppStorage search.history，最多 20 条，垃圾桶清空，ChipFlow 自适应宽度）+ 推荐观看（媒体库随机 9 部，优先评分≥6.5，换一批）。去掉类型 chips。不加文件源/影视服务器切换（用户说不用）。未真机测试。

## 1.21.6 (build 83, 7a55079) 2026-11-23
- 设置顶部 StorageCard 空间占用（视频=tmp, 图片=Caches/URLCache, 资源库=library/tmdb/scan, 下载, AI 模型=Models+Fonts, 其他）+ 清理图片和临时缓存。iCloud 同步（自签多半无权限）和 Trakt（需用户 Client ID）暂缓。未真机测试。

## 1.21.7 (build 84, ed4c6c1) 2026-11-23
- 同一 TMDB 剧集（分季放在不同文件夹）在 save() 时按 tmdbId 合并为一个（mergeDuplicateShows）。未真机测试。
- 1.21.8 (build 85, bfb0e2a): native player falls back when no picture (hev1 4K 10bit MP4 audio-only); own X removed (system X only); PosterCache (NSCache + shared in-flight + retry) replaces AsyncImage; LibraryStore.save coalesced 3 s + flush on background (cpu_resource: save JSON encode at 74% CPU).
- 1.21.9 (build 86, d8852dd): Remux.swift — FFmpeg (MPVKit Libavformat) re-wraps MKV / hev1 MP4 into fMP4 HLS on 127.0.0.1 for AVPlayer (hvc1/dvh1 + dvcC, E-AC-3 passthrough, DV P7 → HDR10 base). Setting 「MKV 重封装给原生内核」 (nativeRemux, default on). PlayMode native→remux→VLC/MPV fallback chain (native.bad / remux.bad). No embedded subs in remux. Untested.
- 1.22.1 (build 88, f31280f): 存储与缓存详情页（点卡片进入，长按/点按单项清理，去掉清理按钮）+ 1.22.0 播放界面重排（播放列表条、锁屏、旋转、上滑下一集）。Untested.
- 1.22.2 (build 89, 96047c9): 空间占用卡片缩小（图例单行），去掉箭头，点卡片进存储与缓存。Untested.
- 1.22.3 (build 90, 018eeab): 主页「其他」= 总数-电影-电视剧（三格之和=影片数量）；首页加「共 N 部影片 · M 个视频文件」；设置加视频文件数；文件夹重新扫描显示顶部胶囊、进度行和完成结果。Untested.
- 1.22.4 (build 91, 1731815): 剧集条只显示当前季；上一集/快退/播放/快进/下一集居中；音频格式（杜比等）顶部居中常驻；VLC/MPV 画中画（SamplePiP.swift，AVSampleBufferDisplayLayer 截帧）。Untested.
- 1.22.5 (build 92, c60fff3): 播放器方向只允许横屏（竖屏仅旋转按钮/竖版视频），切回 App 重设方向并重铺画面。Untested.
- 1.22.6 (build 93, 429142a): TMDB 搜索多种名字变体（中英拆分、去季号/括号）+ 429/网络错误重试，减少「其他」；编辑信息后与已有剧合并时详情页跟随合并后的条目（不再空白）。Untested.
- 1.22.7 (build 94, 9cf48f8): 播放列表只显示当前季且同集去重；字幕/音频面板按用户截图改成紧凑小面板（主/副切换、关闭、内封字幕折叠、搜索字幕、加载本地字幕、字幕设置子页；音频带声道标签），面板打开时控制条保留；副字幕（MPV 内封用 secondary-sid，外挂字幕自绘顶部）；同 tmdbid 电影也合并；中英混名优先用剧/片总文件夹名（含 tmdbid 或年份的父文件夹，跳过 Season）。Untested.

- 1.22.8 (build 95, 3dc1838): CloudDrive2 source kind (.cd2 wraps WebDAVProvider, auto port 19798 + /dav); Settings section 「CloudDrive2」 under 海报墙. Untested.
- 1.22.9–1.22.13 (builds 96–100, d0b1211): 字幕/音频 panel header like 更多设置; .strm playback; 115 低频扫描; per-source QPS 限制; new drives autoScan off (only starred folders). Untested.
- 1.22.14 (build 101, 24ae47f): BL sub-category 微电影 (BLSub.micro; auto by 微电影 in title/path or 短片 genre).
- 1.22.15 (build 102, f9b039e): Home taps no longer cancelled during 数据同步 (shelf rebuild throttled to 15 s while scanning).
- 1.22.16 (build 103, e53a317): long-press context menu uses fixed poster preview (tile snapshot floated around).
- 1.22.17 (build 104, e3624d4): long-press lifts tile in place (custom preview removed; it centred).
- 1.22.18 (build 105, fb4b083): cleanTitle drops dangling bracket after year cut (航海王 ( → 航海王); load-time fix for unmatched saved titles.
| 1.22.19 | 106 | 39f846a | Blu-ray/DVD ISO playback (IsoStream.swift: UDF via range reads, main m2ts via local proxy); 全部 header Button+path.append; home rebuild throttle also during enrich/dirScan |
| 1.22.20 | 107 | 7e70e1b | 中英混名 split only when tail is pure Latin original title (哆啦A梦 kept whole) |
| 1.22.21 | 108 | 5537e0f | MenuGate: home shelf rebuilds held while long-press menu open/dismissing; shelf swaps without animation |
| 1.22.22 | 109 | 0d2100a | cooler matching: buffered metadata publishes (4 s), enrich 4-wide, thermal back-off, ImageIO downsampled posters, no backdrop precache |
| 1.22.23 | 110 | e30af72 | posters retry while on screen (3/8/20/45 s), dedicated poster URLSession |
| 1.22.24 | 111 | — | 海报磁盘缓存 Caches/posters（预缩放 JPEG，重启后首帧直接显示）；启动时把最新 90 张海报+12 张横幅从磁盘预热到内存，再后台把缺的海报全部下载到磁盘；设置「存储与缓存」新增「海报缓存」一行 |
| 1.22.25 | 112 | — | 设置 › 海报墙 新增「海报保存质量」：省空间 300px / 标准 400px / 高清 600px / 原图（TMDB w780 原文件）；改质量会清掉海报缓存并后台按新质量重新下载 |
| 1.22.26 | 113 | — | 刮削并行（同时匹配 4 部、各季并行取、详情 6 路）；网络分通道：刮削 HTTP.metaSession、后台预存海报 bgSession（低优先级 2 连接）、屏幕海报/网盘/播放各自独立；单集缩略图兜底 单集图→横屏海报→竖版海报模糊铺底（缩略图加载失败也会退回）；设置里 CloudDrive2 换成「资源库」页（片数、重新扫描、刷新在线影视数据、缓存清除、文件源文件夹） |
| 1.22.27 | 114 | — | 首页「电视剧」下面新增「迪斯尼」分类（子分类 电影 / 电视剧 / 动漫）：TMDB 出品公司是 Walt Disney / Pixar / Disney Channel 等，或网盘路径含 迪士尼/迪斯尼/皮克斯/Disney/Pixar 的自动移进来；仅 Disney+ 播出的不算；长按或多选可手动移入移出 |
| 1.22.28 | 115 | — | 设置 › 资源库 › 「刮削日志」：记录扫库/匹配 TMDB/分集/海报下载/网络错误，可只看失败、一键分享、清空（Application Support/logs，约 1 MB 封顶，存储页有一行）；修 1.22.26 磁盘写入过多（diskwrites 报告 96 分钟 17 GB）：扫描/匹配时媒体库最多 30 秒存一次，内容没变不写；改完信息后详情页海报立即刷新 |
| 1.22.29 | 116 | — | TMDB 接口优先走 api.tmdb.org（国内更容易直连），超时/连不上自动退回 api.themoviedb.org，记住上次成功的域名（UserDefaults tmdb.apiHost）；图片仍是 image.tmdb.org。未编译 |
| 1.22.30 | 117 | — | 参考 OmniPlay 思路（自己实现）：刮削失败账本 ScrapeFailures（海报/剧照/匹配，自动连续失败 3 次不再自动重试，重新扫描按钮/刷新在线数据/清海报缓存清零，手动匹配绕过）；海报内存缓存 300 张/256MB，同一文件并发读盘合并、卡片离屏取消解码、坏文件删除重下；海报墙下一屏（≤240 张）低优先级预取，generation 作废旧预取；后台下载完成只刷新对应卡片（posterReady 通知）；取消「海报保存质量」设置，固定 TMDB w500 原文件 + 640px 解码（首次启动清一次旧海报重下） |
| 1.22.31 | 118 | — | OmniPlay 补缺（思路借鉴自写）：起播时播放链接在播放器初始化就开始解析（mpv/VLC 本来就不等图层）；播放进度变化只刷新「继续观看」一行、播放中不刷新首页；Resume.snapshot 整墙一次读进度、LibraryStore.item(id) 索引查找；ZhNames 中文名缓存（片名 translations、人名 also_known_as，无译名 30 天不重查，zh-names.json 计入数据请求缓存）。手动匹配不覆盖、下载先临时文件再改名为已有。未编译 |
| 1.22.32 | 119 | — | BL/迪斯尼/地区页「全部」改为按子分类一行行竖排（同首页），点「全部 · N」进子分类网格；BL 微电影识别加 TMDB 关键词 short film 和片长 ≤50 分钟（BL 电影自动补取一次片长，关键词标 #v5）。未编译 |
| 1.22.33 | 120 | — | 同步/刮削时首页「全部」点不进去：ItemGridView 不再监听媒体库每次发布，改为 2 秒防抖快照 + 缓存结果（排序/标签/多选变化才重算）。未编译 |
| 1.22.34 | 121 | — | 字幕/音频面板仿 VidHub：从右上角弹出、高度随内容；字幕一页列表（选择字幕：内封/外挂/副字幕/AI 字幕/搜索/导入；操作：显示设置/关闭字幕），子页自绘返回头（去掉系统导航栏的彩虹条）；音轨行 ✓+名称+灰色「语言 · 编码 · 声道」。字幕大小上限 300%，MPV 改用 sub-scale（ASS/内封样式字幕也会放大）。未编译 |
| 1.22.35 | 122 | — | 字幕/音频面板改回从右下角按钮处弹出（弹簧缩放动画）；新增左上角片源信息胶囊：起播时图标弹出→展开显示「4K HDR10 / HEVC 10bit 码率 | 沉浸声 / DD+ 5.1」→收回淡出（取代原顶部徽章）。未真机验证 |
| 1.22.36 | 123 | — | 首页大图改成海报比例（宽×1.42，最多屏高 66%），顶到状态栏下面不留灰条；标题 26 号、简介 2 行居中。未真机验证 |
| 1.22.37 | 124 | — | 首页大图按 VidHub 截图比例：可见高度 = 宽×1.47（最多屏高 72%），不再把状态栏那段算进高度。未真机验证 |
| 1.22.38 | 125 | — | 分类页右上角胶囊缩小：「选择」「全选」「完成」改成小图标（15pt），排序图标 14pt。未真机验证 |
| 1.22.39 | 126 | — | 去掉所有子分类页顶部的横向分类条；点货架「全部 · N」进子分类网格，左上返回回到货架。未真机验证 |
| 1.22.40 | 127 | — | 播放器：去掉顶部中间 Dolby 等徽章；片源信息胶囊放进画面内（避开黑边）；字幕/音频/设置面板缩小（宽 280，行高 44，字号 15）；面板从点击的图标处长出、收回到图标，图标打开时隐藏。未真机验证 |
| 1.22.41 | 128 | — | 迪斯尼子分类在「电影」下面加「动画电影」（自动：动画/动画电影类的非剧集归入；可手动移动）。未真机验证 |
| 1.22.42 | 129 | — | 首页电影/电视剧/其他计数改成和 设置›资源库 同一规则（已匹配电影 / 已匹配剧集 / 未匹配）。未真机验证 |
| 1.22.43 | 130 | — | 「短剧」改名「短剧漫剧」；短剧/漫剧/AI 剧/红果/ReelShort 等优先于迪斯尼等归入此分类（BL 文件夹里的仍归 BL）；文件路径也识别平台名；类型货架不再含短剧。未真机验证 |
| 1.22.44 | 131 | — | 本地 NFO 刮削（LocalNFO.swift）：TMDB 找不到时用文件夹里的 tvshow.nfo/movie.nfo + poster/fanart，负数 tmdbId 当已匹配；详情页版本长按「编辑信息/删除这个版本」，删网盘文件目前只支持本地和 WebDAV。未真机验证 |
| 1.22.45 | 132 | — | 收藏文件夹里的子文件夹星星显示为已收藏（继承），点一下只把该子文件夹的影片移出媒体库（removedSubs，再收藏可恢复）。未真机验证 |
| 1.22.46 | 133 | — | 同名剧不同年分开（同一剧名有多个年份时 key 加年份）；「剧名：副标题」不再截掉英文副标题；电影 上/中/下/Part N 分开（key :p<part>，标题后加部分）。未真机验证 |
| 1.22.47 | 134 | — | 115 播放改用 proapi chrome/downurl（M115.swift RSA+XOR），解决「文件大小超出限制」；失败再退回 webapi。未真机验证 |
| 1.22.48 | 135 | — | 同一季多文件夹版本（原声/国语）：SeasonVersions.swift，详情页季名旁版本胶囊→「选择第N季的版本」，只列所选文件夹的集；播放器下一集/列表跟随当前版本。未编译、未真机验证 |
| 1.22.49 | 136 | — | 115 黑屏：AVPlayer 加 AVURLAssetHTTPUserAgentKey；Remux 的 ffmpeg headers 去掉重复 UA；拿到链接后先 Range 探测，被拒/连不上直接显示错误（HTTP 码+域名）。未编译、未真机验证 |
| 1.22.50 | 137 | — | 115 CDN 403（no cookie value）：取 downurl 响应的 Set-Cookie 文件 cookie，与账号 cookie 一起带给 CDN；去掉 Referer；报错附服务器 message。未编译、未真机验证 |
| 1.22.51 | 138 | — | 115 播放：VLC 不能带 Cookie，115 一律走 MPV；AVPlayer 同时用 AVURLAssetHTTPCookiesKey 传 cookie。未真机验证 |
| 1.22.52 | 139 | — | 115：原文件打不开（报错、取链失败或 20 秒没打开）自动改播 115 转码 HLS（115.com/api/video/m3u8/<pc>.m3u8，选最高清晰度，AVPlayer）；MPV 记录 HTTP/网络错误并显示在报错里；其他源 45 秒没打开也会报错。未真机验证 |
| 1.22.53 | 140 | — | 115：取链/探测/HLS 请求每次用新的 ephemeral 连接，断连（-1005，5G 下复用已关闭连接）、超时自动重试；探测本身断网不再拦住播放，直接交给 MPV。未真机验证 |
| 1.22.54 | 141 | — | 播放器统一：苹果原生内核（mp4/mov、转封装 mkv、115 转码）改为 AVEngine 放进同一个 PlayerView，不再用系统 AVPlayerViewController，所以都有旋转、上滑下一集、面板；原生打不开自动交给 MPV/VLC。竖屏播放去掉中间的上一集/快退/暂停/快进/下一集按钮（双击暂停、上滑下一集）。原生内核暂不支持外挂字幕和画中画。未真机验证 |
| 1.22.55 | 142 | — | 横竖屏都去掉中间五个按钮（加载时中间显示转圈）；修首次打开横屏片变竖屏（换内核/下一集时旧页面 onDisappear 抢先把方向改回竖屏，switching 延迟 1 秒清除）；信息胶囊改在 X 的位置：X 隐藏→胶囊慢慢展开→收回成 X；苹果内核失败换 MPV 时提示原因。未真机验证 |
| 1.22.56 | 143 | — | 重封装打不开时报错带上 FFmpeg 原因（av_strerror）；去掉「苹果内核打不开…已换 MPV/VLC」提示，只写进 MPV 日志（用户要求）。未真机验证 |
| 1.22.57 | 144 | — | 本地 NFO 单集：同名 <episodedetails> nfo 填单集标题/简介/季集号；单集缩略图认 <视频名>-thumb/<视频名>/-landscape/-fanart 图和 metadata/<视频名>.jpg，各集各存一张（TMDB 没剧照的集也用本地图）；nfo 里 <uniqueid type="tmdb">/<tmdbid> 先走 TMDB.byId。季海报暂无显示位，未做。需重扫。未真机验证 |
| 1.22.58 | 145 | — | 播放页 UI 按用户截图重排：顶部 ‹ + 片名，右上画中画/设置；横屏左侧旋转+比例、右侧锁屏，底部进度条下 1.0x/选集 · −10/暂停/+10 · 音频/字幕；竖屏旋转/比例/音频/锁屏/字幕贴在画面两侧，底部 1.0x · −10/暂停/+10 · 选集。按钮改为无底板的平面图标。未真机验证 |
| 1.22.59 | 146 | — | 弹幕（Danmaku.swift）：设置 › 弹幕（显示弹幕、按文件哈希值匹配、编辑来源、透明度/尺寸/显示区域/行间距/轮廓/保护字幕区域/滚动速度）；来源页：远程源、DanDanPlay.net（AppId/AppSecret 存钥匙串，签名模式）、添加兼容服务器（检查连接/保存）。播放时 match→search 兜底→comment?withRelated，弹幕缓存 12 小时；播放页顶部弹幕开关。未真机验证，未编译验证 |
| 1.22.60 | 147 | — | 播放页 更多设置 加「弹幕」：展开显示 关闭 / 匹配到的各条弹幕（标来源，✓当前）/ 搜索…（全屏搜索页，默认「片名 S01E01」，按服务器→剧→集列出，点选即用并记住这个文件的选择）。更多设置里「上一集/下一集」「快退/快进」开关现在直接控制播放键两边的 ⏮⏭ 和 −N/+N。未真机验证，未编译验证 |
| 1.22.61 | 148 | — | 画中画（MPV）：小窗不再复制视图（回桌面后 Metal 停画，画面冻住只剩声音），改为用 mpv screenshot-raw 取解码帧缩到 960 宽喂给 PiP；VLC 仍复制视图。播放页左上角返回箭头改回 X（用户要求）。未真机验证，未编译验证 |
| 1.22.62 | 149 | — | 弹幕改用 Core Animation 渲染（每条一个 label 由 GPU 平移，暂停冻结图层、跳转清屏，时钟只做微调不再每 0.4 秒回跳），解决卡顿；去掉「按文件哈希值匹配」（用户要求）。未真机验证 |
| 1.22.63 | 150 | — | 分类页「移到分类」后，移走的影片立刻从当前分类消失（页面 ids 打开时固定，现按当前分类再过滤一次）。未真机验证 |
| 1.22.64 | 151 | — | 首页「其他」数字只算仍留在其他分类的未匹配影片；手动移到别的分类的按电影/电视剧计数。未真机验证 |
| 1.22.65 | 152 | — | 详情页「重新扫描文件」：走和扫描同一套匹配（nfo tmdbid → TMDB → 本地 NFO + 单集 nfo/缩略图），顺带重新列 metadata/ 子文件夹；顶部胶囊显示进度和结果（之前只试 TMDB，本地 NFO 剧会没反应）。未真机验证 |
| 1.22.66 | 153 | — | 新分类 Nickelodeon（首页排在迪斯尼下面），子分类 电影 / 电视剧 / 动画：TMDB 出品公司/电视网含 Nickelodeon、Nick Jr.、Nicktoons、TeenNick 等，或路径里有 Nickelodeon/尼克儿童 的自动归入（优先级在迪斯尼之后）；动画类（含动画电影）进「动画」。页面复用迪斯尼页（Groupings.Studio）。未真机验证 |
| 1.22.67 | 154 | — | 详情页 ⋯ 加「读取本地 NFO」：重新列文件夹后用 nfo/海报/单集 nfo/缩略图填充（有剧/片 nfo 或海报时本地优先，只有单集文件时保留原匹配只填单集），结果胶囊显示在剧情介绍上方，点一下展开说明后自动消失。新分类 CN卡通（排在 Nickelodeon 下面）：TMDB 出品方/电视网含 Cartoon Network、Cartoonito、Adult Swim 或路径含 Cartoon Network/卡通频道，子分类 电影 / 动画（电影进电影，剧集进动画）。Studio 子分类存储改为 lib.<studio>sub。未真机验证 |
| 1.22.68 | 155 | — | Nickelodeon 和 CN卡通 加子分类「动画电影」（排在电影后面）；「动画」只放动画剧集。Nick：电影/动画电影/电视剧/动画；CN卡通：电影/动画电影/动画。未真机验证 |
| 1.22.69 | 156 | — | 外挂字幕：MPV 的 sub-add 轨道没有标题，被当成内封、外挂列表显示「还没有」；现在临时副本保留原文件名（subs/<UUID>/<原名>），轨道名用文件名，带「外挂」标记的都归外挂。导入字幕改用 UIKit 从最上层控制器弹出文件选择器（原 .fileImporter 随字幕面板关闭失去宿主，弹出空白且无法���作）。未真机验证 |
| 1.22.70 | 157 | — | 详情页背景改为该片海报的毛玻璃（模糊 48 + ultraThinMaterial + 暗渐变，固定不随滚动），顶部海报下缘渐隐融入背景（原为渐变到纯色）。未真机验证 |
| 1.22.71 | 158 | — | Nickelodeon 改名「尼克频道」；首页迪斯尼 / 尼克频道 / CN卡通 三行标题改为 logo（Assets: logo-disney 白色、logo-nick 橙色、logo-cn 黑白方块带白底圆角，均取自 Wikimedia Commons），菜单和分类页仍用文字。未真机验证 |
| 1.22.72 | 159 | — | 文件源「搜索收藏」打开时不再自动爬取全部收藏文件夹（会连续列几百个文件夹，易触发网盘风控），只搜已有索引；右上角 ↻ 手动更新索引。未真机验证 |
| 1.22.73 | 160 | — | 不同部的电影被并进同一详情页（文件名年份不同本是两项，但都匹配到同一个 TMDB 后被 mergeDuplicateShows 合并）：版本长按改为「编辑这个版本的信息」，选了不同的影片时把这个文件拆成独立条目（lib.splitFiles: fileId→split:<fileId>，buildItems 认这个 key），不再改整页；搜索词默认取该文件名。未真机验证 |
| 1.22.74 | 161 | — | 分类页「选择/移到分类」时冻结列表（同步/补全时媒体库刷新会重建网格、滚回顶部），退出选择后再应用新数据；「读取本地 NFO」成功时清掉豆瓣简介/评分并标记不再查豆瓣、清掉手动匹配，让 nfo 的简介和图真正显示。未真机验证 |
| 1.22.75 | 162 | — | 单个文件夹重新扫描 / 详情页重新扫描 / 读取 NFO：只组装该来源（及该文件夹下）的文件来重建条目，不再每次把全库 9 万文件重建一遍（2026-11-29 按文件夹扫描时内存涨到 6.3 GB 被 jetsam）；其他来源的版本保留。未真机验证 |
| 1.22.76 | 163 | — | 搜索收藏：每输入一个字母都在主线程遍历几万个文件夹，打字很卡；改为 0.3 秒防抖 + 后台线程搜索，新输入会取消旧搜索。未真机验证 |
| 1.22.77 | 164 | — | 修 1.22.75 引入的问题：只重建单个文件夹时看不到同名剧的其他年份，「大长今 2003」和「大长今 2005」丢了年份合成一项；buildItems 先用媒体库现有 id（tv:<名>:<年>）补全年份表。合错的需重扫相关文件夹或全库扫描。未真机验证 |
| 1.22.78 | 165 | — | 首页菜单分成「只扫新增文件」（scan force:false，只列超过刷新间隔的文件夹）和「全盘重新扫描」；首页下拉改为只扫新增（原为全盘）；详情页下拉＝只重扫这部影片所在文件夹，顶部胶囊显示结果。未真机验证 |
| 1.22.79 | 166 | — | 媒体库搜索：结果原在 body 里对全库 9 万文件名逐个比对，每次按键和扫描期间每次刷新都在主线程重算，触发看门狗被杀（0x8BADF00D）；改为输入变化时防抖 0.3 秒、后台线程计算。另：2026-11-30 01:01 仍有 6.2 GB jetsam，内存问题未解决。未真机验证 |
| 1.22.80 | 167 | — | 扫描内存（jetsam 6 GB）：扫描中「边扫边显示」每 3 秒就把全部 9 万文件组装+重建一遍，改为 15 秒一次；buildItems 和 assemble 的逐文件/逐文件夹循环加 autoreleasepool（NSString/正则桥接产生的临时对象之前要等整轮结束才释放）。未真机验证，是否根治待观察 |
| 1.22.81 | 168 | — | 设置新增「元数据和封面」（自动下载元数据、本地元数据优先、显示 Logo、显示外部评分〔开启/仅电影/仅电视剧/关闭〕、评分源、缓存大小）和「系列与版本」（电影列表中显示系列、电影多版本合并、合并后默认选择版本、播放版本〔自动/询问/画质优先/流畅度优先〕）。MetaPrefs.swift。Infuse 里的内嵌海报优先、本地封面优先、电视剧系列、自定义系列等未加。未真机验证 |
| 1.22.82 | 169 | — | 详情页下拉/重新扫描：剧集再列一次剧集所在文件夹，并列出没见过的季文件夹（Season N / 第N季），新季的集能扫出来。「只扫新增文件」：所有没列过的文件夹、以及含子文件夹的文件夹都会重列（新文件夹一定能发现），已列过且未到期的末级文件夹跳过；文件源收藏和子文件夹长按都加了「只扫新增文件」；首页的只扫新增和下拉跳过 115（115 只在文件源手动扫）。未真机验证 |
| 1.22.83 | 170 | — | 降温/流畅度：全局背景 AuroraBackground 三个 blur(90–110) 光晕改为径向渐变 + drawingGroup；详情页背景改为后台一次性生成 160px 预模糊小图（NSCache 缓存），去掉实时 blur(48) 和 ultraThinMaterial；扫描时手机温度 serious 及以上暂停列目录。未处理：列表卡片 glassEffect、HomeView 整体重绘、省电模式开关。未真机验证 |
| 1.22.84 | 171 | — | 修 1.22.83 引入的布局错位：AuroraBackground 的光晕（680pt 框）放在 ZStack 里把页面撑宽，文件源列表被推出左边；改为放在 overlay 里并 clipped，不再影响布局。未真机验证 |
- 1.22.85 (172, 11-30): 下一集跨季、无集号时按文件名；字幕位置（双指上下拖动 / 设置滑块，MPV sub-pos）；「忽略字幕自带位置」(sub-ass-override force)；无可选内容时隐藏副字幕入口。未真机验证。
- 1.22.86 (173, 11-30): 重建时按文件 id 继承已有匹配（分组键变了也不掉进「其他」）。未真机验证。
- 1.22.87 (174, 12-03): 短剧漫剧分「短剧 / AI剧 / 漫剧」三个子分类（复用迪斯尼页样式；带「漫」或动画类型→漫剧，带 AI 标记→AI剧，其余→短剧；长按/多选可手动改）。未真机验证。
- 1.22.88 (175, 12-03): iPad 适配：首页大图和详情页顶部在 iPad 上用横版背景图、高度按窗口；搜索页海报固定宽度；iPad 隐藏转屏按钮及「跟随设备旋转/显示转屏按钮」设置（iPad 上不起作用）。未真机验证。
- 1.22.89 (176, 12-04): 多设备片库同步。可写网盘（115/WebDAV/CD2/SMB）根目录隐藏文件夹 .harkplayer 存本盘快照 library-snapshot.json.z（条目、匹配、文件映射、文件夹列表、收藏文件夹）；新设备添加同一网盘先读快照，不再扫描；播放进度和收藏/待看/已看只存主盘 user-state.json.z，按时间取新；写入 115 ≥10 分钟一次、其他 ≥3 分钟，扫描中不写；写不进退回本机。设置 › 多设备同步。115 上传用 sampleinitupload 网页接口。未真机验证。
- 1.22.90 (177, 12-04): 多设备同步扩展到账号型网盘：阿里云盘（需重新扫码以获得写入权限）、百度网盘、123 云盘、OneDrive、Dropbox、Box、pCloud、Yandex（SyncDrives.swift，CloudSyncIO：.harkplayer 内写 <base>.<毫秒> 新文件再删旧版本；账号 id 缓存 sync.uid.<源id>）。夸克（TV 接口只读）、光鸭（无上传接口）、Emby/Jellyfin 仍只存本机。写入 ≥5 分钟一次、查 ≥10 分钟一次。未真机验证。
- 1.22.91 (178, 12-04): 音乐功能第一期：媒体库右上角 ♪ 进入音乐页（专辑/歌手/歌曲/文件夹）；文件源长按文件夹「添加到音乐库」，所有网盘/WebDAV/SMB 递归扫音频（115 每个文件夹间隔 1.2 秒），Emby/Jellyfin 读服务器音乐库；按 歌手/专辑/01 歌名 推断标签，播放时读文件标签和内嵌封面补全；文件夹 cover.jpg 存本地；AVPlayer 优先（含杜比 E-AC3 全景声），APE/DSD/WMA/OGG/TrueHD 等或系统打不开时换 VLC；后台、锁屏、控制中心、耳机线控；顺序/列表循环/单曲循环/随机；迷你播放条和播放页、队列；看视频时音乐暂停。文件源里直接点音频文件也能播。未真机验证。
- 1.22.92 (179, 12-04): 音乐第二期：歌词（同名 .lrc → Jellyfin /Audio/{id}/Lyrics 或 Emby 外挂 lrc → 文件内嵌 USLT/©lyr），播放页点封面或「歌词」切换，当前句高亮、点句跳转，歌词缓存本机；收藏、最近播放（200 首）、歌单（新建/重命名/删除/排序/移除），长按歌曲或专辑可下一首播放、收藏、加入歌单、缓存；收藏/最近/歌单写进主盘 user-state（UserStateFile.music，Emby/Jellyfin 的歌只存本机）；无缝播放：AVQueuePlayer 预排下一首（系统解码格式，VLC 格式仍有间隙）；离线缓存到本机（Music/Offline，不进 iCloud 备份），缓存的优先本地播放，文件夹页可看大小和清空。未真机验证。
- 1.22.93 (180, 12-04): 音乐 MVP 收尾：全局迷你播放条（iOS 26.1+ 用 tabViewBottomAccessory(isEnabled:)，更早系统浮在标签栏上方；左右滑切歌，底部细进度线；MusicPresence 只发布「有没有在放」，根视图不跟进度刷新）；歌词手动滑动后 3 秒内不自动跟随，同一时间戳的第二行作译文双行显示；播放页显示真实音质（编码/位深/采样率/声道，读 AVAsset 格式描述，VLC 只显示扩展名）；曲库按来源拆成 Music/Tracks/<sourceId>.json + folders.json，后台读取、只重写变了的来源，自动迁移旧 music.json。未真机验证。
- 1.22.94 (181, 12-04): 音乐第三期：系统解不了的格式（APE/DSD/WMA/OGG/Opus/WV/TAK/DTS/TrueHD 等）和系统打不开的文件改走 MPV 纯音频实例（MPVCore(audioOnly:)，vo=null、gapless-audio、prefetch-playlist），下一首 append 进播放列表实现无缝（请求头不同则正常切）；MPV 起不来才用 VLC；MPV 音质显示编码/采样率/声道。专辑页多碟按「碟 N」分组。音乐搜索支持全拼和首字母（PinyinKey，后台建索引）。歌手页「常听」：本机播放次数前 5（plays 只存本机，不同步）。未真机验证。
- 1.22.95 (182, 12-04): 音乐第四期：逐字歌词（增强 LRC <mm:ss.xx>，当前行按 0.1 秒插值逐字点亮）；本地/服务器/内嵌都没有歌词时查 LRCLIB（先 /api/get 精确，再 /api/search 按时长±3 秒，优先时间轴歌词，存本地）；专辑没封面时自动查 iTunes Search（cn→us，专辑名和歌手都对得上才用），专辑菜单「在线找封面」手动选（替换已有），封面只存本机；音乐页右上角菜单可关掉在线歌词/自动封面。未真机验证。
- 1.22.96 (183, 12-04): 文件源 tab 顶部分「影视 / 音乐」两栏，音乐栏按类型列出音乐库文件夹（点开浏览，长按重新扫描、改类型、移除）；文件源长按文件夹「添加到音乐库」改为子菜单「目录里的内容」：音乐 / 有声书 / 播客 / 环境音（MusicKind，旧文件夹当音乐）；音乐页顶部按类型切换，有声书和播客每个子文件夹一本、按文件名自然顺序、记住每集进度（Music/resume.json，只存本机），「继续听第 N 集」，可标记已听完/未听，播放时强制顺序；环境音单曲循环（临时改模式，回到音乐还原）；专辑/歌手/歌曲只算音乐类型；自定义歌词/封面接口（音乐页右上角菜单，地址可写 {title}{artist}{album}{duration}，可加 Authorization，先查自定义再查 LRCLIB/iTunes，「在线找封面」里排第一个，带测试按钮）。未真机验证。
- 1.22.97 (184, 12-04): 修 1.22.96 编译错误（MusicExtras importState 的 localOnly 改为局部函数，避免逃逸闭包捕获非逃逸参数）。未真机验证。
- 1.22.98 (185, 12-04): 扫描音乐时读取文件自带标签（新文件 MusicTags.swift）：ID3v2（含 v2.2/2.3/2.4、GBK/GB18030 旧编码）、FLAC Vorbis 注释和内嵌图片、M4A/WAV 等交给系统读；只用 Range 读文件开头，封面大时补读，最多 8 MB，同时读 3 首；读到标题、歌手、专辑、专辑艺人、音轨号、碟号、年份、时长、内嵌封面（内嵌封面优先于文件夹里猜的图，手动选的封面不动）；专辑按专辑艺人归属，没写专辑艺人时同专辑过半是同一歌手就归给他；115 不批量读（风控），Emby/Jellyfin 用服务器标签；音乐库文件夹长按新增「重新读取标签」。文件夹名解析：去掉「2.」序号和末尾日期（取年份），跳过「专辑」「单曲」等分类文件夹名，音乐库文件夹本身可当歌手名。专辑页、歌手页、播放页重做（MusicPages.swift）：封面大图渐变背景、封面主色背景、专辑页年份·首数·总时长、随机/播放/收藏整张专辑、卡片列表带来源；歌手页大图、最新专辑卡片、常听歌曲和专辑横排（各有查看全部）；播放页按封面亮暗切浅色/深色、粗进度条、音质标签、剩余时间、系统音量条、AirPlay 输出选择、来源网盘。未真机验证。
- 1.22.99 (186, 12-04): 音乐主页重做（MusicHome.swift）：顶部分类标签改成视频首页样式（选中显示图标+名字）；音乐页新增「主页」标签并默认打开：3D 封面轮播（常听专辑在前）+ 随机播放/全部播放、继续听（最近播放 12 首，两行横滑）、收藏（我喜欢的 + 歌单）、听歌排行（本周/本月/今年/全部；歌曲/艺术家/专辑；前三领奖台、展开前 20 名、新上榜对比上一周期；本机播放记录，新增 playLog）、常听艺术家、最近添加专辑（MusicTrack 新增 added，旧数据按扫描顺序）。去掉参考图里的「开始听」。电台没做（App 里没有电台来源）。未真机验证。
- 1.23.249 (436): 电子书主页换成「阅」样式 — 主页（当前阅读、阅读目标：今日分钟/连续天数/本周/年度，书库 6 本 → 显示更多）+ 书库页（搜索、全部/在读/未读/已读完、网格/列表）。阅读时长本机记录（ReadGoals）。阅读页：顶部胶囊栏（返回/书名作者/搜索/⋯）、底部工具面板（上一章/进度/下一章，目录/夜间/听书/书签/设置）、听书中小条、听书页（封面/当前句/±15/上下章/倍速/字号/定时/声音）。声音页、阅读外观保持现状。
- 1.23.0 (187, 12-05): 电台（MusicRadio.swift）：音乐页分类标签加「电台」；电台首页大卡（上一台/播放/下一台，n/总数）+「我的电台」网格；管理页：搜索、批量添加（台名,地址 或 M3U 文本）、添加电台、添加订阅（M3U 链接，下拉刷新、左滑更新/删除）、从文件导入 M3U、按名称排序、设为首页电台、重命名、编辑排序删除。播放走 MusicPlayer.loadRadio（AV，失败转 MPV），不记播放次数/不找歌词。没做「新建文件夹」。未真机验证。
- 1.23.1 (188, 12-05): 修读标签卡死闪退：以前每读到一首就替换整个 tracks（8000+ 首时每首触发全库重建、拼音重算、界面刷新，并在主线程解码大封面），改为后台用 ImageIO 把封面缩到 600px，每 400 首或 15 秒批量写回一次；单首 applyTags 也改为一次性替换。未真机验证。
- 1.23.2 (189, 12-05): 音乐读标签改用 TagLib（CXXTagLib 2.3.2，SFBAudioEngine 读标签用的同一个库，按 MPL-1.1 静态链接；未引入 SFBAudioEngine 整包以避开 LGPL 静态链接）。只用 Range 取文件头 / 尾部 / moov，不支持 Range 立即停；GBK/Big5 乱码兜底；同名图片 > 文件夹封面 > 内嵌封面；读标签低优先级、并发 2。含 1.23.1 的读标签卡死修复。未编译、未真机验证。
- 1.23.3 (190, 12-05): 音乐顶部分类标签可长按拖动换位置（顺序存本机 musicChipOrder）；导航栏标题跟着选中的分类变（音乐 / 电台 / 有声书…）。未编译、未真机验证。
- 1.23.4 (191, 12-05): 音乐多选删除源文件（专辑/歌曲/文件夹视图，右上菜单进入）。115（rb/delete，每批100、间隔3秒、失败即停）、阿里云盘、百度、123、OneDrive、Dropbox、Box、Yandex、pCloud 只进回收站；本机/WebDAV/CD2 永久删除；夸克、光鸭、SMB、Emby/Jellyfin 不支持。成功后移出曲库并清缓存/封面/歌词缓存、收藏歌单同步去掉；正在播放的先切走。未编译、未真机验证。
- 1.23.5 (192, 12-05): 播放页「…」加「前往艺术家」「前往专辑」（在播放页上弹出该页面）和「刮削元数据」（手动，iTunes Search 选一条写入，metaManual 后读标签不再覆盖；可选同专辑一起改）。不自动刮削，平时以文件标签为准。未编译、未真机验证。
- 1.23.6 (193, 12-05): 刮削加 MusicBrainz + Cover Art Archive，候选按标题/歌手/专辑/时长打分，时长对不上标「不确定」不自动套用；专辑页「刮削整张专辑」（逐首、MusicBrainz 每秒 1 次、过热暂停、多数票统一专辑名）；在线元数据/封面/歌词全部改为点了才查（去掉自动找封面、自动在线歌词）；CUE 整轨分割（GBK 兜底，虚拟分轨，AV/MPV/VLC 按起止播放，同文件相邻分轨不重载）；ReplayGain（曲目/专辑/关闭，TagLib 读 REPLAYGAIN_*，系统解码只能衰减）与淡入淡出（关/1–8 秒）。未编译、未真机验证。
- 1.23.7 (194, 12-05): 音乐首页顶部轮播改成 Cover Flow（中间正对、两侧 62° 斜叠、倒影；点两侧先转到中间，点中间进专辑）。未编译、未真机验证。
- 1.23.8 (195, 12-05): 专辑页、歌手页往下滑时背景渐变为封面毛玻璃（预模糊 96px 小图，只随滚动改透明度）。未编译、未真机验证。
- 1.23.9 (196, 12-05): 撤回 1.23.8 的毛玻璃背景（用户说现有效果已经是了，不用改）。
- 1.23.10 (197, 12-05): 去掉音乐页顶部搜索栏；在媒体库停在音乐页面（含专辑/歌手等子页）时，右下角搜索换成只搜音乐库（歌曲、专辑、歌手、有声书/播客/环境音，MusicSearch.swift）。未编译、未真机验证。
- 1.23.11 (198, 12-05): 音乐主页「收藏」卡片在「我喜欢的」后面加 专辑 / 歌手 / 歌单 / 文件夹 四个入口，点了切到音乐页对应标签。未编译、未真机验证。
- 1.23.12 (199, 12-05): 去掉音乐页顶部分段标签；收藏卡片补「歌曲」入口；子页面顶部「‹ 主页」返回。未真机验证。
- 1.23.13 (200, 12-05): 长按歌曲/专辑加「删除歌曲（源文件）」和「多选」；专辑页、歌手页、歌手全部歌曲页支持多选删除源文件，右上角 … 也有；刮削元数据界面按截图重做（刮削内容开关、自动刮削、手动搜索、每个源结果上限；结果页含 LRCLIB / 歌词 API / Apple Music / MusicBrainz，底部搜索）。未编译、未真机验证。
- 1.23.14 (201, 12-05): 刮削界面对齐截图：搜索框改系统默认位置（iOS 26 在底部），去掉「同专辑一起改」开关、说明文字和时长差标签（只改这一首）。未编译、未真机验证。
- 1.23.15 (202, 12-05): 移除音乐文件夹时立刻停止它正在进行的扫描 / 读标签（removedFolders + stopped 检查，不再写回）。未编译、未真机验证。
- 1.23.16 (203, 12-05, f5f8b9e, CI 47440359364 已出 IPA): 有声书和音乐分开。新增 Audiobook.swift：书的「…」菜单（分享、跳过片头片尾、继续、标记已听完、收藏、加歌单、保持离线、在首页显示、归档、标记为音乐、编辑标签、换图片、删除缓存、清除位置、删除文件/删除源文件）；有声书首页改为继续收听/新增有声书/书架；有声书播放页按截图重做（语速、定时、书签、目录、右下角文字稿）；播放页「…」加编辑标签/前往这本书/这本书信息/睡眠定时/播放速度；文字稿用 Speech 本机识别（先缓存，50 秒一段）；扫描时有声书第一层子文件夹是一本书，下面的季/卷文件夹合并（disc = 季号），读标签和重扫不再拆书。未真机验证。
- 1.23.17 (204, 12-05): 有声书首页 ··· 加「继续读取标签」、首页下拉=继续读取标签（只读没读过的，跳过 115/Emby）；有声书播放页 ··· 加「读取标签」（只读这本书）；播放页改成一屏放下，封面和右边章节信息上下居中，背景改为当前封面毛玻璃（白字）；音乐库直接加书文件夹时（下面是 Season 1 / 1 / 第一季）书名用库文件夹名。未编译、未真机验证。
- 1.23.18 (205, 12-05): 有声书页右上角菜单只放有声书的：继续读取标签、重新扫描有声书文件夹、默认播放速度、自定义封面接口（去掉随机播放音乐、ReplayGain、淡入淡出、歌词接口、多选删除）；有声书页显示读取标签结果。未编译、未真机验证。
- 1.23.19 (206, 12-05): 有声书播放页找书改用曲库里这首现在的分组，找不到用播放队列，全书进度和剩余时间总能显示；当前章节数字 52→40；播放暂停按钮 78→62，快退快进 30→26。未真机验证。
- 1.23.20 (207, 12-05): 有声书文字稿生成完同时写 txt 到 Documents/文字稿/<书名>/<章节>.txt（文件 App 可见）。未真机验证。
- 1.23.21 (208, 12-05): 有声书播放页内嵌文字稿：生成中顶部胶囊显示进度，点「文字稿」封面区换成文字稿（进度/查看详情/停止，生成好后滚动跟随、点句跳转）。未真机验证。
- 1.23.22 (209, 12-05): 文字稿另存格式改为 .lrc（[mm:ss.xx] 时间戳 + ti/al/ar 头）。未真机验证。
- 1.23.23 (210, 12-05): MusicCover 固定正方形框+overlay 裁切，竖版海报不再撑高书架格子。未真机验证。
- 1.23.24 (211, 12-05): 音乐⇄有声书单张/单本标记（BookPrefs.asBook + KindMarkButton，长按专辑/单曲/单集、专辑页和书页右上角菜单都有）；有声书单集长按「编辑标签」（TrackEditSheet，标题/演播）；books.json 解码兼容缺字段；文件夹套文件夹时同一文件只归最里层文件夹（ownerMap），扫描父文件夹跳过已单独添加的子文件夹，修音乐/有声书互串。未真机验证。
- 1.23.25 (212, 12-06): 歌手页仿 Apple Music（顶部大图融进鲜艳主色、名字左下+播放/随机圆钮、热门歌曲/专辑/单曲·EP 分段胶囊，≤6 首算单曲/EP）；播放页歌词全屏（封面大图在上融进主色、30pt 粗体左对齐、离当前句越远越淡越糊、滑动时不糊、控制区 4 秒自动收起点一下出来）。未真机验证。
- 1.23.26 (213, 12-06): MV。「音乐」类型文件夹里的视频文件单独存为 MV（MusicStore.mvs，mvs.json，不进歌曲/专辑统计）；歌手/歌名按「歌手 - 歌名」文件名和文件夹推断，MP4/M4V/MOV 读标签（115 不读）；同名图片当缩略图；歌手页加「音乐视频」分段，音乐主页收藏卡片加 MV 入口（tab 6）；点开用视频播放器放并暂停音乐（MusicVideos.swift）。需重新扫描音乐文件夹才出现。未真机验证。
- 1.23.27 (214, 12-06): 修音乐跑进有声书书架且一首一本（IMG_4870）：ownerMap 改为同一文件归文件数少的文件夹（有的网盘 path 不完整，按层级会判错）；bookify 作者只从文件夹名推断，不再用文件名「歌名 - 歌手」左边当作者。已扫的数据需重新扫描该文件夹。未真机验证。
- 1.23.28 (215, 12-06): 长按菜单乱跳（录屏 08-57-59）：播放进度移出 MusicPlayer 的 @Published 到 MusicClock（只有 MusicClockView / LyricsPane / TranscriptFollowView 观察），MusicResume 每 5 秒的定时保存不再通知界面——锁定规则写在 MusicClock.swift 顶部。音乐专辑长按 MusicAlbumMenu（播放/随机/编辑标签/刮削整张/相册换封面/在线找封面 + 原 TrackMenu）；单曲长按加「编辑标签」「刮削音乐」（MusicEditCenter + MusicEditHost 统一弹 sheet）。文字稿：30 秒一段、按词时间戳拆成一句一句、识别 90 秒超时+失败重试一次（以前卡住就停），播放页像歌词一样说到哪句亮哪句并自动跟随。旧文字稿需「重新生成」。未真机验证。
- 1.23.29 (216, 12-06): 每次启动都「补全分类 剩余 100 多」：TMDB 没有类型的片子 genres 一直是 nil 被反复重查，现在写成空数组算已补全；TMDB 查不到详情的片子记入 UserDefaults enrich.failed，7 天内跳过（同批有成功才记，避免没网时误记）。未真机验证。
- 1.23.30 (217, 12-06): 补全分类：TMDB 取不到详情的片子不再过期重查（enrich.failed 永久），进详情页时 enrichOnDetail 再取一次、每部只一次；新增自动扫描（AutoScan.swift，设置›媒体库，关闭/30分钟–24小时，影视 scanNewOnly + 音乐文件夹逐个扫，跳过 115，启动 10 分钟内不扫，只在前台）；有声书播放页点封面切到文字稿，进度显示一位小数+已识别句数；有声书书架 iPhone 每行 4 本（iPad 6）；音乐歌词页进入即收起控制区成完整歌词界面。未真机验证。
- 1.23.31 (218, 12-06): 歌词页上方留 30% 给封面、歌词不遮封面，控制区不再自动收起（点封面区切换）；所有「刮削音乐（在线匹配）」改为「刮削元数据」，播放页菜单去掉重复项；歌手页分段条换成玻璃条（glass + matchedGeometry）。未真机验证。
- 1.23.32 (219, 12-06): 点歌词直接整页歌词（不带播放器，点上方封面区才叫出控制）；整页歌词从封面下方（46%）开始，不挡封面；音乐播放页背景改为放大封面毛玻璃（blur 50 + 黑 32%），字统一浅色。未真机验证。
- 1.23.33 (220, 12-06): 专辑归并（MusicGrouping.swift）：同文件夹（含 CD1/Disc 子文件夹）专辑名归一相同即合并、合辑标记/歌手分散→群星、专辑艺人补齐、专辑名归一（空格/全半角/碟号后缀/繁简）、MusicBrainz 专辑 ID 分组、同文件夹老编码（GBK/Big5）统一重试、专辑多选「合并为一张」（UserDefaults music.albumMerge）、启动时对已有歌曲重算并迁移 BookPrefs/收听位置到新 key。TagLib 桥接新增 compilation / mbAlbumId。MusicTrack 新增 compilation/mbAlbumId/dir/groupKey/groupArtist/groupTitle/groupAuto（可选，旧数据兼容）。未真机验证。
- 1.23.34 (221, 12-06): 迪斯尼/尼克/CN 分类补全：后台补拉缺 net: 的 TMDB 制作公司/频道/合集（LibraryStore.backfillStudios，3 并发，发热暂停，studios.failed，标记 #net1）；Emby/Jellyfin Studios → meta["studios"] 当 net:；迪斯尼名单加 muppets studio/disneynature/touchstone/hollywood pictures/walt disney studios，布偶系列（含 1979/1981 老片）归迪斯尼，Fraggle/芝麻街除外；CN 加 williams street；TMDB 合集过半归某厂牌则整合集归它（Groupings.refreshCollections）。手动分类仍最优先。未真机验证，未出包。
- 1.23.35 (222, 12-06): 移除音乐库文件夹 / 删除文件源时，歌一起移出曲库并清本机缓存、歌词缓存、没人用的封面，收藏/歌单/最近播放去掉，正在播放的队列拿掉；外层文件夹里的同一文件也去掉；启动时清理文件源已不存在的音乐文件夹和孤立的歌（钥匙串读成功才清）。未真机验证。
- 1.23.36 (223, 12-06): 音乐页电台后面加「播客」：搜索 Apple 播客目录或粘贴 RSS 订阅，单集在线播放、记进度、按顺序播（MusicPodcast.swift）；网盘播客不再显示、添加文件夹不再有播客选项。影视首页迪斯尼上面加「漫威」（logo，子分类 电影/动画电影/电视剧；Marvel Studios/Entertainment/Animation/Television 出品或路径含漫威/Marvel，优先于迪斯尼）。未真机验证。
- 1.23.37 (224, 12-06): 百合和泛 LGBTQ 影片自动归 BL（TMDB 关键词、豆瓣「同性」不再排除百合、路径 GL/百合剧/同性/同志/拉拉/跨性别/queer/yuri 等，「百合」只认文件夹名；Emby/Jellyfin Genres/Tags；后台补拉一并拉关键词 #kw1）。CN卡通 加「电视剧」子分类（电影/动画电影/电视剧/动画，和尼克一致），CN 真人剧（非动画）自动归电视剧，长按子分类菜单可选。只提交未出包，未真机验证。
- 1.23.38 (225, 12-06): 扫描边扫边出现（新片读到即显示，不再等匹配；约 4 秒发布一次，大库 8 秒、发热 15 秒；屏幕上的先匹配；未匹配标「匹配中」；文件夹重新扫描 / 只扫新增每 5 秒合并一次）。所有长按菜单锁定不乱跳：MenuGate.swift 统一锁，全 App .contextMenu 换成 .lockedContextMenu；菜单开着时片库后台刷新（TMDB/豆瓣/厂牌补拉、边扫边显示、读标签写回、分类变更通知）先压住，关掉再生效；分类列表页（ItemGridView）同样冻结。未真机验证。
- 1.23.39 (226, 12-06): 详情页：详情落盘（Caches/tmdb-details，30 天）；本地 NFO / 未匹配时用文件名 tmdbid 拉详情，失败重试；进页先同步套用缓存的底色、模糊背景、详情和标题图（LogoImage），标题区固定 110 高不跳；高清海报只换图不重算底色；最新 200 部后台预存。风格胶囊不换行可横滑。媒体信息：播放时 MPV 实际轨道写回、115 不主动探测、码率估算、空的音频/字幕卡隐藏、文件名多解析 480p/10bit/Remux。迪斯尼「动漫」改名「动画」。未真机验证。
- 1.23.40 (227, 12-06): 收藏名为「音乐」「有声书」的文件夹改进音乐库（文件源 › 音乐，有声书、广播剧归有声书），不进影视；旧收藏自动迁移并移出影视媒体库。系统按钮中文化：Info.plist 声明 zh-Hans，EditButton 换成中文「编辑/完成」。长按菜单再加一层冻结：菜单开着时 MenuFreeze（Equatable）不重算菜单内容，修「移到分类」菜单滚回顶部、闪动。漫威、迪斯尼、尼克、CN 子分类统一为 电影 / 动画电影 / 动画 / 电视剧（漫威新增「动画」，动画剧集归动画）。未真机验证。
- 1.23.41 (228, 12-06): 首页「最近添加」改名「最近更新」，改成横版剧照卡片（16:9），下面片名和「年份 · 类型」（按用户参考图，WideTile）。品牌入口：「最近更新」下一排可横滑 logo（迪斯尼、布偶、史努比、漫威、尼克、CN、Netflix、HBO、DC、梦工厂、吉卜力，无内容隐藏），取代首页漫威/迪斯尼/尼克/CN 四排；点进品牌专属页（顶部 logo + 品牌色渐变、8 张大海报、电影/动画电影/动画/电视剧四排）；新增 7 个品牌识别（TMDB 出品公司/平台、关键词、Emby Studios、路径、合集），优先级 IP > 频道 > 片厂 > 平台，布偶从迪斯尼移到布偶；长按菜单覆盖 11 个品牌。新 logo 取自 Wikimedia Commons（授权未核对）。未真机验证。
- 1.23.42 (229, 12-06): 品牌专属页 logo 改放导航栏标题位置（同短剧漫剧标题那一行），大海报顶到最上面。未真机验证。
- 1.23.43 (230, 12-06): 「最近更新」横图缩小（宽 200→168，iPad 280→240）；品牌 logo 一排紧跟在「最近更新」下面。未真机验证。
- 1.23.44 (231, 12-06): 主页「电视剧」地区子分类改为 全部/国产/港台/美剧/英剧/日剧/韩剧/泰剧/其他（空的隐藏；手动 > TMDB 产地 > 原始语言 > 路径；长按可改地区）。新增 Disney+ 品牌（logo 排第二）：Disney+/Hulu/FX 的剧、Hulu Originals/FX Productions、路径 Disney+/Disney Plus/Hulu；真人剧不归片厂迪斯尼，IP 品牌仍优先。专属页同样四栏。logo 取自 Wikimedia（转白色，授权未核对）。未真机验证。
- 1.23.45 (232, 12-06): 品牌 logo 排最前加「短剧」入口（红果/河马/麦芽/九州斜切拼合，品牌色+文字字标），点进现有「短剧漫剧」页；无短剧内容时隐藏。未真机验证。
- 1.23.46 (233, 12-06): 修三处：①同一 TMDB id 合并加条件（电影/剧集不混；年份差 2 年以上不合，剧集季不重叠除外；两边无年份且片名不同的电影不合）——「其他」里的片匹配后不再被并进别的条目消失，同名不同年的动画/剧/电影不再挤一页；重建时借用旧匹配也按同样条件。②收藏整个网盘（根目录）不再自动把全盘加进影视媒体库扫描；从「文件源 › 音乐」进去的文件夹，收藏只进音乐库；音乐库文件夹在影视扫描中跳过（MusicDirs）。未真机验证。
- 1.23.47 (234, 12-06): 刮削优化：TMDB 搜索取前 10 个候选打分（片名相似度含原名/繁简、年份差、类型、动画/真人线索、热度），不再直接取第一个；兜底搜索（去年份/换类型）年份差 ≥2 不要；剧集用本地季/集数核对 TMDB 分季集数（支持绝对集号）；动画/真人线索来自路径关键词，看不出时按同文件夹已匹配条目投票；分数不够时用豆瓣联想的原名/年份、动画用 Bangumi 原名再搜；没把握的进首页 ⋯ 「待确认匹配」，列 3 个候选点选（等同编辑信息，重扫保留）。搜索缓存换 v2 键。时长核对未做（文件没有时长数据）。未真机验证。；另修音乐封面乱套：散装文件夹里的 cover.jpg / 唯一一张图不再套到不同专辑的歌上（coverFolder 标记，标签自带封面优先替换；启动时清掉被不同专辑共用的文件夹图，重新读取标签后换成歌曲自带封面）。；长按菜单滚回顶部：lockedContextMenu 连挂菜单的格子一起冻住（外层 MenuFreeze），菜单开着时格子不重绘。长按菜单机制已锁定，非用户要求不改。；音乐菜单统一排序（TrackMenu 一处定义，专辑长按、专辑页/歌手页/全部歌曲 ⋯、单曲长按、播放页 ⋯、有声书单集都用）：播放 → 收藏·歌单·缓存 → 前往 → 编辑标签·刮削·封面 → 多选·移到有声书 → 删除（红色最后），分组之间有分隔线；有声书单集不再出现两个「编辑标签」。；新网盘保存后先「选择目录」（DriveFolderPicker.swift，按用户录屏：圆圈勾选、目录里的内容胶囊 影视/音乐/有声书/环境音、底部已选胶囊 + N 个目录已选择 + 清除全部、取消/完成），「已添加的网盘」长按/左滑也有「选择目录」，完成时影视进收藏+媒体库、其余进音乐库。
- 1.23.48（235）：文件夹类型（FolderTypes.swift）：收藏星标旁的类型胶囊（影视类型 自动/电影/动画电影/电视剧/动画/综艺/纪录片/演唱会/短剧 + 归属 BL/品牌，或音频 音乐/有声书/播客/环境音），选完跳到文件源对应分段；收藏文件夹里的子文件夹和文件都显示实心星（含音乐库文件夹）；分类优先级 手动 > 文件夹规则 > 自动；指定电影/剧集时刮削只搜对应类型，改动后对不上的片自动重新匹配（不含 115，最多 30 部）；选择目录页用同一套菜单；播客重新可选。未真机验证。
- 1.23.49（236）：歌手中英文名合并（MusicArtistAlias.swift）：别名表，歌手列表/歌手页/MV 按主名归并；自动用 Apple Music 中国区查拉丁名歌手的中文名，库里有同名中文歌手才合并（每名只查一次，间隔 3 秒）；歌手页 ⋯ 可手动合并 / 拆开。未真机验证。
- 1.23.50（237）：音乐/有声书文件夹（含子文件夹）的扫描只交给音乐库、提示只在对应页显示（MusicStore.owner/activeKind，Library.rescanDir 分流）；媒体信息内封+外挂字幕一起列；有同目录外挂字幕不走 AVPlayer、AV 下导入字幕切 MPV、外挂下载失败提示；播放器「从网盘导入」字幕（CloudSubPicker.swift）；详情页 ⋯、首页 ⋯、文件源文件夹长按、海报/继续观看长按、播放器字幕面板按组整理。含 1.23.49。未真机验证。
- 1.23.51（238）：首页去掉「短剧漫剧」一排（顶部品牌行已有短剧入口）。未真机验证。
- 1.23.52（239）：歌手合并扩展：简繁体/大小写/标点、括号里的另一个名字（아이유 (IU)=IU=아이유）本机合并；按文字去 kr/jp/cn/tw/us 区 Apple Music 查 artistId，名字对得上才记，同一 artistId 合并。主名优先中文简体。未真机验证。
- 1.23.53（240）：音乐专辑系列——Pt./Part/Vol./EP./第N期/N회 分期专辑合成「系列」卡（MusicSeries.swift），按季（Season/시즌/第N季/末尾数字）分组，系列页可整季播放；⋯ 开关「分期专辑合成系列」、长按「不合并这个系列」。搜索和多选不合并。未真机验证。
- 1.23.54（241）：品牌页——电影/动画电影一行和「全部」按 TMDB 系列合并（跟随「电影列表中显示系列」）；电视剧改叫「剧集」，再分出 综艺真人秀/脱口秀/纪录片/少儿 平级行（Groupings.tvKind，TMDB+豆瓣类型，文件夹类型 综艺/纪录片 直接归行）；剧集「全部」按地区分（同主页电视剧规则），长按可改地区。动画不拆。未真机验证。
- 1.23.55（242）：首页品牌 logo 排——短剧入口换成用户给的深色图（brand-duanju，铺满卡片，去掉「短剧」字）；尼克橙底白字、DC 蓝底白字、Netflix 黑底红字、布偶白字（Studio.cardBg / cardWhite，模板渲染白色剪影）。未真机验证。
- 1.23.56（243）：修首页 logo 排少了布偶（及其他品牌）——文件夹只设了类型、没设归属时，Groupings.category 直接返回类型，抹掉了自动识别的品牌（1.23.48 起）。现在先认自动品牌，类型只管品牌页子栏；短剧类型除外。未真机验证。
- 1.23.57（244）：播放页音轨/字幕/更多设置面板一律靠右、上下居中，变窄（横屏 240）、字号 13、行高 36、最高七成屏；内封/外挂字幕合并为「字幕」一个列表；网盘导入字幕「上一层」右边加搜索（只筛当前文件夹，不额外请求）。未真机验证。
- 1.23.58（245）：所有点按打开的 Menu 改为 LockedMenu（LockedMenu.swift，照搬 lockedContextMenu：打开时 MenuGate.opened/closed，按钮与内容包 MenuFreeze），18 个文件 48 处。未真机验证。
- 1.23.59（246）：TrackMenu（专辑 ⋯、单曲/单集长按、歌手/全部歌曲 ⋯）和 BookMenu（有声书 ⋯、长按）加「重新读取标签」；MusicStore.readTags(tracks:title:) 只读这些文件，115/Emby 跳过。未真机验证。
- 1.23.60（247）：文件源右下角 ＋ 改为「添加来源」玻璃面板（AddSourceSheet.swift）：已添加的网盘 / 文件服务器 / 媒体服务器 / 网盘（下钻「连接网盘」），每行带登录方式小字。未真机验证。
- 1.23.61（248）：文件夹归属为片厂/平台/频道（如迪斯尼）时，里面自动识别的具体 IP（布偶、史努比、漫威、DC）仍归 IP，修布偶 logo 仍消失。未真机验证。
- 1.23.62（249）：音乐地区分类（MusicRegion.swift）：主页「地区」横排（华语/国语/粤语、K-Pop、J-Pop、T-Pop、V-Pop、欧美、拉丁、印度、动漫歌曲、其他，空的隐藏），地区页分歌手/专辑/歌曲；判定 手动 > 流派标签 > 文件夹路径 > 文字 > 已查到的 Apple Music 流派 > 拉丁默认欧美；歌手页/专辑 ⋯「修改分类」；读标签新增 genre（TagLib/ID3 TCON/Vorbis GENRE）。未真机验证。 另含：专辑封面匹配改进（MusicCoverSearch.swift：清洗歌手「X - 文件夹名」与专辑名、歌手别名核对、自定义接口+iTunes+Deezer+Cover Art Archive 并发最多 6 张标来源尺寸、单曲原专辑兜底、歌手照片、生成封面并作无封面默认、从相册选、同文件夹图片（115 不支持）、可编辑搜索词重搜）；专辑歌手显示去掉「 - 文件夹名」；Player/ci/build-local.sh 本地出包脚本。 已出包（CI 47737400983，481fa23）。
- 1.23.63（250）：扫描发烫/卡修复（依据 12-07 cpu_resource 报告：ScanCenter.assemble → LocalArt.tag 占 CPU 100%；退出时 Groupings.refreshCollections → autoBrand 在主线程）。LocalArt.prepare 每个文件夹只算一次 nfo/海报/图片（原为每个视频过滤整个文件夹并 JSON 编码，平方级）；合集归厂牌计算移到后台线程，扫描中防抖 20 秒。未真机验证，未出包。
- 1.23.64（251）：启动慢：片库 library.json 改后台读取（LibraryStore.loaded / waitLoaded，读完前不写盘，扫描/补全/同步先等读完），首页读取中显示骨架占位（HomeSkeleton），海报预热推迟到首页出来后；启动画面由白色改为深色底 + 图标（Info.plist UILaunchScreen，LaunchBG/LaunchLogo）。音乐：播放时读到的标签不再把专辑名/歌手抄给同组未读标签的歌（散装文件夹整组被改成一张专辑的根因），只补同子文件夹同专辑名的封面；标签变了重新归并；「前往专辑/艺术家」用曲库最新数据；单曲编辑标签补专辑艺人、年份、碟号、流派。已被抄错的歌需对该文件夹「重新读取标签」恢复。未真机验证，未出包。
- 1.23.65（252）：音乐首页改版（用户 2026-12-07 21:50）：封面 3D 轮播（两侧缩小倾斜渐隐，不再硬裁切）；随机/全部播放胶囊小一号、跟封面取色（MusicAccent，太暗太灰自动提亮）；继续听卡片紧凑、播放钮取色；收藏卡「我喜欢的」+ 两行入口（歌手/歌曲/专辑、MV/歌单/文件夹，带数量）；听歌排行修雪花噪点封面（MusicCoverCache 噪点检测 + 歌曲用专辑封面）、空状态；最近添加专辑加排序（最近添加/名称/歌手/年份）、整列播放、曲数；迷你播放条在标签栏收起时改紧凑版（封面/歌名/播放暂停），和视频、搜索浮钮并排。未真机验证，未出包（下一包本地 Mac 出）。另含（同包合并，用户 2026-12-07 22:01/22:03）：音乐增量扫描——「扫描新歌」（默认）/「完整重扫」，文件夹长按「刷新此文件夹」；按哈希/大小/修改时间只重读变了的文件，移动改名按 哈希→大小+时间→唯一大小 认同一首并迁移收藏/播放记录，提示「新增 X、更新 Y、移除 Z」；本机文件夹修改时间没变的末级文件夹不重列。影视「只扫新增」包含 115（单线程、1 秒/次、发热暂停），末级文件夹修改时间（本机、115）没变就不列；「全盘重新扫描」不含 115（115 的片按上次列表保留）；自动扫描不碰 115；提示「新增 X 部、移除 Y 部」。Provider 列表补 mtime/hash（本机、WebDAV、阿里、115、百度）。
- 1.23.66（253）：音乐（用户 2026-12-08）：同名专辑曲目号撞车且年份不同→按年份拆开（꽃갈피 1/2 不再合一张），跨文件夹合并也要求曲目号不撞；专辑歌手标签需占一半以上才用（单首合唱的「HIGH4 & 아이유 (IU)」不再当整张专辑歌手）；合唱名不参与自动歌手合并、不当主名，旧的自动映射撤掉；自动查询上限 150→400。未真机验证。

## 1.23.67 (build 254)
- 歌手详情页新增「合作」分段：曲库里歌手栏含该歌手（含别名）且有其他歌手的歌（A & B / feat. / 、等，括号里的名字也算），点歌按列表播放。

## 1.23.68 (build 255)
- 冷启动：保存片库时另存小快照 home.json（继续观看 + 最近添加 300 部）；启动先读它立刻画首页并把首屏横幅/海报从磁盘读进内存，完整 library.json 读完再替换（LibraryStore.preview）。骨架屏第一排改成「继续观看」横图。扫盘/同步/TMDB 补全本来就在读完后或延迟 25–60 秒才开始。
- 卡顿（用户 .ips：HomeShelves.build 在主线程跑 autoBL 正则，退到后台时 8BADF00D 被杀；cpu_resource 54%）：rebuild 先在后台线程把每部片分类算进缓存，主线程只分组；App 在后台时不重排，回到前台再排。

## 1.23.69 (build 256)
- 长按菜单第一次滑动跳回顶部：启动后后台预缓存海报，每下完一张就发 posterReady，格子哪怕已经有图也重设一次 image，菜单下的格子被重绘、菜单滚回顶部。现在已有图就不换；新图在菜单开着时排队到菜单关掉再换（MenuGate.after）；首页后台算完分类时菜单开着也先压住。
- 海报下载完成改成每张海报自己的通道（PosterBus），只叫醒显示这张图的格子，不再全局广播。
- 首页「布偶」logo 卡不再涂成白色剪影（原 logo 多色，涂白糊成一团），显示原色 Jim Henson's Muppets。

## 1.23.70 (build 257)
- 音乐主页「地区」挪到最底部。
- 地区卡片右上角斜叠 3 张该地区最常听 / 歌最多的专辑封面（卡片 168×104）。
- 地区页整理：歌手用已合并的歌手名，去掉合作名和未知歌手，按歌数排；专辑按歌手归在一起、新的在前；歌曲按歌手 → 专辑 → 曲序。

## 1.23.71 (build 258)
- 专辑动态封面（MotionCover.swift）：优先专辑文件夹里的 cover.mp4 / folder.mov / 封面.m4v（扫描时存到 Covers 目录，不再当成 MV）；没有就查 Apple Music editorialVideo（iTunes 搜专辑 → amp-api，非官方，拿不到就用静态封面；结果缓存 music.motionCover.am）。专辑页大封面上静音循环播放，加载好才淡入。已扫过的专辑要重新扫描才会读到 cover.mp4。

## 1.23.72 (build 259)
- 冷启动（用户 1.23.70 录屏：点图标后 ~1–3 s 骨架、~3.5–5.5 s 只有顶部统计没有书架、~6 s 出内容）：自动分类结果存盘 Caches/autocat.json，启动先读回，不再每次 9000 多部重跑正则；签名里合集厂牌改用合集实际归属（collVersion 每次启动都变会让缓存全失效）；升级后第一次读完片库若没有 home.json 立刻写一份。

## 1.23.73 (build 260)
- 新图标：用户给的玻璃底 + 深蓝播放键 + 橙色小三角（裁掉外边和「豆包 AI 生成」水印），App 图标和启动图 LaunchLogo 一起换。

## 1.23.74 (build 261)
- 启动动画 LaunchIntro.swift：6 个蓝/橙/白小点从屏幕外跳进中间，转圈收拢成新图标（约 2.3 秒），首页快照或片库读好后放大淡出进主页；最长 6 秒。只在冷启动显示。系统启动屏去掉图标，只留底色，动画从小点开始。

## 1.23.75 (build 262)
- 切到别的 App 再回来要重新启动：退后台时海报内存缓存上限 256→40 MB、URLCache 内存清空，回前台恢复；收到内存警告清空海报内存缓存。降低被系统回收的概率（推测是内存占用大被杀，未确认）。

## 1.23.76 (build 263)
- 开机动画换成用户给的视频 boot.mp4（1080×1920，6 秒，笔刷刷出中美经典电影海报，停在 App 图标）：BootVideo.swift 冷启动全屏静音播放，aspect-fill 不拉伸，播完或轻点跳过淡出进主页，最多 7 秒；AVAudioSession ambient + mixWithOthers 不打断别的音频；片库照常后台并行读取。设置「播放习惯」里加「开机动画」开关（boot.video，默认开）。LaunchBG 改成视频首帧的深色 #0F0F0F 防闪。小点动画 LaunchIntro 不再使用；图标不变。

## 1.23.77 (build 264)
- 音乐播放页打开默认就是大封面铺满上半屏 + 播放控制（原来要点封面/歌词按钮才切过去）；点歌词按钮仍可切回小封面样式。

## 1.23.78 (265)
- 音乐/电台/播客/电子书页面背景风格：8 种（蓝橙光斑、随封面变色[默认]、深蓝橙光、极光、日落、樱花、森林、石墨），MusicBackdrop.swift；首页卡片改磨砂玻璃（glassCard）；设置›播放›外观·背景风格 缩略图选择器（AppStorage music.bgStyle）。

## 1.23.79 (266)
- 影视页面（首页、分类、合集、搜索、厂牌页）也可选背景：VideoBackdrop（AppStorage video.bgStyle，默认「原色」）；设置›播放 新增「外观 · 影视背景」。风格列表加「原色」。

## 1.23.80 (267)
- 剧集详情媒体信息也显示码率（估算）：TMDB 剧集取 episode_run_time / last_episode_to_air.runtime 作为单集时长。

## 1.23.81 (268)
- 「移到分类」菜单分组：影视（电影 电视剧 动画电影 动画 短剧漫剧）/ 节目（综艺 纪录片 演唱会 BL 其他）/ 厂牌（漫威 DC 迪斯尼 Disney+ 尼克 CN 梦工厂 吉卜力 布偶 史努比 Netflix HBO），每项带图标；多选移动同样分组。

## 1.23.82 (269)
- 播放页视觉：封面铺上半屏渐隐 + 封面取色渐变 + 重度模糊 + 细颗粒（GrainOverlay）；进度条播放时波浪线、暂停直线（WaveLine）；上一首/播放/下一首与播放模式按钮改大圆角磨砂底板，配色随封面（npGlass）。按钮位置数量不变，无新功能。

## 1.23.83 (270)
- 波浪进度条加大（振幅 7、线宽 5），已播部分和圆点用封面主色提亮（CoverTint.accent），切歌 0.8 s 渐变；暂停变平。

## 1.23.84 (271)
- 波浪进度条改细：线宽 2.5、底轨 3、圆点 9。

## 1.23.85 (272)
- 音乐搜索拼音只从音节开头匹配（搜 iu 不再出刘 liu），首字母搜索至少 2 个字母。

## 1.23.86 (273)
- 音乐搜索页空状态：「热门歌手」大圆头像横排（按播放次数，其次专辑数）+「最近添加专辑」大方图横排；标题改「搜索」，搜索栏不变，全中文。

## 1.23.87 (274)
- 开机动画：boot.mp4 里 logo 出现后缩到约一半大小（ffmpeg+numpy 重做，背景补平）；4.9 秒 logo 停稳后 0.6 秒淡出直接露出主页，不再停在灰白底。

## 1.23.88 (275)
- 开机动画前半段：从片库海报缓存随机挑 7 张竖海报轮播（每张 0.42 秒，放大淡入），再接视频 3.6 秒处的 logo 段；缓存不足 4 张时放原视频。

## 1.23.89 (276)
- 影视首页大海报（iPhone）：海报顶端下移到状态栏下方，状态栏后面用同一张海报的模糊延伸填满。

## 1.23.90 (277)
- 音乐首页「地区」卡片重做：去掉彩色渐变和三张小封面，改为封面模糊铺底 + 一张大封面斜放右下角，220×140。

## 1.23.91 (278)
- 电台页：顶部大卡去掉大红底改玻璃卡；没台标的电台按台名生成彩色渐变 + 台名大字的台标。

## 1.23.92 (279)
- 开机动画：去掉最后的 logo，改成约 9 秒的片库海报动画（30 帧，间隔 1.2 秒逐渐缩短到 0.06 秒），结束直接淡入主页；海报少于 4 张时放原视频到 logo 前就进主页。

## 1.23.93 (280)
- 品牌（logo）详情页：去掉顶部品牌色渐变；只有一个分类时直接三列平铺，不显示分类标题。
- 进入音乐：读取中不再是黑底加一条色带，改为整页背景 + 居中转圈。

## 1.23.94 (281)
- 地区卡片改成小胶囊：40pt 小封面 + 名字 + 首数，玻璃底，高约 56pt。

## 1.23.95 (282)
- 新背景风格「随机海报」（默认，老用户一次性切换）：影视页 = 随机一部电影海报，音乐页 = 随机一张专辑封面，模糊 50 + 暗 38%，每次启动换一张。设置里仍可改回其他风格。

## 1.23.96 (283)
- 播放页修复（handoff）：整页定宽保证左右 28pt 边距；封面从状态栏下方开始、下半段渐隐，文字区加主色暗渐变；控制区出现时不再把一行歌词浮在封面上（收起控制后歌词照常）；波浪振幅 10、线宽 4，未播部分白色 30%；右侧「随机播放」文字去掉换成对称空位；底部歌词/队列图标改白色半透明；背景封面取色饱和度 ×1.6。FLAC 标和音量条是原有的，保留。

## 1.23.97 (284)
- 播放控制区按用户 M3 目标图改样式：三个大胶囊（上一首/下一首浅色，播放暂停加宽深色，颜色取封面主色），粗进度条（播放波浪、暂停直线、竖条滑块、末端小圆点），M3 音量条（读写系统音量），时间行音质标胶囊，底部 歌词/播放模式/输出设备/队列 浅色圆角方块等距（播放模式按钮从控制行移到底部，无新增功能）。含 1.23.96。

## 1.23.98 (285)
- 播放页进度条改成 Waveform Scrubber（按歌曲 id 生成固定柱状波形，已播主色/未播半透明，播放位置附近柱子跳动，拖动时放大）。
- 播放页按钮（上一首/播放暂停/下一首、底部四键、收藏）加按下缩放 PressScale（0.88 + 弹簧）。

## 1.23.99 (286)
- 播放页按钮缩小（胶囊高 62、宽 ×0.82，底部方块 54×44）；去掉底部「123 云盘 · VLC 解码」；封面贴齐页顶，去掉控制区单独的暗底（改为整页下半段主色渐变），底部不再出现色块断层。含 1.23.98。

## 1.23.100 (287)
- 修：多季剧选别的季，标题仍显示第1季（LockedMenu 冻结时跳过更新，关菜单后补刷新）。
- 编辑信息：电影/电视剧改成直接切换按钮，切换时清空并只显示对应类型结果，旧搜索结果作废。

## 1.23.101 (288)
- 长按「移到分类」改成一项，点了弹出分类面板（长菜单不再跳动）。
- 剧集同一个 TMDB id 不同年份文件夹一律合并（哆啦A梦 多条→一条）。

## 1.23.102 (289)
- 网盘不再自动整盘加入片库（只有 Emby/Jellyfin 整库）。
- 扫描进度分三阶段显示（读目录 / 匹配海报 / 整理合并）；首页统计按网盘分开显示部数和文件数。
- 115 转码地址 403 时换 v.anxia.com 再试；失败提示带上原文件失败原因和「可能需要 VIP / 重新扫码」。

## 1.23.103 (290)
- 多网盘同一部（同 TMDB id）合并到同一个详情页，不再因年份/片名写法不同分开。
- 详情页豆瓣和 TMDB 评分放在同一行。

## 1.23.104 (291)
- 音乐播放进度条改成 Line Waveform Scrubber（平滑连续波形线，已播主色，播放时缓慢流动，白色竖滑块）。
- 上一首/播放/下一首按下用 Shape Morphing（胶囊→圆角方形并略变宽）。
- 音质标签改成 Audio Quality Pill Badge（格式实心胶囊 + Hi-Res/无损 + 规格，毛玻璃底）。
- 歌手页一行三个圆形头像；音乐地区页加背景与毛玻璃卡片/标签。
- 含 1.23.100–103 影视修复。

## 1.23.105 (292)
- 播放器右上角加 VideoQualityBadge（分辨率白块 + HDR/杜比视界彩字 + 编码，毛玻璃胶囊），播放全程随控制栏显示。
- 详情页背景只剩中间一条：背景图尺寸用整屏兜底。

## 1.23.106 (293)
- 文件源页（影视收藏 + 音乐文件夹）：去掉系统分组黑底和分隔线，每行一张毛玻璃卡片；分组标题改白色半透明。

## 1.23.107 (294)
- 音乐 / 有声书 / 电子书 / 最近专辑 / 歌手专辑 / 系列 / 地区专辑网格：手机一行三本；封面加投影，标题缩小加粗、副标题更小。

## 1.23.108 (295)
- 影视厂牌页、音乐页：去掉 iOS 26 顶部滚动边缘模糊，改成从海报/封面取主色（压暗）的顶部渐变，返回键和标题仍看得清。

## 1.23.109 (296)
- 专辑页：模糊封面做底，中间一张完整圆角封面（带投影），标题移到封面下方不再压封面。
- 歌手页：模糊封面做底，中间圆形头像完整显示，名字和播放按钮放到下方。

## 1.23.110 (297)
- 专辑页/歌手页改回大海报：铺满屏宽、顶到屏幕最上方，底部渐隐到背景色；标题/歌手名压在渐隐区（加阴影）；下拉时海报轻微放大（StretchyHero）。控件不变。

## 1.23.111 (298)
- 歌手页仿 Apple Music：全宽大头图（Deezer 歌手照片，按名缓存，取不到用最新专辑封面）+ 下拉放大，名字居中，随机/播放/收藏；上滑导航栏显示歌手名。
- 分区：最新发行卡片、歌曲排行（横向分页每列 4 首）、专辑、单曲与 EP、参与作品、MV（横向 16:9，曲库中匹配的视频，用现有播放器），空分区隐藏。原分段胶囊移除。

## 1.23.112 (299)
- 有声书/书的专辑页也改成大海报：铺满屏宽、顶到最上方、底部渐隐到封面主色，下拉放大，标题压在渐隐区。

## 1.23.113 (300)
- MV 缩略图：MVThumbs.swift，同名图片优先，否则 AVAssetImageGenerator 取 20%/35%/50% 帧（太暗换下一个），AV 开不了的用 VLCMediaThumbnailer；Caches/mvthumbs 磁盘缓存，最多并发 2，懒加载。
- MV 卡片：圆角 14 + 阴影，去掉播放圆键，右下时长胶囊，白标题灰歌手。歌手页 MV 分区同一卡片。
- MV 页顶部磨砂底（posterTopFade blur）。存储与缓存加「MV 缩略图」。

## 1.23.114 (301)
- 歌手列表「选择」多选 → 合并（选显示名），只存本机别名，不改标签；歌手页 ⋯「取消合并」。
- 自动归一加全半角；新增 MusicBrainz 别名查询（1.1 秒/次，结果缓存），名字/别名正好是库里另一个名字才合并。
- MV 归属按规范化名字和别名主名匹配（Jay Chou 的 MV 归到 周杰伦）。

## 1.23.115 (302)
- 修复编译错误：MVThumbs avFrame 回退、ArtistPhotoStore URL 可选解包。出包。

## 1.23.116 (303)
- 专辑页、歌手页、有声书页隐藏 iOS 26 顶部滚动边缘模糊（hideTopEdge）。

## 1.23.117 (304)
- 全局（RootView）隐藏 iOS 26 顶部和底部滚动边缘模糊。

## 1.23.118 (305)
- 专辑页、歌手页、有声书页大海报高度改为宽度×1.25（上限 680）。

## 1.23.119 (306)
- 有声书文字稿识别改为 15 秒一段 + 1.5 秒重叠（中点分界），整章词拼接后统一断句，本机失败改服务器重试；文字稿页加「重新生成」。

## 1.23.120 (307)
- 文字稿补漏：识别完后检查整章，词间空 3 秒以上（含失败段）按 10 秒再识别，本机不行换服务器。

## 1.23.121 (308)
- 扫描/读标签提示只在对应类型页面显示（showsNote 严格匹配；有声书播放页不再显示音乐扫描）；readTags 记录类型。出包，含 1.23.116–120。

## 1.23.122 (309)
- 全局毛玻璃：52 个 Form/List 改为 Form { Group { … }.glassRows() }.glassPage()（行 ultraThinMaterial，页底铺用户背景风格）。出包，含 1.23.116–121。

## 1.23.123 (310)
- 播客节目页改版：居中大封面+阴影、标题居中、白色「播放最新」/毛玻璃「继续收听」胶囊、简介 3 行可展开、单集毛玻璃卡片、背景取封面主色。

## 1.23.124 (311)
- 电台播放页：居中台标卡（无台标按台名生成）、进度条和时间换成「● 直播」、副标题去掉「电台 · 电台」、无台标时背景用台名配色、去掉灰色占位封面。

## 1.23.125 (312)
- 播放页波形进度条改成平滑滚动波浪：SmoothWave 正弦（波长 46pt、振幅 0.42、线宽 3），TimelineView 60fps 连续向右流动，暂停时振幅收小。

## 1.23.126 (313)
- 音乐 QualityPill：去掉「无损」「Hi-Res」，一行「FLAC · 24-bit · 44.1 kHz · 1,019 kbps」。位深/采样率读不到时读 FLAC STREAMINFO；码率 = 轨道码率，或文件大小×8÷时长；MPV 读 audio-bitrate。时间两侧固定不被覆盖。
- 视频 VideoQualityBadge 末尾追加「· 15 Mbps」；无 range 显示 SDR。

## 1.23.127 (314)
- 书架（AudiobookHome）iPhone 每行 3 本（原 4 本），iPad 仍 6 本。

## 1.23.128 (315)
- 播放页进度条改为 M3 波浪（M3Wave）：已播部分流动粗波浪（λ40、振幅 4pt、线宽 5、约每秒一个波长），空隙 + 竖杠，未播部分淡色直线 + 末端圆点；暂停时波浪变直线。
- 进度条、播放/上一首/下一首按钮、音量条颜色跟专辑主色（灰度阈值 0.18 → 0.07，带一点颜色的封面也会上色）。

## 1.23.129 (316)
- 统一页面背景：glassPage() 改铺媒体库的 AuroraBackground（原来铺音乐背景风格，文件源等页变灰、和顶部接不上）；新增 appBackground() 公用背景；添加（+）面板也铺同一背景。文件源影视/音乐、服务器、设置及子页面一致。音乐播放页、专辑、歌手页仍跟封面色，影视详情页保留海报背景。

## 1.23.130 (317)
- 播放页波浪速度 6.5 → 2.4（约 2.6 秒一个波长），时间取模避免大数抖动（用户：太赶）。

## 1.23.131 (318)
- 取消设置里「外观 · 音乐背景 / 影视背景」。影视类页面（媒体库、文件源（含音乐分段）、服务器、设置、搜索、添加面板及子页面）统一 = 随机片子放大海报毛玻璃（AuroraBackground 与 glassPage() 都改为 VideoBackdrop）；音乐类页面（音乐首页、搜索、电台、播客、有声书等）= 随机专辑封面毛玻璃（glassPage(music: true) / MusicBackdrop 固定 random）。播放页、专辑、歌手页仍跟封面色。

## 1.23.132 (319)
- 歌手显示名 ArtistAlias.display：联网（Apple Music 中国区，同一 artistId）中文名 → 别名里的简体/繁体中文 → 韩文/日文原名 → 主名；歌手列表、搜索、歌手页都用。
- 歌手页 ⋯ 「更换歌手照片…」：搜 Deezer 歌手图片（24 张），点一张即换（ArtistPhotoStore.set）。
- 歌手页背景 = 歌手照片放大毛玻璃，头图底部渐隐。
- 音乐搜索精确：歌手按主名/别名/中文名匹配，同名排最前；顺序 歌手 → 热门歌曲（按播放次数）→ 专辑（含别名专辑）→ MV。

## 1.23.133 (320)
- 歌手照片自动匹配加核对：Deezer 歌手名完全一致且名下有专辑和本地专辑对得上才用，否则用最新专辑封面（本多RuRu 配成别人）。旧缓存作废重查（artist.photo.cache2），手动换的照片单独存。

## 1.23.134 (321)
- 音乐首页 Cover Flow 与影视首页顶部大海报：每次打开 App 随机（LaunchShuffle 每次启动换种子，同次运行内顺序不变）。

## 1.23.135 (322)
- 全 App 统一背景：TimeMeshBackground（MeshGradient 3×3，按本地时间 清晨6–10/白天10–16/傍晚16–20/深夜20–6 四套配色，8 秒过渡，12fps 漂移，30% 遮罩；后台/视频全屏/减弱动态效果时静止）。VideoBackdrop、MusicBackdrop、专辑页、歌手页、影视详情页海报下方都用它；专辑海报改为 mask 渐隐。播放页不改。

## 1.23.136 (323)
- 音质徽章：FLAC 一律读文件头 STREAMINFO（Range 前 64KB，服务器回 200 也只读 64KB 就断），位深/采样率/总采样数→时长，码率=大小(列表 size 或 Content-Range 总长)×8÷时长；按歌曲缓存（flac.q.cache）；MPV/VLC 起播即读。
- 进度条：各段按轨道宽绝对定位并裁在轨道内（修播到中段整条右偏）。
- 播放页歌词模式 / 歌词页背景：渐进景深 PDOFBackground（CIMaskedVariableBlur 换歌生成一张缓存图）；底排四键半透明白。

- 1.23.153 (340): 文件源页 影视/音乐 分段控件被列表顶部一条色带盖住（录屏 14-51-49）→ 色带是列表自己 glassPage 的第二层背景（与页面 AuroraBackground 错位），去掉两个列表的 glassPage，只留页面背景。
- 1.23.152 (339): 全屏播放页封面有动态封面就播（TrackMotionOverlay，按当前歌曲专辑查 MotionCoverStore：本地 cover.mp4 优先，其次 Apple Music），封面卡和歌词态铺满都生效，静音循环。
- 1.23.151 (338): 全屏播放页只剩两态 封面卡 ⇄ 歌词（去掉「铺满封面+控件」中间态）；歌词态点封面区/歌词空白/无时间轴行切回，有时间轴行仍跳转；唯一一张封面 overlay 在卡片与顶部铺满之间 0.6s spring 放大缩回、圆角 12↔0，控件与歌词淡入淡出。打开播放页默认封面卡。
- 1.23.150 (337): 底栏恢复 1.23.142 的布局（主标签一个胶囊，搜索/添加右侧独立圆形）——Xcode 27 SDK 让 role:.search 并进标签栏，加 tabViewSearchActivation(.searchTabSelection)。
- 1.23.149 (336): 音乐空搜索页 热门歌手 → 最近添加 → MV，一屏显示（头像 66、封面 92、MV 宽 146，按屏高缩放 k≥0.55；标题改 headline，顶部 contentMargins 0）。
- 1.23.148 (335): 播放页「刮削元数据」不再关播放页、跳专辑页、重弹——MusicEditHost/MusicDeleteHost 有多层宿主同时弹，改为 HostStack 只让最上层弹（专辑页、长按、编辑标签同受益）；手动刮削搜索 MusicBrainz 最多等 8 秒（全局限速排队/国内慢导致一直转圈）。
- 1.23.147 (334): 网盘歌词——播放时对没有 AVAsset 的远程文件（FLAC 走 MPV/VLC）用 MusicTagReader 读内嵌歌词（TagLib LYRICS/UNSYNCEDLYRICS，Vorbis 兜底）；.lrc 匹配加模糊规则（去曲序号/空格/标点）。旧扫描的歌要刷新文件夹才会挂上 .lrc。
- 1.23.146 (333): 文件源/音乐文件夹列表行在 Xcode 27 下变成黑底（录屏 12-10 13:58）——glassListRow 原在 lockedContextMenu 之前被 MenuFreeze 挡住，移到之后。
- 1.23.145 (332): 背景 Mesh 4×4 + 更慢漂移 + blur 24 去色块边界；AmbientLight 统一左上蓝青环境光（所有 TimeMesh 页面）；GlassPane 更通透（卡片 Glass.clear + 青色 tint，旧系统 material 55%），细白渐变边 + 蓝青外发光，Form 行不加边光。Tab 栏为系统 TabView，Xcode 27 下自动 Liquid Glass 2.0。
- 1.23.144 (331): 编译改用 xcode-27 runner（Xcode 27 / iOS 27 SDK），系统栏、Tab、按钮、sheet 自动 Liquid Glass 2.0；GlassPane 独立卡片/胶囊用 glassEffect，Form 分组行仍是淡白半透明。
- 1.23.143 (330): GlassPane 不再用 iOS 26 glassEffect（每行一块发亮玻璃），改为白 9% 半透明 + 细白边，和「添加来源」一致；文件源 / 音乐来源 / 播客列表去掉外层 glassRows（会盖掉 glassListRow 的圆角卡片）。
- 1.23.142 (329): 音乐空搜索页歌手头像缩到 96pt，下面加 MV 横排；歌手页 MV 加「查看全部」进 MusicArtistMVsView（.artistMVs 路由）。
- 1.23.141 (328): 音乐空搜索页（热门歌手/最近添加专辑）去掉整块玻璃底，直接露出 Mesh 背景。
- 1.23.140 (327): 全 App 卡片 / 列表行改成「添加来源」那种透明玻璃：GlassPane（iOS 26 Liquid Glass，旧系统 material+细白边）用于 glassRows、glassListRow、glassCard、地区卡片、播客按钮等；播放页不动。
- 1.23.139 (326): 音质徽章格式名一律来自真实编码（AudioProbe.swift 读文件头：M4A stsd→ALAC/AAC/HE-AAC/杜比、FLAC、WAV、AIFF、APE、DSF/DFF、MP3 帧头+Xing/VBRI、ADTS；OGG/Opus/WV/TAK/WMA 用 MPV/VLC 报告），读不到就不显示，不再用 M4A 等扩展名；码率=大小×8÷时长；有损不显示位深；缓存 audio-quality.json（数据请求缓存）。
- 1.23.138 (325): 播放页/歌词页 PDOF 背景换新规则：封面完全清晰；下方为封面底部 20% 翻转拉伸铺满；封面底边起 80pt 内模糊 0→36pt；饱和度渐加到 +45%；按下半区亮度自适应压暗 0.12–0.45。缓存 key 加 v2。
- 1.23.137 (324): 详情页季数标签移到菜单外叠加显示，修选了第2/3季仍显示「第1季」（MenuFreeze 冻住了菜单标签）。
- 1.23.154: 设置及其子页面的列表卡片改透明（clearListRows 环境值，glassRows 读它）；其它页面不变，底部菜单栏不改。
- 1.23.154 BUILT run 48491734297 (4e7cbf4), incl. 152 动态封面、153 文件源去色带、154 设置卡片透明。
- 1.23.155: 编辑信息——选项再点一次取消选择（含「使用原文件数据」）；季选择加第 0 季（特别篇）。
- 1.23.156: 编辑信息去掉底部「保存」，电影 / 原文件数据选中后卡片内出现「确认」（电视剧原本就有）；页面背景改 VideoBackdrop，与设置一致。
- 1.23.156 BUILT run 48494159798 (2d717df), incl. 155–156.
- 1.23.157: 文件源页（影视/音乐）卡片缩小——glassListRow(compact:) 行距 8、圆角 14，图标 36pt，标题 subheadline semibold。
- 1.23.158 (345): 文件源 › 影视 收藏文件夹按网盘分组（Section 标题=网盘名+图标，同音乐页），组内可拖动排序；卡片副标题改「收藏文件夹」。
- 1.23.159 (346): 文件源卡片（影视+音乐，glassListRow compact）改毛玻璃 FrostPane：ultraThinMaterial + 12% 白 + 0.5pt 白边，去掉 GlassPane 光边。
- 1.23.160 (347): 文件源 › 音乐（音乐/有声书等）每行加实心黄星收藏标，点星取消收藏并从列表消失（同影视）；影视分组 ForEach 改按 FavoriteFolder.id，取消收藏后行正确消失。
- 1.23.161 (348): DetailView 季选择：可见标签 fixedSize 自定宽度，LockedMenu 叠在上面（透明 label）并 .id(season) 换季后重建，标签/勾跟随当前季；季 0 统一显示「特别篇」；播放按钮电视剧总显示「播放 第N集」。
- 1.23.162 (349): 季菜单秒跳回第1季：DetailView 季菜单改 SeasonMenu（Equatable，只比较季列表+当前季，不挂 MenuGate/flush），菜单开着滚动不再被重建；查看全部 sheet 的季选择 segmented → menu。
- 1.23.163 (350): 季菜单保险：TimeMeshPause.menuOpen，SeasonMenu 打开时暂停 Mesh 背景动画（不归零，只停帧），关闭/选季恢复，40 秒保底。
- 1.23.164 (351): 外挂字幕翻译修复：TranslationBridge.perform 加 120s 超时（ResumeOnce），之前卡住后 translating 永远 true，系统翻译/AI 翻译都变灰；系统翻译先 prepareTranslation（弹语言包下载）、按字幕文字 NLLanguageRecognizer 识别源语言写入 Configuration、同语言直接提示、失败显示真实错误；AI 字幕页没有外挂字幕时显示说明。
- 1.23.165 (352): 字幕面板 AI 翻译 / 系统翻译拆成两项（各自页面列外挂字幕，translateList）、AI 字幕改名 AI 实时字幕；去掉顶栏静止 VideoQualityBadge；开播动态徽章视频部分用 VideoQualityBadge.Content 完整显示（分辨率块·SDR·编码·码率）+ 音频块，动画不变改无回弹 spring + geometryGroup/compositingGroup 更顺。
- 1.23.166 (353): 开屏海报切换改 UIKit 双 UIImageView 交叉淡入+缩放（ReelLayer），海报后台 preparingForDisplay 预解码，修复卡海报。
- 1.23.167 (354): 首页大海报撤销 1.23.89 状态栏下移+模糊延伸，海报直接铺到屏幕顶。
- 1.23.168 (355): 本地 NFO 条目剧名 logo：读 clearlogo/logo 图（art.logo → item.logo），NFO 里 tmdb uniqueid 存 nfoTmdb，detailsId 用它拉 TMDB logo；首页 hero 用 detailsId + LogoImage。需在详情页重新读取本地 NFO。
- 1.23.169 (356): 匹配时 TMDB 网络失败（4 次重试用完）不再算「没匹配到」、不记失败账本（TaskLocal NetFlag），本轮结束后 20/40/60 秒再重试最多 3 轮。
- 1.23.170 (357): 刮削流水线：TMDB 两域名测速选快的（10 分钟一次）；匹配并发 4→8、子任务 .utility 低优先级；分层开关 MetaPrefs.layerDouban（默认关，豆瓣不再参与匹配）/ layerBangumi。
- 1.23.171 (358): 短剧漫剧页顶部标题换成去掉黑底的 brand-duanju-clear logo（同迪斯尼品牌页），分类与布局不变、无大海报。
- 1.23.172 (359): 短剧漫剧改用 BrandPageView(studio: .short)：顶部大海报轮播 + 短剧/AI剧/漫剧分类行 + 透明底 logo（Studio.short.logo = brand-duanju-clear）；去掉 1.23.171 的 ItemGridView 标题 logo。
- 1.23.173 (360): 首页卡顿：匹配并发 8→5；元数据合并刷新 4→15 秒；匹配中保存按忙碌节奏（30 秒）。
- 1.23.174 (361)：卡死根因——存盘时 mergeDuplicateShows 在主线程对同 TMDB id 的条目两两 canMerge（每次拆 id、建 Set），被系统 0x8BADF00D 杀。改为每条只解析一次+缓存比较，且条目/匹配没变化时跳过。
- 1.23.175 (362)：编辑信息季选择只在 TMDB 第 0 季真有集时显示「特别篇」；没有特别篇时默认选到的第 0 季改回第 1 季。 默认季不再选特别篇。
- 1.23.176 (363)：编辑信息保存后发 itemEdited 通知并清分组缓存，分类网格页/品牌页立刻刷新（之前等 2 秒防抖且被 MenuGate 挡住，返回列表还是旧片名海报）；网格页重新出现时补上积压的更新。
- 1.23.177 (364)：文件源浏览里星标旁选影视/音频类型后不再跳回文件源首页，只弹提示。
- 1.23.178 (365)：文件源影视/音乐列表的网盘名、音乐/有声书分组标题改为普通行（NonStickyHeader），滑动时不再吸顶压在内容上。
- 1.23.179 (366)：长按「移到分类」弹出面板时 MenuGate.reset()，防止系统未回调菜单关闭导致首页 40 秒内不刷新（移完还在原处）。
- 1.23.180 (367)：手动移到分类走单独通道 .userMoved，首页跳过 MenuGate 直接重建（0.35 秒后）。
- 1.23.181 (368)：同 TMDB 剧集且两边文件夹名都含剧名时一律合并（百家讲坛各讲座以前因扫描键为 movie:、片名不同不合）。
- 1.23.182 (369)：文件源 ⋯ 菜单加「重新扫描」；「删除源文件…」出现在长按（文件夹/文件）、子文件夹右上角 ⋯（收藏那一层不出）、搜索收藏结果长按（另有重新扫描）。SourceDelete.swift，LibraryStore.forgetRemote。
- 1.23.183 (370): 多选「移到分类」与详情页 ⋯「移到分类」统一改为 CategorySheet 分类面板（CategoryPick：ids/当前/BL·厂牌子分类/onPick），不再用长菜单。
- 1.23.184 (371): 音乐 Cover Flow 停歪修复——viewAligned+负间距改为 CoverFlowSnap 固定步长(side*0.72)吸附，左右边距用实际宽度。
- 1.23.185 (372): 阅读（漫画 + 电子书）。媒体库右上角 📖 进入，页内顶部 影视/音乐/阅读 切换器 + 漫画/电子书 玻璃标签；文件源长按「添加到阅读库 › 漫画/电子书」。单独通道：Application Support/Reading（库/进度/书签）、Caches/reading-covers（JPEG 封面）、Caches/reading-files（下载 + EPUB 解压），自己的扫描队列；存储与缓存加「阅读封面」「阅读文件缓存」两行。漫画 CBZ/ZIP、PDF、图片文件夹（RAR 未支持，ZIP 伪装的 CBR 可开）；电子书 EPUB/PDF/TXT（GBK 自动识别、按章节标题切章），朗读 AVSpeechSynthesizer。Reading*.swift。
- 1.23.186 (373): 漫画阅读器工具面板（参考截图，金色玻璃）。顶栏 ✕ / 标题 + 「第 x / n 页 · %」/ 目录 / ♡收藏本页 / 滤镜；底部 «10 页码 滑块 10» + 缩略图。面板：日漫/美漫/条漫模式；画质增强（CoreImage 降噪+锐化）、智能裁边（白/黑边）、漫画上色（亮度→色调映射，不是 AI 上色）、分镜（精确按格子 XY 切分 / 粗略按行，点按逐格放大）、双页；翻译（Vision 端侧 OCR → 气泡分组 → Apple 本地翻译 Translation 离线 或 AI 翻译，擦气泡贴中文，按页缓存 Caches/reading-translate + 存储与缓存「阅读翻译缓存」行，预取下一页）；滤镜条（原彩/清透日系/冷峻暗黑/炽热鲜艳/美漫网点/复古怀旧/墨色浓郁，柔和/标准/强烈）；操作与显示（左右点按翻页、背景、常亮）。每本书记住设置（UserDefaults reading.fx.*），应用到所有书 / 恢复默认。ReadingComicFX.swift、ReadingComicTools.swift、ReadingComicReader.swift。
- 1.23.187 (374): 电子书朗读加 Kokoro 离线人声。引擎 sherpa-onnx v2.0.4（Apache-2.0，SherpaOnnxC.xcframework 动态库内含 onnxruntime，arm64；不进 git，CI/本地出包前 Player/ci/fetch-sherpa.sh 下载，project.yml embed）。模型 kokoro-multi-lang-v1_1 fp32（103 音色，中英混读，lexicon-us-en + lexicon-zh + phone/date/number-zh.fst）不进 IPA：朗读设置里下载（348 MB，Range 断点续传，暂停/继续/删除/重试），本机用系统 libbz2 + 自写 tar 解包（只留需要的文件），放 Application Support/Reading/tts（不进备份）。朗读面板：长按「朗读」或朗读中第二行「人声」→ 朗读设置 sheet（引擎 系统语音/Kokoro 人声、模型下载、语速 0.5–2×、试听、音色 中文女声/中文男声/英文）。Kokoro 按句切分、utility 队列 2 线程合成、预合成后 1–2 句、AVAudioEngine 播放，锁屏沿用阅读朗读的接管/释放；停止朗读/关闭阅读器释放模型。存储与缓存加「朗读人声模型」行（不算缓存）。ReadingKokoro.swift、ReadingVoiceSheet.swift、ReadingSpeech.swift。
- 1.23.188 (375): 音频分通道（数据层），播放器不动。MusicStore 拆成两个实例：MusicStore.shared（音乐+环境音，Application Support/Music）和 MusicStore.books（有声书，Application Support/Audiobooks：folders.json、Tracks/、Covers/、Offline/、books.json、resume.json、transcripts/），扫描/读标签代码同一份、数据/封面/扫描状态各自独立；专辑归并、歌手别名、地区、刮削只跑音乐库。播客 → Application Support/Podcasts（podcasts.json、resume.json），电台 → Application Support/Radio（radio.json）。MusicResume.shared=有声书，MusicResume.podcasts=播客（pod: id 自动转过去）。有声书/播客/电台不再记进音乐的最近播放/播放次数（旧记录一次性清掉，收藏/歌单不动）。MusicOffline 一个下载队列，文件分存 Music/Offline、Audiobooks/Offline；设置 › 存储与缓存 加「有声书本机缓存」。路由：MusicStore.store(forKind:/for:/ofTrack:/ofAlbum:)、allFolders/allTracks、coverURL；文件夹改类型 音乐⇄有声书 = 整个文件夹搬库。一次性迁移 ChannelSplit（flag channels.split.v1）：先备份 Music/folders.json+Tracks 到 Music/PreSplit（保留），从备份拆写，有声书库读回核对后才改写音乐库；resume 拆分 flag channels.resume.split.v1；books.json/podcasts.json/radio.json 复制到新位置（旧的留着），transcripts 整个挪。未出包。commit fc038fa，run 48748884740 编译通过。
- 1.23.189 (376): 阅读补三处。①搜索：媒体库搜索（LibrarySearchView，音乐页的 MusicSearchView 是另一个页面不动）结果下面加「漫画」「电子书」分区（ReadingSearch.match：书名/章节文件名，拼音全拼/首字母用 PinyinKey），点开直接进阅读器（fullScreenCover ReadingReaderHost）。②同步：删除源文件（SourceDelete.run）后 ReadingStore.forgetRemote 移除对应的书/几话/阅读文件夹，清进度、书签、封面、下载文件和 EPUB 解压、reading.fx.book.<id>；按 id 存路径的网盘删文件夹时看不出上下级，就把同源的阅读文件夹重扫。文件源重新扫描（LibraryStore.rescanDir 开头一行）→ ReadingStore.rescanUnder 把这个文件夹下面 / 包含它的阅读文件夹放进阅读自己的队列重扫；重扫后不见的书清封面（进度保留）。③文件夹类型胶囊（FolderTypeChip）加「阅读（放进阅读库）」漫画/电子书：同长按「添加到阅读库」，移出音乐库、清影视类型规则，影视收藏保留（行上星标/胶囊不消失），胶囊显示漫画/电子书；选影视类型/自动/归属/音频 = 移出阅读库。LockedMenu，选完不跳转。commit d94c342，run 48751332403 编译通过，已出包（v1.23.189/HarkPlayer-1.23.189-unsigned.ipa）。
- 1.23.190 (377): 阅读频道和影视彻底分开 + 文件源三分段 + 阅读页改样式。①ReadDirs（线程安全登记，ReadingStore.folders didSet）：影视爬取（CrawlRun.expand / assemble 子目录）跳过阅读文件夹，collect 不爬、assemble 不出片、LibraryStore.rescanDir 遇到阅读文件夹（或在它下面，按路径）只交给阅读重扫；漫画扫描遇到登记成电子书（或单独登记）的子文件夹不进，反之亦然。②频道互斥 ReadChannel：加进阅读库（ReadingStore.add）= 移出音乐库 + 移出影视收藏（直接收藏取消、收藏里的子文件夹 removeSub、直接添加的媒体库文件夹移除）；收藏到影视 / setVideo / LibraryStore.addFolder / MusicStore.addFolder = 移出阅读库。coverPath 对阅读文件夹返回 nil（不算影视收藏、子文件夹不继承星标）；一次性 migrateReading 把 1.23.189 留在影视收藏里的漫画/电子书文件夹移出影视收藏和媒体库。文件夹行上阅读文件夹星标实心、胶囊显示漫画/电子书，点星 / 长按「移出阅读库」。③文件源页分段 影视 / 音乐 / 阅读，阅读 = ReadingSourcesList（按网盘分组，同影视小卡片，长按 重新扫描 / 作为 漫画·电子书 / 移除）。④阅读页去掉右上角 影视/音乐/阅读 切换和 ⋯ 菜单（返回用左滑；管理文件夹 → 文件源 › 阅读；重扫 → 下拉刷新）。⑤漫画/电子书胶囊改细长（每段 124×28）。⑥漫画「继续阅读」：大封面 -6° 斜放 + 后面深色点阵卡 +5°，右边大标题 / 金色章节行 / 金色细进度条，下面整宽金色 #D9A33A「▶ 继续阅读」胶囊按钮；其余在读的进「最近阅读」横排。电子书页不变。
- 1.23.191 (378): 漫画「继续阅读」大卡加动画（只动 transform / opacity，无计时器，尊重减弱动态效果）：出现时点阵卡从封面后面扇出（rotation + offset，spring response 0.5 / damping 0.8），封面从正放轻浮落到 -6°；金色进度条 scaleEffect 从 0 填到进度；换了一本时整卡淡入淡出 + 横移 28pt；「继续阅读」按钮按下缩 0.97（spring）。点阵卡 drawingGroup、封面 compositingGroup。ComicHeroCards / GoldProgress / GoldPressStyle（ReadingHome.swift）。
- 1.23.192 (379): 修 1.23.190 编译错误（favGroups 里要写 favs.isReadingFav）。内容 = 1.23.190 + 1.23.191。commit ce73928，run 48757270738 编译通过，已出包（v1.23.192/HarkPlayer-1.23.192-unsigned.ipa）。
- 1.23.193 (380): 漫画按系列合并 + Bangumi 在线补全。①扫描分组（ReadingScanner.group）：文件名清洗（ReadName.clean：去 [..]【..】(..)、汉化组、第N話/卷/Vol.N/ch.N/末尾编号、完结/番外等）后只剩编号的归到最近一个有名字的上级文件夹（「戀影漸藍/1 第01話.cbz」「戀影漸藍/第01話/1.cbz」都并成「戀影漸藍」）；同一文件夹去编号后同名 = 一部（文件夹名清洗后当书名，在添加的根文件夹里用文件名里的系列名）；文件夹里是不同的书就按去编号后的名字分组；单本照常。卷 / 话按编号排（卷在前）。旧的单卷进度在合并后接到系列上（取最近读的那卷）。②书架一部一张卡：封面 = 第一卷（出不来用 Bangumi 封面），右上角未读数（读完打勾），下面显示「N 卷/话」；点系列进详情页，单本直接读。③详情页 ReadingSeries.swift：整宽大封面（Bangumi 大图优先）渐隐进 TimeMesh 背景 + 标题；开始 / 继续 / 重新阅读；「卷与章节 N 项 ›」（点进全部列表页）+ 横排每卷封面、编号 + 名称、已读 / 在读页数 / 未读、格式、已下载标记；「详细信息」玻璃卡：评分 / 排名 / 年份、作者、简介（点展开）、标签、Bangumi 短评、重试在线补全、手动匹配信息（搜 Bangumi 书籍候选：封面 / 名字 / 年份 / 卷数，选中锁定）、取消手动匹配、本数。④ReadingBangumi.swift：api.bgm.tv v0 search(type 1) + subjects/{id}，UA「HarkPlayer/1.23 (github.com/jaksonou0315-hub)」，串行 1.1s 限速后台队列；繁简互转重试，名字相似度 ≥0.62 才自动采用（系列条目加分）；短评用 next.bgm.tv/p1/subjects/{id}/comments（网页用的非正式接口，失败就不显示）。信息存 Application Support/Reading/meta.json，封面图缓存 Caches/reading-bgm（存储与缓存加「阅读在线封面」）。ComicInfo.xml 在生成 CBZ 封面时顺便读，优先显示、不被 Bangumi 覆盖；手动匹配锁定后自动补全不改。⑤阅读器读完一卷：结尾按钮显示「下一卷 + 卷名」，翻页进下一卷时提示。
- 1.23.194 (381): 漫画首页顶部改轮播（ComicCarousel，TabView page 只手动滑、不自动转）：斜放封面 + 后面露下一本、右侧状态小胶囊 / 大标题 / 1–2 行简介（Bangumi / ComicInfo）/ 跟随滑动的指示短杠 /「▶ 继续阅读」；下面「最近在追」横排 + 更多 ›（ReadingRecentGrid）。书架固定 2:3 海报框、封面 fill 裁切。封面优先：包内 / 图片夹 cover* → 第一页 → Bangumi；系列封面 = 第一卷。显示名 ReadingMeta.displayTitle（清洗名 → ComicInfo Series → Bangumi 中文名）；清洗加 全一话 / 序章 / 前篇 / 后篇 / 上中下卷册。电子书：名字是 .epub/.kepub/.mobi/.azw3/.pdf/.txt 的一律当文件不往里钻（123 把 epub 报成文件夹）；真的是解开的 EPUB 目录（mimetype / META-INF）当一本书，下载时整个拉到 epub- 解压目录；忽略 Calibre 附属文件（calibre_bookmarks.txt、metadata.opf 等），用 metadata.opf 书名 / 作者 + cover.jpg 封面；EPUB OPF 作者、PDF 元数据作者；书架显示作者；同一本加两次去重。一次性迁移 reading.calibre.fix.v1 删假书并重扫受影响文件夹。含未提交的漫画缩放偏移修复（ReadZoomScroll）。电子书系列分组未做。
- 1.23.195 (382): 阅读修正。①漫画分组：ReadName 先全角转半角；末尾紧贴的编号（「地狱老师爱藏版03」「很荣幸能负责教育01」）去掉；「第00」「第2季」「季1」也算卷信息；标记 / 附属词（短篇、番外、后记/後記、动画化、贺图、设定资料、原画集、爱藏版…）清完只剩它们 = 空名 → 用上一级有名字的文件夹，永远不当书名，末尾的才当后缀去掉；不在根上的文件夹里名字含文件夹名的并进这部；最后同一文件夹里规整后（繁简、全半角、大小写、标点空格）同名的分组合成一部。一次性迁移 reading.comic.regroup.v2 重扫全部漫画文件夹。②漫画首页轮播：点封面换下一本（spring 滑动），打开只用「▶ 继续阅读」，滑动照旧。③电子书封面：ReadEpub.Pack 统一压缩包 / 网盘解开的 EPUB 目录 / 已解压目录；顺序 OPF meta cover（id 或路径）→ cover-image → guide cover 页面第一张图 → cover 命名图片 / 页面 → 第一个 spine 页面第一张图 → 名字含 cover 的图 → 第一张 >8KB 的图；封面失败 2 分钟后可重试，阅读器下载完调用 ReadingCovers.retry，生成后发 ReadingCovers.ready 通知书架即时刷新；没封面仍是原来的占位（不加新样式）。
- 1.23.196 (383): 阅读三项。①繁简互通：媒体库搜索的漫画/电子书分区按 ReadName.norm（繁→简、全半角、大小写、去标点）比较书名/作者/章节文件名，另加 Bangumi 原名、中文名、ComicInfo Series（ReadingSearch.extraNames 主线程取）；Bangumi 候选比较的名字加 infobox 别名/別名/中文名/简体·繁体中文名/原名/日文名/英文名/其他名称（BgmAPI.aliasKeys），两边都转简体比较；系列合并原本就用 norm。②书架封面不下整本：ReadingRemoteZip.swift（RemoteZip）——远程 CBZ/ZIP/EPUB 没下载过时，HTTP 先请求尾部 64KB（Range，必须 206 + Content-Range 才算支持，200 立刻断开），解析 EOCD/ZIP64 + 中央目录（ReadZip.parseCD / inflate 抽成共用），再只按偏移读需要的条目（cover*/第一张图、ComicInfo.xml；EPUB 走 ReadEpub.Pack.remote：container.xml → OPF → 封面图）；SMB 用 SMBProvider.readRange（AMSMB2 contents range）；本地源直接 FileHandle。不支持 Range / 解析失败 / 取不到图 → 退回原来的整本下载。封面照旧存 Caches/reading-covers。PDF、图片文件夹不变。③两级分组：系列文件夹下的子文件夹（单行本/连载/番外…，或并进来的「XX 番外」文件夹）记到 ReadChapter.section，一部仍是一张卡；段顺序 正篇(根) → 单行本 → 连载 → 其他 → 番外/短篇/特典/画集，段内按编号；只有一段不分段。详情页「卷与章节」每段一个小标题 + 横排，全部列表页每段加标题（ReadSections）。外传/杂志版/生肉/熟肉/彩色版/黑白版/扫图 也算标记词（清完为空 → 归上级）。一次性迁移 reading.comic.regroup.v3 重扫全部漫画文件夹。没加新占位卡。只编译不出包。commit 1a3bab9，run 48778595723 编译通过，产物已删。
- 1.23.197 (384): 漫画「上色」改为端侧 AI 上色：ColorUNet-Manga-61M（MIT）colorizer-fp16.onnx（66.1 MB）随 app 打包，CI 由 Player/ci/fetch-colorize.sh 从 HF 下载并校验 sha256（不进 git）；引擎 ONNX Runtime 1.30.0 iOS 静态库（MIT，csukuangfj/onnxruntime-libs 预编译，CPU），sherpa 的 onnxruntime 不导出 C API 所以另带。ReadColorize：gray 整页（长边限 1600）+ small（长边 768、32 倍数，meta.json），输出 rgb 保持原亮度；一次只跑一页、autoreleasepool、内存警告释放会话；结果缓存 Caches/reading-colorize（存储与缓存「漫画上色缓存」）；上色开着时后台预上后两页。没有模型时退回旧色调映射。工具面板 UI 不变。 commit dc5ffd4，run 48783607738 编译通过，IPA 161.3 MB（未出包，产物已删）。
- 1.23.198 (385): 阅读代码审查 18 项（只动阅读通道）。高：①删除文件源 → ReadingStore.removeSource 清该源阅读文件夹/书/进度/书签/ReadingMeta/封面/下载文件；②扫描子文件夹列表出错或超 3000 次调用 = 不完整，merge 只增不删；③封面队列改有界（2 并发）、在调用方任务里跑可取消（离屏出队）、单本 90s 超时；整本回退仅限已下载/打开过/小于 50MB，PDF 漫画没下载先用 Bangumi 封面；④ReadingCache LRU 上限（reading-files 3GB、reading-covers/reading-bgm 各 300MB，命中 touch，启动和下载后清），存储与缓存加「清除阅读缓存」行；重扫删书时删本地文件；⑤SMB 4MB 分块 readRange 边读边写盘，下载/写盘移出主线程（.part 临时文件）。中：⑥下载校验 size==f.size + 魔数（PK / %PDF），isCached 也比大小，ZIP/EPUB/PDF 解析失败删缓存；⑦ReadProgress.chapterFileId，先按 id 定位再回退下标；⑧merge 按共同章节文件把旧 id 的进度/书签/meta/封面/漫画设置迁到新 id，purge 删 meta；⑨displayTitle ComicInfo Series 优先，setComicInfo 新 Series 对未锁定书重新补全；⑩CBR/RAR 不支持：扫描跳过并在状态里计数，一次性 reading.cbr.drop.v1 从库里拿掉（未接 libarchive）；⑪TXT 编码：无 BOM UTF-16 按 0x00 分布、GBK/Big5 按常用字命中率打分、去 U+FEFF；⑫Kokoro：内存警告（未在出声时）释放、暂停 5 分钟释放、物理内存 <6GB 下载完不自动切 Kokoro；⑬分组放后台线程，ReadName.clean/norm 结果缓存；⑭电子书/漫画 PDF 后台打开，PDF 搜索后台；⑮报了 size 的「.epub 文件夹」不再额外 list，list 计入上限；漫画模式 .cbz 报成文件夹当文件；⑯RemoteZip 读取 async（不占并发线程池），HTTP 分段 bytes(for:) 非 206 立即取消，EPUB Pack 阻塞读放 GCD 线程。低：⑰BgmGate 先占时隙再睡，429/503 Retry-After 退避后重试一次；⑱order() 先去 [..] 标签、vol 词边界；下一卷/话不跨分段；退后台立即写进度；网盘 EPUB 目录超过 3000 项不写 .hark-done；书内搜索繁简归一。只编译不出包。commit 6b2b620，run 48787914620 编译通过，产物已删。
- 1.23.199 (386): 影视+音频代码审查·高优先级。①全局「当前播放者」PlaybackFocus（V2/A1/A2）：视频 / 音乐（含有声书播客电台）/ 朗读 ReadingSpeech 同时只有一个占有会话、锁屏遥控和 Now Playing；谁 claim 谁出声，其余自动暂停；视频单独注册遥控（播放/暂停/±10 秒/拖动）和 Now Playing，按实例 release（换集时旧播放器晚 stop 不误放）；结束 0.8 秒后 setActive(false,.notifyOthersOnDeactivation)；来电中断统一处理，只恢复中断前在放的那个；音乐 / 朗读的遥控 target 不是当前播放者时返回 noActionableNowPlayingItem，锁屏只由当前播放者写；有声书/播客锁屏 ±15 秒（A18 部分）。②V1 VLC/MPV 提前 EOF 或出错（已放 >10 秒、离结尾 >5 秒）不算播完：重新取播放地址从断开处继续，最多 3 次；MPV 重开先清请求头。③V3 扫描时源还没恢复：先等最多 15 秒，不在的源记为失败文件夹，保留条目。④V4 flushMeta 带上分级/地区/合集/logo/nfoTmdb/豆瓣/分集简介，重扫 buildItems 带 logo/nfoTmdb/分集简介，刷新在线数据跳过 tmdbId<0 的本地 NFO 条目。⑤V5 文件名：季文件夹（Season N/第N季/Specials→S00）始终参与，补「 - 05」集号，年份优先括号内、否则最后一个。⑥V6 rescanDir 按目录边界判断，同源但不在该目录下的文件保留。⑦A3 音乐中途失败 / FailedToPlayToEndTime：重新取地址 + 跳回原位置（最多 2 次），换 MPV 时带上位置，暂停 20 分钟以上恢复时重取地址。⑧A4 音乐重扫：子文件夹列不出 / 到 20000 上限的整棵保留，.cue 读失败保留原分轨。 commit 920c3d6（首次 1191a6d 编译失败已修），run 48791960389 编译通过，产物已删。
- 1.23.200 (387): 影视/音频审查·中低优先级第一批。音频：A5 曲库启动读盘与扫描结果合并（不再二选一），读完前不扫描，有文件解码失败（≠不存在）时不清理孤儿、不把 folders.json 写成空；A6 有声书拆分迁移：备份与当前文件合并读取、坏分源文件跳过并原样保留、曲目先写临时目录核对后整体替换、最后才写 folders.json；A8 有声书/播客下一章不预加载（保证跳片头和续播）；A9 睡眠「本章结束」先判断，停下时只指到下一章不加载；A10 进后台立即存进度并同步写盘（beginBackgroundTask）；A12 播客 Atom link rel=enclosure / media:content / id / published，无 GUID 用去参数地址当 id，刷新与旧列表合并（同地址沿用旧 id、旧集保留），补单数字日、带小数秒 ISO8601、yyyy-MM-dd，地址百分号编码；A14 CUE 无 BOM 时 GBK/Big5 打分、反斜杠路径、两个 .cue 指向同一整轨只拆一次，M3U 订阅编码检测；A20 purgeDeleted 保留 MV 仍在用的封面，暂停时停掉刷新计时器。影视（在用户改优先级前已完成）：V13 localFirst 默认开、NFO GBK/Big5 解码；V14 豆瓣关着不跑 enrichDouban；V15 字幕编码改用打分检测（含无 BOM UTF-16、去 BOM），副字幕同；V16 Resume.clear 写墓碑（ms=0, at=现在），同步按时间比较不再被旧进度写回；V18 扫描前后台读入 SnapshotDB。 commit 2374b44（首次 0846a86 编译失败已修），run 48795501966 编译通过，产物已删。
- 1.23.201 (388): 审查第二批（按用户 21:27 要求先音频后影视）。音频：A7 扫描认出歌换位置时，续播进度 / 最近一集 / 歌词缓存 / AudioProbe 音质缓存 / 本机离线缓存文件一起换到新 id；A11 电台：结束 / 失败 / 断流按 1-2-4…30 秒退避重连同一个台（最多 8 次，不跳台），NWPathMonitor 网络恢复立即重连，AVPlayerItemMetadataOutput 读 ICY StreamTitle / HLS 标题显示在锁屏，Now Playing 标 IsLiveStream，直播禁拖动和「上一首」回到开头，暂停后继续重新连到最新；A15 AudioProbe 缓存上限 8000、编码写盘放后台并合并 2 秒内多次写，mdhd 越界检查；A16 离线缓存 md5 记忆、store(ofTrack:) 用 id 索引；A17 按源采样率 setPreferredSampleRate；A18 有声书/播客锁屏改倍速（changePlaybackRate）。影视：V9 TMDB 统一令牌桶（约 4 次/秒）+ 429/5xx 按 Retry-After 退避重试 2 次；V11 TMDB 图片直连失败改走 wsrv.nl，记住可用路线；V12 本地 NFO 图片另存 Application Support，缓存被清后自动补回；V19 播放进度按 5 秒时间间隔保存，暂停 / 拖动 / 进后台各存一次；V20 繁体或含日文假名的片名在简体偏好下仍取 zh-CN 译名，tmp/subs 启动时清 3 天前的。 commit 9a35758，run 48798031053 编译通过，产物已删。
- 1.23.202 (build 389): 影视 V7 路径变了按「文件源+文件名+大小」一对一迁移进度/已看/拆分/坏文件记录（先备份到 Application Support/VideoIdBackup，只复制不删旧）、移除状态按签名跟随；V8 newOnly/snapshotOnly 改为随扫描传参（去掉 ScanCenter 全局开关），排队扫描合并模式，单部重扫/重列/同步套用串行化并等全库扫描结束；V9 分季信息取不到记网络失败（404 除外）不进失败账本、每部剧分季并发限 2；V10 动画绝对集号按 TMDB 每季集数换算 S/E（absEp 标记，重扫保留）。 commit e259ca9，run 48802914346 编译通过（一次过），IPA 已交付。
- 1.23.203 (390): 阅读库分组 + 电子书封面（只动阅读通道）。①漫画：同一文件夹里开头两个以上拉丁词相同的（Carnet de Voyage L'Inde / La Chine…，去重音大小写比较）分组为一部；不在添加根上且这类占文件夹 ≥60% → 整个文件夹（连 Bonus 图片夹）当一部、文件夹名当书名；在根上用共同前缀当书名（ReadName.prefixClusters）。②电子书：同名（规整后）同作者的多格式 / 多副本合成一张卡，优先 epub > azw3/mobi > pdf > txt；去掉卷号（권/화/巻/卷/册/冊/部/第N卷/vol/book/part/上中下册/末尾编号）和외전/번외/番外/外传后同名 → 一部系列（ReadName.bookCore，外传排最后），书架点系列进详情页（复用漫画系列页），每卷打开自己的文件，进度存「系列id#文件id」并汇总回系列（rollUp），清进度连各卷一起清。③迁移 reading.regroup.v4 重扫全部阅读文件夹，merge 按文件 id（含被合并掉的格式 alias）把旧进度/书签/封面搬到新 id（电子书系列搬到对应卷）。④EPUB 封面：每个候选必须能解码成图才采用，否则继续试下一个（cover 命名含 表紙/封面/표지/front）；Range 打开失败重试一次；Range 取不到图时整本下载取封面（不再限 50MB/打开过，仅 >300MB 跳过）。BL 两本（BL 咖啡店體驗篇 / 漫畫家的戀愛盛宴）只共一个「BL」标签，不合并。 commit a618acc，run 48807137022 编译通过（一次过），未出包，产物保留。
- 1.23.204 (391): 影视首页 hero 海报按 2:3 完整显示，顶边贴屏幕顶（不再裁上半部），hero 高 1.58×宽，iPad 不变。
- 1.23.205 (392): 歌词/播放页 PDOF 背景去掉封面底边硬分割线（条带跳过底 2%，模糊从封面底上方 20pt 起），缓存键 v3。
- 1.23.206 (393): 首页「最近更新」卡片改为 Button+path.append，整卡可点进详情页。hero 随机换海报+点击进详情保持。
- 1.23.207 (394): 音乐 Cover Flow 停稳时按偏移量算最近一张重新居中（onScrollPhaseChange idle）。
- 1.23.208 (395): 音乐顶部 Cover Flow 改为 Stand-alone：不用 ScrollView，按位置自排版+DragGesture+弹簧吸附整数位，中间永远正对，两侧 60° 叠放；取代 1.23.207 与 CoverFlowSnap。
- 1.23.208 build 出包（含 204–208）
- 1.23.209 (396): 音乐刮削手动结果点选即写入并关闭；专辑 ⋯ 加「刮削元数据（手动选）」/单曲列表子菜单。
- 1.23.210 (397): 季号支持 3 位（S100E01、Season 123、S100 文件夹），之前 \d{1,2} 只认到 99 季（百家讲坛 TMDB 237020 有 ~555 季）。需重扫。
- 1.23.211 (398): 首页 hero 海报顶边贴屏幕最上方（分页 TabView/slide ignoresSafeArea top）。
- 1.23.212 (399): 阅读下拉刷新只扫当前页类型（漫画/电子书），扫描状态只在对应页面显示（statusKind）。

## 1.23.213 (400) — 电子书阅读页重设计 + 听书
- 顶栏改为 返回 · 目录 · Aa · ⋯；底部悬浮听书条（人声头像、上一句、播放/暂停、下一句、倍速、进度）。
- Aa 阅读外观：字号滑条、主题卡片（标准/纸张/护眼/夜间）、翻页方式、字体（含导入字体，harkfont:// 提供给 WKWebView）、行距、边距。
- 听书设置：引擎 系统/Kokoro/Edge（新增 Edge 在线人声 ReadingListen.swift EdgeTTS，失败自动改系统语音）、倍速刻度尺、定时关闭（本章完/30/60/90 分）、循环（本句/本章）、背景音乐（自选文件循环，Reading/listen-bgm）、跟读显示（跟随翻页、高亮颜色、底色/下划线/左竖条）。
- 朗读逐句高亮；系统语音改为按句排队。
- ⋯ 菜单：搜索全书、书签、书签与目录、笔记与划线、重命名（reading.titles，重扫保留）、从阅读库删除。
- 选中文字菜单：划线 / 笔记 / 从这里朗读；笔记存 Reading/notes.json，目录页新增「笔记」标签。
- 存储与缓存新增「听书背景音乐」「阅读导入字体」两行。

## 1.23.214 (401) — 漫画章节名 / 合并 / 封面
- 系列详情章节卡只显示章名（ReadName.chapterName：「0 5 序章」→「序章」，「1 第01话」→「第01话」），去掉「已读 · CBZ」行（已读勾保留）；全部章节列表同样去掉序号和格式。
- 详情大标题用系列名（ComicInfo Series 优先，Title 只是章名）。
- 同名漫画跨文件夹 / 跨来源合并（显示层 ReadingStore.merged()，按 ReadingMeta.displayTitle 规整；章节去重、按话数排序；ReadChapter.sid 记来源）。
- 封面：漫画系列优先 Bangumi 在线封面；扫描封面取第 1 话（跳过序章 / 番外），包内 cover/folder/front 优先，前 4 页里挑彩色、跳过白页 / 黑页 / 小图（ReadCoverPick）；旧漫画封面缓存清一次（reading.cover.v214）。

## 1.23.215 (402) — 分组键 / 匹配打分 / 兜底数据源
- 分组：在线作品 id（Bangumi subject / AniList）相同的漫画并成一部（merged() 里按 id 合并组）；汉化组 / 来源标记再多去掉「集云数据」「扫图」「个人汉化」。
- Bangumi 匹配打分：名字相似度（别名、繁简）+ ComicInfo 作者 +0.15，≥0.78 才自动采用（原 0.62），低分保持「未找到匹配」，用现有「手动匹配信息」。
- 兜底：Bangumi 没匹配用 AniList GraphQL（免 key，MANGA；extraLarge 封面、native/romaji/同义名、简介、评分、作者），ReadMeta.anilist。
- 电子书：OPF dc:identifier 取 ISBN（ReadISBN，reading.isbn），书里没封面时查 Open Library → Google Books。

## 1.23.216 (403) — 阅读「扫描详情」
- ReadingImport.swift：ImportStage（queued/copying/parsing/searchingMetadata/matching/downloadingCover/saving/completed/failed），对用户显示 排队 / 读取中 / 补全资料 / 完成 / 失败。
- 阅读首页扫描进度胶囊可点，弹出「扫描详情」sheet：进行中 / 失败 / 已完成分组（有条目才显示），每行小封面 + 文件名 + 状态胶囊，失败行写原因 + 重试。
- 胶囊在扫描结束后：有补全资料中显示「正在补全资料 N 本」，有失败显示「N 项扫描失败」。网盘 / SMB / WebDAV 直读，无复制阶段，从读取中开始。只在本次运行内记录。

## 1.23.217 (404) — 漫画 RAR / CBR
- ReadingRar.swift：系统 libarchive（libarchive.tbd + App/ReadArchive.h 声明）读 RAR4 / RAR5，流式按需读取（游标往后读，回翻才重开），不整包解压；图片自然排序，跳过 __MACOSX / 隐藏文件 / 路径穿越。
- 扫描恢复 .cbr / .rar 入库；分卷后续卷（.part2.rar / .r00）跳过并在扫描详情记失败原因；加密 / 打不开的 RAR 在生成封面时把原因写进扫描详情。
- 阅读器 .rar 分支用 ReadRarPages；封面 / ComicInfo.xml 与 CBZ 同一套（ReadCoverPick）。远程文件按现有下载缓存后再读。

## 1.23.218 (405) — 从「文件」导入书籍
- 阅读首页标题右侧 ＋（原来没有添加入口）→「添加到阅读」sheet：添加文件夹来源（切到 文件源 并打开添加来源）/ 从「文件」导入书籍。
- fileImporter 多选，类型限定 cbz/cbr/zip/rar/epub/pdf（UTType filenameExtension）；security-scoped + NSFileCoordinator 复制到 Application Support/Reading/Imported；同名同大小跳过。
- 导入进扫描详情：读取中（copying/parsing）→ 补全资料（漫画）→ 完成；失败写原因。书用固定 sourceId（ReadImported.sid），ReadingFiles 直接读本机副本，合并 / ComicInfo / 封面 / 匹配同一套。
- 详情 ⋯「删除本机副本」；从阅读库移除时也删副本。PDF 归到当前页（漫画 / 电子书）。

## 1.23.219 (406) — 阅读元数据在线请求规范
- ReadNet：统一 UA「HarkPlayer/版本 (jaksonou0315@gmail.com)」；按站点限速（Open Library ≤3 次/秒，AniList / Google Books ≤1 次/秒，Bangumi 原有 1.1 秒）；429 / 5xx 退避重试（Bangumi 也扩到 5xx）。
- 结果缓存到 Caches/reading-net（同一 ISBN / 搜索词不重复请求）；404 / 查无封面记 miss，7 天后再试。ISBN 只在书里没封面时才查。AniList 只在 Bangumi 失败后、按书串行兜底。
- 失败在扫描详情显示「补全资料失败」+ 重试。存储与缓存新增「阅读元数据缓存」。

## 1.23.220 (407) — 匹配证据
- ReadISBN.normalize：ISBN-13 校验（1/3 加权模 10）、ISBN-10 校验（模 11，末位 X），无效丢弃；ISBN-10 一律转 978 ISBN-13。
- 电子书有有效 ISBN：ReadingMeta.fillISBN 按 ISBN 查 Google Books → Open Library 拿书名 / 作者 / 简介 / 封面，ISBN 一致才采用（沿用 ReadNet UA / 限速 / 缓存）。
- 漫画自动采用要两项证据：书名 ≥0.95 且作者 / 年份差 ≤1 / 卷数接近之一；或书名完全一致且只有这一个高分候选。AniList 兜底同样要求唯一高分。不满足保持「未找到匹配」，前 5 个候选（带匹配度和依据）存 ReadMeta.suggest，「手动匹配信息」直接列出不重搜。已匹配 / 已锁定的不重算（setComicInfo 不再重排已匹配的）。

## 1.23.221 (408) — 歌手别名语言标记
- MusicArtistAlias：新键 music.artistLang（规整名 → zh-Hans / zh-Hant / ja / ko / en），旧数据不迁移，没标记按文字猜。
- 来源：Apple Music 中国区中文名记 zh-Hans；MusicBrainz 别名 locale 直接用（同一次查询顺带取，不加请求）；含假名 ja、含谚文 ko；全汉字且 MB 国家 JP 记 ja。
- display 顺序不变；标成 ja 的全汉字名排日韩一档；中国区中文名若就是标成日文的那个汉字名（规整后相同）不当中文。标记按名字存，手动合并 / 拆开自动跟着走。已查过的歌手不重查，以后新查的才带标记。

## 1.23.222 (409) — 歌手外部 ID / 合唱归多位
- 标签：TagLib 与 FLAC Vorbis 读 MUSICBRAINZ_ARTISTID、MUSICBRAINZ_ALBUMARTISTID、ARTISTS 多值（MusicTrack.mbArtistId / mbAlbumArtistId / artistsTag；需重读标签）。
- 外部 ID：music.artistMBID（主名 → MBID，MusicBrainz 原有查询顺带取，含 disambiguation 存 music.artistMBDisamb）、music.artistAppleId（主名 → Apple artistId）。
- 同名不同人：同一歌手名下专辑的 MBID 不同 → 分成两位，名字后加「（disambiguation）」；没 MBID 证据的照旧。自动别名合并两边都有 MBID 且不同就不合并；手动优先。
- 合唱：ARTISTS 多值优先，否则按分隔符拆，拆出的每个名字都得是库里已有歌手 / 别名（整体乐队名不拆）；歌出现在每位成员歌手页的合作区；成员都在库里的合唱名不再单列在歌手列表。专辑仍归专辑歌手一位，歌曲标签不改。

## 1.23.223 (410) — 歌手简介 / 专辑简介
- MusicBio.swift：打开歌手页 / 专辑页才查。主源网易云音乐（search/get/web 搜歌手 type=100 → artist/introduction；专辑 type=10「专辑名 歌手」→ v1/album description），歌手名（含别名、繁简）唯一对上、专辑还要专辑名一致才用。歌手备用维基百科（MBID → Wikidata P434 → zhwiki zh-cn / enwiki REST summary，8 秒超时静默）。
- 出生 / 国家 / 流派：MusicBrainz 别名查询时顺带存 music.artistMBInfo（life-span begin、country、tags 前两个译中文），不加请求。
- 缓存 Caches/music-bio：命中 30 天，查无 7 天；UA 同 219，网易云 0.5 秒 / 其他 1 秒一次，429/5xx 退避一次。去 HTML、转简体。
- 界面：歌手页底部「关于」卡（4 行 + 更多全文 sheet；出生、流派两栏没有就不显示；卡下来源）；专辑页播放键下两行简介 + 更多。没简介整块不显示。存储与缓存加「歌手与专辑简介」。

## 1.23.224 (411) — 在线歌词多来源
- MusicLyricSources.swift（LyricSrc）：自定义接口 →（歌名/歌手含谚文时 Bugs）→ 网易云 → QQ 音乐 → 酷狗 → LRCLIB → Genius；无中日韩文字的歌 LRCLIB 提到网易云前。
- 匹配：歌名去括号后缀、繁简归一 + 歌手（含 ArtistAlias 别名）一致 + 时长差 ≤3 秒；同一来源有逐字优先逐字。
- 网易云 lrc / yrc 逐字 / tlyric 翻译，JSON 元信息行转普通行（作词作曲保留）；QQ lrc + 翻译（QRC 逐字未做：需 QQ 自有 DES 变体解密）；酷狗 KRC 解密（异或 + zlib）逐字 + language 翻译；Bugs 逐行；Genius 页面歌词容器纯文字兜底（8 秒超时）。
- 逐字转增强 LRC，翻译写成同时间戳第二行。触发不变（仅点在线搜索）。刮削页手动搜索合并五家，来源标「· 逐字」。UA/限速同 MusicBio。

## 1.23.225 (412) — 音乐元数据多来源 + 歌词补 Melon/VIBE + 连不上暂停
- MetaSrc（MusicMetaSources.swift）：网易云、QQ 音乐、Deezer、Bugs、Melon、Genie、Naver VIBE、YouTube Music、SoundCloud、JioSaavn、Beatport（流派/BPM/调性），都不用登录。顺序按歌曲文字：中文 网易云→QQ→Apple→Deezer→MB；韩文 Bugs→Melon→Genie→VIBE→Apple→网易云→MB；其他 Apple→Deezer→MB→网易云；兜底 YouTube Music→SoundCloud→JioSaavn→Beatport。自动刮削按顺序查到确定结果就停；手动搜索全部合并、标来源。封面取各家大图。歌手别名 / 繁简也算对上。刮到流派写入歌曲。
- 歌词（并入）：韩文 Bugs→Melon→VIBE（同步优先，纯文字排在所有带时间轴来源之后、Genius 之前）；手动搜索加 Melon、VIBE。
- NetHealth：同一主机连续 2 次连不上 → 暂停 10 分钟；NWPathMonitor 网络变化（开关 VPN）立即恢复。歌词、简介（含维基）、元数据新来源都走它。

## 1.23.226 (413)
- 整张专辑刮削弹窗（MusicAlbumScrape.swift）：专辑 ⋯「刮削元数据（整张专辑）」→ 专辑卡 + 元数据/封面/歌词开关 + 自动刮削（MusicScrapeJob.run 尊重开关，歌词逐首限速）+ 手动搜索专辑（Apple Music / MusicBrainz / 网易云 / QQ，按文字排序，行出现时才取曲目算 N/M 首对上）→ 配对页（时长优先 ≤3s，其次曲序；差 8 秒以上标黄不套用；点行改配/不配）→ 套用（元数据第一首带 wholeAlbum 防拆，moved 映射；封面替换；歌词逐首走 MusicOnline.lyrics）。
- 修 1.23.225 编译错误：MusicBio.swift:97 `??` 右侧 async。

## 1.23.227 (414)
- 修 226 编译：AlbumPairing.pair 表达式拆开（type-check 超时）。
- 1.23.228 (415): QQ 音乐 QRC 逐字歌词单独通道（MusicQRC.swift：lyric_download.fcg → QQ 版 3DES → zlib → 增强 LRC），失败退回 QQ 逐行；qqSearch 带 songid。
- 1.23.229 (416): 阅读·电子书首页亮色新版（浅紫→白背景、「电子书 N 本 · M 本在读」、波浪顶边在读横幅轮播、白卡继续阅读+紫进度/播放键、最近添加 2:3 白边大封面，箭头到全部书架）；漫画首页不动。
- 1.23.230 (417): 字幕 / 歌词存回网盘（DriveSave.swift 单独通道）：在线/AI 字幕存「视频同名.online|ai.ext」，在线歌词存「歌曲同名.lrc」，同名不覆盖；id 型网盘列表加 meta pid（重扫后生效）；115 上传抽成 Pan115SyncIO.upload；WebDAV/SMB putFile。
- 1.23.231 (418): 123 云盘下载缺 Etag 时先按文件 id 调 /file/info 补 Etag/S3KeyFlag（电子书报「请输入 Etag」）。
- 1.23.232 (419): 漫画/电子书 删除源文件（ReadingDelete.swift：书架长按 + 系列详情 ⋯；系列删全部卷/话，跨来源按各自源，全部成功才移出阅读库）。
- 1.23.233 (420): 漫画/电子书「本体 + 增补/番外/外传/特别篇/新装版/完全版/画集…」并成一部，增补部分作为分段（ReadName.extraBase；电子书 bookVol 加 增补/新装版/完全版/爱藏版）。
- 1.23.234 (421): 123 云盘 Etag 还缺时：/file/info 两种大小写都读；仍没有就列父文件夹/按文件名搜，按 id 找 Etag。
- 1.23.235 (422): 根因修复 123 电子书「请输入 Etag」：1.23.198 扫描按 size>0 把 123 上解开的 EPUB 文件夹当文件。改为先列里面（解开的 EPUB 保留文件夹，空/列不出才当文件，其它往里扫，上限到了标不完整）；123 列表存 Type(meta t123)；.cbz 文件夹同查。旧条目读/做封面时问 123 是否文件夹，是就整个拉（无需重扫）；isCached 认 exploded 标记。123 下载/删除前 facts()：Etag+S3KeyFlag 非空且非文件夹才调接口，否则明确报错。
- 1.23.236 (423): 听书换音色/引擎当场生效（ReadingSpeech 监听设置，清掉已合成句子从当前句重读；Edge 失败后换音色会重试 Edge）；听书设置分项：定时关闭/循环播放/背景音乐/跟读显示改成行，各自弹小面板（ListenPanelSheet）。
- 1.23.237 (424): 电子书朗读中点屏幕中间可收起听书条（listenHidden），再点出顶栏和听书条；开始朗读时重新显示。
- 1.23.238 (425): 电子书「生成目录」（ReadingTocGen.swift）：没有自带目录时目录页显示按钮；EPUB/TXT 按行识别章节标题（可跳到章内位置）、PDF 取文字或 Vision 识别页面上半部；按书缓存，可重新生成；TXT 无「第X章」时试「1.」「一、」。
- 1.23.239 (426): 123 facts() 只强制 Etag（S3KeyFlag 按 123 原样传，新列表条目不再为缺 S3KeyFlag 现查）；字段名大小写兼容；报错带文件名；解开的 EPUB 里 0 字节文件直接写空文件。
- 1.23.240 (427): 电子书阅读页面板统一风格（ReadPanelHeader/readPanel/readRows/readCard，配色跟阅读主题）：阅读外观、目录/书签/笔记、⋯、搜索、听书设置及分项面板、人声列表；生成目录按钮改卡片色。
- 1.23.241 (428): Edge 人声修复：微软已拒绝 v1 Sec-MS-GEC（沙箱实测握手失败，v2 成功），移植 edge-tts 7.x v2 令牌（EdgeGEC，CS64+SHA-256），版本号 2-143.0.3650.75，加 muid Cookie。
- 1.23.242 (429): 电子书朗读「声音广场」（ReadingVoicePlaza.swift：分类/筛选/收藏/最近/离线、长按详情试听三段、只用于本书/设为默认、底部播放条 ±15 秒、倍速/定时/循环/背景音乐/跟读子面板）；按书专用声音 reading.bookVoice.<id>；电子书所有面板改纸张主题磨砂（ReadPaper）。
- 1.23.243 (430): 扫描详情实时进度（当前子文件夹、已读文件夹数、找到文件数、用时、边找边列）；读不到的子文件夹/超上限记失败，暂不能读格式/分卷 RAR 记「跳过」；扫描不完整时，所在文件夹已列出但文件不在的旧书不再保留；123 列表过滤 Trashed。
- 1.23.244 (431): 音乐播放页歌词态封面下半段渐隐融进模糊底色，去掉硬分界线。
- 1.23.245 (432): 环境音单独通道「静」（JingMixer 自有播放器，不经 MusicPlayer；声音库/混音/我的、场景动画、定时渐弱、鸟鸣唤醒、入睡模式；18 个 Moodist 声音在 Resources/Jing；灵动岛未做；不接管锁屏控制）。音乐页「环境音」标签常驻，点开全屏。
- 1.23.246 (433): 环境音「静」升级 v5.1：88 个声音（新增交通/城市/物品分类、双耳节拍）、声音库搜索、SceneLayersV5 背景动画、入睡模式常驻退出按钮与更亮的控制；iPad 适配（声音格子自适应列数、播放/混音/我的限宽居中、播放页 page 尺寸、入睡时钟放大）。
- 1.23.247 (434): 环境音按需下载：初版 18 个声音 + silence 随包，v5 新增 70 个放 hark-rss 公开分支 jing-a/jing-b（jsDelivr → fastly → GitHub raw），第一次点时下载到 Application Support/Jing/sounds（JingDownloads.swift）；格子右上角显示未下载/下载中/失败；混音里缺的先下完再载入；存储与缓存加「环境音下载」。
- 1.23.248 (435): 漫画单独分类（墨与纸样式）：媒体库右上角新增「漫画」按钮 → InkComic.swift 书架（全部/在读/收藏、搜索、排序、书架/列表、继续阅读卡、玻璃搁板）、详情（模糊头图、封面信息、朱红继续阅读、收藏、目录正倒序按段）；原阅读页只剩电子书。阅读器换墨与纸外观：40 无色玻璃圆按钮、标题点开目录、收起工具、40 高进度胶囊（白色，日漫滑杆从右往左）、66×96 缩略图、三排 32 胶囊 + 页脚外加无色玻璃背板（InkReaderTools），新增自动巡航（reading.cruiseSec）；分镜/手势收进 ⋯。漫画主页第四个标签「我的」（InkComicMine：默认阅读模式、AI 翻译默认、上色、漫画文件夹、添加/导入、重扫、清记录），不放 App 设置。文件源 › 阅读只列电子书；音乐扫描跳过漫画文件夹（影视/电子书原本就跳过）。
- 1.23.250 (437): 漫画换回墨与纸原版代码（Player/App/MoYuZhi/：MYZComicApp 书架/详情/阅读器/我的、MYZImporter 书库与导入、MYZMetadata、MYZReaderPro、MYZWebDAV，界面原样）。媒体库右上角「漫画」全屏打开 MYZRootView（书架/我的 两个标签），在根页从左边缘右滑退出。MYZBridge.swift：阅读频道已扫描的网盘漫画进同一书架（页按需从网盘下载到 ReadingFiles 缓存，进度写回 ReadingStore，收藏用原 comic.favorites，改名/简介/换封面存 myz.overlays，删除 = 移出阅读库不删网盘文件）；本机导入 ZIP/CBZ 用 ReadZip、RAR/CBR 用 libarchive；共享文件夹改为 文档/漫画。搜索结果等打开漫画也走墨与纸阅读器。删除 InkComic.swift；改名：RootView/Keychain/Bangumi/EditInfoView/AITranslator 加 MYZ 前缀；修 PageView.colorize 的 page 遮蔽编译错误。
- 1.23.251 (438): 电子书换成「阅」原版代码（Player/App/Yue/：主页/书库、详情、编辑信息、TXT/EPUB/PDF 阅读器、主题与设置、阅读目标、书签、高亮笔记、全文搜索、听书页与声音广场 VoicePickerView、Wi‑Fi 传书，界面原样；只删 @main、类型统一加 YUE 前缀）。媒体库右上角「电子书」全屏打开阅的主页，在根页从左边缘右滑退出。YUEBridge.swift：阅读频道已扫描的网盘电子书（含系列的每一卷、本机导入的电子书）进同一书库，第一次打开从网盘下载到原阅读缓存再用阅的解析器解析到 Application Support/Yue/Books，进度写回原电子书进度；网盘书的编辑存 drive.json；删除 = 移出阅读库不删网盘文件。阅的数据（library.json/Books/Fonts/stats.json）放 Application Support/Yue，不放文档根目录。阅的 Edge 语音换成 v2 Sec-MS-GEC（EdgeGEC）。搜索结果、系列页打开电子书也走阅的阅读器。删除 1.23.249 的阅改编版和旧电子书阅读器：ReadingYueHome/ReadingYueReader/ReadingEbookReader/ReadingTocGen/ReadingVoicePlaza/ReadingListenUI/ReadingVoiceSheet；旧朗读引擎要用的 ReadVoicePref、ReadEbookStyle.fonts 移到 ReadingSpeechSupport.swift。
- 1.23.252 (439): 影视首页/品牌页大海报背景同步轮播 — HeroBackdrop.swift (HeroSync @Observable: urls/pos/预模糊小图；HeroBlurBackdrop 独立背景层，按 pos 小数交叉淡入淡出 + 暗色渐变)；HeroCarousel 每页 onGeometryChange 报实时位置，自动轮播同段动画；海报底部改为渐隐 mask（有同步背景时）。
- 1.23.252 补：去掉全 App 动态 Mesh 背景（TimeMeshBackground 改为固定 HomeStyle.bg 深色底；音乐、阅读、设置、详情等所有用它的页面都变静态）。影视首页/品牌页有大海报时用新的同步模糊背景。
- 1.23.252 补：影视详情页 Cinematic Transition — 新 DetailZoom.swift：iOS 18 原生 .navigationTransition(.zoom) + .matchedTransitionSource（海报图本身，带圆角），首页各排/大海报/最近更新/品牌页/分类墙/搜索/媒体库/相关推荐 → 详情页共享元素放大，返回与侧滑返回反向缩回原海报，可打断可连点；DetailRoute(itemId, 排|id) 压栈，同一部作品在多排出现时缩回到点的那张；Namespace 走环境值 detailZoomNS（首页、搜索、媒体库三个栈根）。详情页背景改为作品 backdrop → TMDB backdrop（TMDBDetails 新增 backdrop）→ 海报 的全屏高斯模糊 + 暗色渐变（静态独立图层，HeroSync.blur 缩小模糊一次按地址缓存，和首页大海报共用）；顶部大图随滚动收缩（DetailHeroScroll 独立小对象，只做 scale/offset/opacity，背景/前景两层分开）；标题、评分、播放、操作行、简介、剧集、演员、推荐等一次性渐次淡入上移（错开 12ms，整组 < 0.35 秒）。
- 1.23.252 补：音乐专辑页 Cinematic Transition（第二阶段）— 新 MusicAlbumZoom.swift：MusicRoute 新增 albumZoom(专辑 id, 「m|排|专辑 id」)，音乐主页最近添加专辑 / Cover Flow（只封面不含倒影）/ 最近添加专辑全部 / 专辑网格 / 歌手页最新发行·专辑·单曲与 EP·全部专辑 / 地区页 / 系列页 / 音乐搜索（空页最近添加 + 结果）的封面用 matchedTransitionSource（格子自己的圆角）→ 专辑页 .navigationTransition(.zoom) 放大到顶部全宽大封面，返回/侧滑反向缩回原格子；Namespace 复用 detailZoomNS（影视首页、影视搜索栈已有，音乐搜索栈新加）。专辑页背景改为封面缩小高斯模糊（HeroSync.blur，内存缓存）+ 封面主色深色遮罩的静态独立图层（固定深色底 → 模糊封面一次性淡入）；主色 24×24 小图后台分桶取（AlbumLook.dominant），内存 + Caches/album-palette.json 缓存，用于遮罩和「播放」胶囊颜色。标题区 / 按钮 / 简介一次性淡入上移，歌曲行逐行出现（错开 40ms，只错开前 12 行）；减弱动态效果只淡入。功能、菜单、按钮位置不变；播放页、有声书栈里的专辑入口仍普通推入。未编译。
- 1.23.252 补：音乐歌手页 Cinematic Transition（第三阶段）— 新 MusicArtistZoom.swift：MusicRoute 新增 artistZoom(歌手名, 「a|排|歌手名」)（MusicZoom.artistRoute / musicArtistZoomSource），音乐主页「常听艺术家」/ 歌手网格 / 地区页歌手 / 音乐搜索（热门歌手 + 结果）的圆形头像用 matchedTransitionSource（clipShape(Circle())）→ 歌手页 .navigationTransition(.zoom) 圆形放大到全宽大图（底部渐隐），返回 / 左边缘侧滑反向缩回，可打断；专辑页里的「歌手名 ›」、播放页「前往艺术家」、排行榜仍普通推入。歌手页：滚动位置进 ArtistHeaderScroll（独立 @Observable，只有背景 / 顶栏读）；大图 visualEffect 0.5x 视差 + 淡出，下拉最多放大 1.15x；背景改为歌手图（无则最新专辑封面）HeroSync.blur 模糊（AlbumLook 缓存共用）+ 深色遮罩的静态独立图层，只 0.2x 平移；滚过约 300pt 顶栏出现毛玻璃 + 32pt 圆头像 + 小名字，大播放键滚出后顶栏中间出现小播放键（同一动作），返回和 ⋯ 位置不变。多语言同一歌手：ArtistAlias.runAuto 本机规则（简繁 Hant-Hans、大小写、空格标点 · ・ . - _、括号、粉丝昵称表 霉霉/水果姐/卡姐/碧梨）先合并一次再联网；MusicBrainz 别名查询从只查拉丁名扩展到中文 / 日文 / 韩文名（同组已有命中的不再查，1.1 秒/次，结果存 music.artistAliasMB）；合并仍写原别名表 music.artistAlias，手动合并 / 拆开优先，不迁移不清数据。歌手页加「名字写法」小块（只展示）。菜单、按钮位置不变。未编译。
- 1.23.252 补：播放器展开（第四阶段）— 新 MusicExpand.swift：音乐播放页不再用 sheet（RootView 去掉 .sheet(isPresented: showNowPlaying)），改成 TabView 上的同层覆盖层 MusicExpandHost，从迷你条「长」出来：迷你条封面是共享元素（手动帧插值，起点 = MiniPlayerBar 上报的全局位置，拿不到 / 附件位坐标系不对时按标签栏上方估算），容器从迷你条框和胶囊圆角插值到全屏；点迷你条或往上拖展开（手指跟随，过 35% 或快速上划完成），往下拖或点顶部把手收起（过 35% 或快速下划，否则弹回），动画中可按住打断。进度只在 MusicExpand（@Observable，自己逐帧算弹簧），只有覆盖层外壳读，播放页不读；播放状态只在 MusicPlayer，展开收起不碰。MusicPresence.showNowPlaying 改为计算属性，原来设 true 的地方照旧打开（音乐 → 展开，有声书 / 播客 → 原 sheet showBookPlayer，有声书播放页不动）。背景改为覆盖层独立图层 NowPlayingBackdrop：模糊封面（HeroSync.blur，AlbumLook 缓存）+ 主色深色遮罩（AlbumPaletteStore），换歌两层叠放 0.42 秒交叉淡入，没准备好留上一张；电台仍是主色渐变。大封面换歌横滑（下一首从右、上一首从左），封面上左右滑 = 下一首 / 上一首（原 next/previous）；迷你条小封面换歌交叉淡入。歌词态改为大封面缩到左上小封面（歌名、歌手旁边，同一张 morphCover），歌词淡入，点小封面 / 歌名回封面卡；歌词态存在 MusicExpand，换歌、收起再展开保留。按钮、布局、图标位置不变。未编译。
- 1.23.252 补：专辑页/歌手页细化 — 新 MusicTransitionKit.swift（只给音乐用）：MusicMotion（统一时长/弹簧/错开 + progress/lerp 插值）、MusicArtwork（先显示格子同缓存键的图，后台 preparingThumbnail/preparingForDisplay 解码高清再换）、MusicBlur（长边 200px CIGaussianBlur+clampedToExtent，内存+Caches/music-blur 磁盘缓存）、AlbumLook.look/prefetch（模糊图+主色后台算、同图只算一次，推入时预取）、DynamicAlbumBackground（黑底→模糊封面→[专辑页]慢速主色流动 MeshGradient 低不透明度、减弱动态效果静止→竖向渐变[黑0.18,主色0.18,黑0.72,黑]→中下部渐变）+ BackgroundCrossfade（两层叠放 0.5 秒交叉淡入、旧图留到新图好、版本号只认最后一次、主色同层同步过渡），专辑页/歌手页/播放页 NowPlayingBackdrop 共用（电台仍主色渐变）。专辑页：用歌手页同一套滚动/收起组件（大图 0.5x 视差+1.0→0.85 缩小淡出、下拉最多 1.15x、背景 0.2x、顶栏毛玻璃按距离渐显+小封面+专辑名按进度淡入、大标题连续缩小淡出），标题块专辑名/歌手/年份/播放键错开 60ms 0.3 秒，歌曲行 0.3 秒起每行 0.32 秒；格子 zoom 来源圆角改 continuous。歌手页：歌手 ID = ArtistAlias.canon 规整后 MD5（MusicEntity.artistID），zoom id「a|排|歌手ID」、路由、背景/主色缓存键都用它；大图 visualEffect 1.0→0.85；主色取自大图（遮罩/渐变/播放键）；Deezer 歌手照换 1800px（失败退回 1000px）；名字→简介摘要（新 ArtistBlurb）→播放/收藏全部 错开出现，各分区依次出现；新「相关艺人」（本地合作歌手 + Deezer 公开 related 接口，只列曲库里有的，圆头像 zoom 进歌手页，联网失败只显示本地/整块隐藏）；ArtistHeaderScroll 去掉 280pt collapsed 开关改连续进度。路由：MusicRoute.album/albumZoom 合并为 album(id, MusicNavContext?)，artist/artistZoom 合并为 artist(artistID, MusicNavContext?)，artistSongs/Albums/MVs 改传 artistID；新 MusicEntity 现算索引（别名合并/拆开时重建）。页内 zoom 来源 id 带页面实例标记（栈里同一位歌手页出现两次不重复登记）；来源滚出可见范围时换 id，返回走普通动画；zoom 推入的页面 0.35 秒内不接内容点击（防连点）。播放页「前往专辑/艺术家」：先收起播放页再推到当前音乐导航栈（首页栈 / 音乐搜索栈，MusicStackRoot），当前没有音乐页面时退回原 sheet。播放页播放/暂停键：图标 symbolEffect(.replace) + 按下弹簧回弹（外形位置不变）。未编译。
- 1.23.252 补：电影级背景（第五阶段）— 新 MusicCinematic.swift + MusicCinematic.metal（只给音乐专辑页 / 歌手页 / 播放页背景，音乐主页固定深色，其他频道不碰，播放控件和布局不变）：BackgroundCrossfade(cinematic: true) → DynamicAlbumBackground 叠可开关图层：封面 4 色 MeshGradient 长周期（55–90 秒）小幅流动（替代专辑页原流动渐变）、3 个封面色径向渐变大光斑 40–60 秒漂移（plusLighter，低不透明度）、Metal .colorEffect 单独一层胶片颗粒（24 次/秒换种子）+ 暗角 + 约 17 秒一次 2.4 秒斜向光扫、模糊封面和光斑跟陀螺仪轻微视差（CinematicGyro 引用计数开停 CoreMotion，页面消失即停）、光斑额外跟滚动（ArtistParallaxBackdrop 把 ArtistHeaderScroll 放进环境）。全部用 TimelineView(.animation) 不限帧，Info.plist 加 CADisableMinimumFrameDurationOnPhone 允许 ProMotion 90/120Hz（不强制）。自动降级为静态模糊、动画全停：低电量模式、减弱动态效果、thermalState ≥ serious、scenePhase 非 active；页面被盖住时 TimelineView 暂停、陀螺仪释放、丢掉正在淡出的旧层；开关 / 降级各层 0.6 秒淡入淡出；交叉淡入、旧图留到新图好、版本号只认最后一次不变。设置：音乐 ⋯ 菜单「电影级背景」总开关（默认开，music.cinematic）+「背景效果设置…」页（总开关、当前状态、底部折叠「开发者选项」：FPS / 内存浮层（独立穿透小窗口）、各层开关、压力测试 12 光斑 + 双层渐变）。CI / 本地脚本加 xcodebuild -downloadComponent MetalToolchain。未编译。
- 1.23.252 补：ArtworkManager（只给音乐频道；影视海报 / 阅读封面不碰，MusicPlayer 不动）— 新 MusicArtworkManager.swift：actor ArtworkManager，每张封面 / 歌手照两档 thumb（长边 512px，格子 / 列表）+ hero（1200px，iPad 1600px，专辑页 / 歌手页大图、播放页大封面），背景模糊小图 + 主色沿用 MusicBlur / AlbumPaletteStore；顺序 内存 NSCache（totalCostLimit 80 MB / 48 MB，内存警告清空，退后台大图全丢）→ 磁盘 Caches/music-artwork/thumb|hero（JPEG，只存网络图：本地封面本来就是 ≤600px JPEG；400 MB 上限按写入时间删到 75%）→ 源（本地 Covers 文件 / 网络，网络 session 只用 16 MB 内存 URLCache）；解码一律 ImageIO CGImageSourceCreateThumbnailAtIndex（MaxPixelSize + ShouldCacheImmediately）在后台，网络图一次下载同时出两档；同一 tier+键、同一下载地址、同一背景素材键各只有一个 in-flight Task（actor 合并）。旧 MusicArtwork 删除；AlbumLook.look/prefetch 的合并移进 actor，模糊图 / 主色改用 thumb 生成。body 里不再解图 / 读文件：MusicCover 改为只查内存 + .task 后台加载 0.18 秒淡入（加载中深灰底，不先闪生成封面），MusicCoverFill 改为 init 查内存定第一帧、body 只读 @State，四层（垫底→换封面时的上一张→缩略图→大图）新层总在不透明旧层上淡入，大图到了 0.35 秒交叉淡入后才撤下层（不闪黑白、父视图重算不会让大图跳过淡入）；CoverTint.color / PDOF 的取图改走 ArtworkManager（以前在主线程读文件 + 判噪点）；AlbumPaletteStore 磁盘 JSON 改为后台预读（以前第一次在 body 里同步读文件 + 解 JSON）。预取：点专辑 / 歌手时大图和背景一起开始；专辑页进页 0.6 秒后预取同一排相邻专辑（MusicRowMemory 记每排出现顺序，MusicAlbumView 新增 row 参数）；MusicArtworkQueueWatch 只读播放队列，换歌时预取当前大图 + 下一首缩略图 / 大图 / 背景（随机播放不猜下一首，电台跳过）。页面离开：预取任务随 .task 取消，MusicCoverFill 丢掉自己持有的大图（回来从缓存同步补回）。MusicExpand 的 CADisplayLink 改为 preferred nil（不强制 120）。存储与缓存新增一行「音乐封面缓存」（music-artwork + music-blur，清理时连内存一起清，计入清理全部缓存；图片缓存一行不再重复算这两个目录）。未编译。
- 1.23.253: fix home/brand pages shifted up-left and clipped (hero blur backdrop scaledToFill inflated ZStack); detail hero no longer shrinks on scroll (parallax + fade only).
- 1.23.254 (440): 首页/品牌页大海报顶边按 ScrollView 实际顶部内边距对齐屏幕顶（原固定减 safeTop，内边距为 0 时海报被推高一截）；详情页「风格」标题补 20pt 左边距对齐。
- 1.23.254 (440) 补: 漫画封面 Cover 改为 2:3 透明底 + overlay 裁切（非 2:3 封面撑宽书架/详情页）；漫画详情页模糊头图、AmbientBackground 图片放 overlay 不再撑大布局。
- 1.23.254 (440) 补: 电子书「阅」补齐原 App 入口——「用 Hark 影音打开」/共享 txt/epub/pdf 导入阅书库（onOpenURL + 文档类型 + EPUB 类型声明）；阅的听书接入 PlaybackFocus（和音乐/视频/朗读互斥，锁屏遥控只给当前播放者，不再清掉音乐锁屏信息，来电中断后恢复）；本地网络权限说明加 Wi‑Fi 传书/Kokoro。
- 1.23.255 (441): 影视全屏播放页换成 CinematicPlayer Phase3 界面（新目录 Player/App/Cinematic/，类型加 CP 前缀）：顶栏/中央三键/时间轴/底部胶囊按钮、右上窄面板、底部选集卡片、弹幕/字幕/AI 三个横屏大面板、4 秒自动隐藏照 Phase3。数据层改成适配器 CPPlaybackBackend（CPControllerBackend 包 PlayerController＝VLC/MPV/AVEngine，CPNativeBackend 包 NativePlayerModel），播放/暂停/快进退/进度/时长/倍速/画面填充/字幕轨/音轨/选集/播放源信息/杜比与 HDR 标识全部读真实内核；示例剧集和测试 HLS 删除。Hark 原有功能放进 Phase3 风格面板：字幕搜索中心接射手网/OpenSubtitles 在线字幕，「字幕轨道与翻译」窄面板放内封/外挂字幕、副字幕、AI 实时字幕、AI 翻译、系统翻译、字幕延迟、字幕样式、手机/网盘导入；弹幕接现有 DanmakuStore（弹幕源匹配/搜索、透明度/字号/速度）；画面面板放适应/填充/拉伸和旋转；「更多」放画中画、截图、锁定屏幕、上/下一集、手动片头片尾。手势、进度记忆、锁屏遥控、自动下一集、跳过片头片尾、换内核兜底不变。AI 观影助手、社区弹幕、强制画面比例、AirPlay 选择保留 Phase3 的「未接入」提示。入口 PlayerEntry 改用 CPPlayerScreen，旧 PlayerView 代码保留。未编译。
- 1.23.256 (442): 墨与纸漫画本机 AI。上色：去掉画风分类（赛璐璐/水彩/厚涂/复古印刷）和云端 Worker 路线，阅读器胶囊改成单个开关「ColorUNet-Manga上色」（原二级选项条和「服务设置」删除），本机离线跑 ColorUNet-Manga-61M colorizer-fp16.onnx（MIT；gray 整页灰度 + small 长边 768/32 倍数，输出 rgb；只上色时套回原稿亮度保持线条清晰）。画质增强：换 Real-ESRGAN x4plus anime 6B ONNX（BSD-3），网盘页另按原图分辨率（上限 4096）解码，256 分块 + 16 重叠、越界取边缘像素（固定形状给 CoreML EP，失败退 CPU），结果缩到 ≤2× 原图、长边 ≤4096，保留智能裁边；模型缺失/下载失败/推理失败时退回原 Core Image 增强（先显示基础增强，模型好了再换）。两个模型第一次打开开关时下载到 Caches/myz-models（大小 + SHA-256 校验，角标显示下载进度/错误，沿用原墨色胶囊样式），不再随包（project.yml 去掉 Frameworks/colorize，fetch-colorize.sh 只下 ONNX Runtime）；结果按页面+选项存 JPEG 到 Caches/myz-ai。推理在串行后台队列，一次一页，翻走即 RunOptionsSetTerminate 中止。引擎沿用工程里的 ONNX Runtime 1.30.0 静态库 C API（新 MYZAIEngine.swift；桥接头加 coreml_provider_factory.h）——microsoft/onnxruntime-swift-package-manager 仓库 2026-11-17 起 404，且与现有静态库同时链接会重复符号，所以没加 SPM。「我的 › AI 上色」改为两个模型的状态/下载/删除和清除处理缓存（无服务地址/口令）。旧 colorStyle（全局、每本书、旧单项）迁移为开/关（非「原图」即开）。存储与缓存新增「漫画 AI 模型」（不算缓存）和「漫画 AI 处理缓存」（含旧云端上色目录 colorized）。旧阅读漫画上色 ReadColorize 改为读下载好的同一模型。未编译。
- 1.23.257 (443): 电子书「阅」编辑信息页照录屏重做（只改 YUEEditBookInfoView.swift 的界面，保存/相册换封面/联网查找 YUEMetadataFetcher 与应用/网盘书保存逻辑不变）：白底无卡片，顶栏左「取消」绿色、中「编辑信息」衬线 23pt、右「完成」绿色加粗（顶栏 60pt）；封面居中 YUECover 136×198；两颗米灰（#EBECE7）胶囊「从相册选择」113×50、「联网查找」98×50，绿色 15pt 粗体；书名/作者/出版社/简介 14pt 灰标签在上，米灰圆角 12 输入框 347×50（简介 TextEditor 固定 172 高），聚焦时 2pt 绿色描边（只改透明度）；恢复默认/撤销封面改动移到长按封面菜单。「联网查找」改为从底部升起的白色圆角面板（顶边固定在页顶下 347pt，不推动下层）：左「返回」、中「联网查找」、副标题「点一行，应用它的简介和出版社」、分隔线；行 = 50×74 色块/封面缩略图 + 粗体书名、「作者 · 出版社」、「来源：…」，点行应用后收起；查找中/无结果为面板内灰色一行字。所有尺寸固定；整页 ignoresSafeArea(.keyboard)，聚焦输入/弹键盘时系统自动滚动会被无动画复位（只有手指拖动才滚），键盘出现时底部只多出可手动滚动的余量；绿色跟随阅的封面强调色 bookAccent。未编译。
- 1.23.258 (444): 电子书「阅」排列整理（只改视图，数据/音乐/影视/漫画不动）：新增 YUECapsuleButtonStyle.swift，阅通道胶囊按钮统一高 44pt、17pt semibold、左右内边距 22，主按钮固定宽 160，圆形图标钮 44×44（YUECircleIcon，玻璃底）。iPhone 书库：网格固定一行 3 本（3 个 flexible 列，封面 0.69 比例不变，书名/状态行与封面同宽、单行），隐藏导航栏不再显示「书库」二字，页顶固定一行 44pt 胶囊搜索框 + 圆形「＋」菜单（导入/Wi‑Fi 传书/自动补全开关），始终可见、滚动不隐藏，滚动收起键盘；iPad 仍是分类标题 + 系统 searchable + 工具栏 ＋ + 自适应网格。书详情（iPhone）：隐藏系统导航栏，左上 44×44 圆形返回、右上「编辑」统一玻璃胶囊（边缘右滑返回保留）；「开始阅读/继续阅读」由通栏改为 160×44 胶囊；间距固定（封面→书名 16、→统计 18、→按钮 20），统计三列等宽 72，标题最多两行；iPad 详情保留系统导航栏。主页「继续」、编辑信息页「从相册选择」「联网查找」（原 113/98×50 → 44 高随文字宽）、Wi‑Fi 传书「复制地址/刷新」、阅读器章末「下一章」（仍通栏，描边）都换成统一胶囊。听书音色筛选小标签、导入进度提示条不算按钮，未改。未编译。
- 1.23.259 (445): 墨与纸 AI 开关与设置恢复原名「漫画上色」「画质增强」，模型仍用 ColorUNet-Manga / Real-ESRGAN。
- 1.23.260 (446): 电子书「阅」阅读器「主题与设置」面板改回旧版「阅读外观」样式——左对齐标题、小灰分组标签；字号滑杆卡片（A—滑杆—A 数字）、主题四方块（山海之间示意，标准/纸张/护眼/夜间，选中蓝描边）、翻页方式两段、字体胶囊（系统/宋体/楷体/黑体/已导入/＋导入）、行距与边距并排、繁简保留在最后；面板底色跟随阅读主题；去掉预览卡、亮度滑杆、字间距、「字库」菜单行；面板高度 560→620（TXT 与 EPUB 阅读器两处）。未编译。
- 1.23.261 (447): 影视播放页（CinematicPlayer Phase3）面板照参考录屏改成「从下面出来」+ 固定尺寸，只换容器、出现方式与排版，功能/数据不动，音乐/阅读/漫画不动。新增 CPLayout 枚举集中全部尺寸（内边距 16、标题 17 semibold、副标题 13 灰、行高 56）。两种容器：(a) 底部升起抽屉——选集、播放源信息、画面设置、音轨选择、字幕搜索中心、弹幕搜索中心、AI 观影助手，固定高 = 屏高 45%（横屏）/ 50%（竖屏），左右 16，顶部圆角 22，贴底边 .move(edge: .bottom) 升起，标题行固定、内容滚动，内容自动避开灵动岛/Home 条；打开时控制层整体隐藏；选集抽屉上方留一条进度条，抽屉内为季标签行（多季才显示，否则「✓ 选集 · 第 N 集 · 共 M 集」）+ 右侧「→ 顺序播放」（亮=开）+ 收起箭头，下面一排 140×79（16:9）缩略卡，选中白描边（原紫色），卡下两行「第 N 集 / 标题」。播放源/画面信息行横屏自动并成多列；字幕搜索中心「添加字幕」移到标题行右侧，AI 输入框固定在抽屉底部。(b) 锚定紧凑菜单——字幕快捷（原字幕轨道与翻译面板）、弹幕快捷（原弹幕设置）、更多、倍速，固定宽 280（倍速竖列表 150）、行高 56、最大高 300 可滚动，从触发按钮位置缩放弹出（按钮在下半屏开在上方、上半屏开在下方，左右夹在安全区内）；菜单开着时控制层只留顶栏/底栏，中间三键与进度条隐藏。入口：底栏「字幕」「弹幕」改为先弹快捷菜单（菜单里进字幕/弹幕搜索中心），倍速按钮由循环切换改为弹出 0.5–2× 竖列表；其余按钮去向不变。进度条抽成 CPTimeline 共用。未编译。
- 1.23.262 (448): 墨与纸 + 阅 一批（音乐/影视不动，界面文案不改名）。① 修「画质增强」和「漫画上色」串了 / 切换时彩色黑白来回跳：根因是 PageView 用 .task(id: options) 每次开关一变就先把画面重置成黑白原稿（image = base），再从头跑 AI；开着上色时去点画质增强，就会 彩色→黑白→上色中间图→增强结果 来回跳；再加上芯片的开/关样式几乎看不出（白色玻璃微亮），本书记住的「漫画上色」开着用户看不到，以为是增强出了颜色。另外 task id 只看选项不看页面，复用的视图换页/换话不重载。修法：task id = 页面 key + 选项；先查 AI 结果缓存，命中直接换图；未命中时若当前显示图的「彩色/黑白」与新开关一致就留着等新结果，不一致才退回原稿（关上色立刻回黑白，不会残留上色图）；每次加载 generation +1，所有写画面/翻译结果都校验 generation 且未取消（latest-wins，旧任务结果不覆盖新状态）；管线只看本次拍下的选项：只开增强 = 原稿直接增强，两者都开才 上色→增强；缓存键改 v2，含两个开关各自的模型 sha 前 8 位（未开写 off）与管线顺序，旧缓存自动作废。② 阅读器底部芯片照参考录屏改开关样式：未开 = 深灰半透明底 + 白字图标；已开 = 朱红（Ink.seal）淡色填充 + 1pt 朱红描边 + 提亮朱红文字 + 尾部「ON」小胶囊（位置始终预留，开关时芯片宽度和文字不跳）；日漫/美漫/条漫模式选中同样式但不带 ON（同参考）；滤镜选项条同一套样式。③ 阅（电子书）书库/主页背景照音乐 1.23.95 那套：每次启动随机一本有封面的书，封面放大磨砂模糊（blur 50、0.9）静态不动画，上压一层系统底色 55% 保证深浅色模式文字可读；没书/无封面回退原来的系统底色；iPhone 顶部搜索栏有封面背景时改系统磨砂。音乐现在没有背景设置开关（MusicBGPicker 未接入），所以阅也不加设置项。④ 漫画详情页简介：「展开」贴在第 3 行行尾（…展开 同一行，TextKit 二分量出最长前缀），点开高度平滑拉到全文最后一行（两层交叉淡化 + 高度动画），「收起」贴在最后一行行尾，不再单独占一行；不超 3 行不显示。⑤ 漫画详情页左上返回 / 右上 ⋯ 去掉双层圈：不再放系统 toolbar（iOS 26 自动给 toolbar 按钮套玻璃 + 自绘 glassCircle 叠成两层），改成隐藏导航栏 + 顶部浮层单层 44×44 玻璃圆按钮。未编译。
- 1.23.263 (449): 阅（电子书）简繁统一，只改数据层（界面文案、书里显示的字不变；音乐/影视/漫画不动）。新增 Yue/Utilities/YUEZhFold.swift：折叠键 = NFKC 全角→半角 + Hant-Hans 繁→简 + 小写去变音 + 去空白/标点/符号（含 ·・‧• 书名号括号），带缓存；variants() 出原文/简/繁去重；people() 把「[日]村上春树 著；林少华 译」拆成人名（去国籍标记、著/译/编等后缀、未知作者/佚名占位）；originalTitle() 从简介抠「原书名/原名：」。① 书库搜索：原来 title/author 直接 contains，繁体书搜简体词搜不到 → 查询与书名、作者（含译者）都折叠后比较，查询折叠为空时退回原比较。② 联网查找/自动补全查询：原来只用原文发 Google intitle(+inauthor) → Open Library，取第一个非空结果 → 现在书名+作者按原文/简/繁成对发（原书名有则加），新增 Google 自由词检索一档（译名/副标题 intitle 搜不到时），各字形并发，结果累积去重（同书补齐封面/简介/出版社），累积里有对得上的才停。作者查询只取第一个人名（原来整串含「著/译」常查空）。③ 结果筛选：matchKey 改为折叠键，书名或原书名互相包含即算（短的一方≥2 字或完全相等），简体结果能配繁体书、反之亦然；作者/译者对得上的排前；编辑信息列表按 书名+作者 > 书名 > 仅作者/译者 > 其它 排序，不过滤。④ 导入后自动补全用同一套（含原书名、作者）。书籍去重仍按「文件名|大小」，没有书名比对逻辑，未改；全文搜索原本已默认「繁简不敏感」，未改。未编译。
- 1.23.264 (450): 阅（电子书）编辑信息新增「网页查找」（用户授权新控件；只在阅，其它通道不动）。编辑信息里「从相册选择 / 联网查找」旁加同款米灰胶囊「网页查找」，三颗改固定宽 112/100/100（间距 9，总 330，窄屏也放得下、不随文字跳）。新增 Yue/YUEWebLookupView.swift：大抽屉内置 WKWebView（桌面 Safari UA，豆瓣走桌面页结构；target=_blank 在当前页打开；后退/刷新/进度条），顶部「豆瓣 / 百度」分段（默认豆瓣）+ 可编辑书名搜索框；豆瓣 search.douban.com/book/subject_search?search_text=书名，百度 baidu.com/s?wd=书名 豆瓣读书；用户自己点进书页。底部通栏胶囊「从此页读取」注入 JS：豆瓣书页（douban.com/subject/ 且有 #info）取 h1 书名、#mainpic img 封面（/s/、/m/ 换 /l/ 大图）、#info 按字段拆作者/译者/出版社/出版年/ISBN（值跨行合并）、#link-report 展开全文 .all .intro 优先、按段落拼简介；其它页面兜底 og:title / og:image / og:description / meta description / book:author / book:isbn（百度、豆瓣搜索结果页本身不兜底）。读不到弹「此页没有读到书籍信息」。读到弹确认面板，逐项（封面缩略图、书名、作者、译者、出版社、出版年、ISBN、简介）显示新值并可勾选：默认勾封面/简介/出版社，书名/作者只有草稿为空或「未知作者」才默认勾。「填入」写回编辑信息草稿（仍需点「完成」保存）：译者没有单独栏 → 作者写成「作者 著；译者 译」；出版年/ISBN 没有单独栏 → 勾了就附在简介末尾「出版年：…」「ISBN：…」。封面下载带 Referer https://book.douban.com/（豆瓣图）、桌面 UA，转 JPEG(0.9) 后走原 coverChange .image 保存流程；下载失败其余照填并提示「封面下载失败，其余已填入」。未编译。
- 1.23.265 (451): 墨与纸漫画元数据刮削（只改数据层，经 MYZBridge / Library 接入；墨与纸界面不动，音乐/影视/阅不动）。新增 MoYuZhi/MYZScrape.swift：5 源回退链 ComicInfo.xml → Bangumi（api.bgm.tv v0 搜索 type=1，排除小说，搜索结果自带简介/标签/评分/封面/infobox，不再查详情）→ MangaUpdates（/v1/series/search + /v1/series/{id} 取作者、状态、全部别名）→ AniList（GraphQL type:MANGA format_not:NOVEL）→ MangaDex（/manga + cover_art/author/artist，评分走 /statistics/manga/{id}，封面 uploads.mangadex.org …512.jpg）。全部不登录；独立 ephemeral URLSession 每请求 5s / 整次 8s 超时；连不上 / 超时 / 429 / 5xx / 非 JSON = 该源本次跳过、不写记录，该源 2 分钟内其它书也跳过，这本书 10 分钟内不再排队（都只在内存），下次（开 VPN 后）自动重试；源回了但无可信匹配记 miss，3 天后再试。字段合并：封面/作者/简介/标签/评分/连载状态，前序源有的不被后序覆盖；中文优先——标题/作者/简介若前序给的是外文（罗马字/英文），后面源有中文就用中文（本地 ComicInfo 锁定除外），简介只有外文时会继续往后查中文版；英文类型按对照表转中文，对不上的英文标签丢掉；连载状态（连载中/已完结/休刊/已腰斩/未开始）作为最后一个标签胶囊显示（Bangumi 仅 infobox 有「结束」才判已完结）。匹配：YUEZhFold 折叠键（简繁/全半角/大小写/标点）+ 各源别名（Bangumi infobox 别名、MU associated+hit_title、AniList synonyms、MangaDex altTitles），名字 ≥0.95 且作者或年份(±1)对得上，或完全一致且无第二个强候选才自动采用；后序源用前序已匹配的原名（日文）优先搜。缓存：每书按源存成功结果 Caches/myz-scrape/records.json，合并在读取时按顺序现算（晚到的高优先级源能接管）；封面缓存 JPEG（covers/）；设置 › 存储与缓存 新增一行「漫画元数据缓存」（计入清理全部缓存）。网盘漫画：阅读通道 ReadingMeta 已在 Bangumi 匹配/查无/手动锁定时不重复查 Bangumi，等它跑完才排队；书里取不到封面时用刮削封面兜底。本机导入：autoMatch 改走刮削链，书里已有字段（ComicInfo/OPF/手动）锁定只补空，没自带封面才换封面；导入后缺任一字段就触发，开频道 4s 后补以前导入还缺资料的书。MYZBangumi 占位 UA 换成真实 App UA「jaksonou0315-hub/HarkPlayer/<版本> (https://github.com/jaksonou0315-hub/HarkPlayer)」。未编译。
- 1.23.266 (452): 音乐正在播放·歌词态左上小封面照参考图调尺寸与位置（只改布局数值，不加按钮；MusicPlayer 核心与其它通道不动）。根因：歌词态小封面的测量视图 onGeometryChange 挂在 padding 外面，量到的是「左边距 28 + 封面」整块（≈84×83、原点贴屏幕左上），播放页里的封面和展开时的共享封面都飞到这个框 → 贴死屏幕左边、偏大、顶到把手旁、和歌名不对齐；改为先量封面本身再加 padding。数值：新增 LyricsMiniArt（MusicExpand.swift）统一占位/测量/飞行终点：边长 56→74，左边距 28（与歌词行左边距对齐），把手下方间距 14→24，封面下到歌词列表新增 24；圆角 8、轻阴影不变；歌名 headline（semibold 17）+ 艺术家·专辑 subheadline（15 次级色）在封面右侧 12、整体垂直居中不变。MusicExpand 共享封面飞行终点兜底框、morphCover 兜底框同步改。未编译。
- 1.23.267 (453): 音乐播放页 UX 搬到有声书 / 播客（第一部分：展开、背景、文稿态；有声书播放页原有按钮与功能不变，不加按钮，MusicPlayer 核心不动，数据通道不混）。① 展开：去掉 MusicPresence.showBookPlayer 的 sheet，有声书 / 播客也走 MusicExpandHost 同层覆盖层，从迷你条长出（迷你条上滑跟手展开、过 35% 或快甩展开；播放页上半段〈顶栏到书名〉往下拖收起；顶部新增与音乐同款把手，点一下收起，画在顶栏按钮上方空白处不改布局；原 chevron.down 在覆盖层里改为收起；动画中按住可打断）。覆盖层里内容按当前曲目切换（AudiobookNowPlayingView / NowPlayingView），中途音乐⇄有声书只换页面不收起；共享封面飞到有声书大封面（圆角 6）或文稿态小封面；章节没封面时用书封面（播放页报给 MusicExpand.bookCover）。迷你条竖拖不再区分有声书。去掉无用的 MusicNowPlayingRoot。② 背景：有声书页原「封面 blur 50 + 黑 0.38」换成 NowPlayingBackdrop（模糊封面 + 主色深色遮罩），book 模式不叠电影级图层；BackgroundCrossfade 新增 fade 参数，换书 / 换节目 0.42 秒交叉淡入，换章 / 换集同封面键不变不重淡；覆盖层里由覆盖层画、随展开淡入。③ 文稿态：状态挪到 MusicExpand.bookText（换章、收起再展开保留，和音乐歌词态分开）。点大封面 → 封面以 matchedGeometry 弹簧（0.6s / bounce 0.05，同 morphCover）缩到左上 74pt（LyricsMiniArt：左距 28、顶栏下 24、下方 24），旁边书名 headline + 作者；有声书下方是已有转写（TranscriptFollowView：按时间高亮、跟随滚动、点句跳转）；播客无转写时显示这一集 shownotes（无则节目简介），里面「mm:ss / h:mm:ss 标题」时间戳行≥2 行且递增就作为章节列在上面，亮当前章、点了跳转，原「生成文字稿」放在简介末尾；两者都没有时点封面不切换（底部「文字稿」按钮照旧能切，显示原生成面板）。点小封面 / 书名回到封面。减弱动态效果时不做位移缩放，只 0.25s 淡入淡出。未编译。
- 1.23.268 (454): 音乐 UX 搬到有声书 / 播客（第二部分：详情页转场、作者页、迷你条、继续收听；原有按钮功能不变、不加按钮，数据各走各的通道）。④ 详情页放大转场：MusicRoute.book / .podcast 加可选 MusicNavContext（新 BookZoom.swift：转场 id「b|排|书 id」「p|排|节目 id」，BookZoomSource 同 MusicZoomSource 滚出可见范围换 id 走普通返回），有声书首页继续收听 / 新增有声书 / 书架、其它听书类型网格、播客「我的订阅」封面登记来源，MusicZoomDestination 认这两种路由 → .navigationTransition(.zoom) + 转场中不接点击。有声书详情（MusicBookView）背景从主色纯色换成 BackgroundCrossfade 模糊封面 + 主色遮罩静态背景（不叠电影级图层），大海报底部改渐隐到背景；书名 → 作者 → 进度 → 按钮逐项 musicStagger 淡入上移，章节行 musicRowIn 逐行出现（前 12 行错开）；推入时预取背景素材和大图。播客节目页同样：背景换 BackgroundCrossfade，封面 / 标题 / 主播 / 集数 / 按钮 / 简介逐项出现，单集逐行出现。⑤ 作者 / 播音 / 主播页 BookPersonView（新路由 .bookPerson(署名)）：仿歌手页（视差大图、模糊背景 0.2x 平移、名字随滚动缩小淡出、顶栏小标题 ArtistTitleChip、毛玻璃顶栏），汇集同一人的有声书（有声书库）和播客（订阅），封面再 zoom 进详情；BookPeople 拆署名（/、,;&| feat.，去「作者：」前缀、[美] 国籍标记、著/译/播/演播/主播等后缀），人名键复用 ArtistAlias.norm（繁→简、去标点）+ parts（括号内外都算），按括号别名扩一轮；不读写音乐别名表；多种写法时列「名字写法」。入口：有声书详情的作者文字、播客节目页的主播文字改成可点（原位置，加一个小 chevron）。⑥ 迷你条：有声书 / 播客小封面按「书 / 节目 + 封面」淡入（换书 / 换节目 0.42s 交叉淡入，换章 / 换集同封面不闪；章节无封面用书封面），音乐仍按歌曲。⑦ 有声书首页「继续收听」卡片套用音乐首页最近添加专辑样式（150pt / 圆角 14 / 生成封面兜底、书名 subheadline medium、章节 caption 次级、进度 caption2 三级、行距 3、左右出血），右下播放键与点击进书照旧；播客首页没有「继续收听」区块，未新增。未编译。
- 1.23.269 (455): 音乐 UX 搬到阅（电子书）：用户授权的三项界面破例里，阅做了前两项（其它阅界面不动，不加按钮 / 区块，不改文字；数据只读阅自己的书库，不碰音乐 / 有声书别名表）。① 详情页封面放大转场：阅自己的栈根（iPhone 主页 / 书库两个栈、iPad 详情栈）放 Namespace（环境值 detailZoomNS）；书库网格 / 书库列表 / 主页「书库」排 / 作者页的封面用 bookZoomSource 登记（转场 id「y|排|书 id」，滚出可见范围换 id → 返回走普通动画），新路由 YUEBookRoute（只按书 id + 来源比较哈希）推详情页，详情页 readingZoomDestination → .navigationTransition(.zoom)，转场途中不接点击；返回缩回点的那一张。详情页布局不变，只有书名 / 作者 / 出版社这一块淡入上移（staggerIn，减弱动态效果时只淡入）。② 作者页 YUEAuthorView：详情页原位置的作者文字改为可点（后面一个小 chevron；署名里没有可识别人名时照旧纯文字；作者 + 译者等多人时点了弹菜单选人），仿歌手页：顶部大图（该作者第一本有封面的书，后台 ImageIO 缩图解码、淡入）0.5x 视差缩小淡出、名字随滚动缩小淡出、顶栏小标题淡入 + 毛玻璃，背景沿用书库 YUEBackdrop（静态），下面同一作者的书（同书库网格样式，逐个出现），点封面 zoom 进详情；有多种写法时列「名字写法」。署名拆分用 YUEZhFold.people，比较键新 ReadingPeople.keys（整体 + 括号内外，YUEZhFold 折叠简繁 / 全半角 / 标点）并按括号别名扩一轮。新文件 ReadingZoom.swift（阅 / 墨与纸共用的转场终点、署名比较、作者页大图、顶栏小标题）、Yue/YUEAuthorView.swift。③ 继续阅读卡片未改：阅没有「继续阅读」横排（iPhone 主页是「当前阅读」大卡带「继续」按钮，iPad 是和阅读目标并排的单张卡，点了直接进阅读器），按「没有就不新增」不动。未编译。
- 1.23.270 (456): 音乐 UX 搬到墨与纸（漫画）：用户授权的三项界面破例（其它墨与纸界面不动，不加按钮 / 区块，不改文字；数据只读墨与纸自己的书库，不碰音乐 / 有声书别名表）。① 详情页封面放大转场：原来书架 / 列表封面用 ShelfView 自己的 Namespace、id 只是书 id（继续阅读卡没登记，点它会从书架里同一本的格子放大），改为 MYZRootView 书架栈根放 Namespace（环境值 detailZoomNS），书架 / 列表 / 继续阅读 / 作者页封面用 bookZoomSource 登记（转场 id「c|排|书 id」，滚出可见范围换 id → 返回走普通动画），新路由 MYZBookRoute（书 id + 来源）推详情页，readingZoomDestination → .navigationTransition(.zoom)，转场途中不接点击；返回缩回点的那一张。详情页布局不变，只有封面右侧书名 / 作者 / 数据 / 标签这一块淡入上移（减弱动态效果时只淡入）。② 作者页 MYZPersonView：详情页原位置的作者文字改为可点（后面一个小 chevron；拆不出人名照旧纯文字；多人合著点了弹菜单选人），仿歌手页、配色字号用墨与纸 Ink：顶部大图（该作者第一本书封面，后台 ImageIO 缩图解码、淡入，按 coverVersion 区分缓存）0.5x 视差缩小淡出、名字随滚动缩小淡出、顶栏小标题淡入 + 毛玻璃，左上沿用详情页同款 44pt 玻璃圆返回；背景沿用 AmbientBackground（静态封面晕染）；下面同一作者的漫画（同书架格子：进度条、格式角标、书名 + 进度），点封面 zoom 进详情；多种写法时列「名字写法」。署名拆分 MYZPeople：按 / 、 , ; & | × 及前后带空格的 x 拆，去「原作 / 作画 / 漫画 / 原案 / 脚本 / 著」等角色前缀（原作：）、括号（（作画））和后缀，比较键复用 ReadingPeople.keys（YUEZhFold 简繁折叠 + 括号别名）。ReadingHeroArt 缓存键加版本号。③ 继续阅读卡片：原横幅大卡换成音乐首页「最近添加专辑」样式（封面宽 150 / 圆角 14 → 书名 → 读到哪 → 已读 x% · 剩 n 页，行距 3，横排左右出血到屏幕边），「继续阅读」字样原样移到卡片上方；仍只放最近读的一本（没有扩成多本），点了照旧进详情；原卡里的进度条和右侧 chevron 随样式去掉。未编译。
- 1.23.271 (457): 阅 EPUB 支持「左右翻页」——翻页方式选左右翻页时 CSS 按屏分栏、横向整屏分页滚动；左右滑 / 点左右 30% 翻页，首页右滑或点左、末页左滑或点右换章，往前换章停在上一章最后一页；改字号等保持位置；上下滚动模式不变。
- 1.23.272 (458): 有声书通道首页按用户 Ting 录屏 + 参考代码改版（只改这一页）：顶部「早上好 / 中午好 / 下午好 / 晚上好」大字 + 右侧搜索圆键（点开从上方滑入「搜索书名、作者」，筛书库）和主色 ＋ 圆键（打开「导入有声书」：从“文件”导入 / iCloud 云盘文件夹 / 从链接下载，复制到「文件」App › Hark 影音 › 有声书 并加进有声书库自动扫描；局域网 Wi‑Fi 传输暂无音频后端，未做）；「继续收听」大卡片（正在放的书，否则最近听的未听完的书：居中大封面、书名作者、58pt 主色播放/暂停键、主色进度条、第 N 章 / 剩余 x 小时 y 分）；背景 = 深色底 + 封面主色顶部径向渐变（用户批准的唯一例外，取色后台算、进 album-palette 缓存，换书 0.45 秒交叉淡入，不持续动画），＋键/播放键/进度/筛选/标签同步变色；今日已听 X 分钟（目标 60 分钟进度环）+ 🔥 连续 N 天（新增只观察播放器的有声书收听统计，存 UserDefaults）；「最近导入 N 本」横滑卡片（缩略图 +「新」角标、作者、x 天前 · N 个文件）；「我的书库」右侧排序菜单（最近收听/最近添加/书名 + 查看已归档 / 恢复移除的书）、全部/在听/未开始/已听完 筛选胶囊、三列（iPad 六列）固定正方形封面网格（书名一行、作者、主色进度、已听 xx% / 未开始 / 已听完）；底部虚线提示卡。点封面仍走详情页放大转场，长按菜单照旧（lockedContextMenu）。导航栏标题在有声书页改为小标题，顶部压暗层在这一页关掉。
- 1.23.273 (459): 音乐页顶部通道胶囊（音乐 / 有声书 / 电台 / 播客 …）改为动画分段控件：选中底块只有一个（matchedGeometryEffect），从上一个滑到下一个，宽度跟着动画，样式 / 图标 / 文字 / 颜色不变；弹簧 interactiveSpring(response 0.38, damping 0.86)，切换时底块横向拉长到 1.08 再带回弹落回；下面内容改成一个通道一页的横向分页（分页 ScrollView + LazyHStack，只建可见 / 相邻页，每页各自竖向滚动），点胶囊页面用同一弹簧滑过去，左右滑也能切通道，拖动时底块跟手偏移拉伸，停下同步选中；每次切换 UISelectionFeedbackGenerator 轻触反馈。胶囊行固定在顶部（不再随内容滚走）；有声书背景只铺在有声书页后面、跟着页面平移；下拉读取标签只在有声书页；封面轮播横拖时暂停外层翻页。环境音胶囊照旧打开「静」。未编译。
- 1.23.274 (460): 阅（电子书）按「液态玻璃 2.0」概念图改版（只动阅，不碰墨与纸 / 有声书 / 影视 / 音乐）。新文件 YUELiquidGlass.swift（象牙白 + 金 + 朱红配色、yueGlass：iOS 26 glassEffect 暖粉象牙染色 + 细高光描边，旧系统 ultraThinMaterial；当前书封面全屏模糊背景 YUECoverBackdrop，scaledToFill + clipped、后台读图；1.5pt 细线进度；竖排文字（汉字直排、英文整词转 90°，按高度自动缩字号、放不下截断加「︙」）；印章；金色枯笔圆相；年度刻度）、YUEPhoneHome.swift、YUEPhoneShelf.swift。① iPhone 去掉底部「主页 / 书库」标签，只剩主页：顶部「主页」+ 印章；上半屏当前书封面 +「当前阅读」书名作者、金线、已读 x% · 剩余约 N 分钟 + 细线进度、朱红玻璃「继续阅读」（原「继续」）；「阅读目标」大玻璃卡：左金色圆相（弧长 = 今日分钟 / 目标，留缺口，点了也打开调整）、右「今日 还差 N 分钟」、「连续 N 天 · 最长 N 天」（用已有 longestStreak）、本周一到日七个小点，底部「YYYY 年已读完 x / 目标 本」+ 目标本数道刻度，「调整」只一个、仍开「调整阅读目标」；「书库」玻璃标题 + 最近三本（2:3 封面、玻璃搁板），「显示更多 ›」推入书架页（左上返回 / 侧滑返回）。② 书架页：左侧细玻璃竖栏（返回、竖排「书架」、印章、N 本、竖排分类 全部书籍 / 在读 / 未读 / 已读完，选中朱红玻璃小胶囊——iPhone 书架现在也能按分类筛），右上三颗玻璃小圆钮：搜索（点开玻璃搜索框）、网格 ↔ 列表（原分段控件；阅没有排序功能，没加）、＋（原菜单），三列 2:3 封面 + 每排玻璃搁板，列表为玻璃行；拖放导入 / 导入进度 / 失败提示 / Wi‑Fi 传书 / 长按删除（改 lockedContextMenu）/ zoom 转场照旧，无继续阅读卡。③ 详情页：本书封面模糊背景，竖排书名 + 印章、竖排作者（仍可点进作者页 / 多人弹菜单，箭头改向下）与出版社，右侧封面；统计玻璃胶囊（章节 / 字数 / 已读，PDF 页数 / 目录 / 已读）；朱红玻璃「开始阅读 / 继续阅读」；简介玻璃卡；目录轻玻璃卡（行高 ≥ 44、读到这里）。iPad 仍是系统导航栏 + 编辑。④ 编辑信息：封面模糊 + 磨砂背景，输入框 / 三颗胶囊改玻璃，象牙白字、金色标签（仍在输入框上方），完成朱红，联网查找面板改深色磨砂；字段、按钮、流程不变。⑤ YUECover 不再在 body 里同步解码封面（只查缓存，没有时 .task 后台读）。iPad 侧边栏布局不变（继续阅读卡进度条改细线）。未编译。
- 1.23.275 (461): 音乐通道 UI 按「液态玻璃 2.0」概念图改材质（只改音乐界面，功能 / 入口 / 文字 / 布局顺序不变；不碰影视、有声书、播客 / 电台内容、阅、墨与纸；MusicPlayer 逻辑不动；顶部通道分段控件 / 滑块 MusicKindChips + MusicChannelPager 完全不动）。新文件 MusicGlass.swift：MusicGlassSurface（iOS 26 glassEffect，clear / regular，可染色 + 粉色外发光；旧系统 ultraThinMaterial + 细高光描边）、MusicGlassLite（密集行用的轻玻璃，不做实时模糊）、musicGlass / musicGlassCapsule / musicGlassCircle / musicGlassLite / musicCoverRim / musicAvatarRim、1.5pt MusicHairline、MusicGlassPill。主页：卡片改玻璃卡；随机播放 = 封面色染色玻璃、全部播放 = 无色玻璃；收藏入口小格轻玻璃、我喜欢的图块玻璃边 + 粉光；常听艺术家头像、最近添加专辑封面加玻璃边；排序 / 时段胶囊、播放圆钮、› 圆钮玻璃化；听歌排行 歌曲 / 艺术家 / 专辑 选中粉色玻璃、领奖台底座玻璃（第一名粉色）、次数条改 1.5pt 细线；地区仍是一排横滑小胶囊（改胶囊玻璃 + 圆形小封面）。地区页：歌手 / 专辑 / 歌曲 分段改玻璃分段（同三项同 tab 值）、国语 / 粤语 胶囊、随机 / 全部播放玻璃、内容卡玻璃。专辑页：曲目卡玻璃、随机 / 收藏玻璃圆钮（收藏开 = 粉色）、播放 = 封面主色染色玻璃。歌手页：随机 / 收藏 / 播放玻璃圆钮（播放 = 主色染色）、最新发行卡玻璃、歌曲分页每列轻玻璃卡、专辑封面玻璃边。歌曲页每首一张轻玻璃行卡（正在放的行粉色）；专辑 / 歌手格子封面 / 头像玻璃边；文件夹行与本机缓存行玻璃；歌单页 新建 = 粉色玻璃胶囊、空状态玻璃卡、图标底轻玻璃；我的收藏 / 最近播放 / 歌单 / 歌手全部歌曲 的 播放 / 随机 改粉色玻璃 + 无色玻璃胶囊；MV 格子玻璃边 + 时长玻璃小胶囊（仍 16:9）；系列卡封面玻璃边、播放整个系列粉色玻璃；搜索空页头像 / 封面玻璃边。播放页：上一首 / 播放暂停 / 下一首 改封面色染色玻璃（按下变形照旧）、歌词 / 播放模式 / 输出设备 / 队列方块改玻璃（开着粉色）、收藏 / ⋯ 玻璃圆钮、音质胶囊玻璃；进度条（拖动 / 跳转）和音量条一点没动。迷你播放条进度线 2pt → 1.5pt。Cover Flow v10（用户 CinematicMusicApp_v10，替换音乐主页旧轮播，新文件 MusicCoverFlowV10.swift）：v10 几何（scale max(0.70,1-|d|·0.115)、rotationY d·-31°、perspective 0.62、offset d·spacing、opacity max(0.48,1-|d|·0.19)、zIndex 100-|d|），卡片圆角 13 + 白 17% 描边 + 阴影 + 宽×0.34 渐隐倒影；拖动实时跟手（手指方向 = 卡片方向，左滑下一张），松手按 predictedEndTranslation、阈值 max(34, 宽·0.16)、一次 1–2 张、spring(0.48, 0.82)；只画选中 ±4 张；iPhone 封面 ≈ 宽×0.6（≤238）、iPad 300–340 + 更大间距；背后当前封面模糊 + 主色径向光晕 + 12 秒慢漂移（用户批准的例外，减弱动态效果 / 低电量 / 发热 / 后台 / 电影级总开关关时静止），换专辑 0.8 秒交叉淡入；附近小圆点；点中间进专辑（zoom 来源 id 照旧）、长按菜单、外层翻页门、专辑名歌手、随机 / 全部播放照旧。iPad 适配（按 horizontalSizeClass + 实测宽度，分屏 / 台前调度跟着变，新文件 MusicLayout.swift）：主页 收藏入口一行、宽屏 听歌排行 | 最近添加专辑（网格）并排、格子 / 歌手头像 / MV 自适应列、内容限宽居中；播放页横屏宽窗口 默认 B 居中单栏（封面 + 控制），点封面或歌词键同一块左移到左半、右半歌词淡入 = A，再点回 B（spring 0.45），竖屏 / 窄窗口照旧手机单栏，进度条 / 音量条 UI 与交互不变；专辑页 / 歌手页宽屏左 封面 + 信息、右 曲目（歌手页右栏各分区）；列表页很宽时限宽 1000。侧边栏、顶部通道分段控件 / 滑块不动。未编译。
- 1.23.276 (462): 电台通道按新设计（Bodian Radio 原型）整套改版，只动电台：首页 NOW PLAYING 大卡（台标 / 电台 · LIVE · 序号 / 台名 / 电平 / 格式 · 分组 / 上一台·播放·下一台）+ 我的收藏 + 我的电台（手机横滑 + 「更多电台 ›」，iPad 宽屏自适应多列）；右上 ⋯ 玻璃菜单（导入电台 / 排序 / 电台订阅 / 设置）；新电台播放页（正在直播、大封面、LIVE + 已收听、频谱、收藏 / 睡眠定时 / AirPlay / 分享、系统音量、快速切台；iPad 宽屏左右两栏，下拉收起）；睡眠定时面板（15/30/45/60 分钟 / 关闭，用播放器原有定时）；更多电台（搜索 + 分组筛选 + 格子）、整理电台（红色减号删单个、选择 → 批量删除 / 全选）、我的收藏页、电台订阅页（卡片、台数、上次更新、单个 / 全部刷新、添加 / 重命名 / 删除订阅）、设置页（音质：HLS 码率上限、定时关闭、仅 Wi-Fi 播放、关于、删除全部电台）；导入电台面板（名称 / 流地址 / 分类 / 颜色 / 试听 / 保存 + 批量粘贴 + 从文件导入 M3U）；排序面板（按名称 / 按格式 / 默认 + 上下移）。新增收藏、排序、批量删除、睡眠定时记忆、电台设置，都存在电台自己的 radio.json；音乐迷你播放条不动。新文件 RadioHome / RadioPlayer / RadioPages.swift
- 1.23.277 (463): 播客通道按「拾音」设计整套改版，只动播客：首页（月夜湖面静态背景、我的播客 + 搜索 / ⋯、拾音大卡继续收听、添加播客、最近更新横滑 · 本周 N 期、最近收听带进度和剩余分钟、我的播客书架 全部 / 最近更新 / 收藏 / 分类 + 添加格子、长按收藏 / 刷新 / 自动更新 / 取消订阅）；⋯ 面板（订阅源管理带异常数、导入记录、导入 OPML、导出 OPML、刷新全部）；添加播客五步（选择方式 → 粘贴链接识别类型 + 已在书架提示 → 正在识别 → 识别结果 → 导入预览 设置 / 分类 / 备注 → 添加成功）+ 已添加过 / 暂不支持该平台 / 网络错误 / 链接无法识别；支持 RSS、节目官网里的 RSS 链接、Apple 播客链接（公开 iTunes lookup），小宇宙 / Spotify 等提示改用 RSS；如何获取链接；播客源管理（正常 / 更新失败、全部刷新、重试、更换 RSS 地址、移除）；导入记录；导入 OPML（选文件 / 粘贴、已在书架 / 新增、批量添加）；节目详情（PODCAST 头部、主理人、自动更新 / 分类 / 来源卡、播放全部 / 收藏 / 继续收听 / ⋯，节目 · 介绍 · 相似推荐，排序、长按标记已听 / 下一个播放）；⋯ 面板（刷新、自动更新、收藏、编辑分类备注与收藏、拷贝 RSS、取消订阅）；播客播放页（±15 秒、倍速、定时关闭、播放列表、节目简介）；搜索（按分类找、节目 / 单集、Apple 播客目录）。节目新字段全是可选的，旧 podcasts.json 照常读；导入记录存播客目录 imports.json。尺寸按实测宽度缩放，iPad 宽屏首页并排、书架多列、详情 / 播放页两栏。音乐迷你条、通道分段控件、音乐播放页 / 进度条 / 音量条、MusicPlayer 未动。
- 1.23.278 (464): 电台通道换「蓝湖 + 液态玻璃」主题，只动电台（RadioHome / RadioPlayer / RadioPages + 新 RadioTheme，MusicRadio 只加判重）：调色 雾霾蓝 / 薰衣草紫 / 日落粉 / 冰川白 / 深海蓝；首页、整理 / 更多电台、收藏、订阅、设置、导入页都用静态晨雾蓝湖背景（远山 + 薄雾，模糊烘进图里，不动画），多层磨砂玻璃卡片、玻璃圆钮、天蓝 → 薰衣草渐变按钮；电台格子放进玻璃小卡；播放页换全屏风景壁纸 A 蓝海 / B 紫极光 / C 粉日落 / D 绿森林（按台的颜色选，没有台 = 紫极光），柔和暗渐变，透明玻璃播放键 / 切台键 / 功能方块，无台标时大封面用壁纸 + 首字母；**动态壁纸是用户特许的动画例外（2026-12-17）：只有播放页会动**——约 36 秒一圈的慢漂移 + 斜向流光，换台交叉淡入，播放时播放键后面声波涟漪（暂停即停），「减弱动态效果」时全部静止；导入电台改整页（玻璃气泡大卡、链接 / 名称 / 分类 / 颜色四行玻璃、试听、渐变保存、批量粘贴 / 从文件导入 M3U），保存前静音探测流：新增「添加失败」（链接 + 原因如连接超时 + 三条建议，重试 / 修改链接）和「重复添加」（同一流地址按去空白 / 协议域名小写 / 去末尾 / 判重，显示已有台卡片 + 播放键 + 已收藏，打开这个电台 / 换一个链接）；进度 / 音量条、通道控件、迷你条、MusicPlayer 未动；radio.json 结构不变
- 1.23.279 (465): 电台「蓝湖」主题按真机截图修正（对照概念图配色）：① 台标（首页大卡封面、我的收藏、我的电台、整理 / 更多电台格子、快速切台、排序色点）不再用深紫 / 深红 / 深蓝饱和渐变，改成只用五个主题色（雾霾蓝 / 薰衣草紫 / 日落粉 / 冰川白 / 深海蓝）的柔和三段渐变，按台原来的颜色（没有就按台名色相）固定映射；中间色调白字 + 柔和阴影，冰川白台标用深海蓝字；卡片玻璃染色改成很淡的冰川白、旧系统磨砂更透，蓝湖背景压暗减轻，整体明亮清新；② 电台在放时点迷你条 / 往上拖迷你条打开电台播放页（风景壁纸那页，根视图全屏页 RadioPlayerPresenter），不再打开音乐播放覆盖层；覆盖层展开着时换成电台也会自动换成电台播放页；迷你条外观 / 动作 / 材质 / 功能没改；③ 没台标的电台给播放器的封面字符串「radioart:序号:首字」，ArtworkManager / 锁屏封面后台画同色柔和渐变 + 首字方图，迷你条和锁屏不再是音符占位（迷你条代码没改）；④ LIVE 小红胶囊固定一行（不再折成「LIV / E」）；⑤ 电台首页底部多留 96pt、推入页底部留白加高（播放时 190），最后一行滚得出迷你条 + 标签栏；⑥ 蓝湖背景改成整屏铺在电台这一页后面（含导航栏 / 顶部通道胶囊后面，跟着分页滑，同有声书页做法），顶部不再露出旧棕色底，电台页去掉顶部封面色压暗；通道胶囊本身没动；⑦ 电台首页滚到胶囊下面时顶部 22pt 柔和淡出。播放页仍是唯一会动的页面。
- 1.23.280 (466) 音乐: 音乐通道按参考图（music_lg2，用户「改成和图片一模一样」）逐页重做布局（不是只换材质），功能 / 菜单 / 长按 / 导航 / 数据照旧，只用真实数据；新文件 MusicLG2.swift（圆形玻璃钮、大标题 + 数量、播放 / 随机成对胶囊、排序胶囊、玻璃相框封面、玻璃行卡、正在播放小柱、格式小牌、专辑页曲目行、歌手页常听小卡）。主页：Cover Flow 主区照用户 CinematicMusicApp_v10 代码（问候 + 沉浸聆听、238 / 142、高 = 宽 × 1.34 裁切、拖动影响 = 位移 / (宽 × 0.72) 且手指方向 = 卡片方向、松手至少一张最多两张、23 圆体字距 2.2 专辑名 / 14 歌手 / 11 副标题（年份 · 曲数）、19 / 5 页码胶囊、AlbumAtmosphereBackground 背景：深底 + 封面 blur 58 / 18% 慢漂移 + 主色径向光晕 + 上下黑渐变 + 12% 磨砂，换专辑 1 秒交叉淡入；点中间进专辑、长按菜单、只画 ±4、外层翻页门照旧）→ 随机 / 全部播放两颗无色玻璃胶囊 → 继续听两列玻璃卡（正在放的有粉色细进度 + 已播 / 总长，其余显示时长）→ 我的收藏（我喜欢的玻璃心大卡 + 播放圆钮，右边 3×2 玻璃格；iPad 宽屏一行七格）→ 听歌排行榜（皇冠、白底选中胶囊、本周 / 本月 / 今年 / 全部 玻璃分段、玻璃领奖台 2 1 3 + 角标 + 名次章、每行一张玻璃卡 + 播放圆钮、展开前 20 名胶囊、新增「查看全部」整页 MusicRoute.chart）→ 常听艺术家大圆头像玻璃环 → 最近添加专辑（排序胶囊、播放圆钮、查看全部、玻璃相框）→ 地区玻璃卡（方形小封面 + 千分位首数）。子页（顶部通道胶囊不动）：返回胶囊 / 圆钮 + 大标题 + 灰色数量；歌曲页 播放 / 随机 大胶囊 + 名称 / 歌手 / 年份 / 最近添加 排序（存本机，默认名称 = 原顺序）+ 一整张玻璃大卡（正在放粉色小柱 + 粉色行、FLAC 等格式小牌、⋯）；专辑页 两列玻璃相框卡 + 排序胶囊（再点取消 = 原顺序）；MV 页 标题居中 + 全部 / 按歌手 / 最近添加 + 玻璃相框 16:9 + 时长 ▶ 胶囊；歌单页 标题居中 + 右上 ＋、三张入口行卡、空状态粉色玻璃方块、底部粉色新建歌单；文件夹页 玻璃大卡（第一张粉色）+ 粉色光带 + 本机缓存。我的收藏 / 最近播放 / 已缓存 / 歌单：玻璃大图块 + 标题 + 首数 · 时长 + 播放 / 随机 + 每首玻璃行卡（收藏页粉色心），仍是 List（左滑删除 / 编辑排序照旧）。地区页：封面扇形 + 地区名 + 首数 · 歌手数 + 全部播放 / 随机播放 + 全部 / 歌手 / 专辑 / 歌曲 分段（新增「全部」默认打开）+ 国语 / 粤语 + 歌手圆头像排 / 专辑相框排 / 歌曲玻璃卡。专辑页：居中封面（约 0.46 宽，玻璃厚边 + 倒影）+ 粉色歌手名 + 流派 · 年份 · 首数 · 时长 + 播放 / 随机 + 收藏圆钮 + 曲目玻璃卡（正在放粉色小柱 + 细进度）+「XX 的专辑」相框排（无底座）。歌手页：播放 / 随机胶囊 + 收藏圆钮；最新发行粉色玻璃卡 | 常听歌曲小卡（每页 4 首可横滑，粉色细线 + 次数）；专辑 / 单曲与 EP 一屏约 4 张相框 +（年份）。搜索：粉色玻璃搜索框 + 取消、全部 / 歌曲 / 专辑 / 歌手 / 歌单 胶囊（歌单按名字搜）、歌手 / 歌曲 / 歌单 玻璃行卡、专辑横排。播放页：顶部 ⌄ 收起播放页 + ⋯（菜单从歌名旁移来），封面约 0.64 屏宽、圆角 20 + 玻璃厚边，歌名 / 歌手居中 + 玻璃心，上一首 / 大圆玻璃播放键 / 下一首 一整条玻璃胶囊（行高 62 不变），底部 歌词 / 输出设备 / 播放模式 玻璃圆钮 + 播放队列胶囊（行高 44 不变）；进度条、时间行、音量条一行没改（离底部的位置也不变）；iPad B 居中 ⇄ A 左封面右歌词照旧。迷你条 / 通道控件 / 其他通道未动。未编译（tree-sitter 语法检查通过）。
- 1.23.281 (467): 电台「梦幻蓝紫玻璃」配色与大框（照 radio_home_v13 / radio_manage_v3 / IMG_5588），只动电台：① 首页 / 推入页背景换新图 RadioBgDusk（长春花蓝 → 薰衣草天、薰衣草粉紫云、天边粉橙日落倒映湖面，湖面往下成蓝紫深海蓝），上下沿用夜蓝紫轻压（不再用黑 / 深海蓝压，不发灰发白），首页仍静态；播放页四张壁纸（蓝海 / 紫极光 / 粉日落 / 森林）换成同一黄昏蓝紫调子的新图，暗渐变改夜蓝紫，动效（慢漂移 + 流光 + 换台淡入，用户特许）不变；旧 RadioBgLake 删除；② NOW PLAYING 大卡：通透蓝紫冷调薄玻璃 + 白色细亮边 + 顶部高光，底部叠层边保留；封面改圆形玻璃泡（圆形裁切 + 边缘内发光 + 左上高光 + 白细描边 + 柔和阴影），有真台标放真台标，没有放梦幻风景小图 + 左下台名大字 / 副名；LIVE 红胶囊、序号、台名、电平虚线、格式照旧；上一台 / 播放 / 下一台改透明玻璃水泡圆（播放更大），白色图标 + 轻阴影；卡内白字加柔和阴影；③ 台标（我的收藏 / 我的电台 / 整理 / 更多电台格子 / 快速切台等）没有真台标时改成梦幻风景小图（八张 400px JPEG RadioScene1…8，按台名哈希固定选）+ 下沿压暗 + 白字台名 / 副名 + 左上小电台图标胶囊，玻璃白边 + 高光；有真台标优先用真台标；④ 粉色强调按钮改白字：首页「NOW PLAYING」旁 ⋯ 冰川白玻璃、导航栏右上 ⋯（只在电台通道）、整理页「选择 / 完成」、订阅页 ＋ / 刷新全部 用白色（iOS 26 工具栏自带玻璃底）；⑤ 整理电台：红色减号平时不显示，点「选择」后才出现（同时有勾选和批量删除）；⑥ 所有电台玻璃卡统一蓝紫磨砂 + 白细边 + 顶部高光（RadioGlassSurface 默认染色改长春花蓝）。迷你条（含迷你条 / 锁屏台标图）、通道胶囊 / 分页、播放页进度 / 音量条、界面文字都没改，没有加新控件。图片都是资源 JPEG，body 里不解码不取色。未编译。
- 1.23.282 (468): 通道栏移到导航栏（照 radio_home_v14）：音乐 / 有声书 / 电台 / 播客 / 环境音 通道胶囊（MusicKindChips）放到导航栏中间（ToolbarItem .principal，返回键和右上 ⋯ 之间居中），顶部「音乐 / 电台 / 播客 …」标题不再显示（标题字仍留着给推入页返回键用），通道页一律小标题栏不再出大标题；原来胶囊那一行删掉，内容上移，分页横滑照旧；胶囊材质 / 珊瑚红选中底块 / 切换动效 / 点击和长按拖动排序都没改，只按导航栏可用宽度（页宽 − 两边各 72pt）整体等比缩小（iPhone 393pt 约 0.78，最小 0.62，再窄就在行内横滑不截断；iPad 原大小），比例按出现过的最宽一行算，切通道不跳；MusicKindChips 只加了一个报告行宽的可选回调。电台页：蓝湖背景本来就整屏铺（含导航栏后面），顶部 22pt 渐隐现在紧贴导航栏下沿，电台页顶部留白改成 22pt，静止时 NOW PLAYING 不被淡掉。NOW PLAYING 圆形玻璃泡封面（风景图封面）上方居中加一颗静态玻璃心（heart.fill：白色 25% 填充 + 左上白色渐变高光 + 白色 60% 细描边 + 小高光点 + 柔和阴影，约泡径 28%，不接收点击）；有真台标时不加，免得盖住台标。迷你条、进度条、音量条、文字没改，没有新控件。未编译（tree-sitter 语法检查通过）。
- 1.23.283 (469): 电台主页 v18（照 radio_home_v18 比例 + v17 布局）+ 整理页分类 + 设置图标，只动电台：① NOW PLAYING 标题 22→20pt；大框压矮约 20%（玻璃泡封面宽度 0.38→0.30、上限 160→128，内边距 18→16/13，台名 title2→title3，行距 8→5，播放水泡 58→48、上下台水泡 44→38（点击区仍约 44））。② 我的电台：标题后「整理 · N」加小 ›；横滑小块边长按实测宽度算（(宽 − 3 个间距) ÷ 3.5，夹在 80…140），手机屏上约露 3.5 块；iPad 宽屏仍是格子。③ 下面新加一行：「＋ 添加电台」冰川白玻璃胶囊（高 50，点了打开原导入电台页）+ 右侧同高玻璃水泡爱心圆（heart.fill，点了进原「我的收藏」页）。④ 主页「我的收藏」整块删掉；区块间距 22→16、标题与小块 14→8。底部留白照旧（内容 96 + 迷你条 100），添加按钮能滚出迷你条。⑤ 电台通道导航栏右上 ⋯ 图标换 gearshape（同一个菜单，白色玻璃不变），其他通道仍是 ⋯。⑥ 整理电台 / 更多电台顶部分类胶囊：有分组（group）用分组，没有就按台名关键词归到 交通 / 经济 / 外语 / 曲艺·戏曲 / 文艺 / 音乐 / 新闻 / 其他（新加的台同样规则，算出来不写回数据）；空分类不显示，关键词类按固定顺序在前、其余分组按台数、其他最后；选择 / 全选 / 删除只作用于当前可见项（换分类或搜索时自动去掉看不见的已选），分类被删空时回到「全部」。通道栏、迷你条、珊瑚红药丸、播放页没改；主页静态无动画。未编译（tree-sitter 语法检查）。
- 1.23.284 (470): 电台播放页手机一栏按参考图 B / radio_player_v8 重排（新文件 RadioPlayerCard.swift）：① 左上小封面（宽约 39%，上限 170）+ 右侧台名 26pt / 分类·格式 / 当前歌名 / LIVE / 已收听；② 中部大玻璃控制卡：宽约 86%（上限 560）、高约屏幕 25%（190…250），薰衣草薄玻璃，卡内不显示文字；上排快退（上一台）· 玻璃水泡暂停（约卡宽 26%）· 快进（下一台）按 25 / 50 / 75% 等分，下排收藏 / 睡眠定时 / AirPlay / 分享四个细线图标按 12.5 / 37.5 / 62.5 / 87.5% 等距（功能不变，收藏红心、睡眠中金色月亮）；③ 卡下音量条（样式不改）；④ 底部玻璃波浪（三层半透明正弦带 + 白高光线，高约屏幕 22%），播放时缓慢起伏，暂停 / 减弱动态效果时停住（电台播放页动态特许）。手机一栏去掉频谱条和快速切台（台在主页切）；iPad 宽屏两栏布局不变；壁纸动效、下拉收起、左上收起键不变。未编译。
- 1.23.285 (471): 播客「添加播客」流程：导航栏标题下的步骤圆点（PodStepDots）去掉，只留标题；比例收小：选择方式页顶部图标 96→72、标题「选择添加方式」34→26、副标题 17→15，三张方式卡标题 20→17、说明 15→13 一行（不再折两行）、上下内边距 20→14、圆角 34→24、卡间距 16→12，底部「导入 OPML / 导入记录」17→15；其他步骤大标题 34/32/30 → 28/28/26。文字和功能不变。未编译。
- 1.23.286 (472): 音乐主页按参考图 01 / 02 / 03 重排（只动音乐主页）：① 去掉 GOOD EVENING / 沉浸聆听，改成左上大标题「音乐」+ 右侧圆形玻璃 搜索（打开右下角只搜音乐的搜索页）/ ⋯（和导航栏 ⋯ 同一组菜单选项，不新增功能）；② Cover Flow 照图：方形 1:1 卡，中间一张约屏宽 34.5%（含厚玻璃边，按实际宽度缩放，iPad 240–320），两侧 ±58° 斜放（透视 0.3、缩到 0.72，第一张离中心 0.245 宽、之后每张 0.135 宽），卡下倒影，页码点在中间卡下面，专辑名（大、居中）/ 歌手（小、灰）压在倒影上；拖动 / 甩动 / ±4 渲染 / 点进专辑 / 长按菜单不变；③ 顶部背景改成静态深紫蓝极光（不再按封面取色）；④ 随机播放 / 全部播放两颗玻璃胶囊（图标 + 字，居中收窄）；⑤ 继续听改固定 2 × 2（iPad 3 × 2），没在放的卡画灰色细线 + 总长（不画假进度）；⑥ 我的收藏右侧六格改横向偏宽；⑦ 常听艺术家加「查看全部 ›」（切到歌手页）；⑧ 排行领奖台加中间加高的玻璃台。通道胶囊（导航栏）、迷你条、标签栏、其他通道、播放页（进度 / 音量条）未动。未编译（tree-sitter 语法检查）。
- 1.23.287 (473): 音乐主页中间内容区再按参考图 01 / 02 / 03 逐项贴合（只动标题行以下的 Cover Flow → 地区；顶部通道胶囊 / 导航栏、标题行、底部标签栏、迷你条、其他通道、播放页未动）：① Cover Flow 两侧封面离中心更远、上沿只低一点、更亮，中间卡玻璃边稍厚更亮，倒影更清晰更亮，页码点贴卡、专辑名 20 / 歌手 13；② 随机 / 全部播放胶囊图标 + 字 16pt；③ 继续听卡高 66、封面 46，没在放的卡粉色细线只画最短一截 + 灰底 + 总长（不记每首进度，不画假进度）；④ 我的收藏右格高约 52、左大卡约 112，玻璃心 42，播放圆钮贴右下；⑤ 听歌排行榜：皇冠 18 带光，种类胶囊高 34、选中白底更实，时段选中改白底黑字（原来粉色玻璃白字），领奖台封面缩小（1 号约 82、2/3 号约 67）微微后仰，1 号金皇冠压住封面上沿，2/3 号外上角斜放深色小号牌，台面改椭圆玻璃台 + 顶部椭圆高光面 + 中间加高块，台上不再显示次数 / 新上榜，名次章 1 号金色带月桂、2 银 3 铜，4–6 名行卡高约 56、「新上榜」改灰色胶囊；⑥ 常听艺术家头像直径约 104、玻璃环加粉紫→青微光描边；⑦ 最近添加专辑相框外宽约 112，标题行去掉播放圆钮（原「播放这些专辑」挪进排序菜单，功能不丢）；⑧ 地区卡缩小到约 118 × 50（小封面 38、地区名 16 / 首数 12）；⑨ 分区标题上下留白统一 24 / 10。未编译（无 Xcode，语法自查）。
- 1.23.288 (474): 音乐主页重写（新文件 MusicHomeV2.swift，主页入口切换；旧 MusicHome.swift 保留给听歌排行整页 / 最近添加整页，顶部通道分类 / 导航栏、底部标签栏未动）：① 整页固定深蓝紫极光背景（MusicHomeChannelBackdrop 跟着分页滑，只主页标签；原来整页是 HomeStyle 棕灰固定底，所以真机和参考图完全不一样），卡片改蓝紫通透玻璃（确定性半透填充，不用 glassEffect）；② 全部绝对尺寸按参考图（393 宽基准，440 宽真机不放大）：分区标题 20、继续听卡高 62 / 封面 42 / 播放圆钮 28、收藏右格高 52、排行榜行高 56、艺术家头像 100、最近添加相框外宽 108、地区卡固定 118×50；③ Cover Flow 重写：中间卡约 150 居中、从第 3 张起步左右都有封面露出（旧版从第 0 张起步左侧没封面）、标题居中带省略号；④ 领奖台重做：通透椭圆玻璃台（无粉色实心填充）、封面 1 号 96 / 2·3 号 80、名次章 28；⑤ 常听艺术家头像多级兜底（缓存歌手照 → 最常听曲目封面 → 专辑 / 曲目封面 → 联网核对歌手照 → 渐变首字母），不再空灰圈；排行榜艺术家榜封面同样兜底。功能 / 数据 / 路由与旧版一致（继续听、收藏六格、排行榜三类×四时段+展开、最近添加排序、地区、随机/全部播放、搜索与 ⋯）。未编译（无 Xcode，语法自查）。
- 1.23.289 (475): 修真机反馈两个问题（只动音乐主页中间内容区，顶部/底部菜单未动）：① 常听艺术家头像整圆不可见——旧版自定义 ZStack + Image scaledToFill + .task 逐个试候选图，再把整个复合视图登记为 zoom 来源，真机连垫底渐变都看不到；改用现有 MusicCover 做圆形头像（候选优先选已缓存的一张，加载中/失败显示生成封面），渐变+首字母垫底保留，主页头像不再登记 zoom 来源（点进歌手页普通推入）。② 排行榜领奖台重做：封面→台面→歌名/歌手→名次章上下分开不重叠，台面改独立薄玻璃层（极淡填充 opacity<=0.08 + 明亮高光描边 + 顶部椭圆高光面，中间加高块同样通透，不再是深色实心板），封面后仰 -8° 站在台面上，歌名在台面下方、名次章在歌名下方正中；行卡/胶囊未大改。③ 最近添加专辑相框外宽 108→100，露第 4 张边。未编译（无 Xcode，语法自查）。
- 1.23.290 (476): 音乐主页背景升级极光动态（只动音乐主页背景 + 主页玻璃卡，顶部/底部菜单、其他通道/子页面未动；含 1.23.289 头像/领奖台修正，用户说先不出包）：① 固定全屏背景层（不随滚动、无断层）基础色 #101114，Canvas 画 4 道 RadialGradient 光晕 + blur（0.34 倍小尺寸绘制再放大，等效 blur 约 94pt，成本约 1/9），TimelineView 15fps 驱动缓慢漂移（周期 14–19s、幅度约屏宽 4.5%，减弱动态效果时静止）；主色光晕透明度 0.28/0.22，辅助 0.15/0.12；顶部/底部渐隐遮罩只压背景。② 颜色随当前播放专辑：AlbumPaletteStore 缓存 + 后台 AlbumLook.dominant 取主/次色（提饱和提亮，灰封面低饱和），切歌 1.5s 交叉渐变（手动 RGB 插值），没播放/取不到色用默认粉紫+蓝+青极光。③ 主页玻璃卡改 ultraThinMaterial 叠深色半透明（0.48）+ 顶部高光渐变，边框白色 15%→8%。未编译（无 Xcode，语法自查）。
- 1.23.291 (477): 统一收藏系统（新文件 FavoriteManager.swift；顶部/底部菜单未动，含 1.23.289/290 未出包修正）：① FavoriteManager 统一管理歌曲/专辑/歌手收藏，Set 保存 ID 防重复（favoriteTrackIDs/AlbumIDs/ArtistIDs + toggle/isFavorite 三套接口）；歌曲收藏单一数据源仍是 MusicUserData.favorites（music-user.json + 多设备同步，已有收藏不丢），管理器订阅镜像成 Set、toggleTrack 转发；专辑/歌手收藏存本地 favorites.json（有序数组最新在前，toggle 即原子落盘，重启不消失）。② FavoriteButton 组件：spring(response 0.32, damping 0.48) + 轻触觉 + pressed scale 1.35 + heart/heart.fill 粉色，替换播放页、收藏歌曲行爱心；专辑页/歌手页爱心改收藏专辑/歌手本身（不再逐首塞进歌曲收藏）。③ 我的收藏改三分类入口 My Favorites（歌曲 Songs/专辑 Albums/歌手 Artists 深色玻璃三卡 + 数量 + 最近收藏歌曲预览），子页：收藏歌曲（原列表可播放/左滑删）、收藏专辑网格（进专辑页、长按/爱心取消）、收藏歌手列表（进歌手页），空状态友好；歌单页「我的收藏」计数改三类总数。未编译（无 Xcode，语法自查）。
- 1.23.292 (478): 整合 CinematicMusicApp 原型值得用的两部分（只动音乐主页 Cover Flow + 极光背景，顶部/底部菜单未动，含 1.23.289–291 未出包修正）：① Cover Flow 手感借鉴 v3/v10——不换 ScrollView/scrollTransition（参考图非均匀间距 first=0.80 卡宽、之后 0.36 卡宽，均匀 spacing 做不出，且中间卡 zoom 来源/侧卡点按/外层翻页门控都在现有实现上），改为吸收几何与吸附参数：旋转 52°→46°、透视 0.32→0.45、缩放/透明度曲线放缓（v10 scale 公式与参考图之间），吸附改速度投影（predictedEndTranslation 估落点：小拖回弹、正常换 1 张、快甩最多 3 张），手指与第一张侧卡 1:1 跟随，首尾橡皮筋阻尼，居中卡变化轻触觉，弹簧 0.42/0.86；外观（中间卡约 150 居中、两侧斜放露出、倒影、页码点、标题居中）与交互（点侧卡居中、点中间进专辑、长按菜单）不变。② 极光随音频能量呼吸（借鉴 v5/v9 FFT + v11 audioEnergy 接口，新文件 MusicAudioEnergy.swift）：四道光晕按低/中/高三段能量小幅调制透明度（0.90–1.20 倍）与半径（±3.5%），播放渐入/暂停渐出、减弱动态效果时静止；本版不挂 MTAudioProcessingTap——tap 必须经 audioMix，而 applyMix 无衰减/淡入淡出时置 nil，为 tap 给每首歌建 audioMix 会改变渲染路径、可能降级杜比 E-AC3/空间音频，且预加载/CUE 续播/切歌/MPV 路径与实时线程缓冲格式未经真机验证，风险过高；改为播放状态模拟能量（多正弦+轻脉冲）+ ingest 真实能量接口预留（平滑/节流已做好），将来真机验证 tap 后 FFT 直接喂入。未编译（无 Xcode，语法自查）。
- 1.23.293 (479): 补 v11/v12 随机辅助封面（只动音乐主页极光背景，顶部/底部菜单未动，含 1.23.289–292 未出包修正，用户说暂不出包）：极光光晕层下叠一张随机专辑封面做低透明度柔焦纹理（MusicHomeRandomBackdrop，借鉴 v11 DynamicAlbumBackground.randomBackdrop / v12 AlbumPaletteBackground.secondaryArtwork）——从曲库专辑封面去重随机选（避开当前播放专辑与上一张），scaledToFill 大面积 + opacity 0.13 + 等效 blur 约 70pt（0.34 倍小尺寸绘制 blur 24 再放大，同极光 Canvas 省成本做法），每 9 秒 1.5s 交叉渐变轮换；加载走 ArtworkManager thumb 后台解码（body 不解图，最多逐个试 6 张），曲库空/无封面/都失败不显示，减弱动态效果/页面不可见/App 非活跃暂停轮换，平时一张、轮换时两张短暂共存；不遮挡内容、不改变极光颜色逻辑。未编译（无 Xcode，语法自查）。
- 1.23.294 (480): 修 1.23.293 CI 编译失败：极光取色类 MusicHomeAurora 与 MusicCoverFlowV10.swift 已有的同名 View（旧主页 MusicHome.swift 在用）重名（invalid redeclaration），新类改名 MusicHomeAuroraEngine（MusicHomeV2 内 5 处引用同步）；FavoriteManager 订阅 MusicUserData.$favorites 的 sink 闭包加 MainActor.assumeIsolated 明确主线程隔离。静态审查其余新增符号（FavoriteManager/FavoriteButton/MyFavoritesView/FavoriteAlbumsView/FavoriteArtistsView/MusicAudioEnergy/MusicAudioBands/MusicHomeRandomBackdrop/AuroraRGB）无重名，project.yml sources 含 App 目录新文件自动入包。未编译（无 Xcode，静态审查）。
- 1.23.295 (481): 音乐首页精细化打磨 Motion Design（不改变整体布局，顶部/底部菜单结构不动；色彩按用户新参考图：深蓝紫底、粉紫+蓝霓虹边缘光、亮粉强调）：① 背景翻主角——随机专辑封面全屏放大铺满 + Gaussian Blur 等效约 56pt（0.34 倍小尺寸绘制），深蓝紫渐变遮罩（顶 0.38→底 0.64，别压太黑、顶部透出封面氛围），极光降为弱环境光（光晕透明度减半 + 左右边缘固定粉紫/蓝霓虹），环境光主色从背景封面提取 1200ms 过渡；背景与 Cover Flow/播放独立（切歌不跟随），首次随机、每次重新进入主页/下拉刷新重新随机（MusicHomeBackdropShuffle 代次 + 主页下拉刷新），两层交叉淡入 1000ms、缩放 1.04→1.0、下一张提前预载，曲库空回默认极光；去掉旧 9 秒自动轮换。② Cover Flow 定版几何：中间 1.0/左右 0.80、透视旋转 46°→32°、Spring 0.45/0.82（约 450ms），侧卡间距 0.80→0.84 卡宽防压中间卡，倒影跟随。③ 专辑按压 MusicHomeAlbumPressStyle（scale 0.94/高光/阴影缩小/spring 0.28/0.68）用于 Cover Flow 中间卡与最近添加专辑卡，卡片按压 MusicHomeCardPressStyle（0.97/220ms）用于随机/全部播放、继续听、收藏格；随机播放改亮粉→紫渐变+粉辉光。④ 页面滚动收缩：通道页 ScrollView offset 连续算进度（180pt 满格、量化 0.01 发布，MusicHomeScrollState），标题缩小上移、Cover Flow 缩小上移淡出、播放按钮上移淡出、顶部通道胶囊淡至 0.35 且进度>0.6 禁点防误触（滚回恢复，只视觉不动结构），只做变换不改布局高度。⑤ 玻璃质感：卡片蓝紫半透明、边框粉→白→蓝高光约 12%→5%（旧白 15%→8%）去塑料感，Cover Flow 玻璃框同步降亮；排行榜领奖台改霓虹光环椭圆台（粉紫左/金中/蓝右双环+辉光，皇冠在封面顶不变）。全部尊重减弱动态效果（背景不交叉不缩放、收缩只淡出、按压轻缩放）。未编译（无 Xcode，语法/重名自查）。
- 1.23.296 (482): 按 1.23.295 真机截图修正（顶部/底部菜单结构不动）：① 背景太黑——遮罩大幅减弱（顶 0.15→中 0.30→底 0.55，顶部附加渐隐 0.5→0.18），随机封面层提亮提饱和（saturation 1.35/brightness 0.10/contrast 1.05），极光光晕与左右粉紫/蓝霓虹边缘光加回一档，封面氛围透得出来、卡片玻璃底保文字清晰。② 常听艺术家头像总直径 108→104（side 96+玻璃环）、间距 12→10，393 宽也露第 4 个；最近添加相框外宽 100→96、间距 10，露第 4 张。③ 领奖台真机只剩细线框——台高 38→52，台身半透明蓝紫渐变填充、霓虹双环加粗（2.4/1.4）+ 粉紫/金/蓝辉光加强，中间加高块填充与描边加强，封面下沿压台面更深（-18），歌名台面前沿下、名次章台下正中；封面 1 号 96/2·3 号 80 不变。④ 整体尺寸收一档：分区标题 20→19，排行榜行高 56→52（封面 40→38、播放圆钮 28 不变），种类/时段胶囊高 30/27→28/25，展开胶囊 34→32。⑤ 滚动时顶部通道胶囊淡出更彻底（0.35→0.12）+ 背后深色毛玻璃底防透字，进度>0.6 禁点、滚回恢复；主页标题滚动淡出加强（0.70→0.25）。⑥ 艺术家头像不再用 MusicCover 生成封面兜底（真机 Secret 纯色块带文字）：候选逐个试真实封面/缓存歌手照、都失败联网核对歌手照、最后才露渐变+首字母。未编译（无 Xcode，语法/重名自查）。
- 1.23.297 (483): 歌手页优化到参考图 + 全部 Liquid Glass 2.0（顶部/底部菜单结构不动，含 1.23.296 未出包修正）：① 歌手页——头图收至约屏高 38%、底部强渐隐，整页底深蓝紫渐变 + 粉/蓝光晕（封面棕色只留头图区，真机整页棕黄浑浊）；歌手名 34 居中 + 渐隐暗罩；播放/随机胶囊高 64→44、字 15、爱心圆钮 44（GlassEffectContainer 合并）；最新发行卡宽约 165、半透明深色真玻璃相框 + 粉高光边辉光（不再实心粉）、标题 14/年份 12；常听歌曲行高 66→56、封面 40、歌名 14/歌手 12/次数 11、播放钮 28；专辑行 4 列小封面（≤80）玻璃相框、标题 12.5/年份 11.5，底部留白 132 避悬浮导航；分区标题 22→19。② 全部真 glassEffect：主页 MusicHomeGlass 改 Glass.clear（大卡）/Glass.regular+interactive（胶囊/圆钮/随机播放粉 tint/排行榜筛选/领奖台台面椭圆环/名次章/收藏格/继续听/排行榜行），相邻组用 GlassEffectContainer（继续听网格/收藏格/排行榜行/播放胶囊/歌手页双栏与按钮）；MusicGlassLite 改真玻璃后行卡/相框/地区/搜索/文件夹/收藏页一并覆盖；歌手页顶栏、专辑页卡片/圆钮/播放对、播放页 npGlass 与圆钮/胶囊、FavoriteButton 玻璃圆钮、刮削进度浮层、背景预览骨架均走 MusicGlassSurface（regular/clear + tint + interactive 按场景）；iOS 26 以下保留 Material 兜底。例外：Cover Flow 厚玻璃边在 32° 3D 旋转 + 多卡同屏下保留模拟高光边（真玻璃折射在旋转下易闪烁/掉帧，中心卡才有边），旧 MusicCoverFlowV10 同理。未编译（无 Xcode，语法/重名自查）。
- 1.23.298 (484): 框体过大细节修复 + 背景必然可见（布局结构、顶部/底部菜单结构不动，含 1.23.296/297 未出包修改；真机 393 宽向参考图密度收）：① 尺寸收一档——顶部「音乐」标题 30→26（搜索/⋯圆钮本就是 40、图标约 15）；Cover Flow 中间卡上限 150→148（0.375 屏宽公式，侧卡同步）、倒影高 42→36、专辑名 19→16/歌手 12.5→12、页码点间距 5→4；随机/全部播放高 46→44、图标 16/字 15、间距 14→12；分区标题 19/20→18.5、查看全部 subheadline→12、上边距 22→18；继续听卡高 62→60、封面 42→40、歌名 13.5/歌手 11.5、播放钮 28、间距 10→8；收藏六格高 52→48、图标 18→17、字 12.5→12/计数 11，我喜欢的宽 132→124、爱心 38→34；排行榜种类/时段胶囊 28/25→26/24、领奖台封面 96/80→90/76、台高 52→48、行卡 52→50（封面 38→36、歌名 15→14）；常听艺术家头像总直径 104→98、最近添加外宽 96→92、地区卡 118×50→112×48；歌手页最新发行 165→155、常听行 56→54、分区标题 18.5（播放/随机 44 不变）。颜色/功能/Liquid Glass 不动。② 背景完全没变排查修复：封面加载路径与 MusicCover 相同（ArtworkManager.image(.thumb)）无问题；旧 rotate() 的 rotating 布尔守卫与 .task(id:) 取消互相吞（代次变化新 task 被挡回、旧 task 取消返回 nil、无人重试，layers 永远为空）+ 候选逐个串行等网络超时 + 0.34 小尺寸放大图层脆弱。重写 MusicHomeRandomBackdrop：序号后到者胜、候选池专辑+曲目封面、优先内存缓存封面立刻显示、未缓存并发竞速 8 张取首个成功（6s 超时）、预载独立 Task、两层显式共存交叉淡入旧层延时移除；图层简化全屏 scaledToFill + blur 55 + saturation 1.45/brightness 0.06、scale 1.12→1.08；遮罩再减（0.08/0.22/0.48）、左右霓虹边缘光 0.24→0.28。一眼能看出随机封面模糊铺满+粉紫蓝光。未编译（无 Xcode，语法/diff 自查）。
- 1.23.299 (485): 去掉歌手页头图横向模糊带 + 死代码清理 + 背景色板校准（只改本地，含 296–298 未出包修改；顶部/底部菜单结构不动）：① 横带来源——顶栏毛玻璃 ArtistTopGlass 旧版 46pt 矩形玻璃+底部 0.5pt 白线，且 glass 进度区间 hero-380 在头图收至屏高 38% 后为负，顶部未滚动就半显、玻璃底边在头图约 105pt 处切出硬边横带。修：glass 进度改 max(hero-240,60)→max(hero-120,180)（顶部必为 0），玻璃延伸到状态栏（118pt）下沿渐变 mask 平滑淡出、去掉分隔线；歌手头图 mask 与整页深蓝紫遮罩改多段平滑渐变无斜率突变。专辑页共用同一 ArtistTopGlass 一并修复；主页顶部渐隐为连续渐变无同类硬边。顶栏返回/更多圆钮 Liquid Glass 不变。② 死代码清理——删旧主页 MusicHomeSections（约 413 行）+ MusicAccent（21 行），删 MusicCoverFlowV10.swift 整文件（386 行，MusicFlowHero/MusicCoverFlow/MusicHomeAurora/MusicFlowDots/MusicFlowGeometry 只被旧主页引用）；逐符号全工程 grep 确认零引用后删，删后复扫无残留（仅注释提及）。保留：MusicKindChips（MusicView 顶部分类在用）、RecentAlbumSort（主页 V2+最近添加整页）、MusicLGHeart（主页/收藏）、ChartPeriod/ChartKind/ChartEntry/MusicChartSection/MusicChartView（排行榜整页）、MusicRecentAlbumsView（最近添加整页）。③ 背景色板按参考图+极光图校准并写进 MusicHomePalette 注释：底色深海军蓝 #07081A–#0B0E2A、粉紫霓虹 #D94FD8/#B355C5、亮粉 #FF4FC3、紫 #7B4FE0、蓝 #2456E6、青 #12B5D6；默认极光四色换色板值，封面提取色向色板靠 45% 不偏灰不偏棕；光带布局照极光图（粉紫带右上斜落两团、蓝带左中、青光左下），边缘霓虹固定 #FF4FC3/#2456E6；歌手页底色与粉/蓝光晕同色板。未编译（无 Xcode，语法/diff 自查）。
- 1.23.300 (486): 专辑内页按参考图修正（只改本地，顶部/底部菜单结构不动，Liquid Glass 全用，色板深海军蓝/粉紫霓虹/亮粉/蓝/青）：① 背景——封面模糊铺底之上叠深蓝紫多段平滑遮罩（顶 0.10→底 0.97）+ 顶部粉光晕/左粉/右蓝 RadialGradient，封面棕灰只留顶部氛围区、往下融进深海军蓝（真机整页棕灰浑浊）；横向模糊带同歌手页 299 修法（ArtistTopGlass 下沿渐变 mask 无硬边、遮罩无斜率突变）。② 封面约 180 居中（上限 186），玻璃相框 inset 6→3 细边、粉阴影收（0.28/16）、倒影高 0.2→0.16 倍、透明度 0.22。③ 专辑名 28→24 居中最多 2 行，歌手名 22→17 粉色居中，元信息 15→12 灰居中一行截断，流派只取第一段（真机整串太长）。④ 播放/随机高 50→44、字 15、整组宽上限 560→380（每颗约 150），爱心圆钮 50→44。⑤ 曲目整表玻璃卡不变，行高约 52（minHeight 50→44 + 纵 padding 4），序号 17→13、歌名 17→15、歌手 14→12、时长 15→13、更多钮收小，分割线左缩进 56→48，正在播放行粉色进度线保留 + 右侧均衡器小柱。⑥ 底部「XX 的专辑」标题 22→18.5，封面 116→92 玻璃相框 inset 3 live，标题 12.5/年份 11.5，列宽 126→100，底部留白 120 避悬浮导航不变。功能不变。未编译（无 Xcode，语法/diff 自查）。
- 1.23.301 (487): 播放界面按参考图修正（只改本地，Liquid Glass 全用，色板深海军蓝/粉紫/亮粉/蓝/青）。① 进度条/音量条「不变」根因与修复——旧 M3 样式已播/未播同为封面棕色系（accent vs accent 32%）几乎分不清、竖条 thumb、elapsed 0.5s 跳更新，看着像没动；音量观察的通知名 "SystemVolumeDidChange" 不存在（正确名 AVSystemController_SystemVolumeDidChangeNotification）、MPVolumeView 宿主 1×1 未 layout 内部 slider 可能未生成 setValue 落空后被轮询拉回；两条拖动手势还与整页下拖收起竞争。改 NPThinSlider 细轨共用组件：已播白→亮粉 #FF4FC3 渐变、未播半透明白、小圆 thumb，拖动 thumb 11→18 放大+轨 3.5→6 变粗 spring 弹性，highPriorityGesture；进度 elapsed 定时器 0.5→0.25s + linear 0.3s 插值连续推进不跳秒，拖动预览时间（左已播/右剩余）；音量正确通知名+0.25s 轮询+宿主真实尺寸强制 layout 递归找 slider+松手 1s 内不拉回，系统音量键变化 thumb spring 跟随。删旧 M3Wave。② 背景封面模糊上叠深蓝紫多段遮罩+粉/蓝光晕（NowPlayingBackdrop，同专辑页），棕灰不再铺满。③ 封面 0.64 屏宽→约 240（0.61 屏宽上限 250），玻璃边 2.5→1.2 细边、圆角 20→16。④ 歌名 26→24 居中、歌手 19→15 灰居中、爱心圆钮 44→40。⑤ 音质胶囊字 11 高 26 居中（粉色 codec 块），时间 12 在进度条两端下方。⑥ 播放控制玻璃胶囊组宽上限 330→260、高 62→72、播放圆钮 56→64 粉 tint；底部功能圆钮 44 不变、播放队列胶囊高 44→40。功能不变（歌词/投放/循环/队列/收藏）。未编译（无 Xcode，语法/diff 自查）。
- 1.23.302 (488): 歌手列表页修正（只改本地，叠加 300/301，顶部/底部菜单结构不动，Liquid Glass，色板深海军蓝/粉紫/亮粉/蓝/青）。① 空圆根因——列表页没走主页已修好的头像组件：只取第一张专辑封面喂 MusicCover 并登记 zoom 来源（musicArtistZoomSource），真机整圆被藏掉只剩描边（同 1.23.289 主页教训），且单候选失败无兜底。改复用主页「常听艺术家」同款 MusicHomeArtistAvatar（大圆头像+厚玻璃环粉紫下缘辉光），候选链共用 candidates(for:)：已缓存歌手照→专辑封面→曲目封面（去重封顶 6）→联网核对歌手照→渐变首字母，不登记 zoom 普通推入；地区页歌手格同修。② 背景——旧版全局暖灰底 HomeStyle.bg + 当前封面顶部棕色压暗，改深海军蓝底+粉紫/亮粉/蓝/青静态光晕（MusicArtistListBackdrop，同主页色板，跟着通道分页滑，顶部压暗对歌手列表隐藏）。③ 网格手机 3 列→4 列，头像内径约 74（总直径约 82，393 宽），姓名 13 居中、专辑数 11 灰字居中，标题 34→26、数量 19→13（MusicLGPageTitle 加可选字号，其余子页面不变）；iPad 多列内径封顶 76。④ 649 位性能——LazyVGrid 懒加载不变，头像走 thumb 小图档，候选只扫到凑满 6 张不全量遍历曲目，ArtistPhotoStore 加内存缓存（原来每格查歌手照都拷贝 UserDefaults 整个字典），背景静态不跑动画。功能不变（选择合并/进歌手页）。未编译（无 Xcode，语法/diff 自查）。
- 1.23.303 (489): 地区页（华语）按参考图实测比例修正 + 背景必然可见 + 全局密度复查（只改本地，叠加 300–302，顶部/底部菜单结构不动，Liquid Glass，色板深海军蓝/粉紫霓虹/亮粉/蓝/青）。比例基准 393pt 屏宽：地区页中间 Cover 卡 38%≈149（上限 150、侧卡 0.84 缩放 28° 斜放、中间卡渐隐倒影）、地区名 6%≈24、计数 12、全部/随机播放钮高 11%≈42 每颗约 140、分类分段总高 34 字 13、国语/粤语胶囊高 28 字 12、歌手头像 16%≈63（常听艺术家同款玻璃环组件多级兜底，不再单封面+zoom 登记的空圆，5 个横排露下一个，姓名 12）、专辑封面 21%≈83（外宽 84 玻璃相框，标题 12/歌手 11）、歌曲行高 12%≈47（封面 36/歌名 14/歌手 11/播放钮 26，整表玻璃卡）、分区标题 4.7%≈18.5 查看全部 12。背景没显示根因：地区页旧版 .background(MusicBackdrop())→TimeMeshBackground 自 1.23.252 起只是 HomeStyle.bg 暖灰纯色；改自带 MusicRegionBackdrop（同歌手列表页修法）：深海军蓝底+地区封面全屏模糊氛围（opacity 0.55/blur 55）+深蓝紫多段遮罩+粉紫/亮粉/蓝/青光晕，底色光晕不依赖封面加载必然可见。全局密度（无参考图页面按同密度推导）：共用组件 MusicLGSection 标题 22→18.5、MusicLGChip 高 40→30 字 16→13、MusicLGSongRow 封面 44→40 歌名 17→15 行高 52→46、MusicLGTrackCard 封面 48→40 歌名 17→15 播放钮 34→28（搜索/收藏行同步收）、ArtistSongMini 行高 54→50；排行榜整页胶囊 34→28、时段 30→26、行封面 42→38 歌名 16→14、展开胶囊 36→32、皇冠 30→25；最近添加整页标题 15→12.5 网格间距 18→14；收藏页标题 30→26、三卡图标 30→24 标题 19→16 纵 padding 20→14、子页头 28→24、专辑网格最小列宽 108→84；搜索页搜索框高 54→44 字 19→16、结果标题 22→18.5、歌手卡头像 56→48 行高 72→60、专辑 104→84、歌单/有声书行 60→52；歌单页标题 22→18.5、新建歌单钮 52→44、列表头图 0.44→0.40 屏宽 标题 28→24 播放对 46→42。主页（Cover 卡 37.5%/标题 26/播放钮 44/继续听 60/头像总直径 98/最近添加 92）、歌手页（头图屏高 38%/名 34/按钮 44/最新发行 155/常听行 54）、专辑页（封面约 180/名 24/按钮 44/曲目行 52）、播放页（封面约 240/歌名 24/控制组 260×72）、歌手列表（4 列头像总直径约 82/标题 26）此前已按各自参考图比例收，本版复查无明显超比例项。功能不变。未编译（无 Xcode，语法/diff 自查）。
- 1.23.304 (490): 全部换成 Liquid Glass 2.0 全局审计（只改本地，叠加 300–303，顶部/底部菜单结构与尺寸比例不动）。审计结论：主页/歌手列表/歌手页/专辑页/播放页/地区页/排行榜/最近添加/收藏/搜索/歌单主体玻璃面此前已走真 glassEffect（MusicGlassSurface/MusicGlassLite/MusicHomeGlass 封装，clear 大卡/regular+interactive 胶囊圆钮，iOS 26 以下 Material 兜底）；迷你播放条非嵌入态走 .glass()、嵌入态与底部导航为系统 TabView/accessory 原生 Liquid Glass；顶栏圆钮 musicGlassCircle。本版清掉残留模拟面：顶部分类胶囊选中粉实心/未选中灰实心→粉 tint/无色真玻璃（matchedGeometry 滑块保留）+ GlassGroup 合并折射；排行榜整页种类/时段选中白实心→白 tint 真玻璃、新上榜灰胶囊/名次牌深色实心/名次章渐变填充/领奖台椭圆高光面→真玻璃；Cover Flow 厚玻璃边模拟填充→真 clear 玻璃+淡紫 tint（只保留粉白蓝高光描边，3D 旋转折射稳定性需真机确认）；主页滚动淡出胶囊黑叠层去掉改玻璃 tint 加深；地区页分段选中白叠层→白 tint 玻璃 + GlassGroup；播放页音质胶囊 codec 实心→accent tint 玻璃、底部功能钮组加 GlassGroup；专辑页刮削进度 toast 黑胶囊、删除选择条灰底/删除中 toast、歌手页关于卡灰底、封面搜索胶囊与搜索框、系列/MV 角标黑胶囊、歌手顶栏滚动播放白实心圆钮、电台台标小标、格式小牌白底→全部真玻璃；bordered/borderedProminent 按钮（封面重搜、有声书继续听/播放、歌词搜索）→系统 glass/glassProminent 按钮样式。例外（非玻璃面，保留）：歌手名/简介更多渐隐暗罩、分割线、进度细线、封面高光描边 rim、sheet 系统呈现背景。功能不变。未编译（无 Xcode，语法/diff 自查）。
- 1.23.305 (491): 全部 UI 按 10 张参考图比例逐页逐元素修改 + 统一字阶（只改本地，叠加 300–304，先不出包，顶部/底部菜单结构不动，Liquid Glass 2.0 全用，色板深海军蓝/粉紫/亮粉/蓝/青）。统一字阶（MusicLG 常量，全音乐 UI 一套）：页大标题 34 heavy、主页标题 26、居中页标题 30、详情标题 24、分区标题 18.5 bold、卡片标题 15 medium、小卡标题 13 medium、次要 12、计数/元信息 11、胶囊 13、主按钮 15 semibold、查看全部 12；间距页边距 16/分区上距 18/卡间距 8；形状照图（胶囊 Capsule、圆钮 Circle、卡片圆角 18、小卡 16、封面 9–14）。共用组件套规范：播放对默认高 44 字 15 间距 12、胶囊高 32、歌曲行封面 44。逐页比例（393pt 基准，占屏宽）：主页 Cover 中间卡 37.5%→42%（约 165）、我喜欢的大卡 35.5%（约 140）心 40、六格高 52、常听头像总直径 98→82（21%，4 个露下一个）、最近添加 92→80（20%，4 张露下一张）、领奖台 92/78（23%/20%）、排行行高 54 封面 40 歌名 15；专辑页封面 46%→42%（约 165）、底部专辑 92→84（21%）；播放页封面 61%→56%（约 220）、控制组宽 63% 高 72；排行榜整页行封面 44（11%）歌名 15、领奖台同主页；搜索页歌手卡头像 52 卡高 64、专辑 88（22%，4 列）；MV 2 列 16:9 卡间距 14、标题 15/歌手 12、胶囊补「其他」四颗；我喜欢的大玻璃心卡 40%→46%（约 181）、标题照图「我喜欢的」、播放对宽 300、「最近添加/名称」排序小胶囊（可切换排序）；地区页字体套字阶（小卡 13/歌曲 15/次要 12/计数 11）；歌曲列表页整表玻璃卡、行封面 44 行高约 56、FLAC 小牌、正在播放粉框行（已有）、新增右侧字母索引 A–Z 玻璃胶囊点按滚动定位（按名称/歌手排序取首字母第一首）。功能不变。未编译（无 Xcode，语法/diff 自查）。
- 1.23.306 复查确认（只改本地，叠加 300–305，先不出包）：逐项核对背景（主页随机封面缓存优先+竞速+遮罩 0.08/0.22/0.48、歌手列表/地区深蓝紫底+光晕不依赖封面、专辑/播放封面模糊+深蓝紫遮罩）、比例（Cover 42%/收藏大卡 35.5%/头像 21%/最近添加 20%/专辑 42%/播放 56%/地区 38%）、Liquid Glass（Material 仅 iOS 26 以下兜底）、进度/音量细轨绑定（MusicClock 0.25s、正确系统音量通知名+MPVolumeView 真实尺寸宿主）、头像多级兜底、死代码零残留引用、括号平衡与 HEAD 一致、类型无重名、diff --check 干净。复查发现并修复：文字字号残留 14/16/12.5/11.5/13.5 归入统一字阶（15/13/12/11），搜索页热门歌手/歌手卡头像改 MusicHomeArtistAvatar 多级兜底不登记 zoom 防空圆，搜索空状态标题/姓名套字阶。未编译（无 Xcode）。
- 1.23.307 (493): 修 1.23.306 CI 编译失败（run 49992037914 Build exit 1）。静态审查 300–306 全部改动找到 2 处注释吞大括号语法错误：MusicHomeV2 最近添加 NavigationLink 闭合 `}` 写在行尾注释里、MusicVideos MV LazyVGrid 开括号 `{` 写在行尾注释里，注释后移括号恢复。逐文件复查其余改动（glassEffect/GlassGroup/字母索引/NPThinSlider/背景/头像候选链/字阶常量）无缺失符号、重名或参数错误。只改本地未 push，未编译（无 Xcode）。
- 1.23.308 (494): 修 1.23.307 CI 编译失败（run 49997069486 Build exit 1）。三组并行逐文件审查 300–307 全部改动，找到几乎确定的硬错误 1 处：MusicRegionBackdrop.load() 里 `await …image(.hero) ?? …image(.thumb)`——?? 右侧是同步 autoclosure，async 调用放不进去（'async' call in an autoclosure that does not support concurrency），拆成两步 await 保持短路语义。防御性保守改法 3 处：专辑页 genre 可选链跨行拆 rawGenre 两步；NPThinSlider CGFloat/Double 混算显式转换（CGFloat(f)/Double(...)）；头像候选链 candidates(for:) 改名 candidateCovers(for:)（避开与存储属性同名）并标 @MainActor（内调 ArtistAlias.canon 是 MainActor 隔离），5 处调用同步。其余改动（glassEffect/GlassGroup/.glassButton/字母索引 ScrollViewReader/NPThinSlider/ArtistPhotoStore 内存缓存 nonisolated(unsafe)/背景/字阶）逐项核对定义与先例无误。只改本地未 push，未编译（无 Xcode）。
- 1.23.309 (495): 修 308 真机严重问题（只改本地未 push，比例/字体/结构不动）。①玻璃盖字根因：GlassEffectContainer 包内容卡片时合并玻璃层盖到文字/图标之上折射（收藏六格/排行榜行/歌手常听行/最新发行/播放按钮整片模糊），GlassGroup 改直通不再用容器，卡片各自 glassEffect 做 background、内容在玻璃之上；MusicGlassSurface 无 tint 默认深蓝紫染色（clear 0.38/regular 0.32），MusicGlassLite 行卡改 regular 深 tint，MusicHomeGlass tint 加深（0.42/0.34），粉胶囊 tint 0.62→0.78 白字对比。②背景绿色过亮：主页遮罩 0.08/0.22/0.48→0.25/0.45/0.70，顶部渐隐 0.10→0.28，封面层饱和 1.45→1.15/亮度 0.06→0/对比 1.08→1.02，环境光向色板靠 45%→65%。③领奖台椭圆环收细（2.4/1.4→1.2/0.8）辉光减半、霓虹渐变透明度 0.85→0.55、台身高 36→42。④歌手页头图顶部加深 0.30、名字暗罩 0.42→0.62。未编译（无 Xcode，语法/diff 自查）。
- 1.23.310 (496): 背景按参考图统一深蓝紫（只改本地未 push，叠加 309）。问题：主页/播放页被封面颜色整页染色（红/绿铺满），参考图深海军蓝底、封面只在顶部隐约透出、粉紫蓝光晕点缀。统一规格：底色深海军蓝 #07081A–#0B0E2A 占主导，封面模糊层 opacity 0.40–0.42 且顶部渐隐（中部以下基本消失），深蓝紫遮罩顶 0.45/中 0.65/底 0.85，固定光晕粉紫 #D94FD8 右上/亮粉 #FF4FC3 左/蓝 #2456E6 右/青 #12B5D6 左下。落点：①主页 MusicHomeBackdropLayer 0.42+顶部渐隐 mask、饱和 1.05，遮罩 0.25/0.45/0.70→0.45/0.65/0.85，极光封面色向色板靠 65%→80%（配色按参考图，封面不主导）；②DynamicAlbumBackground/BackgroundCrossfade 新增 navy 模式（深海军蓝底、封面层 0.40 顶部渐隐、电影级 mesh/blobs 降透明度、深蓝紫遮罩+固定光晕），专辑/歌手/播放页传 navy:true，播放页背景仍是当前歌曲封面模糊只透氛围+封面后方粉光晕，电台改深海军蓝底+台标色顶部光晕；有声书/播客不传 navy 保持原样；③地区页封面层 0.55→0.42 顶部渐隐、饱和 1.35→1.05、遮罩统一 0.45/0.65/0.85；④列表/搜索/排行榜/MV/歌手简介页 MusicBackdrop 改深蓝紫静态光晕背景（旧 TimeMeshBackground 暖灰纯色）；⑤MusicView 顶部 posterTopFade 对音乐页全隐藏，不再叠当前封面色压暗染顶栏。未编译（无 Xcode，语法/diff 自查）。
- 1.23.311 (497): 播放控制键 + 音质胶囊修正（只改本地未 push，叠加 309/310）。①播放控制键照参考图重做：液态玻璃长胶囊（宽约屏宽 63% 上限 264、高 58、clear 通透玻璃白 tint 0.10 + 高光边），中间圆形播放钮凸起（直径约屏宽 18% 上限 76、比胶囊高上下各鼓出约 7、clear 玻璃白 tint 0.16 + 阴影），去掉旧版粉色 tint 实心圆；左右改双三角 backward.fill/forward.fill（去竖线）25pt，播放图标 30pt。②Audio quality 胶囊恢复常驻：旧版 player.quality 为空时整行不显示、真机看着像被取消；改常驻显示，真实规格（codec/位深/采样率/码率/声道）读到前先显示真实容器格式 + 解码引擎占位（如 FLAC · MPV 解码），读到后自动替换；位置进度条时间下方居中，小玻璃胶囊高 26 字 11 不变。未编译（无 Xcode，语法/diff 自查）。
- 1.23.312 (498): 恢复之前的波浪进度条和音量控制条（只改本地未 push，叠加 309-311）。用户要旧 UI/UX：①进度条恢复 1.23.128 M3 波浪（从 git 历史 267f80b 找回 M3Wave）：已播流动粗波浪（线宽 5、波长 40、振幅 4、phase 2.4 流动）+ 空隙 + 竖杠 thumb（高 24/拖动 32、整条 scaleY 1.2），未播淡直线 + 末端圆点；播放时动、暂停 amp 0 变直（0.5s 过渡）。②音量条恢复 1.23.97 M3 样式：粗胶囊已播（高 6）+ 空隙 + 竖杠 thumb（高 24/拖动 30）+ 未播淡胶囊 + 末端圆点。保留 301 修好的功能：进度 elapsed 0.25s + linear 0.3s 插值连续推进、拖动预览松手 seek、音量正确通知名 + 0.25s 轮询 + MPVolumeView 真实尺寸宿主递归找 slider + 拖后 1s 不拉回、两者 highPriorityGesture 不被下拖收起吞；颜色白→亮粉渐变已播/半透明白未播，不再跟封面同色分不清。删 NPThinSlider 细轨组件。未编译（无 Xcode，语法/diff 自查）。
- 1.23.313 (499): 地区页紧凑化（只改本地未 push，HEAD d0e9136 之上）。真机地区页太松散，参考图一屏看到 Cover/地区名/按钮/分段/歌手/专辑/歌曲开头，按比例再收：Cover 中间卡 38%→34%（上限 150→134，约 134）、倒影高 34→26、地区名 24→22、计数 12→11、全部/随机播放钮高 42→38 且整组宽 294→268（每颗约 128）、分类分段总高 34→30（行高 28→24）且宽 322→300、国语/粤语胶囊高 28→26（外框 36→32）、VStack 间距 12→10 + 分区标题上距 6→2（分区间距 18→12）、歌手头像 side 56→50（加玻璃环总直径 64→58）姓名 12→11、专辑 side 74→66（外宽 84→76）横排间距 12→10、歌曲行 minHeight 44→41（行高约 47→44）、顶部留白收（Fan 上距 4→0、页上距 16→6）。背景深蓝紫极光保持，玻璃不盖字（309 GlassGroup 直通）。未编译（无 Xcode，语法/diff 自查）。
- 1.23.314 (500): 地区页菜单控制条去掉多余的「全部」（只改本地未 push，HEAD e402e10 之上）。参考图分类分段为 全部/歌手/专辑/歌曲，下面只有 国语/粤语 两颗胶囊；真机华语子分类行多渲染了一颗「全部」胶囊（subChip("全部", nil)）。去掉该胶囊，只留国语/粤语；默认 sub=nil 两颗都不选（即全部），点国语/粤语筛选、再点同一颗取消回全部、点另一颗直接切换，筛选逻辑 match() 不变。检查其他地区：子分类胶囊只在华语（region == .cpop）渲染，其余地区无此行、无同类重复；分类分段的「全部」保留。未编译（无 Xcode，语法/diff 自查）。
- 1.23.315 (501): Cinematic Neon Glassmorphism 设计系统深化（只改本地未 push，用户说暂时不出包，HEAD a18a7d4 之上）。用户定义：不是简单渐变，而是动态专辑封面+环境光+霓虹辉光+3D 空间+玻璃材质+景深组合；主页目标图：顶部封面人物氛围透出、Cover Flow 大中间卡两侧 3D、镜面倒影、粉紫霓虹辉光、玻璃卡、领奖台椭圆台。比例/字体/结构不动。落点：①设计系统六层注释写进 MusicHomeV2 文件头；②动态封面：主页封面层 0.42→0.50 只顶部渐隐透出人物、极光引擎加序号守卫防连换覆盖、BackgroundCrossfade 修空 key 残留旧封面/fallback 不监听/减弱动态不生效三洞、旧层停电影级动画、电影级 TimelineView 限 30fps；③环境光：播放页新增 MusicEnergyGlow 封面后方粉紫+蓝光随播放呼吸（模拟能量不挂 tap）、主页 Canvas 非前台暂停；④霓虹/玻璃 token 统一：主粉对齐 #FF4FC3、辉光软/热两档、主页高光边向子页靠拢一半、子页 rim 白 0.42→0.34；⑤3D/景深：Cover Flow 侧卡光学衰减（变暗降饱和、opacity 下限 0.70 去幽灵感）、镜面倒影统一顶部有效 alpha 约 0.30 加接触影椭圆、领奖台 2/3 号朝中心 yaw 7 度并略暗、按压压入玻璃（下沉 1-2pt）、主页景深顺序定版（遮罩上只留一层极光 alpha 同比下调+暗角）。未编译（无 Xcode，语法/diff 自查），暂不出包等用户指令。
- 1.23.316 (502): 色板比例落地（只改本地暂不出包，叠加 315 未提交）。用户提取色值定版：午夜海军蓝 #171937、深紫 #32294E、暮光紫 #613A6A、蓝紫 #2C3C74、荧光粉 #E15BB6、柔粉/浅粉白 #E4BAD7、电光蓝 #3E5EAD、雾紫白 #A19AC1、白 #FFFFFF；比例 55%深蓝/20%深紫/12%紫/8%粉/5%蓝。MusicHomePalette 全 token 替换（旧名别名兼容，调用点不动）+ 新增 primaryGradient 粉紫渐变/secondaryGlassTint 透明深紫/文字白+淡紫白；MusicGlassTone.pink 切 #E15BB6、默认玻璃 tint 改深紫 #32294E、rim 粉收敛。粉色面积收敛：主页/地区/专辑/播放背景粉光晕透明度下调（粉 0.20→0.12 等）、选中胶囊 tint 0.78→0.62、圆钮 0.62→0.50、行卡选中 0.45→0.38，粉只留光晕/主按钮/重点交互不铺满；青色去掉改蓝紫（非彩虹）；专辑封面保留原色。未编译（无 Xcode，语法/diff 自查），暂不出包。
- 1.23.317 (503): 全部修完代码检查问题（只改本地未 push，用户说全部修完再出包，叠加 315/316）。高：①色板别名翻转修正 base=午夜海军蓝 #171937、霓虹别名亮粉紫 #E15BB6 光晕可见并压低光晕透明度防粉泛滥；②主页玻璃 tint 统一深紫+电光蓝、旧系统回退 tint 统一、primaryGradient 真引用主按钮、次要文字雾紫白；③长列表真玻璃收敛（整表大背景/格式牌/行内圆钮/行卡改静态深紫面+高光边，真玻璃留页眉胶囊主按钮，视觉不变）；④body 全曲库计算缓存（resolve/歌曲 filter+sort/地区分组等派生缓存）；⑤收藏孤儿 remap/prune、计数 resolve 后、去重、批量合并写盘、收藏歌手 Lazy；⑥字母索引拼音首字母、非名称排序隐藏、点击区放大；⑦进度 seek 1.5s 宽限防回跳、duration≤0 禁用、clamp 防误切歌；⑧歌词时钟隔离只换行重算。中：双重遮罩减轻、EnergyGlow/极光/电影级暂停降帧、极光守卫误杀修、Cover 接触影羽化+倒影只建可见、全屏 blur 预模糊、音量 slider 失效提示重试、音质胶囊真实格式诚实占位、字阶偏离归阶。低：死代码删（MusicBackdrop 无用链/播放页旧组件/HomeHeader 等）、Color.pink 清零、注释不符修正、队列 id 不用 offset、VoiceOver 调节。未编译（无 Xcode，括号/注释吞括号/async??/重名自查），等出包指令。
- 1.23.318 (504): 修 317 CI 编译失败（Build exit1 无日志，只改本地未 push，HEAD cd35288 之上）。三组并行全量静态审查 315-317 全部 20 个改动文件：无几乎确定的编译错误（重名/注释吞括号/async??/删除符号残留/tuple ForEach/@State 引用型缓存/FavoriteManager init 订阅逐项排除），按保守改法把全部可能项改掉：①嵌套 MusicClock.Progress 提升顶层 MusicClockProgress（避 @MainActor 隔离继承推断）；②MusicLibKey.resolve 加 @MainActor（同步访问 MainActor 的 MusicStore.allTracks）；③seek completion 不捕获 self 改走 MusicPlayer.shared（照 attach 先例）；④最近添加 ForEach 内嵌缓存 get 尾随闭包提算 list；⑤countCache/mvCache 的 switch 多路 return 闭包抽 computeTabCount/computeMVList 显式返回类型；⑥字母索引静态函数 indexLetter(for:) 改名 letterKey(for:) 避与 @State 同名根；⑦主页极光/播放页 EnergyGlow 的 wake() Task 加 @MainActor；⑧搜索歌手名表 Dictionary(uniqueKeysWithValues:) 改 uniquingKeysWith 防重名 trap；⑨进度/音量 accessibilityValue 三元包 Text 锚定重载。未编译（无 Xcode），等出包 CI 验证；若仍失败需登录看日志 error 行。

- 1.23.319 (505): 修318唯一编译错误 MusicSearch.swift:37 ArtistAlias.norm 主actor隔离，norm/hans 纯函数改 nonisolated。

- 1.23.320 (505): 歌手页右边四格平齐左边，左卡定高、右4行均分同高，行内紧凑排版。

- 1.23.321 (506): 主页背景极光不明显修复（只改本地暂不出包，叠加 320 未提交）。真机主页看不出极光，根因三处：①默认极光色太暗（暮光紫/蓝紫原值，封面色向它靠 80% 后光晕消失）；②动态 Canvas 小尺寸 blur 32 等效 94pt 把径向光晕冲淡；③无固定光带保底，暂停停表后只剩暗色。修：新增固定极光光带层（遮罩/暗角之上、动态层之下，screen 混合，粉紫右上斜落两团、极光蓝左中、青蓝左下、暮光紫右下，静态永远可见）；默认极光四色提亮（亮粉紫/极光蓝 #256BDA/青蓝 #1394D1/暮光紫）；动态光晕透明度抬档 0.12-0.24、blur 32→10、加 screen 混合；遮罩顶 0.28/中 0.46/底 0.72 轻减。深海军蓝底不变，封面只顶部隐约，粉不铺满；背景在通道层固定、内容滚动不跟随。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.322 (507): 背景透明玻璃感修复（只改本地暂不出包，叠加 320/321）。用户：背景像毛玻璃不是透明玻璃。根因 Glass.regular 本就是雾面+默认 tint 0.34-0.42 太重+旧系统 material 0.55。修：音乐玻璃全部 Glass.clear 透明清玻璃（MusicGlassSurface/MusicHomeGlass/Glass.glass），默认 tint 降 0.14，高光边反射提亮（白 0.55），行卡静态面改半透明深紫透光（0.28/0.18），旧系统 material 降 0.22。极光透过卡片清晰可见，文字白字对比保持。未编译，暂不出包。
- 1.23.323 (508): 取消主页自绘顶部三件（只改本地暂不出包，叠加 320-322）。用户：上面「音乐」标题/搜索/⋯ 取消，顶部系统导航已经有了。删 MusicHomeV2 标题行整行与 moreMenu 传参，内容从 Cover Flow 直接开始上移（去掉标题行高与 Cover 上距，无专辑时播放按钮也不留上距），不留空白；滚动收缩保留 Cover Flow/播放按钮/顶部通道胶囊连续淡出收缩，只去掉标题那一路。顶部通道分类与底部标签结构不动，导航栏 ⋯ 菜单与右下搜索标签功能不变；死代码删净（标题行专用的 musicOpenSearch 通知接收与通知名）。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.324 (509): 电台通道 UI 下半部分修复（只改本地暂不出包，叠加 320-323）。真机电台页下半部分奇怪：我的电台卡过大、台名截断、添加按钮过大、底部大片空白、背景风景图太亮不统一。修：背景撤黄昏风景整图，改与音乐页统一深海军蓝 #171937 + 固定极光光带（粉紫右上/极光蓝左中/青蓝左下/暮光紫右下，screen 混合静态）；玻璃统一透明清玻璃（深紫 #32294E tint 0.22、rim 白 0.55+荧光粉、轻玻璃深紫透光、旧系统 material 0.22、水泡钮 0.18）；我的电台手机改 4 列×2 行紧凑格（前 7 台+更多，约 20% 屏宽照音乐页最近添加），台名 13pt 两行完整定高、格式 11pt，格间距 14→10，推入页格子同步 4 列；添加电台胶囊/爱心圆 50→44、字 15，分区标题 18.5、整理链接 12，NOW PLAYING 19、⋯ 圆钮 38，底部留白 96→24 内容填满。顶部通道与底部标签不动；删死代码 RadioHomeBackdrop/横滑 row。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.325 (510): 主动全盘自查（只改本地暂不出包，叠加 320-324）。查播客/助眠/电台上半/音乐子页：播客通道是同类问题重灾区——暖黑底 #13110f+香槟色、月夜/湖面风景图背景、PodGlassBG 全程 ultraThinMaterial 0.55 毛玻璃雾面（无真 glassEffect）、分区标题 24/顶栏 34 偏离统一字阶（音乐分区 19）、书架/更新卡标题一行截断、添加按钮 60 过高。修：PodTheme 换色板（海军蓝 #171937/深紫 #32294E/雾紫白/荧光粉 #E15BB6），主按钮粉紫渐变；PodGlassBG 改 iOS 26 Glass.clear 透明清玻璃（lite 半透明深紫、旧系统 material 0.22），rim 白→粉；首页/推入页背景撤风景图改深海军蓝+固定极光（复用 RadioLakeBackground），删死代码 PodBackdropImage；顶栏标题 34→28、搜索/⋯ 50→44（播客搜索/订阅源·OPML 菜单是独有功能、顶部导航没有，保留不删）、分区标题 24→19、详情分区 26→19、添加播客 60→50、书架台名 14 两行定高、更新卡标题 15 两行。电台残留雾面：RadioBubble/RadioSheetBackground material 降 0.22。助眠「静」是独立鼠尾草绿+场景动画设计、底部 160 为悬浮条留白，不动；有声书/音乐子页/电台上半无同类明确问题（推入页底部 120 为迷你条留白）。320-324 diff 静态审查通过（新符号无重名、括号与 HEAD 同差、删除引用无残留、无 await+??、git diff --check 干净）。未编译（无 Xcode），暂不出包。
- 1.23.326 (511): 音乐主页背景改预览图效果（只改本地暂不出包，叠加 320-325）。用户问为什么不把音乐背景改成预览图这样。强度照预览图不要淡：固定极光光带全面抬档放大（粉紫右上 0.68 大面积斜落成光幕、荧光粉 0.42、左上暮光紫 0.48、极光蓝左中 0.56、青蓝左下 0.50、右下暮光紫 0.42、底部蓝 0.38 托领奖台），新增 auroraRay 光幕条纹（细长斜椭圆+blur screen，右上粉紫光帘/左中青蓝光帘）；遮罩减轻顶 0.16/中 0.32/底 0.56，封面顶部 alpha 0.50→0.38 只隐约透出、极光做主角；动态 Canvas 光晕同步抬档 0.20-0.36。透明清玻璃（322）极光透过卡片、Cover Flow 倒影保留，粉只光晕按钮不铺满。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.327 (512): 电台只改下半部分、上半回退（只改本地暂不出包，叠加 320-326）。用户：电台这样子不应该，把下半部分改一下就行。回退 324/325 对电台背景与上半的改动：RadioLakeBackground 恢复黄昏风景图 RadioBgDusk、RadioPalette 恢复长春花蓝/夜蓝紫/冰川白、玻璃 rim/sheen/lite/material/水泡恢复原值，NOW PLAYING 标题 20、⋯ 圆钮 44、菜单上距 52、分区间距 16、添加胶囊 tint 恢复 iceTint，sheet/搜索/睡眠定时恢复原样。保留下半紧凑修复：我的电台 4 列×2 行紧凑格、台名 13pt 两行完整定高、格式 11pt、格间距 10、推入页 4 列、添加胶囊/爱心 44 字 15、分区标题 18.5/整理 12、底部留白 24。播客 325 保留：极光背景独立为 PodcastAuroraBackground（播客首页/推入页改指它），不随电台回退。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.328 (513): 主页 Cover Flow 歌名/歌手上移靠近（只改本地暂不出包，叠加 320-327）。用户：这往上移动一点靠近 3D Cover Flow。倒影预留高 36→28（渐隐在 28 内完成，页码点在倒影下方不重叠），页码点上距 2→0，歌名上距 6→4、歌名/歌手间距 2→1，整组上移约 12pt。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.329 (514): Cover Flow 稍大 + 顶部雾化随机大海报（只改本地暂不出包，叠加 320-328）。用户：3D Cover Flow 稍微再大点，Cover 顶部到屏幕顶部背景改雾化随机大海报与主题融合（真机顶部纯色，照参考图顶部人像）。中间卡屏宽 42%→46%（393 宽约 181，上限 168→184、宽屏 220→240），侧卡 first/step 按卡宽比例同步放大。顶部海报：随机封面放大铺顶部约屏高 58% 区域，原图轻雾化 blur 14（弃预模糊小图色块，人物隐约可见），深蓝紫染色 overlay（顶 0.42/中 0.18/底 0.62）+ 极光光带上层叠加融合，alpha 顶 0.92 向下渐隐到透明融入背景；删 Layer.blurred/preblurred 死代码。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.330 (515): 歌手页最新发行与常听歌曲标题平行对齐（只改本地暂不出包）。根因右侧「查看全部」最小高 44、左侧标题行 28，常听歌曲标题被顶低一截且卡片顶部错位。两标题行统一 44 高同中心线，查看全部同线，卡片顶部对齐、底部平齐保持 320。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.331 (516): 专辑页取消收藏爱心 + 背景放大 cover 雾化铺满 + 播放/随机胶囊压扁（只改本地暂不出包，叠加 330）。用户：专辑页面多了个收藏取消，背景也不是放大的 cover 图片；播放/随机胶囊压扁一点太大高收一档。删 FavoriteButton 与专辑页 fav 观察者，播放/随机两颗等宽撑满（maxWidth 380），高 44→38。背景新增 AlbumPosterBackdrop：cover 原图放大铺满轻雾化 blur 16（照主页 329 海报，弃 200px 预模糊小图色块），alpha 顶 0.92 向下渐隐（0.45 处 0.84、0.75 处 0.48、底 0.24）融入深海军蓝；上层遮罩改顶 0.42/中 0.20/0.70 处 0.48/底 0.68 保文字对比，粉紫/荧光粉/电光蓝光晕抬档 screen 融合极光主题。缩略图先上大图后台换上，拿不到图露出下层 navy 极光。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.332 (517): 排行榜领奖台凸形台身（只改本地暂不出包，叠加 330+331）。用户：排行榜顶部做凸形领奖台，真机扁椭圆环像飞碟。主页与排行榜整页同步：1 号台最高凸起（主页台高 58/整页 116k）、2 号低台（40/88k）、3 号最低（32/76k），台身深紫玻璃厚度侧面渐暗、顶部椭圆台面高光、霓虹边缘光（1 金/2 荧光粉/3 电光蓝），封面按台高站台面（主页封面底距 18/7/0），歌名/名次章在台前下方。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.333 (518): 排行榜 4 名后行卡压扁 + 同类行卡统一大小（只改本地暂不出包，叠加 330-332）。用户：排行 4 到最后框架有点大可以压扁一点，这类全部压扁一点统一大小。统一规格 MusicLG.rowHeight 48 / rowCover 36 / rowPlay 26 / 圆角 16：主页排行榜行高 54→48、封面 40→36、行距 7→6；排行榜整页封面 44→36、播放钮 30→26、行高定 48；主页继续听高 60→54（含进度行高一档）、封面 40→36、播放钮 28→26；歌曲列表行封面 44→36 行高 48（分隔线左距 84→60）；搜索/收藏行卡封面 40→36、播放钮 28→26、高 48；专辑曲目行高约 52→48；歌手常听小卡非定高 50→48、封面 40→36、播放钮统一 26（定高平齐 45 不变）；地区歌曲行封面/播放钮走统一 token；搜索歌单/有声书行 52→48、歌手卡 64→56；旧 TrackRow 封面 48→36 行高 48。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.334 (519): 专辑播放/随机与主页统一（只改本地暂不出包，叠加 330-333）。用户：专辑里面的播放随机和主页的播放随机也改。抽统一组件 MusicLGPlayPair 为唯一实现：随机粉紫 primaryGradient 打底+真 Liquid Glass+粉色辉光（照主页随机播放）、播放/全部播放透明深紫玻璃、两颗等宽、压扁高 38（主页 44→38、歌手 44→38、专辑保持 38）、间距 12、字 15 semibold、图标 16、按压样式统一；主页改走该组件（shuffleFirst 保持随机左/全部右顺序，删主页自绘 pill），专辑/歌手/歌手全部歌曲/地区/歌曲列表/歌单页同走该组件同款（删旧 MusicGlassPill 死代码），歌手收藏圆钮 frameSize 44→38 与胶囊同高对齐。MusicGlassTone 新增 primaryGradient 与主页同值。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.335 (520): 常听艺术家头像厚玻璃环照参考图（只改本地暂不出包，叠加 330-334）。真机只有细粉边，参考图头像外厚深色玻璃圈+高光边。共用组件 MusicHomeArtistAvatar 一处改、主页常听/歌手列表/地区/搜索/收藏同步：总直径不变（side+8，各调用点占位不动），环宽约总直径 12%（主页 82 总直径环约 9.8、内径 74→约 62），环身深紫 #32294E 0.52 透明清玻璃（真 Glass.clear 只做 background 不盖头像），外缘高光描边左上白→右下荧光粉/电光蓝+内缘描边，粉/蓝双辉光。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.336 (521): 领奖台改透明（只改本地暂不出包）。凸形台身改透明清玻璃：主页 MusicHomeV2 与排行榜整页 MusicHome 同步，台身 tint 0.55→0.08、侧面渐变去黑改 c 0.10→白 0.02、台面椭圆白 0.55/c 0.35→白 0.20/c 0.12，极光透过台面侧面，只留霓虹边缘光和高光描边（1号金2号荧光粉3号电光蓝，描边辉光不变）。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.337 (522): 领奖台去霓虹边缘改反光效果（只改本地暂不出包，叠加 336）。用户：霓虹边缘不需要，类似反光的效果。主页 MusicHomeV2 与排行榜整页 MusicHome 同步：台身保持透明清玻璃（tint 0.08），删金/荧光粉/电光蓝霓虹色边与彩色辉光阴影（podiumBlock 的 rank 色 c 移除，rank 只决定台高；名次章颜色保留），改白色反光塑形——侧面斜向反光渐变（白 0.16→0.03→0.09，左上到右下）、反光描边上亮下暗（白 0.85→0.22→0.50，线宽 1.2→1）、阴影改黑色 0.25 托台身；台面椭圆改反光面（白 0.38→0.08）+ 中央柔光斑（白 0.35 blur 3）+ 白描边 0.9。极光仍透过台身。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.338 (523): 音乐主页背景改 cover 放大镜面贴图（只改本地暂不出包，叠加 336+337）。用户：音乐主页背景改成 cover 放大的图片，像是镜子贴上去的效果。随机封面由顶部 58% 雾化海报改放大铺满整屏（轻雾化 blur 14→3、提饱和对比，图看得清不糊成色块），上压镜面光泽层 mirrorSheen：斜向高光带（主带白 0.20+窄副带 0.11，左上到右下）+ 四边边缘反射描边（白 0.38→0.10→0.22）+ 顶部横向亮线 + 底部地面反光，screen 混合只提亮。深蓝紫染色压住融合极光（图层内顶 0.34/中上 0.22/0.65 处 0.42/底 0.62，外层遮罩同步减轻顶 0.08/中 0.18/底 0.38 防双重遮罩压没封面），固定极光光带略收一档（粉紫 0.68→0.52 等）与封面融合不粉洗整页，alpha 整屏 0.97→0.84 不再向下渐隐消失，scale 1.10→1.06 落定盖 blur 边。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.339 (524): 歌手主页改 Apple Music 式（只改本地暂不出包，叠加已推送 338）。用户：顶部单独歌手图片什么颜色，往下滑的背景就是什么颜色。顶部歌手大图占屏高 38%→52%（400–560）独立完整显示，只在最下 34% 渐变融进背景主色、无横带分界；整页背景撤海军蓝遮罩/极光/模糊图层，改歌手图主色延续（AlbumPalette 新增 pageTop/pageMid/pageBottom：色相不变、饱和略提、亮度 0.40→0.27→0.14 自上而下渐深保白字与透明清玻璃卡对比，灰图退中性深灰，次色同色系光晕，顶部轻压暗保状态栏/圆钮）。主色取顶部歌手图（高清优先、退普通图、按歌手 ID 缓存，init 第一帧用缓存不闪海军蓝，换图交叉淡入）；tint 同步改取歌手图不再取最新专辑。iPad 宽屏同背景色。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.340 (525): 常听歌曲小字体照图1（只改本地暂不出包，叠加 339）。用户：所有歌手主页常听歌曲改小字体像图1，我们图2大字体截断。共用组件 ArtistSongMini 一处改、所有歌手主页同步：歌名 15 medium / 歌手 12 / 次数 11（图1字阶），歌名 minimumScaleFactor 0.6、歌手 0.7 自动缩字完整显示不截断（右栏窄卡长歌名靠缩字而非省略号）；行卡压扁——封面 36→34（定高行 ≤32）、播放钮 26→24、间距/内距收紧、粉色细线与次数改同行（原非定高版次数单独一行）、非定高行高 48→44，定高行仍与左最新发行卡平齐。排行榜 4 名后行同类小字体同步（主页 MusicHomeV2 + 整页 MusicHome）：歌名 15 / 歌手 12 自动缩字不截断、次数 12→11、新上榜徽章 11→10。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.341 (526): 地区分类清理+印度改东南亚（只改本地暂不出包，叠加 339+340）。用户：地区分类很乱，华语里包含国外歌手；补充全部弄好、印度改成东南亚。查明乱源：歌名/专辑名中文译名汉字票把拉丁名外国歌手判华语、弱流派词中文/chinese 与华语文件夹盖过歌手身份、单曲流派可改判。改严格判定顺序：手动 > 内置歌手国籍表（约 600 个名字，含外国歌手中文译名/粉丝昵称如李知恩/霉霉/黄老板、英文艺名华语歌手、新加坡/马来华语歌手、东南亚与印度知名歌手归其他）> MusicBrainz 国家（别名查询顺带存的，不额外联网）> 韩/日语言标记（zh/en 只是名字写法不认）> Apple Music 强流派 > 文件强流派过半（弱词中文/chinese/广东只在汉字名时算华语）> 严格文字判定（汉字只认歌手名，拉丁名+中文歌名归其他不塞华语/欧美，拉丁名+拉丁歌名默认欧美）> 文件夹（强信号非华语过半可盖拉丁默认/汉字误判，华语文件夹盖不过拉丁/谚文/假名名）。身份已定者单曲/专辑流派不得改判，只许细化国语/粤语；同票确定性取序。印度分类改东南亚：收马来西亚/新加坡/印尼/菲律宾/缅甸/柬埔寨/老挝等（泰/越仍 T-Pop/V-Pop 单列），新马汉字名歌手留华语，缅/高棉/老挝文字判东南亚，旧 india 代码迁移其他。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.342 (527): 专辑主页改图1 + 取消专属配色 + 播放页回退旧版 + 我的收藏调小（只改本地暂不出包，叠加 339-341）。专辑主页照图1：大标题与张数同行基线（专辑 1,750 张，MusicLGPageTitle 新增 inlineCount 只专辑页用）、排序胶囊四颗等宽撑满高 38（名称图标改 list.bullet，选中粉紫渐变+辉光，再点取消照旧）、2 列大卡透明清玻璃框（新增 MusicAlbumGlassFrame：极淡填充+斜向反光带+高光描边，长列表静态面不逐卡真玻璃，框内边距横 14 纵 12，系列卡同步）、专辑名/歌手/年份居中自动缩字。取消专属配色：全仓无「专属配色」字面功能，封面主色专属染色即电影级背景——删 ⋯ 菜单「电影级背景」开关与「背景效果设置…」入口、MusicCinematic.swift/.metal 整删、DynamicAlbumBackground/BackgroundCrossfade 的 cinematic/flow 参数与 Mesh/光斑/胶片/陀螺仪图层、AlbumDynamicGlow 流动渐变；背景保留静态模糊封面+深蓝紫遮罩/极光（331 放大 cover、338 镜面、339 歌手主色延续不动）。播放页回退以前的样子（查 git 历史 1.23.273 前 M3 版）：顶部小把手、歌名左对齐+爱心+⋯ 回歌名旁、歌手左对齐、时间·音质胶囊·总时长一行、M3 三胶囊（浅色主色浅调/加宽深色主色/浅色，MorphPress/m3Soft/m3Square 按旧值恢复）、底部歌词/模式/输出/队列浅色圆角方块；波浪进度条、M3 音量条、音质胶囊常驻保留现版功能修复，歌词态/宽屏/电台不变。我的收藏调小：主页区入口图标 17→14、名 12→11、数量 11→10，我喜欢的心 40→30、名 13→12、数量 11→10；收藏页三卡图标 24→19、名 15→13、英文/数量 12→11、内距收。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.343 (528): 修 342 编译错误（本地，待出包）。CI 报错 MusicArtistZoom.swift:69 EnvironmentValues 无 musicBackdropScroll、KeyPath 转 WritableKeyPath 失败。根因：该环境键定义在 342 删除的 MusicCinematic.swift（MusicBackdropScrollKey），唯一读者是已删的电影级光斑图层，只剩 ArtistParallaxBackdrop 一行写入残留。修法：删该 .environment 写入行（死代码，不恢复键定义）。全工程复扫 musicBackdropScroll 零残留；已删电影级符号（CinematicAmbient/Blobs/Env/Film/Gyro/HUD/Mode/Prefs/ScrollDepth/MusicCinematicSettingsView）零引用，AlbumPalette 定义在 MusicAlbumZoom 未受影响。未编译（无 Xcode，语法自查）。
- 1.23.344 (529): 性能流畅优化（只改本地暂不出包，叠加已推送 343）。用户：app 不流畅卡卡。查明主因：主页滚动进度量化 0.01（每滚约 1.8pt 发布）且 MusicHomeV2 本体订阅，滚动帧整页 body 重算——flowAlbums 全专辑排序洗牌、topArtists 全曲库扫描算播放数、排行榜 entries 全曲目建字典+日志扫描、recentAlbums 全曲目索引+排序全在滚动帧跑。修：滚动收缩隔离到 MusicHomeShrink 小包装（只改 hero/播放按钮变换，数值不变），主页本体不订阅；四处派生计算走 MusicDerivedCache 按曲库规模+播放数指纹缓存。背景降载：极光 Canvas 15→10fps、0.34 倍+blur10 改 0.25 倍+blur7（等效 blur 不变）、光幕条纹去 blur12（渐变自带柔边）、镜面 cover 背景 blur3→2 且只留 saturation 一道滤镜；Cover Flow 接触影径向渐变代 blur。玻璃：MusicGlassSurface 无辉光不挂 shadow 层。图片：专辑页/地区页雾化背景只用 thumb 512px 不再解 hero 1200px，专辑背景 blur16→12 去 contrast，地区背景 blur55→28 去 saturation。播放页波浪进度 60→30fps。视觉规格不变。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.345 (530): 取消多余音乐返回标签 + 歌手长按选择合并（只改本地暂不出包，叠加 344）。用户：音乐子页面多余「< 音乐」返回胶囊全部取消（顶部已有返回）；歌手页添加长按选择合并、右上角「选择」、放弃右上角三点菜单。改 MusicView 一处：子页面头部删返回胶囊（backButton 死代码整删）与歌单/MV 居中头返回圆钮（留等宽占位保标题居中），歌手页头部右上只留既有「选择/合并（n）/取消」；歌手列表长按歌手弹「选择合并…」进多选并预选这位（lockedContextMenu，避 NavigationLink 长按误触推入），再点选重复歌手（如 4minute/4Minute）右上合并、选显示名，ArtistAlias.merge 手动映射持久化（UserDefaults，歌手页 ⋯ 可取消合并）；歌手列表页（music 通道 tab=1）隐藏导航栏右上 ⋯ 菜单，其他页/通道不变；切子页清合并选择态。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.346 (531): 排行榜时间与类型平排一行（只改本地暂不出包，叠加 344+345）。用户：本周/本月/今年/全部移动和歌曲/艺术家/专辑平排，照参考图。主页 MusicHomeChart 筛选由两行 VStack 改一行 HStack（左类型胶囊、右时段玻璃分段，Spacer 分开）；整页 MusicChartSection 去 ViewThatFits 窄屏两行兜底，同样一行。字号内距压小放得下：类型 13→12、横内距 13/14→10、间距 8→6；时段 13→12、横内距 11/12→8；标签 lineLimit1+minimumScaleFactor0.8 防截断（393 屏宽估算总宽约 332 < 内容宽 361）。选中时段照参考图改粉紫 primaryGradient 辉光胶囊+白字（原白底黑字），选中类型仍白底黑字。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.347 (532): 继续听框内字体改小照参考图（只改本地暂不出包，叠加 344-346）。用户：框框内字体改小。继续听卡歌名 13 semibold/歌手 11/时长 10（原已此字阶，真机显得大且截断），加 minimumScaleFactor 歌名 0.6/歌手 0.7 + allowsTightening，长名自动缩字完整显示不再省略号；播放钮 26→22（MusicHomePlayCircle 加 size 参数，图标按比例、触摸区 32，其他调用点默认 26 不变），文字区更宽。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.348 (533): 背景统一审计+补齐（只改本地暂不出包，叠加 344-347）。用户问除歌手页/专辑页外其他背景是否与主页统一，并补充播放页、单曲 EP 也除外。审计结论：此前只有主页是镜面 cover+极光，其余多为静态深蓝紫光晕（MusicBackdrop）、地区页自有模糊封面、最近添加/系列/歌手全部专辑无自有背景。补齐：新增 MusicUnifiedBackdrop = 主页背景静态版（同一张镜面 cover 放大+固定极光光带，不跑动态 Canvas，长列表不掉帧；MusicHomeBackdrop 加 animated 开关，固定光带/遮罩/镜面层与主页共用同一实现），MusicHomeBackdropShuffle 记 currentCover 各页共用同一张图、进子页不换图。统一范围：音乐通道全部标签（专辑列表/歌手列表/歌曲/歌单/文件夹/MV/主页搜索结果，通道背景合并为一层，主页动态其余静态）、排行榜整页、最近添加专辑、我的收藏及三分类、收藏/最近/缓存/歌单详情（MusicListView）、歌手全部歌曲/全部专辑/全部 MV、地区页（删 MusicRegionBackdrop 死代码）、系列页、搜索页、歌手简介 sheet（glassPage 加 unified 参数）。例外不动：歌手详情（Apple 式主色延续）、专辑详情与单曲 EP（放大 cover）、播放页与播放队列（当前 cover）；电台黄昏/播客极光/有声书/助眠等其他通道不动；刮削/编辑/别名/API 等 sheet 与有声书列表保留静态同色板背景。根背景加载/空库时统一、通道内只垫静态底防双层镜面。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.349 (534): 歌手页顶部人物图片修复（只改本地暂不出包，叠加 344-348）。用户：歌手页不出现歌手人物图片，真机顶部是专辑封面放大。查来源链：顶部 heroCover = photo ?? 最新专辑封面，photo 只查 Deezer 且核对过严——用规整名（去空格标点小写）查询、必须专辑名对上，华语歌手常查不到；且查无结果永久缓存空值，之后永远退封面。修：新增网易云歌手人物图源（名字/别名完全一致且同名唯一才用，picUrl 1080px，带 Referer），优先于 Deezer；Deezer 改用原始写法查询（显示名/主名/全部写法），核对证据放宽为专辑名（清洗后）或热门歌曲名与本地对上；缓存值带时间戳，查无只记 7 天、旧空值立即重查。无图才退封面，手动换照片仍最优先。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.350 (535): 继续听字号对比修复（只改本地暂不出包，叠加已推送 349）。用户：缩小歌手名字、歌名稍微大点，真机卡片粉紫过亮歌手名/时长看不清。歌名 13→14 semibold、歌手 11→10 并由雾紫白提亮为白 0.85、时长白 0.75（自动缩字保留）。根因清玻璃 tint 0.14 挡不住亮粉紫镜面背景透入：只压继续听卡面，深紫 tint 0.30 + 玻璃后垫午夜海军蓝 0.32，全局玻璃/背景不动、极光仍透过。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.351 (536): 主页间距收紧照图（只改本地暂不出包，叠加 350）。用户：收紧间距、和图片一样。分区间距：分区标题上距 18→12（继续听/我的收藏/常听艺术家/最近添加/排行榜/地区统一）、标题到内容 7→5；Cover Flow 到播放按钮 10→8；排行榜标题到筛选 8→6、筛选到领奖台/空态 12→8、领奖台到行卡 10→8、展开按钮/脚注上距 8→6。卡片间距：继续听网格 8→7、我的收藏格距 8→7/大卡与格区间 10→8、常听艺术家/最近添加/地区横滚间距 10→8 且上下内距 4→2；宽屏双栏间距 24→16、收藏横排 12→10、最近添加网格 12/14→10/10。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.352 (537): 常听艺术家头像增大（只改本地暂不出包，叠加 350+351）。用户：太小了、增大一点。主页常听艺术家头像 side 74→84、总直径 82→92（屏宽约 23%），列宽同步 92；厚玻璃环宽为总直径 12% 自动同步、比例保持；名字显式纯白、次数雾紫白→白 0.78，亮背景下对比保。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.353 (538): 地区页间距收紧（只改本地暂不出包，叠加 350-352）。用户：所有地区也收紧间距。照主页紧凑密度：主栈间距 10→8、顶距 6→4、空态上距 40→24；全部页分区标题到内容 5、分区间距 12（标题上距 7+VStack 5），专辑横排间距 10→8；歌手网格行距 16→12、专辑网格行距 18→12；歌曲卡纵内距 4→2。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.354 (539): 专辑页大海报+更多作品+你可能也喜欢（只改本地暂不出包，先对齐远程 353）。用户：专辑页面海报太小，增加更多该歌手作品/和你可能喜欢，背景取该首歌的海报。海报 42% 上限 170→屏宽 64%（393 约 252，上限 264）照参考图；背景本就是该专辑 cover 放大雾化铺满（331），再轻一档 blur 12→10、alpha 抬档、中部遮罩 0.20→0.14 让海报透出。曲目下「XX 的专辑」小卡改「更多 XX 的作品」大卡横滚（封面 84→132 约屏宽 34%、年份副题），新增「你可能也喜欢」横滚（歌手副题）：本地推荐同地区 +3/同流派 +2/年份接近 +1/本机常听加权，排除本专辑与同歌手，取 12 张，走 MusicDerivedCache 按曲库+地区结果指纹缓存不进滚动帧；iPad 两栏同步。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.355 (540): 专辑页 / 歌手页背景动画加回（只改本地暂不出包，叠加 354）。用户问原来专辑 / 歌手页是不是有背景动画、能不能加回来。从 git 历史（66ff782，342 删除前）恢复 MusicCinematic.swift / .metal：封面 / 歌手图主色 Mesh 流动、3 个漂移光斑、Metal 胶片颗粒 + 暗角 + 光扫、陀螺仪与滚动视差；专辑页叠在 354 放大海报之上、深蓝紫遮罩之下，歌手页叠在 339 主色延续背景之上、大图与内容之下。默认开，不恢复专属配色开关 / 设置入口 / HUD / 压力测试，旧偏好忽略。保流畅降帧：流动 / 光斑 15→10fps、胶片 20→12fps（颗粒种子同步 12 次/秒）、陀螺仪 30→15Hz；低电量 / 减弱动态 / 发热 / 非前台自动降级为现有静态背景，页面被盖住暂停并释放陀螺仪。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.356 (541): 排行榜立体领奖台照图（只改本地暂不出包，叠加 354+355）。用户：听歌排行榜改成这样子的立体，台柱白色透明的。主页（MusicHomeChart）与整页（MusicChartSection）同步重做前三：封面在上（主页 1 号 96 / 2·3 号 80，整页 108/90×k，1 号最高、2/3 号错落，弃后仰/皇冠/角标/名次章），歌名（两行定高自动缩字）/歌手/次数在封面下，台柱在最下（主页柱高 74/54/40，整页 92/68/50×k，1 号最高），柱内大数字 1/2/3 深海军蓝压柱面上部，底部一条白色透明基线。台柱白色透明反光玻璃：上圆角下平底（UnevenRoundedRectangle），真清玻璃白 tint + 白渐变上浓下透（0.52→0.20）+ 斜向反光带 + 白色高光描边，极光透过柱身保主题。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.357 (542): 排行榜封面摆圆柱中间内倒感（只改本地暂不出包，叠加 354-356）。用户：专辑图片摆在圆柱中间，有点像内倒的感觉。主页（MusicHomeChart）与整页（MusicChartSection）同步：台柱改白色透明圆柱——椭圆台面（白渐变+双圈高光描边）+ 透明柱身（白玻璃上浓下透叠横向曲面反光，左亮中透右缘压暗，极光透过）；封面居中压进柱身上部（主页压 44/38，整页 50/44×k），底边落在台面中央带接触影，绕底边 rotation3DEffect 内倒 13° 带透视，像立在柱面上；歌名/歌手/次数改深海军蓝落进柱身下部，大数字沉底，1 号最高（主页柱高 168/150/140，整页 188/168/156×k）。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.358 (543): 播放页背景动画加回+背景/封面参考图风格（只改本地暂不出包，先对齐远程 357）。用户：播放页也要背景动画；播放页背景和专辑封面改成参考图风格，只改这两个，其他控件不动。NowPlayingBackdrop 音乐分支叠 CinematicBackdropOverlay 同专辑/歌手页（主色走 BackgroundCrossfade onLook 同步换歌过渡、无封面整层不画，10/12fps 低帧，低电量/减弱动态/发热/非前台自动降级；电台/有声书/播客不叠）。背景改当前 cover 放大雾化铺满（复用 AlbumPosterBackdrop 加 blur 参数，播放页 blur 16，换歌交叉淡入）+ 深蓝紫深压渐变（顶 0.38/中 0.46/底 0.72）+ 封面后粉色光晕（荧光粉 0.30 screen），动画层在海报之上、深压之下，呼吸光晕保留。封面清玻璃边框反光：斜向反光带（screen）+ 高光渐变边（左上白 0.85→右下粉 0.45，1.4）+ 粉色辉光影，展开途中飞行封面同步高光边衔接；歌词态小封面不变。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.359 (544): 进度/音量拖动点+播放按键用封面颜色（只改本地暂不出包，叠加 358）。用户：播放进度条/音量拖动点照以前用封面颜色，暂停/上一曲/下一曲按键也用封面颜色。新增 CoverTint.thumb（主色提亮饱和 0.55-0.85/亮度 0.92，灰封面白色）给波浪进度竖杠与 M3 音量竖杠（M3VolumeBar 新增 tint 参数，辉光同色）；上一曲/下一曲图标改 thumb 主色、播放暂停键底改 CoverTint.button（主色饱和 0.55-0.8/亮度 0.58，白图标对比保，灰封面中性灰）。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.360 (545): 专辑列表长方体+字体统一（只改本地暂不出包，先对齐远程 359）。用户：专辑页专辑用长方体（现在的大小减掉四分之一），字体大小统一。新增 MusicAlbumCuboid：正面封面+顶面（白透明渐变）+右侧面（深紫透明白）厚度透视（厚约宽 8.5%），专辑卡与系列卡同步，横向内距 22 使整体比原玻璃框小约四分之一，删无引用 MusicAlbumGlassFrame。专辑名/歌手/年份与系列标题/摘要字号统一 13（标题 semibold、次要靠透明度分层），自动缩字不截断；网格行距 20→16。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.361 (546): 背景改毛玻璃+放大专辑照预览图（只改本地暂不出包，叠加 360）。用户看磨砂/毛玻璃预览后定版。音乐页统一背景（主页+全部子页）：随机专辑封面放大铺满整屏，改用 AlbumLook 预模糊小图（200px 高斯模糊、内存/磁盘缓存）拉伸重模糊只剩色块 + 新增 MusicFrostedVeil 白雾面纱（白雾上浓下淡+顶底深蓝紫轻压保对比），提饱和 1.15；撤极光光带/光幕条纹/动态 Canvas/镜面光泽，删死代码 MusicHomeAuroraEngine/AuroraRGB.mix/极光蓝 token，animated 动态版与静态版合并为一套静态实现（保流畅：零逐帧 blur/Material 采样，换图仍 1000ms 交叉淡入+预载，曲库空露深蓝紫底+色晕+雾面）。例外页保留各自海报只同步毛玻璃质感：专辑详情/单曲 EP 与播放页 AlbumPosterBackdrop 改预模糊图（删 blur 参数与逐帧 .blur/缩放动画）、深蓝紫遮罩减轻+雾面（电影级背景动画保留，电台/有声书/播客不叠不变）；歌手详情歌手图预模糊垫底+主色延续渐变改半透（0.82/0.88/0.94）+雾面，顶部大图同色衔接不变；DynamicAlbumBackground navy 模式 mask 改整屏毛玻璃（0.96→0.90）+遮罩光晕减轻（非 navy 有声书/播客不动）；垫底/sheet 静态背景同步雾面。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.362 (547): 专辑卡玻璃叠层照参考图（只改本地暂不出包，叠加 360+361）。用户：底部长方形玻璃、中间放一张专辑、上面盖一层比专辑海报长一点的玻璃，都是透明玻璃。新增 MusicAlbumGlassStack 取代 360 MusicAlbumCuboid（已删）：底部横长方形透明玻璃（宽高比约 1.19、真 Glass.clear 深紫 tint+左上斜反光+右下粉晕）近满列宽（横向内距 22→4），中间封面约底宽 74% 略偏左，上面盖透明玻璃框（每边比海报长约 2.2% 底宽，透明面+高光渐变边+内圈细边+左上反光带；不用 glassEffect 盖封面防折射模糊）。专辑卡与系列卡同步，字体统一 13 保持，zoom/多选勾/长按菜单/系列计数牌保留。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.363 (548): 迷你播放器展开/收起闪烁残影修复（只改本地暂不出包，叠加 360-362）。用户发视频：展开收起闪烁/重叠残影、展开时底层页面透出、收起跳变。根因四处：迷你条只藏内容不藏玻璃底+进度线（opacity 在 background 之前）残影重叠；覆盖层框外无遮罩、底层绿页整片透出；内容 0.3 就淡入、框未长满标题被框边切掉（视频「I'm go」截断）；圆角 p>=0.999 时 48→0 跳变、收起 presented 翻转迷你条内容突然出现。修：迷你条整条（含玻璃底/进度线）随展开进度头 12% 淡出、收起尾 12% 淡回，与覆盖层背景同段交叉淡入淡出（删幽灵歌名 ghostBar，真迷你条自己淡）；覆盖层 mask 外加黑遮罩 0.45 随进度压暗底层页面；内容淡入推迟到 0.5→0.95；圆角 0.85 前长到 44、之后连续收到 0。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.364 (549): 歌词切换框框残影修复（只改本地暂不出包，叠加 360-363）。用户发视频：点海报出歌词、点小海报回大海报时有一个框框。逐帧确认：回大海报途中大封面位置先出现一圈比封面大的圆角框线，封面长大后框才贴合。根因：358 玻璃边框 overlay 用 if !lyr 条件插入/移除，插入的视图一出现就是最终大尺寸，不跟封面一起从小长大。修：边框常驻、只用 opacity 随歌词态淡入淡出，尺寸与封面同一弹簧一起长缩；边框圆角同步歌词态 8 / 大封面 16。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.365 (550): 修 359 编译错误（只改本地暂不出包，叠加 360-364）。359 CI 三处错误：MusicExpand:489 type-check 超时、MusicHome:508 / MusicHomeV2:1884 UnevenRoundedRectangle 参数顺序。修：NowPlayingBackdrop body 拆图层（radioLayers/coverLayers/bookVeil/musicLayers/posterLayer/musicShade/pinkGlow/bottomShade 独立 @ViewBuilder/计算属性，渐变 stops 显式 [Gradient.Stop]、颜色显式 Color，数值与层序不变）；排行榜白色透明圆柱柱身 UnevenRoundedRectangle 改正确参数顺序 topLeading/bottomLeading/bottomTrailing/topTrailing（主页 MusicHomeV2 与整页 MusicHome 同步，圆角值不变：上 2、下 16）。全工程其余 UnevenRoundedRectangle（CPPlayer/Yue 仅 topLeading+topTrailing 跳过默认参数）顺序合法未动。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.366 (551): 歌词态小专辑头照图2（只改本地暂不出包，叠加 360-365）。用户：图1小专辑页面往上提到图2位置，只显示歌名+小字歌手名，右上角心号+三点菜单与歌名/歌手平行。修：新增 LyricsMiniArt.musicTop=6（原 top 24，有声书文稿态仍用 top 不动），歌词态占位行/小封面测量 overlay/飞行封面落点/morphCover 兜底位置同步上提；副题去专辑名只留歌手（空歌手不显示副行），歌名/歌手自动缩字；右侧加 FavoriteButton 心号收藏（走 FavoriteManager.toggleTrack）+ LockedMenu 三点菜单（同播放页 TrackMenu），与标题块垂直居中平行；回大海报点按只挂小封面+歌名区，点心号/菜单不误触发。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.367 (552): 有声书液态玻璃2.0改版照预览图（只改本地暂不出包，叠加 360-366）。背景只用继续收听海报提取颜色整屏渐变（主色压灰压暗+同色光晕，不是海报图，换书 0.45 秒交叉淡入）；继续收听大卡/今日统计/最近导入卡/搜索框/文件夹提示改透明清玻璃 musicGlass，筛选胶囊 musicGlassCapsule（选中封面色 tint+辉光），搜索/导入/播放圆钮真 Glass.clear（导入/播放封面色 tint）；书籍封面盖大一点玻璃（新增 AudiobookCoverGlass：玻璃 background+高光边 overlay 不盖封面，长网格静态面保帧率，大卡/最近导入真玻璃；专辑页 362 玻璃叠层同款保持）；字体统一（分区 20、次要信息全 13 自动缩字），间距收紧（主页 26→16、网格行距 18→14）。顶部/底部菜单不动。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.368 (553): 继续收听换书不更新修复（只改本地暂不出包，叠加 360-367）。用户：换什么书继续收听就变成什么书，换了书回首页还是之前的。根因：「最近收听」时间只靠播放中每 5 秒定时保存（saveResume 还要求不在加载、elapsed>0），换书后听不到 5 秒或加载中就暂停/切去听歌，新书没记录，heroBook 回退到上一本；且 play() 换队列前不存旧书位置。修：MusicResume 新增 touch（开始放就记最近收听时间+最近一集，不动已存位置，已听完章节重听清零位置，播客走同一路由），MusicPlayer.load（spoken 非 reload）与 loadPodcast 调用；play/jump/previous 切换前先 saveResume 存旧章（next 原已有）。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.369 (554): 有声书播放页液态玻璃2.0（只改本地暂不出包，叠加 360-368）。用户定版预览：海报盖每边多 8 玻璃框、背景封面颜色、按钮清玻璃、红点下细线、进度音量条不变。海报走 AudiobookCoverGlass(corner 6/inset 8/live 真 Glass.clear 在封面之下+高光边，不折射封面，共享封面几何/点按切文稿保留）；背景 NowPlayingBackdrop 书模式改只用封面提取颜色整屏渐变（AudiobookTint.accent 主色压灰压暗上亮下深+同色光晕+底部轻压，不是海报图，取色缓存优先后台算、换书 0.45 秒交叉过渡，音乐/电台背景不动）；顶栏收起/投放/收藏/三点、上一章/下一章、快退15/快进30改透明清玻璃圆钮，播放键清玻璃封面色 tint+辉光（tint 随当前封面更新并同步首页），语速/定时/书签/目录/文字稿改清玻璃胶囊（字号收小防溢出），文字稿生成胶囊与内嵌按钮同步清玻璃。当前章节红点+1pt 细线原样不加粗，进度 Slider 与音量条原样不变。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.370 (555): 全书进度红点/百分比不动修复（只改本地暂不出包，叠加 360-369）。用户：专辑旁红点和百分比应该随整本进度动、不可拖，现在不会变。根因三处：红点位置只按章节序号 idx/(total-1) 算（第 1 章整章钉顶端、换章才跳）；百分比读 BookStats.listened 的已保存位置（播放中每 5 秒 quiet 静默保存不通知界面，播放页也不观察 MusicClock，body 不重算）；百分比取整（482 章/45 小时每章约 0.24%，听几章仍显示 0%）。修：新增 BookStats.live 按「前面章节总时长+本章已放」/全书总时长实时算（没时长章节用已知平均估、当前章用播放器实时时长，总时长稳定不跳），红点/百分比/剩约包进 MusicClockView 只重绘这一小块（0.25 秒一跳，不整页刷新、不破长按菜单规则），拖本章进度条时跟 scrub 预览；百分比带小数（<1% 两位如 0.24%、其余一位）。红点+1pt 细线样式不变、不可拖，进度/音量条不变。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.371 (556): 点封面变小图+文字稿修复（只改本地暂不出包，叠加 360-370）。用户：点击封面不会变小图，要点击文字稿才变。根因：1.23.267 起点封面切文稿态加了 canText 门槛（已有/正在生成文字稿或播客简介才切），没生成过文字稿的章节点了不动；底部「文字稿」按钮无门槛所以能切。修：点封面同底部按钮无条件 flip(true)（有当前章节即可），没文字稿时面板显示「这一章还没有文字稿/生成文字稿」；封面玻璃框加 contentShape 整框可点；点小封面/书名回大图原有。删死代码 hasText 与 canText 传参。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.372 (557): 电台三页照设计图换视觉，功能不变（只改本地暂不出包，叠加 360-371）。主页（收音机图）：暖棕+琥珀辉光静态背景 RadioVintageBackground（扬声器同心弧，推入页仍蓝湖），问候语「晚上好，正在收听好声音」+⋯菜单，正在播放大卡（方封面/台名/直播中/LIVE/大圆播放键/FM刻度盘 RadioDialScale/收藏·上一台·下一台·分享·音量），分类胶囊（全部+RadioCategory 筛格子，选中奶油白），我的电台 2 列宽卡（图上 LIVE/播放圆钮，台名/频率·分类/标签，手机露 5 台+更多格，宽屏 3 列全露），添加胶囊+收藏圆暖棕玻璃。播放页（奶油图）：RadioCreamBackground 奶油暖光静态底+深棕字，顶栏返回/正在收听/AirPlay/⋯菜单（睡眠定时/收藏/分享），玻璃泡大封面+FM胶囊（电平+频率），台名+FM芯片/正在播放·分类·格式/当前歌名/已收听，FM频率刻度卡（针上气泡），上一台/播放/下一台大玻璃圆钮，音量胶囊，收藏/分享分栏胶囊；iPad 两栏同步。添加电台页（暖棕图）：背景换 RadioVintageBackground，大玻璃卡+玻璃气泡/链接/名称/分类/颜色行暖棕玻璃，试听胶囊，保存键琥珀渐变深字（RadioGradientButton 同步失败/重复页），批量粘贴/文件导入不变。频率 RadioFreq 从台名读 FM 数（读不出刻度针停 98 不冒充）。删死代码：RadioBubbleCover/RadioGlassHeart/radioBubbleButton/RadioLiveWallpaper 及漂移流光涟漪/RadioWallpaper/RadioMoreTile。顶部通道胶囊/底部标签栏不动。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.373 (558): 电台恢复原设计只加玻璃特效（只改本地暂不出包，叠加 360-372）。用户：还是用我们的，但是用前面的玻璃特效。372 收音机/奶油设计整套撤销，电台主页/播放/添加恢复 372 前原样子（黄昏蓝紫湖背景、NOW PLAYING 玻璃卡、4 列格、动态壁纸播放页、导入页原布局，功能不变）；只在 RadioGlassSurface 加前面音乐页同款透明清玻璃特效：真 Glass.clear 在内容之下、斜向反光带 screen 裁形、高光渐变边+内圈细边、胶囊/圆钮 interactive 按压形变，导入气泡底走真清玻璃；长列表 lite 静态面同反光高光保帧率。顶部/底部菜单不动。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.374 (559): 恢复 372 电台收音机设计 + 更多电台照新图（只改本地暂不出包，叠加 360-373）。用户澄清：372 设计恢复，只有添加结果页用原来的样子+透明清玻璃。主页：暖棕琥珀 RadioVintageBackground（扬声器同心弧，通道整屏铺，推入页仍蓝湖）、问候语（按时段）+正在收听好声音、正在播放大卡（方封面/台名/直播中 LIVE/琥珀大圆播放键/FM 刻度盘 RadioDialScale/收藏·上一台·下一台·分享·音量滑杆）、分类胶囊（全部+RadioCategory 筛我的电台，选中奶油白）、我的电台 2 列宽卡（图上 LIVE/播放圆钮，台名/频率·分类/格式标签，手机露 5 台+更多格，宽屏 3 列全露）、添加胶囊+收藏圆暖棕玻璃。播放页：RadioCreamBackground 奶油暖光+深棕字，顶栏返回/正在收听/AirPlay/⋯菜单（睡眠定时/收藏/分享），玻璃泡大封面+FM 胶囊（电平+频率），台名+FM 芯片/正在播放·分类·格式/当前歌名/已收听，FM 刻度卡（针上气泡），上一台/播放/下一台大玻璃圆钮，音量胶囊，收藏/分享分栏胶囊；iPad 两栏（右栏快速切台保留）。添加页：暖棕背景+大玻璃卡/气泡/链接·名称·分类·颜色行暖棕玻璃，试听胶囊，保存键琥珀渐变深字，批量粘贴/文件导入不变；结果页（添加成功 toast/失败/重复）恢复原布局样式（蓝湖+原渐变按钮，不用琥珀），只保留 373 RadioGlassSurface 透明清玻璃反光高光。更多电台照新图：蓝湖底，标题+副题「精选全球好声音 · 实时收听」，搜索胶囊（搜索电台、节目或主播）+波形圆钮开播放器，分类胶囊（选中奶油白），玻璃行卡（封面/台名+LIVE/分类·频率/正在播放或分组，右玻璃播放圆钮+⋯菜单，长按菜单保留）；右上圆钮切换列表/网格（网格=原玻璃格），选择 AppStorage 持久化；整理页原样。频率 RadioFreq 从台名读 FM 数（读不出刻度针停 98 不冒充，行卡/大卡显格式）。删死代码：RadioWallpaper/动态壁纸漂移流光涟漪/RadioBubbleCover/RadioGlassHeart/radioBubbleButton/RadioMoreTile/旧播放控制卡与波浪。功能不变，顶部通道胶囊/底部标签栏不动。未编译（无 Xcode，语法自查），暂不出包。 电台收藏页照新图（同批 374 补记）：暖棕收音机背景 RadioVintageBackground，心形图标+「电台收藏」+共 N 个电台，右上管理胶囊进整理电台，搜索胶囊（搜索收藏的电台、主持人…，认台名/分组/分类/地址）+分类胶囊（只列收藏里有台的分类，全部带心形、选中琥珀渐变辉光，取消收藏删空分类自动回全部），2 列玻璃大卡（封面约卡宽 63%/台名两行定高自动缩字/分类·频率或格式副题/红心取消收藏+toast/玻璃播放圆钮，正在放显 LIVE+琥珀描边+暂停/加载态，宽屏 3 列）；点封面台名播放暂停、长按菜单照旧，空收藏/无匹配暖棕玻璃空态。不加参考图底部菜单栏，原底部标签栏/顶部通道不动，不冒充 iCloud 同步与收藏人数。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.375 (560): 电台主页只显示一排电台 + 底部添加/爱心（只改本地暂不出包，叠加 360-374）。用户照图：主页显示一排电台，下面加图中底部添加电台胶囊和爱心收藏键。我的电台由 2 列宽卡多行（手机 5 台+更多格）改一排小格：手机 4 格（3 台+更多格保入口，宽屏 6 格 5 台+更多格），暖棕玻璃格（台标/台名两行定高自动缩字/格式，正在放琥珀描边+电平，点播放暂停、长按菜单/重命名原样，分类胶囊筛选照旧只露一排）；更多格同高进更多电台页。一排下面添加电台胶囊+爱心收藏圆（高 44→48 照图比例，爱心改奶油白，添加进导入页、爱心进电台收藏页原样）。删死代码 RadioWideCard/RadioMoreCard。功能不变，顶部通道胶囊/底部标签栏不动。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.376 (561): 播客添加页照参考图改版（只改本地暂不出包，叠加 360-375）。奶油白杂志风落地页合并原选择方式+输入链接：ADD PODCAST+衬线大标题添加播客（字号按手机屏宽收小）、RSS/Apple Podcasts 玻璃输入卡（粘贴/识别添加黑胶囊、识别类型徽章、已在书架提示）、支持说明+手动添加进帮助、搜索播客胶囊（搜书架+Apple 目录原搜索页）、导入 OPML/导入记录玻璃卡、热门播客推荐 2 列卡（Apple 官方播客榜单真实数据，封面盖透明清玻璃高光边+反光带、订阅走原链接识别流程、已订阅按节目名认并打开节目，榜单拿不到退真实分类搜索入口+重试，不写假节目）。后续识别中/结果/导入预览（分类/备注/收藏选项）/成功/重复/失败三页同步奶油风+清玻璃，功能不变；帮助 sheet 奶油版。删死代码 PodOptionCard/PodGlowIcon/PodSupportedLinks/PodStepDots。顶部/底部原菜单不动，不加参考图底部菜单。未编译（无 Xcode，语法自查），暂不出包。
- 1.23.377 (562): 播客主页照参考图改版（只改本地暂不出包，叠加 376）。奶油白杂志风：我的播客衬线标题+N 个订阅·日期、搜索/⋯清玻璃圆钮（菜单奶油版，订阅源/导入记录/OPML 导入导出/刷新全部不变）、继续听大卡（封面盖玻璃、播客·节目胶囊、衬线单集名、真实进度条/剩余/位置时长、大玻璃播放键，全部展开最近收听列表）、最近更新横滑小卡（封面盖玻璃+播放圆钮、单集名/节目/时间·时长小字自动缩字、长按菜单）、我的书架+管理（进订阅源）、分类胶囊筛选（全部黑胶囊/收藏/最近更新/书架真实分类，原分类分组改胶囊筛选）、订阅播客 3 列网格（封面盖玻璃、N 期·更新频率、添加播客虚线格）。删拾音大卡/添加按钮/极光背景死代码。顶部通道/底部标签栏不动。未编译，暂不出包。
- 1.23.378 (563): 播客节目页照参考图改版（只改本地暂不出包，叠加 377）。奶油白杂志风：返回/搜索清玻璃圆钮、大封面盖清玻璃+集数胶囊、衬线节目名、播客·分类·主理人、更新频率绿点、简介更多进介绍、播放全部黑胶囊+继续收听玻璃卡（真实续播集/进度/剩余）、收藏/分享/更多圆钮带字、节目·介绍·相似推荐小标签、全部单集+排序胶囊、单集行（小封面盖玻璃、标题/简介/时间·时长小字、玻璃播放圆钮、已听绿胶囊/剩余橙字、长按标记已听/下一个/拷贝地址不变）、关于/介绍/相似推荐奶油版、更多与编辑 sheet 奶油版（分类/备注/收藏选项不变）。下拉刷新/iPad 两栏保留。未编译，暂不出包。
- 1.23.379 (564): 播客播放页照参考图改版（只改本地暂不出包，叠加 378）。奶油白杂志风：收起/分享/播放列表清玻璃圆钮、大封面盖清玻璃高光边+反光带、衬线单集名+收藏节目圆钮、节目·期数·主理人小字、细进度条（拖动/时间不变，只这一块观察时钟）、-15/大玻璃播放键/+15 清玻璃圆钮、倍速·定时·关闭·播放列表清玻璃胶囊、节目简介玻璃卡（ABOUT+真实分类/主理人标签+展开更多）、播放列表 sheet 奶油版。功能不变，音乐播放页/波浪进度/音量条没动，iPad 两栏保留。字号全按 iPhone 屏宽收小（正文 13/次要 11-12 自动缩字），不照预览图放大。未编译，暂不出包。
- 1.23.380 (565): 全盘细节审计优化（只改本地暂不出包，叠加 379）。播客子页（搜索/来源/OPML/历史）统一奶油风：PodTheme 改奶油别名、子页/sheet 背景换奶油底、浅色模式、主按钮黑胶囊、搜索框/OPML 区去深色填充改清玻璃、分区标题 22→18 衬线、行题 17→14 自动缩字、封面 64/78→52/56、来源行对齐、OPML 编辑器 180→140；播客播放页封面 86%→68% 屏宽、封面反光减弱。删死代码：PodcastAuroraBackground、podSheet/podGlassCircle/PodSheetBackground、RadioAmbient/RadioCapsuleButton、MusicRadio sortByName/move/streamType/palette/dark/uiColor/split、RadioPastel gradient/ink/inkShadow/badgeFill/lightTile、Jing setupRemoteCommands/updateNowPlayingUnused/jingTimerOptions、AudiobookTheme bg/card。流畅：AlbumPosterBackdrop cover 变化换图（原永不更新）、GlassPane 行玻璃去 Material 改静态深紫面、电台 sheet 去 Material、Jing 无声音时场景动画暂停、Jing 拖音量松手才写盘、有声书目录分卷数只算一次、PodText/MusicLG.count formatter 静态缓存。音乐密集行（行卡/地区/搜索）统一自动缩字 0.75 不截断；电台分类胶囊字号 17→14 紧凑；奶油播放页次要字对比提高。未做（需真机/用户确认）：曲库版本号缓存地基、长列表真玻璃改静态面、背景层合并、比例封顶改百分比、播客主页整屏奶油、cream 双分支清理。未编译，暂不出包。

- 1.23.381 (566): 修 380 编译错误，恢复 RadioPastel.lightTile（台标图仍在用）。

- 1.23.382 (567): 音乐播放页按定版图改版（只改本地暂不出包，叠加 381）。布局比例功能不变，全部液态玻璃 2.0 透明清玻璃：封面盖略大一圈（每边 +8）真 Glass.clear 玻璃框在封面之下 + 高光边（飞行封面同步，歌词态只淡透明度不露框）；播放/暂停/上一曲/下一曲清玻璃，玻璃 tint 跟海报封面色变 + 同色辉光，白图标，按下形变保留；心号/三点清玻璃圆钮，音质胶囊清玻璃带封面色，底部四键清玻璃方块（开着的染封面色），把手清玻璃小胶囊。背景放大海报铺满 + 中度模糊（主层 blur 15 轮廓还在，不要重度毛玻璃色块）+ 晕开层（放大 1.5 倍 blur 36 向四周晕染）+ 边缘渐隐进深底 + 上轻下重深压托白字，换歌交叉淡入；撤电影级动画层/白雾面纱/粉光晕/呼吸光（背景 6 层收到 3 层），封面辉光改跟海报色，歌手字提亮保对比。进度波浪条/音量 M3 条原样，拖动点封面色保留。删死代码 CoverTint.m3Soft。未编译，暂不出包。

- 1.23.383 (568): 音乐所有界面取消极光色彩（只改本地暂不出包，叠加 382）。色板 token 中性化：深紫→中性深海军蓝、暮光紫降饱和暗梅（只做随机渐变尾色）、蓝紫/电光蓝降饱和、雾紫白→雾灰白、玻璃 tint 改中性海军蓝（MusicHomePalette + MusicGlassTone 同步）；背景无封面垫底色晕、歌手列表/sheet 静态背景五色光晕、专辑页粉蓝光晕、统一背景固定光晕全改 faint 白光，背景仍走封面毛玻璃/封面色/深海军蓝底。删电影级背景动画：专辑/歌手页撤 CinematicBackdropOverlay（Mesh 流动+漂移光斑+胶片），删 MusicCinematic.swift/.metal、MusicAudioEnergy.swift、MusicEnergyGlow 呼吸光晕（推送时远程需 delete_file 删这三个文件）。玻璃高光边粉→蓝改纯白渐变，选中态胶囊/圆钮/行卡/相框默认粉 tint+粉辉光改白玻璃（选中字改黑保对比），顶部通道选中滑块、排行榜时段、专辑排序选中改白胶囊黑字；头像厚玻璃环、Cover Flow 玻璃框、专辑海报/相似卡粉蓝描边辉光改白边+黑影；地区卡身份渐变降饱和成海军蓝灰阶；波浪进度/音量已播渐变白→粉改白→封面色；歌手名/搜索图标/索引字母/文件夹首卡等粉色点缀改白。粉只保留：随机播放粉紫渐变、正在播放指示、心号收藏、我的收藏图标、新建歌单/系列播放主操作、迷你条进度线。播客奶油/电台复古（含播放页电台层）/有声书封面色/助眠不动；顶部底部菜单结构不动。删死代码 softPink×2、secondaryGlassTint、MusicGlassTone.mist/bluePurple/electricBlue。未编译，暂不出包。
- 1.23.383 补充：所有专辑页专辑名与海报距离减半——倒影区 side×0.16→0.08、倒影上距 6→3、标题上距 4→2，heroH 同步；宽屏两栏标题上距 18→9。

- 1.23.384 (569): 主页继续听字号——歌名 14→15（自动缩字 0.6 不截断防撑破）、歌曲时间 10→8.5（正在放已播/总长与未放总长同步），歌手 10、卡高 54 与比例不变。只改本地暂不出包，叠加 383。

- 1.23.385 (570): 主页文字和数字的浅紫改浅灰——次要色 token mistPurpleWhite 改名 mistGrayWhite 并改真中性灰 (0.70,0.70,0.70)，覆盖主页歌手名/次数/首数/收藏数量/排行副题与次数/Cover Flow 歌手/空状态次要字；歌名保持白色，粉色重点交互与玻璃/背景不动。只改本地暂不出包，叠加 384。

- 1.23.386 (571): 主页背景减轻模糊加晕开——背景图改用原封面（不再 AlbumLook 200px 预模糊小图拉伸成重模糊色块），图层两档：底层放大 1.45 强模糊 32 做晕开、主层放大 1.12 轻模糊 12 能看到大概封面轮廓，边缘径向渐隐进深底，饱和 1.15→1.08；白雾面纱收一档（0.14/0.06/0.02→0.08/0.04/0.01），中段补淡淡深压保白字与浅灰次要字对比。统一背景主页子页一致，极光色彩不加回。只改本地暂不出包，叠加 385。

- 1.23.387 (572): 我的收藏专辑页按参考图比例改——一行固定两个（两列 flexible，边距 16×2 + 列距 12，393 屏宽列宽约 174.5 不超屏）；玻璃叠层比例参数化（默认专辑网格原比例不变），收藏页传长方形玻璃 1.37:1、封面 1:1 宽 = 玻璃 66%、盖的玻璃 1.08:1 宽 = 玻璃 70%（每边比封面多约 3%）、居中不偏左；背景用主页 386 那一套（放大封面轻模糊 12 + 晕开层强模糊 32 + 白雾面纱），新增 MusicCoverBackdrop 指定封面版，封面取收藏专辑首张，无收藏中性深底；字体统一 13 自动缩字，次要文字数字浅灰 (0.70)。功能不变，液态玻璃 2.0，极光色彩不加回。只改本地暂不出包，叠加 386。
- 1.23.388 (573): 修收藏专辑封面超出上层玻璃——387 盖玻璃 1.08:1 宽=底玻璃70% 时高只有底宽64.8%，小于封面66% 正方形，上下各超出约1%底宽。改盖玻璃为 1:1 正方形、宽仍=底玻璃70%，封面仍66%正方形，每边留2%底宽（约封面宽3%），封面完全在盖玻璃内；长方形底玻璃1.37:1、一行两个不超屏不变。只改本地暂不出包，叠加387。
- 1.23.389 (574): 收藏专辑上层玻璃两边长出一点——盖玻璃宽由底玻璃70%加宽到74%、宽高比1.042（高=底宽71%），封面仍1:1宽=底玻璃66%，左右每边留4%底宽、上下留2.5%，封面完全在盖玻璃内；长方形底玻璃1.37:1（高=底宽73%），盖玻璃距底上下边各约1%底宽不超出，一行两个不超屏。只改本地暂不出包，叠加388。
- 1.23.390 (575): 歌手页修复+收藏背景统一播放页标准。歌手列表页右上三点菜单恢复（345 曾取消，菜单内容不变，页内「选择」合并保留）；「歌手」标题上提与「选择」同一行平行，数量同行浅灰；歌手按国家/地区分类分组（既有严格判定华语/K-Pop/J-Pop/T-Pop/V-Pop/欧美/拉丁/东南亚/动漫歌曲/其他，手动优先、多数票、判定不了归其他，空组不显示），收藏歌手页同步分组；歌手页与收藏歌手页背景用播放页 382 标准（放大图主层 blur15 中度模糊+晕开层 blur36+边缘渐隐+上轻下重深压），图换歌手的（列表页曲目最多歌手、收藏页首位收藏歌手，人物照优先封面兜底）；收藏专辑背景由主页档改播放页档，图仍收藏专辑首张封面。文字数字浅灰，极光不加回，功能不变。只改本地暂不出包，叠加389。
- 1.23.391 (576): 排行榜领奖台改版（主页+更多页同步）——柱子缩短三分之一（主页 168/150/140→112/100/93，整页 188/168/156→125/112/104）；液态玻璃 2.0 透明光滑（Glass.clear 白 tint 极淡+斜向柔光），无任何线段（撤柱身描边、椭圆台面及描边、底部基线、封面描边、内倒透视）；专辑封面大小不变（主页 96/80、整页 108/90）移到柱子中央；1/2/3 名顶部恢复皇冠+名次数字；歌名/歌手/次数移柱下，歌名白、歌手/次数/数字浅灰。MusicHomeGlass 新增 rim 开关（默认开，领奖台关）。功能不变，极光不加回。只改本地暂不出包，叠加390。
- 1.23.392 (577): 最近添加专辑页改版——这页和收藏页不一样，不用长方形玻璃底；正方形封面盖略大一点透明玻璃框（玻璃框占满列宽、封面每边内收列宽 6%，玻璃在封面之下真 Glass.clear 不折射糊图，液态玻璃 2.0 透明光滑），一行三个不超屏（宽屏沿用 MusicLayout 列数）；背景用播放页那一套（放大封面中度模糊 blur15 + 晕开 blur36 + 深压），背景图用最近添加专辑首张封面，无封面中性深底；右上三点菜单恢复（排序：最近添加/名称/歌手/年份，沿用 RecentAlbumSort）；专辑名白完整自动缩字不截断，歌手浅灰 (0.70)。功能不变，极光不加回。只改本地暂不出包，叠加391。
- 1.23.393 (578): 电台照定版图改版——背景暖棕收音机分早/中/晚三档色调（早上晨光暖棕偏玫瑰、中午明亮金棕、晚上定版图深棕琥珀辉光，RadioDaypart，主页/查看全部/收藏/添加页一致），问候语分早上好/中午好/下午好/晚上好/夜深了，副题「正在收听好声音 · 为你精选 · 实时广播」；热门电台一行两个宽卡（宽屏三个，最多三排，分类胶囊筛选照旧，上图 LIVE 红点+播放玻璃圆、下台名/FM·分类/标签胶囊，正在放琥珀描边，长按菜单照旧），主页「整理」取消、改「查看全部」；查看全部页改掉现在的：背景换暖棕早中晚、标题「全部电台 · 共 N 台」、去掉页内网格切换标识，返回键平行右边加搜索标识（点开搜索我们的电台、自动聚焦、收起清词）和三点菜单（选择=单选/多选删除，竖排/网格切换带勾选，持久化照旧），选择模式竖排与网格都能选、底部删除条照旧；整理页同步暖棕背景。功能其他不变，液态玻璃 2.0，顶部/底部菜单不动，结果页原样+玻璃不变，删旧一排小格/更多格死代码。只改本地暂不出包，叠加392。
- 1.23.394 (579): 电台播放界面复刻定版图——改掉现在的奶油播放页，照图比例形状字体：顶栏返回清玻璃圆 / 红点「正在收听」+「LIVE · FM 直播」/ AirPlay / 三点菜单（睡眠定时/收藏/分享照旧，不加问候语、不加图中底部菜单）；厚透明清玻璃泡大封面（约 68% 屏宽，玻璃在封面之下真 Glass.clear 不折射，深色 FM 胶囊压泡底显电平+「FM x MHz」，读不出频率显格式）+ 页码点；台名 27 粗体 + FM 描边芯片 / 正在播放·分类 / 当前歌名或已收听时长（真实数据不写假主持人）；FM 频率刻度卡照图（FM 频率/MHz 头、刻度字 87.5/92.0/96.5/101.0/104.5/108.0、深色针+白玻璃气泡、底部细轨琥珀填充）；上一台/播放/下一台清玻璃圆钮 72/104/72（|◀ ▶| 图标）；音量胶囊；收藏/分享一整条分栏玻璃胶囊带小字。背景奶油暖光分早/中/晚（RadioDaypart.playerStops/playerWarmth，早上晨光偏玫瑰、中午明亮金奶油、晚上蜜桃奶油渐深+下半暖棕收音机氛围，与 393 主页一致）。功能不变，液态玻璃 2.0，顶部/底部菜单不动，iPad 两栏同步。只改本地暂不出包，叠加393。

- 1.23.395 (580): 电台台标自动获取——没台标的台后台逐个补（进电台页 / 添加 / 导入 / 订阅刷新 / 改名后自动触发，不卡 UI，一次最多 80 台）；已有 tvg-logo 的不动，订阅刷新没带台标时保留已有（含自动获取的）。来源：先按流地址、再按台名匹配 radio-browser 公开电台目录的 favicon（含中国大陆电台），目录图标没有或打不开时用匹配到的官网图标（apple-touch-icon / favicon）兜底；匹配严格防错台（台名核心一致或包含、频率不冲突、中文台名只认 CN/TW/HK/MO/SG/MY、最佳候选分不清宁可不给），图标验活（能下载、是图片、≥16px，SVG 跳过），带令牌的流地址不外发。结果缓存持久化（Radio/logo-cache.json）：找到的写回台数据，查无记 14 天不反复查，网络失败不记下次再试。覆盖如实说明：目录收录且带图标、或有官网图标的台能补上（含不少中国大陆台）；目录没收录又没官网图标的台查不到，保留生成渐变台标。只改本地暂不出包，叠加394。

- 1.23.396 (581): 播客专辑页照定版图改版 + 简介「更多」没反应修复（只改本地暂不出包，叠加395；396电台收藏曾中断，核对版本仍395/580无半成品，本版顺延396）。背景改封面颜色整屏渐变（AlbumLook取色压暗上亮下深+同色光晕，不是海报图，缓存优先后台算、换节目0.45秒过渡，无封面中性深棕底）；全部液态玻璃2.0透明清玻璃（新增PodDetailTheme/PodDetailGlassBG，玻璃在内容之下真Glass.clear、长列表单集行静态面保帧率）：封面盖略大玻璃框+集数胶囊、返回/搜索、播放全部（黑胶囊改清玻璃白字）、继续收听、收藏/分享/更多、排序、单集行改玻璃卡；文字白/浅灰，标签/分类胶囊/进度条/相似推荐行共享组件加dark档只给本页，播客其他页奶油风不动，更多弹窗同步深色液态玻璃（封面色底+清玻璃、白字、橙开关、红取消订阅，照定版图），编辑sheet保留奶油版。简介「更多」原切介绍标签在折叠下方看不见像没反应，改原地展开/收起（动画、收起⌃），短简介三行内放得下不显示「更多」。布局功能不变。未编译，暂不出包。

- 1.23.397 (582): 音乐专辑页更多按钮弹窗按播客396标准改（只改本地暂不出包，叠加396）。工具栏三点原系统菜单改 sheet 弹窗：背景专辑封面提取颜色压暗渐变（复用 PodDetailBackdrop，取色缓存优先后台算，不是海报图，无封面中性深棕底）+ 液态玻璃2.0透明清玻璃（PodDetailGlassBG 真 Glass.clear 在内容之下），白字、次要浅灰、删除红字，专辑名+歌手·首数标题。功能与原 MusicAlbumMenu 一致：播放/随机、加入歌单（展开新建+已有歌单）、全部缓存、编辑专辑标签、修改分类（展开自动+地区选项）、刮削整张/停止/单曲手动选（展开曲目）、更换封面/在线找封面、重新读取标签、多选删除源文件、标记为有声书/音乐、删除本机缓存、删除源文件；点选先关弹窗再执行（0.35秒后，编辑/删除/多选不被 sheet 顶掉）。长按菜单不变。未编译，暂不出包。

- 1.23.398 (583): 电台更多电台与收藏电台取消搜索（只改本地暂不出包，叠加397）。更多电台（查看全部）右上搜索标识与展开搜索框全部取消，只留三点菜单（选择单选/多选删除、竖排/网格切换照旧），分类筛选与列表/网格照旧；电台收藏搜索框取消，只留分类筛选，管理/播放/取消收藏/长按菜单照旧，空态文案改分类口径。整理电台搜索保留（不在本次范围）；删 RadioSearchField 的 autofocus 死代码（原只更多电台搜索用）。未编译，暂不出包。

- 1.23.399 (584): 电台搜索页（只改本地暂不出包，叠加398）。运用下方菜单的搜索：在电台通道点击搜索，全部只显示电台里面的内容、不显示其他（MusicPresence 新增 radioOn，MusicView 切通道同步，RootView 搜索槽在电台时换 RadioSearchView，离开电台恢复音乐/媒体库搜索，正在搜索标签里不换页）；新搜索页面只含我的收藏和全部电台两区，每一行四个电台（宽屏内容限宽640居中），可搜台名/分类/格式并支持拼音全拼首字母（台名拼音键后台缓存，增删改名重算），点台播放/暂停、长按菜单照旧，正在放的台有描边+电平。背景暖棕分早/中/晚（RadioVintageBackground），不加早上好类提示，搜索框与电台格子液态玻璃2.0透明清玻璃，顶部/底部菜单结构不动。未编译，暂不出包。

- 1.23.400 (585): 添加播客英文横放（只改本地暂不出包，叠加399）。英文名 Subscribe to more voices. 从添加播客标题右侧三行竖排，移到标题下面横着放一行（✦ 在前，单行自动缩字不截断），其他不变。未编译，暂不出包。

- 1.23.401 (586): 播客页顶部颜色块去掉（只改本地暂不出包，叠加400）。根源播客通道没有整屏背景，顶部通道按钮后面露根部深色底成一块颜色模块。新增 PodcastChannelBackdrop（同电台 RadioChannelBackdrop 做法，跟着分页左右滑），奶油背景 PodAddBackground 整屏铺到顶部含导航栏后面；顶部通道按钮结构不变，只去色块背景。未编译，暂不出包。

- 1.23.402 (587): 播客主页三点菜单按图改（只改本地暂不出包，叠加401）。三点更多菜单改奶油色液态玻璃2.0（PodAddGlassBG 新增 frost 档：regularMaterial 模糊 + 奶油底0.72 + iOS26 真 Glass.clear 奶油 tint），增加模糊后面内容糊掉、深色字看得清；菜单五项齐全：订阅源管理/导入记录/导入OPML/导出OPML/刷新（原刷新全部节目改名刷新，正在刷新状态照旧），功能不变。未编译，暂不出包。

- 1.23.403 (588): 播客子页背景同主页（只改本地暂不出包，叠加402）。订阅源管理/导入记录/导入OPML/导出OPML各自页面背景改成和播客主页一样的奶油背景（PodAddBackground，PodPageChrome 改整屏 ZStack 铺满含导航栏后面，不露深色底），液态玻璃2.0（PodGlassBG 真 Glass.clear，订阅源行改玻璃卡）；导出OPML原直接弹系统分享、没有自己的页面，现新增独立导出页（订阅数+节目列表玻璃卡+导出按钮，分享功能不变），三点菜单导出改进该页。功能不变。未编译，暂不出包。

- 1.23.404 (589): 书架管理页背景同主页（只改本地暂不出包，叠加403）。我的书架右边「管理」进的播客源管理页背景用播客主页奶油背景（PodAddBackground，403 已统一子页，本版 PodPageChrome 背景层明确 ignoresSafeArea 整屏铺满含导航栏后面，顶部/底部不露深色底）；液态玻璃2.0（汇总卡/订阅源行玻璃卡，全部刷新钮由描边胶囊改清玻璃胶囊 PodGlassBG 真 Glass.clear）。功能不变。未编译，暂不出包。

- 1.23.405 (590): 书架分类最多两行（只改本地暂不出包，叠加404）。我的书架下面分类胶囊由横滚改换行排布（新增 PodCapsuleFlow Layout，按文字宽度排、满行换行），最多显示两行、不超出屏幕；选中的分类排到分类最前保证两行内可见可点，超出两行的分类不显示。筛选功能不变。未编译，暂不出包。

- 1.23.406 (591): 书架分类显示更多页（只改本地暂不出包，叠加405）。分类最多两行不变，估算胶囊总宽超出两行时在分类前出「显示更多」入口（保证两行内可见）；新增显示更多页（PodcastPage.categories / PodcastCategoriesPage），背景同播客主页奶油背景（podPage 整屏 PodAddBackground），全部/收藏/最近更新与所有分类都列出带个数、液态玻璃2.0玻璃行，点选写回 podcast.shelfTab 并回书架筛选。功能不变。未编译，暂不出包。

- 1.23.407 (592): 播客搜索只显示播客（只改本地暂不出包，叠加406）。播客通道点下方菜单搜索，只显示播客内容、不显示音乐/其他（MusicPresence 新增 podcastOn，MusicView 切通道同步，RootView 搜索槽在播客时换 PodcastSearchView，离开播客恢复原音乐/媒体库搜索，正在搜索标签里不换页，顶部/底部菜单不动）；新搜索页含我的收藏/全部订阅/单集三区（空搜索单集显最新20期，输入可搜节目名/主播/分类/备注并支持拼音全拼首字母，单集按标题搜最多60期），背景同播客主页奶油（PodAddBackground 整屏），搜索框与节目/单集行液态玻璃2.0透明清玻璃（PodAddGlassBG 真 Glass.clear，行 lite 静态面），点节目进专辑页、点单集播放/暂停（正在放的显暂停钮+橙色），无订阅/无结果有空态。播客页内原搜索页（分类+Apple目录）不变。未编译，暂不出包。

- 1.23.408 (593): 电台主页三点上移（只改本地暂不出包，叠加407）。电台通道电台主页取消导航栏右上角设置齿轮，把问候语（下午好等）旁边的三点菜单移上去右上角，只在这个页面显示（MusicView 工具栏 radio 时换电台菜单按钮、开关走 MusicPresence.radioMenuOpen，面板仍画在电台主页顶部右下展开；离开电台自动收起），其他界面不管、原菜单不变。菜单内容功能不变（导入电台/排序/电台订阅/设置）。未编译，暂不出包。

- 1.23.409 (594): 有声书搜索只搜有声书（只改本地暂不出包，叠加408）。有声书通道取消上方搜索标识（主页问候旁放大镜与展开搜索框去掉，书架不再按主页搜索词过滤）；改为使用下方菜单搜索，停在有声书通道时只搜索有声书里面的东西、不搜索音乐/电台/播客等其他分类（MusicPresence 新增 audiobookOn，MusicView 按 bookPage 同步，RootView 搜索槽换 AudiobookSearchView，离开有声书恢复原音乐/媒体库搜索，正在搜索标签里不换页，顶部/底部菜单不动）；新搜索页含全部有声书/章节两区（空搜索列全部书，输入可搜书名/作者/章节名并支持拼音全拼首字母，章节最多60章，已归档的书标出），背景用有声书背景（继续收听封面提取颜色整屏渐变 AudiobookHomeBackdrop，不是海报图），搜索框与空态真 Glass.clear 液态玻璃2.0、书/章节行轻玻璃静态面保帧率、封面盖玻璃框，点书进详情页、点章节播放/暂停。未编译，暂不出包。

- 1.23.410 (595): 有声书主页书库两排+显示更多（只改本地暂不出包，叠加409）。主页我的书库只列两排（iPhone三列6本、iPad六列12本），超出出「显示更多（共N本）」清玻璃胶囊入口；进全部书库页（AudiobookHome fullLibrary复用同一套书卡/长按菜单/编辑/筛选/排序/归档，带入当前筛选与归档状态，排序走同一偏好，书单用曲库现算编辑归档删除立刻刷新），背景有声书封面颜色（继续收听封面提取色整屏渐变 AudiobookHomeBackdrop，不是海报图），液态玻璃2.0透明清玻璃（书卡封面盖玻璃框照旧，更多页书卡zoom标识blib与主页bshelf分开防重名）。功能不变。未编译，暂不出包。

- 1.23.411 (596): 有声书我的书架页按定版图做（只改本地暂不出包，叠加410）。主页书库两排「显示更多」入口保留，点击后出现的我的书架页照图：三列大封面盖透明玻璃框（液态玻璃2.0，玻璃在封面之下不折射糊图、长列表静态面保帧率），书名白、分类浅灰（流派第一段，无流派退作者/章数不写假分类），细进度线+未开始/已听百分比（已听完照旧），背景封面提取颜色整屏渐变（AudiobookHomeBackdrop，不是海报图）；标题「我的有声书 / 共N部·继续收听」移到右上方对齐返回键，内容往上不留太多空间，无顶部分类/全部、无底部显示更多。排序走主页同一偏好，长按菜单/编辑/归档照旧，功能不变。未编译，暂不出包。

- 1.23.412 (597): 有声书右上角加号取消（只改本地暂不出包，叠加411）。已有文件源，主页问候旁的加号导入钮去掉；只为它服务的导入面板一并删死代码（AudiobookImportSheet、importItems/download/copy/types/register 及 UniformTypeIdentifiers 引用、主页 showImport/circleButton），文件夹自动扫描（AudiobookImport.autoCheck）和文件夹提示保留，搜索空态文案改文件源口径。其他不变。未编译，暂不出包。
- 1.23.413 (598): 电子书主页按定版图（只改本地暂不出包，412已推送出包中，叠加）。奶油暖底+日期问候衬线大标题（无搜索标识，加号添加保留）；继续阅读大液态玻璃2.0卡（2:3封面带书脊阴影、正在读胶囊、作者、琥珀进度、玻璃播放圆钮）；阅读目标玻璃卡（环=当前在读真实进度、连续阅读天数按进度更新日算）+本周柱（本周各天有进度更新的书数，真实数据不写假分钟）；我的书架/最近上架两层木质层板立放2:3封面（书脊侧阴影、封面底部小书名、横滑、长按菜单照旧），下方全部电子书网格保留。删旧波浪横幅/WaveTopShape/浅紫背景/violet死代码。未编译，暂不出包。
- 1.23.414 (599): 电子书书架管理/最近上架查看全部按定版图（只改本地暂不出包，叠加413）。主页我的书架「管理」进独立管理页（奶油暖底、衬线大标题+琥珀点、共N本已选M本、全选玻璃胶囊、全部/在读/已读完/想读筛选胶囊液态玻璃2.0、排序菜单书名/上架/作者、3列2:3封面书脊阴影+橙色选中圈、书名作者居中、底部已选操作玻璃条取消选择/删除确认走removeBook只移库不删源文件）；最近上架「查看全部」进独立页（按上架时间3列网格、全部/本周/本月/更早筛选、作者+M月d日上架、点书打开分卷进详情）。无搜索、不加图中底部菜单（原app底部不变），功能不变。顺带恢复413误删的EbookLightScheme定义（主页仍在用）。未编译，暂不出包。
- 1.23.415 (600): 电子书书籍主页按定版图（只改本地暂不出包，叠加414）。点书（主页书架/最近上架/全部/查看全部）进书籍主页：奶油暖底、返回+书籍详情+右上编辑（菜单含在线补全/手动匹配/从头阅读/标为已读完/清除进度/移除/删源文件，原功能不变）；大封面2:3盖略大透明玻璃框（液态玻璃2.0玻璃在封面之下）、分类胶囊/衬线书名/作者/评分/标签/简介展开收起/总章节·格式·上架真实数据（无假字数时长）；继续阅读琥珀大胶囊无播放按钮（副题当前章），已读/还剩进度线；目录共N章，默认从正在读章列5章、查看全部章节展开，正在读行琥珀高亮+正在读胶囊，章节旁播放按钮打开该章进阅读器听书。无底部菜单，功能不变。未编译，暂不出包。
- 1.23.416 (601): 电子书听书页面按定版图（只改本地暂不出包，叠加415）。奶油暖底（EbookCreamBackground）、大封面2:3盖略大透明玻璃框（液态玻璃2.0玻璃在封面之下）、衬线书名/作者/章节玻璃胶囊；朗读文字玻璃卡（正在朗读/已暂停+句数、当前句蜜桃高亮、后两句）；进度细线带圆点可拖动跳句、第N句/共N句；播放控制玻璃圆钮（上一句/上一段/蜜桃大播放键/下一段/下一句，功能不变）；语速/字号/定时/声音四胶囊带文字，声音图标人在说话（person.wave.2）点开声音广场，Kokoro服务器行保留。功能不变。未编译，暂不出包。
- 1.23.417 (602): 电子书声音界面按定版图（只改本地暂不出包，叠加416）。奶油暖底（EbookCreamBackground）+浅色模式、完成改蜜桃清玻璃胶囊；声音广场/收藏/最近/离线可用胶囊液态玻璃2.0（选中蜜桃渐变白字），全部引擎/口音/性别/风格筛选清玻璃胶囊；声音列表改奶油底滚动行（大圆头像渐变+玻璃环、深棕名/浅棕引擎口音、标签清玻璃胶囊、选中蜜桃勾、心号收藏蜜桃），细分隔线；底部定时/循环/背景音乐/跟读四张清玻璃卡。功能不变。未编译，暂不出包。
- 1.23.418 (603): 电子书看书/目录/笔记按定版图（只改本地暂不出包，叠加417）。阅读页工具栏奶油暖玻璃：顶栏关闭/搜索/笔记清玻璃圆钮，底部悬浮面板改液态玻璃2.0透明清玻璃（奶油底衬+蜜桃 tint，玻璃在内容之下），目录/夜间/听书/书签/设置图标照图（book/moon/headphones/bookmark/slider），章节滑杆蜜桃色，浅色主题深棕字、夜间不变。目录页重做：奶油暖底、衬线「目录」+关闭玻璃圆钮、目录/书签分段玻璃胶囊、书籍玻璃卡（2:3封面/书名/作者/共N章/进度%）、章节玻璃行（已读绿勾、正在读蜜桃高亮+进度、书签标、未读箭头），书签空态/列表玻璃卡长按删除。笔记页重做：奶油暖底、完成玻璃胶囊+衬线标题+导出玻璃圆钮、搜索笔记划线玻璃框、全部/划线/想法筛选胶囊（真实过滤）、空态大玻璃卡（还没有做笔记+去阅读+小提示），有笔记按章玻璃卡行长按编辑/删除，导出分享拷贝不变。功能不变。未编译，暂不出包。
- 1.23.419 (604): 阅读页右上笔记旁加书签标识（只改本地暂不出包，叠加418）。TXT/EPUB两套阅读页顶栏右上：搜索、笔记旁新增书签液态玻璃圆钮可点（原TXT只有底部书签钮、页眉小标不可点，EPUB无书签入口）；点一下加/取消书签（走既有toggleBookmark同一套存储，目录书签里可打开/删除），已加时实心蜜桃色，未加空心深棕，带无障碍标签；TXT按当前页片段、EPUB按本章纯文本片段记，EPUB顺带补⌘B快捷键。底部书签钮和其他功能不变。未编译，暂不出包。
- 1.23.420 (605): 笔记点击编辑不要长按（只改本地暂不出包，叠加419）。笔记页面点一下笔记直接出现编辑笔记页面（高亮与笔记：原文/颜色/笔记，保存/取消/删除高亮不变），不再需要长按菜单才编辑；原点按跳章改为长按菜单「跳到原文」保留，长按菜单编辑/删除也在，其他不变。未编译，暂不出包。
- 1.23.421 (606): 编辑笔记按定版图改（只改本地暂不出包，叠加420）。奶油暖底液态玻璃2.0：取消/保存玻璃胶囊（保存蜜桃带勾），衬线「编辑笔记/高亮与笔记」，原文玻璃卡（原文胶囊+书名作者胶囊、原文垫所选高亮色实时预览、章名右下），高亮颜色圆点选中环+勾，我的笔记玻璃卡（字数、垃圾桶删高亮带确认、透明输入区）；图中加粗/斜体/下划线/语音输入/标签/自动保存App无此功能未做假按钮；保存/取消/删除功能不变。未编译，暂不出包。
- 1.23.422 (607): 笔记页面按定版图改（只改本地暂不出包，叠加421）。奶油暖底液态玻璃2.0：日期+衬线「笔记」大标题+副题，右上完成/三点导出玻璃钮；统计玻璃卡（笔记数量、已写想法占比环真实数据、导出Markdown蜜桃胶囊）；搜索笔记章节玻璃框，全部/划线/想法带计数筛选胶囊+章节/最近排序菜单；章节笔记区头（共N章+排序口径），笔记玻璃卡（高亮色条+章节胶囊+衬线原文+想法摘录+相对时间/字数+划线想法标），点按编辑、长按跳原文/删除不变，空态玻璃卡保留；图中置顶/已完成/PDF/底部菜单App无此功能未做假按钮。未编译，暂不出包。
- 1.23.423 (608): 编辑书籍信息按定版图改（只改本地暂不出包，叠加422）。奶油暖底（EbookCreamBackground）+浅色模式液态玻璃2.0：取消/完成玻璃胶囊（完成蜜桃渐变），衬线「编辑书籍信息」；封面2:3盖略大透明玻璃框（玻璃在封面之下不折射糊图，底部更换封面条+2:3标、长按恢复默认/撤销不变），右侧书籍封面说明+1200×1800推荐胶囊；相册/联网/网页查找三段玻璃胶囊（相册蜜桃高亮，功能不变）；书名/作者/出版社/简介玻璃卡（彩色图标+真实字数不设假上限+清除钮，简介透明输入区，聚焦蜜桃描边）；底部信息同步胶囊；联网查找面板同步奶油底深棕字。保存/取消/相册换封面/联网应用/网页填入功能不变。未编译，暂不出包。
- 1.23.424 (609): 联网查找按定版图改（只改本地暂不出包，叠加423）。奶油暖底液态玻璃2.0：返回玻璃胶囊+衬线「联网查找/联网查找书籍」，副题「点一行，应用它的简介和出版社」；结果玻璃卡（2:3封面盖玻璃框、衬线书名、作者、来源胶囊、应用简介预览、出版社、「使用此书」蜜桃胶囊），找到N条结果真实计数，正在查找/无结果玻璃卡；图中已匹配百分比/扫码ISBN/封面优先App无此功能未做假按钮；点一行应用封面简介出版社功能不变。未编译，暂不出包。
- 1.23.425 (610): 网页查找按定版图改（只改本地暂不出包，叠加424）。奶油暖底液态玻璃2.0：取消玻璃胶囊+衬线「网页查找」+后退/刷新玻璃胶囊，豆瓣/百度分段玻璃胶囊（选中白胶囊），搜索玻璃框，网页装圆角玻璃卡（网页不染色），底部「从此页读取」大玻璃胶囊（波形圆钮+副题读取封面简介出版社+深棕箭头圆，不写假分钟/假命中数）；确认面板同步奶油底；豆瓣百度搜索/后退刷新/抓取填入功能不变。未编译，暂不出包。
- 1.23.426 (611): 漫画主页按定版图改（只改本地暂不出包，叠加425）。分镜网点速度线白纸底（Canvas 静态网点/速度线/分镜框线），「漫格 MANGA + 用漫画装下整个世界」大标题中间偏下；大封面玻璃框（真 Glass.clear 在封面之下）+ 开始/继续阅读玻璃胶囊+播放圆钮，话数/页数/评分/标签真实数据；继续阅读双卡（封面/进度/看到%/剩页数，全部展开/收起）；我的漫画四列 2:3 封面+评分角标+标签；无搜索/分类/右上/图中底部菜单，导入/排序/显示/筛选/搜索收进「更多」菜单功能不变，长按收藏/重命名/删除、拖放导入、zoom 转场不变。未编译，暂不出包。
- 1.23.427 (612): 漫画详情按定版图改（只改本地暂不出包，叠加426）。分镜网点纸底同主页（MangaPaperBackground，撤封面模糊头图/AmbientBackground），封面盖略大玻璃框（真Glass.clear在封面之下）+书名/作者胶囊/话数页数评分胶囊/格式来源标签/大小真实数据，继续阅读玻璃大卡（黑播放圆钮+进度副题）+心号收藏玻璃方钮，看到百分比进度线，作品简介SYNOPSIS+目录EPISODES区头，目录逐话玻璃卡（封面缩略/话名/已读未读/正在读继续胶囊+进度/页数，正序倒序保留），今天也要看漫画胶囊；返回/三点改真Glass.clear圆钮，TagChip与简介卡改真Glass.clear；图中收藏数/阅读量/日期/未解锁/底部菜单App无此功能未做假按钮；联网匹配/编辑/换封面/重命名/删除/作者页/阅读功能不变。未编译，暂不出包。
- 1.23.428 (613): 漫画详情只显示页数集数（只改本地暂不出包，叠加427）。详情头部只留集数/页数胶囊，撤评分/格式/来源/大小/已收藏行，无分享/解锁/人数；目录逐话拆主标题/小标题（「第42话 夜樱之下」类拆开显示小标题，「全卷」等没有小标题就不显示、不拿已读未读占位），右侧只显示本话页数，正在读进度保留；继续阅读副题集数+小标题（有才拼）。其他不变。未编译，暂不出包。
- 1.23.429 (614): 漫画选卷页按定版图改（只改本地暂不出包，叠加428）。详情目录头加「选卷」玻璃胶囊（多话才有），卷多不用在目录里一直滑；选卷页分镜网点纸底同主页/详情、液态玻璃2.0真Glass.clear在内容之下：顶栏返回+选卷/书名，头部玻璃卡（封面盖玻璃框、书名作者、话数页数胶囊、共N卷已读N卷、真实阅读进度条、当前卷页），全部/未读/已读筛选玻璃胶囊+网格标，按卷号排序正/倒序切换；卷网格自适应五列上下（每格大卷号+主标题+小标题有才显示+页数，已读蓝勾，当前卷蓝紫渐变高亮+「阅读中」胶囊+本话进度线），点格关选卷页进该卷阅读（当前卷续读页码）；底部继续阅读玻璃条（封面/当前卷页/进度/还剩页数/蓝紫继续阅读胶囊）；图中评分/连载/搜索筛选图标App无对应未做假按钮，功能不变。未编译，暂不出包。
- 1.23.430 (615): 漫画详情右上菜单按定版图改（只改本地暂不出包，叠加429）。右上 ⋯ 不再用系统 Menu，改自绘玻璃面板同详情分镜纸风格：液态玻璃2.0真Glass.clear在内容之下+白纸底衬，图标玻璃小方块+标题/小字+箭头，联网匹配（智能识别作品信息）/编辑（修改标签与简介）/更换封面（从本地或图库选择，面板里展开从书里选一页、从相册选）/重命名（修改作品标题）/删除红字（小字如实写删除导入文件和阅读进度，不写图中从书架移除）；面板宽度按屏宽封顶264、左右各留16贴右上 ⋯ 下方不出边，点面板外收起，先收面板再弹sheet/弹窗；联网匹配/编辑/换封面/重命名/删除功能不变。未编译，暂不出包。
- 1.23.431 (616): 漫画联网匹配/编辑信息按定版图改（只改本地暂不出包，叠加430）。同详情分镜网点纸底（MangaPaperBackground）、液态玻璃2.0真Glass.clear在内容之下+白纸底衬细墨描边：匹配页取消玻璃胶囊+匹配书籍信息，联网匹配ONLINE MATCH区头+已匹配/未匹配真实状态胶囊，搜索玻璃框+开始匹配黑胶囊（清除钮、回车搜索、进页自动搜照旧），结果玻璃卡（封面盖玻璃框、书名/原名/平台年份作者/评分真实数据、点一行应用封面信息关页照旧），正在匹配/失败/无结果玻璃状态卡；编辑页取消/保存（黑胶囊）+漫画详情EDIT INFO区头，书名/作者玻璃字段卡（标签胶囊+铅笔标），简介玻璃卡（透明输入区、占位提示、真实字数），标签玻璃卡（逗号分隔、已填标签胶囊预览）；图中连载状态/收藏数/添加封面App无对应未做假按钮，匹配应用/编辑保存功能不变。未编译，暂不出包。
- 1.23.432 (617): 漫画更换封面选页按定版图改（只改本地暂不出包，叠加431）。同详情分镜网点纸底（MangaPaperBackground）、液态玻璃2.0真Glass.clear在内容之下：返回玻璃圆钮+取消玻璃胶囊，「更换封面/选一页当封面/CHANGE COVER」大标题与说明（超过120页如实标先显示前120页）；三列玻璃页卡（2:3页面盖略大玻璃框、P.01页码胶囊、右上选中勾/未选圈、选中彩虹描边+已选胶囊，不冒充当前封面来源）；底部已选玻璃条（缩略图+已选页码+真实章节/小标题，点按滚回已选页）+取消玻璃胶囊/黑色设为封面胶囊（保存中转圈）；空态玻璃卡；仍只取前120页，点选后确认，加载页面（含网盘页等下载）后setCover、取消功能不变。未编译，暂不出包。
- 1.23.433 (618): 漫画编辑信息按定版图改并去重命名（只改本地暂不出包，叠加432）。同详情分镜网点纸底（MangaPaperBackground）、液态玻璃2.0真Glass.clear在内容之下：取消玻璃胶囊+「编辑信息」大标题+保存黑胶囊；封面（盖略大玻璃框）+书名卡（图标玻璃小方块+铅笔标+内嵌玻璃输入框+真实字数+「作品在详情页与目录中展示」），作者卡、简介卡（透明输入区+占位+真实字数）同款，不设图中30/20/500假上限、作者头像无数据未做；标签卡（胶囊带×真实移除+虚线添加标签+逗号输入框+「点击×可移除标签」，不设最多5个假限制）；底部「修改后将同步显示在作品详情页｜保存后立即生效」玻璃条；书名在编辑信息里改，详情右上菜单/书架长按的重命名入口及Library.rename死代码整删，编辑小字改「修改书名、作者、简介与标签」；保存功能不变。未编译，暂不出包。
- 1.23.434 (619): 我的漫画全部书架按定版图改（只改本地暂不出包，叠加433）。背景分镜网点不变，无搜索/底部菜单：区头闪电玻璃块+「我的漫画 / 全部漫画书架」+MY MANGA+共N本·全部收录（筛选时如实显示在读/收藏）；右上网格标识旁加竖排标，两标识同托一颗液态玻璃胶囊、选中黑胶囊白图标、点按切换排列（沿用 shelfList 持久化），旁排序玻璃胶囊（最近阅读/导入时间/名称真实排序）与更多玻璃圆钮（搜索/筛选/导入照旧，菜单里旧排序/显示 picker 撤掉不重复）；网格三列，封面盖略大透明玻璃框（真Glass.clear在封面之下不折射糊图）、书名缩字、话数/页数胶囊、收藏心、评分星（有才显示）；竖排液态玻璃行卡（白纸底衬+真Glass.clear在内容之下+细墨描边，小封面盖玻璃框、话数/页数胶囊、进度条百分比、评分星、箭头）；长按收藏/删除、点进详情 zoom 转场功能不变。未编译，暂不出包。
- 1.23.435 (620): 漫画主页继续阅读下加我的收藏（只改本地暂不出包，叠加434）。位置在继续阅读下面、我的漫画上面：书签玻璃块+「我的收藏」+MY COLLECTION区头，默认四列一排收藏封面（盖略大透明玻璃框真Glass.clear在封面之下、右上玻璃心号、左下评分胶囊有评分才显示），书名缩字、副行第一个标签+话数/页数真实数据（不写图中连载/完结假状态）；超过四本右上「更多」原地展开全部再收起；没有收藏时玻璃空态卡提示长按/详情点心号收藏；点进详情 zoom 转场、长按取消收藏/删除、排序沿用书架排序，功能不变。未编译，暂不出包。
- 1.23.436 (621): 我的收藏页面按定版图改（只改本地暂不出包，叠加435）。主页我的收藏右上「更多」改进独立收藏页（不再原地展开，主页仍四列一排）；收藏页分镜网点纸底同主页、无搜索无底部菜单：返回玻璃圆钮+右上网格/竖排双标识切换（不做三点，选中黑胶囊白图标，favListLayout 持久化记住排列），「我的收藏 MY COLLECTION」大标题+用心收藏慢慢看完，已收藏统计玻璃卡（已收藏N部/共N页/在读N部/已读完N部全真实数据按进度算，不写图中连载/完结/管理假功能），真实标签筛选胶囊（全部+收藏里实际标签，选中黑胶囊），排序行（沿用书架排序）+共N部；网格三列封面盖略大透明玻璃框（真Glass.clear在封面之下、右上玻璃心号、标签/作者副行、评分星有才显示、话数页数胶囊），竖排液态玻璃行卡（进度条百分比、评分星、箭头）；空态玻璃卡，底部今天也要看漫画胶囊；点进详情 zoom 转场、长按取消收藏/删除（带确认）功能不变。未编译，暂不出包。
- 1.23.437 (622): 收藏管理多选移出（只改本地暂不出包，叠加436）。收藏页统计卡加「管理」玻璃胶囊，点后变黑胶囊「完成」，网格/竖排每本出现圆选定（未选空心玻璃圆、选中红圆白勾+红描边），点按单选/多选切换（管理中不进详情）；底部已选玻璃条（红计数圆+已选择N部+支持多选/单选+全选/取消全选+红色移出收藏胶囊，未选时移出置灰禁用），移出前确认（只取消收藏，漫画和进度还在书架），移出后退出管理；长按菜单「取消收藏」改「移出收藏」；无收藏时不显示管理。未编译，暂不出包。
- 1.23.438 (623): 漫画主页长按不出现移出/取消收藏（只改本地暂不出包，叠加437）。主页（大封面/继续阅读/我的收藏一排/我的漫画网格竖排）长按菜单已收藏的不再显示「取消收藏」，未收藏的仍可长按「收藏」，删除照旧；移出收藏只在收藏页（管理多选+长按移出收藏保留），详情/阅读器心号不变。未编译，暂不出包。
- 1.23.439 (624): 主页/我的漫画书架长按按定版图改+删除分两种（只改本地暂不出包，叠加438）。长按（大封面/继续阅读/我的收藏一排/我的漫画网格竖排）改自绘玻璃面板：黑圆图标+标题/小字，无箭头、无查看详情；收藏原地收藏不跳收藏页，已收藏不出现取消收藏；删除展开两种——只在漫画页面移除（源文件保留，网盘漫画记隐藏表同步不再加回、本机只删书目记录）/从源文件删除（网盘走ReadDeleteCenter网盘上也删、确认挂漫画主页，本机删导入文件和进度），两种都有确认。收藏页长按删除、详情右上删除同步分两种（网盘删源先回主页再弹确认）。顺修437收藏管理代码误插主页（manageBar/圆选定/移出确认搬回收藏页，原会编译不过）。未编译，暂不出包。
- 1.23.440 (625): 收藏页长按去查看详情（只改本地暂不出包，叠加439）。核对收藏页长按菜单（网格/竖排共用 favMenu）本就只有移出收藏/删除（删除展开只移除/删源文件两种），无查看详情、无分享/加入书单；点封面本身进详情照旧，管理多选移出照旧。未编译，暂不出包。
- 1.23.441 (626): 修440编译失败（YUEHighlights.swift:275 Label init）。根因 exportMenu 泛型参数名 Label 遮蔽 SwiftUI Label，函数内 Label("分享 Markdown"…) 被当泛型类型调用；泛型改名 MenuLabel，全工程扫同类泛型遮蔽无其他。功能不变，出包。
