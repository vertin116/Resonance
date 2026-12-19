# Resonance · 项目交接

## 2026-12-19 · 0.7.1 (15) CI 通过，功能开发暂停

[第 15 次公开构建](https://github.com/vertin116/Resonance/actions/runs/50445504463) 对 ee5e467 通过 77 项 XCTest、8 项 XCUITest、8 项脚本测试和未签名设备打包。已核验 IPA 与模拟器附件。见 [CI 复盘](CI-0.7.1.md) 和 [真机清单](DEVICE-0.7.1.md)。

此前已实现有界并发导入与检查点、短时收尾及 iOS 26 持续处理、存储分类、Tab 返回根页、独立迷你播放器区域、队列操作与中文歌词显示。未改 SwiftData Schema。真实歌词站点仍只有 LRCLIB，不支持加密 MGG。完整版本验收、实际设备测试和专项性能报告仍待后续处理。本次只修复 CI。

## 2026-12-16 · 0.7.0 (14) 交付

- [第 6 次公开构建](https://github.com/vertin116/Resonance/actions/runs/49521020903)使用 eb4ad09，69 项 XCTest、7 项 XCUITest 和 Release 通过。获得 87 张模拟器图与约 24 分钟录屏。应用和授权均保持独立公开历史，正式图标待选择。
- [使用说明](UI-0.7.0.md) · [界面审计](AUDIT-0.7.0.md) · [性能记录](PERFORMANCE-0.7.0.md) · [真机清单](DEVICE-0.7.0.md)。回环上传测试改用内存元数据，原始媒体仍走磁盘。此轮未见临时测试库释放警告。
- 用户反馈 0.6.0 初测未见明显问题。下一步验证 0.7.0 原签名升级、小屏与辅助功能、长时后台、歌词同步和输出路由。取消个性化推荐、画像、成就、年度报告及大规模统计，保留已有历史和智能歌单。

## 2026-12-15 · 0.6.0 (13) 已构建

- [公开构建 #3](https://github.com/vertin116/Resonance/actions/runs/49499311313) 对 [863e5c8](https://github.com/vertin116/Resonance/commit/863e5c834fa88c0b4b2e740220d94df127cafb61) 通过 63 项 XCTest、6 项 XCUITest、4 项 Python 测试和 iPhoneOS Release。签名、安装和物理设备验收未执行。
- 本次使用标准 macos-26、Xcode 26.6、Swift 6.3.3、iPhone 17 Pro Max 模拟器及 iOS 26.5。音效页面截图和交互录屏来自模拟器。单独的处理前后电平读数见 [DSP 实测](DSP-0.6.0.md)。模拟器没有耳机、蓝牙或 DAC 输出测量。
- [验证记录](TESTING.md) 包含此前的超时、错误点按和本机回环上传修订。测试临时数据库清理出现 SQLite 警告。后续优先确认测试库释放顺序、同签名升级及音效开关下的歌词延迟。
- 公开工程采用 MIT，源码和文档中的早期构建编号为迁移前记录。当前公开历史从 0.6.0 独立提交开始。

**0.7.0 (14) · 视觉与交互 · 0.5.1 用户反馈轻微歌词延迟，未确认消除。**

## 1. 项目目标

为 iPhone 开发原生、离线优先的本地音乐播放器「共鸣」。无需账号即可管理和播放本地音乐。联网补全默认关闭，用户确认后才保存候选。继续在现有工程上迭代，保护原始文件、旧版音乐库和用户编辑内容。

## 2. 技术架构

- **工程**　Swift 6 严格并发、SwiftUI、最低 iOS 18，iOS 26 视觉效果按可用性启用。Bundle ID 为 `dev.example.Resonance`。XcodeGen 以 `project.yml` 生成工程。
- **存储**　SwiftData V2 延续 V1 歌曲 UUID。应用支持目录的 `Music.store` 存索引和手动修改，`Media/<UUID>/` 存音频副本、封面、可选播放缓存及 `lyrics.json`。重扫复用原歌曲，保留收藏、歌单、历史和手动编辑。
- **播放**　应用持有唯一的 `PlaybackCoordinator`，统一驱动 AVPlayer、队列、音频会话与系统媒体控制。Ogg 优先系统解码，探测失败或时长不符时用 Xiph 生成 PCM 缓存，仍由同一播放器播放。歌词按真实媒体时间二分定位，逐字高亮区分真实时间和可关闭的视觉估算。
- **构建**　仓库 [vertin116/Resonance](https://github.com/vertin116/Resonance) 的 `main` 分支。新版 CI 仅在公开仓库使用标准运行器。上次使用 macOS 26、Xcode 26.6、iOS SDK 26.5。仅用免费额度，付费资源或证书申请需先征得用户同意。不得上传用户音乐、凭据或签名材料。

## 3. 已完成功能

- **音乐库**　文件选择器单首及批量导入、取消、去重、元数据与内嵌封面解析、搜索分类、收藏、歌单、编辑、重扫。已用自制样本测试 MP3、FLAC、WAV、AAC、M4A、ALAC、AIFF、Ogg Vorbis 和 Opus。
- **播放器**　迷你与全屏播放、封面与黑胶、动态背景、队列编辑、循环与随机、进度跳转、重启后暂停恢复。已接入后台播放、锁屏、控制中心、耳机指令、中断处理和 AirPlay 入口。
- **歌词**　TXT、LRC、Enhanced LRC、常用 TTML 和内嵌歌词。同名批量关联、粘贴、编辑、版本切换、偏移、导出、逐行与逐字同步、翻译及音译显示、点行跳转、滚动后恢复跟随。
- **可选联网**　LRCLIB 查歌词，MusicBrainz 查歌曲信息，Cover Art Archive 取封面。支持批量扫描、候选评分、预览、逐字段确认、取消和离线读取。0.4.1 增加多级歌词查找、中文清洗、版本降权、候选去重、试听和可选首次播放查找。原始标签保持不变。
- **0.4.2 双语**　保留手动、文件与系统翻译选择，按歌曲、版本、原文校验值与目标语言离线保存。音译仅读取文件。
- **0.5.0**　新增五种歌词主题、按行回退、重叠角色、长音和间奏。临时 Wi-Fi 网页、文件夹和 ZIP 共用导入流程。按内容去重，支持显式保留两份。提供 11 组预设及组合条件、多选、缓存管理、轻量及完整备份。
- **0.6.0**　沿用单 AVPlayer 和媒体时钟。新增可选 Tap、十段或参数 EQ、前级与软保护、ReplayGain 和响度扫描、实时分析、信号链、单源过渡及睡眠定时。见[使用说明](AUDIO-0.6.0.md)和[技术验证](ENGINE-0.6.0.md)。真正无缝播放与 Crossfade 暂缓。
- **0.5.1**　媒体时钟、跳转和滚动分离，单曲版本偏移、设备偏移、双点与逐行修订、诊断和 TTML 导出。入口为管理歌词 → 歌词同步校准。核心文件 Core/Lyrics/Calibration.swift、Features/Player/SyncPanel.swift、Tests/SyncTests.swift。
- **0.5.1 验证**　Actions 对 f922f59 通过 56 项 XCTest、5 项 XCUITest、4 项脚本及 Release。模拟器 32 次选行平均迟到 8.45 ms，最大 15.61 ms。见[精度报告](SYNC-0.5.1.md)。真实演唱偏差未确认。
- **0.5.0 验证**　GitHub Actions 通过 52 项 XCTest、4 项 XCUITest、4 项脚本测试及 iPhoneOS Release 构建。保留 62 张模拟器截图和原始运行录屏。见[设备清单](DEVICE-0.5.0.md)。
- **0.4.2 验证**　Actions #17 对 275a397 通过 45 项 XCTest、3 项 XCUITest、4 项脚本测试及 Release。真实语言识别和 LRCLIB 探测通过。翻译 UI 使用受控译文，系统翻译未实测。
- **0.4.1 验证**　源码 8c404d9 的 Actions #15 通过 39 项 XCTest、2 项 XCUITest、4 项脚本测试和 Release 构建。iPhone 17 Pro Max 模拟器（iOS 26.5）真实 LRCLIB 查询两首分别得到 20、2 条可解析记录，均为去重前数量。界面测试使用受控响应。
- **上一版基线**　源码 a2aac3f 的 Actions #14 通过 33 项 XCTest、2 项 XCUITest、4 项脚本测试及 Release 构建。模拟器为 iPhone 17 Pro Max、iOS 26.5，已验证 Ogg 备用播放时钟。保留 35 张截图和运行录屏。

## 4. 关键文件位置

以下路径相对项目根目录。源码路径从 `Resonance/` 开始。

| 修改范围 | 入口 |
| --- | --- |
| 动态歌词 | `Core/Lyrics/Karaoke.swift`、`Features/Player/KaraokeStyle.swift`、`Features/Player/LyricsStage.swift` |
| 局域网与归档 | `Services/LocalTransfer.swift`、`Resources/Transfer.html`、`Services/Packages.swift`、`Services/LibraryArchive.swift` |
| 管理 | `Features/Library/SmartLibrary.swift`、`Features/Settings/` 下的 TransferView、SpaceView、BackupView |
| 应用组装与导航 | `App/ResonanceApp.swift`、`App/RootView.swift` |
| 模型、迁移与持久化 | `Models/Library.swift`、`Models/TagProfile.swift`、`Repositories/LibraryRepository.swift`、`Repositories/MetadataChanges.swift` |
| 导入、标签与封面 | `Services/ImportService.swift`、`Features/Library/ImportModel.swift`、`Core/Metadata/`、`Shared/Components/Cover.swift` |
| 播放与系统控制 | `Services/PlaybackCoordinator.swift`、`Core/Audio/` 下的 `AudioPlaybackEngine.swift`、`SystemPlayback.swift`、`MusicQueue.swift`、`OggPlayback.swift` |
| 歌词与播放界面 | `Core/Lyrics/`、`Services/LyricTranslation.swift`、`Repositories/LyricsRepository.swift`、`Features/Player/`、`Features/Library/LyricsManager.swift` |
| 在线匹配及设置 | `Services/LyricSearch.swift`、`Services/Discovery.swift`、`Features/Library/MatchView.swift`、`Features/Settings/DiscoverySettings.swift` |

- **根目录工程与验证**　`project.yml`、`Config/Info.plist`、`.github/workflows/ios.yml`、`scripts/ci.sh`、`Tests/`、`UITests/`。按需查阅[构建](BUILD.md)、[测试](TESTING.md)、[架构](ARCHITECTURE.md)、[设计](DESIGN.md)和[调研](RESEARCH.md)。
- **本地交付**　`dist/0.6.0/Resonance-0.6.0-unsigned.ipa`。同目录包含 `screenshots/`、`recordings/`、`Tests.txt`、`build.log`、`IPA-check.json`、`SHA256SUMS.txt` 和许可说明。历史包保留在 `dist/`，不要覆盖。

## 5. 当前问题

- **真机验证缺口**　用户曾在 0.3.0 验证后台、锁屏播放、切歌、飞行模式、蓝牙、耳机断开和来电中断。0.4.0 初测反馈为两首歌曲搜不到歌词。Windows 实测第一首原始查询为空，改为正确歌名、歌手后有 20 条，第二首仅按歌名有 2 条。详见[检索实测](RESEARCH.md)。旧版锁屏标题、歌手、封面及黑胶暂停问题已有代码修复，仍待复测。旧 Ogg 样本实测约 254.14 秒，未确认显示 332 秒的截图对应同一文件和播放记录。
- **联网验证缺口**　Windows 公共接口探测成功过，也遇到 503、404 和 TLS 失败。模拟器搜索、候选及超时界面使用受控响应。真机网络和本地音频对齐、文件授权、旧库覆盖升级、长期播放和资源消耗待验证。
- **功能边界**　TTML 只支持常用子集，不解析加密歌词。译文可从文件、手动修订或者 Apple 设备端翻译获取。音译依赖输入文件。导出标准 LRC 会丢失逐字及部分角色数据，需保真时导出原文。未确认的批量候选只在当前进程中保留。Ogg 备用解码会增加存储占用。

## 6. 历史版本延续的验证任务

0.4.1 真机《远航星的告别》英文歌词成功。下一步先按[音频真机清单](DEVICE-0.6.0.md)对比启用前后歌词、后台和输出路由。再按 0.5.0 清单验证旧库升级、真实局域网、系统翻译和独立备份。恢复切换成功后保留旧库，会占用额外空间，存储页只统计活动库。不要直接降级。沿用原签名和标识，签署三个内嵌框架及主程序，覆盖升级，不卸载。未签名 IPA 不能直接安装。

按[专项清单](TESTING.md)先验证两首歌、错误标签、候选试听和离线保存，再查覆盖升级、锁屏与 Ogg。记录机型、iOS、三个查询字段、报错和时长。优先修复数据丢失、崩溃或播放中断。保留严格并发检查与现有断言。仅有 LRCLIB 一个上线歌词源，新增来源须独立核实授权和可用性。
