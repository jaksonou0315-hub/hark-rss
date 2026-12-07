# Hark 影音 (HarkPlayer) — 交接说明

一个类似 Infuse 的 iOS 视频播放器（中文界面），用户自签侧载安装。当前版本 1.23.45（build 232），未真机验证。

## 目录
- `Player/project.yml` — XcodeGen 工程定义（iOS 18.0 起，SwiftUI）。依赖：MobileVLCKit、MPVKit、AMSMB2、CXXTagLib（TagLib，读音乐标签）。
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

## 音乐标签改用 TagLib（1.23.2，未编译、未真机验证）
- 用户要求接入 SFBAudioEngine 读标签。实际只引入了它读标签用的那一个依赖 **CXXTagLib 2.3.2**（sbooth 打包的 TagLib 2.x），没引入整个 SFBAudioEngine：SFBAudioEngine 的元数据就是 TagLib，整包会额外静态带进 mpg123 / libsndfile / lame / libtta-cpp / Musepack（LGPL）和 ogg / flac / opus / vorbis 等二进制库，LGPL 部分静态链接不合规，且 ogg/flac/opus 可能和 MPVKit / VLCKit 里的同名符号冲突。MobileVLCKit 3.6.0 是动态库（两级命名空间），和我们静态链接的 TagLib 不冲突（已下载 iOS 二进制确认是 dylib）。
- **许可**：TagLib 是 LGPL-2.1 / MPL-1.1 双许可，我们按 **MPL-1.1** 使用（文件级 copyleft，允许静态链接；未修改 TagLib 源码，源码公开在 github.com/sbooth/CXXTagLib）。如果以后发布，要在「关于」里列出 TagLib 及其 MPL-1.1 许可文本。SFBAudioEngine 本身 MIT，但没用到它的代码。
- 代码：`TagLibBridge.h/.mm`（ObjC++ 包装，按扩展名选 TagLib 的解析器，从内存 ByteVectorStream 读），`HarkPlayer-Bridging-Header.h`（project.yml 里 SWIFT_OBJC_BRIDGING_HEADER），`MusicTags.swift` 的 `TagBytes`（只用 Range 取字节）和 `MusicTagReader.taglib / fixLegacy`。
- 取字节：文件头 256KB；ID3v2 按头里的大小补齐（上限 8MB，不要封面时只取 1MB）；FLAC 逐块读元数据，不要封面时整块跳过 PICTURE；M4A/MP4 顺着顶层 atom 找 moov，在尾部就按偏移取，拼成 ftyp+moov；APE/WV/MPC/TTA 和没 ID3v2 的 MP3 再取尾部 256KB（APEv2 / ID3v1）；DSF 取尾部 ID3v2 拼到 92 字节文件头后。服务器回 200（不支持 Range）立即放弃，不整首下载。TagLib 读不到再走原来的 Swift 解析 / 系统读取。
- 时长只在 FLAC / M4A / APE / WV / DSF / DFF / TTA 上采用 TagLib 的（MP3、OGG 只有部分字节算不准）。
- GBK / Big5 老标签：TagLib 按 Latin-1 读出的乱码（全部 ≤ U+00FF），还原字节后试 UTF-8 → GB18030 → Big5，转出汉字才采用。
- 封面：歌曲同名图片（115 除外）> 文件夹 cover/folder/front… 图 > 内嵌封面；文件夹已有图的歌读标签时不取内嵌封面。（以前是内嵌封面覆盖文件夹图，按用户这次的要求改了。）
- 读标签：低优先级（.utility），同时 2 首，每 400 首或 15 秒批量写回；115 仍然不批量读，Emby/Jellyfin 用服务器元数据；启动不扫描。
- 待核查（CI）：TagLib 2.3.2 各 File 构造函数 `(IOStream*, bool)`、`complexProperties("PICTURE")`、`PropertyMap::find`、`Variant::toByteVector`；ObjC++ 用 `<taglib/xxx.h>` 文本包含是否找得到头文件；DSF 拼接后 TagLib 是否认。

### 评估：用 SFBAudioEngine 播放 APE / DSD 是否优于 MPV（只写结论，没改播放）
- SFBAudioEngine 能解 APE（Monkey's Audio SDK）、WavPack、TTA、MPC，DSD 可转 PCM 或 DoP，输出走 AVAudioEngine，原生支持无缝衔接和精确跳转。
- 但它的 InputSource 只有本地文件 / 内存 / 字节缓冲，没有 HTTP；网盘流播要自己写支持 Range 的 InputSource（还要处理缓冲、断线、各网盘的签名链接过期），工作量大，且 115 每次 Range 都是一次请求，风控更危险。
- 引入播放部分就必须带上 mpg123 / libsndfile 等 LGPL 库，需要改成动态 framework 才合规，包体积 +10–15MB。
- 现在 MPV 纯音频实例已经能直接播网盘上的 APE / DSF / DFF / WV 并支持无缝，FFmpeg 的 APE、DSD 解码质量没有已知问题。
- 结论：**暂不换**。只有在真机发现 MPV 路线对 APE / DSD 有具体问题（跳转不准、无缝有缝、耗电明显）时，再考虑对「已离线缓存到本机的文件」用 SFBAudioEngine 播放，网盘流播继续用 MPV。

## 音乐：多选删除源文件（1.23.4，未真机验证）
- 入口：音乐页右上「…」›「多选删除源文件…」，只在「音乐」类型的 专辑 / 歌曲 / 文件夹 视图、且没在搜索时出现。底部操作条：取消 / 全选 / 删除源文件（N 首）。扫描或读标签时不能删。
- 二次确认弹窗按来源列出：数量 + 回收站 / 永久删除 / 不支持跳过。
- 接口（RemoteDelete.swift，SourceProvider 新增 deleteKind / deleteMany）：
  - 115：POST webapi.115.com/rb/delete（fid[i]，ignore_warn=1）= 进回收站；每批 100、批次间隔 3 秒，一批失败就停。代码在 Providers.swift 的 Pan115Provider 里（要用私有 headers）。
  - 阿里云盘 openFile/recyclebin/trash（需写入权限）、百度 filemanager delete、123 file/trash（同 OpenList）、OneDrive DELETE、Dropbox delete_v2、Box DELETE、Yandex permanently=false、pCloud deletefile：都进回收站。
  - 本机、WebDAV、CloudDrive2：永久删除。夸克、光鸭、SMB、Emby/Jellyfin：不支持。
- 成功后（MusicDelete.swift purgeDeleted）：移出曲库、删离线副本、歌词缓存、没人用的封面；MusicUserData.forget 去掉收藏/最近/歌单/播放次数并触发多设备同步。播放队列里的先 MusicPlayer.drop。网盘上同名 .lrc 不删。
- 115 rb/delete、123 file/trash、百度 filemanager 都按公开资料实现，未实测返回格式。

## 播放页菜单：前往艺术家 / 专辑、手动刮削（1.23.5，未真机验证）
- 播放页「…」：前往艺术家（专辑艺人名 → MusicArtistView）、前往专辑（albumKey → MusicAlbumView，有声书等走 MusicBookView）。在播放页上再弹一个带 NavigationStack 的 sheet，目的地统一用 MusicRouteView。
- 「刮削元数据」（MusicScrape.swift）：只在用户点了才查 iTunes Search（song，先 cn 后 us），列表里选一条，写入歌名/歌手/专辑/专辑艺人/年份/曲序/封面，并标 metaManual；之后 merge() 读标签只更新时长。开关「同专辑的其他歌一起改」默认开。
- 用户要求：优先用音乐文件自带标签，不主动刮削。

## 1.23.6：MusicBrainz 刮削、CUE 分轨、ReplayGain / 淡入淡出（未真机验证）
- 规则（用户 2026-12-05）：平时以文件自带标签为准，元数据、封面、歌词都只在用户点了才在线查。已去掉专辑页自动找封面和播放时自动 LRCLIB；菜单里原来的两个开关删掉。歌词页 / 播放页「…」有「在线搜索歌词」。
- MusicScrape.swift：Apple Music（iTunes Search）+ MusicBrainz（recording 搜索，MusicBrainzGate 全局 1.1 秒一次，User-Agent 带版本和仓库地址），封面 Cover Art Archive front-500。打分：标题 40 / 歌手 30 / 专辑 15，时长差 ≤3 秒 +25、≤8 +10、>15 −30；confident = 时长差 ≤8 且 ≥70 分（不知道时长时 ≥80）。单首 sheet 显示时长差，全部对不上时提示不确定。
- 专辑页「…」›「刮削整张专辑」（MusicScrapeJob）：逐首、串行、utility 优先级，thermalState ≥ serious 每 20 秒等一次；只写 confident 的，专辑名 / 专辑艺人 / 年份按多数票统一；专辑原来没封面才补封面。专辑名改了用 moved 映射让专辑页继续显示。
- MusicCue.swift：扫描时读同目录 .cue（UTF-8/BOM → GB18030 → Big5 → Shift-JIS），FILE 名匹配同名 / 同名不同扩展名 / 与 cue 同名；分轨 id = 源:文件id#NN，cueStart/cueEnd；整轨文件不再单列。tagPass 每个文件只读一次，结果给所有分轨（分轨只取封面和 ReplayGain）。离线缓存按 offlineId（整轨文件）共用；删除分轨会删整轨文件并移除同文件所有分轨。
- 播放：AV 用 forwardPlaybackEndTime + 起点 seek，分轨 actionAtItemEnd=.pause，相邻分轨（同文件、起止相接、顺序/列表循环）直接延长终点不重载；分轨不做预加载。MPV 设 start/end 选项（全局，分轨不排下一首）；VLC 用 :start-time/:stop-time。
- ReplayGain：TagLibBridge 读 REPLAYGAIN_TRACK/ALBUM_GAIN/PEAK；系统解码用 AVAudioMix（只能衰减，≤1）；MPV 用自带 replaygain 选项（自己读标签，115 也有效）；VLC 用 audio-replay-gain-mode。默认「按曲目」。老曲库要「重新读取标签」才有增益值（MPV 不受影响）。
- 淡入淡出：系统解码在 AVAudioMix 里做音量斜坡；MPV / VLC 用定时器（0.1 秒）调音量。默认关闭。

## 1.23.7：音乐首页 Cover Flow（未真机验证）
- MusicHome.swift MusicCoverFlow：LazyHStack 负间距叠放，visualEffect 按离中心距离做偏移 + 62° 旋转 + 缩放，zIndex 按离当前项的序号差；倒影是翻转后裁剪的封面加渐变遮罩；只有中间那张是 NavigationLink。

## 1.23.8：专辑 / 歌手页毛玻璃背景（未真机验证）
- MusicPages.swift MusicFrost + CoverBlur：onScrollGeometryChange 取滚动量，80–340pt 之间把预模糊封面（96px、sigma 5、压暗 35%）淡入；不用实时 material。

## 1.23.9：撤回 1.23.8 毛玻璃背景
- 用户 2026-12-05 02:52 说专辑/歌手页现在已经是毛玻璃效果，不用改；MusicFrost / CoverBlur 已删除，背景恢复原样。

## 1.23.10：音乐搜索
- 音乐页（MusicHomeView）去掉 `.searchable`。
- `MusicPresence.pages`：音乐页和 MusicRouteView 用 `MusicPageMark` 登记。RootView 在 tab≠4 时据此更新 `searchMusic`，媒体库停在音乐页面时，右下角搜索标签换成 `MusicSearchView`（MusicSearch.swift），只搜音乐库：歌手、专辑、歌曲（前 300）、有声书/播客/环境音。防抖 250ms。
- 未编译、未真机验证。

## 1.23.11：收藏卡片加入口
- MusicHomeSections 新参数 openTab；收藏卡片里「我喜欢的」后面加 专辑(0)/歌手(1)/歌单(4)/文件夹(3) 方块，点了切 MusicHomeView 的 tab。顶部分段标签保留。
- 未编译、未真机验证。

## 1.23.12：去掉顶部分段标签
- MusicHomeView 去掉 Picker；tab≠5 时顶部显示「‹ 主页 + 标题」。收藏卡片加 歌曲(2) 入口。
- 未真机验证。

## 1.23.13：长按删除 / 多选 / 新刮削界面
- MusicDelete.swift：`MusicDeleteCenter`（全局确认弹窗 + 结果）、`MusicDeleteHost`（挂在 RootView、NowPlaying sheet、goto sheet、队列 sheet）、`MusicSelect`（行的多选状态）。复用 1.23.4 的 deleteGroups / deleteSourceFiles / MusicSelectBar。
- TrackMenu 新参数 onSelect（显示「多选」），末尾加「删除歌曲（源文件）…」（电台不显示）。TrackRow / MusicCardRow 新参数 select。
- 多选：MusicAlbumView、MusicArtistView（歌曲行 + 专辑方块，"album:"+id）、MusicArtistSongsView、音乐页歌曲列表和专辑网格。
- MusicScrapeSheet 重写：开关存 UserDefaults `music.scrape.*`；自动刮削只用 confident 结果；MusicScrapeResults 列 LRCLIB 搜索（`MusicOnline.lrclibSearch`）、自定义歌词 API（`customLyricsHit`）、Apple Music / MusicBrainz（limit 可调）。applyScrape 新参数 `meta:`（false 时只换封面）。`MusicPlayer.setLyrics` 写歌词缓存并即时替换。
- 未编译、未真机验证。

## 1.23.16：有声书
- Audiobook.swift：BookPrefs（Music/books.json：intro/outro/pinned/archived/hidden/asMusic + 书签 marks）、BookStats、BookMenu、BookEditSheet（MusicStore.editBook，改 key 时迁移 BookPrefs / MusicResume.last，renamedBooks 让打开的页面跟过去）、BookCoverPhotoPicker、BookInfoSheet、AudiobookHome（MusicHomeView 在 kind == .audiobook 且没搜索时用）、MusicNowPlayingRoot（有声书/播客 → AudiobookNowPlayingView）、BookTocSheet、TranscriptJob/TranscriptSheet。
- MusicPlayer：bookRate（只对有声书/播客生效，AV defaultRate / MPV speed / VLC rate）、睡眠定时 sleepAt / sleepChapterEnd（本章完：upcomingIndex 返回 nil 不预载，next(auto:) 后暂停）、片头 pendingSeek=intro、片尾 outroTick。
- MusicStore：kind(of:) 看 BookPrefs.asMusic；build 过滤 hiddenKeys；bookify / volumeNumber：有声书第一层子文件夹 = 一本书，季文件夹 → disc；commitTags 和重扫保留书的归组。旧库需要重新扫描一次才会合并。
- 未编译、未真机验证。

## 1.23.17
- MusicStore.continueTags(kind) / readTags(book:)，tagPass 加 only 参数；BookTagRefresh（有声书首页下拉）；bookify 识别库文件夹本身就是书（isVolumeDir）。AudiobookNowPlayingView 去掉 ScrollView，封面边长按屏高算，背景 MusicCoverFill blur。未编译、未真机验证。

## 1.23.24 音乐 ⇄ 有声书标记（未真机验证）
- BookPrefs.Book 加 asBook；MusicStore.kind(of:)：有声书文件夹里 asMusic → 音乐；音乐文件夹里 asBook → 有声书。按 albumKey 整张/整本移动。
- KindMarkButton（Audiobook.swift）：TrackMenu（音乐长按单曲/专辑、专辑页右上角）、BookMenu（有声书长按书、书页右上角）、有声书单集长按都有。
- 有声书单集长按「编辑标签」：TrackEditSheet → MusicStore.editTrack（标题/演播，metaManual）。
- Book 自定义 init(from:) 用 decodeIfPresent，旧 books.json 不丢设置。
- 互串修复：MusicStore.ownerMap() 同一 track id 出现在多个文件夹时只算最深的那个（dir.path 层数，「全部」= 0）；crawl 跳过已单独加入音乐库的子文件夹（childFolderDirIds）。旧数据靠 ownerMap 立即生效，父文件夹重扫后重复记录消失。

## 1.23.25 歌手页 / 歌词全屏（未真机验证）
- MusicArtistView 重写：CoverTint.vivid 背景，hero 用最新专辑封面（没有歌手照片来源），tabs = 热门/常听歌曲、专辑(>6 首)、单曲/EP(≤6 首)，歌曲列表 30 首起、「显示更多」+50。
- NowPlayingView：showLyrics 时 presentationBackground 换成封面大图（上半屏，渐隐）+ vivid 渐变，强制深色；chrome/chromeTick 控制控制区 4 秒收起。LyricsPane(big:onActivity:)：大字、距离淡化 + blur（最多 2.8），手动滑动 3 秒内不糊不跟随。

## 1.23.26 MV（未真机验证）
- MusicVideos.swift：parseMV（文件名「歌手 - 歌名」优先，去掉 [MV]/(Official Video)/1080P 等括号）、mvs(artist:)（合唱名单拆分匹配）、allMVs、playMV（PlaybackRouter，先暂停 MusicPlayer）、MusicMVTile / MusicMVGrid。
- Music.swift：@Published mvs 存 Music/mvs.json；crawl 返回 (tracks, mvs)，只在 kind == .music 的文件夹收视频（跳过 iso/strm/vob）；scan 合并保留已读标签；mvTagPass 只读 mp4/m4v/mov 的歌名/歌手/年份/时长；removeFolder 同时删 MV。Emby/Jellyfin 暂不收 MV。
- 入口：歌手页分段「音乐视频」(tab 3)；音乐主页收藏卡片「MV」(MusicView tab 6)。

## 1.23.27 音乐/有声书归属修正（未真机验证）
- ownerMap：同一文件在多个音乐库文件夹里时归文件数最少的（里层），一样多再比层级。
- bookify：书的作者只从文件夹名推断（用去掉文件名的 plain 副本调 parse）。

## 1.23.28 长按不乱跳 / 音乐长按编辑 / 逐句文字稿（未真机验证）
- **锁定规则**：带 contextMenu / Menu 的页面不能观察每秒变化的东西。播放进度在 MusicClock（MusicClock.swift），MusicPlayer.elapsed 只是转发；要显示进度用 MusicClockView 包住那一小块。MusicResume.items/last 不再 @Published，定时保存 quiet。
- MusicEdit.swift：MusicEditCenter/MusicEditHost（挂在 App 根、播放页 sheet 和几个嵌套 sheet 上）、MusicAlbumMenu、MusicAlbumEditSheet（复用 editBook）、MusicTrackEditSheet（editMusicTrack）。TrackMenu 单曲加编辑标签 / 刮削音乐。
- 文字稿：TranscriptJob.recognize 返回词段（timestamp），sentences() 按标点/停顿/40 字拆句；30 秒一段；90 秒超时；失败重试一次。TranscriptFollowView 逐句高亮跟随。

## 1.23.29 补全分类不再每次重跑（未真机验证）
- Library.enrich：genres 空也写 []；详情取不到的记 enrich.failed（7 天）。

## 1.23.30（未真机验证）
- AutoScan.swift：自动扫描（UserDefaults autoscan.minutes / autoscan.last），不含 115。用户 12-06 明确要求，属于「启动不自动扫描」规则的例外：启动 10 分钟内仍不扫。
- Library.enrichOnDetail：详情页进入时对 enrich.failed 里的片子取一次详情（enrich.detailTried 记录）。
- 书架 4 列；有声书封面点按→文字稿；歌词页进入即隐藏控制区。

## 1.23.31（未真机验证）
- 歌词页：顶部留空给封面，不自动收起控制区；刮削统一叫「刮削元数据」；歌手页分段条用 .glass。

## 1.23.32（未真机验证）
- NowPlayingView：showLyrics 时 chrome=false；顶部留 46%（有控制区时 30%）给封面；普通模式背景放大封面毛玻璃。

## 1.23.33 专辑归并（未真机验证）
- MusicGrouping.swift：`MusicGrouping.compute` 只算「音乐」类型文件夹的歌；结果写进 MusicTrack.groupKey/groupArtist/groupTitle/groupAuto。`albumKey` = groupKey ?? legacyAlbumKey（旧公式），所以有声书 / 未归并的歌行为不变。
- `MusicStore.applyGrouping(before:)` 在：启动读盘后、扫描合并后、commitTags 后、editBook / editMusicTrack 后调用；旧 key→新 key 迁移 BookPrefs（migrate，开关取 OR）和 MusicResume.moveBook。
- 子文件夹：crawl 时写 `t.dir = dirKey(names)`（去掉末层 CD1/Disc）。旧数据没有 dir，按「音乐库文件夹 + 专辑名」归并，重扫一次后精确。
- 手动合并：MusicView 专辑多选 → MusicSelectBar「合并为一张」→ `mergeAlbums`，按 groupAuto 记在 UserDefaults `music.albumMerge`。
- 老编码：FileTags.legacyEnc / legacyRaw，commitTags 按文件夹多数编码 `redecode`。
- inferAlbumArtists 已不再调用（被 compute 的专辑艺人规则取代）。

## 1.23.34 厂牌分类补全（未真机验证，未出包）
- `TMDB.studios(id:tv:)`（Metadata.swift extension）只取 networks / production_companies / belongs_to_collection，不走缓存。
- `LibraryStore.backfillStudios()`：enrich() 结束后触发；目标 = tmdbId>0 且无 net: 且无 #net1；失败记 UserDefaults `studios.failed`。只请求 TMDB。
- Emby：列表请求加 `Studios` 字段，存 `RemoteFile.meta["studios"]`（| 分隔）；`Groupings.nets(i)` 合并 keywords 与 studios。旧 Emby 条目需重扫该源才有 studios。
- `Groupings.refreshCollections`：items 变化 3 秒防抖；合集内（库里有的）过半归 迪斯尼/尼克/CN → 整个合集归它（在 autoDisney 之前判断，BL/短剧之后）。
- 布偶：title/originalTitle/collectionName 含 muppet，或中文「布偶」+ Jim Henson 出品 → 迪斯尼；fraggle/sesame/芝麻街排除。

## 1.23.35 移除音乐连带清理（未真机验证）
- MusicStore.removeFolders / removeSource（SourceStore.remove 调用）/ purgeOrphans（启动时，SourceStore.restored 为 true 才执行）。都走 purgeDeleted 清缓存、封面、歌词、收藏。

## 1.23.36 播客 + 漫威（未真机验证）
- 播客：PodcastStore（Music/podcasts.json，sid 5A1D…B0D0），iTunes Search API 搜索，RSSParser 解析，MusicKindChips 加 podcast 标签，MusicRoute.podcast，MusicPlayer.loadPodcast；kind(of:) 对播客返回 .podcast（记进度、倍速）。MusicKind.folderKinds 去掉播客。
- 漫威：Groupings.Category.marvel / Studio.marvel / autoMarvel，logo-marvel 资源，排在迪斯尼前。

## 1.23.37 CN卡通电视剧子分类（未真机验证，未出包）
- Studio.cn.subs 加 .tv；studioSub 去掉 CN 专用分支，走通用规则（动画剧→动画，真人剧→电视剧）。
- 1.23.37 另含：百合/LGBTQ 归 BL（autoBL 扩充 blKeywords、blServerTags、lilyFolderRegex；TMDB.studios 带 append keywords，backfillStudios 以 #kw1 标记重补一次；Emby 列表 Fields 加 Genres,Tags 存 meta["genres"]，旧条目需重扫该源）。

## 1.23.38 长按菜单锁（未真机验证）
- MenuGate.swift（合并了 HomeView 里原来的首页 MenuGate）：opened/closed 计数 + 40 秒保险解锁；after/post 排队；waitClosed 给后台任务用；busy/pending/flushSoon 兼容首页。
- 新代码一律用 .lockedContextMenu，不要直接写 .contextMenu。
- 1.23.38 另含边扫边出现：publish 不再 staging（ready 恒 true）；publisher 4/8/15 秒；visibleIds（PosterTile onAppear）优先匹配；rescanDir 期间 liveMergeDir 每 5 秒原地合并（只增改，删除仍在扫完后）。全量 buildItems 仍在后台线程每次重建，没做到按文件夹增量。

## 1.23.39 详情页（未真机验证）
- TMDB 详情落盘 + TMDB.cachedDetails / detailsId；PosterTone.prime/applyCached（Caches/poster-tone）；LogoImage；MediaEngine.mediaInfo()（MPV）→ MediaInfoStore.record；115 不 VLC 探测。Emby MediaStreams 写媒体信息还没做。

## 1.23.40 音乐收藏归类与中文（未真机验证）
- FolderFavorites.musicKind：文件夹名含「有声书/有声小说/广播剧/audiobook」→有声书，含「音乐/music」（排除音乐剧/musical）→音乐。toggle 对这些文件夹改为加/移 MusicStore，返回提示文字；contains 查 MusicStore。FavoriteSourcesView .task 调 migrateMusic 迁移旧收藏。同步来的收藏跳过这类文件夹。
- Info.plist：CFBundleDevelopmentRegion/CFBundleLocalizations=zh-Hans；project.yml developmentLanguage zh-Hans。ZhEditButton 替换全部 EditButton。
- MenuFreeze（MenuGate.swift）：lockedContextMenu 的内容包在 Equatable 里，MenuGate.frozen 为真时 == 返回 true，海报格子重绘时菜单不重建。CategoryMenuItems(flat) 菜单开着时不响应 categoryChanged。
- Studio.subs：disney/nick/cn/marvel 都是 [.movie, .animeMovie, .anime, .tv]；漫威自动子分类改走通用规则（动画剧→动画）。

## 1.23.41 最近更新横版卡片（未真机验证）
- HomeView.wideRow + WideTile：backdrop 优先（EpisodeThumb，没有就海报模糊垫底），宽 200（iPad 280），标题下「年份 · 类型」。
- 品牌入口（Brands.swift + HomeView）：Category / Studio 新增 muppets、snoopy、netflix、hbo、dc、dreamworks、ghibli；Studio.brands 为首页顺序；Groupings.autoBrand 按 布偶>史努比>漫威>DC>尼克>CN>迪斯尼>梦工厂>吉卜力>Netflix>HBO 判断；合集投票改用 autoBrand。HomeShelves.brands 取代 marvel/disney/nick/cn 四个数组；ShelfRoute.brand → BrandPageView。HeroCarousel 新参数 underStatusBar。新 logo 资源 logo-muppets/snoopy/netflix/hbo/dc/dreamworks/ghibli（Wikimedia，HBO/梦工厂/吉卜力已转白色）。

## 1.23.42（未真机验证）
- BrandPageView：logo 改为 ToolbarItem(.principal)，HeroCarousel 恢复 underStatusBar，ScrollView ignoresSafeArea(top)。

## 1.23.43（未真机验证）
- WideTile 宽 168（iPad 240）；brandRow 移到 wideRow 正下方。

## 1.23.44（未真机验证）
- Category/Studio 新增 disneyplus；autoBrand：CN 之后先判 Disney+ 真人剧（isTV 且非动画），再迪斯尼；平台段 Disney+ 在 Netflix 前。资源 logo-disneyplus。
- 电视剧地区：Groupings.TVRegion / tvRegion / setTVRegion（lib.tvregion）、region(_:title:)、TVRegionMenuItems。豆瓣制片国家与 Emby ProductionLocations 目前没存，未接入。

## 1.23.45（未真机验证）
- Brands.swift ShortDramaLogoCard + DiagonalBand；HomeView.brandRow 最前加入口 → ShelfRoute.short。

## 1.23.46（未真机验证）
- Library.keyInfo/titleKey/canMerge：mergeDuplicateShows 按簇合并，canMerge 不通过就各自成条；buildItems 的 matchedByFile 继承也要 canMerge。已经被合并的老条目要等该文件夹重建（详情页下拉重新扫描 / 全盘重新扫描）才会拆开。
- 同名无年份的动画剧与真人剧（键都是 tv:片名）仍会在 buildItems 分到同一组，未处理。
- BrowseTarget.music；FolderFavorites.toggle/contains(music:)；根目录收藏不再 addRoot；MusicDirs（Music.swift，folders didSet 更新）在 ScanScheduler 两处跳过音乐库文件夹。

## 1.23.47（未真机验证）
- MatchScore.swift：MatchHint（anime 线索、本地季→最大集号）、MatchScore（accept 50 / pending 28；titleScore、score、structureScore）、MatchOutcome、PendingMatches（UserDefaults lib.pendingMatches）、Bangumi（api.bgm.tv legacy search）。
- Metadata.swift：TMDB.search(title:year:tv:hint:) → MatchOutcome；旧签名保留（空 hint）。candidates() 取前 10 + popularity；tvStructure() 取 /tv/{id} 分季集数（内存缓存）。缓存键前缀 v2|，含 hint.tag。
- Douban.suggest()：subject_suggest 取中文名 / sub_title / 年份。
- Library.swift：matchHint()（路径关键词 → 同文件夹投票，siblingStats 30 秒重算）、folderKeys()、pendingCount/refreshPending；lookup 带 hint，pending 写入 PendingMatches；applyMatch 清除 pending。
- PendingMatchView.swift：首页 ⋯ 「待确认匹配（N）」。
- 已匹配错的旧条目不会自动重配，需在编辑信息里改或重扫后重新匹配。
- 音乐封面（同 1.23.47）：MusicTrack.coverFolder 标记文件夹猜的封面；merge 时标签封面可替换它；tagPass 对它也取内嵌封面；MusicStore.dropMixedFolderCovers 在 commitTags 和启动时清掉同一子文件夹里被 ≥2 个专辑共用的猜测封面。
- 长按菜单（同 1.23.47）：lockedContextMenu 外层再包一层 MenuFreeze(.equatable)，菜单开着时整个格子不重绘，UIKit 菜单不再被更新而滚回顶部。**锁定（用户 2026-12-07 要求）：MenuGate.swift / lockedContextMenu 机制不要改，新长按菜单一律用 .lockedContextMenu。**
- 音乐菜单（同 1.23.47）：TrackMenu 分 6 组固定顺序，MusicAlbumMenu 只是 TrackMenu(album:)；新增菜单项按这个顺序放。
- 选择目录（同 1.23.47）：DriveFolderPicker.swift；SourceEditor.save 对还没选过目录的网盘弹出；AddedSourcesView 长按/左滑「选择目录」；FolderFavorites.setVideo 直接设影视收藏。未真机验证。
- 1.23.47 已出包（CI 47679888345，5995708）。

## 1.23.48 文件夹类型（未真机验证，未出包）
- FolderTypes.swift：FolderVideoType、FolderRule（type + brand，UserDefaults lib.folderRules，键 来源uuid:名字路径，路径与 dirPath / coverPath 一致，子文件夹继承）、FolderRules（category / studioSub / blSub / forcedTV / set+rematch）、FolderTypeChip。
- Groupings.category = 手动 ?? FolderRules.category ?? auto；disneySub / studioSub / blSub 也先看文件夹规则。Library 两处 TMDB.search 的 tv 用 FolderRules.forcedTV。
- SourcesView FolderView：trailing() = 胶囊 + 星；文件和子文件夹在收藏里显示实心星（继承）；音乐文件夹里的继承星点了只提示。
- FavoriteSourcesView 收 .showSourcesSection 切分段并回根。DriveFolderPicker 的 PickKind 改为 .video(FolderRule) / .music。

## 1.23.49 歌手别名（未真机验证，未出包）
- MusicArtistAlias.swift：ArtistAlias（music.artistAlias 别名小写→主名；manual/block/looked 列表）。build() 里 music 专辑 artist 用 canon；mvs(artist:) 按全部别名；MusicArtistData.albums 和 MusicArtistView 用 canon；歌手页 ⋯ 合并/拆开（ArtistMergeSheet）。tracks didSet 触发 scheduleAuto（20 秒防抖）。

## 1.23.50（未真机验证）
- 音乐分流：Library.rescanDir(music:) 先查 MusicStore.owner，音乐库文件夹交给 MusicStore.scan；MusicStore.activeKind + showsNote(kind) 控制提示只在对应页。SourcesView.folderLibraryActions / folderActions 分组，音乐文件夹不出「添加到媒体库」「只扫新增」「编辑匹配」。
- 字幕：MediaInfoStore.info 内封+外挂合并；EngineChooser.mode 有 sidecar 时 .other；PlayRequest.forceMPV；PlayerController.addSubFile（AV 时带 carrySubs 切 MPV）；CloudSubPicker（从扫描快照找父目录，ScanCenter.browse 列目录）。
- 菜单：详情页 ⋯ 顺序 版本播放→观看状态（单项）→编辑信息/移到分类→重新扫描/NFO→下载/分享→移除。

## 1.23.51（未真机验证）
- 首页去掉「短剧漫剧」货架，入口只留顶部品牌行。

## 1.23.52（未真机验证）
- ArtistAlias.runAuto 改为并查集：本机 norm（繁→简、去标点）+ parts（括号拆名）；联网 artistId（music.artistAliasIds，名字须对上），每次最多 150 个、间隔 3 秒。手动合并/拆开仍优先。

## 1.23.53（240，未真机验证）
- 音乐专辑系列（MusicSeries.swift）：专辑名末尾 Pt./Part/Vol./EP./No./#/第N期（集弹辑）/N회 视为期数，前面的 Season N/시즌 N/S N/第N季/末尾单个数字 2–9 视为季数；去掉后的名字归一（繁简、大小写、去标点）相同即一个系列，「xx - 名字」按后半段也能并。至少两张且至少两张带标记才合并（只有末尾数字的需另有一张带标记或两种季数）。
- 专辑格子用 MusicSeriesIndex.items，系列放在第一张原位置；搜索、多选时不合并。路由 MusicRoute.series → MusicSeriesView（按季分区，播放整个系列/随机）。
- ⋯ 菜单 Toggle「分期专辑合成系列」（music.series，默认开）、「恢复已拆开的系列」；长按系列/系列页 ⋯「不合并这个系列」（music.seriesOff）。RoundIcon 改为 internal。
- 风险：末尾数字当季数可能误判；「 - 」后半段合并可能把不同歌手同名系列并到一起。

## 1.23.54（241，未真机验证）
- DisneySub 新增 variety/talk/doc/kids；11 个品牌 subs = 电影/动画电影/动画/剧集(tv)/综艺真人秀/脱口秀/纪录片/少儿（短剧品牌不变）。Studio.subName：tv 在品牌里显示「剧集」。
- Groupings.tvKind：tv 再按 genres+dbGenres 判 少儿>纪录>脱口秀>真人秀/综艺>剧集；手动设置（lib.*sub）优先不再细分。FolderRules.studioSub：综艺→variety，纪录片(剧)→doc。
- BrandPageView 行：电影/动画电影按 collectionId 合并（BrandEntry，至少两部，MetaPrefs.movieSeries）。ItemGridView groupCollections 也接受「xx · 电影」「xx · 动画电影」标题。
- regionTabs/region(title:)：「xx · 剧集」走主页电视剧地区规则（tvRegion）；全部页和品牌行长按加 TVRegionMenuItems。
- 风险：类型标签缺失的剧都留在剧集；手动设成「电视剧」的老设置不细分。

## 1.23.55（242，未真机验证）
- 短剧入口：ShortDramaLogoCard 改用 Assets `brand-duanju`（用户提供的深色底 红果/渐变图标图，透明圆角已填成 #141417），scaledToFill 铺满 136×76，去掉「短剧」胶囊字；仍排最前，点进「短剧漫剧」。DiagonalBand 保留未用。
- 对比度：Brands.swift 新增 `Studio.cardBg`（首页卡片底色，专属页顶部仍用 tint）和 `cardWhite`（字标改白色剪影，renderingMode(.template)）。尼克：橙底白字；DC：蓝底白字；Netflix：黑底红字（原 logo）；布偶：原蓝黄字压绿底，改白字。CN、漫威 logo 是不透明整图，不能剪影，保持原样；其余本来就是白字。

## 1.23.56（243，未真机验证）
- 修：1.23.48 起 `Groupings.category` 是 手动 ?? FolderRules.category ?? 自动，而 FolderRules.category 在只设类型时返回 type.category，于是设了类型的文件夹里的片全丢了品牌（用户录屏：logo 排少了布偶）。现在：手动 > 文件夹归属 > （文件夹类型时）自动识别出的品牌 > 文件夹类型 > 自动。类型为「短剧」时不认品牌。FolderRules.category 本身未改（现已无调用方）。

## 1.23.57（244，未真机验证）
- Player.swift trackPanel：ZStack(alignment: .trailing)，横屏宽 240 / 竖屏 min(w-32, 250)，高 ≤ 0.7 屏，右边距 16/12，动画从右边缘长出（panelAnchor 固定 x 1.05,y 0.5）。navRow / line 字号 15→13、副字 11→10、行高 44→36；pageHeader、sectionTitle、moreRow、更多设置标题同步缩小。panelHeight：字幕 400、音轨 44+38n、更多 200。
- 字幕：根列表的「内封字幕」「外挂字幕」两项合成一项「字幕」（Page.embedded，列出 allTracks，末尾带导入项）。Page.external 保留但无入口。副字幕页仍分内封/外挂（数据来源不同）。
- CloudSubPicker：「上一层」同一行右侧加放大镜，展开 TextField，按名字筛当前文件夹的文件夹和字幕文件；进出文件夹清空搜索；不发额外网盘请求（115 风控）。

## 1.23.58（245，未真机验证）
- 新增 LockedMenu.swift：点按 Menu 的锁定版，接口同 Menu（content/label、"标题"、"标题"+systemImage），内容当场生成（非逃逸）。打开时 MenuGate.opened()，关闭 closed()，外层和内容各包 MenuFreeze。MenuGate.swift / lockedContextMenu 未改。
- 全部 `Menu {` / `Menu("…")` 替换为 LockedMenu（含长按菜单里的子菜单）。以后新加点按菜单一律用 LockedMenu。
- 风险：依赖 Menu 内容 onAppear 在菜单打开时才触发（iOS 17+ 行为）；若提前触发，MenuGate 会锁住刷新直到 40 秒看门狗。

## 1.23.59（246，未真机验证）
- 「重新读取标签」加进 TrackMenu 第④组末尾和 BookMenu 编辑组；新 MusicStore.readTags(tracks:title:)（readTags(book:) 改为调用它）。结果显示在 lastResult 提示条。

## 1.23.60（247，未真机验证）
- AddSourceSheet.swift：.openSourceManager 和空状态按钮改为弹出 sheet（presentationBackground ultraThinMaterial，卡片 .glass）。选来源后先收起面板，0.45 秒后弹 SourceEditor；「已添加的网盘」push SourceRoute.added。SourceKind.addHint 为每行小字。SourceManagerView 保留但不再从 ＋ 进入。

## 1.23.61（248，未真机验证）
- Groupings.category：FolderRule.brand 存在时，若 autoCategory 是 ipCategories（布偶/史努比/漫威/DC）且文件夹归属不是 IP，返回 IP。推测布偶在归属迪斯尼的文件夹里；若仍缺，需查是否被手动 categoryOverride 或识别不到 muppet 关键词。

## 1.23.62（249，未真机验证）
- MusicRegion.swift：MusicRegion / MusicCSub / RegionTag（代码 "cpop.cantonese"）；RegionGuess（流派关键词、路径关键词、文字脚本）；MusicRegions（@MainActor，byTrack 存 Application Support/music-regions.json，手动 UserDefaults music.region.artist / music.region.album）；RegionCompute.run 在 Task.detached 里算，MusicStore.tracks didSet 和别名表变化时防抖 2 秒重算。
- 按歌手（ArtistAlias.canon 小写）投票：流派标签 > 路径 > 文字（歌手名 3 票，专辑/歌名 1 票；有假名即 J-Pop）> music.artistGenre（ArtistAlias.artistId 查询时顺带存的 primaryGenreName，不额外联网）> 拉丁默认欧美 / 其他。专辑过半流派标签、单曲流派标签可覆盖歌手（歌手手动设过则不覆盖）。
- MusicTrack.genre（新字段，旧数据需「重新读取标签」才有）；FileTags.genre；TagLibBridge genre。
- UI：MusicHomeSections 插入 MusicRegionRow（在听歌排行前）；MusicRoute.region → MusicRegionView；TrackMenu 专辑组、歌手页 ⋯ 加 RegionPickMenu。
- 同包另含封面匹配（MusicCoverSearch.swift，取代 MusicView 里旧 CoverPickerView）：cleanArtist（「X - Y」Y 像专辑名取 X，MusicStore.build 的专辑歌手和地区分类也用它）、cleanAlbum、wanted/artistOK（别名+简繁），自定义接口（核对不了歌手，排后）+ iTunes(cn/us/jp) + Deezer + MusicBrainz→CAA front-500，最多 6；无结果时前 3 首 iTunes song 原专辑；<3 张时 Deezer 歌手照片；GenCoverArt 生成封面（MusicCover gen: 参数，无封面专辑默认显示）；PhotosPicker；同文件夹图片按 MusicTrack.dir 逐级列（115 跳过）。只在打开选择封面时联网。
- Player/ci/build-local.sh + BUILD-LOCAL.md：本地 Mac 出包（照搬 build-player.yml），输出 ~/Desktop/HarkPlayer-<版本>-unsigned.ipa。用户 2026-12-07：下一包起用本地 Mac 出（Actions 本月额度将尽）。
- 1.23.62 已出包交付（CI 47737400983 成功，Actions 已关）。

## 1.23.63（250，未真机验证，未出包）
- 发烫/卡：cpu_resource（12-07 13:00、17:29）最重栈为 snapshotFound → assembleAll → assemble → LocalArt.tag；18:57 后台退出被 watchdog 杀（thermal serious），栈在主线程 Groupings.refreshCollections → autoBrand → autoSnoopy。20:06 Jetsam 不是本 app。
- 改：LocalNFO.swift 新增 LocalArt.Prep / prepare(dirs:) / tag(_:prep:metadata:)，assemble 每文件夹 prepare 一次；Groupings.computeCollections（后台）+ applyCollections（主线程），Library.scheduleCollections 扫描中 20 秒防抖。

## 1.23.64（251，未真机验证，未出包）
- 启动白屏 5–6 秒（用户录屏 21:28）：LibraryStore.init 主线程同步解码 library.json。改后台 readSnapshot；`loaded` 前 save() 只记 saveWanted；enrich/scan/scanNewOnly/rescanDir/refreshOnlineData/backfillStudios/enrichDouban、LibrarySync.pullAll 先 waitLoaded，pushDue 要求 loaded。HomeView 未 loaded 显示 HomeSkeleton，loaded 后 rebuild。启动画面：Support/Info.plist UILaunchScreen（LaunchBG 色 = HomeStyle.bg，LaunchLogo = 圆角图标），去掉 INFOPLIST_KEY_UILaunchScreen_Generation。
- 音乐专辑并错 / 歌手错（IMG_4962 IU 两张并成一张、录屏 YOU 前往专辑跳到무한도전）：根因（代码推断）MusicStore.applyTags 把播放时读到的专辑/歌手抄给同 albumKey 且未读标签的歌，散装文件夹整组被改；且不重算分组。已改。已污染的数据需对文件夹「重新读取标签」。
- MusicTrackEditSheet 补字段；editMusicTrack 新参数（albumArtist/year/disc/genre，0/空 = 清除）。
- 未处理：编辑/刮削 sheet 在播放页有多个 MusicEditHost 同时监听，可能闪一下重弹。

## 1.23.65（252，未真机验证，未出包）
- 音乐首页改版，全在 MusicHome.swift（MusicAccent、RecentAlbumSort、MusicHomeSections、MusicCoverFlow、MusicChartSection、MusicRecentAlbumsView）。迷你条：MiniPlayerBar 新增 compact，iOS 26.1 附件位按 tabViewBottomAccessoryPlacement == .inline 切换（MusicExtras.swift MusicAccessoryBar）。
- 噪点封面：MusicCoverCache.looksLikeNoise 取中心 32×32 原始像素，相邻亮度差均值 > 60 视为坏图（阈值为估计，可能误伤高细节封面）。
- 收藏卡不再列出每个歌单的方块（入口改「歌单」）。
- 1.23.65 同包另含增量扫描（未真机验证）：
  - 音乐（Music.swift）：MusicScanMode(.newOnly/.full)、MusicScanTally、MusicFolder.stamps、fileChanged、crawl 返回 stamps/skipped；MusicUserData.remap 迁移 id。文件夹时间只信本机（reliableDirTime）。完整重扫 = tagPass(force:true)，靠 merge 的 metaManual/coverManual 保护手动修改；地区手动分类不在扫描里改。
  - 影视（Library.swift / ScanScheduler.swift）：scanNewOnly(include115:) 含 115；scanFullExcept115()；ScanCenter.snapshotOnly 让跳过的源只用快照（修了旧 skip115 会把 115 的片从片库拿掉的隐患）；CrawlRun.newOnlyMustList：末级文件夹 depth>0 且上层给了 mtime，时间没变不列；115 串行 1 worker。
  - 没做「按修改时间倒序分页、遇到已知文件即停」：115 一页 1000 条，绝大多数文件夹一次请求就列完，早停省不了请求，且会漏掉删除。
  - 风险：115 文件夹 te 是否随子项增删更新未验证；若不更新，新放进末级文件夹的片在只扫新增里看不到（全盘重扫也不含 115，需要在文件源里手动扫）。本机 / WebDAV 的文件 id 是路径，移动后影视进度不跟随（音乐按大小+时间迁移）。Provider 新增 meta 会让旧 RemoteFile 比较不相等，片库按 id 比，应无影响。
