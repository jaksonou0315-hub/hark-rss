# Hark 影音 (HarkPlayer) — 交接说明

一个类似 Infuse 的 iOS 视频播放器（中文界面），用户自签侧载安装。当前版本 1.23.1（build 188），未真机验证。

## 目录
- `Player/project.yml` — XcodeGen 工程定义（iOS 18.0 起，SwiftUI）。依赖：MobileVLCKit、MPVKit、AMSMB2。
- `Player/App/` — 全部 Swift 源码。
- `Player/ci/arx.py` — CI 用：强制链接 MPVKit 静态库（去掉重复的 vulkan.o）。
- `.github/workflows/build-player.yml` — 推送 `Player/**` 即在 GitHub Actions (macOS) 构建，产物 `HarkPlayer-unsigned-ipa`（未签名 IPA）。
- `VERSIONS.md` — 每个版本改了什么。

## 构建
- 仓库：jaksonou0315-hub/HarkPlayer（私有，2026-11-25 从 hark-rss 连历史迁来；Actions 目前关闭，用户要求暂不出/不发布 IPA）。
1. 新建 GitHub 仓库，把 `Player/` 和 `.github/workflows/build-player.yml` 放进去，推送即自动构建。
2. 本地：`brew install xcodegen && cd Player && xcodegen` 后用 Xcode 打开。
3. 每次发版改 `project.yml` 的 MARKETING_VERSION / CURRENT_PROJECT_VERSION，并在 VERSIONS.md 记一行。
4. 注意：libmpv 曾把 FFmpeg 符号绑到 VLCKit 的 FFmpeg 4.4 导致崩溃，CI 里的 “Find MPVKit static libs to force-load” 步骤必须保留。

## 关键文件
- Models.swift 数据模型、视频扩展名；Providers.swift / CloudDrives.swift / MoreDrives.swift 各网盘（移植自 OpenList 驱动，含 115、光鸭、WebDAV、SMB、CloudDrive2）。
- Library.swift / ScanScheduler.swift 扫描入库、TMDB/豆瓣刮削；Groupings 分类（电影、动画电影、电视剧、短剧、动画、综艺、纪录片、演唱会、BL、其他，含地区子标签）。
- HomeView.swift 首页货架；DetailView.swift 详情；ItemActions.swift 下载/播放入口（DownloadStore.playable）。
- NativePlayer.swift（AVPlayer）、Player.swift + Engines.swift（VLC/MPV）、Remux.swift（MKV→本地 HLS fMP4 给 AVPlayer，DV/Atmos）、IsoStream.swift（蓝光/DVD ISO：HTTP 分段读 UDF，找最大 BDMV/STREAM m2ts，本地代理播放）。
- Subtitles.swift / SubtitleStyle.swift / SecondarySub.swift 字幕；AITranslator / AICaptions AI 字幕。
- SettingsView.swift 设置，含「存储与缓存」页（规则：任何新功能有自己的缓存，必须在 StorageDetailView 加一行）。

## 用户偏好 / 规则
- 回复用中文；修 bug 后出新 IPA 并一句话说明改了什么。
- 不要自动在启动时扫描；手动刷新会重新列出全部文件夹。
- 未经用户明确同意不要发布 GitHub Release。
- 用户已拒绝（除非再提）：IMDb/OMDb 评分、内封字幕翻译、追更变更流、MEGA、SMB CHANGE_NOTIFY、BGProcessingTask、SQLite、把「动画」改名、外接显示器、搜索页文件源/影视服务器切换、弹幕/模块、章节标记、内嵌 OpenList/CloudDrive2 服务端。
- 播放器布局（VLC/MPV）：顶部 X | 画面比例 + 画中画；中间 锁屏 | 旋转；底部 播放列表(剧集缩略图) + 倍速，中央 -10/播放/+10，右侧 字幕/音频/更多设置；中间区域上滑 = 下一集。

## 待办 / 未在真机验证
- 1.22.24：海报磁盘缓存 + 启动预热（PosterCache.dir / warmPostersAtLaunch），未真机验证。
- 1.22.25：海报保存质量设置（PosterQuality，UserDefaults posterQuality），未真机验证。
- 1.22.26：并行刮削 matchLoop（matchWidth 4）、分通道、EpisodeThumb、LibraryManageView（资源库），未真机验证。CloudDrive2 仍可在「文件源」添加。
- 1.22.27：迪斯尼分类（Groupings.Category.disney + DisneySub，UserDefaults lib.disneysub），未编译、未真机验证。
- 1.22.28：ScanLog（刮削日志）+ save 节流（busy 30s、哈希相同不写），未真机验证。
- 1.22.29：TMDB API 域名 api.tmdb.org 优先、api.themoviedb.org 兜底（HTTP.TMDBHost，Store.swift），未编译、未真机验证。
- 1.22.30：ScrapeFailures.swift 刮削失败账本；PosterCache 解码合并/取消/预取；PosterImage 收 posterReady 单卡刷新；删海报质量设置（PosterSpec），未真机验证。
- 1.22.31：ZhNames.swift 中文名缓存；Resume.snapshot；LibraryStore.item(id) 索引；首页进度只刷新继续观看；PlayerController 初始化即解析链接。未编译、未真机验证。
- 1.22.32：子分类页竖排货架（ItemGridView.showShelves）；BL 微电影按片长 rt:N ≤50 分钟。未编译、未真机验证。
- 1.22.33：ItemGridView 用 LibraryStore.shared 快照（pool，2 秒防抖）+ memoItems/memoEntries，不再随同步每次重算。未编译、未真机验证。
- 1.22.34：TrackSheet 重做（Page 枚举 + path，pageChrome 隐藏系统栏），trackPanel 顶部右侧弹出，panelHeight 随内容；MPV sub-scale。未编译、未真机验证。
- 1.22.35：trackPanel 改回右下角弹出；MediaInfoPill（Player.swift 末尾）+ PlayerController.makeInfoPill。未真机验证。
- 1.22.36：HeroCarousel heroH + padding(.top,-safeTop)。未真机验证。
- 1.22.22–23：匹配时降温（元数据每 4 秒合并发布、补全 4 并发、Thermal 降速、ImageIO 缩略解码、不预载背景图）；海报屏幕上失败自动重试 + 独立 URLSession。
- 1.22.20–21：中英混名只在「中文名 + 纯外文原名」时拆分；长按菜单期间暂停首页货架刷新（MenuGate）。
- 1.22.19：ISO 播放、「全部」点不进去的修复（改为 Button + path.append，同步/补全期间首页重建节流）。
- 画中画（VLC/MPV 用 SamplePiP，可能黑屏）、手势层、锁屏、截图、豆瓣补全、BL 自动分类、副字幕、.strm、115 低频扫描、QPS 限制等均未在真机验证。
- 已知问题：MPV 播放器内旋转按钮会切到竖屏；VLC 关闭 X；扫描卡顿与内存增长；关闭原生播放器崩溃（需 1.15.10 之后的新日志）。
- Trakt 需要用户的 Trakt Client ID；iCloud 同步在自签下大概率不可行。

## 多设备同步（1.22.89，未真机验证）
- `LibrarySync.swift`：SyncDrive.identity（跨设备识别同一网盘：115 用 UID，WebDAV/SMB 用 host+用户名）；DAVSyncIO / SMBSyncIO / Pan115SyncIO 读写 `.harkplayer/`；LibrarySync 负责拉取、导入（按 sourceId 重映射文件 id 与 folder）、限频写入。
- 115 的写入：先用 files/getid 查文件夹，没有就用 files/add 建立；然后通过 sampleinitupload 上传到 OSS，文件名为 `<base>.<毫秒>`，上传成功后用 rb/delete 删掉旧版本。115 列表会隐藏根目录下的 .harkplayer。
- 1.22.90 `SyncDrives.swift`：阿里云盘/百度/123/OneDrive/Dropbox/Box/pCloud/Yandex 走 CloudSyncIO（CloudSyncOps 每盘实现 accountId/makeFolder/upload/delete；读取用 provider.list + fetchData）。身份 `cloud:<kind>:<账号id>`，账号 id 由 CloudSync.resolve 异步查好后缓存。阿里云盘扫码 scope 加了 file:all:write，旧登录写不进，需要重新扫码。夸克、光鸭不支持。全部未真机验证。
- 挂钩：LibraryStore.save → noteLibraryChange；addFolder/addRoot 前先调用 covers()；SourceStore.upsert 新登录 → sourceAdded；ItemMarks 变化 → .marksChanged。

## 音乐（1.22.91，未真机验证）
- `Music.swift`：MusicStore（Application Support/Music/music.json，封面 Music/Covers），MusicFolder/MusicTrack，按目录名和文件名推断标签（parse），applyTags 用播放时读到的标签补全整张专辑。FileKinds.audio，RemoteFile.isAudio（Emby 用 meta type=Audio）。
- `MusicPlayer.swift`：AVPlayer 优先，vlcOnly 扩展名或 AVPlayerItem 失败时改用 VLCMediaPlayer（:no-video）；MPRemoteCommandCenter/NowPlaying；音频会话 .playback/.longFormAudio；拔耳机暂停；RootView 在 router.request 出现时暂停音乐。
- `MusicView.swift`：MusicHomeView（ShelfRoute.music，从首页顶栏 ♪ 进入）、专辑页、歌手页、迷你播放条、NowPlayingView、队列。
- EmbyProvider.allAudio 和 playable 的 Audio 分支（/Audio/{id}/stream?static=true）。SourcesView：显示音频文件，点击即播，菜单「添加到音乐库」。
- 1.22.92 第二期：`MusicExtras.swift` 有 MusicUserData（music-user.json：收藏/最近/歌单，exportState/importState 给 LibrarySync，较新的一方整体覆盖，不能同步的条目留在本机）、Lyrics（LRC 解析，含 offset，UTF-8/GB18030）、MusicOffline（Music/Offline/<md5(id)>.<ext>）。MusicPlayer 改用 AVQueuePlayer，readyToPlay 后 schedulePreload 插入下一首，itemEnded 切到预排的那首；队列或模式变化时 dropPreload。EmbyProvider.audioLyrics。
- 1.22.93：全局迷你播放条在 RootView（MusicAccessory 修饰器 + MusicPresence），`tabViewBottomAccessory(isEnabled:)` 需 iOS 26.1，编译若报不存在就改成只用 overlay 分支。曲库存储改为 Music/folders.json + Music/Tracks/<sourceId>.json（fnv 指纹去重写），MusicStore.loaded。方案文档：项目工作区 files/docs/音乐页方案-参考Primuse.md（Primuse 为 AGPL，只借思路）。
- 1.22.94：MusicPlayer 的 MPV 路径（startMPV/tickMPV/scheduleMPVPreload），MPVCore.init(audioOnly:) 和 resetState() 在 Engines.swift。无缝靠 playlist-pos 变 1 时 playlist-remove 0，切换后 2 秒内忽略 ended。看视频时音乐 MPV 只暂停不销毁（两个 mpv 实例并存，未验证）。
- 1.22.95：MusicOnline（MusicExtras.swift）负责 LRCLIB 和 iTunes 封面；KaraokeLine/CoverPickerView 在 MusicView.swift；MusicStore.setAlbumCover。MusicBrainz 没接（iTunes 不够再加，限速 1 次/秒）。
- 还没做：CUE 整轨、交叉淡化/均衡器、小组件。

## 音乐类型与自定义接口（1.22.96，未真机验证）
- MusicKind（music/audiobook/podcast/ambient）存在 MusicFolder.kind（可选，旧数据为音乐）。MusicStore.build(kind) 按类型分缓存；albums/artists/musicTracks 只算音乐；books(kind) 给有声书等。
- MusicResume（MusicExtras.swift）：有声书/播客每集进度，Music/resume.json；MusicPlayer.load 设 pendingSeek，tick 的 defer resumeTick 在加载好后跳转，每 5 秒、暂停、切歌时保存。applyKind：有声书/播客强制顺序、环境音单曲循环，musicMode 暂存原模式且期间不写 UserDefaults。
- 界面：MusicKinds.swift（MusicAddMenu、MusicKindPicker、MusicBookView、MusicAPISettingsView、MusicSourcesList）；文件源 tab 用 @AppStorage("sources.section") 切影视/音乐。
- 自定义接口：MusicOnline.customLyricsURL/customCoverURL/customAuth，fill() 替换占位符或追加 title/artist/album/duration 查询参数；MusicOnline.lyrics() 先自定义再 LRCLIB；setAlbumCover(data:) 新增同步版本。

## 音乐标签与页面重做（1.22.98，未真机验证）
- MusicTags.swift：MusicTagReader.read(provider, file) 用 Range 读开头 256 KB 解析 ID3v2 / FLAC，必要时补读（上限 8 MB）；其他容器走 AVURLAsset。MusicStore.tagPass 在 scan 之后自动跑（跳过 115 和 Emby），并发 3；readTags(folder) 为手动强制重读。applyTags(id, FileTags, artOverrides:, persist:)。MusicTrack 新增 year / albumArtist / coverManual，albumKey 改用 albumArtistName。
- MusicPages.swift：MusicAlbumView、MusicArtistView、MusicArtistSongsView、MusicArtistAlbumsView、NowPlayingView、CoverTint（封面平均色）、MusicCardRow、SystemVolumeSlider（MPVolumeView）、RoutePickerButton（AVRoutePickerView）。MusicRoute 新增 artistSongs / artistAlbums。LyricsPane 改用 primary 色以适配浅色播放页。

## 音乐主页（1.22.99，未真机验证）
- MusicHome.swift：MusicKindChips、MusicHomeSections（MusicHomeView 的 tab 5「主页」，默认）、MusicCoverFlow（visualEffect 3D）、MusicChartSection（ChartPeriod/ChartKind，读 MusicUserData.playLog / plays）、MusicRecentAlbumsView（MusicRoute.recentAlbums）。MusicStore.recentAlbums() 按 MusicTrack.added，再按 tracks 下标。

## 电台（1.23.0，未真机验证）
- MusicRadio.swift：RadioStore（radio.json：stations/subs/homeId，sid 固定 UUID 标记电台 MusicTrack，id "radio:<uuid>"），MusicRadioSection、RadioManageView（MusicRoute.radioManage）。MusicKindChips 多了 radio 绑定。
