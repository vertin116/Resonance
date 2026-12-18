# 架构与边界

## 0.7.1 · 隔离与恢复

RootView 拥有 ImportModel，切换时仅更新对应 NavigationStack 的标识。文件和任务不依赖子页存活。外部书签、应用内暂存与任务日志仅在活动库本地管理，不随逻辑备份导出。任务先保存计划 UUID，再启动有界 TaskGroup。每个 worker 只接触 URL、值类型标签和独立的标记目录。主执行器按输入顺序提交，成功后批量发布，失败回滚整批。启动时仅回收有标记且不在库内的目录。无 Schema 变更。

内容摘要、歌手、专辑索引按需建立，删除及标签修改时失效。队列修改后才重新编码完整队列，普通播放进度检查点仅写秒数。调整待播列表时核对快照与当前条目身份，旧的拖动无法覆盖已发生的切歌。歌词显示投影不写入版本库。

## 0.7.0 · 展示状态

RootView 在展开时应用用户选择的 StageLayout。缺省沿用 vinyl 和 showLyrics，保存的布局只写展示键。LibraryTheme 在当前封面变化时按需查询 PaletteCache。actor 在 UI 之外绘制 32×32 缩略样本，按量化颜色和饱和度统计主色，另取不同色簇与高彩度色。键包含 UUID、URL、修订和种子，最多 96 组，满后移除一组。播放器、频谱和主题共享缓存。原 ArtworkStore 按目标像素和修订合并并发解码，保留 40 MiB 成本限制。

LibraryView 从现有内存曲目做本地筛选，180 ms 防抖。专辑按行生成单元，列表可见范围才实例化封面。不改变 LibraryV2、存储位置、音频引擎、Tap、队列、歌词解析、翻译存储与备份格式。仅回环上传测试使用临时内存 ModelConfiguration，媒体和歌词仍实写测试目录。线上初始化默认使用磁盘，迁移和持久化测试继续使用真实文件。

## 0.6.0 · 单 AVPlayer 信号链

[引擎选型](ENGINE-0.6.0.md)。音效默认旁路。启用时从原文件解析增益信息，在实际播放资产的音轨安装 Tap，只有队列协调器能切换曲目。异步完成核对代次。SignalProcessor 和 Tap 各持一个引用，finalize 和 Swift deinit 各自释放。处理回调只调用系统取样与有界数值运算，固定双声道、每声道十节，预分配状态和环形采样。参数由控制侧发布，回调若遇写入则沿用上一快照，不等锁。修改后用约 25 ms 插值过渡。没有预读限幅器或人为追加的歌词补偿。

两类 EQ 互斥。按当前处理率计算二阶节和频响，超过奈奎斯特频率直接旁路。声道混合、前级与响度线性增益、均衡级、平衡、可选软饱和依次处理。峰值和 RMS 属于当前处理块。分析页可见且播放时采集环形样本，UI 侧限频执行 vDSP FFT。睡眠任务依赖 ContinuousClock 或当前曲目结束事件，系统挂起时无法保证准时执行。

SwiftData 无变更。音效配置与预设使用本机 UserDefaults，响度分析结果为每首媒体目录的 loudness.v1，可重新生成。旧库、歌词版本与校准格式不变。旧备份协议不包含这些新增偏好和扫描缓存。

## 0.5.1 · 同步和版本隔离

AudioPlaybackEngine.mediaTime 读取 AVPlayer.currentTime，seek 期间冻结在跳转前采样。timeControlStatus 变化重新采样，操作令牌和播放器代次过滤迟到回调。进度显示仍有低频检查。LyricReader 以真实媒体时间二分定位，16 ms 是请求检查间隔。活动词的 TimelineView 请求 1/60 秒最短间隔，每次重新读媒体时间。没有按帧累加。跳转清理手动跟随状态并禁用定位动画，普通滚动不控制高亮。

LyricsBook 新增可选 calibrations。每首歌独立目录中以歌词 UUID 与原文 SHA-256 为键，旧书缺字段时保持原值。备份自动包含歌词书，设备偏移保留在本机。原始标签 t，文件和旧版编辑偏移 F，缩放 s，行平移 r，单曲提前 A，全局提前 G，输出提前 D。目标媒体秒为 (t − F) × s + r − A − G − D。显示文档将行、词和和声映射到 t × s + r，文档 offset 为 F × s + A。点行跳转执行逆向换算。双点输入包含原有文件偏移，不包含设备和全局设置，比例限 0.95 至 1.05。编辑不改变原文、版本键和译文索引。TTML 导出只包含歌曲修订，不含 G、D，拒绝负时间和文本无法对齐的词标。

## 0.5.0 · 时间轴、传输和音乐库

### 播放与歌词

保留 AVPlayer、SwiftData V2 和原有 TranslationStore。Karaoke 使用媒体时间计算词进度。LyricReader 只给当前行、最近 8 行内重叠的有角色行和带独立时间的和声创建绘制视图。TextRenderer 对同一个词的多段排版 run 累计宽度，按进度裁剪，阿拉伯及希伯来字符反向填充。绘制时才做位移、中心缩放和阴影，已唱和未唱部分不重新排版。明确标注结束的 1.15–3.8 秒词时长可触发长音效果。时间轴轻颤仅为视觉效果。暂停沿用冻结的媒体时间，进入后台暂停动态时间线。明确结束后到下一句超过 3 秒的空隙或长前奏才有间奏指示。

只有行时间时可在视图临时估算。使用 Swift Character 保留组合字符和 Emoji，将 ASCII 单词合并，对长度、元音组和标点停顿加权。没有结束时间、连续重复、过长或过密的句子保留逐行显示。估算不参与导出、持久化、翻译和候选评分。仅词间空格缺少时间标签时保留原空格，其余词标文本拼接不一致时回退。底部标识跟随滚动锚点所对应的当前行。RTL 为字符范围启发式，非完整双向字形分析。

### 临时 HTTP 与导入

LocalTransfer 运行在专用串行队列。仅主动开启后使用 en0 的 RFC1918 IPv4 地址、Wi-Fi 接口与临时端口，拒绝非私网来源。DEBUG 的明确测试参数才可使用回环地址。仅提供内嵌静态根页面及四个 POST 路由。精确核对 Host、Origin、自定义请求头、请求长度和验证码。8 位码最多 6 次失败，随机 UUID 令牌绑定当前配对 IP。单连接、每分钟 240 次上限，空闲 10 分钟、总计 1 小时、地址变化、退出或进入后台时停止。只向浏览器返回当前导入结果，无文件浏览或库删除 API。

单文件原始请求体每次至多读取 128 KiB，按文件夹相对路径放入本次 UUID 目录。单文件 2 GiB、单批最多 2048 项或 4 GiB。ZIP 解压只取允许的媒体文件，拒绝路径越界、符号链接、大小写冲突、超 10 层路径、超 150 倍压缩比和声明与实际字节数不等，核对 CRC。文件选择器和网页交给同一个 ImportModel → LibraryRepository.add → MusicFiles.prepare 流程。音频优先，歌词与封面按父目录和同名关联；通用 cover、folder、front、album 图仅填缺失项。取消保留已经成功入库的曲目。

### 规则和空间

旧版 digest 有唯一约束。第一份使用原 SHA-256，用户明确保留的其他副本追加 UUID，比较时取前 64 个字符。相同内容替换仅更新音频文件，保留歌曲 UUID 和编辑。SmartList 序列化规则，不复制音频。基于实际 codec 判断 PCM、FLAC、ALAC，采样率单独筛选，播放次数来自 PlaybackHistory。StorageStats 仅删除 UUID 目录的 playback.caf，保护当前曲目，容量限制按最近播放时间清理。需要时按原始 Ogg 重新判断是否生成 PCM。用户媒体和机器译文分开管理。

### 备份协议

ZIP 内 manifest.json 版本 1，包含歌曲 UUID、原始标签与编辑差异、文件摘要、歌词和历史关联、歌单顺序、收藏以及白名单偏好。备份不会引入网络授权。轻量包不含音频或封面，按 SHA-256 从现库或选定文件重新关联。完整包另含媒体和封面。二者均排除数据库、解码缓存和临时文件。CRC 和 SHA-256 检查损坏，不验证制作者。

恢复先解包校验，再在 Application Support/Libraries/新 UUID 中创建独立 Music.store 和 Media，重读音频并核验摘要、曲目与歌单数量。合并遇到同 UUID 时保留本机项。全部完成才原子写入 CurrentLibrary 并切换播放器；失败或取消清理本次候选目录。无指针时启动路径沿用旧库。切换成功后原库保留，多个代际会占用额外空间，当前存储页仅统计活动库。

## 0.4.2 · 译文叠加与会话生命周期

- 复用 LyricsRepository、LyricVersion、LyricsDocument、LyricsLine.translation 和 pronunciation。旧工程无单独的 LyricsTranslation 模型。LyricsStage 仍由 track.id 隔离，歌词修订或目标语言变化时重新加载。翻译不改 SwiftData、lyrics.json、音频或歌词源文件。显示页仅替换值副本的 translation 字符串，原有主唱、和声、空行、偏移和词时间沿用解析器结果。导出原文和标准 LRC 仍取原歌词版本，不写入独立译文。
- TranslationKey 由歌曲 UUID、版本 UUID、原始 UTF-8 内容 SHA-256 和目标语言构成。Media/歌曲 UUID 下 edited- 和 machine- 文件分开原子保存，键中含目标语言摘要，读取还会核对完整键。记录含创建时间、源语言或 auto、目标语言、来源、行号和文本。选其他歌词版本或修改原文时不会套用过期译文。重扫不清缓存。删除歌曲随目录删除。清机器缓存保留人工文件。单文件上限 4 MiB。
- 默认逐行优先采用本地手动修订，其次当前版本自带译文（可由用户编辑、导入、内嵌或确认在线歌词获得），最后使用同目标语言的本机生成结果。不同版本不按相近时间静默拼接。无语言标签的自带译文无法保证与目标语言一致。用户可切换来源或明确重新翻译。已存手动行不会参与机器重译。
- LyricLanguages 在后台识别整首主语言，对至少 4 个字符且置信度达到 0.80 的行单独判别，按源语言分组，跳过目标语言和没有字母的行。每批最多 24 行，TranslationSession.Request.clientIdentifier 绑定原行下标。拒绝缺行、重复、越界和空译文，全批完成才写入。机器译文随原行显示，不附加词时标。
- SwiftUI 的 translationTask 持有系统会话，非隔离回调只交回值，UI 状态由主执行器管理。取消、换歌和版本变化使任务令牌失效，移除旧会话视图；批次 UUID 与完整键共同拦截迟到结果。语言规划和解析放在后台，磁盘读写由 TranslationStore actor 串行处理，不接触音频会话。自动触发默认关闭，只在打开无译文歌词且用户允许时检查已安装资源，未安装需明确请求下载。
- 受控 UI 样本受 DEBUG 和 --test-library 双重限制。模拟输出使用 demonstration 来源，与 Apple 独立。模拟器正常模式明确报告系统翻译不可用。

## 0.4.1 · 检索和确认

- MatchView 保留可恢复的原始 SongFields。LyricQuery 仅处理副本，将宽度、空白和简繁体统一，去除序号、版本及音质尾缀，再推测括号、分隔符与歌手列表。保留原题和交换方向的补查机会。括号和连字符本身可能属于标题，允许手动修正。
- Discovery 依次请求原始三字段、去专辑、清洗歌名与原歌手、候选歌手及单独歌手、仅歌名、通用 q。跳过重复参数，首批可解析文本即停止。网络、状态码和 JSON 错误结束该来源，不继续轰炸同一接口。URLComponents 编码中文，显式转义加号。PublicCatalog 临时 HTTPS 会话的请求和资源超时分别为 12 和 24 秒，间隔至少 1.15 秒，429/503 冷却。歌词不缓存原始 HTTP 响应，手动重搜会重新查询。
- LyricsPipeline 按 Source.priority 升序尝试启用的 LyricsProvider，空结果或失败可转下一源，取消立即停止。按规范化标题、歌手和歌词文本去重，保留高分版本。当前仅 LRCLIB，用户可在设置或匹配页开关，没有无实际效果的源排序控件。接入新源前须检查使用条款，扩展 MatchKind、独立授权、请求限制和 LyricVersion 来源持久化，并保留旧枚举编码。
- 本地评分综合标题相等或包含、歌手拆分、专辑、时长、版本、有效行数、行同步、真实词时间和翻译。仅按时间差降权，预览中超过 5 秒显示警告。使用唯一 PlaybackCoordinator 试听本地音频，时间按钮按预览偏移跳转，应用才新增在线版本。
- ImportModel 完成同名侧车关联后、PlaybackCoordinator 收到 onStart 时分别检查 autoSuggest 和 autoPlayLyrics，均需来源授权。BatchSearch 串行消费待查索引，不启动仅扫描的其他曲目。读取歌词失败则不当成缺失。发送前再查一次歌词，按 UUID 在 UserDefaults 记最近尝试时间，24 小时内避免自动重发。手动查询不受此限制。任务和失败记录在进程内，批量每首保留前三项，旧候选可能释放。已确认版本继续在 lyrics.json，SwiftData V2、音频和播放器引擎不变。

## 0.4.0 · 歌词与信息补全

保留 SwiftData V2 和同一个 PlaybackCoordinator。没有新增数据库字段。每首歌的 Media/UUID/lyrics.json 原子保存版本、来源、创建时间、用户选定项、内嵌隐藏标记与附加偏移。内嵌文本仍读 Track.lyrics，不改音频。没有显式选择时按编辑、本地、内嵌、已确认在线顺序取用。编辑生成新版本，删除歌曲沿用原目录清理。每首最多 32 个外部版本，序列化总计最多 8 MiB。

歌词文件单次读取上限 1 MiB，先识别带 BOM 的 UTF-16，再尝试 UTF-8 和 GB18030。多标签展开有额外限制。XML 禁用外部实体，拒绝声明块，限制嵌套深度和节点数。LyricsDocument 包含文本、行与词时间、歌手、翻译、音译和和声。LyricsSynchronizer 用二分查找定位行与词，时间缺口返回空。正偏移表示提前显示，点击跳转反向扣除。AVPlayer.currentTime 是唯一行进时钟，停播时使用引擎冻结值，OGG 派生 CAF 走相同路径。前台歌词视图每 40 ms 检查行变化，只有当前逐字行使用最高 30 fps 视觉时间线。后台及暂停停止推进，不存在独立累计计时器。

Discovery 复用 MetadataProvider，另实现 LyricsProvider。按标题、简繁转换、歌手、专辑、发行年、时长和现场等版本标识打分。分数是排序依据，不代表正确概率。临时会话按 URL 缓存，限制 4 MiB 单次响应和 12 MiB 响应缓存。批量顺序搜索，结果只存在内存，应用确认时重新读取当前字段，只写选中项。歌词确认形成可回退版本，封面确认走已有缩图和修改路径。关闭联网不会清空已保存的歌词或封面。

## 0.3.1 · 标签与播放链路

应用内副本 → ContainerTags 和 AudioTags → Music.store 中 Track 与 TagProfile → PlaybackCoordinator → SwiftUI 与 SystemPlayback。播放器和系统媒体信息都读取同一首 Track。DEBUG 只记录标签是否存在、时长偏差、媒体发布、清空及封面加载，不输出标题、路径和歌词。只有队列无当前项时清空媒体信息，暂停保留。

V2 在 V1 原模型上增加按歌曲 UUID 索引的 TagProfile，通过 lightweight 迁移。新导入保留文件名主体、解析快照、声道、逐字段编辑和自定义图片引用。旧版只有 audio.ext 和显示标题，首次编辑或扫描才补建档案，无法可靠找回已丢失的源文件名。重扫串行处理并逐首保存，重用 Track，保留已有歌词，重新关联歌手与专辑，不改共享实体名称。编辑覆盖解析结果，解析结果优先于文件名。歧义候选由用户填入并保存。MetadataProvider 只返回候选，无网络实现和数据库写权限。

优先 AVFoundation。Ogg 单逻辑流用末页 granule 计算 Vorbis 时长，Opus 扣除 pre-skip 并除以 48000。先验证系统时长和首段 PCM，异常时用 Xiph 逐块解码为 16 位 CAF，AVPlayer 仍是唯一播放引擎。缓存位于歌曲目录，重扫复用，删除应用内歌曲时一起删除。单或双声道，8–192 kHz，派生 PCM 上限 2 GiB。44.1 kHz 双声道每分钟约多占 10.6 MB，初次导入需完整解码，不支持链式流、多声道或无损高精度 Ogg 转换。源文件不变。时长偏差超过 50 ms 时以有效的实际播放项校正并同步。

标签解析限制包大小、条目数和图片像素，支持常见未压缩 ID3v2.3/v2.4 帧、ID3v1、RIFF INFO、FLAC、Vorbis Comment、OpusTags 和 MP4 常用字段。多值以斜线分隔。ID3 扩展头、加密、非同步、非标准字符集与异常图片可能回退或缺失。APE、WMA、DSF、DFF 留待评估。

参考 [Vorbis](https://xiph.org/vorbis/doc/vorbis-spec-ref.html)、[Opus 容器](https://www.rfc-editor.org/rfc/rfc7845)、[FLAC](https://www.rfc-editor.org/rfc/rfc9639)、[Apple 播放项时长](https://developer.apple.com/documentation/avfoundation/avplayeritem/duration)。

## 0.3.0 增量

- 保持 LibraryV1。收藏使用固定 ID 的保留 Playlist，普通歌单列表排除它，条目按 position 排序。歌单自定义封面以歌单 UUID 命名，缩略后原子写入应用支持目录。删歌单只级联其条目，音乐副本由曲目生命周期管理。
- 应用创建 PlaybackCoordinator 时只安装一次 SystemPlayback，跨页面持有原 AVPlayer。会话首次播放按 playback 类别激活，连续切歌复用，手动暂停、结束或失败时释放。Info.plist 仅声明 audio 后台能力，不依赖静音音轨或保活任务。
- 同一入口处理系统播放、暂停、切歌及定位。MediaSnapshot 提供 Now Playing 数据；切换曲目清除旧图，按真实播放状态设置速率，跳转和保存时同步基准位置。命令和通知 token 由 Registrations 成对移除。
- 中断策略记录请求播放的意图。用户暂停、旧设备不可用或切换条目会撤销自动恢复。媒体服务重置后重建底层 AVPlayer，重新准备当前位置并保持暂停。外部路由使用系统 AVRoutePickerView。
- 待播区用队列条目 UUID 区分重复曲目。编辑只持久化队列，当前 item 不变。随机模式单独维护实际顺序和原始顺序，退出随机时恢复原顺序及有效增删。

## 当前实现

一个应用目标、宿主 XCTest 和 XCUITest。App/ResonanceApp 组装 LibraryRepository 和唯一的 PlaybackCoordinator，通过环境注入各标签页。RootView 持有导入任务和文件选择器，避免多页同时打开选择器。各页保留独立 NavigationStack。设置和根视图共用 Appearance 存储键，隐私清单声明 [本应用 UserDefaults 用途](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype)。本地功能不调用网络服务。

## 0.2.0 实现细节

- LibraryV1 是第一份 SwiftData schema。Track、Artist、Album、Playlist、PlaylistEntry、PlaybackHistory 和 PlaybackState 使用稳定 UUID 或单例键。歌手按名称归并，专辑按歌手和名称归并，合辑与同名歌手暂不消歧。后续冻结 V1，另加 V2 和迁移阶段，使用旧库副本验证后再发布。打开失败直接提示，保留原库。
- Application Support/Music.store 保存索引。Media/<UUID>/ 中有 .resonance 标记、audio 加原扩展名和可选 cover.jpg。使用标记和数据库提交状态代替额外的导入任务表。未提交的目录对 UI 不可见，失败时清理，崩溃遗留的有标记目录在下次成功读取库后回收。删除先提交索引变更再移除目录。只接受程序生成的目录 ID，拒绝解析后路径异常的删除。
- 512 KiB 分块复制与 SHA-256、解码探测、标签读取在异步非主线程路径完成。每批逐首提交，取消保留已成功曲目。首个 PCM 样本验证不能保证整首无损坏。AVFoundation 未报告的参数不推断，码率标为估算值。封面最长边 960 像素，列表降采样至 160 像素，内存缓存成本上限 32 MiB。
- 主线程隔离的 ModelContext 串行写入。当前加载曲目索引并用 List 延迟创建行，尚未做数据库分页。AVPlayer 的媒体时间驱动进度，结束通知推进队列。约每 5 秒及暂停、跳转完成、切换前后台时保存快照，异常退出可能丢失最后数秒。队列保存原始顺序和实际播放顺序。冷启动准备暂停项，不主动激活音频会话。

## 阶段二起的依赖关系

下图为目标分层。下述系统命令、歌词、缓存重建及分页等扩展随后续阶段落地，当前实现以以上说明为准。

```text
App（实例组装、生命周期）
 ├─ Features → @MainActor ViewModel → LibraryRepository → Core/Persistence
 │                                  → ImportService → Core/Metadata
 └─ PlaybackCoordinator → Queue + Core/Audio/AudioPlaybackEngine
          ↑                      ↓ 播放事件
    系统命令、页面意图          PlaybackState + PlaybackClock
```

- 应用持有一个主线程隔离的播放协调器，注入页面与系统媒体适配器。引擎封装 AVPlayer、item 状态、结束通知、seek 与时间观察。引擎不做队列决策。测试用替身发事件，视图不持有播放器。
- 准备、播放、暂停、缓冲、失败和空闲统一归约。每次换曲递增代次，丢弃迟到的 seek、封面和结束回调。同一代次只消费一次结束事件。移除旧观察者与远程命令 token，避免闭包循环引用。
- 队列以 EntryID 标识一次入队，TrackID 可重复。随机模式保留历史、剩余顺序和当前项。单曲循环只处理自然结束，手动切歌仍推进。定期及暂停、切后台时保存顺序、游标、模式、进度，启动过滤失效条目并恢复为暂停。
- 进度仅驱动进度条和歌词。锁屏在切曲、暂停、速率改变及 seek 后重设时间与速率。音频会话按播放意图激活，耳机拔出暂停，中断结束须同时符合系统恢复标记和用户仍希望播放。后台及远程控制于阶段三验证。
- 阶段四的歌词用整数毫秒、稳定排序和二分定位。文件偏移与用户校正分开，点击跳转做反向换算。普通 LRC、同时间译文和真实逐字标签分别建模。

## 数据与故障恢复

| 对象 | 关键约束 |
| --- | --- |
| Track | UUID，内容摘要唯一，来源，沙盒相对路径，标题、歌手、专辑、时长、格式、采样率、码率、大小、收藏和导入日期 |
| Playlist / PlaylistEntry | 独立条目 ID、曲目引用和排序键，删除歌单不删除歌曲 |
| PlayEvent / PlaybackSnapshot | 历史事件与可覆盖的恢复快照分开保存 |
| ImportJob | 暂存名、目标名、摘要、阶段；恢复时检查实际文件与记录 |

文件选择器只提供用户授权的 URL。作用域内分块复制并计算 SHA-256，确保关闭句柄和释放授权。普通单文件授权不保证可读同目录其他文件，允许同时选择同名 LRC 或授权目录。缺失标签回退到文件名和未知歌手。先验证时长、音轨、保护状态和可播放性，再提交。

暂存和正式副本同卷。记录待提交任务，移动成功后在一次库保存中写入曲目并完成任务。崩溃后按日志补齐或回滚，仅清理明确归属该任务的副本。删除前验证标准化路径和符号链接边界，绝不删除源 URL。权威副本放 Application Support，可重建封面缩略图放 Caches。

SwiftData 采用版本化 schema 和隔离的模型上下文。跨 actor 传 Sendable 值快照，分页读取。批量任务限制并发并响应取消。迁移失败保留原库，禁止静默重建。

## 在线扩展

阶段五在 Providers 定义 MusicProvider，按来源命名空间标识内容，支持分类搜索、详情、授权播放地址、歌词、封面、音质和下载权限。先对接 Local，再验证一个用户自建服务。未配置时只显示配置入口。URLSession 设置连接和资源超时，仅对幂等请求的临时错误有限退避重试，取消立即停止。凭据仅入 Keychain，日志去掉令牌和签名 URL。断网不影响本地路径。阶段六的 DSP、无缝播放、局域网及小组件需单独评估。
