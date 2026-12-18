# Resonance 技术调研 · 2026-12-13

## 0.6.0 · 播放后端与 DSP

2026-12-14 读取项目 API 的 pushed_at、许可和 size，另下载默认分支关键源文件到忽略的 build/research6 检视。size 为 GitHub 报告的仓库 KiB 近似量，不代表二进制大小。下列第三方播放器和引擎均未打包。

| 项目 | 最近推送、规模及许可 | 源码检视与取舍 |
| --- | --- | --- |
| [SFBAudioEngine](https://github.com/sbooth/SFBAudioEngine) | 11-23 · 305128 · MIT | Package.swift 工具 5.6，Sources/CSFBAudioEngine/Player/SFBAudioPlayer.mm 维护格式兼容与预排队判断。可研究无缝及多解码器，但需要替换时钟和播放生命周期，并审查各编解码依赖。 |
| [AudioKit](https://github.com/AudioKit/AudioKit) 和 [Cookbook](https://github.com/AudioKit/Cookbook) | 07-26 / 03-27 · 119746 / 11349 · MIT | 工具 5.9，FFTTap.swift 使用 Hann 和 vDSP，GraphicEqualizer.swift 串联带宽滤波器，PeakingParametricEqualizerFilter.swift 组织独立参数。工具版本不能证明 Swift 6 严格隔离已验证。 |
| [AutoEq](https://github.com/jaakkopasanen/AutoEq) | 11-30 · 4422022 · MIT | autoeq/peq.py 检查 Peaking、带宽优化。设备测量、滤波器模型与授权需分别核对，未打包数据。 |
| [libebur128](https://github.com/jiixyj/libebur128) | 11-20 · 1150 · MIT | ebur128/ebur128.c 对照 K 权重系数、绝对与相对门限、全局响度。仅用作算法参考。 |
| [FFmpeg](https://github.com/FFmpeg/FFmpeg) | 12-14 · 525075 · 按构建及文件分别检查 LGPL/GPL | libavfilter/af_afade.c 比较曲线，af_replaygain.c 检查峰值与 RMS，ebur128.c 检查综合响度。未集成 FFmpeg。 |

[AVPlayer](https://developer.apple.com/documentation/avfoundation/avplayer) 保留既有媒体时钟。[MTAudioProcessingTap](https://developer.apple.com/documentation/mediatoolbox/mtaudioprocessingtap) 通过 [audioTapProcessor](https://developer.apple.com/documentation/avfoundation/avmutableaudiomixinputparameters/audiotapprocessor) 插入单轨 PCM 链。对比 [AVAudioEngine](https://developer.apple.com/documentation/avfaudio/avaudioengine)、[AVAudioPlayerNode](https://developer.apple.com/documentation/avfaudio/avaudioplayernode) 和 [AVAudioUnitEQ](https://developer.apple.com/documentation/avfaudio/avaudiouniteq)，后者可按帧排程和连接 Audio Units，但需要自己重建媒体时钟、重采样、队列与中断恢复。输出信息来自 [AVAudioSession](https://developer.apple.com/documentation/avfaudio/avaudiosession)，外部设备最终规格未知。FFT 使用 [Accelerate vDSP](https://developer.apple.com/documentation/accelerate/vdsp)。滤波器依据 [Audio EQ Cookbook](https://www.w3.org/TR/audio-eq-cookbook/) 的二阶数字滤波器公式。以处理端采样率限制频率，组合频响由各节复传递函数幅度相乘。

[ReplayGain 2.0 提案](https://wiki.hydrogenaudio.org/index.php?title=ReplayGain_2.0_specification) 的参考为 −18 LUFS，[EBU R128](https://tech.ebu.ch/publications/r128) 为 −23 LUFS。按 [RFC 7845 §5.2.1](https://www.rfc-editor.org/rfc/rfc7845#section-5.2.1) Opus 的额外 R128 整数增益取 Q7.8，转换到前者加 5 dB，不重放 OpusHead。参考 [BS.1770](https://www.itu.int/rec/R-REC-BS.1770/en) 计算单声道、立体声综合响度，未认证，峰值按样本读数。AAC priming、MP3 编码填充、Opus pre-skip 及不同采样率不能统一扣固定时间，详见上一版脉冲实测。

商业交互参考 [Poweramp](https://powerampapp.com/) 的图形与参数模式、前级及设备预设，[foobar2000](https://www.foobar2000.org/) 的本地格式管理，[Neutron](https://neutroncode.com/player) 的信号处理信息，[HiBy](https://guide.hiby.com/en/docs/guides/audioprocess/mseb/) 的分层控制，[Apple Music](https://support.apple.com/en-us/105067) 的过渡选择，以及[网易云音乐](https://apps.apple.com/cn/app/id590338362)与 [QQ 音乐](https://apps.apple.com/cn/app/id414603431) 的公开播放和歌词入口。仅参考公开设计，未推断其内部 DSP。

## 0.5.1 · 歌词时钟与校准

- [AVPlayer](https://developer.apple.com/documentation/avfoundation/avplayer)、[AVPlayerItem.timebase](https://developer.apple.com/documentation/avfoundation/avplayeritem/timebase)、[CMTime](https://developer.apple.com/documentation/coremedia/cmtime) 与[周期观察](https://developer.apple.com/documentation/avfoundation/avplayer/addperiodictimeobserver%28forinterval%3Aqueue%3Ausing%3A%29)。项目时间与墙钟分离。周期回调用于状态更新，不能假定回调精确等距。时间源直接读取 currentTime，CMTime 在跳转边界转换一次，行与词使用 Double 秒。
- [Apple QA1820](https://developer.apple.com/library/archive/qa/qa1820/_index.html) 的示例保存最新目标并追踪在途 seek。当前进度条松手提交，连续跳转取消旧请求，完成回调核对令牌再读实到时间。零容差可能增加等待时间。
- [CADisplayLink](https://developer.apple.com/documentation/quartzcore/cadisplaylink) 可给出显示调度时刻，[TimelineView](https://developer.apple.com/documentation/swiftui/timelineview) 允许系统调整刷新节奏。选择后者复用已有词绘制，仅在前台播放时请求约 60 Hz。界面刷新、进度条与真实演唱是三种不同的测量对象。
- [AVAudioSession.outputLatency](https://developer.apple.com/documentation/avfaudio/avaudiosession/outputlatency) 描述输出延迟，Apple 提醒 AirPlay 可带来明显延迟。该值不足以推断 AVPlayer 已补偿多少。只显示读数，默认不补偿，单独保存各输出 UID 的手动值。
- [AMLL SeekDetector](https://github.com/Steve-xmh/applemusic-like-lyrics/blob/9db9236818464ce83f696ee9c5ff0e5395cb744a/packages/core/src/lyric-player/base/seek-detector.ts) 比较媒体时间与单调时钟，处理倒退、抖动和长间隔。此处播放器可明确发出跳转完成信号。[SyncedLyricsKit](https://github.com/otherkdr/SyncedLyricsKit/blob/ca4c878/Sources/SyncedLyricsKit/AnimatedLyricWords.swift) 从外部接收时间，绘制变换独立于换行。[VLC clock.c](https://github.com/videolan/vlc/blob/master/src/clock/clock.c) 分离时钟参考点、速率与 delay。[foobar2000 OpenLyrics](https://www.foobar2000.org/components/view/foo_openlyrics) 仅核实组件页面，未能读取该组件绘制源码。
- [LRCGET search.rs](https://github.com/tranxuanthang/lrcget/blob/main/src-tauri/src/lrclib/search.rs) 保留可选 duration。[LRCLIB](https://lrclib.net/docs) 记录时长不提供实际前奏、剪辑点或用户文件的演唱基准。比较候选秒差和变速、剪辑、原声标记，保留试听。未引入新数据源或第三方代码。
- 检查 0.5.0 的 AudioPlaybackEngine、PlaybackCoordinator、SystemPlayback、LyricsStage、KaraokeStyle、Karaoke、LyricsParser、TimedXML、LyricsRepository、LyricsManager、LyricSearch 和 MatchView。播放中词填充已读取媒体时间，未发现 Timer 累加漂移。状态采样约 200 ms，候选试听依赖这个值，等待或暂停切换可能短暂退回旧值。40 ms 行定位、30 Hz 词绘制与 200 ms 行样式过渡是另外的视觉迟滞来源。原始 offset 和旧编辑 adjustment 原先各应用一次。OggReader 使用 op_read 或 Vorbis 解码，PCM 写入原采样率，没有再减 Opus pre-skip。逐行估算没有声学依据。缺少本次真机曲目、版本、输出路径与多个实听时间点，无法确定用户误差中各因素占比。

## 0.5.0 · 原生动态歌词与本地传输 · 2026-12-14

### 逐字现状与源码核对

对照 0.4.2 源码和 iOS 模拟器日志。LyricsParser 解析 Enhanced LRC 尖括号标签，TimedXML 取 span 时间。LyricsSynchronizer 按 AVPlayer 时间二分定位，歌词页每 40 ms 检查当前行，播放器空闲时停止，词渲染约 30 fps。旧 WordFill 只做矩形裁切，遇到换行时同一个词的不同 run 会一起填充。词文本拼接不等于原行、无词标、逐字开关关、系统减少动态效果等情况均会回退。旧版没有任何基于节拍的浮动。LRCLIB 的两条《远航星的告别》实测 hasWordSync=false。没有拿到用户手机上的实际歌词文件，不能把所有曲目归为同一原因。

| 只读源码与检视提交 | 版权与取舍 |
| --- | --- |
| [AMLL](https://github.com/Steve-xmh/applemusic-like-lyrics/blob/9db9236818464ce83f696ee9c5ff0e5395cb744a/packages/core/src/lyric-player/dom/lyric-line.ts) 2026-11-09 | AGPL-3.0。检查遮罩时钟、暂停恢复、强调动画、翻译和读音节点。独立以 SwiftUI 实现。 |
| [KaraokeText](https://github.com/WillSuo-Github/KaraokeText/blob/08697a1/Sources/KaraokeText/KaraokeRenderer.swift) 2026-08-17 | MIT。检查 displayPadding、字形绘制和光晕，未引入依赖。 |
| [SyncedLyricsKit](https://github.com/otherkdr/SyncedLyricsKit/blob/ca4c878/Sources/SyncedLyricsKit/AnimatedLyricWords.swift) 2026-09-12 | MIT。检查 token、排版缓存和动画拆分。使用本项目已有 [TextRenderer](https://developer.apple.com/documentation/swiftui/textrenderer) 和媒体时钟，避免为每个字创建计时器或引入 WebGL、独立排版画布、Metal 管线。 |
| [AMLL TTML DB](https://github.com/amll-dev/amll-ttml-db) 2026-12-12、[LRCGET](https://github.com/tranxuanthang/lrcget) 2026-11-20 与 [LRCLIB](https://lrclib.net/docs.md) | CC0 仓库与 MIT 工具不解决第三方歌词授权。参见下方 0.4.2 的标签计数、validator.rs 与 search.rs。未发现可直接分发且稳定覆盖目标曲目的词级数据集。YRC、QRC、KRC 的公开文本方言与加密封装不能混用，保留本地 LRC、TTML、嵌入及 LRCLIB 可读文本。 |
| [MoeFE/Lyric](https://github.com/MoeFE/Lyric/blob/68a509e/src/App.tsx) 2018-08-30 | MIT。检视分支的 render 返回 null，无可复用的逐字播放器。 |
| [Auric](https://github.com/Paidguy/auric/blob/03eb5d3/ios/Auric/Library/SmartPlaylistEvaluator.swift) 2026-12-02 | PolyForm Noncommercial 1.0.0。只核实规则过滤、按次数和采样率排序，未复制代码。 |

### 传输、归档和访问边界

- [VLC iOS](https://github.com/videolan/vlc-ios/blob/edabb66/Sources/WiFi%20Sharing/VLCHTTPUploaderController.m) 2026-12-10，GPLv2+ 或 MPLv2。检查临时目录、冲突文件名和服务关闭。[官方交互](https://docs.videolan.me/vlc-ios-user/gettingstarted/media_synchronization.html)使用设备地址与浏览器。
- [GCDWebServer](https://github.com/swisspol/GCDWebServer/blob/c6d118f/GCDWebServer/Requests/GCDWebServerMultiPartFormRequest.m) 三条款 BSD，2020-08-17 快照，2023 年归档。检查分段状态机和临时文件写入。[Swifter](https://github.com/httpswift/swifter/blob/1e4f51c/Xcode/Sources/HttpParser.swift) BSD-3-Clause，2021-11-26，readBody 按传入长度读取。两者均未接入。浏览器直接发送每个 File 的二进制请求体，避免 multipart 边界拼接、巨型内存缓冲和依赖旧服务。
- 采用 [Network](https://developer.apple.com/documentation/network) 的 [NWListener](https://developer.apple.com/documentation/network/nwlistener)、[指定本地端点](https://developer.apple.com/documentation/network/nwparameters/requiredlocalendpoint)与受限 receive。参照 [TN3179](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) 和[目录权限](https://developer.apple.com/documentation/uikit/view_controllers/providing_access_to_directories)。不发布 Bonjour，不做端口映射。仅限可信 Wi-Fi，明文 HTTP 无法防范同网监听。
- [ZIPFoundation](https://github.com/weichsel/ZIPFoundation/tree/e7048f0569f0ba37df26f8357f560b9d25e9a284) 2026-11-21 MIT。核对 Package@swift-5.9.swift、Entry.swift、Archive+Reading 和 Archive+Writing 的分块回调与 CRC 返回值。固定提交，应用带 ZIPLicense.txt。自行约束路径、符号链接、数量、压缩比、实际输出和可用空间。
- [Documents](https://support.readdle.com/documents/transfer-share-your-files/manage-files-from-a-computer-wirelessly-via-wi-fi-transfer) 参考浏览器配对与批量文件操作。[foobar2000](https://www.foobar2000.org/changelog-mobile-2.26-preview) 参考本地库、格式和音频信息。[Apple Music](https://support.apple.com/en-la/105076)、网易云与 QQ 音乐的公开界面资料见下文，保留专辑、黑胶、独立译音控制及歌词联动。未使用这些商业应用的专有资产或代码。WebDAV、SMB、NAS 需要额外凭据管理、断线重试和远程文件协调，本版只保留文件 App 可访问的目录及临时上传。

## 0.4.2 · 双语歌词 · 2026-12-14

### Apple 设备端翻译

核查 [Translation](https://developer.apple.com/documentation/translation)、[TranslationSession](https://developer.apple.com/documentation/translation/translationsession)、[LanguageAvailability](https://developer.apple.com/documentation/translation/languageavailability)、[SwiftUI 任务](https://developer.apple.com/documentation/swiftui/view/translationtask(_:action:)) 的官方文档和 DocC JSON 声明。iOS 18 开始可在 SwiftUI 会话中翻译、检查语言对、准备资源。显式 [cancel()](https://developer.apple.com/documentation/translation/translationsession/cancel()) 需要 iOS 26，18 起可随视图生命周期取消任务并拒绝过期响应。没有在应用中长期保存会话。

[WWDC24 演示](https://developer.apple.com/videos/play/wwdc2024/10117/) 说明模拟器无法运行这些翻译 API。设备端以 supportedLanguages 和 status(from:to:) 为准，不假定英、日、韩、法、德、西或简繁中文一定可互译。已安装的资源可离线使用；仅支持但尚未安装时用 [prepareTranslation](https://developer.apple.com/documentation/translation/translationsession/preparetranslation()) 请求系统下载确认，移除交给[系统翻译设置](https://support.apple.com/zh-cn/guide/iphone/iphddb6e7264/27/ios/27)。Apple 声明翻译在设备处理，可能采集使用和性能指标。未接入第三方翻译 API，无额外 API 付费方案。

[批量翻译约束](https://developer.apple.com/documentation/translation/translationsession/translations(from:)) 要求同一批原文语言一致。使用 [Natural Language](https://developer.apple.com/documentation/naturallanguage) 的 [NLLanguageRecognizer](https://developer.apple.com/documentation/naturallanguage/identifying-the-language-in-text)（iOS 12 起）识别整首语境和不同语言的长句，允许手动指定。每条请求使用完整一行和唯一编号。API 未保证跨请求共享上下文，拼接整段再按换行拆分可能丢行或错位，故未采用。语气、省略、双关和短句语言判别仍需人工核对。

### 译文来源实查

- [LRCLIB 规范](https://lrclib.net/docs.md)和 [LRCGET 搜索源文件](https://github.com/tranxuanthang/lrcget/blob/main/src-tauri/src/lrclib/search.rs)（MIT）区分同步、纯文本、词级标记及 lyricsfile，未发现按目标语言保证译文的字段。实测仅按《远航星的告别》歌名查询返回 2 条，syncedLyrics 中汉字计数均为 0，hasWordSync 均为 false，lyricsfile 未检出 translation、zh-Hans 或 romanization。该结论限当次样本。
- [AMLL 渲染源码](https://github.com/Steve-xmh/applemusic-like-lyrics/blob/main/packages/core/src/lyric-player/dom/lyric-line.ts)（AGPL-3.0）把 translatedLyric 和 romanLyric 写入不同节点，作为显示机制参考。没有复制其实现。
- [AMLL TTML DB](https://github.com/amll-dev/amll-ttml-db) 已迁至 amll-dev。检查 validator.rs、[公开索引](https://github.com/amll-dev/amll-ttml-db/blob/main/metadata/raw-lyrics-index.jsonl)和两份实际 TTML。3503 条索引记录的元数据全文中，“鸣潮”命中 17 条、“原神”109 条、“初音ミク”78 条。关键词计数无法推算曲库、日语歌或中文翻译覆盖率。两份同名文件 1776605979085-0-qaqtrasz.ttml 和 1782577975612-50987405-p0LkbLL4.ttml 分别有 33、27 个 p，分别检出 33、27 个含汉字的 x-translation，未检出 x-roman。只做内存统计，未保存词作。不同分行和平台 ID 无法直接绑定本地音频。
- 仓库 CC0-1.0 不足以证明全部第三方词作及译文的许可。未找到具备稳定承诺的授权歌名查询服务。[GitHub REST 匿名额度](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api)通常为每小时 60 次，不能将其套用为原始文件 CDN 的额度，另有[过量使用限制](https://docs.github.com/en/site-policy/acceptable-use-policies/github-acceptable-use-policies)。没有上线自动拉取、镜像或商业平台私有接口。保留合法本地双语文件及已确认在线歌词内的译文。

[Apple Music](https://support.apple.com/en-la/105076) 将发音和翻译分开，按行同步。[网易云](https://www.php.cn/faq/2250636.html)及 [QQ 音乐](https://www.php.cn/faq/3124560.html)参考公开二手界面说明，未登录客户端。采用行下译文和独立开关。Foundation 有 [汉字转拼音](https://developer.apple.com/documentation/foundation/stringtransform/mandarintolatin)、[假名](https://developer.apple.com/documentation/foundation/stringtransform/latintohiragana)、[韩文](https://developer.apple.com/documentation/foundation/stringtransform/latintohangul)文字转换能力，不能保证日语汉字读法、中文多音字或韩语连音与演唱一致。本版仅使用文件中已有读音。

## 0.4.1 · 中文歌词检索 · 2026-12-14

### 真实请求复现

Windows 通过 HTTPS GET [LRCLIB 搜索](https://lrclib.net/docs.md) 逐项验证。路径为 /api/search，文字按 UTF-8 百分号编码，空格用 %20，字面加号用 %2B。每次间隔至少 1.2 秒，客户端标识为 Resonance/0.4.1，超时 12 秒。只发送反馈中的检索文字。以下是当次 JSON 数组长度，不含本地去重，不代表将来覆盖率。

| track_name | artist_name | album_name | q | HTTP | 记录数 / 有同步或纯文本 |
| --- | --- | --- | --- | --- | --- |
| 郁可唯 (时间煮雨) | （原歌手字段已隐去） | （原专辑字段已隐去） | — | 200 | 0 / 0 |
| 郁可唯 (时间煮雨) | （原歌手字段已隐去） | — | — | 200 | 0 / 0 |
| 时间煮雨 | （原歌手字段已隐去） | — | — | 200 | 0 / 0 |
| 时间煮雨 | 郁可唯 | — | — | 200 | 20 / 20 |
| 时间煮雨 | — | — | — | 200 | 20 / 20 |
| 远航星的告别 | — | — | — | 200 | 2 / 2 |
| — | — | — | 时间煮雨 | 200 | 20 / 20 |
| — | — | — | 远航星的告别 | 200 | 2 / 2 |

《时间煮雨》郁可唯前四条均有同步字段，约 247–247.54 秒，与本地约 254.14 秒不等。仅搜标题还出现吴亦凡，不能按第一条自动保存。《远航星的告别》返回中英双语标题 Voyaging Star's Farewell 远航星的告别，两条均为 225 秒，有同步字段。用户未给第二首完整标签，不能断言其原始请求的具体失败原因。

旧版 Discovery 只发一次三字段查询。第一首可复现服务正常但返回空数组。没有证据表明时长、中文编码或 ATS 导致此次空结果。旧代码仅在本地按秒差扣分，compactMap 也会把无标题、无歌词或超限的非空响应变成空列表。0.4.1 逐级放宽，回退到 name 和可解析的纯文本，区分过滤、解码、HTTP 和网络错误。通用 q 是服务关键词搜索，不承诺拼写纠错或中文分词。

### 来源、许可和产品取舍

| 实查来源 | 依据与采用范围 |
| --- | --- |
| [LRCLIB](https://lrclib.net/) 和 [接口规范](https://lrclib.net/docs.md) | 可匿名访问，要求标识客户端。标识客户端约 90 次/分钟/IP，额度可变。遵守 Retry-After 并增加随机等待。v1 最多 20 条，v2 仍为 beta。hasWordSync 指向 lyricsfile 中的词级数据，不能据此给普通 LRC 添加时间。当前只读 syncedLyrics 和 plainLyrics，不解析 YAML。 |
| [LRCGET](https://github.com/tranxuanthang/lrcget/blob/main/src-tauri/src/lrclib/search.rs) | MIT。批量本地库工具对 v2 摘要和 v1 完整响应分别建模，兼容 name 与 trackName。沿用文档化 v1 减少额外请求。 |
| [AMLL](https://github.com/Steve-xmh/applemusic-like-lyrics) 与 [AMLL TTML DB](https://github.com/amll-dev/amll-ttml-db) | 前者为 AGPL-3.0 渲染组件，后者为社区制作逐词 TTML，仓库标 CC0-1.0。未核实全部原词和翻译授权、稳定歌名检索服务及版本映射，继续支持用户自行导入有权使用的 TTML。 |
| [MoeFE/Lyric](https://github.com/MoeFE/Lyric) | MIT 在线 LRC 编辑器，参考人工编辑与核对流程。仓库中的平台关联不构成商业曲库访问许可。 |
| [LDDC 发布页](https://github.com/chenmozhijin/LDDC/releases) | GPL-3.0，查到 v0.9.2。多平台逐字检索、本地匹配、手动切换结果。借鉴失败后人工校正，未移植私有接口。 |
| [Lyrimuse 功能](https://github.com/Yudaotor/lyrimuse/blob/main/docs/feature-list.zh-CN.md) 与 [发布页](https://github.com/Yudaotor/lyrimuse/releases) | GPL-3.0，查到 v1.15.1。多源独立开关和排序作为协议设计参考。第三方聚合器能返回内容不足以证明授权。 |
| [fooyin](https://github.com/fooyin/fooyin/releases) | GPL-3.0 本地播放器，查到 2026-12-13 nightly。参考本地播放和可选扩展分离，不引入其运行时。 |

交互参考 [Apple 搜索](https://support.apple.com/zh-cn/guide/iphone/iph4b506b24d/27/ios/27)、[歌词跳转](https://support.apple.com/zh-cn/105076)、[网易云音乐搜索说明](https://www.zhengruan.com/news/784688)和 [QQ 音乐手动搜索示例](https://jingyan.baidu.com/article/36d6ed1f6c11b05acf488398.html)。后两项为历史界面二手资料。保留可改歌名、候选歌手和专辑、试听核对版本、时间跳转与显式应用。没有登录这些平台、复制外部代码、探测私有接口或再发布词作。仅 LRCLIB 进入生产列表，未找到同时满足授权、稳定性和中文检索需求的第二个源。公开接口不授予所有词作的再利用权。

## 0.4.0 · 同步与数据授权

本机只读检查源码和许可证，没有运行参考项目或复制其渲染器和歌词库。

| 参考 | 核查位置与取舍 |
| --- | --- |
| [AMLL 9db9236](https://github.com/Steve-xmh/applemusic-like-lyrics/tree/9db9236818464ce83f696ee9c5ff0e5395cb744a/packages/core/src/lyric-player) | base/focus.ts 使用时间线快照和间奏锚点。dom/lyric-line.ts 与 dom/animation/mask 分别校准相对时间和渐变蒙版。AGPLv3，本项目独立用 AVPlayer 当前时间、SwiftUI TextRenderer 和原生滚动实现。 |
| [AMLL TTML DB 970abbc](https://github.com/Steve-xmh/amll-ttml-db/blob/970abbc2609ca1c1aa8cfe6228404758194b5ea2/scripts/lyric_checker_bot/src/validator.rs) | 校验器检查作者元数据、非零时间、逐行及音节起止顺序。仓库 LICENSE 为 CC0 1.0，不能据此推定第三方词作获授权。仅拉取目录、工具和许可证。 |
| [LRCGET 58eba22](https://github.com/tranxuanthang/lrcget/tree/58eba220a4fe0d288c09dd98978bffea25ee5a73/src-tauri/src) | MIT。parser/lrc.rs 提取行首多标签，规范 1–3 位小数并排序。lrclib/search.rs 区分 v2 摘要和 v1 带歌词响应。采用文档化 v1 搜索并限制响应大小。 |

参考 [TTML2](https://www.w3.org/TR/ttml2/) 的时间表达式与行内 span。实现常用绝对时间子集，支持时钟时间、秒、毫秒、dur、ttm:agent 及部分常见扩展角色。未实现帧时基、父元素相对时间继承、复杂样式、独立翻译资源和完整 TTML 规范。LRC 同时刻的第二和第三行按翻译、音译处理，是约定而非语言检测。YRC、QRC、KRC 存在客户端特有方言和封装，暂不接受，未实现私有协议或解密。

交互参考 [Apple 的歌词跳转与发音说明](https://support.apple.com/en-la/105076)、[网易云翻译界面介绍](https://www.php.cn/faq/2250636.html)、[QQ 音乐翻译开关介绍](https://www.php.cn/faq/3124560.html)。后两项是公开二手资料，未登录或操作客户端。采用歌词点行、浏览后回到当前和翻译、音译独立开关。没有接入商业平台私有接口。

### 服务与开发机探测

- [LRCLIB 文档](https://lrclib.net/docs.md) 要求标明客户端。未注册且有标识的客户端文档约为每 IP 每分钟 90 次，可随服务调整。/api/search 返回 200，有结果以及空数组两种情况。采用 syncedLyrics 或 plainLyrics，不推断逐字信息，不上传或批量再发布歌词。公开访问不等于作品版权授权。
- [MusicBrainz 限速](https://musicbrainz.org/doc/MusicBrainz_API/Rate_Limiting) 约每 IP 每秒 1 次。[数据库许可](https://musicbrainz.org/doc/About/Data_License) 区分 CC0 核心数据与其他数据。仅使用录音、艺人、发行和时长等基本字段。开发机英文查询和中文“月光”均收到过 200 JSON，也遇到 503，不保证中文曲库覆盖。商业部署前应重新审核服务计划及用量。
- [Cover Art Archive](https://musicbrainz.org/doc/Cover_Art_Archive/API) 按发行 UUID 取正面缩略图。开发机 front-250 测试有两次 200 JPEG，也出现 404 和重定向后 TLS 失败。应用预览按需取 front-500，文档示例发行 ID 实测 HTTP 200、JPEG 35043 字节。图片版权归权利人，按用户授权保存，不打包真实商业封面。
- [iTunes Search API](https://developer.apple.com/library/archive/documentation/AudioVideo/Conceptual/iTuneSearchAPI/index.html) 公共查询返回 200，但其宣传素材有使用目的限制，未选作离线封面源。

以上为 Windows 公开探测，非 iOS 端到端联网验证。客户端使用可识别 User-Agent、共享最少 1.15 秒间隔、429/503 冷却、临时会话、请求超时和取消。搜索只发用户确认的检索字段或明确开启自动查找后的相应字段。没有上传音频和本地路径。

七个公开仓库均已浅克隆，逐一检查文件树、许可、关键实现和可见构建配置。下列链接固定到实际读取的提交。只做静态抽查，未构建或运行第三方代码。风险判断用于本项目选型，未认定参考软件存在运行故障。

## [can4hou6joeng4/Sonar](https://github.com/can4hou6joeng4/Sonar/tree/5db28d3966ba1597ce3601d1ee1b30c4d07670e9) · 5db28d39

[GPL v3](https://github.com/can4hou6joeng4/Sonar/blob/5db28d3966ba1597ce3601d1ee1b30c4d07670e9/LICENSE)

AVPlayer 接口后有 AVQueuePlayer 路径，远程命令集中注册。队列项有独立身份，SwiftData 容器提供迁移计划。LocalAudioScanner 读 commonMetadata 并保存书签。借鉴重复曲目的队列身份和渐变色光层，首版采用自管副本。区分带时间的 token 与回退分词，后者不能充当逐字时间。见 XcodeGen 和工程文件，未见 Actions。

[PlaybackService.swift](https://github.com/can4hou6joeng4/Sonar/blob/5db28d3966ba1597ce3601d1ee1b30c4d07670e9/Sonar/Playback/PlaybackService.swift) · [PlaybackQueue.swift](https://github.com/can4hou6joeng4/Sonar/blob/5db28d3966ba1597ce3601d1ee1b30c4d07670e9/Sonar/Playback/PlaybackQueue.swift) · [LibraryModels.swift](https://github.com/can4hou6joeng4/Sonar/blob/5db28d3966ba1597ce3601d1ee1b30c4d07670e9/Sonar/Library/LibraryModels.swift) · [KaraokeLyrics.swift](https://github.com/can4hou6joeng4/Sonar/blob/5db28d3966ba1597ce3601d1ee1b30c4d07670e9/Sonar/Player/KaraokeLyrics.swift) · [FlowingLightBackground.swift](https://github.com/can4hou6joeng4/Sonar/blob/5db28d3966ba1597ce3601d1ee1b30c4d07670e9/Sonar/Player/FlowingLightBackground.swift) · [project.yml](https://github.com/can4hou6joeng4/Sonar/blob/5db28d3966ba1597ce3601d1ee1b30c4d07670e9/project.yml)

## [knp-org/luma-ios](https://github.com/knp-org/luma-ios/tree/7006a4b51aa3bc5a1175036ea7ec83034fdccbfe) · 7006a4b5

[AGPL-3.0-only](https://github.com/knp-org/luma-ios/blob/7006a4b51aa3bc5a1175036ea7ec83034fdccbfe/LICENSE)

AVAudioPlayer 负责本地播放及预加载，MusicPlayer 还负责远程命令、导入校验和异步标签读取。SQLite3 串行工作队列隔离持久化。播放页有玻璃按钮和横向拖动。借鉴数据串行化，拆开媒体控制和文件检查，避免集中在单个控制器。使用现成 xcodeproj，未见 Actions。

[MusicPlayer.swift](https://github.com/knp-org/luma-ios/blob/7006a4b51aa3bc5a1175036ea7ec83034fdccbfe/Luma/MusicPlayer.swift) · [LibraryRepository.swift](https://github.com/knp-org/luma-ios/blob/7006a4b51aa3bc5a1175036ea7ec83034fdccbfe/Luma/LibraryRepository.swift) · [NowPlayingView.swift](https://github.com/knp-org/luma-ios/blob/7006a4b51aa3bc5a1175036ea7ec83034fdccbfe/Luma/NowPlayingView.swift)

## [MeezaUni/Erhu-iOS](https://github.com/MeezaUni/Erhu-iOS/tree/31a0f3c542e62bdc00f8083fc702e9aa1364c0ab) · 31a0f3c5

[GPL v3，另查品牌和衍生内容声明](https://github.com/MeezaUni/Erhu-iOS/blob/31a0f3c542e62bdc00f8083fc702e9aa1364c0ab/LICENSE)

AVAudioEngine 与 AVAudioPlayerNode 处理调度，控制器管理音频会话和 Now Playing。SQLite 库与 Song、Album 值模型分开。歌词区分行和词，单独解析词时间。借鉴分层与队列页反馈，暂缓底层缓冲调度。CI 安装 XcodeGen 并上传产物，另有 beta 流程。

[AudioEngine.swift](https://github.com/MeezaUni/Erhu-iOS/blob/31a0f3c542e62bdc00f8083fc702e9aa1364c0ab/Erhu/Core/Playback/AudioEngine.swift) · [PlayerController.swift](https://github.com/MeezaUni/Erhu-iOS/blob/31a0f3c542e62bdc00f8083fc702e9aa1364c0ab/Erhu/Core/Playback/PlayerController.swift) · [LyricsParser.swift](https://github.com/MeezaUni/Erhu-iOS/blob/31a0f3c542e62bdc00f8083fc702e9aa1364c0ab/Erhu/Core/Lyrics/LyricsParser.swift) · [LibraryDatabase.swift](https://github.com/MeezaUni/Erhu-iOS/blob/31a0f3c542e62bdc00f8083fc702e9aa1364c0ab/Erhu/Core/Database/LibraryDatabase.swift) · [ios.yml](https://github.com/MeezaUni/Erhu-iOS/blob/31a0f3c542e62bdc00f8083fc702e9aa1364c0ab/.github/workflows/ios.yml)

## [Paidguy/auric](https://github.com/Paidguy/auric/tree/03eb5d3b0733e09d4c03d62e20e5a18f57d1e857) · 03eb5d3b

[PolyForm Noncommercial 1.0.0](https://github.com/Paidguy/auric/blob/03eb5d3b0733e09d4c03d62e20e5a18f57d1e857/LICENSE)

双播放器节点、随机数生成器与可恢复队列分离。歌词先扫描全局偏移，避免文件尾偏移只对末行生效。按 metadata format 异步读取字符串、数值和内嵌歌词。借鉴可重现随机测试。XcodeGen 工作流调用打包脚本并管理 Release，本项目只上传 artifact，不授予写发布权限。

[AudioPlayerEngine.swift](https://github.com/Paidguy/auric/blob/03eb5d3b0733e09d4c03d62e20e5a18f57d1e857/ios/Auric/Audio/AudioPlayerEngine.swift) · [PlaybackQueueController.swift](https://github.com/Paidguy/auric/blob/03eb5d3b0733e09d4c03d62e20e5a18f57d1e857/ios/Auric/Audio/PlaybackQueueController.swift) · [LRCParser.swift](https://github.com/Paidguy/auric/blob/03eb5d3b0733e09d4c03d62e20e5a18f57d1e857/ios/Auric/Lyrics/LRCParser.swift) · [AVMetadataExtractor.swift](https://github.com/Paidguy/auric/blob/03eb5d3b0733e09d4c03d62e20e5a18f57d1e857/ios/Auric/Metadata/AVMetadataExtractor.swift) · [build-ios.yml](https://github.com/Paidguy/auric/blob/03eb5d3b0733e09d4c03d62e20e5a18f57d1e857/.github/workflows/build-ios.yml)

## [LinZong/iMusic](https://github.com/LinZong/iMusic/tree/27b38a88f00e332d5722d291be1de71fa511c3a1) · 27b38a88

[原创部分 MIT，依赖见 ThirdPartyNotices](https://github.com/LinZong/iMusic/blob/27b38a88f00e332d5722d291be1de71fa511c3a1/LICENSE)

SFBAudioEngine 用于解码调度与元数据，GRDB 管理库。暂存、验证和导入日志分开，可在崩溃后恢复。播放协调器允许注入测试后端。借鉴恢复机制，避免首版承担额外编解码器及其许可成本。工程与 Package.swift 并存，工作流分别构建多个目标。

[ManagedFileImporter.swift](https://github.com/LinZong/iMusic/blob/27b38a88f00e332d5722d291be1de71fa511c3a1/Sources/iMusicKit/Import/ManagedFileImporter.swift) · [PlaybackCoordinator.swift](https://github.com/LinZong/iMusic/blob/27b38a88f00e332d5722d291be1de71fa511c3a1/Sources/iMusicKit/Playback/PlaybackCoordinator.swift) · [LibrarySchema.swift](https://github.com/LinZong/iMusic/blob/27b38a88f00e332d5722d291be1de71fa511c3a1/Sources/iMusicKit/Library/LibrarySchema.swift) · [build.yml](https://github.com/LinZong/iMusic/blob/27b38a88f00e332d5722d291be1de71fa511c3a1/.github/workflows/build.yml)

## [Bigmansol0/OpenSong](https://github.com/Bigmansol0/OpenSong/tree/ffddb97cba69f101d1916f5223e2232ddfd338db) · ffddb97c

未找到 LICENSE 或根 README 授权

导入器先读时长，保留扩展名复制文件。Song 为 Codable，LibraryStore 解码 JSON。AVAudioPlayerDelegate 收到结束事件，远程命令接入同一引擎。播放页包含队列。适合参考最小闭环，整库 JSON 不利于大库分页。该快照未见 pbxproj、project.yml 或 Actions，不能据此推断能直接构建。

[AudioImporter.swift](https://github.com/Bigmansol0/OpenSong/blob/ffddb97cba69f101d1916f5223e2232ddfd338db/MusicPlayer/MusicPlayer/Services/AudioImporter.swift) · [PlaybackEngine.swift](https://github.com/Bigmansol0/OpenSong/blob/ffddb97cba69f101d1916f5223e2232ddfd338db/MusicPlayer/MusicPlayer/Services/PlaybackEngine.swift) · [NowPlayingView.swift](https://github.com/Bigmansol0/OpenSong/blob/ffddb97cba69f101d1916f5223e2232ddfd338db/MusicPlayer/MusicPlayer/Views/NowPlayingView.swift)

## [evince55/Aria](https://github.com/evince55/Aria/tree/873c857fa3b914f25e08b866e3f74f583f823c26) · 873c857f

[MIT](https://github.com/evince55/Aria/blob/873c857fa3b914f25e08b866e3f74f583f823c26/LICENSE)

AVPlayerItem 交给 AVPlayer，远程命令与会话激活集中在服务内。管理器区分恢复队列与真正开始播放，进度时钟单列。全屏拖动与循环模式有可访问性提示。借鉴冷启动不抢音频、进度独立观察。现成工程配 xcodebuild test，可参考缺失曲目及队列测试。

[AVPlayerPath.swift](https://github.com/evince55/Aria/blob/873c857fa3b914f25e08b866e3f74f583f823c26/Services/AVPlayerPath.swift) · [NowPlayingService.swift](https://github.com/evince55/Aria/blob/873c857fa3b914f25e08b866e3f74f583f823c26/Services/NowPlayingService.swift) · [PlayerManager.swift](https://github.com/evince55/Aria/blob/873c857fa3b914f25e08b866e3f74f583f823c26/Managers/PlayerManager.swift) · [PlaybackClock.swift](https://github.com/evince55/Aria/blob/873c857fa3b914f25e08b866e3f74f583f823c26/Managers/PlaybackClock.swift) · [ci.yml](https://github.com/evince55/Aria/blob/873c857fa3b914f25e08b866e3f74f583f823c26/.github/workflows/ci.yml)

## 复用边界

未引入上述代码、图标、音频、远端地址或凭据。MIT 再分发需保留相应版权和许可文本。GPL 系列涉及衍生作品分发和对应源码义务，AGPL 还涉及修改版网络交互。非商业许可不视为商业授权。未见授权的项目仅研究思路。若将来引入库，逐项复核版本、链接方式、传递依赖、素材和分发条款。

## 决策

- 首版用 [AVPlayer](https://developer.apple.com/documentation/avfoundation/avplayer) 播放单个 item，自管队列，避免播放器和业务层同时推进。系统解码结果以实际文件为准。暂不宣称无缝、无损直通或特定采样率输出。
- [远程事件](https://developer.apple.com/documentation/mediaplayer/remote-command-center-events) 与页面走同一命令入口。进度取媒体时间，锁屏按事件更新基准和速率。后台能力随真实播放功能开启。
- [SwiftData](https://developer.apple.com/documentation/swiftdata) 负责可查询记录，沙盒负责文件。文件与数据库无法共用一个事务，采用暂存、导入日志和幂等恢复。
- [Apple Music](https://apps.apple.com/cn/app/id1108187390)、[网易云音乐](https://apps.apple.com/cn/app/id590338362)、[QQ 音乐](https://apps.apple.com/cn/app/id414603431) 仅参考公开商店展示和产品方向。分别提取系统导航、聚焦封面与歌词、按分类整理音乐的思路，未做客户端实测。按 [Apple 指引](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views) 将玻璃限制在交互层。
- 选用 [XcodeGen 2.49.1](https://github.com/yonaskolb/XcodeGen/releases/tag/2.49.1) 和 [macOS 26 镜像](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-Readme.md)。固定生成器与 Xcode 版本，模拟器按可用设备选择。未签名包只供后续签名或检查。

## 0.7.0 · 2026-12-15 界面与实现核对

公开产品界面、帮助及商店更新记录属于观察资料，未安装七款商业播放器，也无法从静态材料推断其动画参数。

- [Apple Music 播放器](https://support.apple.com/en-euro/guide/iphone/iph676daac9b/ios)与[待播队列](https://support.apple.com/guide/iphone/queue-up-your-music-ipha4521ef7d/ios)将当前播放与队列分层。保留迷你条、展开页和独立队列，常用按钮不依赖手势。
- [网易云音乐](https://apps.apple.com/cn/app/id590338362)的[唱片与唱针案例](https://pdf.dfcfw.com/pdf/H3_AP202106271500316334_1.pdf)强调机械状态。[QQ 音乐](https://apps.apple.com/cn/app/id414603431)展示独立歌词动效与播放器自定义。取其层次，唱针只提示启停，逐字填充以已有时间轴为准，背景降低对比，音效独立直达。
- [Doppler](https://brushedtype.co/doppler/features/)围绕自有专辑、文件与编辑组织操作。[Marvis Pro](https://apps.apple.com/us/app/marvis-pro/id1447768809?platform=iphone&see-all=reviews)开发者答复说明可配置主控。采用方形网格和有限布局，避免复杂编辑器。
- [Poweramp](https://play.google.com/store/apps/details?id=com.maxmpz.equalizer)的参数调音和可视化分工适合区分理论频响和实测信号。[Roon ARC](https://roon.app/en/arc)的艺人、专辑、歌单入口适合本地分类，不引入云服务。
- Apple [材质](https://developer.apple.com/design/human-interface-guidelines/materials)、[自定义玻璃](https://developer.apple.com/documentation/SwiftUI/Applying-Liquid-Glass-to-custom-views)、[动画](https://developer.apple.com/documentation/SwiftUI/Animations)、[手势](https://developer.apple.com/documentation/swiftui/simultaneousgesture)、[导航示例](https://developer.apple.com/documentation/SwiftUI/wishlist-planning-travel-in-a-swiftui-app)。保留 iOS 18 的 matchedTransitionSource 与 zoom，跨模态无需再叠加同树 matchedGeometryEffect。弹簧仅用于短距离反馈，手势限制起点与方向。iOS 26 交给系统标签栏、工具栏和菜单，玻璃只用于浮动层。

GitHub API 仓库及递归树快照，以下五库均未归档。日期为 pushed_at 的 UTC 日期，仅作近期活动线索。逐项查看链接所指代码，没有复制资源、代码或新增依赖。

| 仓库 | 推送 | 许可及抽查 | 决策 |
| --- | --- | --- | --- |
| Feishin | 12-10 | GPL-3.0 [album-grid-carousel.tsx](https://github.com/jeffvli/feishin/blob/6945af695f2eaa81b4d483ff3810f94f3ad21503/src/renderer/features/albums/components/album-grid-carousel.tsx) | 网格行数与复用卡片分开，本地用惰性网格 |
| Symphony | 10-02 | AGPL-3.0 [NowPlayingBottomBar.kt](https://github.com/zyrouge/symphony/blob/dd04b872b8b4e6dd56172c053a5776c4d56ad080/app/src/main/java/io/github/zyrouge/symphony/ui/components/NowPlayingBottomBar.kt) | 进场与横拖分离，限制横拖为大封面 |
| Namida | 12-03 | [LICENSE](https://github.com/namidaco/namida/blob/15ec3666193b9a3a713f3fab8036e9cfeb6f9bb5/LICENSE) 个人用途 EULA，源码可见 [miniplayer_controller.dart](https://github.com/namidaco/namida/blob/15ec3666193b9a3a713f3fab8036e9cfeb6f9bb5/lib/controller/miniplayer_controller.dart) | 队列重排与收起冲突需隔离，不移植 |
| AMLL | 11-28 | AGPL-3.0 [focus.ts](https://github.com/amll-dev/applemusic-like-lyrics/blob/4d8e0270e95c49cb061599de9d08ecf93c0147eb/packages/core/src/lyric-player/base/focus.ts) | 间奏焦点与渲染分开，沿用原同步引擎 |
| SFBAudioEngine | 11-23 | MIT [AudioPlayer.mm](https://github.com/sbooth/SFBAudioEngine/blob/41196de9db8332562be32f9fec216f1760e09407/Sources/CSFBAudioEngine/Player/AudioPlayer.mm) | 播放状态与渲染通知分离，保留现有 AVPlayer |

## 0.7.1 · 2026-12-18 后台与来源核查

### iOS 执行边界

- [Apple 后台机制选择](https://developer.apple.com/documentation/BackgroundTasks/choosing-background-strategies-for-your-app)和[延长应用执行](https://developer.apple.com/documentation/uikit/extending-your-app-s-background-execution-time)。iOS 18 用短时 assertion 完成当前操作，过期立即保存并释放。BGProcessingTask 的启动由系统择机安排，不符合用户点按即导入及外部文件授权期限的需要。后台 URLSession 适用于符合条件的远端文件传输，不能托管局域网监听、解压或本地转码。
- [持续任务实现示例](https://developer.apple.com/documentation/BackgroundTasks/performing-long-running-tasks-on-ios-and-ipados)及 [BGContinuedProcessingTask](https://developer.apple.com/documentation/backgroundtasks/bgcontinuedprocessingtask)。核对官方 Swift 代码中的注册、提交、进度与过期回调。iOS 26 前台发起时用 fail 策略，不能立刻获得资源就沿用短时机制。无额外 GPU 权限。文件保护、锁屏、文件提供商与系统终止仍可能中断任务。
- [Foundation applyingTransform](https://developer.apple.com/documentation/foundation/nsstring/applyingtransform%28_%3Areverse%3A%29) 返回可选结果。选 ICU Traditional-Simplified 正反转换，仅处理展示副本，不加载 OpenCC 词典。词边界不可靠时保留原句。

### 代码和歌词内容分开评估

GitHub API 核对三库均未归档，日期为最近推送快照。没有引入以下项目代码或打包歌词数据。

| 资料 | 维护及许可 | 结论 |
| --- | --- | --- |
| [LDDC 来源模块](https://github.com/chenmozhijin/LDDC/tree/main/LDDC/core/api/lyrics) | 2026-12-11，GPL-3.0 | 抽查 kg、ne、qm 的 search、get_lyrics，以及 lrclib 和 local。Python 端拆分来源和解析的方式可借鉴。没有将这些实现移植到 MIT 工程。 |
| [AMLL](https://github.com/amll-dev/applemusic-like-lyrics) | 2026-11-28，AGPL-3.0 | 逐词显示组件独立于内容检索。复用本工程原生时间轴和 TTML 子集。 |
| [AMLL TTML DB](https://github.com/amll-dev/amll-ttml-db) | 2026-12-18，仓库标注 CC0-1.0 | 提交关联一个或多个平台 ID，审核说明的质量保证有版本限制。缺乏本地文件到确定音源的可靠映射，未确认每首原词与翻译均获再分发许可。 |
| [LRCLIB API](https://lrclib.net/docs) | 文档仍允许匿名访问，未注册客户端限流更严格 | 保留 GET /api/search。v2 搜索摘要不带全文，未切换。继续按响应状态和 Retry-After 处理，避免批量并发。 |

核对[腾讯音乐](https://www.tencentmusic.com/)、[酷狗开放平台](https://open.kugou.com/)公开信息和 LDDC 对网易云音乐、QQ 音乐、酷狗的来源划分。未证实可向本项目提供免授权、稳定且允许本地保存的逐字歌词接口。没有调用私有接口，也未得到可比较的中文覆盖率样本。MGG、MFLAC、QMC 未取得受保护内容的官方解码授权。已知明文格式仍须通过容器和音频校验。未使用用户音乐参与联网验证。
